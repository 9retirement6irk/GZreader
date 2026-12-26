--[[--
What the drawing screen draws, from the touch screen's raw contacts: no UI,
so it's tested on its own (`sketch_test.lua`).

Two ways of drawing, by the Kindle:
  * **a pen** (the Kindle Scribe: KOReader's wacom protocol, the pen in its
    own slot): only the pen draws (its other end, or the pen with its side
    button held — `side_button` — rubs out). Fingers never draw, and while the pen is
    near the screen (hovering or touching) and for a moment after it leaves,
    every finger contact is ignored: a hand resting on the screen while you
    draw does nothing (palm rejection). With the pen away, a finger can still
    tap the toolbar.
  * **a finger** (every other touch Kindle): one finger draws; a second
    contact while drawing is ignored.

`Sketch:frame(slots, now)` takes one input frame (KOReader's MTSlots: `slot`,
`id` (-1 when lifted or hovering), `x`, `y`, `tool` 0 finger / 1 pen /
2 eraser) and says what to paint: new stroke `segments`, `redraw` (an undo
or an erase), and `taps` outside the canvas (the toolbar's business).
Coordinates are screen pixels; strokes are kept relative to the canvas.
]]

local Drawing = require("gzreader_drawing")

local bit = require("bit")
local Sketch = {
    TOOL_FINGER = 0,
    TOOL_PEN = 1,
    TOOL_ERASER = 2,
    --- Seconds finger contacts stay ignored after the pen leaves the screen.
    PEN_GRACE = 0.6,
    --- Seconds without a word from the pen after which it counts as gone
    --- (in case its leaving was missed).
    PEN_TIMEOUT = 5,
    --- Screen pixels a tap may move (scaled by the caller).
    TAP_SLOP = 24,
    --- Points closer than this (screen pixels) to the last one aren't kept.
    MIN_STEP = 1,
    --- Padding around the drawing in the PNG, in scene units (memos' export).
    PADDING = 24,
    --- Pinch to zoom: at most this many times the page's fitted size.
    MAX_ZOOM = 4,
    --- A finger Kindle: a second finger this soon after the first makes a
    --- pinch (the first's stroke just begun is dropped); later, it's ignored.
    PINCH_WINDOW = 0.3,
    --- A pen Kindle: the two fingers of a pinch land within this of each other.
    PINCH_PAIR = 0.5,
    --- A pinch that changes the size less than this (a share) and moves less
    --- than PAN_MIN screen pixels does nothing (two fingers resting).
    --- A pinch or a one-finger pan shows on the page as it goes, at most once in this many seconds.
    LIVE_INTERVAL = 0.3,
    SHAPE_INTERVAL = 0.1, -- a shape being dragged out is shown this often (its outline only: quick to show)
    PINCH_MIN = 0.08,
    PAN_MIN = 24,
}
Sketch.__index = Sketch

--- opts: `canvas` { x, y, w, h } (screen pixels), `pen_only` (a pen Kindle),
--- `pen_slot` (KOReader's `input.pen_slot`), `per_unit` (screen pixels per
--- scene unit), `tap_slop`, `width` (1, 2 or 4: memos' pen widths).
function Sketch.new(opts)
    local self = setmetatable({}, Sketch)
    self.canvas = opts.canvas
    self.pen_only = opts.pen_only == true
    self.pen_slot = opts.pen_slot
    self.per_unit = opts.per_unit or Drawing.SCREEN_PER_UNIT
    self.max_per_unit = self.per_unit -- (an opened drawing is shrunk to fit, never enlarged past this)
    self.zoomed = false -- (pinched bigger than the page's fit: `fit` keeps the fitted view)
    -- the scene point at the canvas's top left (an opened drawing is moved and scaled to fit)
    self.ox, self.oy = 0, 0
    self.layer_files = {} -- (the files of the pencil's layer in an opened drawing: dropped, made again)
    self.locked = {} -- visible shapes and pictures, including locked paper
    self.texts = {} -- text boxes (memos' text elements, gzreader_drawtext.lua): moved, resized, typed in here
    self.text_gone = {} -- [box] = true: taken off (deleted, undone, cleared)
    self.base_texts = {} -- [box] = true: the opened drawing's own (written back in their place)
    self.tap_slop = opts.tap_slop or Sketch.TAP_SLOP
    self.width = opts.width or 2
    self.color = Sketch.inkColor(opts.color) -- nil: memos' ink
    self.tool = "pen" -- or "eraser"
    self.writing = opts.writing or "pen" -- the writing tool: Sketch.TOOL_IDS
    self.strokes = {} -- { points = { {x, y}, … } (canvas px), width, color (nil: memos' ink), gone }
    self.history = {} -- { kind = "add"|"erase"|"clear", strokes = { … } }
    self.contacts = {} -- slot → { kind = "draw"|"erase"|"tap"|"ignore", … }
    self.pen = { near = false, last = nil, left = nil }
    self.stats = { ignored = 0, palm = 0 }
    -- the pen's side button held (the Scribe's Premium Pen: KOReader's
    -- input.stylus_eraser_active): the pen rubs out while it's held, as on the Scribe
    self.side_button = false
    return self
end

--- The pen Kindles: KOReader reads their pen with its wacom protocol.
--- The Kobos with a pen (Kobo Stylus, Stylus 2): it comes on the touch panel
--- itself, as a contact whose tool is a pen (ABS_MT_TOOL_TYPE 1), with its
--- pressure (ABS_MT_PRESSURE); its other end rubs out (tool 2).
Sketch.KOBO_PENS = { Kobo_europa = true, Kobo_cadmus = true, Kobo_condor = true, Kobo_monza = true }

function Sketch.penDevice(device)
    local input = device and device.input
    if input and input.wacom_protocol then return true end
    local model = device and device.model
    if type(model) ~= "string" then return false end
    return model:match("Scribe") ~= nil or Sketch.KOBO_PENS[model] == true
end

--- Screen pixels per scene unit for a screen of `dpi`: 2 at 300 dpi (memos
--- exports at 2x, so a drawing comes back at the screen's size), never under 1.
function Sketch.perUnitFor(dpi)
    return math.max(1, (tonumber(dpi) or 300) / 150)
end

--- The radius (screen pixels) a stroke of memos width `width` is drawn with:
--- as wide as memos draws a stroke whose width follows its speed.
function Sketch.radiusFor(width, per_unit)
    local d = Drawing.strokeDiameter(width) * Drawing.SPEED_WIDTH * (per_unit or Drawing.SCREEN_PER_UNIT)
    return math.max(1, math.floor(d / 2 + 0.5))
end

function Sketch:radius(width) return Sketch.radiusFor(width or self.width, self.per_unit) end

-- ------------------------------------------------------------ pen pressure and tilt

--- What the pen has been seen to report (kept between drawings by the
--- drawing screen): its pressure and tilt come as raw numbers whose top
--- differs between pens and Kindles, so the range is learned from the pen.
--- p_seen / t_seen: the highest pressure and tilt seen; n: samples.
Sketch.range = { p_seen = 0, t_seen = 0, n = 0 }
Sketch.PRESSURE_GUESS = 4095 -- (a Wacom EMR pen's 4096 levels, until the pen shows otherwise)
Sketch.PRESSURE_SAMPLES = 300 -- after this many, a pen that never came near the guess sets the top itself
Sketch.TILT_DEGREES = 60 -- a pen laid this far over counts as fully tilted

function Sketch.noteRange(range, pressure, tx, ty)
    if type(pressure) == "number" and pressure > 0 then
        range.n = (range.n or 0) + 1
        if pressure > (range.p_seen or 0) then range.p_seen = pressure end
    end
    local t = math.max(math.abs(tonumber(tx) or 0), math.abs(tonumber(ty) or 0))
    if t > (range.t_seen or 0) then range.t_seen = t end
    local tilt, deg = Sketch.tilt(range, tx, ty)
    -- (how far it leans while it's on the glass, in degrees: for the log, to tune where "laid over" starts)
    if deg and type(pressure) == "number" and pressure > 0 then
        range.lean_sum, range.lean_n = (range.lean_sum or 0) + deg, (range.lean_n or 0) + 1
        range.lean_max = math.max(range.lean_max or 0, deg)
    end
    return tilt
end

--- The pressure that counts as full.
function Sketch.pressureTop(range)
    local seen, n = range.p_seen or 0, range.n or 0
    if seen > Sketch.PRESSURE_GUESS then return seen end
    if n >= Sketch.PRESSURE_SAMPLES and seen > 0 and seen < 0.6 * Sketch.PRESSURE_GUESS then return seen end
    return Sketch.PRESSURE_GUESS
end

--- The tilt that counts as full: pens report degrees (up to about 60 to 90)
--- or hundredths of a degree (up to 9000).
function Sketch.tiltTop(range)
    return (range.t_seen or 0) > 127 and Sketch.TILT_DEGREES * 100 or Sketch.TILT_DEGREES
end

--- How heavy the line is at a point, 0 to 1 (0.5: the chosen thickness, as
--- a stroke without pressure), from how hard the pen is pressed. nil
--- without a pressure. (How far the pen is laid over is its own number,
--- Sketch.tilt: each tool does its own thing with it.)
function Sketch.weight(range, pressure)
    if type(pressure) ~= "number" or pressure <= 0 then return nil end
    return math.max(0.05, math.min(1, pressure / Sketch.pressureTop(range)))
end

--- How far the pen is laid over, 0 to 1, from its tilt along x and y (as
--- the digitizer gives them: degrees from upright, or hundredths of one).
--- A pen held to write leans 30 to 40 degrees already, so that counts as
--- upright: 0 up to TILT_FROM degrees, 1 from TILT_DEGREES on (the side of
--- the tip on the glass). nil when the pen tells no tilt. The second
--- result is the lean in degrees for the drawing log.
Sketch.TILT_FROM = 40
function Sketch.tilt(range, tx, ty)
    if tx == nil and ty == nil then return nil end
    tx, ty = tonumber(tx) or 0, tonumber(ty) or 0
    local unit = Sketch.tiltTop(range) / Sketch.TILT_DEGREES -- (1, or 100 for hundredths)
    -- X and Y are projected angles. Combine the two slopes so a pencil
    -- laid over diagonally gives the same shading as one leaning sideways.
    local x, y = math.abs(tx) / unit, math.abs(ty) / unit
    local deg = math.max(x, y)
    if deg >= 90 then
        deg = 90
    elseif x > 0 and y > 0 then
        local a, b = math.tan(math.rad(x)), math.tan(math.rad(y))
        deg = math.deg(math.atan(math.sqrt(a * a + b * b)))
    end
    return math.max(0, math.min(1, (deg - Sketch.TILT_FROM) / (Sketch.TILT_DEGREES - Sketch.TILT_FROM))), deg
end

--- The ink's radius for a weight: from 0.4 of the chosen thickness's to 1.6 of it.
function Sketch.weightRadius(r, w)
    if not w then return r end
    return math.max(1, math.floor(r * (0.4 + 1.2 * w) + 0.5))
end

-- ---------------------------------------------------------------- the pencil

--- The paper's tooth at pixel (x, y), 0 to 1: the same for the same pixel
--- every time (a page drawn again looks the same), uneven from one pixel
--- to the next and in small clumps, as graphite catches on paper.
local bxor, tobit, rshift, band, floor = bit.bxor, bit.tobit, bit.rshift, bit.band, math.floor
local function grainHash(a, b)
    local h = bxor(tobit(a * 374761393), tobit(b * 668265263))
    h = bxor(h, rshift(h, 15))
    h = tobit(band(h, 0xFFFF) * 40503 + rshift(h, 16) * 30011)
    h = bxor(h, rshift(h, 13))
    return band(h, 0xFFFF) / 65536
end
-- (worked out once for a 256 x 256 patch that repeats over the page: a pencil
-- line asks for every pixel under it, several times over)
local GRAIN_SIDE = 256
local grain_patch
local function grainPatch()
    if not grain_patch then
        grain_patch = {}
        for y = 0, GRAIN_SIDE - 1 do
            for x = 0, GRAIN_SIDE - 1 do
                grain_patch[y * GRAIN_SIDE + x] = 0.69 * grainHash(x, y)
                    + 0.17 * grainHash(floor(x / 2), floor(y / 2) + 7919)
                    + 0.14 * grainHash(floor(x / 5), floor(y / 5) + 3019)
            end
        end
    end
    return grain_patch
end
function Sketch.grain(x, y)
    return (grain_patch or grainPatch())[band(y, GRAIN_SIDE - 1) * GRAIN_SIDE + band(x, GRAIN_SIDE - 1)]
end

--- How much of the paper a tool with a grain covers, 0 to 1, at weight `w`
--- (the pen's pressure; none: as 0.5): light is sparse, pressed is nearly
--- solid. nil for a tool without a grain.
function Sketch.grainDensity(kind, w, t)
    local st = Sketch.toolStyle(kind)
    if not st.grain then return nil end
    -- A light upright stroke still needs a legible core on a colour panel.
    w = math.max(0, math.min(1, w or 0.5))
    local tip = 0.47 + 0.38 * math.sqrt(w)
    if not t or t <= 0 then return tip end
    -- The side catches only the highest fibres on a light pass, then fills
    -- the gaps as pressure increases. Keep more tonal range than the tip.
    local side = 0.24 + 0.51 * w ^ 1.5
    return tip + (side - tip) * math.min(1, t)
end

-- Direction of the barrel projected onto the page, in radians. Unwrap
-- before smoothing so crossing +/- pi doesn't swing the tip right round.
local function pencilAngle(s, prev)
    local unit = Sketch.tiltTop(Sketch.range) / Sketch.TILT_DEGREES
    local function slope(v)
        return math.tan(math.rad(math.max(-89, math.min(89, (tonumber(v) or 0) / unit))))
    end
    local x, y = slope(s.tilt_x), slope(s.tilt_y)
    if x == 0 and y == 0 then return prev or 0 end
    local angle = math.atan2(y, x)
    if not prev then return angle end
    return prev + 0.45 * ((angle - prev + math.pi) % (2 * math.pi) - math.pi)
end

-- A tilted lead has a narrow contact across its shaft, a dark ridge
-- towards the point and a much softer outer shoulder along the shaft.
-- u and v are its unit direction divided by radius, computed per segment.
function Sketch.sideHit(x, y, density, dx, dy, t, u, v)
    local along = dx * u + dy * v
    local across = (dy * u - dx * v) * (1 + 1.15 * t)
    local q = along * along + across * across
    if q > 1 then return false end
    local ridge = math.max(0, 1 - 5 * (along + 0.38) ^ 2)
    local contact = 1 + t * (0.32 * ridge - 0.43 * along)
    return Sketch.grain(x, y) < density * contact * (1 - (0.45 + 0.5 * t) * q)
end

--- True when a grained tool marks pixel (x, y), `d2` the square of its
--- distance from the middle of a line of radius `r` (thinner at its edges).
function Sketch.grainHit(x, y, density, d2, r)
    -- Fine leads keep their centre. Feather the shoulder of a broad side stroke.
    local falloff = r <= 4 and 0.45 or math.min(0.93, 0.45 + (r - 4) * 0.03)
    local edge = r > 0 and (1 - falloff * math.min(1, d2 / (r * r))) or 1
    return Sketch.grain(x, y) < density * edge
end

-- ------------------------------------------------- the pencil, for Memos

--- (The pencil's ink is ordinary see-through strokes in a saved drawing, as
--- the highlighter's: Memos' editor can move and erase them. For a few beta
--- builds it was carried as one picture with the strokes hidden under it
--- (customData.gzLayer); `fromScene` still leaves such a picture out and the
--- strokes come back shown at the next save. The owner, 2026-11-17: Memos'
--- note view shows the saved picture, texture and all; only its editor
--- draws from the strokes, and there they must stay editable.)

-- ------------------------------------------------------------ writing tools

--- The writing tools (as on the Kindle Scribe): how each draws. `scale`:
--- its width against the pen's at the same thickness; `lo`..`hi`: the
--- radius from the lightest to the heaviest press (`curve`: pressure raised
--- to it first: the fountain pen stays thin until you press, then swells);
--- `flat`: no pressure; `gray`: its ink on the screen (0 black … 255 paper),
--- painted only where it darkens, so it never lightens ink under it;
--- `opacity`: Memos' for it. A stroke keeps its tool (`kind`; nil: the pen).
--- `tilt`: what laying the pen over does (Sketch.tilt, 0 upright … 1 on its
--- side): `width`, how many times as wide the line is with the pen right
--- over. The
--- pencil shades with the side of its lead (wide and soft); the marker's
--- chisel tip gives a broader line; the pen, the fountain pen and the
--- highlighter write the same at any angle, as theirs do.
Sketch.TOOL_IDS = { "pen", "fountain", "marker", "pencil", "shader", "highlighter" }
--- The pen button's own (the Kindle Scribe's order); the highlighter has a button to itself.
Sketch.PEN_IDS = { "pen", "fountain", "marker", "pencil", "shader" }
Sketch.TOOL_STYLE = {
    pen = { icon = "pen", scale = 1, lo = 0.4, hi = 1.6 },
    -- (grain: drawn as graphite on the paper's tooth, see Sketch.grain; `gray` is the tone it reads as)
    -- (scale: wider than the pen's line. At 0.7 a pencil line at Fine to Medium was two or three
    -- pixels across: too thin for its grain to show, a faint hairline once the picture was
    -- shown smaller than the Kindle's screen, as in Memos; the owner, 2026-11-17)
    pencil = { icon = "pencil", scale = 1.3, lo = 0.75, hi = 1.2, gray = 0x60, opacity = 70, grain = true,
        tilt = { width = 4 } },
    fountain = { icon = "fountain", scale = 1, lo = 0.15, hi = 2.8, curve = 1.6 },
    marker = { icon = "marker", scale = 1.9, flat = true, tilt = { width = 2 } }, -- (a felt tip: black, as wide all along; broader laid over)
    highlighter = { icon = "highlighter", scale = 3.5, flat = true, gray = 0xC8, opacity = 35, tint = 0.55 },
    -- (the shader, as the Scribe Colorsoft's: a broad, soft wash in the pen's colour for shading and
    -- backgrounds; each stroke over it makes it a shade deeper, down to `floor`, `step` at a time)
    shader = { icon = "shader", scale = 5, flat = true, gray = 0xE6, opacity = 20, shade = true, step = 0x1A, floor = 0x80, tint = 0.3 },
}
-- (`tint`: how strongly a grey tool's colour shows on a colour screen, laid over what's under it;
-- the pencil's specks are the colour itself)
Sketch.TOOL_STYLE.pencil.tint = 1

--- What the pen's shortcut (side) button switches to while it's held:
--- "eraser" (as on the Scribe out of the box) or a writing tool (Settings →
--- Notes → Pen's shortcut button; `sketch.shortcut`).
Sketch.SHORTCUTS = { "eraser", "pen", "pencil", "fountain", "marker", "shader", "highlighter" }
function Sketch.shortcutTool(sk)
    local v = sk and sk.shortcut
    if v == "eraser" or Sketch.TOOL_STYLE[v] then return v end
    return "eraser"
end

--- Memos' own strokes that none of the writing tools above draws (scene
--- format versions 2 and 3; kept apart from TOOL_STYLE: they're never in
--- hand here, and never written as customData.gzTool). A stroke is one by a
--- field of its element (Sketch.toolOf), which goes back to Memos with it.
--- Both are as wide as Memos draws them, to the pixel: `width` on such a
--- stroke is the thickness that gives its full width (Sketch.widthAcross),
--- and each point's third number the share of it there (so `lo` 0, `hi` 1).
---   * `highlight` (`highlight: true`): its highlighter. One even band,
---     4 + 8 × strokeWidth across, whatever the pressure; the page under it is
---     multiplied by its colour at half strength, so ink under it stays as dark
---     (gzreader_drawshapes.lua paints it; it has no grey of its own here).
---   * `drawn` (`asDrawn: true`): what its part eraser leaves of a stroke. The
---     points are the finished line, each with the share (0 to 1) of half the
---     full width there: drawn through them as stored, in the stroke's ink.
Sketch.MEMOS_STYLE = {
    highlight = { icon = "highlighter", scale = 1, lo = 0, hi = 1 },
    drawn = { icon = "pen", scale = 1, lo = 0, hi = 1 },
}

--- A tool's style (unknown: the pen's).
function Sketch.toolStyle(kind) return Sketch.TOOL_STYLE[kind or "pen"] or Sketch.MEMOS_STYLE[kind] or Sketch.TOOL_STYLE.pen end

--- The thickness (a stroke's `width` here) whose line is `across` scene units
--- wide at full weight, for a tool without a scale of its own: Sketch.radiusFor
--- of it is half of `across`, in pixels.
function Sketch.widthAcross(across) return (across / Drawing.SPEED_WIDTH - 2) / 3 end

--- The ink's radius for tool `kind`, from the pen's radius `r` at the chosen
--- thickness and the point's weight `w` (0..1, nil: no pressure).
--- `t` (Sketch.tilt): how far the pen was laid over there, for a tool that widens with it.
function Sketch.toolRadius(kind, r, w, t)
    local st = Sketch.toolStyle(kind)
    local base = r * st.scale
    if t and t > 0 and st.tilt and st.tilt.width then base = base * (1 + (st.tilt.width - 1) * math.min(1, t)) end
    if st.flat or not w then return math.max(1, math.floor(base + 0.5)) end
    local wc = st.curve and (w ^ st.curve) or w
    return math.max(1, math.floor(base * (st.lo + (st.hi - st.lo) * wc) + 0.5))
end

--- The tool a stroke from Memos was drawn with: ours (customData.gzTool);
--- else what Memos itself says it is, its highlighter's (`highlight`:
--- Sketch.MEMOS_STYLE; looked at before the guess below, which took one for a
--- pen or a pencil); else a see-through one is a highlighter (opacity ≤ 50) or
--- a pencil (< 100); else the pen. A pen's line that Memos stored as drawn
--- (`asDrawn`: what its part eraser left of it, of a line drawn here too) is
--- drawn that way (Sketch.MEMOS_STYLE): its points say how wide it is.
function Sketch.toolOf(el)
    if type(el) ~= "table" then return nil end
    local cd = el.customData
    local id = type(cd) == "table" and cd.gzTool
    local ours = id and Sketch.TOOL_STYLE[id] and id or nil
    if ours and ours ~= "pen" then return ours end
    if el.highlight == true then return "highlight" end
    if not ours then
        local o = tonumber(el.opacity) or 100
        if o <= 50 then return "highlighter" end
        if o < 100 then return "pencil" end
    end
    if el.asDrawn == true then return "drawn" end
    return nil
end

--- A stroke of Memos' own (Sketch.MEMOS_STYLE) as it's drawn here: as wide
--- as Memos draws its element `el`, and at each point the share of that width
--- it has there (all of it, unless the stroke is stored as drawn).
function Sketch.memosStroke(st, el)
    if not Sketch.MEMOS_STYLE[st.kind or ""] or type(el) ~= "table" then return st end
    st.width = Sketch.widthAcross(Drawing.strokeDiameter(el.strokeWidth, st.kind == "highlight"))
    local drawn = el.asDrawn == true and type(el.points) == "table"
    for j, p in ipairs(st.points) do
        local q = drawn and el.points[j]
        p[3] = type(q) == "table" and math.max(0, math.min(1, tonumber(q[3]) or 1)) or 1
    end
    return st
end

--- On the page, and not on something laid over it (`holes`: the toolbar,
--- the page buttons, an open panel; screen rectangles { x, y, w, h }).
function Sketch:inCanvas(x, y)
    local c = self.canvas
    if not (x >= c.x and y >= c.y and x < c.x + c.w and y < c.y + c.h) then return false end
    for _i, r in ipairs(self.holes or {}) do
        if x >= r.x and y >= r.y and x < r.x + r.w and y < r.y + r.h then return false end
    end
    -- (something laid over every drawing for a while: the voice note's bubble, gzreader_voicebubble.lua)
    local e = Sketch.extra_hole
    if e and x >= e.x and y >= e.y and x < e.x + e.w and y < e.y + e.h then return false end
    return true
end

--- True while finger contacts are ignored: the pen near, or just gone.
function Sketch:palmGuard(now)
    if not self.pen_only then return false end
    local p = self.pen
    if p.near and p.last and now - p.last > Sketch.PEN_TIMEOUT then p.near = false; p.left = p.last end
    if p.near then return true end
    return p.left ~= nil and now - p.left < Sketch.PEN_GRACE
end

local function isPen(self, s)
    return s.tool == Sketch.TOOL_PEN or s.tool == Sketch.TOOL_ERASER
        or (self.pen_slot ~= nil and s.slot == self.pen_slot)
end

--- Strokes still showing.
function Sketch:live()
    local out = {}
    for _i, st in ipairs(self.strokes) do if not st.gone then out[#out + 1] = st end end
    return out
end

--- The text boxes on the page (not taken off).
function Sketch:liveTexts()
    local out = {}
    for _i, el in ipairs(self.texts) do if not self.text_gone[el] then out[#out + 1] = el end end
    return out
end

--- The text box at canvas point (x, y), top one first, and which part:
--- "resize" (its corner handle) or "move". nil when there's none.
function Sketch:textAt(x, y)
    local DrawText = require("gzreader_drawtext")
    local live = self:liveTexts()
    local function toCanvas(sx, sy) return self:toCanvas(sx, sy) end
    for i = #live, 1, -1 do
        local part = DrawText.partAt(DrawText.rect(live[i], toCanvas), x, y, self.text_handle)
        if part then return live[i], part end
    end
end

local function textChanged(self, el, before)
    local DrawText = require("gzreader_drawtext")
    self.history[#self.history + 1] = { kind = "text", el = el, before = before, after = DrawText.snap(el, self.text_gone[el]) }
    self.redone = {}
end

--- A new text box (gzreader_drawtext.lua's element) on the page; Undo takes it off.
function Sketch:addText(el)
    self.texts[#self.texts + 1] = el
    self.text_gone[el] = nil
    textChanged(self, el, { gone = true, x = el.x, y = el.y, width = el.width, height = el.height, text = el.text })
end

--- A box's `fields` (text, x, y, width, height) changed; Undo puts them back.
function Sketch:changeText(el, fields)
    local before = require("gzreader_drawtext").snap(el, self.text_gone[el])
    for k, v in pairs(fields) do el[k] = v end
    textChanged(self, el, before)
end

--- Writing turned into text (gzreader_handwriting.lua): the `strokes` go, and
--- box `el` is put on the page (a new one) or given `fields` (text, height…);
--- one Undo brings the writing back as it was.
function Sketch:convertWriting(strokes, el, fields)
    local DrawText = require("gzreader_drawtext")
    local known = false
    for _i, t in ipairs(self.texts) do if t == el then known = true end end
    local before = known and DrawText.snap(el, self.text_gone[el])
        or { gone = true, x = el.x, y = el.y, width = el.width, height = el.height, text = el.text }
    if not known then self.texts[#self.texts + 1] = el end
    self.text_gone[el] = nil
    for k, v in pairs(fields or {}) do el[k] = v end
    for _i, st in ipairs(strokes) do st.gone = true end
    self.history[#self.history + 1] = { kind = "convert", strokes = strokes, el = el, before = before,
        after = DrawText.snap(el, self.text_gone[el]) }
    self.redone = {}
    self.selection = nil
end

--- A box taken off the page; Undo brings it back.
function Sketch:removeText(el)
    local before = require("gzreader_drawtext").snap(el, self.text_gone[el])
    self.text_gone[el] = true
    textChanged(self, el, before)
end

--- Nothing on the page: no strokes, no shapes or text (its paper doesn't count).
function Sketch:isEmpty()
    if #self:live() > 0 then return false end
    if #self:liveTexts() > 0 then return false end
    for _i, el in ipairs(self.locked) do
        if not (self.base and require("gzreader_notepaper").isBackground(self.base, el)) then return false end
    end
    return true
end

--- The page's paper: one of `gzreader_notepaper.lua`'s ids, "blank", or
--- "other" (a picture under the drawing that isn't one of them).
function Sketch:paper()
    local key = tostring(self.base) .. ":" .. tostring(self.paper_changes)
    if self._paper_key == key then return self._paper_id end
    local id = self:paperNow()
    self._paper_key, self._paper_id = key, id
    return id
end

function Sketch:paperNow()
    local Notepaper = require("gzreader_notepaper")
    local bg = self.base and Notepaper.background(self.base)
    if not bg then return "blank" end
    return Notepaper.idOf(self.base, bg) or "other"
end

--- Fits the page (its shapes, pictures and strokes) to the canvas again, at
--- most `max_per_unit` screen pixels a unit, with a margin; the strokes
--- move with it.
function Sketch:refit()
    local scene_pts = {}
    for i, st in ipairs(self.strokes) do
        local pts = {}
        for j, p in ipairs(st.points) do local x, y = self:toScene(p[1], p[2]); pts[j] = { x, y, p[3], p[4], p[5] } end
        scene_pts[i] = pts
    end
    local minX, minY, maxX, maxY
    local function grow(x, y)
        minX, minY = math.min(minX or x, x), math.min(minY or y, y)
        maxX, maxY = math.max(maxX or x, x), math.max(maxY or y, y)
    end
    for _i, el in ipairs(self.locked) do
        local x, y = tonumber(el.x) or 0, tonumber(el.y) or 0
        grow(x, y); grow(x + (tonumber(el.width) or 0), y + (tonumber(el.height) or 0))
    end
    for i, st in ipairs(self.strokes) do
        if not st.gone then for _j, p in ipairs(scene_pts[i]) do grow(p[1], p[2]) end end
    end
    if not minX then return end
    local margin = Sketch.PADDING
    local c = self.canvas
    local fit = math.min((c.w - 2 * margin) / math.max(1, maxX - minX), (c.h - 2 * margin) / math.max(1, maxY - minY))
    self.per_unit = math.max(0.05, math.min(self.max_per_unit or self.per_unit, fit))
    -- (in the middle across, at the top)
    self.ox, self.oy = minX - (c.w / self.per_unit - (maxX - minX)) / 2, minY - margin / self.per_unit
    for i, st in ipairs(self.strokes) do
        for j, p in ipairs(scene_pts[i]) do local x, y = self:toCanvas(p[1], p[2]); st.points[j] = { x, y, p[3], p[4], p[5] } end
    end
    self.fit, self.zoomed = { per_unit = self.per_unit, ox = self.ox, oy = self.oy }, false
end

-- ------------------------------------------------------------- zoom

--- The view the page has when it isn't zoomed (refit's, or as it was made).
function Sketch:fitView()
    return self.fit or { per_unit = self.max_per_unit or self.per_unit, ox = 0, oy = 0 }
end

--- Moves the view to `per_unit`, `ox`, `oy`; the strokes (kept in canvas
--- pixels) move with it, each point in place (toScene with the old view,
--- then toCanvas with the new: the same numbers as before). A pinch or a
--- pan does this at every step, and made two new tables for every point of
--- the page each time: on a full page hundreds of thousands, and pauses
--- to collect them on a Kindle with little memory.
function Sketch:setView(per_unit, ox, oy)
    local opu, oox, ooy = self.per_unit, self.ox, self.oy
    self.per_unit, self.ox, self.oy = per_unit, ox, oy
    for _i, st in ipairs(self.strokes) do
        for _j, p in ipairs(st.points) do
            local sx, sy = p[1] / opu + oox, p[2] / opu + ooy
            p[1], p[2] = (sx - ox) * per_unit, (sy - oy) * per_unit
        end
        st._hit = nil -- (its boxes for the eraser, Sketch.hitIndex: made again where it is now)
    end
end

--- Back to the page's fitted view (before saving: the picture is made from what's on screen).
function Sketch:unzoom()
    if not self.zoomed then return false end
    local f = self:fitView()
    self:setView(f.per_unit, f.ox, f.oy)
    self.zoomed = false
    return true
end

--- Zoomed by `scale` around canvas point (fx, fy), which ends up at (tx, ty)
--- (a pinch: the fingers' middle at the start and at the end). Never smaller
--- than the fitted page (near it: back to it), at most MAX_ZOOM times it, and
--- never moved off the page. Returns the zoom now (1: fitted).
function Sketch:zoomBy(scale, fx, fy, tx, ty)
    local f = self:fitView()
    local pu = math.max(f.per_unit, math.min(f.per_unit * Sketch.MAX_ZOOM, self.per_unit * scale))
    if pu <= f.per_unit * 1.03 then
        self:unzoom()
        return 1
    end
    local sx, sy = self:toScene(fx, fy)
    local ox, oy = sx - tx / pu, sy - ty / pu
    -- (the window stays on the page: within the fitted view)
    local c = self.canvas
    ox = math.max(f.ox, math.min(f.ox + c.w / f.per_unit - c.w / pu, ox))
    oy = math.max(f.oy, math.min(f.oy + c.h / f.per_unit - c.h / pu, oy))
    self:setView(pu, ox, oy)
    self.zoomed = true
    return pu / f.per_unit
end

--- The zoom now (1: the fitted page).
function Sketch:zoom() return self.per_unit / self:fitView().per_unit end

--- Puts the page on paper `id` (`gzreader_notepaper.lua`; "blank": none),
--- in place of its paper if it had one, and fits it to the canvas again.
function Sketch:setPaper(id)
    local Notepaper = require("gzreader_notepaper")
    if not self.base then self.base = Drawing.newScene() end
    local base = self.base
    local old = Notepaper.background(base)
    if old then
        for i, el in ipairs(base.elements) do if el == old then table.remove(base.elements, i); break end end
        for i, el in ipairs(self.locked) do if el == old then table.remove(self.locked, i); break end end
        if type(base.files) == "table" and old.fileId then base.files[old.fileId] = nil end
    end
    local el, file_id, file = Notepaper.element(id)
    if el then
        base.files = type(base.files) == "table" and base.files or {}
        base.files[file_id] = file
        table.insert(base.elements, 1, el)
        table.insert(self.locked, 1, el)
    end
    self.paper_changes = (self.paper_changes or 0) + 1
    self:refit()
    return true
end

--- Puts a picture on the page, as memos' drawing sheet places one: an
--- `image` element `w` x `h` (scene units) centred on scene point (cx, cy),
--- its pixels a file of the scene (`data_url`, `mime`). It's kept like
--- memos' own pictures (shown, under the ink, not changed here); undo takes
--- it off. Returns the element.
function Sketch:addPicture(data_url, mime, w, h, cx, cy, now, no_history)
    if not self.base then self.base = Drawing.newScene() end
    local base = self.base
    base.files = type(base.files) == "table" and base.files or {}
    local file_id = Drawing.randomId()
    base.files[file_id] = { mimeType = mime or "image/jpeg", id = file_id, dataURL = data_url, created = now or (os.time() * 1000) }
    local el = {
        id = Drawing.randomId(), type = "image", x = cx - w / 2, y = cy - h / 2, width = w, height = h,
        angle = 0, strokeColor = "transparent", backgroundColor = "transparent", strokeWidth = 1, opacity = 100,
        isDeleted = false, groupIds = Drawing.list(), boundElements = Drawing.list(), seed = Drawing.randomSeed(),
        locked = false, fileId = file_id, status = "saved", scale = Drawing.list({ 1, 1 }),
        version = 1, versionNonce = Drawing.randomSeed(), updated = now or (os.time() * 1000),
    }
    base.elements = base.elements or Drawing.list()
    base.elements[#base.elements + 1] = el
    self.locked[#self.locked + 1] = el
    if not no_history then
        self.history[#self.history + 1] = { kind = "picture", el = el, strokes = {} }
        self.redone = {}
    end
    return el
end

Sketch.PICTURE_SHARE = 0.6 -- a picture placed at most this share of the page shown, across and down
Sketch.PICTURE_STEP = 24 -- several pictures fan out by this (scene units), as memos' drawing sheet does

--- Where pictures go and how big (scene units): `n` pictures, each { w, h }
--- pixels, centred on the middle of what's shown (fanned out a step down and
--- to the right each, as memos' drawing sheet places several), each at most
--- PICTURE_SHARE of the page shown and never bigger than its own pixels.
--- Returns { { cx, cy, w, h } }.
function Sketch.placePictures(sizes, view)
    local out = {}
    local n = #sizes
    for i, sz in ipairs(sizes) do
        local pw, ph = math.max(1, sz.w or 1), math.max(1, sz.h or 1)
        local fit = math.min(1, view.w * Sketch.PICTURE_SHARE / pw, view.h * Sketch.PICTURE_SHARE / ph)
        local off = (i - (n + 1) / 2) * Sketch.PICTURE_STEP
        out[i] = { cx = view.cx + off, cy = view.cy + off, w = pw * fit, h = ph * fit }
    end
    return out
end

local function dropPicture(self, el)
    for i, x in ipairs(self.base and self.base.elements or {}) do if x == el then table.remove(self.base.elements, i); break end end
    for i, x in ipairs(self.locked) do if x == el then table.remove(self.locked, i); break end end
end

local function putPicture(self, el)
    self.base.elements[#self.base.elements + 1] = el
    self.locked[#self.locked + 1] = el
end

--- A scene point in canvas pixels, and back.
function Sketch:toCanvas(sx, sy) return (sx - self.ox) * self.per_unit, (sy - self.oy) * self.per_unit end
function Sketch:toScene(cx, cy) return cx / self.per_unit + self.ox, cy / self.per_unit + self.oy end

--- The pen's widths (memos' stroke widths: its own are 1, 2 and 4; any number draws).
Sketch.WIDTHS = { 0.5, 1, 2, 4, 7 }

-- The five buttons name sizes. Keep the chosen nib width in scene units
-- so zoom, replay and the eraser use the same size as the original stroke.
local nibWidths = {
    fountain = { [0.5]=0.5, [1]=1, [2]=2, [4]=3.5, [7]=5.5 },
    marker = { [0.5]=0.5, [1]=1, [2]=2, [4]=3.5, [7]=6 },
    pencil = { [0.5]=0.5, [1]=1.2, [2]=2.5, [4]=4, [7]=7 },
    shader = { [0.5]=0.5, [1]=1, [2]=2, [4]=3.5, [7]=5.5 },
}
local sizeIndex = {}
for i, size in ipairs(Sketch.WIDTHS) do sizeIndex[size] = i end

function Sketch.nibWidth(kind, size, sk)
    local widths = nibWidths[kind]
    local width = widths and widths[size] or size
    -- Fitting a ruled sheet on a small screen can round adjacent nibs
    -- to the same radius. Allow one pixel per step at page fit, independent
    -- of zoom. Don't enlarge ink indefinitely on oversized imported pages.
    local i = sizeIndex[size]
    if sk and i then
        local unit = (sk.fit and sk.fit.per_unit) or sk.max_per_unit or sk.per_unit
        local minWidth = Sketch.widthAcross((2 * i - 1) / math.max(0.9, unit or Drawing.SCREEN_PER_UNIT))
        width = math.max(width, math.ceil(minWidth * 10) / 10)
    end
    return width
end

local function snapWidth(w)
    w = tonumber(w) or 2
    return math.max(0.25, math.min(12, w))
end

--- A sketch of an existing drawing (a memos scene), to go on with it. It's
--- scaled down to fit the canvas if it's bigger (never up: `opts.per_unit`
--- at most) and placed at its top left with a margin. Its pen strokes can be
--- rubbed out like new ones; everything else (shapes, text, pictures made in
--- memos) is kept as it is (`locked`). Strokes left alone go back unchanged.
function Sketch.fromScene(scene, opts)
    local self = Sketch.new(opts)
    self.base = scene
    local b = Drawing.bounds(scene)
    if not b then return self end
    local margin = Sketch.PADDING
    local c = self.canvas
    if b.x >= 0 and b.y >= 0 and (b.x + b.w) * self.per_unit <= c.w and (b.y + b.h) * self.per_unit <= c.h then
        -- (it fits where it was drawn, at full size: a drawing made here comes back as it was)
        self.ox, self.oy = 0, 0
    else
        local fit = math.min((c.w - 2 * margin) / math.max(1, b.w), (c.h - 2 * margin) / math.max(1, b.h))
        self.per_unit = math.max(0.05, math.min(self.per_unit, fit))
        -- (in the middle across, at the top)
        self.ox, self.oy = b.x - (c.w / self.per_unit - b.w) / 2, b.y - margin / self.per_unit
        -- (and this is the view to come back to: a pinch is measured from it, and
        -- never smaller than it; without it, a page that didn't fit at full size
        -- (a journal's drawing under its prompt) was taken for zoomed out, and
        -- couldn't be pinched bigger or moved with a finger)
        self.fit = { per_unit = self.per_unit, ox = self.ox, oy = self.oy }
    end
    for _i, el in ipairs(Drawing.liveElements(scene)) do
        if el.type == "freedraw" and type(el.points) == "table" and #el.points > 0 then
            local pts = {}
            local tilts = type(el.customData) == "table" and type(el.customData.gzTilt) == "table"
                and #el.customData.gzTilt == #el.points and el.customData.gzTilt or nil
            local lean = tilts and type(el.customData.gzLean) == "table"
                and #el.customData.gzLean == #el.points and el.customData.gzLean or nil
            for _j, p in ipairs(el.points) do
                local cx, cy = self:toCanvas((el.x or 0) + (p[1] or 0), (el.y or 0) + (p[2] or 0))
                -- (drawn with a pen's pressure, here or in Memos: each point's weight)
                -- (and how far the pen was laid over there, for a stroke drawn here: customData.gzTilt)
                pts[#pts + 1] = { cx, cy, el.simulatePressure == false and tonumber(p[3]) or nil, tilts and tonumber(tilts[_j]) or nil,
                    lean and tonumber(lean[_j]) or nil }
            end
            local kind = Sketch.toolOf(el)
            if Sketch.toolStyle(kind).grain and tonumber(el.opacity) == 0 then
                -- (hidden under a picture of the pencil's ink by a few beta builds: shown again)
                el.opacity = Sketch.toolStyle(kind).opacity
            end
            -- (Memos is given the tool's own width: the thickness chosen is that over its scale)
            local cd = type(el.customData) == "table" and el.customData or {}
            local width = snapWidth((tonumber(el.strokeWidth) or 2) / Sketch.toolStyle(kind).scale)
            if el.strokeWidth == 12 and kind == cd.gzTool and tonumber(cd.gzWidth) then width = snapWidth(cd.gzWidth) end
            local tooth = kind == "pencil" and tonumber(cd.gzGrain) or nil
            -- (asked about by the pen pal: the id of its answer, gzreader_drawask.lua)
            local ask = type(el.customData) == "table" and el.customData.gzAsked or nil
            self.strokes[#self.strokes + 1] = { points = pts, width = width, color = Sketch.inkColor(el.strokeColor), el = el, kind = kind, ask = ask, tooth = tooth }
        elseif el.type == "image" and type(el.customData) == "table" and el.customData.gzLayer then
            -- (the picture of the pencil's ink made for Memos at the last save: made again
            -- from the strokes at the next, so neither shown nor kept; no longer made, see above)
            self.layer_files[el.fileId or ""] = true
        elseif el.type == "text" and type(el.text) == "string" then
            -- (a text box, here or from memos: moved, resized and typed in like a new one)
            self.texts[#self.texts + 1] = el
            self.base_texts[el] = true
        else
            self.locked[#self.locked + 1] = el
        end
    end
    -- (Memos' own highlighter, and strokes it stored as drawn: at the widths Memos draws them)
    for _i, st in ipairs(self.strokes) do Sketch.memosStroke(st, st.el) end
    return self
end

-- ------------------------------------------------------------------ input

--- The page's paper on the canvas (canvas pixels), or nil on a blank page:
--- strokes stay on the paper.
function Sketch:pageRect()
    local key = tostring(self.base) .. ":" .. self.per_unit .. ":" .. self.ox .. ":" .. self.oy .. ":" .. tostring(self.paper_changes)
    if self._page_key == key then return self._page end
    local bg = self.base and require("gzreader_notepaper").background(self.base)
    local rect
    if bg then
        local x1, y1 = self:toCanvas(tonumber(bg.x) or 0, tonumber(bg.y) or 0)
        local x2, y2 = self:toCanvas((tonumber(bg.x) or 0) + (tonumber(bg.width) or 0), (tonumber(bg.y) or 0) + (tonumber(bg.height) or 0))
        rect = { x = x1, y = y1, w = x2 - x1, h = y2 - y1 }
    end
    self._page, self._page_key = rect, key
    return rect
end

--- `rect` less `inset` on every side (a stroke's ink stays on the paper).
local function inset(rect, d)
    return { x = rect.x + d, y = rect.y + d, w = math.max(0, rect.w - 2 * d), h = math.max(0, rect.h - 2 * d) }
end
local function inRect(r, x, y) return x >= r.x and y >= r.y and x <= r.x + r.w and y <= r.y + r.h end

--- Where the line from `a` (on the page) to `b` (off it) leaves `r`.
function Sketch.edgePoint(r, a, b)
    local t = 1
    local dx, dy = b[1] - a[1], b[2] - a[2]
    if dx > 0 and b[1] > r.x + r.w then t = math.min(t, (r.x + r.w - a[1]) / dx) end
    if dx < 0 and b[1] < r.x then t = math.min(t, (r.x - a[1]) / dx) end
    if dy > 0 and b[2] > r.y + r.h then t = math.min(t, (r.y + r.h - a[2]) / dy) end
    if dy < 0 and b[2] < r.y then t = math.min(t, (r.y - a[2]) / dy) end
    t = math.max(0, t)
    return a[1] + dx * t, a[2] + dy * t
end

--- Use the same pressure and tilt for live width and pencil grain as
--- strokeSegments uses to repaint the saved points.
local function putPoint(self, st, x, y, w, t, angle, out)
    local pts = st.points
    local a = pts[#pts] or { x, y }
    pts[#pts + 1] = { x, y, w, t, angle }
    if w and a[3] then w = (a[3] + w) / 2 end
    if t and a[4] then t = (a[4] + t) / 2 end
    local r = Sketch.toolRadius(st.kind, self:radius(st.width), w, t)
    local c = self.canvas
    out.segments[#out.segments + 1] = { a[1] + c.x, a[2] + c.y, x + c.x, y + c.y, r,
        st.color, Sketch.toolStyle(st.kind).gray, Sketch.grainDensity(st.kind, w, t), st, t, angle }
end

--- Signed height of the circular arc over the newest chord, estimated
--- from three pen samples. A sharp turn or uneven spacing is unreliable.
--- A short quadratic through this midpoint stays within three pixels.
local function arcHeight(prev, a, dx, dy, len2)
    if not prev then return 0 end
    local u, v = a[1] - prev[1], a[2] - prev[2]
    local old2 = u * u + v * v
    if old2 < len2 / 4 or old2 > len2 * 4 then return 0 end
    local dot = dx * u + dy * v
    if dot <= 0 or 4 * dot * dot <= old2 * len2 then return 0 end -- 60 degrees or more
    local sin_half = (u * dy - v * dx) / math.sqrt(old2 * (old2 + len2 + 2 * dot))
    local h = math.sqrt(len2) * sin_half / (2 * (1 + math.sqrt(1 - sin_half * sin_half)))
    if math.abs(h) < 0.6 then return 0 end
    return math.max(-3, math.min(3, h))
end

--- Fill a sparse gap in this frame. Never hold back a tip or replace
--- already visible ink. Store the same points that erasing and zoom use.
local function between(self, contact, a, cx, cy, out, page)
    local dx, dy = cx - a[1], cy - a[2]
    local len2 = dx * dx + dy * dy
    if len2 < 64 or len2 > 120 * 120 then return end
    local h = arcHeight(contact.previous_sample, a, dx, dy, len2)
    local st, w, t = contact.stroke, contact.weight, contact.tilt
    local n = math.ceil(math.sqrt(math.abs(h) / 0.5))
    if (w and a[3] and w ~= a[3]) or (t and a[4] and t ~= a[4]) then
        local base = self:radius(st.width)
        local change = Sketch.toolRadius(st.kind, base, w, t) - Sketch.toolRadius(st.kind, base, a[3], a[4])
        n = math.max(n, math.abs(change))
    end
    if n < 2 then return end
    local len = math.sqrt(len2)
    n = math.min(n, 4, math.floor(len / 4))
    for i = 1, n - 1 do
        local f = i / n
        local offset = 4 * f * (1 - f) * h / len
        local x, y = a[1] + dx * f + dy * offset, a[2] + dy * f - dx * offset
        if x >= 0 and y >= 0 and x < self.canvas.w and y < self.canvas.h and (not page or inRect(page, x, y)) then
            local weight = w and a[3] and a[3] + f * (w - a[3]) or w
            local tilt = t and a[4] and a[4] + f * (t - a[4]) or t
            local angle = contact.angle
            if angle and a[5] then angle = a[5] + f * (angle - a[5]) end
            putPoint(self, st, x, y, weight, tilt, angle, out)
        end
    end
end

local function appendPoint(self, contact, cx, cy, out, page)
    local pts = contact.stroke.points
    local last = pts[#pts]
    if last and math.abs(cx - last[1]) < Sketch.MIN_STEP and math.abs(cy - last[2]) < Sketch.MIN_STEP then return end
    if contact.smooth then
        if last then between(self, contact, last, cx, cy, out, page) end
        contact.previous_sample = last -- also resets when re-entering the paper
    end
    putPoint(self, contact.stroke, cx, cy, contact.weight, contact.tilt, contact.angle, out)
end

--- A drawing contact at screen (x, y). On paper, the stroke stays on it: it
--- ends where it leaves the paper, and starts again where it comes back.
local function addPoint(self, contact, x, y, out)
    local cx, cy = x - self.canvas.x, y - self.canvas.y
    local page = self:pageRect()
    if page then
        page = inset(page, self:radius(contact.width))
        local inside = inRect(page, cx, cy)
        local prev = contact.prev
        contact.prev = { cx, cy, inside }
        if not inside then
            if prev and prev[3] and contact.stroke then
                -- leaving the paper: up to its edge, and that piece is done
                local ex, ey = Sketch.edgePoint(page, prev, { cx, cy })
                appendPoint(self, contact, ex, ey, out, page)
                contact.pieces[#contact.pieces + 1] = contact.stroke
                self.strokes[#self.strokes + 1] = contact.stroke
                contact.stroke = nil
            end
            if contact.stroke and #contact.stroke.points == 0 then contact.stroke = nil end -- (begun off the paper)
            return
        end
        if not contact.stroke then
            contact.stroke = { points = {}, width = contact.width, color = contact.color, kind = contact.writing, tooth = contact.tooth }
            -- (the text tool's Write: writing to be turned into text, gzreader_handwriting.lua)
            if self.hw then contact.stroke.hw = true end
            if prev and not prev[3] then
                -- back on the paper: from its edge
                local ex, ey = Sketch.edgePoint(page, { cx, cy }, prev)
                appendPoint(self, contact, ex, ey, out, page)
            end
        end
    end
    appendPoint(self, contact, cx, cy, out, page)
end

local function distToSegment(px, py, ax, ay, bx, by)
    local dx, dy = bx - ax, by - ay
    local len2 = dx * dx + dy * dy
    local t = len2 > 0 and math.max(0, math.min(1, ((px - ax) * dx + (py - ay) * dy) / len2)) or 0
    local qx, qy = ax + t * dx - px, ay + t * dy - py
    return math.sqrt(qx * qx + qy * qy)
end
Sketch.distToSegment = distToSegment

--- The stroke's hit index (Sketch.hitIndex) when it's still right for its points, or nil (not made again here).
local function freshHit(st)
    local h, pts = st._hit, st.points
    if not h or h.pts ~= pts then return nil end
    local n = #pts
    if n == 0 or h.n ~= n then return nil end
    local first, last = pts[1], pts[n]
    if h.fx == first[1] and h.fy == first[2] and h.lx == last[1] and h.ly == last[2] then return h end
    return nil
end

--- The live stroke under canvas point (x, y) within `reach` pixels, or nil.
--- The canvas rectangle stroke `st` is drawn in ({ x0, y0, x1, y1 }, a little over: as wide as its tool can make it).
function Sketch:strokeBox(st)
    local r = Sketch.toolRadius(st.kind, self:radius(st.width), 1, 1) + 2 -- (at its widest: pressed, laid over)
    -- (the eraser's index has its points' box already: a rubbed-out stroke's place, and the strokes
    -- around it, without going through every point of each again)
    local h = freshHit(st)
    if h then
        return { x0 = math.floor(h.x0 - r), y0 = math.floor(h.y0 - r), x1 = math.ceil(h.x1 + r), y1 = math.ceil(h.y1 + r) }
    end
    local x0, y0, x1, y1
    for _i, p in ipairs(st.points) do
        x0, y0 = math.min(x0 or p[1], p[1]), math.min(y0 or p[2], p[2])
        x1, y1 = math.max(x1 or p[1], p[1]), math.max(y1 or p[2], p[2])
    end
    if not x0 then return nil end
    return { x0 = math.floor(x0 - r), y0 = math.floor(y0 - r), x1 = math.ceil(x1 + r), y1 = math.ceil(y1 + r) }
end

--- The rectangle around `strokes` (and `area`, when given): what changes on the page when they come or go.
function Sketch:strokesArea(strokes, area)
    for _i, st in ipairs(strokes or {}) do
        local b = self:strokeBox(st)
        if b then
            if area then
                area.x0, area.y0, area.x1, area.y1 = math.min(area.x0, b.x0), math.min(area.y0, b.y0), math.max(area.x1, b.x1), math.max(area.y1, b.y1)
            else
                area = b
            end
        end
    end
    return area
end

--- Where a stroke is, for finding the one under the eraser quickly: its points'
--- box, and a box for each run of HIT_CHUNK points (with the point before it,
--- so each segment is in its run's box). Made when first needed and again
--- whenever the points changed: another table (the lasso), more of them (a
--- stroke still being drawn) or moved (zoom: the first and last move too).
--- (Testing every point of every stroke at each step of the eraser was slow
--- on a full page: hundreds of strokes of hundreds of points.)
Sketch.HIT_CHUNK = 16
function Sketch.hitIndex(st)
    local pts = st.points
    local n = pts and #pts or 0
    if n == 0 then return nil end
    local first, last = pts[1], pts[n]
    local h = freshHit(st)
    if h then return h end
    local K = Sketch.HIT_CHUNK
    h = { pts = pts, n = n, fx = first[1], fy = first[2], lx = last[1], ly = last[2], chunks = {} }
    local X0, Y0, X1, Y1 = math.huge, math.huge, -math.huge, -math.huge
    for c = 1, math.ceil(n / K) do
        local j0, j1 = (c - 1) * K + 1, math.min(n, c * K)
        local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
        for j = math.max(1, j0 - 1), j1 do
            local p = pts[j]
            local px, py = p[1], p[2]
            if px < x0 then x0 = px end
            if px > x1 then x1 = px end
            if py < y0 then y0 = py end
            if py > y1 then y1 = py end
        end
        h.chunks[c] = { j0, j1, x0, y0, x1, y1 }
        if x0 < X0 then X0 = x0 end
        if x1 > X1 then X1 = x1 end
        if y0 < Y0 then Y0 = y0 end
        if y1 > Y1 then Y1 = y1 end
    end
    h.x0, h.y0, h.x1, h.y1 = X0, Y0, X1, Y1
    st._hit = h
    return h
end

function Sketch:strokeAt(x, y, reach)
    for i = #self.strokes, 1, -1 do
        local st = self.strokes[i]
        if not st.gone then
            local r = reach + self:radius(st.width)
            local h = Sketch.hitIndex(st)
            -- (far from the whole stroke, or from a run of its points: not tested point by point)
            if h and x >= h.x0 - r and x <= h.x1 + r and y >= h.y0 - r and y <= h.y1 + r then
                local pts = st.points
                if h.n == 1 then
                    if distToSegment(x, y, pts[1][1], pts[1][2], pts[1][1], pts[1][2]) <= r then return st end
                else
                    for _c, ch in ipairs(h.chunks) do
                        if x >= ch[3] - r and x <= ch[5] + r and y >= ch[4] - r and y <= ch[6] + r then
                            for j = math.max(2, ch[1]), ch[2] do
                                local a, b = pts[j - 1], pts[j]
                                if distToSegment(x, y, a[1], a[2], b[1], b[2]) <= r then return st end
                            end
                        end
                    end
                end
            end
        end
    end
end

local function erase(self, contact, x, y, out)
    local cx, cy = x - self.canvas.x, y - self.canvas.y
    -- along the eraser's way since the last frame, not only where it is now
    local from = contact.last or { cx, cy }
    if #self.texts > 0 or #self.locked > 0 then
        require("gzreader_objecteraser").erase(self, contact, from, cx, cy, out)
    end
    if contact.parts then
        require("gzreader_parteraser").erase(self, contact, from, cx, cy, out)
        contact.last = { cx, cy }
        return
    end
    local steps = math.max(1, math.ceil(math.max(math.abs(cx - from[1]), math.abs(cy - from[2])) / 4))
    for k = 1, steps do
        local px, py = from[1] + (cx - from[1]) * k / steps, from[2] + (cy - from[2]) * k / steps
        local reach = self:radius(self.eraser_width or 4)
        local st = self:strokeAt(px, py, reach)
        while st do
            st.gone = true
            contact.erased[#contact.erased + 1] = st
            if self.selection then self.selection = nil; out.sel_changed = true end
            out.redraw = true
            out.erased = (out.erased or 0) + 1 -- (strokes rubbed out in this frame)
            -- (what changed: only this much of the page needs drawing again)
            out.area = self:strokesArea({ st }, out.area)
            st = self:strokeAt(px, py, reach)
        end
    end
    contact.last = { cx, cy }
end

--- A finger landing at `s` while one other finger is down: the pinch's other
--- finger's slot, or nil. A finger Kindle: the other is drawing, begun within
--- PINCH_WINDOW. A pen Kindle: the other (fingers don't draw there) landed
--- within PINCH_PAIR, and nothing else is down (a hand is three or more).
local function pinchPartner(self, s, now)
    local other, n = nil, 0
    for slot, c in pairs(self.contacts) do
        if slot ~= s.slot and c.kind ~= "tap" then
            n = n + 1
            other = slot
        end
    end
    if n ~= 1 then return nil end
    local oc = self.contacts[other]
    if oc.pen or not oc.inside or oc.palm then return nil end
    if self.pen_only then
        if (oc.kind == "ignore" or oc.kind == "pan") and oc.t0 and now - oc.t0 <= Sketch.PINCH_PAIR then return other end
    elseif oc.kind == "draw" and oc.t0 and now - oc.t0 <= Sketch.PINCH_WINDOW then
        return other
    end
end

local function startContact(self, s, now, out, tilt)
    local pen = isPen(self, s)
    local erasing = s.tool == Sketch.TOOL_ERASER or (pen and self.side_button and Sketch.shortcutTool(self) == "eraser")
    local inside = self:inCanvas(s.x, s.y)
    local c = { x0 = s.x, y0 = s.y, moved = 0, pen = pen, t0 = now, inside = inside, x = s.x, y = s.y }
    if inside and not pen and self.pinch then
        -- a third finger: not a pinch (a hand)
        self.pinch.cancel = true
        c.kind = "ignore"
        self.contacts[s.slot] = c
        return c
    end
    local partner = inside and not pen and pinchPartner(self, s, now)
    if partner then
        local oc = self.contacts[partner]
        if oc.kind == "draw" then
            -- (a finger Kindle: the stroke the first finger began is dropped)
            if self.drawing_slot == partner then self.drawing_slot = nil end
            out.redraw = true
        end
        oc.kind, c.kind = "pinch", "pinch"
        self.pinch = { a = partner, b = s.slot, a0 = { oc.x, oc.y }, b0 = { s.x, s.y }, a1 = { oc.x, oc.y }, b1 = { s.x, s.y }, at = now }
        self.contacts[s.slot] = c
        return c
    end
    if self.pull_zone and s.y < self.pull_zone and not (pen and inside) then
        -- from the top edge (or the top bar): a tap there, or a pull down that opens the quick panel
        c.kind, c.pull = "tap", true
    elseif not inside then
        c.kind = "tap"
    elseif self.read_only or (not erasing and self.tool == "hand") then
        -- the hand: the pen (or a finger) takes hold of the page and moves it
        -- (and a page only to look at, `read_only`: a drawing that can't be read here, shown as
        -- its picture. Whatever tool is in hand moves it, zoomed in; nothing is ever drawn on it)
        c.kind, c.slot = "pan", s.slot
        c.px, c.py, c.at = s.x, s.y, now
    elseif not erasing and self.tool == "text" then
        -- the text tool: a box under the finger or pen moves (its corner: resizes); a tap elsewhere adds one
        local el, part = self:textAt(s.x - self.canvas.x, s.y - self.canvas.y)
        c.kind, c.el, c.part, c.at = "text", el, part, now
        if el then c.orig = { x = el.x, y = el.y, width = el.width, height = el.height } end
    elseif not erasing and self.tool == "sticker" then
        -- the Stickers tool: a tap puts the sticker down there (the pen or a finger) at its usual
        -- size; a drag sets its size, corner to corner, as a shape's (its box follows: Sketch.stickerBox)
        c.kind = "sticker"
    elseif self.pen_only and not pen and self.zoomed then
        -- A pen Kindle, zoomed in: a finger moves the page (a second, at once: a pinch).
        -- Whatever else rests on the screen: only "the first finger down, nothing else
        -- there" could move it before, and a thumb holding the Kindle by its edge was
        -- enough for no finger to (the owner, 2026-11-17).
        c.kind, c.slot = "pan", s.slot
        c.px, c.py, c.at = s.x, s.y, now
    elseif self.pen_only and not pen then
        c.kind = "ignore" -- fingers don't draw on a pen Kindle
        -- (writing on a PDF: a finger's tap, if it lifts without moving, follows the page's links)
        c.link_tap = self.finger_taps or nil
        self.stats.ignored = self.stats.ignored + 1
    elseif self.drawing_slot ~= nil and self.drawing_slot ~= s.slot then
        c.kind = "ignore" -- one stroke at a time
        self.stats.ignored = self.stats.ignored + 1
    elseif not erasing and self.tool == "lasso" then
        -- the lasso: on what's chosen, it's moved (a corner: resized); elsewhere, a loop is drawn (a tap: lets go, or Paste)
        local Lasso = require("gzreader_lasso")
        local cx, cy = s.x - self.canvas.x, s.y - self.canvas.y
        c.kind = "lasso"
        self.drawing_slot = s.slot
        local box = self:selectionBox()
        c.part = box and Lasso.hit(box, cx, cy, self.lasso_handle or 24) or nil
        if c.part then
            -- (the strokes' own box is what moves and grows; the frame is that with a little room around it)
            c.box0, c.pad, c.snap, c.at = self:selectionArea(self.selection), self.lasso_pad or 0, Lasso.snapshot(self.selection.strokes), now
            c.psnap = Sketch.pictureSnapshot(self.selection.pictures)
        else
            c.loop = { { cx, cy } }
        end
    elseif erasing or self.tool == "eraser" then
        c.kind = "erase"
        c.erased, c.texts, c.objects = {}, {}, {}
        if self.erase_parts then c.parts = {} end
        self.drawing_slot = s.slot
        erase(self, c, s.x, s.y, out)
    else
        c.kind = "draw"
        c.color = self.color
        c.pieces = {} -- (on paper: the parts of the stroke on it)
        -- (the writing tool: the pen's own stroke has no kind. On a colour screen the pencil
        -- and the shader take the pen's colour and the highlighter its own; elsewhere both
        -- are nil, and they're grey)
        -- (the pen's shortcut button held: its tool instead of the one in hand)
        local writing = (pen and self.side_button) and Sketch.shortcutTool(self) or self.writing
        local kind = writing ~= "pen" and Sketch.TOOL_STYLE[writing] and writing or nil
        local style = Sketch.toolStyle(kind)
        c.smooth = self.smooth_pen and pen and not self.hw and (not kind or kind == "pencil" or kind == "fountain" or kind == "marker")
        c.writing = kind
        c.color = (kind == "highlighter" and self.hl_color) or (kind ~= "highlighter" and self.color) or nil
        c.width = self.width
        if pen and self.side_button and self.shortcut_width then c.width = self.shortcut_width end
        -- A new pass deposits graphite between the marks of the last one.
        -- Keep the phase with the stroke, including pieces split at the page edge.
        if kind == "pencil" then
            self.grain_phase = ((self.grain_phase or #self.strokes) + 25173) % 65536
            c.tooth = self.grain_phase
        end
        c.stroke = { points = {}, width = c.width, color = c.color, kind = kind, tooth = c.tooth }
        -- (the text tool's Write: writing to be turned into text, gzreader_handwriting.lua)
        if self.hw then c.stroke.hw = true end
        self.drawing_slot = s.slot
        if self.tool == "shape" and Sketch.SHAPE_SET[self.shape or ""] then
            -- a shape: from where the pen lands to where it lifts (drawn then), in the pen's ink
            c.shape, c.writing, c.color = self.shape, nil, self.color
            c.stroke = { points = {}, width = self.width, color = self.color }
            self.contacts[s.slot] = c
            return c
        end
        -- a pen with pressure (and the setting on): the whole stroke has weights (not a highlighter's)
        if self.pressure_on ~= false and pen and s.pressure ~= nil and not style.flat then
            c.pressured = true
            c.weight = Sketch.weight(Sketch.range, s.pressure) or 0.5
        end
        -- …and its tilt, for a tool that does something with it (the pencil, the marker)
        if self.pressure_on ~= false and pen and style.tilt then
            c.tilt = tilt
            c.tilted = c.tilt ~= nil
            if c.tilted and kind == "pencil" then c.angle = pencilAngle(s) end
        end
        addPoint(self, c, s.x, s.y, out)
    end
    self.contacts[s.slot] = c
    return c
end

--- The pinch over (a finger lifted): zoomed (and moved) as the fingers did.
--- The pinch so far, put on the page: zoomed and moved as the fingers have
--- gone since it was last put on (true when the view changed). `final`: the
--- fingers lifted (the small-movement limits are for a whole pinch).
local function applyPinch(self, out, final)
    local p = self.pinch
    local function dist(a, b) return math.sqrt((a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2) end
    local d0, d1 = math.max(1, dist(p.a0, p.b0)), dist(p.a1, p.b1)
    local scale = d1 / d0
    local m0 = { (p.a0[1] + p.b0[1]) / 2, (p.a0[2] + p.b0[2]) / 2 }
    local m1 = { (p.a1[1] + p.b1[1]) / 2, (p.a1[2] + p.b1[2]) / 2 }
    local moved = dist(m0, m1)
    -- (once it has shown on the page, the rest follows however small)
    if not p.live and math.abs(scale - 1) < Sketch.PINCH_MIN and (moved < Sketch.PAN_MIN or not self.zoomed) then return false end
    if not p.live and math.abs(scale - 1) < Sketch.PINCH_MIN then scale = 1 end -- (two fingers dragged: moved, not zoomed)
    if p.live and not final and math.abs(scale - 1) < 0.02 and moved < 4 then return false end
    local cv = self.canvas
    local before = self:zoom()
    local now_zoom = self:zoomBy(scale, m0[1] - cv.x, m0[2] - cv.y, m1[1] - cv.x, m1[2] - cv.y)
    p.a0, p.b0 = { p.a1[1], p.a1[2] }, { p.b1[1], p.b1[2] }
    p.from = p.from or before
    p.live = true
    out.redraw, out.view = true, true
    if final then out.zoom = { from = p.from, to = now_zoom } end
    return true
end

local function endPinch(self, out)
    local p = self.pinch
    for _i, slot in ipairs({ p.a, p.b }) do
        local c = self.contacts[slot]
        if c then c.kind = "ignore" end -- (the other finger, still down, does nothing more)
    end
    if not p.cancel then applyPinch(self, out, true) end
    -- (the fingers lifted: the page drawn properly once, after the quick look at each step)
    if p.live then out.redraw, out.view, out.view_final = true, true, true end
    self.pinch = nil
end

--- One finger on a zoomed page (a pen Kindle: fingers don't draw there)
--- moves the page with it. True when the view changed.
local function applyPan(self, c, out)
    local dx, dy = c.x - c.px, c.y - c.py
    if not c.panning and math.abs(dx) < Sketch.PAN_MIN and math.abs(dy) < Sketch.PAN_MIN then return false end
    if dx == 0 and dy == 0 then return false end
    -- (the first to move is the one that moves the page: a thumb resting at the
    -- screen's edge, or the side of a hand, is another contact and stays still)
    local holder = self.pan_slot ~= nil and self.contacts[self.pan_slot]
    if not (holder and holder.kind == "pan") then self.pan_slot = nil end -- (lifted, or dropped when the pen came)
    if self.pan_slot ~= nil and self.pan_slot ~= c.slot then return false end
    if not c.panning then self.stats.panned = (self.stats.panned or 0) + 1 end
    self.pan_slot = c.slot
    c.panning = true
    local cv = self.canvas
    self:zoomBy(1, c.px - cv.x, c.py - cv.y, c.x - cv.x, c.y - cv.y)
    c.px, c.py = c.x, c.y
    out.redraw, out.view = true, true
    return true
end

--- The lasso's frame as the drag of contact `c` has it now (and, for a corner, the scale and the corner that stays).
local function lassoDrag(c)
    local Lasso = require("gzreader_lasso")
    local pad = c.pad or 0
    local function framed(b) return { x0 = b.x0 - pad, y0 = b.y0 - pad, x1 = b.x1 + pad, y1 = b.y1 + pad } end
    if c.part == "inside" then return framed(Lasso.boxAfter(c.box0, "inside", c.x - c.x0, c.y - c.y0)) end
    local f, ax, ay = Lasso.scaleFor(c.box0, c.part, c.x0, c.y0, c.x, c.y)
    return framed(Lasso.boxAfter(c.box0, c.part, 0, 0, f, ax, ay)), f, ax, ay
end

--- The lasso's contact moved: the loop grows (`out.loop`: its new bits, in
--- screen pixels, to draw), or the chosen strokes' frame follows, a step at
--- a time (`out.sel_preview`; the strokes themselves move when it lifts).
local function lassoMove(self, c, s, now, out)
    if c.part then
        if self.selection and c.moved > self.tap_slop and now - c.at >= Sketch.LIVE_INTERVAL then
            self.selection.preview = lassoDrag(c)
            out.sel_preview = true
            c.at = now
        end
        return
    end
    local cx, cy = s.x - self.canvas.x, s.y - self.canvas.y
    local last = c.loop[#c.loop]
    if math.abs(cx - last[1]) + math.abs(cy - last[2]) >= 3 then
        c.loop[#c.loop + 1] = { cx, cy }
        out.loop = out.loop or {}
        out.loop[#out.loop + 1] = { last[1] + self.canvas.x, last[2] + self.canvas.y, s.x, s.y }
    end
end

--- The lasso's contact lifted.
local function lassoEnd(self, c, out)
    local Lasso = require("gzreader_lasso")
    local sel = self.selection
    if c.part then
        if not sel then return end
        local shown = sel.preview ~= nil
        sel.preview = nil
        if c.moved <= self.tap_slop then
            if shown then out.sel_changed = true end
            return
        end
        if c.part == "inside" then
            Lasso.move(sel.strokes, c.snap, c.x - c.x0, c.y - c.y0)
            self:picturesMoved(sel.pictures, c.psnap or {}, c.x - c.x0, c.y - c.y0)
        else
            local f, ax, ay = select(2, lassoDrag(c))
            Lasso.scale(sel.strokes, c.snap, f, ax, ay)
            self:picturesMoved(sel.pictures, c.psnap or {}, 0, 0, f, ax, ay)
        end
        -- (strokes of an opened drawing: written again where they are now, not as they came, but
        -- with everything else their elements had: Sketch.putCopy. Undo gives each its element back)
        local els = Sketch.unplace(sel.strokes)
        self.history[#self.history + 1] = { kind = "move", strokes = sel.strokes, before = c.snap, after = Lasso.snapshot(sel.strokes),
            pictures = sel.pictures, pbefore = c.psnap, pafter = Sketch.pictureSnapshot(sel.pictures), els = els }
        self.redone = {}
        local b = c.box0
        out.area = self:selectionArea(sel, { x0 = b.x0, y0 = b.y0, x1 = b.x1, y1 = b.y1 })
        out.redraw, out.stroke_done, out.sel_changed = true, true, true
        return
    end
    if c.moved <= self.tap_slop then
        -- a tap: lets go of what's chosen; with nothing chosen and something copied, Paste here
        if sel then
            self.selection = nil
            out.sel_changed = true
        elseif Lasso.clipboard then
            out.paste_at = { x = c.x0, y = c.y0 }
        end
        return
    end
    local picked = Lasso.pick(self.strokes, c.loop)
    -- (and the pictures put on the page whose middle the loop goes round)
    local pics = {}
    for _i, el in ipairs(self:movablePictures()) do
        local b = self:pictureBox(el)
        if Lasso.inside(c.loop, (b.x0 + b.x1) / 2, (b.y0 + b.y1) / 2) then pics[#pics + 1] = el end
    end
    self.selection = (#picked > 0 or #pics > 0) and { strokes = picked, pictures = pics } or nil
    out.sel_changed = true
end

local function endContact(self, slot, out)
    local c = self.contacts[slot]
    if not c then return end
    self.contacts[slot] = nil
    if self.drawing_slot == slot then self.drawing_slot = nil end
    if c.kind == "lasso" then return lassoEnd(self, c, out) end
    if c.kind == "pinch" and self.pinch then return endPinch(self, out) end
    if c.kind == "pan" then
        applyPan(self, c, out)
        if c.panning then out.redraw, out.view, out.view_final = true, true, true end
        if self.pan_slot == slot then self.pan_slot = nil end
        return
    end
    if c.kind == "sticker" then
        local shown = self.shape_preview and self.shape_preview.box
        self.shape_preview = nil
        if c.moved <= self.tap_slop then
            out.sticker_tap = { x = c.x0 - self.canvas.x, y = c.y0 - self.canvas.y }
        else
            local x0, y0, x1, y1 = Sketch.stickerBox(c.x0 - self.canvas.x, c.y0 - self.canvas.y,
                c.x - self.canvas.x, c.y - self.canvas.y, self.sticker_aspect)
            if x1 - x0 >= Sketch.STICKER_MIN and y1 - y0 >= Sketch.STICKER_MIN then
                out.sticker_box = { x0 = x0, y0 = y0, x1 = x1, y1 = y1 }
            end
        end
        -- (the box that followed the pen: taken off the screen)
        if shown then out.redraw = true; out.area = { x0 = shown.x0, y0 = shown.y0, x1 = shown.x1, y1 = shown.y1 } end
        return
    end
    if c.kind == "text" then
        if c.moved <= self.tap_slop then
            out.text_tap = { el = c.el, x = c.x0 - self.canvas.x, y = c.y0 - self.canvas.y }
        elseif c.el then
            Sketch.dragText(self, c)
            local o = c.orig
            textChanged(self, c.el, { x = o.x, y = o.y, width = o.width, height = o.height, text = c.el.text })
            out.redraw, out.stroke_done = true, true
        end
        return
    end
    if c.kind == "draw" and c.shape then
        local shown = self.shape_preview and self.shape_preview.box
        self.shape_preview = nil
        local pts = c.moved > self.tap_slop and self:shapePoints(c.shape, c.x0, c.y0, c.x, c.y) or {}
        for _i, p in ipairs(pts) do c.stroke.points[#c.stroke.points + 1] = p end
        out.redraw = #pts > 0 or shown ~= nil
        -- (only where the shape is, and where its outline was last shown, is drawn again)
        out.area = self:strokesArea({ c.stroke }, shown)
    end
    -- held still at its end (shapes cleaned up: the Newton's way): a rough line, circle,
    -- triangle or box becomes a clean one, where it was drawn
    if c.kind == "draw" and not c.shape and self.snap_shapes and c.stroke and #c.pieces == 0
        and require("gzreader_shapesnap").held(c.trail, c.lift_at) then
        local SS = require("gzreader_shapesnap")
        local kind, clean = SS.recognise(c.stroke.points)
        if kind then
            local before = self:strokeBox(c.stroke)
            for _i, p in ipairs(clean) do p[1], p[2] = math.floor(p[1] + 0.5), math.floor(p[2] + 0.5) end
            c.stroke.points = clean
            out.redraw = true
            out.area = self:strokesArea({ c.stroke }, before)
            out.snapped = kind
            self.snapped = (self.snapped or 0) + 1
        end
    end
    if c.kind == "draw" and (#c.pieces > 0 or (c.stroke and #c.stroke.points > 0)) then
        if c.stroke and #c.stroke.points > 0 then
            c.pieces[#c.pieces + 1] = c.stroke
            self.strokes[#self.strokes + 1] = c.stroke
        end
        -- (one Undo takes back the whole stroke, every piece of it)
        self.history[#self.history + 1] = { kind = "add", strokes = c.pieces }
        self.redone = {}
        out.stroke_done = true
    elseif c.kind == "erase" and (#c.erased > 0 or #c.texts > 0 or #c.objects > 0) then
        self.history[#self.history + 1] = { kind = "erase", strokes = c.erased, parts = c.parts, texts = c.texts, objects = c.objects }
        self.redone = {}
        out.stroke_done = true
    elseif c.kind == "tap" and c.pull and Sketch.pulledDown(c.x0, c.y0, c.x, c.y, self.pull_distance or Sketch.PULL_DISTANCE) then
        out.pull = true
    elseif c.kind == "tap" and c.moved <= self.tap_slop then
        out.taps[#out.taps + 1] = { x = c.x0, y = c.y0, pen = c.pen, held = c.lift_at - c.t0 >= 0.6 }
    elseif c.kind == "ignore" and c.link_tap and c.moved <= self.tap_slop then
        out.taps[#out.taps + 1] = { x = c.x0, y = c.y0, link = true }
    end
end

--- The stroke being drawn (shown, not yet in `strokes`), if any.
function Sketch:current()
    local c = self.drawing_slot and self.contacts[self.drawing_slot]
    return c and c.stroke
end

--- Finger contacts under way when the pen arrives: dropped (a palm that
--- landed first). A finger stroke can't be under way on a pen Kindle.
local function dropFingers(self)
    for slot, c in pairs(self.contacts) do
        if not c.pen and c.kind ~= "ignore" then
            c.kind = "ignore"
            self.stats.palm = self.stats.palm + 1
        end
        if not c.pen and slot == self.drawing_slot then self.drawing_slot = nil end
    end
end

--- One input frame. `slots`: { { slot, id, x, y, tool }, … } (screen
--- coordinates). Returns { segments = { {x1, y1, x2, y2, r}, … }, redraw,
--- taps = { {x, y, pen}, … }, stroke_done }.
function Sketch:frame(slots, now)
    local out = { segments = {}, taps = {}, redraw = false }
    for _i, s in ipairs(slots) do
        local pen = isPen(self, s)
        if pen and self.pen_only then
            if s.tool == Sketch.TOOL_PEN or s.tool == Sketch.TOOL_ERASER then
                if not self.pen.near then dropFingers(self) end
                self.pen.near, self.pen.last, self.pen.left = true, now, nil
            else
                -- the pen's slot back to "finger": the pen left the screen
                if self.pen.near then self.pen.left = now end
                self.pen.near = false
            end
        end
        local tilt
        if s.pressure ~= nil or s.tilt_x ~= nil or s.tilt_y ~= nil then
            tilt = Sketch.noteRange(Sketch.range, s.pressure, s.tilt_x, s.tilt_y)
        end
        local c = self.contacts[s.slot]
        local down = s.id ~= nil and s.id ~= -1 and s.x ~= nil and s.y ~= nil
        if down then
            if not c then
                if not pen and self:palmGuard(now) then
                    self.contacts[s.slot] = { kind = "ignore", x0 = s.x, y0 = s.y, moved = 0, palm = true }
                    self.stats.palm = self.stats.palm + 1
                else
                    startContact(self, s, now, out, tilt)
                end
            else
                c.moved = math.max(c.moved, math.abs(s.x - c.x0), math.abs(s.y - c.y0))
                if c.kind == "draw" and c.pressured then
                    -- (eased: a pen's pressure jumps about from sample to sample)
                    local w = Sketch.weight(Sketch.range, s.pressure)
                    if w then c.weight = 0.5 * c.weight + 0.5 * w end
                end
                if c.kind == "draw" and c.tilted and tilt then
                    -- (eased more: the angle of a hand changes slowly, the numbers jitter)
                    c.tilt = 0.7 * c.tilt + 0.3 * tilt
                    if c.angle then c.angle = pencilAngle(s, c.angle) end
                end
                c.x, c.y = s.x, s.y
                -- (a stroke's last moments, to tell a hold at its end: gzreader_shapesnap.lua)
                if c.kind == "draw" and self.snap_shapes and not c.shape then
                    local tr = c.trail or {}
                    tr[#tr + 1] = { now, s.x, s.y }
                    if #tr > 60 then table.remove(tr, 1) end
                    c.trail = tr
                end
                if c.kind == "pinch" and self.pinch then
                    local p = self.pinch
                    if s.slot == p.a then p.a1 = { s.x, s.y } elseif s.slot == p.b then p.b1 = { s.x, s.y } end
                    -- (the page follows the fingers, a step at a time: e-ink can't redraw at every sample)
                    if not p.cancel and now - p.at >= Sketch.LIVE_INTERVAL and applyPinch(self, out, false) then p.at = now end
                elseif c.kind == "pan" then
                    if now - c.at >= Sketch.LIVE_INTERVAL and applyPan(self, c, out) then c.at = now end
                elseif c.kind == "text" then
                    -- (the box follows, a step at a time: e-ink can't redraw at every sample)
                    if c.el and c.moved > self.tap_slop and now - c.at >= Sketch.LIVE_INTERVAL then
                        Sketch.dragText(self, c)
                        out.redraw = true
                        c.at = now
                    end
                elseif c.kind == "draw" then
                    if not c.shape then addPoint(self, c, s.x, s.y, out)
                    elseif c.moved > self.tap_slop and now - (c.shape_at or 0) >= Sketch.SHAPE_INTERVAL then
                        -- a shape: its outline follows the pen (`shape_preview`, shown on the screen only;
                        -- `out.shape_preview`), and it's drawn where it is when the pen lifts
                        local before = self.shape_preview
                        self.shape_preview = { points = self:shapePoints(c.shape, c.x0, c.y0, s.x, s.y), width = c.stroke.width }
                        -- (what to show again: where the outline is now and where it was)
                        self.shape_preview.box = self:strokeBox(self.shape_preview)
                        out.shape_preview = self:strokesArea({ self.shape_preview }, before and before.box and
                            { x0 = before.box.x0, y0 = before.box.y0, x1 = before.box.x1, y1 = before.box.y1 } or nil)
                        c.shape_at = now
                    end
                elseif c.kind == "sticker" then
                    -- (the sticker's box follows the pen, shown as a shape's outline is)
                    if c.moved > self.tap_slop and now - (c.shape_at or 0) >= Sketch.SHAPE_INTERVAL then
                        local before = self.shape_preview
                        local x0, y0, x1, y1 = Sketch.stickerBox(c.x0 - self.canvas.x, c.y0 - self.canvas.y,
                            s.x - self.canvas.x, s.y - self.canvas.y, self.sticker_aspect)
                        self.shape_preview = { points = Sketch.outline("square", x0, y0, x1, y1), width = self.widths and self.widths[1] or 1 }
                        self.shape_preview.box = self:strokeBox(self.shape_preview)
                        out.shape_preview = self:strokesArea({ self.shape_preview }, before and before.box and
                            { x0 = before.box.x0, y0 = before.box.y0, x1 = before.box.x1, y1 = before.box.y1 } or nil)
                        c.shape_at = now
                    end
                elseif c.kind == "lasso" then lassoMove(self, c, s, now, out)
                elseif c.kind == "erase" then erase(self, c, s.x, s.y, out) end
            end
        elseif c then
            c.lift_at = now
            endContact(self, s.slot, out)
        end
    end
    if out.objects then out.area = nil end -- rebuild the paper layer, including cached zoom views
    return out
end

-- ------------------------------------------------------------------ shapes

--- The shapes (the Kindle Scribe's): drawn corner to corner, kept as a
--- stroke along the shape's outline (Memos' drawings have no triangle, and
--- a stroke is undone, rubbed out and sent like any other).
--- A pull down from the top edge: the quick panel, as at Home and in a book.
--- `pull_zone` (screen pixels from the top; set by the drawing screen: its top
--- bar, or a strip when it's folded away) is where one may start.
Sketch.PULL_DISTANCE = 60

--- True when a contact from (x0, y0) to (x1, y1) went down far enough, more down than across.
function Sketch.pulledDown(x0, y0, x1, y1, distance)
    local dy = (y1 or y0) - y0
    return dy >= (distance or Sketch.PULL_DISTANCE) and math.abs((x1 or x0) - x0) < dy
end

Sketch.SHAPES = { "square", "circle", "triangle", "line", "arrow" }
Sketch.SHAPE_SET = { square = true, circle = true, triangle = true, line = true, arrow = true }
Sketch.ERASER_WIDTHS = { 1, 2, 4, 7, 12 } -- how near a stroke the eraser takes it (the pen's widths, and a wider one)

--- Shape `kind`'s outline from (x0, y0) to (x1, y1), as { x, y } points.
--- A sticker's box while it's dragged out from (x0, y0) to (x1, y1): the
--- biggest box of the sticker's shape (`aspect`: its width over its height; 1
--- when not known) that fits the drag, one corner where the drag began.
--- Returns x0, y0, x1, y1 with x0 <= x1 and y0 <= y1. Pure.
Sketch.STICKER_MIN = 12 -- canvas px: a drag shorter than this either way puts nothing down
function Sketch.stickerBox(x0, y0, x1, y1, aspect)
    aspect = (type(aspect) == "number" and aspect > 0) and aspect or 1
    local dx, dy = x1 - x0, y1 - y0
    local w = math.min(math.abs(dx), math.abs(dy) * aspect)
    local h = w / aspect
    local ex, ey = x0 + (dx < 0 and -w or w), y0 + (dy < 0 and -h or h)
    return math.min(x0, ex), math.min(y0, ey), math.max(x0, ex), math.max(y0, ey)
end

function Sketch.outline(kind, x0, y0, x1, y1)
    local pts = {}
    local function to(x, y) pts[#pts + 1] = { x, y } end
    if kind == "square" then
        to(x0, y0); to(x1, y0); to(x1, y1); to(x0, y1); to(x0, y0)
    elseif kind == "circle" then
        local cx, cy, rx, ry = (x0 + x1) / 2, (y0 + y1) / 2, math.abs(x1 - x0) / 2, math.abs(y1 - y0) / 2
        local n = math.max(24, math.min(96, math.floor((rx + ry) / 4)))
        for i = 0, n do
            local a = 2 * math.pi * i / n
            to(cx + rx * math.cos(a), cy + ry * math.sin(a))
        end
    elseif kind == "triangle" then
        local top, bottom = math.min(y0, y1), math.max(y0, y1)
        to((x0 + x1) / 2, top); to(math.max(x0, x1), bottom); to(math.min(x0, x1), bottom); to((x0 + x1) / 2, top)
    elseif kind == "line" then
        to(x0, y0); to(x1, y1)
    elseif kind == "arrow" then
        local dx, dy = x1 - x0, y1 - y0
        local len = math.sqrt(dx * dx + dy * dy)
        to(x0, y0); to(x1, y1)
        if len > 0 then
            -- the head: two barbs back from the tip, the line retraced between them
            local h = math.max(8, math.min(len * 0.3, 40))
            local ux, uy = dx / len, dy / len
            local bx, by = x1 - ux * h, y1 - uy * h
            to(bx - uy * h * 0.5, by + ux * h * 0.5); to(x1, y1); to(bx + uy * h * 0.5, by - ux * h * 0.5)
        end
    end
    return pts
end

--- The outline in canvas points, from two screen points, kept on the paper.
function Sketch:shapePoints(kind, sx0, sy0, sx1, sy1)
    local page = self:pageRect()
    local function at(x, y)
        local cx, cy = x - self.canvas.x, y - self.canvas.y
        if page then
            cx = math.max(page.x, math.min(page.x + page.w, cx))
            cy = math.max(page.y, math.min(page.y + page.h, cy))
        end
        return cx, cy
    end
    local x0, y0 = at(sx0, sy0)
    local x1, y1 = at(sx1, sy1)
    local pts = Sketch.outline(kind, x0, y0, x1, y1)
    -- (points a stroke keeps are whole pixels apart at least: corners stay corners)
    for _i, p in ipairs(pts) do p[1], p[2] = math.floor(p[1] + 0.5), math.floor(p[2] + 0.5) end
    return pts
end

-- ------------------------------------------------------------------ tools

function Sketch:setWidth(w) self.width = w; self.tool = "pen" end

--- The pen's ten colours, as the Kindle Scribe Colorsoft's (black, grey,
--- red, orange, yellow; green, aqua, blue, purple, pink): memos' ink, its
--- drawing editor's hues where it has one
--- (web/src/components/DrawingSheet/useCanvasTheme.ts), and a yellow and a
--- pink dark enough to read on white. The ids before 1.36 stay (teal is the aqua).
Sketch.COLORS = {
    { id = "ink", value = Drawing.INK }, { id = "gray", value = "#868e96" }, { id = "red", value = "#e03131" },
    { id = "orange", value = "#f08c00" }, { id = "yellow", value = "#e0b400" },
    { id = "green", value = "#2f9e44" }, { id = "teal", value = "#0c8599" },
    { id = "blue", value = "#1971c2" }, { id = "violet", value = "#7048e8" }, { id = "pink", value = "#d6336c" },
}
--- The highlighter's five colours (a colour screen; the others: grey).
Sketch.HIGHLIGHTS = {
    { id = "yellow", value = "#ffd43b" }, { id = "green", value = "#8ce99a" }, { id = "blue", value = "#74c0fc" },
    { id = "pink", value = "#f783ac" }, { id = "orange", value = "#ffa94d" },
}

--- A stroke's colour as kept here: "#rrggbb" in lower case, or nil for memos' ink (and for anything that isn't a colour).
function Sketch.inkColor(c)
    if type(c) ~= "string" then return nil end
    c = c:lower()
    if not c:match("^#%x%x%x%x%x%x$") or c == Drawing.INK then return nil end
    return c
end

function Sketch:setColor(c) self.color = Sketch.inkColor(c); self.tool = "pen" end
function Sketch:setTool(tool)
    self.tool = tool
    if tool ~= "lasso" then self.selection = nil end
end

-- ------------------------------------------------------------------ the lasso

--- The pictures the lasso can choose: put on the page (from Immich, or in
--- Memos), not its paper or a PDF's page under it (those are `locked`).
function Sketch:movablePictures()
    local out = {}
    for _i, el in ipairs(self.locked) do
        if el.type == "image" and el.locked ~= true and not el.isDeleted then out[#out + 1] = el end
    end
    return out
end

--- Picture `el`'s box on the canvas ({ x0, y0, x1, y1 }).
function Sketch:pictureBox(el)
    local x, y = tonumber(el.x) or 0, tonumber(el.y) or 0
    local x0, y0 = self:toCanvas(x, y)
    local x1, y1 = self:toCanvas(x + (tonumber(el.width) or 0), y + (tonumber(el.height) or 0))
    return { x0 = math.min(x0, x1), y0 = math.min(y0, y1), x1 = math.max(x0, x1), y1 = math.max(y0, y1) }
end

--- What `sel` covers (its strokes and pictures), canvas pixels, added to `area` if given.
function Sketch:selectionArea(sel, area)
    area = self:strokesArea(sel.strokes, area)
    for _i, el in ipairs(sel.pictures or {}) do
        local b = self:pictureBox(el)
        if area then
            area.x0, area.y0, area.x1, area.y1 = math.min(area.x0, b.x0), math.min(area.y0, b.y0), math.max(area.x1, b.x1), math.max(area.y1, b.y1)
        else
            area = b
        end
    end
    return area
end

--- The pictures as they are now: { [el] = { x, y, width, height } }.
function Sketch.pictureSnapshot(pictures)
    local snap = {}
    for _i, el in ipairs(pictures or {}) do snap[el] = { el.x, el.y, el.width, el.height } end
    return snap
end

local function touchedPicture(el)
    el.version = (tonumber(el.version) or 1) + 1
    el.versionNonce = Drawing.randomSeed()
    el.updated = os.time() * 1000
end

--- The pictures put back as in `snap`.
function Sketch.pictureRestore(pictures, snap)
    for _i, el in ipairs(pictures or {}) do
        local v = snap[el]
        if v then el.x, el.y, el.width, el.height = v[1], v[2], v[3], v[4]; touchedPicture(el) end
    end
end

--- The pictures moved by (dx, dy) canvas pixels, or (f) scaled by f from canvas
--- point (ax, ay), from where `snap` has them.
function Sketch:picturesMoved(pictures, snap, dx, dy, f, ax, ay)
    local sax, say
    if f then sax, say = self:toScene(ax, ay) end
    for _i, el in ipairs(pictures or {}) do
        local v = snap[el] or { el.x, el.y, el.width, el.height }
        if f then
            el.x, el.y = sax + (v[1] - sax) * f, say + (v[2] - say) * f
            el.width, el.height = v[3] * f, v[4] * f
        else
            el.x, el.y = v[1] + dx / self.per_unit, v[2] + dy / self.per_unit
        end
        touchedPicture(el)
    end
end

--- Chooses pictures `els` with the lasso (as just put on the page: to move and size them).
function Sketch:selectPictures(els)
    if not els or #els == 0 then return false end
    self.tool = "lasso"
    self.selection = { strokes = {}, pictures = els }
    return true
end

--- The frame around what's chosen ({ x0, y0, x1, y1 }, canvas pixels), or nil.
function Sketch:selectionBox()
    local sel = self.selection
    if not sel then return nil end
    local b = self:selectionArea(sel)
    -- (a little room around them: the frame's lines aren't on the strokes' own)
    local pad = self.lasso_pad or 0
    if b and pad > 0 then b.x0, b.y0, b.x1, b.y1 = b.x0 - pad, b.y0 - pad, b.x1 + pad, b.y1 + pad end
    return b
end

--- Lets go of the chosen strokes. True when some were chosen.
function Sketch:clearSelection()
    if not self.selection then return false end
    self.selection = nil
    return true
end

--- Copies the chosen strokes (for Paste, here or in another drawing). True when there were some.
function Sketch:lassoCopy()
    local sel = self.selection
    if not sel then return false end
    local pics = {}
    local files = self.base and type(self.base.files) == "table" and self.base.files or {}
    for _i, el in ipairs(sel.pictures or {}) do
        local f = files[el.fileId]
        if type(f) == "table" and f.dataURL then
            pics[#pics + 1] = { x = tonumber(el.x) or 0, y = tonumber(el.y) or 0, w = tonumber(el.width) or 0, h = tonumber(el.height) or 0,
                mime = f.mimeType, data = f.dataURL, sticker = require("gzreader_objecteraser").sticker(self, el) }
        end
    end
    return require("gzreader_lasso").copy(sel.strokes, function(x, y) return self:toScene(x, y) end, pics) ~= nil
end

--- Takes the chosen strokes off the page (Undo brings them back). Returns true and where they were.
function Sketch:lassoDelete()
    local sel = self.selection
    if not sel then return false end
    local area = self:selectionArea(sel)
    for _i, st in ipairs(sel.strokes) do st.gone = true end
    for _i, el in ipairs(sel.pictures or {}) do dropPicture(self, el) end
    self.history[#self.history + 1] = { kind = "erase", strokes = sel.strokes, pictures = sel.pictures }
    self.redone = {}
    self.selection = nil
    return true, area
end

--- Copies the chosen strokes and takes them off the page.
function Sketch:lassoCut()
    if not self:lassoCopy() then return false end
    return self:lassoDelete()
end

--- Pastes what was copied, its middle at screen point (x, y): new strokes,
--- chosen (to move into place). Returns true and where they are.
function Sketch:lassoPaste(x, y)
    local Lasso = require("gzreader_lasso")
    local clip = Lasso.clipboard
    if not clip then return false end
    local sx, sy = self:toScene(x - self.canvas.x, y - self.canvas.y)
    local new = Lasso.fromClip(clip, sx, sy, function(px, py) return self:toCanvas(px, py) end)
    local pics = {}
    for _i, p in ipairs(Lasso.clipPictures(clip, sx, sy)) do
        pics[#pics + 1] = self:addPicture(p.data, p.mime, p.w, p.h, p.x + p.w / 2, p.y + p.h / 2, nil, true)
        if p.sticker ~= nil then pics[#pics].customData = { gzSticker = p.sticker } end
    end
    if #new == 0 and #pics == 0 then return false end
    for _i, st in ipairs(new) do self.strokes[#self.strokes + 1] = st end
    self.history[#self.history + 1] = { kind = "add", strokes = new, pictures = pics }
    self.redone = {}
    self.selection = { strokes = new, pictures = pics }
    return true, self:selectionArea(self.selection)
end

function Sketch:canUndo() return #self.history > 0 end
function Sketch:canRedo() return #(self.redone or {}) > 0 end

--- Does again what the last Undo took back. True when something changed.
function Sketch:redo()
    local h = table.remove(self.redone or {})
    if not h then return false end
    self.selection = nil
    if h.kind == "move" then
        -- (strokes moved or resized with the lasso: where they went)
        require("gzreader_lasso").restore(h.strokes, h.after)
        Sketch.unplace(h.strokes, h.els or {})
        self.history[#self.history + 1] = h
        return true
    end
    if h.kind == "text" then
        self.text_gone[h.el] = not require("gzreader_drawtext").restore(h.el, h.after) or nil
        self.history[#self.history + 1] = h
        return true
    end
    if h.kind == "convert" then
        self.text_gone[h.el] = not require("gzreader_drawtext").restore(h.el, h.after) or nil
        for _i, st in ipairs(h.strokes) do st.gone = true end
        self.history[#self.history + 1] = h
        return true
    end
    for _,obj in ipairs(h.objects or {}) do
        for i,el in ipairs(self.locked) do if el == obj.el then table.remove(self.locked,i); break end end
    end
    if h.parts then for st in pairs(h.parts) do st.gone = false end end
    for _i, el in ipairs(h.texts or {}) do self.text_gone[el] = (h.kind == "clear" or h.kind == "erase") or nil end
    if h.kind == "add" then
        for _i, st in ipairs(h.strokes) do
            st.gone, st.undone = false, nil
            self.strokes[#self.strokes + 1] = st
        end
    else
        for _i, st in ipairs(h.strokes) do st.gone = true end
    end
    self.history[#self.history + 1] = h
    return true, self:stepArea(h)
end

--- The part of the page an undone or redone step changes: its strokes'
--- (nil for a step with text boxes or the whole page: all of it is drawn again).
function Sketch:stepArea(h)
    if (h.kind ~= "add" and h.kind ~= "erase") or (h.objects and #h.objects > 0) or (h.texts and #h.texts > 0) or (h.pictures and #h.pictures > 0) then return nil end
    return self:strokesArea(h.strokes)
end

--- Takes back the last stroke, erase or clear. True when something changed.
function Sketch:undo()
    local h = table.remove(self.history)
    if not h then return false end
    self.redone = self.redone or {}
    self.redone[#self.redone + 1] = h
    self.selection = nil
    if h.kind == "move" then
        require("gzreader_lasso").restore(h.strokes, h.before)
        -- (back where they were: each with the element it was read from again, saved as it came)
        for st, el in pairs(h.els or {}) do st.el, st.source = el, nil end
        return true
    end
    if h.kind == "text" then
        self.text_gone[h.el] = not require("gzreader_drawtext").restore(h.el, h.before) or nil
        return true
    end
    if h.kind == "convert" then
        -- (the writing back as ink, the box as it was before: not read again by itself)
        self.text_gone[h.el] = not require("gzreader_drawtext").restore(h.el, h.before) or nil
        for _i, st in ipairs(h.strokes) do st.gone = false; st.hw = nil end
        return true
    end
    for i = #(h.objects or {}), 1, -1 do
        local obj = h.objects[i]
        table.insert(self.locked, math.min(obj.index, #self.locked+1), obj.el)
    end
    if h.parts then for st in pairs(h.parts) do st.gone = true end end
    for _i, el in ipairs(h.texts or {}) do self.text_gone[el] = nil end
    if h.kind == "add" then
        for _i, st in ipairs(h.strokes) do st.gone = true; st.undone = true end
    else
        for _i, st in ipairs(h.strokes) do st.gone = false end
    end
    -- strokes taken back by an undo go for good (an erase can't bring them back)
    local kept = {}
    for _i, st in ipairs(self.strokes) do if not st.undone then kept[#kept + 1] = st end end
    self.strokes = kept
    return true, self:stepArea(h)
end

--- Clears the page (undo brings it back). True when something changed.
function Sketch:clear()
    local live, texts = self:live(), self:liveTexts()
    if #live == 0 and #texts == 0 then return false end
    for _i, st in ipairs(live) do st.gone = true end
    for _i, el in ipairs(texts) do self.text_gone[el] = true end
    self.history[#self.history + 1] = { kind = "clear", strokes = live, texts = texts }
    self.redone = {}
    return true
end

-- ----------------------------------------------------------------- output

-- undo and redo of a picture put on the page (Sketch:addPicture): around the strokes' own
do
    local strokes_undo, strokes_redo = Sketch.undo, Sketch.redo
    -- (the lasso's steps with pictures in them: moved, resized, deleted, pasted)
    local function picturesBack(self, h, undoing)
        if not (h and h.pictures and #h.pictures > 0) then return end
        if h.kind == "move" then
            Sketch.pictureRestore(h.pictures, undoing and h.pbefore or h.pafter)
        elseif (h.kind == "erase") == undoing then
            for _i, el in ipairs(h.pictures) do putPicture(self, el) end
        else
            for _i, el in ipairs(h.pictures) do dropPicture(self, el) end
        end
    end
    function Sketch:undo()
        local h = self.history[#self.history]
        picturesBack(self, h, true)
        if h and h.kind == "picture" then
            table.remove(self.history)
            self.redone = self.redone or {}
            self.redone[#self.redone + 1] = h
            dropPicture(self, h.el)
            return true
        end
        return strokes_undo(self)
    end
    function Sketch:redo()
        local h = self.redone and self.redone[#self.redone]
        picturesBack(self, h, false)
        if h and h.kind == "picture" then
            table.remove(self.redone)
            putPicture(self, h.el)
            self.history[#self.history + 1] = h
            return true
        end
        return strokes_redo(self)
    end
end

--- The box the live strokes cover, in canvas pixels, ink included; nil when empty.
function Sketch:bounds()
    local minX, minY, maxX, maxY
    for _i, st in ipairs(self:live()) do
        local r = self:radius(st.width)
        for _j, p in ipairs(st.points) do
            minX = math.min(minX or p[1] - r, p[1] - r)
            minY = math.min(minY or p[2] - r, p[2] - r)
            maxX = math.max(maxX or p[1] + r, p[1] + r)
            maxY = math.max(maxY or p[2] + r, p[2] + r)
        end
    end
    local boxes = {}
    for _i, el in ipairs(self.locked) do boxes[#boxes + 1] = el end
    for _i, el in ipairs(self:liveTexts()) do boxes[#boxes + 1] = el end
    for _i, el in ipairs(boxes) do
        local x0, y0 = self:toCanvas(el.x or 0, el.y or 0)
        local x1, y1 = self:toCanvas((el.x or 0) + (tonumber(el.width) or 0), (el.y or 0) + (tonumber(el.height) or 0))
        minX, minY = math.min(minX or x0, x0, x1), math.min(minY or y0, y0, y1)
        maxX, maxY = math.max(maxX or x1, x0, x1), math.max(maxY or y1, y0, y1)
    end
    if not minX then return nil end
    return { x = minX, y = minY, w = maxX - minX, h = maxY - minY }
end

--- The part of the canvas the PNG shows: the strokes plus memos' padding,
--- inside the canvas, whole pixels. nil when nothing is drawn.
function Sketch:cropRect()
    local b = self:bounds()
    if not b then return nil end
    local pad = Sketch.PADDING * self.per_unit
    local x0 = math.max(0, math.floor(b.x - pad))
    local y0 = math.max(0, math.floor(b.y - pad))
    local x1 = math.min(self.canvas.w, math.ceil(b.x + b.w + pad))
    local y1 = math.min(self.canvas.h, math.ceil(b.y + b.h + pad))
    return { x = x0, y = y0, w = math.max(1, x1 - x0), h = math.max(1, y1 - y0) }
end

-- ------------------------------------------- strokes written from their elements
--
-- A stroke read from a drawing is written back as its element was read
-- (`el`), untouched. Once it's somewhere else (moved or resized with the
-- lasso), or it's another stroke made of it (pasted, here or in another
-- drawing; a piece the part eraser left), it has no element of its own in
-- the scene, but the one it came from (`source`), and is written as that
-- one was, at its points now: Drawing.strokeAs. Made again from its points
-- alone, as a stroke drawn here is, it would lose what Memos reads from the
-- element: its highlighter's `highlight`, the `asDrawn` of what its part
-- eraser left, the widths and opacities of the tools here.

--- `strokes` are no longer where their elements have them: each with an
--- element of its own (`el`) is written from it from now on (`source`).
--- `only` ({ [stroke] = true or its element }): just those of them.
--- Returns { [stroke] = its element }, to give back (Undo).
function Sketch.unplace(strokes, only)
    local els = {}
    for _i, st in ipairs(strokes) do
        if st.el and (not only or only[st]) then els[st], st.source, st.el = st.el, st.el, nil end
    end
    return els
end

--- Stroke `st`'s points in the scene's own units, as Drawing.stroke takes them.
function Sketch:scenePoints(st)
    local pts = {}
    for j, p in ipairs(st.points) do
        local sx, sy = self:toScene(p[1], p[2])
        pts[j] = { sx, sy, p[3], p[4], p[5] }
    end
    return pts
end

-- (the scenes being made: [scene] = { [stroke] = true once it's in it })
local placing = setmetatable({}, { __mode = "k" })

-- Stroke `st` as the element it's written from, at its points now (`id`: the element's own, to keep it).
local function asSource(self, st, id)
    local el = Drawing.strokeAs(st.source, self:scenePoints(st), id)
    if el and st.ask ~= nil then
        -- (what the stroke was given after it left its element: the pen pal's mark on writing it
        -- has answered, in a build that has one. On a stroke with an element it's put on the element)
        local cd = {}
        for k, v in pairs(type(el.customData) == "table" and el.customData or {}) do cd[k] = v end
        cd.gzAsked = st.ask
        el.customData = cd
    end
    return el
end

--- The strokes written in their source's place: those whose source is an
--- element of the opened drawing that isn't written itself any more (the
--- stroke was moved; cut and pasted; its pieces are what's left of it). The
--- first keeps its id, as the first piece does in Memos, the others get new
--- ones; all go where it was among the elements, so nothing changes what it
--- lies over or under. `done`: the strokes put in.
local function inPlace(self, scene, done)
    local base = self.base
    if not base then return end
    local at, written = {}, {}
    for i, el in ipairs(base.elements or {}) do at[el] = i end
    for _i, el in ipairs(scene.elements) do written[el] = true end
    local copies, any = {}, false
    for _i, st in ipairs(self:live()) do
        local src = st.source
        if not st.el and type(src) == "table" and at[src] and not written[src] then
            local el = asSource(self, st, not copies[src] and src.id or nil)
            copies[src] = copies[src] or {}
            if el then
                table.insert(copies[src], el)
                any = true
            end
            done[st] = true
        end
    end
    if not any then return end
    local out = Drawing.list()
    for _i, el in ipairs(base.elements) do
        if copies[el] then
            for _j, copy in ipairs(copies[el]) do out[#out + 1] = copy end
        elseif written[el] then
            out[#out + 1] = el
        end
    end
    -- (and the strokes drawn here that were put in before this one's turn)
    for _i, el in ipairs(scene.elements) do
        if not at[el] then out[#out + 1] = el end
    end
    scene.elements = out
end

--- An element to write one of Memos' own strokes (Sketch.MEMOS_STYLE) from,
--- when it has none to go by: what such a stroke is, as wide as it's drawn
--- here. Every way to one of them carries its element (a move, a copy, a
--- piece of it), so this is for a stroke that lost it some other way: it's
--- still written as what it is, never as a tool of ours Memos doesn't know.
function Sketch.memosElement(st)
    if not Sketch.MEMOS_STYLE[st.kind or ""] then return nil end
    local highlight = st.kind == "highlight"
    local across = Drawing.strokeDiameter(st.width) * Drawing.SPEED_WIDTH
    local el = Drawing.stroke({ { 0, 0, 1 } }, { color = st.color or Drawing.INK })
    el.strokeWidth = math.max(0.5, highlight and (across - 4) / 8 or (across - 2) / 3)
    el.simulatePressure = false
    if highlight then el.highlight = true else el.asDrawn = true end
    return el
end

--- Stroke `st`, with no element of its own, into `scene` (Sketch:scene's,
--- as it's being made) as its source was: true when it has one (and is in
--- `scene` now, or has nothing to write), false for a stroke drawn here.
function Sketch:putCopy(scene, st)
    if type(st.source) ~= "table" then
        st.source = Sketch.memosElement(st)
        if not st.source then return false end
    end
    local done = placing[scene]
    if not done then
        done = {}
        placing[scene] = done
        inPlace(self, scene, done)
    end
    if not done[st] then
        -- (a copy of a stroke still on the page, or of one from another drawing: over what's there, as a new stroke)
        done[st] = true
        local el = asSource(self, st)
        if el then
            if not getmetatable(scene.elements) then Drawing.list(scene.elements) end
            scene.elements[#scene.elements + 1] = el
        end
    end
    return true
end

--- The drawing as a memos scene. An opened drawing keeps its own elements
--- in their order (strokes rubbed out left out, the rest unchanged), its
--- paper, files and anything else it has; new strokes come after.
function Sketch:scene(paper)
    local scene
    local replacements = {}
    if self.base then
        scene = {}
        for k, v in pairs(self.base) do scene[k] = v end
        local keep = {}
        for _i, st in ipairs(self:live()) do if st.el then keep[st.el] = true end end
        local locked = {}
        for _i, el in ipairs(self.locked) do locked[el] = true end
        for _i, el in ipairs(self:liveTexts()) do locked[el] = true end
        scene.elements = Drawing.list()
        for _i, el in ipairs(self.base.elements or {}) do
            if keep[el] or locked[el] then scene.elements[#scene.elements + 1] = el end
        end
        -- (without the last save's pencil layer: its picture isn't carried along)
        if next(self.layer_files) and type(self.base.files) == "table" then
            scene.files = {}
            for id, f in pairs(self.base.files) do if not self.layer_files[id] then scene.files[id] = f end end
        end
    else
        scene = Drawing.newScene(paper)
    end
    for _i, st in ipairs(self:live()) do
        if not st.el and not self:putCopy(scene, st) then
            local pts = {}
            for j, p in ipairs(st.points) do
                local sx, sy = self:toScene(p[1], p[2])
                pts[j] = { sx, sy, p[3], p[4], p[5] }
            end
            local style = Sketch.toolStyle(st.kind)
            local el = Drawing.addStroke(scene, pts, { width = math.min(12, st.width * style.scale),
                color = st.color or Drawing.INK, opacity = style.opacity })
            -- (Drawing.stroke keeps the tilts, if any, in customData.gzTilt)
            if el and st.source and self.base then
                -- Keep cut pieces in the old element's layer, with fresh IDs and coordinates.
                local old = st.source
                el.opacity, el.strokeWidth, el.strokeColor = old.opacity or el.opacity, old.strokeWidth or el.strokeWidth, old.strokeColor or el.strokeColor
                el.customData = el.customData or {}
                if type(old.customData) == "table" then
                    for k, v in pairs(old.customData) do if k ~= "gzTilt" and k ~= "gzLean" then el.customData[k] = v end end
                end
                replacements[old] = replacements[old] or {}
                table.insert(replacements[old], el)
                table.remove(scene.elements)
            end
            if el and st.kind then
                el.customData = el.customData or {}
                el.customData.gzTool = st.kind
                if st.tooth then el.customData.gzGrain = st.tooth end
                -- Memos caps strokeWidth at 12. Keep the full size of a wide wash here.
                if st.width * style.scale > 12 then el.customData.gzWidth = st.width end
            end
            -- (asked about by the pen pal: kept with the stroke, so it isn't asked again when the drawing is opened)
            if el and st.ask then
                el.customData = el.customData or {}
                el.customData.gzAsked = st.ask
            end
        end
    end
    if next(replacements) then
        local ordered, index = Drawing.list(), 1
        for _i, old in ipairs(self.base.elements) do
            if replacements[old] then
                for _, piece in ipairs(replacements[old]) do ordered[#ordered + 1] = piece end
            elseif scene.elements[index] == old then
                ordered[#ordered + 1], index = old, index + 1
            end
        end
        for i = index, #scene.elements do ordered[#ordered + 1] = scene.elements[i] end
        scene.elements = ordered
    end
    -- text boxes made here: after the strokes (memos draws them on top)
    for _i, el in ipairs(self:liveTexts()) do
        if not self.base_texts[el] then scene.elements[#scene.elements + 1] = el end
    end
    return scene
end

--- A text box dragged by contact `c`: moved, or (its corner) resized; its
--- lines wrap at the new width, and it's never shorter than they are
--- (`text_height(el)`, the drawing screen's measure, in scene units).
function Sketch.dragText(self, c)
    local el, o = c.el, c.orig
    if not (el and o) then return end
    local dx, dy = (c.x - c.x0) / self.per_unit, (c.y - c.y0) / self.per_unit
    local round2 = Drawing.round2
    if c.part == "resize" then
        local DrawText = require("gzreader_drawtext")
        el.width = round2(math.max(DrawText.MIN_WIDTH, o.width + dx))
        local need = self.text_height and self.text_height(el) or 0
        el.height = round2(math.max(need, o.height + dy, (tonumber(el.fontSize) or DrawText.SIZE) * DrawText.LINE_HEIGHT))
    else
        el.x, el.y = round2(o.x + dx), round2(o.y + dy)
    end
end

--- The centres of the discs that paint a segment of radius `r` (one every
--- r/2 pixels, both ends included): what the screen stamps.
function Sketch.stamps(x1, y1, x2, y2, r)
    local dx, dy = x2 - x1, y2 - y1
    local len = math.sqrt(dx * dx + dy * dy)
    local step = math.max(1, r / 2)
    local n = math.max(1, math.ceil(len / step))
    local out = {}
    for i = 0, n do out[#out + 1] = { math.floor(x1 + dx * i / n + 0.5), math.floor(y1 + dy * i / n + 0.5) } end
    return out
end

--- Half-widths of a disc of radius `r`, row by row (dy = -r … r): { [dy] = dx }.
function Sketch.disc(r)
    local rows = {}
    for dy = -r, r do rows[dy] = math.floor(math.sqrt(math.max(0, r * r - dy * dy)) + 0.5) end
    return rows
end

return Sketch
