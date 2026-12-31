"""The portal's pages: plain HTML made here, no scripts, no outside files."""
import json
import re
import time
from html import escape

from . import paper, tables

STYLE = """
@font-face { font-family: "Lora"; font-weight: 400; font-style: normal; font-display: swap; src: url("{P}/static/fonts/lora-400.woff2") format("woff2"); }
@font-face { font-family: "Lora"; font-weight: 400; font-style: italic; font-display: swap; src: url("{P}/static/fonts/lora-400-italic.woff2") format("woff2"); }
@font-face { font-family: "Lora"; font-weight: 600; font-style: normal; font-display: swap; src: url("{P}/static/fonts/lora-600.woff2") format("woff2"); }
@font-face { font-family: "Lora"; font-weight: 700; font-style: normal; font-display: swap; src: url("{P}/static/fonts/lora-700.woff2") format("woff2"); }
@font-face { font-family: "Patrick Hand"; font-weight: 400; font-style: normal; font-display: swap; src: url("{P}/static/fonts/patrick-hand.woff2") format("woff2"); }
:root { color-scheme: light dark; --ink: #2e211b; --soft: #7a6252; --room: #faf1e4; --paper: #fffaf0; --line: #e3d4bd; --rule: #dfe8f2; --margin: #e8a8a0;
  --wood: #3d2b22; --wood2: #8d6a48; --tan: #f0c987; --terra: #b5583a; --terra2: #8a3f27; --pen: #22406b; --good: #2f7a4a; --wait: #c98a1c; --bad: #9b2c1f;
  --off: #a8957f; --frame: #8b5e3c; --cork: #c99a5e; --corkdot: #b5854b; --corkdot2: #d8ad73; --card: #fffaf0; --edge: #d8c4a6;
  --n1: #fdf6d3; --n2: #e3efe0; --n3: #fde3d6; --n4: #e6e7f5; --noteink: #2e211b;
  --hand: "Patrick Hand", "Bradley Hand", "Segoe Print", cursive; --serif: Lora, Georgia, "Noto Serif", serif; }
@media (prefers-color-scheme: dark) { :root { --ink: #f3e6d3; --soft: #c2aa92; --room: #241a15; --paper: #33271f; --line: #4a3a2f; --rule: #3e3a3e; --margin: #7a4038;
  --wood: #17100c; --wood2: #4a3524; --tan: #e0b56c; --terra: #d0734f; --terra2: #8a3f27; --pen: #b9cdf0; --good: #79c48f; --wait: #e8b04e; --bad: #ef9a83;
  --off: #8a7765; --frame: #5a3a24; --cork: #8f6a3f; --corkdot: #7e5b33; --corkdot2: #9e7848; --card: #33271f; --edge: #5a4636;
  --n1: #e8dfb8; --n2: #cfdccb; --n3: #e8cdbf; --n4: #d2d3e2; } }
* { box-sizing: border-box; }
[hidden] { display: none !important; }
body { margin: 0; font: 16px/1.5 var(--serif); color: var(--ink); background: var(--room); }
svg { flex: none; }
a { color: var(--terra); }
header.top { position: relative; display: flex; flex-wrap: wrap; align-items: center; gap: 10px; padding: 16px 28px 30px; color: var(--room);
  background: radial-gradient(ellipse at 78% 0%, var(--wood2) 0%, var(--wood) 58%); }
@media (prefers-color-scheme: dark) { header.top { color: #f3e6d3; } }
header.top::after { content: ""; position: absolute; left: 0; right: 0; bottom: 0; height: 12px; background: repeating-linear-gradient(45deg, #b5583a 0 6px, #a24c31 6px 12px); }
header.top .brand { display: flex; align-items: center; gap: 12px; flex: 1 1 180px; color: inherit; text-decoration: none; }
header.top .brand b { display: block; font-size: 19px; line-height: 1.2; }
header.top .brand i { display: block; font-size: 13px; color: var(--tan); }
.logo { width: 42px; height: 42px; border-radius: 50%; background: #faf1e4; color: #3d2b22; display: flex; align-items: center; justify-content: center; font-weight: 700; font-size: 15px; flex: none; }
header.top a.tab { display: flex; align-items: center; gap: 8px; height: 44px; padding: 0 16px; border-radius: 999px; color: inherit; text-decoration: none; font-weight: 600; border: 1px solid var(--tan); }
header.top a.tab.on { background: var(--tan); color: #2e211b; }
header.top .bar { width: 6px; }
header.top form { margin: 0; }
header.top span.who { color: var(--tan); font-style: italic; font-size: 14px; }
.iconbtn { width: 44px; height: 44px; min-height: 0; padding: 0; border: 0; border-radius: 50%; background: transparent; color: var(--tan); display: inline-flex; align-items: center; justify-content: center; cursor: pointer; box-shadow: none; }
main .iconbtn { color: var(--ink); background: var(--paper); border: 1px solid var(--edge); }
.lockbtn { display: inline-flex; align-items: center; gap: 8px; height: 46px; padding: 0 16px 0 8px; border-radius: 999px; font: inherit; font-weight: 700; cursor: pointer;
  border: 1px solid #7a5a2a; background: linear-gradient(#e9c77a, #b98b3e); color: #2e211b; box-shadow: inset 0 1px 0 rgba(255,255,255,.5), 0 2px 6px rgba(0,0,0,.35); }
.lockbtn svg { width: 28px; height: 28px; }
.lockbtn.open { background: linear-gradient(#f3dc9c, #cfa457); }
.pop { position: absolute; top: 72px; right: 24px; z-index: 5; width: min(340px, calc(100vw - 24px)); padding: 30px 20px 18px; color: #2e211b; background: #f6e7c8;
  border: 1px solid #c9a96e; border-radius: 6px 6px 40px 6px; box-shadow: 0 16px 40px rgba(0,0,0,.35); display: flex; flex-direction: column; gap: 10px; }
.pop::before { content: ""; position: absolute; top: 10px; left: 50%; width: 16px; height: 16px; margin-left: -8px; border-radius: 50%; background: var(--room); box-shadow: inset 0 0 0 3px #b98b3e; }
.pop h2 { margin: 0; font-size: 18px; display: flex; align-items: center; justify-content: center; gap: 8px; }
.pop .note { color: #7a6252; }
.pop .kindle { display: flex; align-items: center; gap: 10px; padding: 6px 0; border-top: 1px dashed #c9a96e; }
.pop .kindle span.n { flex: 1; font-family: var(--hand); font-size: 18px; }
.pop .ok { color: #2f7a4a; font-weight: 700; font-size: 13px; }
.pop input[type=password] { width: 100%; display: block; background: #fffaf0; color: #22406b; border-color: #c9a96e; }
.pop label { margin-top: 0; color: #7a6252; }
.pop button.plain, .pop button { width: 100%; }
.pop .iconbtn { width: 36px; height: 36px; color: #2e211b; border: 1px solid #c9a96e; background: transparent; }
.pop .tools { margin: 6px 0 0; }
.pop .check { padding: 8px 10px; border-radius: 6px; background: #fffaf0; }
.pop .check .tools button { width: auto; }
[data-rekey]:empty { display: none; }
main { max-width: 1200px; margin: 0 auto; padding: 26px 28px 48px; }
h1 { font-size: 30px; margin: 0; }
h2 { font-size: 20px; margin: 0 0 8px; }
h3 { font-size: 17px; margin: 0 0 6px; }
p.note, span.note, div.note, td.note { color: var(--soft); font-size: 14px; font-style: italic; }
.needs { margin: 0 0 14px; padding: 10px 12px; border-left: 3px solid var(--soft); background: rgba(0,0,0,.03); font-size: 14px; }
.needs p.note { margin: 4px 0 8px; }
.needs dl { margin: 0; display: grid; grid-template-columns: max-content 1fr; gap: 4px 12px; }
.needs dt { font-weight: 600; }
.needs dd { margin: 0; }
@media (max-width: 520px) { .needs dl { grid-template-columns: 1fr; } .needs dd { margin-bottom: 6px; } }
.card.pad { background-image: linear-gradient(90deg, transparent 0 30px, var(--margin) 30px 31px, transparent 31px), repeating-linear-gradient(transparent 0 33px, var(--rule) 33px 34px); padding-left: 46px; }
.card { background-color: var(--card); border-radius: 4px; padding: 18px 20px; margin: 0 0 16px; box-shadow: 0 4px 12px rgba(60,35,20,.18); }
input[type=text], input[type=password], select, textarea { font: inherit; padding: 9px 12px; border: 1px solid var(--edge); border-radius: 8px; background: var(--paper); color: var(--ink); min-width: 0; }
textarea { width: 100%; font-family: var(--hand); font-size: 18px; color: var(--pen); }
label { display: block; margin: 14px 0 6px; font-size: 12px; letter-spacing: 1.4px; text-transform: uppercase; color: var(--soft); }
button, a.button { font: inherit; font-weight: 700; min-height: 46px; padding: 0 22px; border: 0; border-radius: 999px; background: var(--terra); color: #fffaf0;
  cursor: pointer; text-decoration: none; display: inline-flex; align-items: center; justify-content: center; gap: 8px; box-shadow: 0 3px 0 var(--terra2); }
button.plain, a.plain { background: transparent; color: var(--ink); border: 1px solid var(--edge); box-shadow: none; }
button.danger { background: transparent; border: 1px solid var(--edge); color: var(--bad); box-shadow: none; }
button.dashed { background: transparent; color: var(--terra); border: 1px dashed var(--terra); width: 100%; box-shadow: none; }
button:disabled { opacity: .55; cursor: default; }
.err { color: var(--bad); }
.ok { color: var(--good); }
.flash { position: relative; padding: 12px 18px; margin: 0 0 20px; background: var(--n1); color: var(--noteink); box-shadow: 0 4px 10px rgba(60,35,20,.2); transform: rotate(-.4deg); font-family: var(--hand); font-size: 19px; }
.flash.err { background: var(--n3); color: #9b2c1f; }
.code { font: 700 34px/1.2 ui-monospace, Menlo, monospace; letter-spacing: .12em; margin: 8px 0; color: var(--pen); }
code { font-family: ui-monospace, Menlo, monospace; font-size: 14px; }
.or { color: var(--soft); margin: 14px 0; font-style: italic; }
.pill { display: inline-flex; align-items: center; gap: 6px; border: 1px solid var(--edge); border-radius: 999px; padding: 3px 12px; margin: 2px 4px 2px 0; font-size: 14px; background: var(--paper); }
.userhead .pill { font-family: var(--hand); font-size: 18px; }
/* the Devices tab */
.devstats { display: grid; grid-template-columns: repeat(auto-fit, minmax(150px, 1fr)); gap: 14px; margin: 0 0 20px; }
.dstat { background: var(--paper); border: 1px solid var(--line); border-radius: 12px; padding: 12px 14px; display: flex; flex-direction: column; box-shadow: 0 2px 0 rgba(0,0,0,.08); }
.dstat b { font-size: 34px; line-height: 1.1; color: var(--good); font-family: var(--serif); } .dstat.warn b { color: var(--terra); } .dstat span { font-weight: 600; } .dstat small { color: var(--soft); }
.chips { display: flex; flex-wrap: wrap; gap: 8px; margin: 0 0 16px; } a.chip { padding: 4px 14px; border: 1.5px solid var(--line); border-radius: 999px; text-decoration: none; color: inherit; } a.chip.on { background: var(--ink); color: var(--paper); border-color: var(--ink); }
.devlist { display: grid; grid-template-columns: repeat(auto-fill, minmax(300px, 1fr)); gap: 16px; margin-bottom: 18px; }
a.devline { display: flex; flex-direction: column; gap: 8px; padding: 14px 16px; text-decoration: none; color: inherit; }
a.devline .who { display: flex; gap: 10px; align-items: center; } a.devline .who b { font-family: var(--hand); font-size: 24px; line-height: 1.1; display: block; } a.devline .who small { color: var(--soft); }
a.devline .status { display: flex; gap: 8px; align-items: center; font-weight: 600; }
.pulse { width: 12px; height: 12px; border-radius: 50%; background: var(--line); flex: none; } .pulse.on { background: var(--good); box-shadow: 0 0 0 4px rgba(90,140,80,.22); } .pulse.today { background: var(--good); opacity: .55; } .pulse.quiet { background: var(--terra); }
a.devline .meters { display: grid; gap: 4px; } a.devline .facts { font-size: 14px; color: var(--soft); }
a.devline .look, .flags .look { padding: 0 7px; border: 1.5px solid var(--terra); border-radius: 5px; color: var(--terra); font-family: var(--serif); font-size: 12px; white-space: nowrap; } .look.bad { background: var(--terra); color: #fffaf0 !important; }
a.devline .flags { display: flex; flex-wrap: wrap; gap: 6px; }
.dot { width: 10px; height: 10px; border-radius: 50%; background: var(--line); flex: none; display: inline-block; }
.dot.good { background: var(--good); } .dot.wait { background: var(--wait); }
.avatar { display: none; }
.grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(240px, 1fr)); gap: 20px; align-items: start; }
.usercard { position: relative; display: flex; flex-direction: column; gap: 6px; padding: 16px 18px 16px 48px; background: var(--card); border-radius: 3px; box-shadow: 0 4px 12px rgba(60,35,20,.18);
  background-image: linear-gradient(90deg, transparent 0 30px, var(--margin) 30px 31px, transparent 31px); }
.usercard.wide { grid-column: 1 / -1; flex-direction: row; flex-wrap: wrap; gap: 28px; padding: 0; background: none; box-shadow: none; }
.usercard.wide .side { position: relative; flex: 1 1 280px; max-width: 380px; padding: 16px 18px 18px 48px; background: var(--card); border-radius: 3px; box-shadow: 0 4px 12px rgba(60,35,20,.18);
  background-image: linear-gradient(90deg, transparent 0 30px, var(--margin) 30px 31px, transparent 31px); align-self: flex-start; }
.usercard .who { display: flex; align-items: baseline; justify-content: space-between; gap: 12px; color: var(--ink); text-decoration: none; border-bottom: 2px solid var(--terra); padding-bottom: 4px; }
.usercard .who > span:not(.avatar) { display: flex; align-items: baseline; justify-content: space-between; gap: 10px; width: 100%; }
.usercard .who b { font-size: 20px; }
.usercard .who .note { font-style: normal; font-size: 11px; letter-spacing: 1.5px; text-transform: uppercase; }
.usercard .side { display: flex; flex-direction: column; gap: 0; }
.devrow { display: flex; align-items: center; gap: 8px; min-height: 34px; padding: 0; border-bottom: 1px solid var(--rule); color: var(--ink); text-decoration: none; background: none !important; }
.devrow b { flex: 1; font-family: var(--hand); font-weight: 400; font-size: 19px; } .devrow small { color: var(--soft); font-size: 12px; }
.devrow .note { font-family: var(--hand); font-style: normal; font-size: 18px; white-space: nowrap; }
.usercard:not(.wide) .devrow { flex-wrap: wrap; border-bottom: 0; }
.panel [data-vault] .card { background: transparent; box-shadow: none; padding: 0; }
.panel [data-vault] .card h3 { display: none; }
ul.have { list-style: none; margin: 8px 0 16px; padding: 0; } ul.have li { display: flex; align-items: center; gap: 8px; padding: 4px 0; } .connects .connect { margin: 12px 0; } .connects details.connect summary { cursor: pointer; color: var(--terra); font-weight: 600; }
.connects .connect input { width: 100%; max-width: 560px; display: block; } .connects .connect label { margin-top: 10px; } .connects [data-status]:empty { display: none; }
.usercard.wide .side form { margin-top: 14px; }
.tiles { flex: 3 1 520px; display: grid; grid-template-columns: repeat(auto-fill, minmax(140px, 1fr)); gap: 22px; align-content: start; padding: 26px 22px;
  border: 14px solid var(--frame); border-radius: 14px; background-color: var(--cork);
  background-image: radial-gradient(var(--corkdot) 1px, transparent 1.5px), radial-gradient(var(--corkdot2) 1px, transparent 1.5px); background-size: 7px 7px, 11px 11px;
  box-shadow: inset 0 0 0 2px rgba(0,0,0,.15), 0 8px 20px rgba(60,35,20,.25); }
.tile { position: relative; display: flex; flex-direction: column; align-items: flex-start; gap: 6px; padding: 28px 14px 14px; min-height: 118px; background: #efe6d6; color: #8f7d6b;
  font-weight: 700; font-size: 16px; text-decoration: none; border: 1px dashed #b9a78f; box-shadow: 0 6px 12px rgba(60,35,20,.28); transform: rotate(-1.5deg); }
.tile.on { background: var(--n1); color: var(--noteink); border: 0; }
.tile:nth-child(4n+2) { transform: rotate(1.5deg); } .tile:nth-child(4n+3) { transform: rotate(-.8deg); } .tile:nth-child(4n) { transform: rotate(2deg); }
.tile.on:nth-child(4n+2) { background: var(--n2); } .tile.on:nth-child(4n+3) { background: var(--n3); } .tile.on:nth-child(4n) { background: var(--n4); }
.tile::before { content: ""; position: absolute; top: 8px; left: 50%; width: 12px; height: 12px; margin-left: -6px; border-radius: 50%; background: #b9a78f; box-shadow: 0 2px 2px rgba(0,0,0,.35); }
.tile.on::before { background: #c0392b; } .tile.on:nth-child(4n+2)::before { background: #2c6fb0; } .tile.on:nth-child(4n+3)::before { background: #2f8a4f; } .tile.on:nth-child(4n)::before { background: #d68a1c; }
.tile:hover { transform: rotate(0) scale(1.03); }
.tile .mark { position: absolute; top: 10px; right: 10px; transform: rotate(-8deg); padding: 0 7px; border: 2px solid #a8957f; border-radius: 6px; color: #a8957f;
  font-family: var(--hand); font-weight: 400; font-size: 15px; line-height: 1.4; }
.tile .mark::after { content: "+ add"; }
.tile.on .mark { border-color: #2f7a4a; color: #2f7a4a; } .tile.on .mark::after { content: "kept"; } .tile.on.hub .mark::after { content: "hub"; }
.hubai { display: flex; align-items: flex-start; gap: 12px; margin: 0 0 16px; padding: 12px 14px; border-radius: 10px; background: #e3efe0; color: #1f5c36; }
.hubai.wait { background: #f6ead2; color: #7a5410; } .hubai .dot { margin-top: 6px; } .hubai p { margin: 4px 0 0; color: inherit; } .hubai a { color: inherit; font-weight: 700; }
@media (prefers-color-scheme: dark) { .hubai { background: #24382b; color: #cfe8d6; } .hubai.wait { background: #3d3220; color: #f1d9a8; } }
.dots { display: inline-flex; gap: 5px; margin-top: 8px; } .dots i { width: 8px; height: 8px; border-radius: 50%; background: var(--line); } .dots i.on { background: var(--good); }
#add-person { background-image: none; padding: 18px; border: 2px dashed var(--edge); background: transparent; box-shadow: none; }
#add-person h3 { color: var(--terra); }
#add-person input { width: 100%; }
.userhead { display: flex; flex-wrap: wrap; align-items: center; gap: 12px; margin: 0 0 22px; }
.userhead h1 { flex: 1; }
.split { display: flex; flex-wrap: wrap; align-items: flex-start; }
nav.side { flex: 0 0 236px; display: flex; flex-direction: column; gap: 4px; padding: 16px 0 16px 14px; border-radius: 14px 0 0 14px; background: #7a5137; box-shadow: inset 0 0 0 2px #5e3d28; }
nav.side a { display: flex; align-items: center; gap: 10px; min-height: 44px; padding: 0 14px 0 16px; margin-right: 14px; border-radius: 10px 0 0 10px; color: #2e211b; text-decoration: none; font-weight: 600;
  background: #f3d9a4; box-shadow: inset -6px 0 8px -6px rgba(60,35,20,.35); }
nav.side a:nth-child(5n+2) { background: #e3efe0; } nav.side a:nth-child(5n+3) { background: #fde3d6; } nav.side a:nth-child(5n+4) { background: #e6e7f5; } nav.side a:nth-child(5n) { background: #fdf6d3; }
nav.side a span.l { flex: 1; }
nav.side a .dot:not(.good) { background: #cdbfa9; }
@media (prefers-color-scheme: dark) { nav.side a:not(.on) { filter: brightness(.82); } }
nav.side a.on { margin-right: 0; background: var(--paper) !important; color: var(--terra); font-weight: 700; box-shadow: -3px 3px 8px rgba(60,35,20,.18); }
@media (prefers-color-scheme: dark) { nav.side a.on { color: var(--tan); } }
.panel { flex: 1 1 480px; min-width: 0; min-height: 560px; padding: 30px 36px 30px 72px; background-color: var(--paper); border-radius: 0 6px 6px 0; box-shadow: 0 10px 26px rgba(60,35,20,.22);
  background-image: linear-gradient(90deg, transparent 0 46px, var(--margin) 46px 48px, transparent 48px), repeating-linear-gradient(transparent 0 33px, var(--rule) 33px 34px); }
.panel > .ph { display: flex; flex-wrap: wrap; align-items: center; gap: 12px; margin: 0 0 14px; }
.panel > .ph .chip { color: var(--terra); display: flex; }
.panel > .ph h2 { margin: 0; flex: 1; font-size: 26px; }
.panel input[type=text], .panel input[type=password] { width: 100%; max-width: 560px; display: block; border: 0; border-bottom: 2px solid #9fb6cf; border-radius: 0; background: transparent;
  font-family: var(--hand); font-size: 21px; color: var(--pen); padding: 6px 2px; }
.panel .tools input[type=text], .panel .tools input[type=password] { width: auto; display: inline-block; font-size: 19px; }
.panel .card { background: var(--card); border-radius: 3px; }
.panel .locked { background: transparent; border: 2px dashed var(--edge); }
.tools { display: flex; flex-wrap: wrap; gap: 10px; align-items: center; margin: 12px 0; }
.kind { margin: 14px 0 0; padding: 12px 0 0; border-top: 1px dashed var(--edge); } .kind:first-of-type { border-top: 0; padding-top: 0; } .kind h4 { margin: 0 0 4px; font-size: 16px; }
.tools form { display: flex; flex-wrap: wrap; gap: 8px; margin: 0; align-items: center; }
.device h3 { display: flex; align-items: center; gap: 10px; margin: 0; font-family: var(--hand); font-weight: 400; font-size: 22px; }
.device .facts { color: var(--soft); font-size: 14px; margin-top: 4px; }
.device .look { padding: 0 7px; border: 1.5px solid var(--terra); border-radius: 5px; color: var(--terra); font-family: var(--serif); font-size: 12px; }
.devrow.look small { color: var(--terra); }
.backup select { min-height: 38px; padding: 4px 8px; } .backup button { min-height: 38px; padding: 0 14px; font-size: 14px; }
.hubcopies { margin-top: 28px; } .hubcopies td { font-family: var(--serif); font-size: 15px; }
.card.backups td { font-family: var(--serif); font-size: 15px; vertical-align: top; }
.actions { margin-top: 12px; padding-top: 10px; border-top: 1px dashed var(--edge); } .actions .tools { margin: 0; } .actions .tools button { min-height: 38px; padding: 0 14px; font-size: 14px; }
ul.asked { list-style: none; margin: 8px 0 0; padding: 0; font-size: 14px; color: var(--soft); } ul.asked li { display: flex; flex-wrap: wrap; align-items: center; gap: 6px; padding: 2px 0; }
ul.asked li.done b { color: var(--good); } ul.asked li.failed b, ul.asked li.failed { color: var(--terra); } ul.asked form { margin: 0; display: inline; }
button.link { min-height: 0; padding: 0 4px; border: 0; background: none; box-shadow: none; color: var(--terra); font-weight: 600; font-size: 14px; text-decoration: underline; }
.health { margin: 10px 0 4px; display: grid; gap: 6px; max-width: 520px; }
.meter { display: grid; grid-template-columns: 70px 1fr auto; gap: 10px; align-items: center; font-size: 14px; color: var(--soft); }
.meter i { height: 10px; border-radius: 5px; background: var(--rule); overflow: hidden; } .meter b { display: block; height: 100%; background: var(--good); }
.meter.low b { background: var(--terra); } .meter.low em { color: var(--terra); } .meter em { font-style: normal; }
.problem { font-size: 14px; color: var(--soft); } .problem summary { cursor: pointer; } .problem.error summary { color: var(--terra); }
.problem code { display: block; margin-top: 4px; padding: 6px 8px; background: rgba(0,0,0,.04); white-space: pre-wrap; word-break: break-word; font-size: 12px; }
.locked { display: flex; flex-direction: column; align-items: flex-start; gap: 10px; padding: 18px; border-radius: 8px; color: var(--soft); font-style: italic; }
label.tick { display: flex; flex-wrap: wrap; align-items: center; gap: 2px 10px; margin: 0; min-height: 44px; padding: 6px 12px; text-transform: none; letter-spacing: 0;
  font-family: var(--hand); font-size: 19px; color: var(--ink); background: var(--paper); border: 1px solid var(--line); border-radius: 4px; }
label.tick input { width: 20px; height: 20px; margin: 0; flex: none; accent-color: var(--good); }
label.tick small { color: var(--soft); font-family: var(--serif); font-size: 12px; }
label.switch { display: inline-flex; align-items: center; gap: 10px; margin: 0; font-size: 17px; text-transform: none; letter-spacing: 0; color: var(--ink); }
label.switch input { width: 22px; height: 22px; margin: 0; accent-color: var(--good); }
.ticks { display: grid; grid-template-columns: repeat(auto-fill, minmax(210px, 1fr)); gap: 8px; }
.topic { grid-column: 1 / -1; margin: 12px 0 0; color: var(--terra); font-style: italic; }
#vault .link { display: grid; grid-template-columns: minmax(0, 1fr); gap: 6px; margin: 0 0 12px; }
@media (min-width: 760px) { #vault .link { grid-template-columns: minmax(120px, 1fr) minmax(0, 2.4fr) auto; align-items: center; margin-bottom: 8px; } }
.log table td { font-family: var(--serif); font-size: 15px; vertical-align: top; } .log td.when { white-space: nowrap; color: var(--soft); }
.log .mark { display: inline-block; padding: 0 7px; border: 1.5px solid var(--edge); border-radius: 5px; font-size: 12px; white-space: nowrap; color: var(--soft); }
.log .mark.warn { border-color: var(--terra); color: var(--terra); }
@media (max-width: 560px) { .log td.note { display: none; } }
.games { display: grid; grid-template-columns: repeat(auto-fill, minmax(230px, 1fr)); gap: 22px; }
/* a person's stats (player_page), and the Players card on the Games page */
.statrow { display: grid; grid-template-columns: repeat(auto-fit, minmax(150px, 1fr)); gap: 14px; margin: 0 0 24px; }
.stat { background: var(--card, #fffaf0); border: 1px solid var(--edge); border-radius: 12px; padding: 12px 14px; display: flex; flex-direction: column; box-shadow: 0 2px 0 rgba(0,0,0,.08); }
.stat b { font-size: 34px; line-height: 1.1; color: var(--terra); font-family: var(--serif); } .stat span { font-weight: 600; } .stat small { color: var(--soft); }
table.stats { width: 100%; border-collapse: collapse; } table.stats th { text-align: right; font-size: 12px; text-transform: uppercase; letter-spacing: .04em; color: var(--soft); padding: 4px 8px; }
table.stats td { text-align: right; padding: 6px 8px; border-top: 1px dashed var(--edge); } table.stats th:first-child, table.stats td:first-child { text-align: left; }
table.stats td:first-child svg { vertical-align: -3px; margin-right: 6px; color: var(--terra); }
.playerlist { display: grid; grid-template-columns: repeat(auto-fill, minmax(190px, 1fr)); gap: 10px; }
a.player { display: flex; flex-direction: column; padding: 10px 12px; border: 1px solid var(--edge); border-radius: 10px; text-decoration: none; color: inherit; } a.player.me { border-color: var(--terra); }
a.player b { font-family: var(--hand); font-size: 21px; } a.player span { font-size: 13px; color: var(--soft); }
/* a game's board on its page (boards.py) */
table.gboard { border-collapse: collapse; margin: 6px 0 10px; font-family: var(--sans, sans-serif); }
table.gboard td, table.gboard th { text-align: center; padding: 0; }
table.gboard.wt { --c: min(34px, calc((100vw - 96px) / 15)); table-layout: fixed; border: 2px solid #2e211b; }
table.gboard.wt td { border: 1px solid #cdbfae; width: var(--c); height: var(--c); min-width: var(--c); line-height: 1; overflow: hidden; font-size: calc(var(--c) * 0.56); font-weight: 700; color: #b9a995; background: #fffdf8; }
table.gboard.wt td.b { font-size: calc(var(--c) * 0.3); font-weight: 400; color: #5c4a3d; }
table.gboard.wt td.tw { background: #e9a08d; } table.gboard.wt td.dw { background: #f3cdbf; } table.gboard.wt td.tl { background: #9dbfd6; } table.gboard.wt td.dl { background: #d3e3ee; }
table.gboard.wt td.wtile { background: #f6e3b4; color: #2e211b; border-color: #a58b5b; } table.gboard.wt td.wtile.new { outline: 2px solid #2e211b; outline-offset: -2px; } table.gboard.wt td.wtile.blank { font-style: italic; font-weight: 400; }
ol.plays { list-style: none; margin: 0 0 10px; padding: 0; max-height: 260px; overflow: auto; } ol.plays li { display: flex; justify-content: space-between; gap: 10px; padding: 3px 0; border-bottom: 1px dashed var(--edge); } ol.plays li span { color: var(--soft); font-size: 14px; }
.seas { display: flex; flex-wrap: wrap; gap: 18px; } figure.sea { margin: 0; } figure.sea figcaption { font-size: 14px; margin-bottom: 4px; }
table.gboard.bs { --c: min(30px, calc((100vw - 110px) / 11)); table-layout: fixed; } table.gboard.bs th { font-size: 11px; font-weight: 400; color: #7a6252; width: var(--c); height: calc(var(--c) * 0.7); }
table.gboard.bs td { border: 1px solid #9db7c7; width: var(--c); height: var(--c); line-height: 1; background: #e6f1f7; font-size: calc(var(--c) * 0.5); color: #4a6a7d; }
table.gboard.bs td.ship { background: #b9b2aa; } table.gboard.bs td.hit { background: #f1b3a6; color: #8b1e10; font-weight: 700; } table.gboard.bs td.sunk { background: #2e211b; color: #fff; font-weight: 700; }
.hang .word { display: flex; flex-wrap: wrap; gap: 6px; margin: 8px 0 12px; } .hang .word .l { width: 30px; height: 38px; border-bottom: 3px solid currentColor; text-align: center; font-size: 26px; font-weight: 700; line-height: 34px; } .hang .word .l.late { color: #a39384; } .hang .word .gap { width: 16px; }
.fives { display: flex; flex-wrap: wrap; gap: 10px 28px; } figure.five { margin: 0; } figure.five figcaption { margin: 4px 0; }
table.gboard.five { border-collapse: separate; border-spacing: 3px; } table.gboard.five td { width: 30px; height: 30px; font-size: 16px; font-weight: 700; border-radius: 5px; color: #fffaf0; background: #8a7765; }
table.gboard.five td.g { background: #3f8f5b; } table.gboard.five td.y { background: #d9a930; color: #2e211b; }
table.gboard.bingo th { width: 28px; font-size: 16px; color: var(--terra); } table.gboard.bingo td { width: 30px; height: 26px; font-size: 12px; color: #b9a995; border: 1px solid var(--edge); } table.gboard.bingo td.called { background: #2e211b; color: #fff; font-weight: 700; }
table.gboard.mancala td, table.gboard.mancala th { border: 2px solid #8a6a45; background: #ecd3ac; width: 44px; height: 44px; font-size: 18px; font-weight: 700; border-radius: 22px; } table.gboard.mancala th.store { background: #fffdf8; border-radius: 16px; font-size: 22px; }
table.gboard.results td, table.gboard.results th { padding: 4px 10px; text-align: left; border-bottom: 1px dashed var(--edge); }
dl.facts { display: grid; grid-template-columns: max-content 1fr; gap: 4px 14px; margin: 0; } dl.facts dt { color: var(--soft); } dl.facts dd { margin: 0; }
.gamesplit { display: flex; flex-wrap: wrap; gap: 26px; align-items: flex-start; } .gamesmain { flex: 3 1 520px; min-width: 0; }
aside.feed { flex: 1 1 280px; margin: 0; } ul.feed { list-style: none; margin: 0; padding: 0; }
.leaderboard .period h3 { margin: 18px 0 8px; } .leaderboard .boards { display: grid; grid-template-columns: repeat(auto-fill, minmax(190px, 1fr)); gap: 14px 22px; }
.leaderboard h4 { margin: 0 0 6px; font-size: 13px; text-transform: uppercase; letter-spacing: .04em; color: var(--muted, #6b6b6b); }
ol.board { list-style: none; margin: 0; padding: 0; } ol.board li { display: flex; gap: 8px; align-items: baseline; padding: 4px 0; border-bottom: 1px solid var(--rule); }
ol.board li b { margin-left: auto; } ol.board li.me { font-weight: 600; } ol.board .place { width: 1.4em; color: var(--terra); font-weight: 700; }
/* (the activity scrolls inside its card, not down the whole page) */
aside.feed ul.feed { max-height: min(560px, 70vh); overflow-y: auto; overscroll-behavior: contain; padding-right: 8px; scrollbar-width: thin; }
ul.feed li { display: grid; grid-template-columns: 1fr auto; gap: 2px 10px; padding: 8px 0; border-bottom: 1px solid var(--rule); font-size: 15px; }
ul.feed li a { grid-column: 1 / -1; display: flex; align-items: center; gap: 6px; color: var(--terra); font-size: 13px; text-decoration: none; font-weight: 600; }
ul.feed li time { color: var(--soft); font-size: 13px; white-space: nowrap; }
section.shelf { margin: 0 0 26px; } section.shelf h2 { font-family: var(--hand); font-weight: 400; font-size: 26px; color: var(--terra); }
section.shelf h2 small { font-family: var(--serif); font-size: 14px; color: var(--soft); }
a.card.game { text-decoration: none; } .game .gh { display: flex; align-items: center; gap: 8px; color: var(--terra); } .game .gh b { color: #2e211b; font-size: 18px; }
ul.players { list-style: none; margin: 0; padding: 0; } ul.players li { display: flex; justify-content: space-between; gap: 8px; padding: 2px 0; font-family: var(--hand); font-size: 19px; color: #2e211b; }
ul.players li.turn span::before { content: "▸ "; color: var(--terra); } ul.players li.asked { color: #7a6252; } ul.players li i { font-size: 14px; }
.state.you { background: var(--terra); color: #fffaf0 !important; } .state.open { border-color: var(--good) !important; color: var(--good) !important; } .state.warn { border-color: var(--bad) !important; color: var(--bad) !important; }
.game.big { transform: none !important; max-width: 520px; } .userhead .state { padding: 0 10px; border: 2px solid var(--terra); border-radius: 6px; color: var(--terra); font-family: var(--hand); font-size: 18px; }
#game-settings, #room { margin-top: 24px; } #game-settings input[type=text], #room input[type=text] { max-width: 160px; }
.game { position: relative; display: flex; flex-direction: column; gap: 12px; padding: 14px 14px 22px; background: #fffaf0; color: #2e211b; transform: rotate(-1deg); box-shadow: 0 6px 14px rgba(60,35,20,.25); }
.game:nth-child(even) { transform: rotate(1.2deg); }
.game .state { align-self: flex-start; padding: 0 8px; border: 2px solid var(--terra); border-radius: 6px; color: var(--terra); font-family: var(--hand); font-size: 17px; transform: rotate(-4deg); }
.game .note { color: #7a6252; }
table { border-collapse: collapse; width: 100%; } td { padding: 8px 6px; border-bottom: 1px solid var(--rule); font-family: var(--hand); font-size: 19px; }
@media (max-width: 760px) { nav.side { flex: 1 1 100%; flex-direction: row; overflow-x: auto; padding: 12px 12px 0; border-radius: 14px 14px 0 0; }
  nav.side a { flex: none; margin: 0; border-radius: 10px 10px 0 0; padding: 0 12px; } nav.side a.on { margin: 0; }
  .panel { flex-basis: 100%; border-radius: 0 0 6px 6px; padding: 24px 18px 24px 56px; } }
/* (six tabs for a manager: between a phone and a wide screen the hub's name gives way so they stay on one line) */
@media (max-width: 1180px) { header.top .brand span.t { display: none; } header.top a.tab { padding: 0 12px; gap: 6px; } }
@media (max-width: 560px) { header.top { padding: 12px 12px 24px; gap: 6px; flex-wrap: nowrap; } header.top .brand { flex: 1 1 auto; } header.top .brand span.t, header.top span.who { display: none; }
  header.top a.tab { padding: 0 11px; } header.top a.tab span.l { display: none; } .lockbtn { padding: 0 12px 0 6px; } .lockbtn .l { display: none; } .pop { right: 8px; top: 64px; }
  main { padding: 18px 12px 32px; } nav.side a span.l { display: none; } .tiles { padding: 18px 14px; border-width: 10px; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 16px; } h1 { font-size: 24px; } }
@media (max-width: 460px) { header.top { flex-wrap: wrap; row-gap: 8px; } header.top a.tab { padding: 0 9px; } }
.wide { overflow-x: auto; }
.ai { display: flex; flex-direction: column; gap: 22px; } .ai h1 { margin: 0; } .ai h2 { margin: 0; font-size: 21px; } .ai .grow { flex: 1 1 auto; min-width: 0; } .ai .soft { color: var(--soft); font-size: 14px; } .ai .note.bad, .ai .err { color: var(--bad); }
.ai-head { display: flex; flex-wrap: wrap; align-items: center; gap: 14px; } .ai-pill { display: inline-flex; align-items: center; gap: 8px; border-radius: 999px; padding: 6px 14px; font-weight: 600; font-size: 15px; background: var(--line); }
.ai-pill .dot { width: 10px; height: 10px; border-radius: 50%; background: var(--off); } .ai-pill.on { background: #e3efe0; color: #1f5c36; } .ai-pill.on .dot { background: var(--good); }
.segs { display: flex; flex-wrap: wrap; background: var(--paper); border: 1px solid var(--edge); border-radius: 999px; padding: 3px; } .segs a.seg { padding: 7px 14px; border-radius: 999px; color: var(--ink); text-decoration: none; font-size: 14px; } .segs a.seg.on { background: var(--ink); color: var(--paper); }
.ai-cards { display: grid; grid-template-columns: repeat(auto-fit, minmax(250px, 1fr)); gap: 18px; } .ai-card, .ai-panel, .ai-person { background: var(--card); border: 1px solid var(--edge); border-radius: 14px; padding: 20px 22px; display: flex; flex-direction: column; gap: 10px; }
.ai-card .k, .ai-prices .k { font-size: 13px; letter-spacing: .08em; text-transform: uppercase; color: var(--soft); } .ai-card .big { display: flex; flex-wrap: wrap; align-items: baseline; gap: 10px; } .ai-card .big b { font-size: 42px; line-height: 1.1; } .ai-card .big span { color: var(--soft); }
.ai .terra { color: var(--terra); } .ai .good { color: var(--good); } .ai .wait { color: var(--wait); }
.meter { height: 12px; background: var(--line); border-radius: 999px; overflow: hidden; } .meter.thin { height: 8px; } .meter i { display: block; height: 100%; background: var(--terra); border-radius: 999px; }
.spark { display: flex; align-items: flex-end; gap: 3px; height: 40px; } .spark i { flex: 1 1 0; background: var(--cork); border-radius: 2px; min-width: 3px; }
.ai .row { display: flex; flex-direction: row; align-items: center; gap: 14px; } #ai-settings { display: flex; flex-direction: column; gap: 22px; margin: 0; } .ai .row.wrap { flex-wrap: wrap; } .ai-panel > .row { flex-wrap: wrap; } .key { display: inline-flex; align-items: center; gap: 6px; font-size: 14px; } .key i { width: 12px; height: 12px; border-radius: 3px; display: inline-block; }
.ai-bars { display: flex; align-items: stretch; gap: 6px; height: 200px; } .ai-bars .col { flex: 1 1 0; display: flex; flex-direction: column; gap: 6px; min-width: 14px; } .ai-bars .stack { flex: 1 1 auto; display: flex; flex-direction: column; justify-content: flex-end; border-bottom: 1.5px solid var(--edge); }
.ai-bars .stack i { display: block; } .ai-bars .stack i:first-child { border-radius: 3px 3px 0 0; } .ai-bars .col > span { font-size: 12px; color: var(--soft); text-align: center; }
.ai-split { display: flex; flex-wrap: wrap; gap: 22px; align-items: flex-start; } .ai-people { flex: 999 1 560px; min-width: 0; display: flex; flex-direction: column; gap: 14px; } .ai-uses { flex: 1 1 320px; min-width: 0; }
.ai-person .who { display: flex; align-items: center; gap: 12px; } .ai-person .right { text-align: right; } .ai-person .sum { font-size: 22px; } .kin { display: grid; grid-template-columns: minmax(0, 1.3fr) minmax(0, 2fr) 76px 64px; gap: 12px; align-items: center; } .kin b, .kin .soft { text-align: right; }
.ai .hand { font-family: var(--hand); font-size: 18px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; } .use { display: flex; flex-direction: column; gap: 5px; } .use .line { display: flex; gap: 10px; align-items: baseline; } .use .line b { min-width: 54px; text-align: right; } .use .line .soft { white-space: nowrap; }
.req { display: grid; grid-template-columns: 12px 100px minmax(0, 1.2fr) minmax(0, 1.2fr) 150px 70px; gap: 12px; align-items: center; padding: 10px 0; border-top: 1px solid var(--line); } .req .who { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; } .req .tok, .req > b { text-align: right; }
.req .st { width: 12px; height: 12px; border-radius: 50%; } .req .st.ok { background: var(--good); } .req .st.bad { background: var(--bad); } .ai .chip { background: var(--line); border-radius: 999px; padding: 3px 10px; font-size: 14px; } .req .err { font-size: 13px; }
.svcs { display: grid; grid-template-columns: repeat(auto-fit, minmax(200px, 1fr)); gap: 10px; } .svc { display: flex; flex-direction: column; gap: 2px; border: 1px solid var(--edge); border-radius: 12px; padding: 12px 14px; cursor: pointer; text-transform: none; letter-spacing: 0; font-size: 16px; color: var(--ink); margin: 0; }
.svc input { position: absolute; opacity: 0; } .svc:has(input:checked) { border: 2px solid var(--terra); background: var(--room); } .svc:has(input:focus-visible) { outline: 2px solid var(--pen); } .ai-url { display: none; flex-direction: column; } .ai-set:has(#svc-openai:checked) .ai-url { display: flex; }
.ai-set .sub { margin: 6px 0 0; } .ai-set select, .ai-set input[type=text], .ai-set input[type=password] { width: 100%; box-sizing: border-box; } .ai-key { display: flex; flex-wrap: wrap; align-items: center; gap: 10px; border: 1px solid var(--edge); border-radius: 10px; padding: 10px 12px; background: var(--room); } .ai-key svg { color: var(--good); }
.ai .lead { font-size: 18px; } .toggle { position: relative; flex: none; width: 60px; height: 34px; margin: 0; } .toggle input { position: absolute; opacity: 0; width: 100%; height: 100%; margin: 0; cursor: pointer; } .toggle span { position: absolute; inset: 0; border-radius: 999px; background: var(--off); pointer-events: none; }
.toggle span::after { content: ""; position: absolute; top: 3px; left: 3px; width: 28px; height: 28px; border-radius: 50%; background: var(--paper); } .toggle input:checked + span { background: var(--good); } .toggle input:checked + span::after { left: 29px; } .toggle input:focus-visible + span { outline: 2px solid var(--pen); outline-offset: 2px; }
.ai-limits { display: grid; grid-template-columns: minmax(0, 1fr) minmax(0, 1.6fr) 120px; gap: 14px 16px; align-items: center; } .ai-limits .money { display: flex; align-items: center; gap: 4px; margin: 0; text-transform: none; letter-spacing: 0; font-size: 16px; color: var(--ink); } .ai-limits .money input { width: 90px; min-width: 0; }
.ai-prices { display: grid; grid-template-columns: minmax(0, 1fr) 100px 100px; min-width: 360px; } .ai-prices > * { padding: 8px 0; border-top: 1px solid var(--line); } .ai-prices > :nth-child(3n+2), .ai-prices > :nth-child(3n) { text-align: right; } .ai-prices .k { border-top: 0; }
.ai details summary { cursor: pointer; color: var(--terra); padding: 8px 0; } .ai button.ghost { background: transparent; color: var(--terra); border: 1.5px solid var(--terra); } .iconbtn.round { width: 44px; height: 44px; border-radius: 50%; border: 1px solid var(--edge); display: inline-flex; align-items: center; justify-content: center; background: var(--paper); color: var(--ink); }
@media (max-width: 640px) { .req { grid-template-columns: 12px minmax(0, 1fr) 64px; } .req > .soft:nth-child(2), .req .tok { display: none; } .req > span:nth-child(4) { grid-column: 2 / 4; } .kin { grid-template-columns: minmax(0, 1fr) 64px; } .kin .meter, .kin .soft { display: none; } .ai-limits { grid-template-columns: minmax(0, 1fr) 110px; } .ai-limits .meter { display: none; } .ai-card .big b { font-size: 36px; } }
"""

SERVICES = {
    "books": "Books", "audiobooks": "Audiobooks", "music": "Music", "notes": "Notes", "calendar": "Calendar",
    "photos": "Photos", "house": "House", "recipes": "Recipes",
}

# Icons: one stroked path each (24x24), drawn inline (the pages load nothing else).
ICONS = {
    "cardthemes": "M8 3h12v16H8zM4 6v16h12M14 7l3 4-3 4-3-4z",
    "users": "M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2M9 11a4 4 0 1 0 0-8 4 4 0 0 0 0 8M22 21v-2a4 4 0 0 0-3-3.87M16 3.13a4 4 0 0 1 0 7.75",
    "games": "M6 12h4M8 10v4M15 13h.01M18 11h.01M17.3 5H6.7a4 4 0 0 0-4 3.6L2 15a3 3 0 0 0 5.2 2.1L9 15h6l1.8 2.1A3 3 0 0 0 22 15l-.7-6.4A4 4 0 0 0 17.3 5z",
    "out": "M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4M16 17l5-5-5-5M21 12H9",
    "locked": "M5 11h14v10H5zM8 11V7a4 4 0 0 1 8 0v4",
    "unlocked": "M5 11h14v10H5zM8 11V7a4 4 0 0 1 7.5-2",
    "kindle": "M7 2h10a2 2 0 0 1 2 2v16a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2zM11 18h2",
    "devices": "M7 2h10a2 2 0 0 1 2 2v16a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2zM11 18h2",
    "play": "M7 4v16l13-8z", "customization": "M12 3a9 9 0 1 0 0 18c1 0 1.5-.7 1.5-1.5 0-.4-.2-.8-.4-1.1-.3-.3-.4-.6-.4-1 0-.8.7-1.5 1.5-1.5H16a5 5 0 0 0 5-5c0-4.4-4-8-9-8zM7.5 11.5h.01M10.5 7.5h.01M15.5 8.5h.01", "plus": "M12 5v14M5 12h14", "back": "M15 18l-6-6 6-6", "chev": "M9 18l6-6-6-6", "check": "M20 6L9 17l-5-5",
    "refresh": "M21 12a9 9 0 1 1-3-6.7L21 8M21 3v5h-5",
    "account": "M20 21v-2a4 4 0 0 0-4-4H8a4 4 0 0 0-4 4v2M12 11a4 4 0 1 0 0-8 4 4 0 0 0 0 8",
    "books": "M4 19.5A2.5 2.5 0 0 1 6.5 17H20V2H6.5A2.5 2.5 0 0 0 4 4.5v15zM4 19.5A2.5 2.5 0 0 0 6.5 22H20v-5",
    "notes": "M12 20h9M16.5 3.5a2.1 2.1 0 0 1 3 3L7 19l-4 1 1-4z",
    "photos": "M3 5h18v14H3zM8.5 10a1.5 1.5 0 1 0 0-3 1.5 1.5 0 0 0 0 3zM21 15l-5-5L5 19",
    "recipes": "M3 2v7a2 2 0 0 0 2 2h4a2 2 0 0 0 2-2V2M7 2v20M21 15V2a5 5 0 0 0-5 5v6a2 2 0 0 0 2 2h3zm0 0v7",
    "house": "M3 10l9-7 9 7v10a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2zM9 22V12h6v10",
    "calendar": "M3 4h18v18H3zM16 2v4M8 2v4M3 10h18",
    "music": "M9 18V5l12-2v13M9 18a3 3 0 1 1-6 0 3 3 0 0 1 6 0zM21 16a3 3 0 1 1-6 0 3 3 0 0 1 6 0z",
    "podcasts": "M12 2a3 3 0 0 0-3 3v6a3 3 0 0 0 6 0V5a3 3 0 0 0-3-3zM19 10v1a7 7 0 0 1-14 0v-1M12 18v4M8 22h8",
    "dailypaper": "M4 4h13v16H6a2 2 0 0 1-2-2zM17 8h3v10a2 2 0 0 1-2 2M8 8h5M8 12h5M8 16h5",
    "ai": "M12 3l1.9 5.8L20 11l-6.1 2.2L12 19l-1.9-5.8L4 11l6.1-2.2z",
    "paper": "M4 22h16a2 2 0 0 0 2-2V4a2 2 0 0 0-2-2H8a2 2 0 0 0-2 2v16a2 2 0 0 1-4 0v-9h4M18 14h-8M15 18h-5M10 6h8v4h-8z",
    "papers": "M7 3h8l4 4v14H7zM15 3v4h4M10 12h6M10 15.5h6M10 19h4",
    "wallpapers": "M3 5h18v14H3zM3 15l5-5 4 4 3-3 6 6M15.5 9.5h.01",
    "ornaments": "M8 21h8M10 21v-3h4v3M12 18c-3 0-5-2.5-5-6 0-2 1-4 2-5h6c1 1 2 3 2 5 0 3.5-2 6-5 6zM9 4h6",
    "stickers": "M15.5 3H5a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h14a2 2 0 0 0 2-2V8.5zM15 3v6h6M8.5 13h.01M15.5 13h.01M9.5 16.5s1 1 2.5 1 2.5-1 2.5-1",
    "notes": "M6 3h11a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H6zM6 3v18M9.5 8h6M9.5 12h6M9.5 16h3M4 7h4M4 12h4M4 17h4",
    "trophy": "M8 21h8M12 17v4M7 4h10v5a5 5 0 0 1-10 0zM17 5h3v2a3 3 0 0 1-3 3M7 5H4v2a3 3 0 0 0 3 3",
    "activity": "M22 12h-4l-3 9L9 3l-3 9H2",
    "ai": "M12 3l1.9 4.6L18.5 9l-4.6 1.9L12 15.5l-1.9-4.6L5.5 9l4.6-1.4zM19 15l.9 2.1L22 18l-2.1.9L19 21l-.9-2.1L16 18l2.1-.9z",
}

# A person's page: what's down its side. Sign-ins (`services`, the vault's) only for managers.
CATEGORIES = [
    ("books", "Books", ("bookorbit", "grimmory"), "BookOrbit or Grimmory: one library at a time."),
    ("notes", "Notes", ("memos",), "Memos, for the Notes tab."),
    ("photos", "Photos", ("immich",), "Immich, for sleep-screen pictures."),
    ("recipes", "Recipes", ("mealie",), "Mealie, for the Recipes tab."),
    ("house", "House", ("homeassistant", "musicassistant"), "Home Assistant, for the House tab; Music Assistant, so a Bluetooth Kindle can play on the house's speakers."),
    ("calendar", "Calendar", ("caldav", "calendar_links"), "Calendar links and a CalDAV account."),
    ("music", "Music", ("plex",), "Plex, for the Music tab."),
    ("podcasts", "Podcasts", ("pinepods",), "PinePods, for the Podcasts tab."),
    ("ai", "AI", ("ai_claude", "ai_openai"), "Claude, or a service that speaks OpenAI's API."),
]
# What a Kindle says it's connected to (its check-in's `accounts`), by the category on a person's page.
ACCOUNT_CATEGORIES = {"books": "books", "notes": "notes", "photos": "photos", "recipes": "recipes", "house": "house", "calendar": "calendar", "music": "music"}

# What a person can connect themselves, from their own page (static/connect.js seals it for their Kindles): the
# service's name and its fields (name, label, secret, may be empty). The same fields as the vault's SERVICES
# (static/vault.js; a test keeps them in step): the Kindle connects with exactly these names.
CONNECT_FIELDS = {
    "bookorbit": ("BookOrbit", [("server", "Address", False, False), ("api_key", "API key", True, False)]),
    "grimmory": ("Grimmory", [("server", "Address", False, False), ("username", "User name", False, False), ("password", "Password", True, False)]),
    "memos": ("Memos", [("server", "Address", False, False), ("token", "Access token", True, False)]),
    "immich": ("Immich", [("server", "Address", False, False), ("key", "API key", True, False)]),
    "mealie": ("Mealie", [("server", "Address", False, False), ("token", "API token", True, False)]),
    "homeassistant": ("Home Assistant", [("server", "Address", False, False), ("token", "Long-lived access token", True, False)]),
    "musicassistant": ("Music Assistant", [("server", "Address", False, False), ("token", "Long-lived token", True, False)]),
    "caldav": ("CalDAV", [("server", "Address", False, False), ("username", "User name", False, False), ("password", "Password or app password", True, False)]),
    "plex": ("Plex", [("token", "Plex token", True, False)]),
    "pinepods": ("PinePods", [("server", "Address", False, False), ("key", "API key", True, False)]),
    "ai_claude": ("Claude", [("key", "API key", True, False), ("model", "Model (empty: GZreader's own choice)", False, True)]),
    "ai_openai": ("an OpenAI-style service", [("server", "Address (https://api.openai.com/v1, or your own)", False, False), ("key", "API key", True, False),
                                               ("model", "Model", False, False)]),
}
# (where to make the key: shown above the form; as the vault's `needs`)
CONNECT_WHERE = {
    "bookorbit": "In BookOrbit: Settings → You → API keys → Create API key (read and write, all your libraries; KOReader sync ticked).",
    "immich": "In Immich: your picture → Account Settings → API Keys → New API Key (album.read, asset.read, asset.view).",
    "memos": "In Memos: Settings → My account → Access tokens → Create.",
    "mealie": "In Mealie: your profile → Manage Your API Tokens → Generate.",
    "homeassistant": "In Home Assistant: your profile → Security → Long-lived access tokens → Create token.",
    "musicassistant": "In Music Assistant: Settings → your profile → Long-lived access tokens → create one.",
    "pinepods": "In PinePods: Settings → API keys → create one (it's shown once).",
    "caldav": "For iCloud, an app-specific password from account.apple.com.",
    "plex": "Your Plex token (plex.tv): a manager can also sign in to Plex for you from their page.",
}


def action_name(row):
    """What an action is called on a Kindle's card: a connect action by its service."""
    if row["action"] == "connect":
        try:
            service = json.loads(row["payload"] or "{}").get("service")
        except (ValueError, IndexError, KeyError):
            service = None
        if service == PAPER_FEED:
            return "Add a feed to the daily paper"
        return "Connect " + CONNECT_FIELDS.get(service, (service or "a service",))[0]
    return ACTION_NAMES.get(row["action"], row["action"])


# A feed for a person's own daily paper, added on their own page: sealed for each of their Kindles as a sign-in is
# (static/connect.js, service "paper_feed", { url, name?, topic? }); the Kindle adds it to its own feeds
# (gzreader_hubactions.lua), which then go sealed to their other Kindles as before.
PAPER_FEED = "paper_feed"


def paper_feed_form(entry):
    """A member's own page → Daily paper: add a feed to their own paper (no <form>: without the page's script nothing
    is sent; the address can carry a key)."""
    ready = [k for k in entry.get("kindles", []) if k["pub"]]
    if not entry.get("kindles"):
        return '<p class="note">Add a Kindle first (Kindles): a feed you add here goes to your Kindles.</p>'
    if not ready:
        return '<p class="note">Your Kindles haven\'t checked in with this hub since joining: they can\'t take a feed yet. Turn on their Wi-Fi.</p>'
    fields = (("url", "The feed's address", False), ("name", "Its name (optional)", True), ("topic", "Section (optional: a new name makes a new section)", True))
    inputs = "".join('<label for="c-paper-%s">%s</label><input id="c-paper-%s" type="text" data-field="%s"%s autocomplete="off" spellcheck="false"%s>'
                     % (f, escape(label), f, f, "" if optional else " required", ' placeholder="https://example.com/feed.xml"' if f == "url" else "")
                     for f, label, optional in fields)
    return ('<div class="connect card" data-connect="%s" data-name="a feed"><h3>Add a feed</h3><p class="note">A site\'s list of its newest stories '
            '(RSS or Atom), in your paper under its section. The address is locked in this browser for %s alone: the hub can\'t read it. '
            '%s it at %s next check-in, then your other Kindles get it too.</p>%s'
            '<div class="tools"><button type="button" data-send>Send to my Kindles</button></div><p class="note" data-status role="status"></p></div>'
            % (PAPER_FEED, " and ".join('"%s"' % escape(k["name"]) for k in ready), "It adds" if len(ready) == 1 else "Each adds",
               "its" if len(ready) == 1 else "their", inputs))


TONES = [("#cfe0ff", "#1d4fa8"), ("#ffe1bf", "#8a4b00"), ("#d9f2e4", "#145c3c"), ("#f7d6e6", "#8a1f52"), ("#e6defd", "#4b2fa3"),
         ("#e2f3c9", "#3d6510"), ("#fbeec2", "#6e5200"), ("#d4eef7", "#0d5a73")]


def icon(name, size=20, width=1.8):
    return ('<svg width="%d" height="%d" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="%s" stroke-linecap="round" '
            'stroke-linejoin="round" aria-hidden="true"><path d="%s"></path></svg>' % (size, size, width, ICONS[name]))


def avatar(person, size=44):
    back, ink = TONES[person["id"] % len(TONES)]
    name = person_name(person)
    return ('<span class="avatar" style="width:%dpx;height:%dpx;font-size:%dpx;background:%s;color:%s">%s</span>'
            % (size, size, max(12, size * 2 // 5), back, ink, escape(name[:1].upper() or "?")))


def page(config, title, body, user=None, csrf=None, tab=None, lock=False):
    """`tab`: "users", "devices", "games" (or "play"), "ai", "activity", or one of CUSTOMIZATION's, the one that's on. `lock`: the padlock's place (the vault's script fills it)."""
    top = ""
    if user is not None:
        # (Games: playing in the browser first, the rooms and scores a sub-tab beside it)
        tabs = [("users", "Users", "/"), ("devices", "Devices", "/devices"), ("games", "Games", "/play"), ("ai", "AI", "/ai"),
                ("activity", "Activity", "/activity")]
        # (the packs Kindles download: stickers, paper, wallpapers and ornaments, a sub-tab each; a member's own, a manager's every one)
        tabs.append(("customization", "Customization", "/sleep-and-wallpaper"))
        on = "customization" if tab in CUSTOMIZATION_KEYS else "games" if tab == "play" else tab
        for key, label, path in tabs:
            top += '<a class="tab%s" href="%s%s" title="%s">%s<span class="l">%s</span></a>' % (" on" if on == key else "", escape(config.prefix), path, label, icon(key), label)
        top += '<span class="bar"></span>'
        if lock:
            top += '<span id="lock"></span>'
        top += ('<span class="note who" title="Signed in">%s</span><form method="post" action="%s/logout">%s'
                '<button class="iconbtn" aria-label="Sign out" title="Sign out">%s</button></form>'
                % (escape(user["display_name"] or user["username"]), escape(config.prefix), hidden(csrf), icon("out")))
    # (the head says the pages can be an app on a phone's home screen: the manifest, the icons: gzhub/webapp.py; a page
    # for people without a Kindle names the guest's manifest instead: webapp.for_guest)
    from . import webapp
    return ("<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\">"
            "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">"
            "<meta name=\"robots\" content=\"noindex\"><title>%s · %s</title>%s<style>%s</style></head>"
            "<body><header class=\"top\"><a class=\"brand\" href=\"%s/\"><span class=\"logo\">GZ</span><span class=\"t\">%s</span></a>%s</header><main>%s%s</main></body></html>"
            % (escape(title), escape(getattr(config, "name", "") or "GZreader hub"), webapp.head(config), STYLE.replace("{P}", escape(config.prefix)), escape(config.prefix),
               ("<b>%s</b><i>GZreader hub</i>" % escape(config.name)) if getattr(config, "name", "") else "<b>GZreader hub</b>", top, body,
               ('<p class="note" id="build" style="margin-top:32px">Test build %s</p>' % escape(config.build)) if getattr(config, "build", "") else ""))


def hidden(csrf):
    return '<input type="hidden" name="csrf" value="%s">' % escape(csrf or "")


def money(usd):
    """$0.0042 → "$0.004", $12.3 → "$12.30": a few tenths of a cent still show."""
    usd = usd or 0
    if usd == 0:
        return "$0"
    if usd < 0.01:
        return "$%.4f" % usd
    if usd < 1:
        return "$%.3f" % usd
    return "$%.2f" % usd


def tokens(n):
    n = int(n or 0)
    return "%.1fM" % (n / 1e6) if n >= 1_000_000 else "%.1fk" % (n / 1e3) if n >= 10_000 else "{:,}".format(n)


def ai_page(config, user, csrf, s, v, period, failed, ready, model, my_limit=None, notice=None, error=None):
    """The AI tab (gzhub/aigateway.py): a manager sees the household's use, a member their own. Never a question or an
    answer: the hub doesn't keep them."""
    pre = escape(config.prefix)
    admin = bool(user["is_admin"])
    flash = ('<p class="flash ok" role="status">%s</p>' % escape(notice) if notice else "") + ('<p class="flash err" role="alert">%s</p>' % escape(error) if error else "")
    t = v["total"]
    # the title row: on or off, the period, Settings
    pill = ('<span class="ai-pill on"><span class="dot"></span>On · %s through the hub</span>' % escape(_model_name(model))) if ready \
        else '<span class="ai-pill"><span class="dot"></span>Off: each Kindle uses its own key</span>'
    q = "&failed=1" if failed else ""
    periods = "".join('<a class="seg%s" href="%s/ai?period=%s%s"%s>%s</a>' % (" on" if period == k else "", pre, k, q, ' aria-current="true"' if period == k else "", label)
                      for k, label in (("month", "This month"), ("30", "Last 30 days"), ("all", "All kept")))
    head = ('<div class="ai-head"><h1>%s</h1>%s<span class="grow"></span><nav class="segs" aria-label="Period">%s</nav>%s</div>'
            % ("AI" if admin else "Your AI use", pill if admin else "", periods,
               ('<a class="button" href="%s/ai/settings">%sSettings</a>' % (pre, icon("customization", 18))) if admin else ""))
    # the three cards
    cap = s["limit"] if admin else my_limit
    spent_label = ("Spent in %s" % v["month_name"]) if period == "month" else "Spent" if period == "all" else "Spent, last 30 days"
    if period == "month":
        meter = ""
        if cap:
            pct = min(100, round(v["month_spent"] / cap * 100))
            meter = '<div class="meter" role="img" aria-label="%d%% of the limit"><i style="width:%d%%%s"></i></div>' % (pct, pct, ";background:var(--wait)" if pct >= 80 else "")
        pace = ""
        if v["month_spent"] and v["day"] < v["days_in"]:
            pace = "At this pace, about %s by %d %s." % (money(v["projected"]), v["days_in"], v["month_name"])
            if cap and v["projected"] > cap and v["month_spent"] < cap:
                at = v["day"] + int((cap - v["month_spent"]) / max(v["month_spent"] / v["day"], 1e-9))
                pace += " The limit would be reached around the %s." % _nth(min(at, v["days_in"]))
        card1 = ('<section class="ai-card"><span class="k">%s</span><div class="big"><b class="terra">%s</b><span>%s</span></div>%s<span class="note">%s</span></section>'
                 % (escape(spent_label), money(v["month_spent"]), ("of %s %s" % (money(cap), "for the household" if admin else "")) if cap else "no limit set",
                    meter, escape(pace)))
    else:
        card1 = ('<section class="ai-card"><span class="k">%s</span><div class="big"><b class="terra">%s</b></div><span class="note">This month so far: %s%s.</span></section>'
                 % (escape(spent_label), money(t["cost"]), money(v["month_spent"]), (" of %s" % money(cap)) if cap else ""))
    top = max([b["total"] for b in v["bars"]] + [0]) or 1
    spark = "".join('<i style="height:%d%%%s"></i>' % (max(6, round(b["total"] / top * 100)), ";background:var(--terra)" if n == len(v["bars"]) - 1 else "")
                    for n, b in enumerate(v["bars"][-31:]))
    card2 = ('<section class="ai-card"><span class="k">Requests</span><div class="big"><b>%s</b><span>%s in · %s out</span></div><div class="spark" aria-hidden="true">%s</div></section>'
             % ("{:,}".format(t["n_req"] or 0), tokens(t["tin"]), tokens(t["tout"]), spark))
    if v["worked"] is None:
        card3 = '<section class="ai-card"><span class="k">How it went</span><div class="big"><b>–</b></div><span class="note">Nothing asked yet.</span></section>'
    else:
        fails = ", ".join("%d %s" % (f["n"], f["why"]) for f in v["fails"][:3])
        card3 = ('<section class="ai-card"><span class="k">How it went</span><div class="big"><b class="%s">%s</b><span>answered</span></div><span>%s</span>%s</section>'
                 % ("good" if v["worked"] >= 0.95 else "wait", ("%.1f%%" % (v["worked"] * 100)).replace(".0%", "%"),
                    escape(("%d didn't: %s." % (t["failed"], fails)) if t["failed"] else "Every request was answered."),
                    ('<span class="note">Usually answers in %.1f s.</span>' % (v["median_ms"] / 1000)) if v["median_ms"] else ""))
    cards = '<div class="ai-cards">%s%s%s</div>' % (card1, card2, card3)
    # spending by day (by month, for everything kept)
    legend = "".join('<span class="key"><i style="background:%s"></i>%s</span>' % (p["colour"], escape(p["name"])) for p in v["people"]) if admin else ""
    cols = "".join('<div class="col" title="%s"><div class="stack">%s</div><span>%s</span></div>' % (
        escape("%s: %s" % (b["long"], ", ".join("%s %s" % (x["name"], money(x["cost"])) for x in b["parts"]) or "nothing")),
        "".join('<i style="height:%.1f%%;background:%s"></i>' % (x["cost"] / top * 100, x["colour"]) for x in reversed(b["parts"])), escape(b["label"]))
        for b in v["bars"])
    busiest = ('<span class="note">Busiest: %s, %s</span>' % (escape(v["busiest"]["long"]), money(v["busiest"]["total"]))) if v["busiest"] and v["busiest"]["total"] else ""
    chart = ('<section class="ai-panel"><div class="row"><h2>Spending by %s</h2>%s<span class="grow"></span>%s</div>'
             '<div class="wide"><div class="ai-bars" style="min-width:%dpx">%s</div></div></section>'
             % ("month" if period == "all" else "day", legend, busiest, max(320, len(v["bars"]) * 22), cols))
    # people and their Kindles
    people = ""
    if admin:
        for p in v["people"]:
            cap_p = p["limit"]
            pct = min(100, round(p["month"] / cap_p * 100)) if cap_p else None
            most = max([d["cost"] or 0 for d in p["devices"]] + [0]) or 1
            kin = "".join('<div class="kin"><span class="hand">%s</span><div class="meter thin"><i style="width:%d%%;background:%s"></i></div><span class="soft">%s</span><b>%s</b></div>'
                          % (escape(d["name"]), round((d["cost"] or 0) / most * 100), p["colour"], "{:,} asks".format(d["n_req"] or 0), money(d["cost"])) for d in p["devices"])
            people += ('<article class="ai-person"><div class="who"><span class="avatar" style="width:44px;height:44px;font-size:18px;background:%s;color:#fffaf0">%s</span>'
                       '<div class="grow"><b>%s</b><div class="soft">%s requests · %d Kindle%s</div></div><div class="right"><b class="sum">%s</b><div class="soft">%s</div></div></div>%s%s</article>'
                       % (p["colour"], escape((p["name"] or "?")[:1].upper()), escape(p["name"]), "{:,}".format(p["n_req"] or 0), len(p["devices"]),
                          "" if len(p["devices"]) == 1 else "s", money(p["cost"]),
                          ("this month %s of %s" % (money(p["month"]), money(cap_p))) if cap_p else "no limit of their own",
                          ('<div class="meter" role="img" aria-label="%d%% of their limit"><i style="width:%d%%;background:%s"></i></div>' % (pct, pct, "var(--wait)" if pct >= 80 else p["colour"])) if pct is not None else "",
                          kin))
        people = '<section class="ai-people"><h2>People and their Kindles</h2>%s</section>' % (people or '<p class="note">Nothing yet.</p>')
    most = max([u["cost"] or 0 for u in v["uses"]] + [0]) or 1
    uses = "".join('<div class="use"><div class="line"><span class="grow">%s</span><span class="soft">%s</span><b>%s</b></div><div class="meter thin"><i style="width:%d%%"></i></div></div>'
                   % (escape(u["name"]), "{:,} asks".format(u["n_req"] or 0), money(u["cost"]), round((u["cost"] or 0) / most * 100)) for u in v["uses"])
    uses = ('<section class="ai-panel ai-uses"><h2>What it was for</h2>%s<p class="note">%s</p></section>'
            % (uses or '<p class="note">Nothing yet.</p>',
               ("No price is set for %s, so it counts as $0: add one in Settings." % escape(", ".join(v["unpriced"]))) if v["unpriced"] and admin
               else "From the prices in Settings."))
    # the latest requests
    lines = "".join('<div class="req"><span class="st %s" role="img" aria-label="%s"></span><span class="soft">%s</span><span class="who"><b>%s</b> · %s</span>'
                    '<span><span class="chip">%s</span>%s</span><span class="soft tok">%s in · %s out</span><b>%s</b></div>' % (
                        "ok" if r["status"] == "ok" else "bad", "worked" if r["status"] == "ok" else "didn't work", escape(ago(r["at"])),
                        escape(r["person"]), escape(r["device"]), escape(_use(r["what"])),
                        "" if r["status"] == "ok" else ' <span class="err">%s</span>' % escape(_failure(r["status"])),
                        tokens(r["tokens_in"]), tokens(r["tokens_out"]), money(r["cost"])) for r in v["latest"])
    toggle = ('<a class="seg%s" href="%s/ai?period=%s%s">Only those that didn\'t work</a>' % (" on" if failed else "", pre, period, "" if failed else "&failed=1"))
    latest = ('<section class="ai-panel" id="ai-latest"><div class="row"><h2>Latest requests</h2><span class="grow"></span><nav class="segs">%s</nav></div>%s'
              '<p class="note">What was asked and answered isn\'t kept: only who, when, what for and how much.</p></section>'
              % (toggle, lines or '<p class="note">%s</p>' % ("No failures in this period." if failed else "None yet.")))
    body = ('<div class="ai">%s%s%s%s<div class="ai-split">%s%s</div>%s</div>'
            % (flash, head, cards, chart, people, uses, latest))
    return page(config, "AI", body, user, csrf, tab="ai")


def price_text(price):
    """What a million tokens cost, in and out, for a model picker: "$0.10 in, $0.50 out"; "free"; "price not known"."""
    if not price:
        return "price not known"
    if not price[0] and not price[1]:
        return "free"

    def one(usd):
        return ("$%.2f" % usd) if usd >= 0.01 and round(usd, 2) == round(usd, 6) else ("$%.4f" % usd).rstrip("0")
    return "%s in, %s out" % (one(price[0]), one(price[1]))


def model_picker(id_, name, label, listed, priced, chosen, same=None):
    """A model picker (the AI settings' and the Daily paper's): a <select name> of the service's models, each with
    what a million tokens cost (`listed`: the service's list, [{id, name, price, old}], or None: then the models
    with a price on the AI page, `priced`), then "Another model…" (value "*") with a box to type one (`name`_other).
    `same`: the first choice, value "", for "the hub's model" (the paper's picker)."""
    rows = listed if listed is not None else [{"id": m, "name": "", "price": p} for m, p in sorted(priced.items())]
    ids = {m["id"] for m in rows}
    other = bool(chosen) and chosen not in ids

    def option(m):
        price = m.get("price") or priced.get(m["id"])
        return '<option value="%s"%s>%s · %s</option>' % (escape(m["id"]), " selected" if m["id"] == chosen else "",
                                                          escape(m.get("name") or m["id"]), price_text(price))
    now = "".join(option(m) for m in rows if not m.get("old"))
    old = "".join(option(m) for m in rows if m.get("old"))
    return ('<label for="%s" class="sub">%s</label><select id="%s" name="%s">%s%s%s<option value="*"%s>Another model…</option></select>'
            '<input type="text" name="%s_other" value="%s" placeholder="or type another model\'s name" aria-label="Another model\'s name">'
            % (id_, escape(label), id_, name, ('<option value=""%s>%s</option>' % (" selected" if not chosen else "", escape(same))) if same is not None else "",
               now, ('<optgroup label="Older (the service is retiring them)">%s</optgroup>' % old) if old else "",
               " selected" if other or (not chosen and same is None) else "", name, escape(chosen) if other else ""))


def models_line(config, s, kept, key_set, looking):
    """Under the AI settings' model: where the list came from and when, and a button to look it up again (it saves the form first)."""
    pre = escape(config.prefix)
    button = '<button class="ghost" formaction="%s/ai/models">%s</button>' % (pre, "Look up its models again" if kept else "Look up its models")
    if kept:
        n, priced = len(kept["models"]), sum(1 for m in kept["models"] if m.get("price"))
        whose = "Claude" if s["service"] == "claude" else "the service"
        prices = ("Prices: Anthropic's list prices (December 2026), by each model's name." if s["service"] == "claude"
                  else "Prices: the service's own, for %d of them." % priced if priced else "The service gives no prices: add them under Prices below.")
        return '<p class="soft models-line">%d model%s from %s, looked up %s. %s %s</p>' % (n, "" if n == 1 else "s", whose, escape(ago(kept["at"])), prices, button)
    if not key_set:
        return '<p class="soft models-line">With a key saved, the hub looks up the service\'s models and their prices.</p>'
    return '<p class="soft models-line">%s %s</p>' % ("Looking up the service's models: reload in a moment." if looking else "The service's models haven't been looked up.", button)


def ai_settings_page(config, user, csrf, s, people, ready, key_set, key_env, model, spent_all, notice=None, error=None, kept=None, looking=False):
    """The hub's AI, set up (managers): on or off, the service, the model, the key, the limits, the prices."""
    pre = escape(config.prefix)
    flash = ('<p class="flash ok" role="status">%s</p>' % escape(notice) if notice else "") + ('<p class="flash err" role="alert">%s</p>' % escape(error) if error else "")
    services = "".join('<label class="svc"><input type="radio" name="service" value="%s" id="svc-%s"%s><b>%s</b><span class="soft">%s</span></label>' % (
        k, k, " checked" if s["service"] == k else "", name, note) for k, name, note in (("claude", "Claude", "Anthropic"), ("openai", "OpenAI-style", "OpenAI, or a model you run")))
    known = sorted(s["prices"].items())
    current = s["model"] or (model if s["service"] == "claude" else "")
    listed = kept["models"] if kept else None
    picker = model_picker("ai-model", "model", "Model", listed, s["prices"], current)
    if key_env:
        key = '<div class="ai-key">%s<span class="grow">Set in the hub\'s environment (HUB_AI_KEY): change it there.</span></div>' % icon("locked", 18)
    elif key_set:
        key = ('<div class="ai-key">%s<span class="grow">Kept on the hub%s</span>'
               '<label class="tick"><input type="checkbox" name="forget_key" value="1"> Forget it</label></div>'
               '<label for="ai-key" class="sub">Replace it</label><input type="password" id="ai-key" name="key" autocomplete="new-password" placeholder="paste a new key">'
               % (icon("locked", 18), escape(" · set by %s on %s" % (s["key_by"], time.strftime("%-d %b %Y", time.gmtime(s["key_at"])))) if s["key_by"] and s["key_at"] else ""))
    else:
        key = '<input type="password" id="ai-key" name="key" autocomplete="new-password" placeholder="the service\'s API key">'
    checked = s["checked"]
    check_line = ('<p class="note %s">Last tried %s: %s.</p>' % ("" if checked["ok"] else "bad", escape(ago(checked["at"])), escape(checked["why"]))) if checked else ""
    def bar(spent, cap):
        pct = min(100, round(spent / cap * 100)) if cap else 0
        return '<div class="meter" role="img" aria-label="%s"><i style="width:%d%%%s"></i></div>' % (
            ("%d%% used" % pct) if cap else "no limit", pct, ";background:var(--wait)" if pct >= 80 else "")
    limits = ('<span><b>Household</b><br><span class="soft">%s this month</span></span>%s<label class="money">$<input type="text" inputmode="decimal" name="limit" value="%s" aria-label="Household limit in dollars" placeholder="none"></label>'
              % (money(spent_all), bar(spent_all, s["limit"]), ("%.2f" % s["limit"]).rstrip("0").rstrip(".") if s["limit"] else ""))
    for p in people:
        limits += ('<span>%s<br><span class="soft">%s this month</span></span>%s<label class="money">$<input type="text" inputmode="decimal" name="limit_%d" value="%s" aria-label="%s\'s limit in dollars" placeholder="none"></label>'
                   % (escape(p["name"]), money(p["spent"]), bar(p["spent"], p["limit"]), p["id"], ("%.2f" % p["limit"]).rstrip("0").rstrip(".") if p["limit"] else "", escape(p["name"])))
    prices = "".join('<span class="hand">%s</span><span>%s</span><span>%s</span>' % (escape(m), "$%.2f" % p[0], "$%.2f" % p[1]) for m, p in known)
    body = ('<div class="ai ai-set">%s<div class="ai-head"><a class="iconbtn round" href="%s/ai" aria-label="Back to the overview">%s</a><h1>The hub\'s AI</h1></div>'
            '<form method="post" action="%s/ai/settings" id="ai-settings" autocomplete="off">%s'
            '<section class="ai-panel"><div class="row"><div class="grow"><b class="lead">Kindles ask through the hub</b><div class="soft">One key for the household. It never leaves the hub. Off: each Kindle uses its own key again.</div></div>'
            '<label class="toggle"><input type="checkbox" name="on" value="1"%s aria-label="Kindles ask through the hub"><span></span></label></div></section>'
            '<section class="ai-panel"><h2>Service and key</h2><div class="svcs" role="radiogroup" aria-label="Service">%s</div>'
            '<div class="ai-url"><label for="ai-url" class="sub">Its address</label><input type="text" id="ai-url" name="url" value="%s" placeholder="https://api.example.com/v1"></div>'
            '%s%s<p class="soft">Prices are what a million tokens cost, in and out.</p>'
            '<span class="sub">Key</span>%s%s</section>'
            '<section class="ai-panel"><h2>Monthly limits</h2><p class="soft">Past a limit, the Kindles it covers say so until the month (UTC) changes. Empty: no limit.</p>'
            '<div class="ai-limits">%s</div><label class="tick"><input type="checkbox" name="alert" value="1"%s> Note it in Activity when someone, or the household, reaches 80%% of their limit</label></section>'
            '%s<section class="ai-panel"><h2>Prices</h2><p class="soft">What a million tokens cost, to work out each request\'s cost. Claude\'s are Anthropic\'s list prices from December 2026: check them against your bill. '
            'A model on the service\'s list that has a price there needs none here; one set here is used instead.</p>'
            '<div class="wide"><div class="ai-prices"><span class="k">Model</span><span class="k">In</span><span class="k">Out</span>%s</div></div>'
            '<details><summary>+ Add or change a model\'s price</summary><div class="row wrap"><input type="text" name="price_model" placeholder="model">'
            '<input type="text" inputmode="decimal" name="price_in" placeholder="in" size="6"><input type="text" inputmode="decimal" name="price_out" placeholder="out" size="6"></div></details></section>'
            '<div class="row"><button>Save</button><span class="soft">Kindles take it at their next check-in.</span></div></form>'
            '<form method="post" action="%s/ai/test" class="ai-panel row wrap">%s<div class="grow"><b class="lead">Try it</b><div class="soft">Asks the service for one word with the key and model saved, and counts it as a request (a fraction of a cent).</div>%s</div><button class="ghost">Try it</button></form></div>'
            % (flash, pre, icon("back", 20), pre, hidden(csrf), " checked" if s["on"] else "", services, escape(s["url"]), picker,
               models_line(config, s, kept, key_set or key_env, looking), key,
               '<p class="note">No key yet.</p>' if not key_set and not key_env else "", limits, " checked" if s["alert"] else "",
               paper_ai_panel(config, s, listed, model), prices, pre, hidden(csrf), check_line))
    return page(config, "AI settings", body, user, csrf, tab="ai")


def paper_ai_panel(config, s, listed=None, model=""):
    """The AI settings' Daily paper part: the paper's summaries and order written on the hub (once a story for the
    household: gzhub/dailypaper.py), and a model of their own (`listed`: the service's models; `model`: the hub's)."""
    return ('<section class="ai-panel" id="ai-paper"><div class="row"><div class="grow"><b class="lead">Daily paper summaries</b>'
            '<div class="soft">For the AI edition, the hub writes each story\'s summary once for the household (kept four days) and puts each paper in order, '
            'opening with a story with a picture. Off: no summaries for the paper through the hub\'s AI (a Kindle with its own key still can).</div></div>'
            '<label class="toggle"><input type="checkbox" name="paper_on" value="1"%s aria-label="Daily paper summaries on the hub"><span></span></label></div>'
            '%s'
            '<p class="soft">Everything the hub\'s AI writes for the paper uses it: the summaries, the order, the stories it picks and its own sections. '
            'A cheaper model is usually enough (Claude Haiku, say). '
            'Their cost is on the AI tab under "Daily paper". The order, notes for the editor, the summaries\' length and style, and the paper\'s other settings: '
            '<a href="%s/dailypaper#dp-order">Customization → Daily paper</a>.</p></section>'
            % (" checked" if s.get("paper_on", True) else "",
               model_picker("ai-paper-model", "paper_model", "Model for the paper", listed, s["prices"], s.get("paper_model") or "",
                            same="The hub's model%s" % (" (%s)" % model if model else "")),
               escape(config.prefix)))


def _nth(n):
    return "%d%s" % (n, "th" if 10 <= n % 100 <= 20 else {1: "st", 2: "nd", 3: "rd"}.get(n % 10, "th"))


def _model_name(model):
    """claude-haiku-5-5 → Claude Haiku 5.5; other names as they are."""
    import re as _re
    m = _re.fullmatch(r"claude-([a-z]+)-(\d+)-(\d+)(?:-\d{8})?", model or "")
    return ("Claude %s %s.%s" % (m.group(1).capitalize(), m.group(2), m.group(3))) if m else (model or "")


def _failure(status):
    from .aigateway import Gateway
    return Gateway.failure_name(status)


def _use(what):
    from .aigateway import use_name
    return use_name(what)


def ago(then, now=None):
    """"3 minutes ago" for a time in seconds; "never" for none."""
    if not then:
        return "never"
    gap = max(0, int((now or time.time()) - then))
    if gap < 90:
        return "just now"
    for size, one, many in ((86400, "day", "days"), (3600, "hour", "hours"), (60, "minute", "minutes")):
        if gap >= size:
            count = gap // size
            return "%d %s ago" % (count, one if count == 1 else many)
    return "just now"


def stamp(then):
    return time.strftime("%Y-%m-%d %H:%M UTC", time.gmtime(then)) if then else ""


def login(config, error=None, username=""):
    parts = ["<h2>Sign in</h2>"]
    if error:
        parts.append('<p class="err">%s</p>' % escape(error))
    if config.oidc:
        parts.append('<p><a class="button" href="%s/login/oidc">Sign in with %s</a></p>' % (escape(config.prefix), escape(config.oidc_name)))
    if config.oidc and config.password_login:
        parts.append('<p class="or">or with the hub\'s own account</p>')
    if config.password_login:
        parts.append(
            '<form method="post" action="%s/login" class="card">'
            '<label for="u">User name</label><input id="u" type="text" name="username" value="%s" autocomplete="username" autocapitalize="none" required>'
            '<label for="p">Password</label><input id="p" type="password" name="password" autocomplete="current-password" required>'
            '<p><button>Sign in</button></p></form>' % (escape(config.prefix), escape(username)))
    return page(config, "Sign in", "".join(parts))


def setup(config, error=None, username=""):
    body = ("<h2>Set up the hub</h2><p class=\"note\">Nobody has an account yet. Make the first one: it's the hub's administrator.</p>"
            + ('<p class="err">%s</p>' % escape(error) if error else "")
            + '<form method="post" action="%s/setup" class="card">'
              '<label for="u">User name</label><input id="u" type="text" name="username" value="%s" autocomplete="username" autocapitalize="none" required>'
              '<label for="p">Password (12 characters or more)</label><input id="p" type="password" name="password" autocomplete="new-password" minlength="12" required>'
              '<label for="p2">Password again</label><input id="p2" type="password" name="password2" autocomplete="new-password" minlength="12" required>'
              '<p><button>Create the account</button></p></form>' % (escape(config.prefix), escape(username)))
    if config.oidc:
        body += ('<p class="or">or</p><p><a class="button" href="%s/login/oidc">Sign in with %s</a> '
                 '<span class="note">The first person to sign in becomes the administrator.</span></p>'
                 % (escape(config.prefix), escape(config.oidc_name)))
    return page(config, "Set up", body)


def accounts_html(raw):
    try:
        accounts = json.loads(raw or "[]")
    except ValueError:
        accounts = []
    pills = []
    for acc in accounts if isinstance(accounts, list) else []:
        if not isinstance(acc, dict):
            continue
        label = SERVICES.get(str(acc.get("service")), str(acc.get("service") or "?"))
        detail = " · ".join(str(x) for x in (acc.get("server"), acc.get("user"), acc.get("host")) if x)
        pills.append('<span class="pill">%s%s</span>' % (escape(label), (": " + escape(detail)) if detail else ""))
    return "".join(pills) or '<span class="note">No accounts connected</span>'


def person_name(person):
    return person["display_name"] or person["username"]


def people_options(people, chosen=None):
    return "".join('<option value="%d"%s>%s</option>' % (p["id"], " selected" if p["id"] == chosen else "", escape(person_name(p)))
                   for p in people)


LOW_BATTERY = 15                 # % (not charging): the card says so
LOW_STORAGE = 200 * 1024 * 1024  # bytes free
QUIET_DAYS = 3                   # not seen for this long: the card says so


def health_of(dev):
    try:
        got = json.loads(dev["health"] or "{}") if "health" in dev.keys() else {}
    except (ValueError, TypeError):
        got = {}
    return got if isinstance(got, dict) else {}


def needs_a_look(dev, now=None):
    """What on a device's card wants a look: [short words], [] for nothing."""
    now = now or time.time()
    health, out = health_of(dev), []
    if dev["battery"] is not None and dev["battery"] <= LOW_BATTERY and not dev["charging"]:
        out.append("low battery")
    if isinstance(health.get("free"), int) and health["free"] < LOW_STORAGE:
        out.append("nearly full")
    if dev["last_seen"] and now - dev["last_seen"] > QUIET_DAYS * 86400:
        out.append("not seen for %d days" % ((now - dev["last_seen"]) // 86400))
    return out


def size_text(n):
    for unit, size in (("GB", 1 << 30), ("MB", 1 << 20)):
        if n >= size:
            return ("%.1f %s" % (n / size, unit)).replace(".0 ", " ")
    return "%d KB" % (n // 1024)


def health_html(dev):
    """The card's health: a meter for the battery and for storage, memory and firmware, and the last problem in its log."""
    health, rows = health_of(dev), []
    if dev["battery"] is not None:
        low = dev["battery"] <= LOW_BATTERY and not dev["charging"]
        rows.append('<div class="meter%s" title="Battery"><span>Battery</span><i><b style="width:%d%%"></b></i><em>%d%%%s</em></div>'
                    % (" low" if low else "", max(0, min(100, dev["battery"])), dev["battery"], " · charging" if dev["charging"] else ""))
    if isinstance(health.get("free"), int) and isinstance(health.get("total"), int) and health["total"] > 0:
        used = max(0, min(100, 100 - health["free"] * 100 // health["total"]))
        rows.append('<div class="meter%s" title="Storage"><span>Storage</span><i><b style="width:%d%%"></b></i><em>%s free of %s</em></div>'
                    % (" low" if health["free"] < LOW_STORAGE else "", used, size_text(health["free"]), size_text(health["total"])))
    facts = []
    if isinstance(health.get("memory"), int):
        facts.append("%d MB memory free" % health["memory"])
    if health.get("firmware"):
        facts.append("firmware " + health["firmware"])
    if isinstance(health.get("uptime"), int):
        facts.append("up " + ago(time.time() - health["uptime"]).replace(" ago", "").replace("just now", "a minute"))
    problem = health.get("problem")
    said = ""
    if isinstance(problem, dict) and problem.get("text"):
        said = ('<details class="problem %s"><summary>Last %s in its log, %s</summary><code>%s</code></details>'
                % ("error" if problem.get("level") == "error" else "warning", "error" if problem.get("level") == "error" else "warning",
                   escape(ago(problem.get("at"))), escape(problem["text"])))
    if not rows and not facts and not said:
        return ""
    return '<div class="health" data-health>%s%s%s</div>' % ("".join(rows), ('<div class="facts">%s</div>' % escape(" · ".join(facts))) if facts else "", said)


# What a device can be asked to do from its card (server.py's ACTIONS: kept in step), and how each stands.
ACTION_BUTTONS = (("update", "Install update"), ("restart", "Restart GZreader"), ("signins", "Take sign-ins again"), ("backup", "Back up now"))
ACTION_NAMES = dict(ACTION_BUTTONS)
ACTION_STATES = {"waiting": "waiting for its next check-in", "sent": "sent to it", "done": "done", "failed": "didn't work"}


def actions_html(config, dev, csrf):
    base = "%s/devices/%d" % (config.prefix, dev["id"])
    buttons = "".join('<form method="post" action="%s/do">%s<input type="hidden" name="action" value="%s"><button class="plain">%s</button></form>'
                      % (escape(base), hidden(csrf), key, escape(label)) for key, label in ACTION_BUTTONS)
    names = dict(ACTION_BUTTONS)
    rows = []
    for row in dev.get("actions") or []:
        when = row["done_at"] or row["sent_at"] or row["at"]
        take_back = ""
        if row["state"] == "waiting":
            take_back = ('<form method="post" action="%s/cancel">%s<input type="hidden" name="id" value="%d"><button class="link">Take back</button></form>'
                         % (escape(base), hidden(csrf), row["id"]))
        rows.append('<li class="%s" data-action="%s"><b>%s</b> · %s%s%s%s</li>'
                    % (escape(row["state"]), escape(row["action"]), escape(action_name(row) if "payload" in row.keys() else names.get(row["action"], row["action"])),
                       escape(ACTION_STATES.get(row["state"], row["state"])),
                       (": " + escape(row["note"])) if row["note"] else "", " · " + escape(ago(when)), take_back))
    return ('<div class="actions"><div class="tools"><span class="note">Ask it to</span>%s</div>%s</div>'
            % (buttons, ('<ul class="asked">%s</ul>' % "".join(rows)) if rows else ""))


BACKUP_EVERY = (("off", "Off"), ("day", "Every day"), ("week", "Every week"))
BACKUP_WHAT = {"state": "GZreader's settings and game progress", "settings": "KOReader's settings", "statistics": "reading statistics",
               "vocabulary": "vocabulary builder"}


def backup_row(config, dev, csrf, last):
    """A card's backups: how often it backs itself up (both ways, like its name), and its last one."""
    every = dev.get("backup_every") or "off"
    options = "".join('<option value="%s"%s>%s</option>' % (key, " selected" if key == every else "", label) for key, label in BACKUP_EVERY)
    said = ("last %s (%s)" % (ago(last["made_at"]), size_text(last["size"]))) if last else "none yet"
    return ('<div class="tools backup"><form method="post" action="%s/devices/%d/backup-every">%s<span class="note">Back up to the hub</span>'
            '<select name="every" aria-label="Back up to the hub">%s</select><button class="plain">Save</button></form><span class="note">%s</span></div>'
            % (escape(config.prefix), dev["id"], hidden(csrf), options, escape(said)))


def backups_html(config, csrf, entry):
    """A person's backups, from all their Kindles (a removed one's too): each can be deleted; a Kindle takes one from its settings."""
    rows = []
    for row in entry.get("backups") or []:
        try:
            what = ", ".join(BACKUP_WHAT.get(w, w) for w in json.loads(row["what"] or "[]"))
        except ValueError:
            what = ""
        rows.append('<tr data-backup="%d"><td>%s</td><td>%s<div class="note">%s</div></td><td class="note">%s · %s</td><td>'
                    '<form method="post" action="%s/backups/%d/delete">%s<button class="link">Delete</button></form></td></tr>'
                    % (row["id"], escape(row["device_name"]), escape(stamp(row["made_at"])), escape(what), escape(size_text(row["size"])),
                       escape({"auto": "by itself", "asked": "asked from here"}.get(row["kind"], "on the Kindle")),
                       escape(config.prefix), row["id"], hidden(csrf)))
    if not rows:
        return ""
    return ('<div class="card backups"><h3>Backups</h3><table>%s</table><p class="note">Sealed on the Kindle with this person\'s key: the hub can\'t open them. '
            'To take one onto a Kindle: on it, Settings → Device hub → Backups.</p></div>' % "".join(rows))


def device_card(config, dev, csrf, people=None):
    facts = [x for x in (dev["model"], ("GZreader " + dev["version"]) if dev["version"] else "") if x]
    look = needs_a_look(dev)
    base = "%s/devices/%d" % (config.prefix, dev["id"])
    auto = bool(dev["auto_update"])
    key = dev.get("key")
    return (
        '<div class="card device" id="device-%d"><h3>%s%s%s%s</h3>'
        '<div class="facts">Last seen <time datetime="%s" title="%s">%s</time>%s</div>%s<div class="facts">%s</div>'
        '<div class="tools">'
        '<form method="post" action="%s/rename">%s<input type="text" name="name" value="%s" maxlength="60" aria-label="Device name" required><button class="plain">Rename</button></form>'
        '<form method="post" action="%s/auto-update">%s<input type="hidden" name="on" value="%s"><button class="plain">%s</button></form>'
        '%s<form method="post" action="%s/remove">%s<button class="danger">Remove</button></form>'
        '</div><div class="facts">Automatic updates: <strong>%s</strong></div>%s%s</div>'
        % (dev["id"], icon("kindle"), escape(dev["name"]),
           (' <span class="dot %s" title="%s" data-key-device="%d"></span>' % (KEY_DOTS[key][0], escape(KEY_DOTS[key][1]), dev["id"])) if key in KEY_DOTS else "",
           "".join(' <span class="look">%s</span>' % escape(word) for word in look),
           time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(dev["last_seen"])) if dev["last_seen"] else "", escape(stamp(dev["last_seen"])),
           escape(ago(dev["last_seen"])), (" · " + escape(" · ".join(facts))) if facts else "", health_html(dev), accounts_html(dev["accounts"]),
           escape(base), hidden(csrf), escape(dev["name"]),
           escape(base), hidden(csrf), "0" if auto else "1", "Turn automatic updates off" if auto else "Turn automatic updates on",
           ('<form method="post" action="%s/move">%s<select name="person" aria-label="Whose device">%s</select><button class="plain">Move</button></form>'
            % (escape(base), hidden(csrf), people_options(people, dev["user_id"]))) if people and len(people) > 1 else "",
           escape(base), hidden(csrf), "on" if auto else "off", backup_row(config, dev, csrf, dev.get("last_backup")), actions_html(config, dev, csrf)))


# ---------------------------------------------------------------- the Devices tab: every Kindle and how it is
AWAKE = 10 * 60   # seconds since a check-in: the Kindle is counted as on now (it checks in when Wi-Fi comes up, and while it's used)


def version_key(version):
    """A GZreader version to compare by: (2026, 12, 14) for "2026.12.14" and for its test builds ("2026.12.14-beta.1a2b3c")."""
    return tuple(int(n) for n in re.findall(r"\d+", str(version or "").split("-")[0]))


def device_status(dev, now=None):
    """How lately a Kindle checked in: (class, words). "on" within AWAKE; "today" within a day; "quiet" past QUIET_DAYS; "never"."""
    now = now or time.time()
    seen = dev["last_seen"]
    if not seen:
        return "never", "Never checked in"
    gap = now - seen
    if gap <= AWAKE:
        return "on", "On now"
    if gap <= 86400:
        return "today", "Seen " + ago(seen, now)
    if gap > QUIET_DAYS * 86400:
        return "quiet", "Not seen for %d days" % (gap // 86400)
    return "lately", "Seen " + ago(seen, now)


def devices_summary(devices, now=None):
    """What the Devices tab counts: {total, on, today, look, behind, newest (the newest GZreader version among them)}."""
    now = now or time.time()
    newest = max((version_key(d["version"]) for d in devices if d["version"]), default=())
    newest_text = next((d["version"].split("-")[0] for d in devices if d["version"] and version_key(d["version"]) == newest), "")
    out = {"total": len(devices), "on": 0, "today": 0, "look": 0, "behind": 0, "newest": newest_text}
    for d in devices:
        cls = device_status(d, now)[0]
        if cls == "on":
            out["on"] += 1
        if cls in ("on", "today"):
            out["today"] += 1
        if needs_a_look(d, now) or (health_of(d).get("problem") or {}).get("level") == "error":
            out["look"] += 1
        if d["version"] and version_key(d["version"]) < newest:
            out["behind"] += 1
    return out


def devices_page(config, user, csrf, devices, show="all", now=None, extra=""):
    """The Devices tab: every Kindle on the hub (a manager: everyone's; a member: their own) and how each is: when it
    last checked in, its battery and storage, its GZreader version, its key, its backup, what it's been asked to do,
    and anything that wants a look. `show`: "all", "look" (those that want one), "quiet" (not seen today)."""
    now = now or time.time()
    manager = bool(user["is_admin"])
    summary = devices_summary(devices, now)
    newest = version_key(summary["newest"])

    def wants_look(d):
        return bool(needs_a_look(d, now)) or (health_of(d).get("problem") or {}).get("level") == "error"
    shown = [d for d in devices if show == "all" or (show == "look" and wants_look(d)) or (show == "quiet" and device_status(d, now)[0] not in ("on", "today"))]
    # (those that want a look first, then the ones seen latest)
    shown.sort(key=lambda d: (not wants_look(d), -(d["last_seen"] or 0), d["id"]))
    tiles = [("Kindles", summary["total"], "joined to this hub" if manager else "of yours on this hub"),
             ("On now", summary["on"], "checked in within 10 minutes"),
             ("Seen today", summary["today"], "of %d" % summary["total"]),
             ("Want a look", summary["look"], "battery, storage, quiet or an error"),
             ("Behind", summary["behind"], ("the newest here is " + summary["newest"]) if summary["newest"] else "no version sent yet")]
    cards = "".join('<div class="dstat%s" data-stat="%s"><b>%d</b><span>%s</span><small>%s</small></div>'
                    % (" warn" if label in ("Want a look", "Behind") and value else "", escape(label.lower().replace(" ", "-")), value, escape(label), escape(note))
                    for label, value, note in tiles)
    chips = "".join('<a class="chip%s" href="%s/devices%s">%s</a>' % (" on" if show == key else "", escape(config.prefix), ("?show=" + key) if key != "all" else "", label)
                    for key, label in (("all", "All"), ("look", "Want a look"), ("quiet", "Not seen today")))
    rows = []
    for d in shown:
        cls, words = device_status(d, now)
        health = health_of(d)
        look = needs_a_look(d, now)
        problem = health.get("problem") if isinstance(health.get("problem"), dict) else None
        key = d.get("key")
        href = "%s/users/%d?s=kindles#device-%d" % (escape(config.prefix), d["user_id"], d["id"])
        battery = ""
        if d["battery"] is not None:
            low = d["battery"] <= LOW_BATTERY and not d["charging"]
            battery = ('<div class="meter%s" title="Battery"><span>Battery</span><i><b style="width:%d%%"></b></i><em>%d%%%s</em></div>'
                       % (" low" if low else "", max(0, min(100, d["battery"])), d["battery"], " · charging" if d["charging"] else ""))
        storage = ""
        if isinstance(health.get("free"), int) and isinstance(health.get("total"), int) and health["total"] > 0:
            used = max(0, min(100, 100 - health["free"] * 100 // health["total"]))
            storage = ('<div class="meter%s" title="Storage"><span>Storage</span><i><b style="width:%d%%"></b></i><em>%s free</em></div>'
                       % (" low" if health["free"] < LOW_STORAGE else "", used, size_text(health["free"])))
        behind = bool(d["version"]) and version_key(d["version"]) < newest
        facts = []
        if d["model"]:
            facts.append(escape(d["model"]))
        if d["version"]:
            facts.append('GZreader %s%s' % (escape(d["version"]), ' <span class="look">behind</span>' if behind else ""))
        if health.get("firmware"):
            facts.append("firmware " + escape(health["firmware"]))
        more = ["Updates: %s" % ("automatic" if d["auto_update"] else "by hand")]
        last = d.get("last_backup")
        if d["backup_every"] != "off" or last:
            more.append("Backup: %s" % (("last " + ago(last["made_at"], now)) if last else "none yet"))
        if key in KEY_DOTS:
            more.append('<span class="dot %s" data-key-device="%d"></span> %s' % (KEY_DOTS[key][0], d["id"], escape({"good": "Has the key", "wait": "Waiting for the key", "none": "No key yet"}[key])))
        waiting = [a for a in d.get("actions") or [] if a.get("state") in ("waiting", "sent")]
        if waiting:
            more.append("Asked: %s" % escape(", ".join(sorted({ACTION_NAMES.get(a["action"], a["action"]) for a in waiting}))))
        flags = "".join(' <span class="look">%s</span>' % escape(word) for word in look)
        if problem and problem.get("text"):
            flags += ' <span class="look%s" title="%s">%s in its log, %s</span>' % (
                " bad" if problem.get("level") == "error" else "", escape(problem["text"][:200]),
                "error" if problem.get("level") == "error" else "warning", escape(ago(problem.get("at"), now)))
        rows.append(
            '<a class="card devline" href="%s" data-device="%d" data-status="%s">'
            '<div class="who">%s<div><b>%s</b>%s</div></div>'
            '<div class="status"><span class="pulse %s"></span><span>%s</span>%s</div>'
            '<div class="meters">%s%s</div>'
            '<div class="facts">%s</div><div class="facts">%s</div>%s</a>'
            % (href, d["id"], cls, icon("kindle", 26),
               escape(d["name"]), ('<small>%s</small>' % escape(d["owner_name"] or d["owner"])) if manager else "",
               cls, escape(words), (' <time title="%s"></time>' % escape(stamp(d["last_seen"]))) if d["last_seen"] else "",
               battery, storage, " · ".join(facts) or "It hasn't said what it is yet.", " · ".join(more),
               ('<div class="flags">%s</div>' % flags) if flags else ""))
    if not devices:
        listing = ('<div class="card pad"><p class="note">No Kindle has joined yet. Open <a href="%s/">Users</a>, choose a person, and <b>Add a Kindle</b> to get its join code.</p></div>'
                   % escape(config.prefix))
    elif not rows:
        listing = '<div class="card pad"><p class="note">None.</p></div>'
    else:
        listing = '<div class="devlist">%s</div>' % "".join(rows)
    body = ('<div class="userhead"><h1>Devices</h1><a class="plain" href="%s/devices%s">Refresh</a></div>'
            '<div class="devstats">%s</div><div class="chips">%s</div>%s'
            '<p class="note">A Kindle tells the hub how it is when it checks in: when its Wi-Fi comes up and while it\'s in use. '
            '"On now" means it checked in within the last 10 minutes; a Kindle that\'s asleep or has Wi-Fi off shows when it was last seen. '
            'Open a Kindle to rename it, ask it to update, restart or back up, or remove it.</p>'
            % (escape(config.prefix), ("?show=" + show) if show != "all" else "", cards, chips, listing)) + extra  # (managers: the Home Assistant card)
    return page(config, "Devices", body, user, csrf, "devices")


# A device's key (the vault's): (class of its dot, what the dot says)
KEY_DOTS = {"good": ("good", "Has the key"), "wait": ("wait", "Waiting for the key: unlock the padlock to hand it over"),
            "none": ("", "Hasn't sent a key yet (it does at its next check-in)")}


def go(config, person_id=None, section=None):
    """A link within the Users page: (href, data-go)."""
    if person_id is None:
        return "%s/" % escape(config.prefix), "grid"
    return ("%s/users/%d%s" % (escape(config.prefix), person_id, ("?s=" + section) if section else ""),
            "%d:%s" % (person_id, section) if section else str(person_id))


def link(config, person_id, section, inner, cls="", extra=""):
    href, target = go(config, person_id, section)
    return '<a href="%s" data-go="%s"%s%s>%s</a>' % (href, target, (' class="%s"' % cls) if cls else "", extra, inner)


def sections_of(manager):
    """A person's page's sections: the same for a manager and a member (a member's services: what's connected, and
    connecting one themselves)."""
    out = [("kindles", "Kindles", "kindle")]
    out += [(cat, name, cat) for cat, name, _services, _what in CATEGORIES]
    return out + [("paper", "Daily paper", "paper"), ("account", "Account", "account")]


def connect_form(service, shown):
    """One service's form on a member's own page. No <form>: without the page's script nothing is sent (never the
    typed key, in the clear)."""
    name, fields = CONNECT_FIELDS[service]
    inputs = "".join('<label for="c-%s-%s">%s</label><input id="c-%s-%s" type="%s" data-field="%s"%s%s autocomplete="off" spellcheck="false">'
                     % (service, f, escape(label), service, f, "password" if secret else "text", f, "" if optional else " required",
                        ' placeholder="https://…"' if f == "server" else "") for f, label, secret, optional in fields)
    where = ('<p class="note">%s</p>' % escape(CONNECT_WHERE[service])) if service in CONNECT_WHERE else ""
    body = ('%s%s<div class="tools"><button type="button" data-send>Send to my Kindles</button></div><p class="note" data-status role="status"></p>'
            % (where, inputs))
    if shown:
        return '<div class="connect card" data-connect="%s" data-name="%s"><h3>Connect %s</h3>%s</div>' % (service, escape(name), escape(name), body)
    return '<details class="connect card" data-connect="%s" data-name="%s"><summary>Or %s</summary>%s</details>' % (service, escape(name), escape(name), body)


def hub_ai_state(entry):
    """How the hub's AI stands for a person (their dot's class): "good" (their Kindles ask through it), "wait" (it's
    on, but this month's limit is reached), or "" (the hub's AI is off)."""
    hub = entry.get("hub_ai")
    if not hub:
        return ""
    return "wait" if hub.get("over") else "good"


def hub_ai_html(config, entry, theirs):
    """The AI section's first part while the hub's AI is on (gzhub/aigateway.py): connected through it. `theirs`:
    said of someone else (a manager on another person's page), else to the person themselves."""
    hub = entry.get("hub_ai")
    if not hub:
        return ""
    their = "their" if theirs else "your"
    what = _model_name(hub.get("model")) if hub.get("service") == "claude" else "%s, an online service" % (hub.get("model") or "")
    if hub.get("over"):
        whose = "the household's" if hub["over"] == "household" else their
        said = ("Connected through the hub's AI (%s), but %s limit for this month ($%.2f) is reached: %s Kindles can't ask until the month changes."
                % (what, whose, hub.get("limit_reached") or 0, their))
    else:
        said = "Connected through the hub's AI (%s)." % what
    month = ""
    if hub.get("limit"):
        month = " This month: $%.2f of %s $%.2f limit." % (hub.get("spent") or 0, their, hub["limit"])
    elif hub.get("spent"):
        month = " This month: $%.2f." % hub["spent"]
    if hub.get("over"):
        note = month
    elif "ai" in entry["kept"]:
        # (a key of their own kept too: a Kindle that took it may use it instead: gzreader_hub.lua, the AI sign-in changed last)
        note = "%s Kindles can ask through the hub, with its key; one set to %s own key (kept below) uses that instead.%s" % (their.capitalize(), their, month)
    else:
        note = "%s Kindles ask through the hub, with its key: nothing to set up on them.%s" % (their.capitalize(), month)
    state = hub_ai_state(entry)
    return ('<div class="hubai %s" data-hub-ai><span class="dot %s"></span><div><b>%s</b><p class="note">%s <a href="%s/ai">AI tab ›</a></p></div></div>'
            % (state, state, escape(said), escape(note.strip()), escape(config.prefix) if config else ""))


def member_services(entry, cat, name, services, what, config=None):
    """A member's own page, one category: what their Kindles are connected to and what the hub keeps, and the forms
    to connect one themselves."""
    have = []
    for dev_name, acc in entry.get("linked", {}).get(cat, []):
        detail = " · ".join(str(x) for x in (acc.get("server"), acc.get("user"), acc.get("host")) if x)
        have.append('<li><span class="dot good"></span><b>%s</b>: %s</li>' % (escape(dev_name), escape(detail or "connected")))
    if cat in entry["kept"]:
        have.append('<li><span class="dot good"></span>Kept at the hub%s: your Kindles take it from there.</li>'
                    % ((" (" + escape(entry["kept"][cat]) + ")") if entry["kept"][cat] else ""))
    hub = cat == "ai" and entry.get("hub_ai")
    status = ('<ul class="have">%s</ul>' % "".join(have)) if have else "" if hub else '<p class="note"><span class="dot"></span> Not connected on any of your Kindles.</p>'
    able = [s for s in services if s in CONNECT_FIELDS]
    ready = [k for k in entry.get("kindles", []) if k["pub"]]
    if not entry.get("kindles"):
        forms = '<p class="note">Add a Kindle first (Kindles): what you connect here goes to your Kindles.</p>'
    elif not ready:
        forms = '<p class="note">Your Kindles haven\'t checked in with this hub since joining: they can\'t take a sign-in yet. Turn on their Wi-Fi.</p>'
    else:
        forms = "".join(connect_form(s, i == 0 and not hub) for i, s in enumerate(able))
        if "calendar_links" in services:
            forms += '<p class="note">Calendar links (a calendar\'s secret address): add them on your Kindle\'s setup page, or ask a manager.</p>'
        forms = ('<p class="note">%s %s</p>%s'
                 % ("Connecting again replaces what %s has." % ("your Kindle" if len(ready) == 1 else "your Kindles") if have else
                    "A key of your own instead, if you'd rather (Claude, or a service that speaks OpenAI's API)." if hub else "",
                    "What you type is locked in this browser for %s alone: the hub can't read it. %s at %s next check-in."
                    % (" and ".join('"%s"' % k["name"] for k in ready), "It connects" if len(ready) == 1 else "Each connects", "its" if len(ready) == 1 else "their"),
                    forms))
    if hub:
        # (AI while the hub's AI is on: connected through it first; a key of their own after, if they'd rather)
        return '%s%s<div class="connects">%s</div>' % (hub_ai_html(config, entry, False), status, forms)
    return '<p class="note">%s</p>%s<div class="connects">%s</div>' % (escape(what), status, forms)


def kept_html(manager, entry):
    """A person's dots: one each sign-in category kept at the hub, and the paper."""
    marks = [cat in entry["kept"] or (cat == "ai" and bool(entry.get("hub_ai"))) for cat, _n, _s, _w in CATEGORIES] if manager else []
    marks.append(bool(entry["paper"][0]["enabled"]))
    return '<span class="dots" aria-label="%d kept">%s</span>' % (sum(marks), "".join('<i class="on"></i>' if on else "<i></i>" for on in marks))


def device_rows(config, entry):
    person = entry["person"]
    rows = []
    for dev in entry["devices"]:
        dot = KEY_DOTS.get(dev.get("key"), ("", ""))
        look = needs_a_look(dev)
        rows.append(link(config, person["id"], "kindles", '%s<b>%s</b><small>%s</small><span class="dot %s" title="%s" data-key-device="%d"></span>'
                         % (icon("kindle"), escape(dev["name"]), escape(", ".join(look) if look else ago(dev["last_seen"])), dot[0], escape(dot[1]), dev["id"]),
                         "devrow look" if look else "devrow"))
    return "".join(rows)


def add_kindle(config, csrf, person):
    return ('<form method="post" action="%s/devices/add">%s<input type="hidden" name="person" value="%d">'
            '<button class="dashed">%sAdd a Kindle</button></form>' % (escape(config.prefix), hidden(csrf), person["id"], icon("plus", 18, 2)))


def tile(config, person, cat, name, on, label="", what=None, hub=""):
    """A person's tile on their card. `hub`: the hub's AI's state (hub_ai_state) on the AI tile: "through the hub's AI"
    when nothing of their own is kept (the vault's script keeps to it: data-hub)."""
    return link(config, person["id"], cat, '%s%s<span class="mark"></span>' % (icon(cat, 28, 1.7), escape(name)),
                "tile on" if on else "tile on hub" if hub else "tile",
                ' data-tile="%d:%s" aria-label="%s: %s"%s%s' % (person["id"], cat, escape(name),
                                                               what or ("kept at the hub" if on else "through the hub's AI" if hub else "not set"),
                                                               (' title="%s"' % escape(label)) if label else "", (' data-hub="%s"' % hub) if hub else ""))


def user_card(config, user, csrf, entry, wide):
    person, manager = entry["person"], user["is_admin"]
    count = len(entry["devices"])
    who = link(config, person["id"], None, '%s<span><b>%s</b><span class="note">%s</span></span>'
               % (avatar(person, 52 if wide else 44), escape(person_name(person)), "Manager" if person["is_admin"] else "Member"), "who")
    if not wide:
        return ('<div class="usercard" id="user-%d">%s<span class="devrow" style="background:none;padding:0">%s<span class="note" style="flex:1">%s</span>%s</span></div>'
                % (person["id"], who, icon("kindle", 16), "%d Kindle%s" % (count, "" if count == 1 else "s") if count else "No Kindle yet",
                   kept_html(manager, entry)))
    tiles = []
    if manager:
        for cat, name, _services, _what in CATEGORIES:
            tiles.append(tile(config, person, cat, name, cat in entry["kept"], entry["kept"].get(cat, ""), hub=hub_ai_state(entry) if cat == "ai" else ""))
    tiles.append(tile(config, person, "paper", "Paper", bool(entry["paper"][0]["enabled"]), what="on" if entry["paper"][0]["enabled"] else "off"))
    return ('<div class="usercard wide" id="user-%d"><div class="side">%s%s%s</div><div class="tiles">%s</div></div>'
            % (person["id"], who, device_rows(config, entry), add_kindle(config, csrf, person), "".join(tiles)))


def panel(person_id, section, title, ic, body, shown, extra=""):
    return ('<section class="panel" data-panel="%d:%s"%s><div class="ph"><span class="chip">%s</span><h2>%s</h2>%s</div>%s</section>'
            % (person_id, section, "" if shown else " hidden", icon(ic, 26, 1.7), escape(title), extra, body))


def paper_form(config, csrf, entry, manager):
    person = entry["person"]
    state, rev, own = entry["paper"]
    boxes, topic_now = [], None
    for feed_id, topic, name, site, off in paper.DEFAULT_FEEDS:
        if topic != topic_now:
            boxes.append('<div class="topic">%s</div>' % escape(topic))
            topic_now = topic
        boxes.append('<label class="tick"><input type="checkbox" name="d_%s" value="1"%s> %s <small>%s</small></label>'
                     % (feed_id, " checked" if paper.default_on(state, feed_id, off) else "", escape(name), escape(site)))
    count = ("%d of their own feed%s, sealed." % (own, "" if own == 1 else "s")) if own else "None of their own feeds here."
    whose = "your" if not manager else "their"
    # (the sections, each on or off for this person: in the paper made on the hub and the one their Kindle makes)
    off = paper.sections_off(state)
    secs = []
    for i, (name, any_on) in enumerate(entry.get("paper_sections") or []):
        hint = "" if any_on or not entry.get("hub_paper") else " <small>none of its feeds is on for the household</small>"
        secs.append('<label class="tick"><input type="hidden" name="sec_name_%d" value="%s"><input type="checkbox" name="sec_on_%d" value="1"%s> %s%s</label>'
                    % (i, escape(name), i, "" if name in off else " checked", escape(name), hint))
    sections_part = ('<input type="hidden" name="sections_form" value="1"><h3 style="margin-top:18px">Sections</h3>'
                     '<p class="note">A section turned off is left out of %s paper, made on the hub or on %s Kindle.</p><div class="ticks">%s</div>'
                     % (whose, whose, "".join(secs))) if secs else ""
    # (GZreader's own feeds ticked on their Kindle: when the hub makes the paper, the household's are in it instead)
    where = ('<a href="%s/dailypaper">Customization → Daily paper</a>' % escape(config.prefix)) if manager else "Customization → Daily paper, by a manager"
    hub_note = ('<p class="note">The hub makes the paper: GZreader\'s own feeds in it are the household\'s, set under %s. These ticks are for a paper '
                '%s Kindle makes itself.</p>' % (where, whose)) if entry.get("hub_paper") else \
        '<p class="note">Which of GZreader\'s own feeds %s Kindle\'s paper has.</p>' % whose
    own_part = ('<p class="note">%s</p><div data-vault="paper" data-person="%d">%s</div>' % (count, person["id"], locked_html("their own feeds")) if manager
                else '<p class="note">%s Change or remove them on your Kindle.</p>%s'
                % ("%d of your own feed%s, kept sealed for your other Kindles (also sent in readable form when your Kindle asks the hub to make an edition)." % (own, "" if own == 1 else "s")
                   if own else "None of your own feeds here.", paper_feed_form(entry)))
    return ('<p><a class="button plain" href="%s/paper/%d/preview">%sPreview %s paper</a> <span class="note">as the hub would make it today</span></p>'
            % (escape(config.prefix), person["id"], icon("paper", 18), "your" if not manager else escape(person_name(person)) + "'s")) + (
            '<form method="post" action="%s/paper/%d/save" id="paper-%d">%s'
            '<p><label class="switch"><input type="checkbox" name="enabled" value="1"%s> <b>Daily paper on</b></label></p>%s'
            '<details class="paperfeeds"><summary>GZreader\'s feeds on %s Kindle</summary>%s<div class="ticks">%s</div></details>'
            '<p><button>%sSave</button></p></form>'
            '<h3 style="margin-top:22px">%sOwn feeds%s</h3>%s'
            '<style>details.paperfeeds { margin: 16px 0 0; } details.paperfeeds summary { cursor: pointer; color: var(--terra); font-style: italic; }</style>'
            % (escape(config.prefix), person["id"], person["id"], hidden(csrf), " checked" if state["enabled"] else "", sections_part, whose, hub_note,
               "".join(boxes), icon("check", 18, 2.2),
               "", "" if rev else ' <span class="note">(not kept here yet: their first Kindle to check in brings its own)</span>', own_part))


def locked_html(what):
    return ('<div class="locked">%s<span>Unlock the padlock at the top to see or change %s.</span>'
            '<button type="button" class="plain" data-unlock hidden>%sUnlock</button>'
            '<noscript>This needs JavaScript.</noscript></div>' % (icon("locked", 22), escape(what), icon("unlocked", 18)))


def account_panel(config, user, csrf, entry):
    person = entry["person"]
    base = "%s/people/%d" % (config.prefix, person["id"])
    ways = [w for w in ("single sign-on" if person["oidc_sub"] else "", "a password" if person["pw_hash"] else "") if w]
    facts = [person["username"], "manager" if person["is_admin"] else "member",
             ("signs in with " + " and ".join(ways)) if ways else "no sign-in"]
    tools = []
    if user["is_admin"]:
        tools.append('<form method="post" action="%s/rename">%s<input type="text" name="display_name" value="%s" maxlength="60" aria-label="Name" required>'
                     '<button class="plain">Rename</button></form>' % (escape(base), hidden(csrf), escape(person_name(person))))
        if person["id"] != user["id"]:
            tools.append('<form method="post" action="%s/role">%s<input type="hidden" name="manager" value="%s"><button class="plain">%s</button></form>'
                         % (escape(base), hidden(csrf), "0" if person["is_admin"] else "1",
                            "Make a member" if person["is_admin"] else "Make a manager"))
        if config.password_login:
            tools.append('<form method="post" action="%s/password">%s<input type="password" name="password" minlength="12" placeholder="New password" '
                         'autocomplete="new-password" aria-label="New password" required><button class="plain">Set password</button></form>'
                         % (escape(base), hidden(csrf)))
        if person["id"] != user["id"]:
            tools.append('<form method="post" action="%s/remove">%s<button class="danger">Remove</button></form>' % (escape(base), hidden(csrf)))
    body = '<div id="person-%d"><p class="note">%s</p><div class="tools">%s</div></div>' % (person["id"], escape(" · ".join(facts)), "".join(tools))
    if person["id"] == user["id"] and getattr(config, "oidc", False) and not user["oidc_sub"]:
        # (signed in with the hub's own password: the provider's sign-in can be added to this same account)
        body += ('<form method="post" action="%s/account/link-oidc" class="card" id="link-oidc">%s'
                 '<p>Sign in to this account with %s as well.</p><p><button class="plain">Link %s</button></p></form>'
                 % (escape(config.prefix), hidden(csrf), escape(config.oidc_name), escape(config.oidc_name)))
    if user["is_admin"] and person["id"] != user["id"]:
        body += '<p class="note">Removing a person removes their Kindles from the hub.</p>'
    if user["is_admin"]:
        # (a new key for this person, when one of their Kindles may be in other hands: the vault's script, unlocked)
        body += '<div class="card" data-rekey="%d"></div>' % person["id"]
    return body


def user_view(config, user, csrf, entry, people, shown, section):
    person, manager = entry["person"], user["is_admin"]
    pid = person["id"]
    section = section if section in [s[0] for s in sections_of(manager)] else "kindles"
    nav = []
    for key, name, ic in sections_of(manager):
        dot = ""
        # (AI: connected while the hub's AI is on, whatever's kept of their own; the vault's script keeps to it: data-hub)
        hub = hub_ai_state(entry) if key == "ai" else ""
        more = (' data-hub="%s"' % hub) if hub else ""
        if key in entry["kept"] or key in entry.get("linked", {}) or (key == "paper" and entry["paper"][0]["enabled"]):
            dot = '<span class="dot good" data-dot="%d:%s"%s></span>' % (pid, key, more)
        elif hub:
            dot = '<span class="dot %s" data-dot="%d:%s"%s></span>' % (hub, pid, key, more)
        elif key not in ("kindles", "account"):
            dot = '<span class="dot" data-dot="%d:%s"></span>' % (pid, key)
        nav.append(link(config, pid, key, '%s<span class="l">%s</span>%s' % (icon(ic, 22, 1.7), escape(name), dot), "on" if key == section else ""))
    pills = "".join('<span class="pill">%s%s<span class="dot %s" data-key-device="%d"></span></span>'
                    % (icon("kindle", 16), escape(dev["name"]), KEY_DOTS.get(dev.get("key"), ("",))[0], dev["id"]) for dev in entry["devices"])
    panels = []
    kindles = "".join(device_card(config, dev, csrf, people if manager else None) for dev in entry["devices"]) or '<p class="note">No Kindle yet.</p>'
    panels.append(panel(pid, "kindles", "Kindles", "kindle", kindles + add_kindle(config, csrf, person) + backups_html(config, csrf, entry), section == "kindles"))
    for cat, name, services, what in CATEGORIES:
        if manager:
            # (AI while the hub's AI is on: connected through it first; then a key of their own, in the vault)
            theirs = person["id"] != user["id"]
            first = hub_ai_html(config, entry, theirs) if cat == "ai" else ""
            if first:
                what = ("A key of %s own instead (Claude, or a service that speaks OpenAI's API): kept here, sealed for %s Kindles."
                        % (("their", "their") if theirs else ("your", "your")))
            panels.append(panel(pid, cat, name, cat, '%s<p class="note">%s</p><div data-vault="%s" data-person="%d">%s</div>'
                                % (first, escape(what), cat, pid, locked_html(name)), section == cat))
        else:
            panels.append(panel(pid, cat, name, cat, member_services(entry, cat, name, services, what, config), section == cat))
    panels.append(panel(pid, "paper", "Daily paper", "paper", paper_form(config, csrf, entry, manager), section == "paper"))
    panels.append(panel(pid, "account", "Account", "account", account_panel(config, user, csrf, entry), section == "account"))
    return ('<section data-view="%d"%s><div class="userhead">%s%s<h1>%s</h1>%s</div><div class="split"><nav class="side" aria-label="%s">%s</nav>%s</div></section>'
            % (pid, "" if shown else " hidden",
               link(config, None, None, icon("back", 20, 2), "iconbtn", ' aria-label="Back to users"') if manager else "",
               avatar(person, 48), escape(person_name(person)), pills, escape(person_name(person)), "".join(nav), "".join(panels)))


def hub_backups_html(config, csrf, copies):
    """A manager's card under the users: copies of the hub's own database (gzhub/dbbackup.py)."""
    hour = getattr(config, "db_backup_hour", None)
    when = ("Made each night at %02d:00 UTC; the last %d kept." % (hour, getattr(config, "db_backups_keep", 7))) if hour is not None else "Not made by itself (HUB_DB_BACKUP_HOUR is off)."
    rows = "".join('<tr data-hub-backup="%s"><td>%s</td><td class="note">%s</td><td><a href="%s/hub/backups/%s" download>Download</a></td></tr>'
                   % (escape(c["name"]), escape(stamp(c["at"])), escape(size_text(c["size"])), escape(config.prefix), escape(c["name"])) for c in copies[:10])
    return ('<div class="card pad hubcopies" id="hub-backups"><h2 style="display:flex;align-items:center;gap:8px">%sThis hub\'s database</h2>'
            '<p class="note">%s Copies are in the hub\'s <code>/data/backups/hub</code>; keep one somewhere else too. Each holds the accounts (passwords only as hashes), '
            'the Kindles, the sealed sign-ins and the activity log. Kindle backups are beside it, not in it.</p>%s'
            '<form method="post" action="%s/hub/backup-now" class="tools">%s<button class="plain">Make a copy now</button></form></div>'
            % (icon("refresh", 20), escape(when), ('<table>%s</table>' % rows) if rows else '<p class="note">No copy yet.</p>', escape(config.prefix), hidden(csrf)))


# (a Wi-Fi fan: the card's own picture, beside the icons)
WIFI_ICON = ('<svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" '
             'stroke-linejoin="round" aria-hidden="true"><path d="M2 8.5a15 15 0 0 1 20 0M5 12a10 10 0 0 1 14 0M8.5 15.5a5 5 0 0 1 7 0M12 19h.01"></path></svg>')


def shared_wifi_html():
    """A manager's card under the users: the Wi-Fi networks every Kindle of the hub shares (gzreader_hubwifi.lua on the
    Kindle), sealed with the household key; the vault's script opens it while the padlock is open (data-vault-wifi)."""
    return ('<div class="card pad" id="shared-wifi" style="margin-top:28px"><h2 style="display:flex;align-items:center;gap:8px">%sWi-Fi networks</h2>'
            '<p class="note">Every Kindle on the hub shares the Wi-Fi networks saved on it: one saved on any Kindle (in its own Wi-Fi settings, '
            'or on its phone setup page) is saved on the others at their next check-in, and a changed password reaches them too. The list is '
            'sealed with the household key: only the Kindles, and this page with the padlock open, can read it.</p>'
            '<div data-vault-wifi>%s</div></div>' % (WIFI_ICON, locked_html("the Wi-Fi networks")))


def guest_profiles(config, user, csrf, profiles, removed=False, error=None):
    pre = escape(config.prefix)
    parts = ['<div class="userhead"><a href="%s/" class="iconbtn" aria-label="Back to users">%s</a>'
             '<h1>Guest profiles</h1></div>' % (pre, icon("back", 20, 2))]
    if error:
        parts.append('<p class="flash err" role="alert">%s</p>' % escape(error))
    elif removed:
        parts.append('<p class="flash ok" role="status">Guest profile removed.</p>')
    if not profiles:
        parts.append('<p class="note">No guest profiles yet.</p>')
    parts.append('<div class="grid">')
    for guest in profiles:
        name = escape(guest["name"])
        parts.append('<section id="guest-%d" class="card pad" style="overflow-wrap:anywhere"><h2>%s</h2>'
                     '<p>Guest of %s<br><span class="note">Last active %s</span></p>'
                     % (guest["user_id"], name, escape(guest["host_name"]), ago(guest["last_used"])))
        if guest["playing"]:
            parts.append('<p>Finish or close this guest’s games before removing them.</p>')
            for game in guest["games"]:
                parts.append('<p><a href="%s/games/%d">%s #%d</a></p>'
                             % (pre, game["id"], escape(game_name(game["kind"])), game["id"]))
        else:
            parts.append('<details><summary>Remove guest</summary>'
                         '<p>Remove <b>%s</b>? This cancels pending invitations and disables all their guest links.</p>'
                         '<form method="post" action="%s/users/guests/remove">%s'
                         '<input type="hidden" name="profile" value="%s">'
                         '<button class="danger">Confirm removal</button></form></details>'
                         % (name, pre, hidden(csrf), escape(guest["profile"])))
        parts.append('</section>')
    parts.append('</div>')
    return page(config, "Guest profiles", "".join(parts), user, csrf, "users")


def users_page(config, user, csrf, entries, view=None, section=None, notice=None, error=None, hub_backups=None):
    """Users: everyone's card (a member: their own), and each person's page (Kindles, sign-ins, daily paper, account).

    `entries`: [{ person, devices (each with "key": good/wait/none), kept: {category: label}, paper: (state, rev, own feeds) }].
    Every page is in this one document, one shown at a time: the vault's script moves between them without
    leaving (the vault stays open), and without the script each is its own address (/users/<id>?s=…)."""
    manager = user["is_admin"]
    people = [entry["person"] for entry in entries]
    if not manager:
        view = user["id"]
    parts = []
    if notice:
        parts.append('<p class="flash ok" role="status">%s</p>' % escape(notice))
    if error:
        parts.append('<p class="flash err" role="alert">%s</p>' % escape(error))
    parts.append('<p><a class="button plain" href="%s/users/guests">%sGuest profiles</a></p>'
                 % (escape(config.prefix), icon("users", 18)))
    parts.append('<p class="flash" id="vault-notice" role="status" hidden></p>')
    if manager:
        cards = [user_card(config, user, csrf, entry, entry["person"]["id"] == user["id"]) for entry in entries]
        cards.append(
            '<form method="post" action="%s/people/add" class="usercard" id="add-person">%s<h3 style="display:flex;align-items:center;gap:8px">%sAdd a user</h3>'
            '<input type="text" name="username" placeholder="User name" aria-label="User name" autocapitalize="none" autocomplete="off" required>'
            '<input type="text" name="display_name" placeholder="Name" aria-label="Name" maxlength="60" autocomplete="off">%s'
            '<button>%sAdd</button><p class="note" style="margin:0">With single sign-on, use the user name the provider gives them.</p></form>'
            % (escape(config.prefix), hidden(csrf), icon("plus", 18, 2),
               '<input type="password" name="password" placeholder="Password (optional)" aria-label="Password (optional, 12 characters or more)" autocomplete="new-password">'
               if config.password_login else "", icon("plus", 18, 2)))
        parts.append('<section data-view="grid"%s><div class="grid">%s</div>%s%s</section>'
                     % (" hidden" if view else "", "".join(cards), shared_wifi_html(),
                        hub_backups_html(config, csrf, hub_backups) if hub_backups is not None else ""))
    for entry in entries:
        parts.append(user_view(config, user, csrf, entry, people, entry["person"]["id"] == view, section if entry["person"]["id"] == view else None))
    body = '<div id="vault" data-prefix="%s" data-csrf="%s">%s</div>' % (escape(config.prefix), escape(csrf or ""), "".join(parts))
    if manager:
        body += '<script src="%s/static/vault.js"></script>' % escape(config.prefix)
    else:
        # (a member's own services: connecting one seals it in this browser for their Kindles' keys)
        mine = next((e for e in entries if e["person"]["id"] == user["id"]), None)
        kindles = [{"id": k["id"], "name": k["name"], "pub": k["pub"]} for k in (mine or {}).get("kindles", []) if k["pub"]]
        body += ('<div id="connect" hidden data-prefix="%s" data-csrf="%s" data-kindles="%s"></div><script src="%s/static/connect.js"></script>'
                 % (escape(config.prefix), escape(csrf or ""), escape(json.dumps(kindles)), escape(config.prefix)))
    title = "Users" if view is None else person_name(next((p for p in people if p["id"] == view), user))
    return page(config, title, body, user, csrf, "users", lock=manager)


GAME_NAMES = {"bingo": "Bingo", "mancala": "Mancala", "wordtiles": "Word Tiles", "mosaic": "Mosaic", "challenge": "Challenge",
              "hangman": "Hangman", "battleship": "Battleship", "wordguess": "Five Letters", "groups": "Groups of Four", "hive": "Spelling Hive", "square": "Letter Square", "pattern": "Pattern Tiles", "triangles": "Triangles",
              "cross": "Crossword", "words": "Word search", "scramble": "Word scramble", "maze": "Maze", "mahjong": "Mahjong", "sudoku": "Sudoku", "meowdoku": "Meowdoku"}
GAME_KINDS = ("bingo", "mancala", "wordtiles", "mosaic", "hangman", "battleship", "wordguess", "challenge")
# each game's little picture on its card: one stroked path (24x24), like the icons
GAME_ICONS = {
    "bingo": "M12 3a9 9 0 1 0 0 18 9 9 0 0 0 0-18zM12 8v8M9 9.5h4.5a1.75 1.75 0 0 1 0 3.5H9h5a1.75 1.75 0 0 1 0 3.5H9",
    "mancala": "M3 9h18v6H3zM6.5 12h.01M10 12h.01M14 12h.01M17.5 12h.01",
    "wordtiles": "M3 3h8v8H3zM13 3h8v8h-8zM3 13h8v8H3zM13 13h8v8h-8zM7 5v4M15 9l2-4 2 4",
    "mosaic": "M3 3h6v6H3zM15 3h6v6h-6zM9 9h6v6H9zM3 15h6v6H3zM15 15h6v6h-6z",
    "hangman": "M4 21h10M7 21V3h9v3M16 6a2 2 0 1 0 0 4 2 2 0 0 0 0-4zM16 10v5M16 15l-2 3M16 15l2 3M13 12h6",
    "battleship": "M3 15h18l-2.5 4h-13zM7 15v-4h8v4M10 11V7h3v4M11.5 7V4M2 22c2-1 3-1 5 0s3 1 5 0 3-1 5 0 3 1 5 0",
}


# (the tables the hub referees, gzhub/tables.py: each names itself and has its own little picture)
for _kind, _rules in tables.GAMES.items():
    GAME_NAMES[_kind] = _rules.TITLE
    GAME_ICONS[_kind] = _rules.ICON
GAME_KINDS = GAME_KINDS + tuple(tables.GAMES)


def game_name(kind):
    return GAME_NAMES.get(kind, (kind or "game").replace("_", " ").capitalize())


def game_icon(kind, size=26):
    path = GAME_ICONS.get(kind)
    if not path:
        return icon("games", size)
    return ('<svg width="%d" height="%d" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" '
            'stroke-linejoin="round" aria-hidden="true"><path d="%s"></path></svg>' % (size, size, path))


def game_status(game, me):
    """(what the card's stamp says, its class)."""
    if game["state"] == "over":
        result = game.get("result") or {}
        return ("Closed", "") if result.get("closed") else ("Over", "")
    if game.get("late"):
        return ("Late", "warn")
    if game["turn"] is not None:
        return ("Your turn", "you") if game["turn"] == me else ("Their turn", "")
    if game["open"] and game["seq"] == 0:
        return ("Open room", "open")
    return ("Going on", "")


def game_card(config, game, names, me):
    status, cls = game_status(game, me)
    glance = game.get("glance") or {}
    scores = glance.get("scores") if isinstance(glance.get("scores"), dict) else {}
    winner = game.get("result", {}).get("winner") if isinstance(game.get("result"), dict) else None
    if winner is None and isinstance(glance.get("winner"), int):
        winner = glance["winner"]
    rows = []
    for player in game["players"]:
        score = scores.get(str(player))
        rows.append('<li%s><span>%s%s</span>%s</li>' % (' class="turn"' if game["turn"] == player and game["state"] != "over" else "",
                                                       escape(names.get(player, "someone")), " ★" if winner == player else "",
                                                       ("<b>%s</b>" % escape(str(score))) if score is not None else ""))
    for player in game.get("invited") or []:
        rows.append('<li class="asked"><span>%s</span><i>asked</i></li>' % escape(names.get(player, "someone")))
    seats = game.get("seats") or 0
    room = ""
    if game["state"] != "over" and seats and seats < 12:
        room = " · %d of %d seats" % (len(game["players"]) + len(game.get("invited") or []), seats)
    return ('<a class="card game" href="%s/games/%d" data-game="%d"><span class="state %s">%s</span><div class="gh">%s<b>%s</b></div>'
            '<ul class="players">%s</ul><div class="note">%d move%s · %s%s%s</div></a>'
            % (escape(config.prefix), game["id"], game["id"], cls, escape(status), game_icon(game["kind"]), escape(game_name(game["kind"])),
               "".join(rows), game["seq"], "" if game["seq"] == 1 else "s", escape(ago(game["updated"])), escape(room),
               " · open to anyone" if game["open"] and game["state"] != "over" else ""))


def event_words(event, names, kind=None):
    """An event in words, for the activity list and a game's page (the hub doesn't know the rules: what it can tell)."""
    who = names.get(event.get("by"), "Someone")
    body = event.get("body") if isinstance(event.get("body"), dict) else {}
    other = names.get(body.get("who"), "someone")
    k = event.get("kind")
    if k == "join":
        return "%s joined." % who
    if k == "decline":
        return "%s said no." % other
    if k == "uninvite":
        return "%s took back %s's invite." % (who, other)
    if k == "skip":
        return "%s skipped %s's late turn." % (who, other)
    if k == "draw":
        items = body.get("items")
        if kind == "bingo" and isinstance(items, list) and items:
            return "Ball %s called." % ", ".join(str(i) for i in items)
        return "%s drew %d." % (who, body.get("count") or (len(items) if isinstance(items, list) else 1))
    if k == "lobby":
        return "%s %s." % (who, "opened the room to anyone" if body.get("open") else "closed the room to new players")
    if k == "settings":
        said = []
        if "every" in body:
            said.append("a ball every %s seconds" % body["every"])
        if "pace" in body:
            said.append("no turn limit" if body["pace"] is None else "%s day%s a turn" % (body["pace"], "" if body["pace"] == 1 else "s"))
        if "seats" in body:
            said.append("%s seats" % body["seats"])
        return "%s changed the settings: %s." % (who, ", ".join(said) or "nothing")
    if k == "closed":
        return "%s closed the game." % who
    if k == "table":
        # (a table the hub referees: what was done, as its rules said it for everyone)
        said = body.get("t")
        if body.get("clock"):
            return str(said or "")[:300]  # (the clock's own: a whole line, nobody's doing)
        return "The game began." if said == "begin" else "%s %s." % (who, str(said or "played")[:300])
    if k == "claim":
        return "%s called Bingo!" % who
    if k == "ready":
        return "%s is ready." % who
    if k in ("end", "resign"):
        winner = body.get("winner")
        if k == "resign" or body.get("type") == "resign":
            return "%s resigned." % who
        return ("%s won." % names.get(winner, "Someone")) if winner else "Game over."
    if k == "fleet":
        return "%s placed their fleet." % who
    if k == "word":
        # (Hangman: the one word everyone guesses; Five Letters with two: one of the two)
        return "%s chose %s word." % (who, "a" if kind == "wordguess" else "the")
    if k == "move" and kind == "battleship" and isinstance(body.get("at"), int) and 1 <= body["at"] <= 100:
        square = "ABCDEFGHIJ"[(body["at"] - 1) % 10] + str((body["at"] - 1) // 10 + 1)
        return "%s fired at %s: %s." % (who, square, "a hit" if body.get("found") is not None else "a miss")
    if k == "move" and kind == "wordguess" and isinstance(body.get("g"), str):
        marks = body.get("found") if isinstance(body.get("found"), str) else ""
        g, y = marks.count("g"), marks.count("y")  # (said as the game's own page and the Kindles say it)
        how = "that's it" if g == 5 else ", ".join(t for t in ("%d in place" % g if g else "", "%d elsewhere" % y if y else "") if t) or "nothing"
        return "%s guessed %s: %s." % (who, body["g"][:5], how)
    if k == "move" and kind == "hangman" and isinstance(body.get("l"), str):
        return "%s guessed %s: %s." % (who, body["l"][:1], "it's in the word" if body.get("found") else "not in the word")
    if k == "move":
        what = body.get("type")
        if what == "resign":
            return "%s resigned." % who
        if what == "pass":
            return "%s passed." % who
        if what == "swap":
            return "%s swapped %s tile%s." % (who, body.get("n", "some"), "" if body.get("n") == 1 else "s")
        if what == "play" and isinstance(body.get("tiles"), list):
            return "%s played %d tile%s." % (who, len(body["tiles"]), "" if len(body["tiles"]) == 1 else "s")
        if "pit" in body:
            return "%s sowed from pit %s." % (who, body["pit"])
        if kind == "mosaic" and "row" in body and "from" in body:
            source = "the middle" if body.get("from") == 0 else "tray %s" % body.get("from")
            place = "the floor" if body.get("row") == 0 else "row %s" % body.get("row")
            return "%s took tiles from %s for %s." % (who, source, place)
        return "%s moved." % who
    if k == "chat" and isinstance(body.get("text"), str):
        return "%s: %s" % (who, body["text"][:200])
    return "%s: %s." % (who, k)


def leaderboard_html(boards, names, me):
    """The leaderboard: for each period (this week, all time), who's finished the most, won the most challenges and
    has the longest run of days, then each game's top three."""
    def ranked(rows, unit=None, best=False):
        if not rows:
            return '<p class="note">Nobody yet.</p>'
        items = []
        for i, r in enumerate(rows[:10]):
            extra = (' <span class="note">best %d</span>' % r["best"]) if best and r.get("best") else ""
            items.append('<li%s><span class="place">%d</span>%s<b>%s</b>%s</li>'
                         % (' class="me"' if r["id"] == me else "", i + 1, escape(names.get(r["id"], "Someone")),
                            escape(str(r["n"]) + (" " + unit if unit else "")), extra))
        return '<ol class="board">%s</ol>' % "".join(items)
    parts = []
    for label, b in boards:
        games = "".join('<div><h4>%s</h4>%s</div>' % (escape(game_name(kind)), ranked(rows[:3]))
                        for kind, rows in sorted(b["games"].items(), key=lambda kv: game_name(kv[0])))
        parts.append('<section class="period"><h3>%s</h3><div class="boards">'
                     '<div><h4>Finished</h4>%s</div><div><h4>Challenges won</h4>%s</div><div><h4>Days running</h4>%s</div>%s</div></section>'
                     % (escape(label), ranked(b["total"]), ranked(b["challenges"]), ranked(b["running"], "days", best=True), games))
    return "".join(parts)


def percent(part, whole):
    return "%d%%" % round(100 * part / whole) if whole else "–"


def best_time(seconds):
    if not isinstance(seconds, (int, float)) or isinstance(seconds, bool) or seconds <= 0:
        return ""
    seconds = int(seconds)
    return "%d:%02d" % (seconds // 60, seconds % 60) if seconds < 3600 else "%d:%02d:%02d" % (seconds // 3600, seconds % 3600 // 60, seconds % 60)


def player_page(config, user, csrf, stats, names, hidden=False):
    """One person's games: what the hub saw of the games they played with people here (won and lost, by game,
    against each person, the latest), and the totals their Kindles send (every game finished, alone too)."""
    me = user["id"]
    who = names.get(stats["id"], "Someone")
    online, sent = stats["online"], stats["sent"]
    everything = sent.get("all") if isinstance(sent.get("all"), dict) else {}

    def number(fields, key):
        value = fields.get(key) if isinstance(fields, dict) else None
        return value if isinstance(value, (int, float)) and not isinstance(value, bool) else 0
    tiles = [("Games finished", number(everything, "played"), "on their Kindles, alone or with people"),
             ("Played with people", online["played"], "%d going on now" % online["going"] if online["going"] else "on this hub"),
             ("Won", online["won"], percent(online["won"], online["played"]) + " of those"),
             ("Days running", number(everything, "run"), "best %d" % number(everything, "best_run") if number(everything, "best_run") else "playing every day"),
             ("Trophies", number(everything, "trophies"), "on the game board")]
    cards = "".join('<div class="stat" data-stat="%s"><b>%s</b><span>%s</span><small>%s</small></div>'
                    % (escape(label.lower().replace(" ", "-")), escape(str(int(value))), escape(label), escape(note)) for label, value, note in tiles)
    by_kind = "".join('<tr><td>%s%s</td><td>%d</td><td>%d</td><td>%d</td><td>%d</td><td>%s</td></tr>'
                      % (game_icon(kind, 18), escape(game_name(kind)), k["played"], k["won"], k["lost"], k["drawn"], percent(k["won"], k["played"]))
                      for kind, k in sorted(online["kinds"].items(), key=lambda kv: (-kv[1]["played"], kv[0])))
    versus = "".join('<tr><td><a href="%s/games/player/%d">%s</a></td><td>%d</td><td>%d</td><td>%d</td></tr>'
                     % (escape(config.prefix), v["id"], escape(names.get(v["id"], "Someone")), v["played"], v["won"], v["lost"]) for v in stats["versus"])
    kinds = sorted((kind for kind in sent if kind != "all" and isinstance(sent[kind], dict)), key=lambda kind: (-number(sent[kind], "played"), kind))
    week, month = Games_week(), time.strftime("%Y-%m")
    alone = "".join('<tr><td>%s%s</td><td>%d</td><td>%d</td><td>%d</td><td>%s</td></tr>'
                    % (game_icon(kind, 18), escape(game_name(kind)), number(sent[kind], "played"),
                       number(sent[kind], "wk") if sent[kind].get("week") == week else 0, number(sent[kind], "mo") if sent[kind].get("month") == month else 0,
                       best_time(sent[kind].get("best"))) for kind in kinds)
    lately = "".join('<li><a href="%s/games/%d">%s%s</a><span>%s%s</span><time title="%s">%s</time></li>'
                     % (escape(config.prefix), g["id"], game_icon(g["kind"], 18), escape(game_name(g["kind"])),
                        {"won": "Won", "lost": "Lost", "drawn": "No winner", "solved": "Solved together"}[g["how"]],
                        escape(" · with " + ", ".join(names.get(p, "someone") for p in g["players"] if p != stats["id"])),
                        escape(stamp(g["updated"])), escape(ago(g["updated"]))) for g in stats["recent"])

    def table(head, rows, empty):
        if not rows:
            return '<p class="note">%s</p>' % escape(empty)
        return '<table class="stats"><tr>%s</tr>%s</table>' % ("".join("<th>%s</th>" % escape(h) for h in head), rows)
    body = ('<div class="userhead"><a href="%s/games" class="iconbtn" aria-label="Back to games">%s</a><h1>%s</h1>%s</div>'
            '<div class="statrow">%s</div>'
            '<div class="gamesplit"><div class="gamesmain">'
            '<div class="card pad" id="with-people"><h2>With people on the hub</h2>%s</div>'
            '<div class="card pad" id="versus"><h2>Against each person</h2>%s</div>'
            '<div class="card pad" id="every-game"><h2>Every game finished</h2>%s'
            '<p class="note">As %s Kindles count them: games on their own too. Best is the fastest finish.</p></div></div>'
            '<aside class="card pad feed" id="lately"><h2>Lately</h2>%s</aside></div>'
            % (escape(config.prefix), icon("back", 20, 2), escape(who),
               '<span class="state">Off the leaderboard</span>' if hidden else "", cards,
               table(("Game", "Played", "Won", "Lost", "No winner", "Won %"), by_kind, "No game with people finished yet."),
               table(("Who", "Played", "%s won" % ("You" if stats["id"] == me else who), "They won"), versus, "Nobody yet."),
               table(("Game", "Finished", "This week", "This month", "Best"), alone, "No Kindle of theirs has sent any yet."),
               "your" if stats["id"] == me else escape(who) + "'s",
               ('<ul class="feed">%s</ul>' % lately) if lately else '<p class="note">Nothing finished yet.</p>'))
    return page(config, who, body, user, csrf, "games")


def Games_week():
    from .games import Games
    return Games.week_of(time.time())


def games_page(config, user, csrf, people, games, recent=None, household=None, notice=None, error=None, boards=None, players=None, daily=None):
    """The Games tab: games by what they want (your turn, open rooms, going on, finished), what happened lately, everyone's
    totals, and (a manager) the household's game settings. A manager sees every game; anyone else theirs and open rooms."""
    names = {person["id"]: person["name"] for person in people}
    me = user["id"]
    groups = [("yours", "Your turn", []), ("open", "Open rooms", []), ("on", "Going on", []), ("over", "Finished lately", [])]
    for game in games:
        status, _cls = game_status(game, me)
        key = "over" if game["state"] == "over" else "yours" if status == "Your turn" else "open" if status == "Open room" else "on"
        next(g for g in groups if g[0] == key)[2].append(game_card(config, game, names, me))
    shelves = "".join('<section class="shelf" data-shelf="%s"><h2>%s <small>%d</small></h2><div class="games">%s</div></section>' % (key, label, len(cards), "".join(cards))
                      for key, label, cards in groups if cards)
    if not shelves:
        shelves = '<div class="card game empty"><p class="note" style="margin:0">No games yet. Start one from a Kindle: a game\'s menu, New online game.</p></div>'
    feed = "".join('<li><a href="%s/games/%d">%s</a><span>%s</span><time title="%s">%s</time></li>'
                   % (escape(config.prefix), e["game"], game_icon(e["game_kind"], 18) + escape(game_name(e["game_kind"])), escape(event_words(e, names, e["game_kind"])),
                      escape(stamp(e["at"])), escape(ago(e["at"]))) for e in (recent or []))
    board = leaderboard_html(boards or [], names, me)
    # everyone's own page of stats (someone off the leaderboard: only for themselves and managers)
    chips = "".join('<a class="player%s" href="%s/games/player/%d" data-player="%d"><b>%s</b><span>%s</span></a>'
                    % (" me" if p["id"] == me else "", escape(config.prefix), p["id"], p["id"], escape(p["name"]),
                       escape("%d played · %d won%s" % (p["played"], p["won"], (" · %d going" % p["going"]) if p["going"] else "")))
                    for p in sorted(players or [], key=lambda p: (p["guest"], p["name"].lower())))
    people_card = ('<div class="card pad" id="players" style="margin-top:24px"><h2 style="display:flex;align-items:center;gap:8px">%sPlayers</h2>'
                   '<div class="playerlist">%s</div><p class="note">Games played with people on the hub. Open someone for their stats.</p>'
                   '<a href="%s/users/guests">Guest profiles</a></div>'
                   % (icon("users", 20), chips, escape(config.prefix))) if chips else ""
    settings = ""
    if household is not None:
        ticks = "".join('<label class="tick"><input type="checkbox" name="on_%s" value="1"%s>%s%s</label>'
                        % (kind, "" if kind in household["off"] else " checked", game_icon(kind, 20), escape(game_name(kind))) for kind in GAME_KINDS)
        settings = ('<form method="post" action="%s/games/settings" class="card pad" id="game-settings">%s<h2>Game settings</h2>'
                    '<p class="note">For the whole household. New games follow them; games going on keep theirs (change one on its own page).</p>'
                    '<label>Played online</label><div class="ticks">%s</div>'
                    '<label for="be">Bingo: seconds between balls in new rooms (3 to 120; empty: as the Kindle asks, 8)</label>'
                    '<input id="be" type="text" name="bingo_every" inputmode="numeric" value="%s">'
                    '<label for="pc">Turn limit for games with turns (days, 1 to 14; empty: none unless the game sets one)</label>'
                    '<input id="pc" type="text" name="pace" inputmode="numeric" value="%s"><p><button>Save</button></p></form>'
                    % (escape(config.prefix), hidden(csrf), ticks, household["bingo_every"] or "", household["pace"] or ""))
    flash = ('<p class="flash ok" role="status">%s</p>' % escape(notice) if notice else "") + ('<p class="flash err" role="alert">%s</p>' % escape(error) if error else "")
    # today's word (daily.py): who has played it and in how many guesses. Never the word: someone here may not have played yet.
    daily_card = ""
    if daily is not None:
        rows = "".join('<li data-daily="%d"><b>%s</b><span>%s</span></li>' % (r["id"], escape(r["name"]), escape(("%d of %d" % (r["tries"], daily["tries"])) if r["won"] else "not found"))
                       for r in daily["results"])
        daily_card = ('<div class="card pad" id="daily-word" style="margin-top:24px"><h2 style="display:flex;align-items:center;gap:8px">%sToday\'s word</h2>%s'
                      '<p class="note">One Five Letters word a day, the same for everyone on the hub: Five Letters\' menu on a Kindle, Today\'s word. '
                      'A new word at the hub\'s midnight.</p></div>'
                      % (game_icon("wordguess", 20), ('<ul class="feed">%s</ul>' % rows) if rows else '<p class="note">Nobody has played today\'s word yet.</p>'))
    people_card = daily_card + people_card
    body = ('%s<div class="userhead"><h1>Games</h1></div>'
            '<div class="gamesplit"><div class="gamesmain">%s</div>'
            '<aside class="card pad feed"><h2 style="display:flex;align-items:center;gap:8px">%sActivity</h2>%s</aside></div>'
            '%s<div class="card pad leaderboard" style="margin-top:24px"><h2 style="display:flex;align-items:center;gap:8px">%sLeaderboard</h2>%s</div>%s'
            '<p class="note">Games are played on the Kindles; the hub passes the moves along, draws the luck and keeps the totals they send. '
            'Someone who turns off "Show me on the hub\'s leaderboard" on their Kindle isn\'t on it.</p>'
            % (flash, shelves, icon("activity", 20), ('<ul class="feed">%s</ul>' % feed) if feed else '<p class="note">Nothing yet.</p>',
               people_card, icon("trophy", 20), board or '<p class="note">No device has sent any yet.</p>', settings))
    # (the Games tab's own tabs under its heading: Play, and these rooms and scores)
    body = '<style>%s</style>' % NOTES_STYLE + body.replace('<h1>Games</h1></div>', '<h1>Games</h1></div>' + games_tabs(config, "games"), 1)
    return page(config, "Games", body, user, csrf, "games")


STICKERS_STYLE = """
.stk { max-width: 880px; margin: 0 auto; }
.stk .tabs { display: flex; align-items: flex-end; gap: 4px; padding: 0 14px; position: relative; top: 2px; flex-wrap: wrap; }
.stk .tabx { font: 19px/1 var(--hand); color: #555; background: #ececec; border: 2px solid #111; border-bottom: 0; border-radius: 10px 10px 0 0;
  padding: 12px 14px 10px; min-width: 76px; text-align: center; cursor: pointer; border-top: 5px solid var(--edge, #777); user-select: none; }
.stk .tabx.on { color: #111; font-size: 21px; font-weight: bold; padding-top: 18px; background: var(--tint, #fff); position: relative; z-index: 2; }
.stk .tabx:not(.on) { background: color-mix(in srgb, var(--tint, #ececec) 55%, #e4e4e4); }
.stk .tabx.locked { cursor: default; opacity: .75; }
.stk .tabx.over { outline: 3px dashed var(--terra); outline-offset: -3px; }
.stk .tabx.new { border-style: dashed; border-top-width: 2px; background: transparent; color: var(--soft); }
.stk .tabx .whose { display: block; font: 700 11px/1.2 var(--sans, sans-serif); letter-spacing: .03em; color: #6b4a1f; margin-top: 5px; }
.stk .whosebox { display: inline-flex; align-items: center; gap: 6px; font-size: 14px; color: #444; }
.stk .whosebox select { font: 15px var(--serif); border: 1.5px solid #111; border-radius: 9px; padding: 5px 8px; background: #fff; color: #111; }
.stk .sheet { position: relative; background: #fff; color: #111; border: 2px solid #111; box-shadow: 7px 8px 0 rgba(0,0,0,.28); padding: 14px 20px 30px; min-height: 360px; }
.stk .sheet::after { content: ""; position: absolute; left: 50%; bottom: -12px; width: 120px; height: 24px; margin-left: -60px; background: rgba(190,190,190,.85); transform: rotate(-1deg); }
.stk .sheet.drop { outline: 4px dashed var(--terra); outline-offset: -8px; }
.stk h1 { font: 30px/1.1 var(--hand); margin: 0 0 2px; color: #111; }
.stk .hint { color: #666; font-size: 14px; margin: 0 0 12px; }
.stk .bar { display: flex; flex-wrap: wrap; gap: 8px; margin: 0 0 14px; align-items: center; }
.stk .bar .gap { flex: 1; }
.stk button.b { font: 15px var(--serif); color: #111; background: #fff; border: 1.5px solid #111; border-radius: 9px; padding: 6px 12px; cursor: pointer; }
.stk button.b:hover { background: #f1f1f1; }
.stk a.b { font: 15px var(--serif); color: #111; background: #fff; border: 1.5px solid #111; border-radius: 9px; padding: 6px 12px; text-decoration: none; display: inline-block; }
.stk a.b:hover { background: #f1f1f1; }
.stk .files { margin-top: 26px; padding-top: 14px; border-top: 1px solid var(--line, #d8d2c4); display: flex; flex-wrap: wrap; gap: 8px; align-items: center; }
.stk .files .lead { color: var(--soft); margin-right: 4px; }
.stk .files .gap { flex: 1; min-width: 12px; }
.stk button.b.warn { color: #9b2c1f; border-color: #9b2c1f; }
.stk .grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(118px, 1fr)); gap: 6px; }
.stk .cell .gz { position: absolute; top: 4px; left: 4px; font: 700 10px/1 var(--sans, sans-serif); letter-spacing: .04em; color: #fff; background: #555; border-radius: 6px; padding: 3px 5px; }
.stk .cell .gz.book { background: #2E6BD6; }
.stk .leftout { margin: 18px 0 0; border-top: 1.5px dashed #bbb; padding-top: 10px; }
.stk .leftout summary { cursor: pointer; color: #555; font-size: 15px; }
.stk .leftout ul { list-style: none; margin: 8px 0 0; padding: 0; display: grid; gap: 6px; }
.stk .leftout li { display: flex; align-items: center; gap: 12px; justify-content: space-between; border-bottom: 1px solid #eee; padding: 4px 0; }
.stk .subs { display: flex; flex-direction: column; gap: 14px; }
.stk .sub { border: 2px dashed transparent; border-radius: 12px; padding: 4px 6px 8px; }
.stk .sub.over { border-color: var(--terra); background: #fff8f2; }
.stk .subhead { display: flex; align-items: center; gap: 10px; border-bottom: 1.5px solid #bbb; padding: 2px 2px 4px; margin-bottom: 6px; cursor: grab; }
.stk .sub.none .subhead { cursor: default; }
.stk .subname { font: 20px/1.1 var(--hand); color: #111; background: none; border: 0; padding: 0; margin: 0; min-height: 0; box-shadow: none; border-radius: 0; cursor: pointer; }
.stk .subname:hover { text-decoration: underline; transform: none; box-shadow: none; }
.stk .subname.plain { color: #777; cursor: default; }
.stk .subhead .count { font-size: 13px; color: #777; }
.stk .subhead .x { width: 26px; height: 26px; min-height: 0; padding: 0; border-radius: 50%; border: 1.5px solid #111; background: #fff; color: #111; font-size: 17px; line-height: 1; box-shadow: none; cursor: pointer; }
.stk .subhead .gap { flex: 1; }
.stk .subhead .fold { width: 24px; height: 24px; min-height: 0; padding: 0; border: 0; background: none; box-shadow: none; color: #444; font-size: 15px; line-height: 1; cursor: pointer; border-radius: 6px; }
.stk .subhead .fold:hover { background: #eee; transform: none; }
.stk .subhead .addsub { min-height: 0; padding: 3px 10px; font-size: 13px; border: 1.5px solid #999; border-radius: 999px; background: #fff; color: #333; box-shadow: none; cursor: pointer; }
.stk .subhead .addsub:hover { border-color: #111; transform: none; }
.stk .subhead.before { box-shadow: inset 0 3px 0 var(--terra); }
.stk .sub.folded > .subbody { display: none; }
.stk .sub.folded > .subhead { margin-bottom: 0; }
.stk .sub .sub { margin: 10px 0 0 22px; border-left: 2px solid #e3e3e3; border-radius: 0 12px 12px 0; padding-left: 12px; }
.stk .sub .sub .subname { font-size: 18px; }
.stk .sub .sub .sub .subname { font-size: 16px; }
.stk .inline-edit { font: inherit; font-size: 16px; padding: 3px 8px; border: 1.5px solid var(--terra); border-radius: 8px; background: #fff; color: #111; min-width: 8em; max-width: 100%; }
.stk .cell .inline-edit { width: 100%; min-width: 0; font-size: 13px; padding: 2px 4px; margin-top: 4px; }
.stk .inline-edit.tabedit { align-self: flex-end; margin: 0 4px 2px; }
.stk .inline-ask { display: inline-flex; align-items: center; gap: 8px; flex-wrap: wrap; font-size: 14px; background: #fff4ee; border: 1.5px solid var(--terra); border-radius: 10px; padding: 4px 8px; }
.stk .inline-ask .q { color: #222; }
.stk .inline-ask .b { min-height: 0; padding: 3px 10px; font-size: 13px; }
.stk .subempty { grid-column: 1 / -1; color: #888; font-size: 14px; margin: 6px 4px; }
.stk .cell { position: relative; margin: 0; padding: 8px 6px 6px; border-radius: 10px; text-align: center; cursor: grab; border: 2px solid transparent; }
.stk .cell:hover { background: #f6f6f6; }
.stk .cell img { width: 92px; height: 92px; object-fit: contain; display: block; margin: 0 auto; pointer-events: none; }
.stk .cell .name { display: block; font-size: 13px; color: #444; margin-top: 4px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; cursor: text; }
.stk .cell .x { position: absolute; top: 2px; right: 2px; width: 26px; height: 26px; border-radius: 50%; border: 1.5px solid #111; background: #fff; color: #111;
  font: bold 15px/1 sans-serif; cursor: pointer; opacity: 0; }
.stk .cell:hover .x, .stk .cell .x:focus { opacity: 1; }
.stk .cell.dragging { opacity: .35; }
.stk .cell.before { border-left-color: var(--terra); }
.stk .cell.after { border-right-color: var(--terra); }
.stk .empty { color: #666; padding: 34px 0; text-align: center; }
.stk .say { min-height: 24px; margin: 14px 2px 0; color: var(--soft); }
.stk .say.bad { color: var(--bad); }
.stk .foot { margin-top: 26px; display: flex; flex-wrap: wrap; gap: 10px; align-items: center; }
"""


PICTURES_STYLE = """
.stk.pages .grid { grid-template-columns: repeat(auto-fill, minmax(132px, 1fr)); gap: 10px; }
.stk.pages .cell img { width: 104px; height: 104px; border: 1.5px solid #111; box-shadow: 3px 4px 0 rgba(0,0,0,.25); background: #fff; object-fit: cover; }
.stk.pages .cell.pdf img { width: auto; max-width: 100%; height: 132px; object-fit: contain; }
.stk.pages .cell.pdf .gz { position: static; display: inline-block; margin-top: 10px; }
.stk.pages[data-kind="papers"] .bar button.b { font-size: 14px; padding-inline: 8px; }
.stk.pages .pack-actions { display: flex; flex-wrap: wrap; gap: 8px; align-items: center; }
.stk.pages[data-kind="ornaments"] .cell img { object-fit: contain; background: #f4efe6; border-color: #d8cfbf; }
.stk .opts { display: flex; flex-wrap: wrap; gap: 14px; align-items: center; margin: 0 0 14px; font-size: 14px; color: #444; }
.stk .opts select { font: 14px var(--serif); padding: 3px 6px; }
.stk .cell .season { display: inline-block; min-height: 0; margin-top: 4px; font: 12px/1.5 var(--sans, sans-serif); color: #777; background: none; border: 1px dashed #c9c1b2;
  border-radius: 10px; padding: 1px 8px; box-shadow: none; cursor: pointer; white-space: nowrap; max-width: 100%; overflow: hidden; text-overflow: ellipsis; }
.stk .cell .season.on { color: #7a2e0c; border: 1px solid #e2b9a3; background: #fce6dc; }
.stk .cell .season.editing { outline: 2px solid var(--terra); outline-offset: 1px; }
.stk .seasonedit { border: 1.5px solid #d8cfbf; background: #fbf8f2; border-radius: 12px; padding: 12px 14px; margin: 0 0 14px; }
.stk .seasonedit h2 { font-size: 16px; margin: 0 0 10px; }
.stk .seasonedit .bar { margin: 12px 0 6px; }
.stk .seasonedit .hint { margin: 0; }
.stk .seasonpick, .stk .seasonpick .dates, .stk .seasonpick .daypick { display: inline-flex; flex-wrap: wrap; gap: 6px; align-items: center; }
.stk .seasonpick { gap: 10px; }
.stk .seasonpick select { font: 14px var(--serif); padding: 3px 6px; }
"""

# what the page's script says and takes for each kind (gzhub/pictures.py)
PICTURES_WORDS = {
    "papers": {
        "title": "Papers", "noun": "page", "nouns": "pages", "fit": "1113x1440", "format": "png",
        "note": "The paper packs Kindles joined to this hub can download (the Paper window's + Packs tab, when drawing). "
                "Paper, Planners, Health and Money are GZreader's own pages (marked GZ): the Kindle draws them, dated ones for this month, so here you arrange them: "
                "rename, reorder, sort into sub-packs, move to other packs or leave some out. A Kindle that downloads one of them shows it in place of GZreader's own tab. "
                "Upload pages for picture backgrounds or Upload books for linked PDF planners and coloring books (up to 24 MB each). "
                "After downloading the pack, start a new drawing and choose the book’s cover to make a fresh copy in Notes.",
    },
    "ornaments": {
        "title": "Ornaments", "noun": "ornament", "nouns": "ornaments", "fit": "400x400", "format": "ornament",
        "note": "The ornament packs Kindles joined to this hub can download: things standing on the bookshelves (Settings → Downloads → Appearance → "
                "Bookshelf theme → Ornament packs). GZreader's own come first; make a pack of your own for your own ornaments: a photo of a thing on its own, "
                "best with a clear background (a PNG with transparency). Each is made 400 pixels at most here, in greys, with its colour picture for colour Kindles. "
                "Each stands all year or in a season: click the dates under one to change them, and choose the season new ones are uploaded with. "
                "A Kindle keeps the packs it downloaded as they are here, from its next check-in.",
    },
    "wallpapers": {
        "title": "Wallpapers", "noun": "wallpaper", "nouns": "wallpapers", "fit": "1072x1448", "format": "jpeg",
        "note": "The wallpaper packs Kindles joined to this hub can download: pictures to put behind Home and the tabs (Settings → Sleep and wallpaper → Home background → "
                "Choose a wallpaper, + Packs). Make a pack of your own for your own photos. A Kindle keeps the packs it downloaded as they are here, from its next check-in.",
    },
}
# (a manager's pages: whose a pack is)
OWNERS_NOTE = ("A pack can be one person's own (Whose pack, under its name): then only their Kindles can download it, and only they and the managers see it here. "
               "The others are everyone's.")
# What a member's pages say: their own packs, which only their Kindles get.
MEMBER_NOTES = {
    "stickers": "Your own sticker packs: only your Kindles can download them (the Stickers window's + Packs tab). The household's packs are a manager's to change. "
                "A Kindle keeps the packs it downloaded as they are here, from its next check-in.",
    "papers": "Your own paper packs: pages to draw and write on that only your Kindles can download (the Paper window's + Packs tab, when drawing). "
              "A Kindle keeps the packs it downloaded as they are here, from its next check-in.",
    "wallpapers": "Your own wallpaper packs: pictures to put behind Home and the tabs that only your Kindles can download (Settings → Sleep and wallpaper → "
                  "Home background → Choose a wallpaper, + Packs). A Kindle keeps the packs it downloaded as they are here, from its next check-in.",
    "ornaments": "Your own ornament packs: things standing on your bookshelves that only your Kindles can download (Settings → Downloads → Appearance → "
                 "Bookshelf theme → Ornament packs). A photo of one thing works best, on a clear background (a PNG with transparency). "
                 "Each stands all year or in a season: click the dates under one to change them. "
                 "A Kindle keeps the packs it downloaded as they are here, from its next check-in.",
}


def subtabs(config, on, label, items):
    out = []
    for key, name, path in items:
        out.append('<a class="subtab%s" href="%s%s"%s>%s%s</a>' % (" on" if key == on else "", escape(config.prefix), path,
                                                                ' aria-current="page"' if key == on else "", icon(key, 18), name))
    return '<nav class="subtabs" aria-label="%s">%s</nav>' % (escape(label), "".join(out))


# The Customization tab's own tabs: each person's sleep and wallpaper settings, the packs the hub's Kindles draw and dress Home with,
# and (managers) the daily paper.
CUSTOMIZATION = (("sleep", "Sleep and wallpaper", "/sleep-and-wallpaper"), ("stickers", "Stickers", "/stickers"), ("papers", "Paper", "/papers"),
                 ("wallpapers", "Wallpapers", "/wallpapers"), ("ornaments", "Ornaments", "/ornaments"), ("dailypaper", "Daily paper", "/dailypaper"),
                 ("cardthemes", "Card themes", "/card-themes"))
CUSTOMIZATION_KEYS = tuple(k for k, _n, _p in CUSTOMIZATION)


# ---------------------------------------------------------------- the daily paper made on the hub (gzhub/dailypaper.py)

PREVIEW_STYLE = """
.np { background: var(--paper); color: var(--ink); border-radius: 6px; box-shadow: 0 6px 18px rgba(60,35,20,.18); padding: 26px 30px 34px; }
.np .mast { text-align: center; border-bottom: 3px double var(--ink); padding-bottom: 10px; margin-bottom: 18px; }
.np .mast h1 { font-size: 46px; letter-spacing: .02em; margin: 0; } .np .mast .dateline { display: flex; justify-content: space-between; gap: 12px; flex-wrap: wrap;
  border-top: 1px solid var(--ink); margin-top: 8px; padding-top: 6px; font-size: 14px; color: var(--soft); }
.np .lead { display: grid; grid-template-columns: minmax(0, 3fr) minmax(0, 2fr); gap: 22px; border-bottom: 1px solid var(--line); padding-bottom: 18px; margin-bottom: 18px; }
.np .lead h2 { font-size: 30px; line-height: 1.15; margin: 4px 0 8px; } .np img { width: 100%; height: auto; display: block; border-radius: 3px; background: var(--line); }
.np .cols { column-width: 300px; column-gap: 28px; column-rule: 1px solid var(--line); }
.np article.story { break-inside: avoid; margin: 0 0 18px; } .np article.story h3 { font-size: 19px; line-height: 1.2; margin: 4px 0 6px; }
.np .kicker { font-size: 12px; letter-spacing: .1em; text-transform: uppercase; color: var(--terra); font-weight: 700; }
.np .by { font-size: 13px; color: var(--soft); } .np p.sum { margin: 6px 0; } .np p.sum.ai::before { content: "AI · "; color: var(--pen); font-weight: 700; font-size: 12px; }
.np a.src { font-size: 13px; } .np .foot { border-top: 1px solid var(--ink); margin-top: 10px; padding-top: 8px; font-size: 13px; color: var(--soft); }
.prevhead { display: flex; flex-wrap: wrap; align-items: center; gap: 12px; margin: 0 0 16px; } .prevhead h1 { flex: 1 1 auto; margin: 0; }
@media (max-width: 640px) { .np { padding: 16px; } .np .lead { grid-template-columns: 1fr; } .np .mast h1 { font-size: 32px; } }
"""


def _story_text(item):
    """What the preview shows of a story: its summary (the AI's), else the start of its text."""
    if item.get("summary"):
        return item["summary"], True
    text = (item.get("text") or "").split("\n\n")[0]
    return (text[:420].rsplit(" ", 1)[0] + "\u2026") if len(text) > 420 else text, False


def paper_preview(config, edition, making, why, picture_base):
    """A paper as the hub would make it, laid out as a newspaper page: the lead story with its picture, then the rest
    in columns, in the order the Kindle would show them (the AI's when it chose, else each section's first, then
    their seconds…)."""
    if making and not edition:
        return ('<div class="np"><p class="note">Making it: fetching the feeds, the stories and their pictures (the first time takes a minute; '
                'after that it\'s kept). <a href="">Look again</a> in a few seconds.</p></div>')
    if not edition:
        return '<div class="np"><p class="flash err">It couldn\'t be made (%s).</p></div>' % escape({"no feeds": "no feeds ticked", "unreachable": "no feed could be reached",
                                                                                              "empty": "the feeds had no stories"}.get(why, why or "an error"))
    from .dailypaper import Paper
    stories, topics = [], {}
    for s_i, sec in enumerate(edition["sections"], 1):
        for i_i, it in enumerate(sec["items"], 1):
            topics[id(it)] = sec["topic"]
    for it in Paper.front(edition):
        stories.append(it)

    def block(it, big=False):
        text, ai = _story_text(it)
        pic = ('<img src="%s/%s" alt="" loading="lazy">' % (escape(picture_base), escape(it["pic"]["id"]))) if it.get("pic") else ""
        link = ('<a class="src" href="%s" rel="noreferrer noopener" target="_blank">Read it at %s</a>' % (escape(it["link"]), escape(it.get("source") or "the source"))) if it.get("link") else ""
        head = '<span class="kicker">%s</span><%s>%s</%s><div class="by">%s%s%s</div>' % (
            escape(topics.get(id(it), "")), "h2" if big else "h3", escape(it["title"]), "h2" if big else "h3", escape(it.get("source") or ""),
            " · whole story" if it.get("full") else "", (" · also reported by " + escape(", ".join(it["also"]))) if it.get("also") else "")
        body = '<p class="sum%s">%s</p>%s' % (" ai" if ai else "", escape(text), link)
        if big:
            return '<section class="lead"><div>%s%s</div><div>%s</div></section>' % (head, body, pic)
        return '<article class="story">%s%s%s</article>' % (pic, head, body)
    lead = next((it for it in stories if it.get("pic")), stories[0] if stories else None)
    rest = [it for it in stories if it is not lead]
    day = edition.get("day") or ""
    try:
        when = time.strftime("%A, %-d %B %Y", time.strptime(day, "%Y-%m-%d"))
    except ValueError:
        when = day
    count = sum(len(sec["items"]) for sec in edition["sections"])
    foot = "%d stories from %s." % (count, ", ".join(sorted({it.get("source") or "?" for it in stories})))
    if edition.get("failed"):
        foot += " Couldn't be reached: %s." % ", ".join(edition["failed"])
    if edition.get("left_out"):
        foot += " %d left out for what they mention." % edition["left_out"]
    picked = edition.get("picked") or {}
    if picked.get("by") == "ai":
        foot += " The AI editor picked %d of %d stories%s." % (picked.get("kept", 0), picked.get("from", 0),
                                                            (", %d of them other outlets' reports of a story it printed" % picked["same"]) if picked.get("same") else "")
    elif picked:
        foot += " The newest from each feed: the AI editor picks the stories for a Kindle's paper (a preview doesn't ask it)."
    house = edition.get("house") or {}
    if house.get("style"):
        foot += " In the household's order: %s%s." % (
            "the AI editor's (a preview doesn't ask it: mixed meanwhile)" if house.get("ai") and not edition.get("ai_order") else
            "the AI editor's" if house.get("ai") else dict(PAPER_ORDERS).get(house["style"], house["style"]).lower(),
            ", the stories it leads with first" if house.get("lead") else "")
    elif house.get("lead"):
        foot += " The stories the household leads with first."
    if edition.get("summaries"):
        foot += " %d with a summary the hub's AI wrote (a preview asks for none)." % edition["summaries"]
    return ('<div class="np"><div class="mast"><h1>The Daily Paper</h1><div class="dateline"><span>%s</span><span>Made on the hub</span><span>%s</span></div></div>'
            '%s<div class="cols">%s</div><p class="foot">%s</p></div>'
            % (escape(when), escape(", ".join(sec["topic"] for sec in edition["sections"])), block(lead, True) if lead else "",
               "".join(block(it) for it in rest), escape(foot)))


def paper_preview_page(config, user, csrf, title, back, back_label, edition, making, why, tab, again):
    body = ('<style>%s</style><div class="prevhead"><a class="iconbtn" href="%s" aria-label="%s">%s</a><h1>%s</h1>'
            '<a class="button plain" href="%s">%sMake it again</a></div>%s'
            % (PREVIEW_STYLE, escape(back), escape(back_label), icon("back", 20, 2), escape(title), escape(again), icon("refresh", 18),
               paper_preview(config, edition, making, why, config.prefix + "/paper/pictures")))
    return page(config, title, body, user, csrf, tab=tab)


PAPER_ORDERS = (("kindle", "Each Kindle's own (Settings → Daily paper → Story order)"), ("ai", "The AI editor's, for everyone"),
                ("mixed_good", "Mixed, good news first"), ("mixed", "Mixed"), ("newest", "Newest first"), ("sections", "Section by section"))
PAPER_FRESH = ((12, "12 hours"), (24, "a day"), (36, "36 hours"), (48, "2 days"), (72, "3 days"))
PAPER_LENGTHS = (("short", "Short: 1 or 2 sentences"), ("usual", "Usual: 2 to 4 sentences"), ("long", "Longer: 4 to 6 sentences"))
PAPER_STYLES = (("neutral", "Neutral"), ("plain", "Plain words"), ("young", "For young readers"))
DAILYPAPER_STYLE = """
.dp label.f { display: block; font-weight: 600; margin: 14px 0 4px; } .dp .wide { width: 100%; box-sizing: border-box; } .dp select { max-width: 100%; }
.dp textarea { font-family: inherit; font-size: 15px; color: var(--ink); box-sizing: border-box; }
.dp .pair { display: flex; flex-wrap: wrap; gap: 10px 22px; } .dp .pair > span { display: flex; flex-direction: column; gap: 4px; min-width: 200px; }
.dp details { margin: 12px 0 0; } .dp details summary { cursor: pointer; color: var(--terra); }
.dp pre { white-space: pre-wrap; font-size: 13px; line-height: 1.45; background: var(--room); border: 1px solid var(--edge); border-radius: 8px; padding: 10px 12px; }
"""


def _options(choices, chosen):
    return "".join('<option value="%s"%s>%s</option>' % (escape(str(k)), " selected" if k == chosen else "", escape(label)) for k, label in choices)


def paper_order_part(s):
    """Customization → Daily paper: the order of everyone's paper and the choice of stories (gzhub/dailypaper.py)."""
    return ('<h3 style="margin-top:22px">Order and choice of stories</h3>'
            '<p><label class="switch"><input type="checkbox" name="ai_pick" value="1"%s> <b>The AI editor picks the stories</b></label></p>'
            '<p class="note">It reads up to twice as many of each feed\'s newest stories and chooses what goes in. Of a story several outlets carry it '
            'keeps one report, the one that reads most factual, complete and even-handed (judged from its headline and how it begins, not by the outlet), '
            'and names the others under it. It takes as many from each feed and in each section as the day\'s news deserves, up to the numbers above, '
            'and doesn\'t fetch whole the pages that aren\'t articles (videos, live pages, listings). One request a paper through the hub\'s AI; '
            'without it, the newest from each feed as usual.</p>'
            '<label class="f" for="dp-order">Story order</label><select id="dp-order" name="order">%s</select>'
            '<p class="note">Anything but the first is used for everyone\'s paper in place of their Kindle\'s Story order. The AI editor\'s: '
            'one short request a paper a day, through the hub\'s AI (mixed, when it can\'t be asked).</p>'
            '<label class="f" for="dp-lead">Put first stories that mention</label>'
            '<input type="text" class="wide" id="dp-lead" name="lead_words" value="%s" maxlength="900" placeholder="Richmond, Henrico">'
            '<p class="note">Words or names, commas between: found in a story\'s headline or how it begins. Those stories open the paper, in its order.</p>'
            '<p><label class="switch"><input type="checkbox" name="lead_household" value="1"%s> <b>The household\'s own feeds first</b></label></p>'
            '<label class="f" for="dp-leave">Leave out stories that mention</label>'
            '<input type="text" class="wide" id="dp-leave" name="leave_out" value="%s" maxlength="900" placeholder="horoscope, celebrity">'
            '<label class="f" for="dp-fresh">Stories no older than</label><select id="dp-fresh" name="fresh_hours">%s</select>'
            '<p class="note">A feed with nothing that new still gives its newest story.</p>'
            % (" checked" if s["ai_pick"] else "", _options(PAPER_ORDERS, s["order"]), escape(", ".join(s["lead_words"])), " checked" if s["lead_household"] else "",
               escape(", ".join(s["leave_out"])), _options(PAPER_FRESH, s["fresh_hours"])))


def paper_ai_part(config, s, ai_line, picker=""):
    """Customization → Daily paper: what the hub's AI is asked for the paper, with the instructions shown as sent;
    `picker`: the model it writes the paper with (model_picker), when the hub's AI is set up."""
    from .dailypaper import order_system, pick_system, summary_system, MAX_NOTES, MAX_SUMMARY_NOTES
    return ('<h3 style="margin-top:22px">The AI editor</h3><p class="note">%s <a href="%s/ai/settings#ai-paper">AI settings</a></p>%s'
            '<p><label class="switch"><input type="checkbox" name="ai_good" value="1"%s> <b>Good news near the front</b></label> '
            '<span class="note">when the AI editor orders everyone\'s paper (with each Kindle\'s own order, its Story order decides)</span></p>'
            '<label class="f" for="dp-notes">Notes for the editor</label>'
            '<textarea id="dp-notes" name="editor_notes" rows="3" maxlength="%d" class="wide" placeholder="Lead with Richmond news. Keep sports near the end.">%s</textarea>'
            '<p class="note">Added to what it\'s asked when it picks the stories and when it puts a paper in order. Putting it in order keeps every story: '
            'to drop some, let it pick the stories ("nothing about celebrities") or use Leave out above.</p>'
            '<div class="pair"><span><label class="f" for="dp-len">Summaries</label><select id="dp-len" name="summary_length">%s</select></span>'
            '<span><label class="f" for="dp-style">Written in</label><select id="dp-style" name="summary_style">%s</select></span></div>'
            '<label class="f" for="dp-snotes">Notes for the summaries</label>'
            '<textarea id="dp-snotes" name="summary_notes" rows="2" maxlength="%d" class="wide" placeholder="Explain any jargon. Spell out abbreviations.">%s</textarea>'
            '<p class="note">For the AI edition. A story\'s summary is written once for the household, the same way for everyone, and kept four days; '
            'after a change here, new ones are written.</p>'
            '<details><summary>What the AI is asked</summary>'
            '<p class="note">To pick the stories (with each one\'s section, outlet, headline and how it begins; N: what the numbers above give that day):</p><pre>%s</pre>'
            '<p class="note">To put a paper in order (with each story\'s section, headline and how it begins):</p>'
            '<pre>%s</pre><p class="note">For each summary (with the story\'s headline and text):</p><pre>%s</pre></details>'
            % (escape(ai_line), escape(config.prefix), picker, " checked" if s["ai_good"] else "", MAX_NOTES, escape(s["editor_notes"]),
               _options(PAPER_LENGTHS, s["summary_length"]), _options(PAPER_STYLES, s["summary_style"]), MAX_SUMMARY_NOTES, escape(s["summary_notes"]),
               escape(pick_system(s["per_feed"], s["per_section"], "N", "a third of N (5 at least)", s["editor_notes"])),
               escape(order_system(s["ai_good"], True, s["editor_notes"])), escape(summary_system(s["summary_length"], s["summary_style"], s["summary_notes"]))))


def paper_sources_part(s, rows):
    """Customization → Daily paper → Sources: GZreader's own feeds by section, each on or off in everyone's paper made
    here; then the household's own feeds (`rows`, their form's rows), each on or off. (`switches`: this form has them.)"""
    boxes, topic_now = [], None
    for feed_id, topic, name, site_, _off in paper.DEFAULT_FEEDS:
        if topic != topic_now:
            boxes.append('<div class="topic">%s</div>' % escape(topic))
            topic_now = topic
        boxes.append('<label class="tick"><input type="checkbox" name="src_%s" value="1"%s> %s <small>%s</small></label>'
                     % (feed_id, " checked" if s["sources"].get(feed_id) else "", escape(name), escape(site_)))
    return ('<input type="hidden" name="switches" value="1"><h3 style="margin-top:22px">Sources</h3>'
            '<p class="note">GZreader\'s own feeds in everyone\'s paper made here, by section. A Kindle\'s own ticks count only for a paper it makes itself.</p>'
            '<div class="ticks">%s</div>'
            '<h3 style="margin-top:22px">The household\'s own feeds</h3><p class="note">In everyone\'s paper when ticked (local news, say), under their section: '
            'a new section\'s name makes a new section. Empty a row to take it out.</p>%s' % ("".join(boxes), rows))


def paper_ai_sections_part(s, ai_on):
    """Customization → Daily paper → Sections the AI writes: a row each (on or off, a name, what to write), and empty
    ones to add, MAX_AI_SECTIONS in all."""
    from .dailypaper import MAX_AI_SECTIONS, MAX_AI_PROMPT
    # (the empty rows' examples: ones not taken yet)
    used = {a["name"].casefold() for a in s["ai_sections"]}
    examples = [e for e in PAPER_AI_EXAMPLES if e[0].casefold() not in used] + [("", "")] * 2
    rows = [dict(a, hint=("", "")) for a in s["ai_sections"]] + \
        [{"name": "", "prompt": "", "on": True, "hint": examples[k]} for k in range(min(2, MAX_AI_SECTIONS - len(s["ai_sections"])))]
    html_rows = "".join(
        '<div class="airow"><label class="on" title="In everyone\'s paper"><input type="checkbox" name="a_on_%d" value="1"%s aria-label="In everyone\'s paper"></label>'
        '<input type="text" name="a_name_%d" value="%s" maxlength="40" placeholder="%s" aria-label="The section\'s name">'
        '<textarea name="a_prompt_%d" rows="2" maxlength="%d" placeholder="%s" aria-label="What the AI writes">%s</textarea></div>'
        % (i, " checked" if a.get("on", True) else "", i, escape(a["name"]), escape(a["hint"][0] or "A name"), i, MAX_AI_PROMPT,
           escape(a["hint"][1] or "What to write, every day"), escape(a["prompt"])) for i, a in enumerate(rows))
    need = "" if ai_on else ' <b>It needs the hub\'s AI for the paper (AI → Settings): nothing is written while that\'s off.</b>'
    return ('<h3 style="margin-top:22px">Sections the AI writes</h3><p class="note">A section of its own, written by the hub\'s AI once a day for the '
            'household and printed at the back of everyone\'s paper (each person can turn it off on their page). Give it a name and say what '
            'to write: a horoscope, a joke for the day, a word to learn. Empty a row to take it out.%s</p>%s' % (need, html_rows))


# (examples for an empty row of Sections the AI writes: a name and what to write)
PAPER_AI_EXAMPLES = [("Horoscope", "Today's horoscope for each of the twelve signs: two or three warm, light sentences each."),
                     ("Joke of the day", "One gentle joke the whole household can enjoy."),
                     ("A word to learn", "One useful word: what it means, and a sentence that uses it."),
                     ("Riddle", "A riddle for the day, with its answer at the end.")]


def paper_written_part(config, csrf, s, written, day_text, ai_on=True):
    """Customization → Daily paper: each AI section as written for today (`written`: [ (n, section, pieces or None) ]),
    with Write it now (while the hub's AI is on for the paper)."""
    if not written:
        return ""
    rows = []
    for n, sec, pieces in written:
        read = ('<details><summary>Read it</summary>%s</details>' % "".join('<h4>%s</h4><p class="note">%s</p>' % (escape(p["title"]), escape(p["text"]))
                                                                         for p in pieces)) if pieces else ""
        state = ("written for " + escape(day_text)) if pieces else "not written yet: the first paper of the day writes it" if ai_on else \
            "not written: the hub's AI for the paper is off"
        button = ('<form method="post" action="%s/dailypaper/ai-write" class="inline">%s<input type="hidden" name="n" value="%d">'
                  '<button class="plain">%s</button></form>' % (escape(config.prefix), hidden(csrf), n, "Write it again now" if pieces else "Write it now")) if ai_on else ""
        rows.append('<div class="written"><b>%s</b> <span class="note">%s</span>%s%s</div>'
                    % (escape(sec["name"]), "off" if not sec["on"] else state, button, read))
    return '<div class="card dp"><h3>Today\'s AI sections</h3>%s</div>' % "".join(rows)


def dailypaper_page(config, user, csrf, s, ai_paper, readers, notice=None, error=None, written=None, day_text="", models=None):
    """Customization → Daily paper (managers): the paper the hub makes for every Kindle, for the whole household."""
    flash = ('<p class="flash ok" role="status">%s</p>' % escape(notice) if notice else "") + ('<p class="flash err" role="alert">%s</p>' % escape(error) if error else "")
    pre = escape(config.prefix)
    hours = "".join('<option value="%d"%s>%02d:00</option>' % (h, " selected" if h == s["hour"] else "", h) for h in range(24))
    feeds = "".join('<div class="feedrow"><label class="on" title="In everyone\'s paper"><input type="checkbox" name="f_on_%d" value="1"%s '
                    'aria-label="In everyone\'s paper"></label><input type="text" name="f_name_%d" value="%s" placeholder="Name" aria-label="Name">'
                    '<input type="text" name="f_topic_%d" value="%s" placeholder="Section" aria-label="Section">'
                    '<input type="text" name="f_url_%d" value="%s" placeholder="https://… (the feed\'s address)" aria-label="Address"></div>'
                    % (i, " checked" if f.get("on", True) else "", i, escape(f.get("name") or ""), i, escape(f.get("topic") or ""), i, escape(f["url"]))
                    for i, f in enumerate(s["feeds"] + [{"url": "", "name": "", "topic": ""}] * 2))
    ai = ("On: the hub writes the AI edition's summaries and puts papers in order (%s)." % ai_paper["model"]) if ai_paper and ai_paper["on"] else \
        ("Off: nothing below is asked of it until it's on." if ai_paper else "The hub's AI isn't set up: each Kindle asks its own AI key, without these settings.")
    # (the model it writes the paper with, as on AI → Settings: `models` = {listed, priced, chosen, hub})
    picker = ('<input type="hidden" name="paper_model_form" value="1"><div class="dp-model">%s</div>' % model_picker(
        "dp-paper-model", "paper_model", "Model for the paper", models["listed"], models["priced"], models["chosen"],
        same="The hub's model%s" % (" (%s)" % models["hub"] if models["hub"] else ""))) if ai_paper and models else ""
    body = ('%s<h1 style="margin-bottom:6px">Daily paper</h1><p class="note">The paper each Kindle reads is made on the hub from that person\'s feeds, '
            'with the household\'s below. Each feed, story and picture is fetched once for everyone.</p>'
            '<div class="card dp"><form method="post" action="%s/dailypaper/settings">%s'
            '<p><label class="switch"><input type="checkbox" name="on" value="1"%s> <b>Make the paper on the hub</b></label><br>'
            '<span class="note">Off: each Kindle makes its own. The hub deletes readable copies of personal feed lists; encrypted sync keeps working.</span></p>'
            '<p><label class="switch"><input type="checkbox" name="ahead" value="1"%s> <b>Make it ahead each morning</b></label> from '
            '<select name="hour" aria-label="Hour">%s</select> <span class="note">(each reader\'s own time; for those who read one in the last week: %d now)</span></p>'
            '<p><label class="switch"><input type="checkbox" name="full" value="1"%s> <b>Whole stories</b></label> '
            '<span class="note">a story the feed only begins: its own page fetched</span></p>'
            '<p class="nums"><span><input type="text" inputmode="numeric" name="per_feed" value="%d" size="3" aria-label="Stories from each feed"> stories from each feed</span>'
            '<span><input type="text" inputmode="numeric" name="per_section" value="%d" size="3" aria-label="Stories in each section"> stories in each section</span></p>'
            '%s%s%s%s'
            '<p><button>%sSave</button> <a class="button plain" href="%s/dailypaper/preview">Preview the household\'s paper</a></p></form></div>'
            % (flash, pre, hidden(csrf), " checked" if s["on"] else "", " checked" if s["ahead"] else "", hours, readers, " checked" if s["full"] else "",
               s["per_feed"], s["per_section"], paper_sources_part(s, feeds), paper_ai_sections_part(s, bool(ai_paper and ai_paper["on"])),
               paper_order_part(s), paper_ai_part(config, s, ai, picker), icon("check", 18, 2.2), pre)) + \
        paper_written_part(config, csrf, s, written, day_text, bool(ai_paper and ai_paper["on"]))
    style = ".nums { display: flex; flex-wrap: wrap; gap: 10px 28px; } .nums input { width: 4em; text-align: center; }" \
            " .feedrow { display: grid; grid-template-columns: auto minmax(0, 1fr) minmax(0, 1fr) minmax(0, 2.4fr); align-items: center; gap: 8px; margin: 0 0 8px; }" \
            " .feedrow input[type=text] { width: 100%; } .feedrow .on input { width: 20px; height: 20px; margin: 0 4px; accent-color: var(--good); }" \
            " @media (max-width: 640px) { .feedrow { grid-template-columns: auto minmax(0, 1fr); padding-bottom: 8px; border-bottom: 1px dashed var(--edge); }" \
            " .feedrow input[name^=f_topic], .feedrow input[name^=f_url] { grid-column: 1 / -1; } }" \
            " .airow { display: grid; grid-template-columns: auto minmax(0, 1fr); gap: 6px 8px; margin: 0 0 12px; } .airow input[type=text], .airow textarea { width: 100%; box-sizing: border-box; }" \
            " .airow textarea { grid-column: 2; font-family: inherit; font-size: 15px; } .airow .on input { width: 20px; height: 20px; margin: 0 4px; accent-color: var(--good); }" \
            " .written { margin: 0 0 14px; } .written form.inline { display: inline; margin-left: 8px; } .written h4 { margin: 10px 0 2px; }" \
            " .dp-model { display: grid; gap: 6px; max-width: 560px; margin: 4px 0 12px; } .dp-model select, .dp-model input { width: 100%; box-sizing: border-box; }" + DAILYPAPER_STYLE
    return page(config, "Daily paper", "<style>%s%s</style>" % (NOTES_STYLE, style) + custom_tabs(config, "dailypaper") + body, user, csrf, tab="dailypaper")


MANAGERS_ONLY = ("dailypaper",)  # (Customization's sub-tabs a member hasn't: the household's paper)


def custom_tabs(config, on, user=None):
    items = CUSTOMIZATION if user is None or user["is_admin"] else tuple(one for one in CUSTOMIZATION if one[0] not in MANAGERS_ONLY)
    return subtabs(config, on, "Customization", items)


def games_tabs(config, on):
    """The Games tab's own tabs: Play (in the browser) and the hub's rooms and scores."""
    return subtabs(config, on, "Games", (("play", "Play", "/play"), ("games", "Rooms and scores", "/games")))


# ---------------------------------------------------------------- sleep and wallpaper (gzhub/sleepwall.py, static/sleepwall.js)
ICONS["sleep"] = "M21 12.8A9 9 0 1 1 11.2 3a7 7 0 0 0 9.8 9.8z"
ACTIVITY_MARKS_MORE = {"wallpaper": ("Wallpaper", "")}  # (put with ACTIVITY_MARKS below)

SLEEPWALL_STYLE = """
.sw { max-width: 920px; }
.sw .card { padding: 18px 22px 22px; margin: 0 0 18px; }
.sw h2 { margin: 0 0 4px; }
.sw .lead { color: var(--soft); margin: 0 0 14px; }
.sw .homegrid { display: grid; grid-template-columns: 190px minmax(0, 1fr); gap: 22px; align-items: start; }
.sw .frame { width: 180px; aspect-ratio: 1072 / 1448; border: 2px solid var(--ink); border-radius: 12px; background: #fff; position: relative; overflow: hidden;
  box-shadow: 5px 6px 0 rgba(0,0,0,.18); }
.sw .frame img { position: absolute; inset: 0; width: 100%; height: 100%; object-fit: cover; }
.sw .frame .shelf { position: absolute; left: 12px; right: 12px; height: 7px; background: rgba(60,40,20,.55); border-radius: 3px; }
.sw .frame .word { position: absolute; inset: 0; display: grid; place-items: center; text-align: center; padding: 14px; color: #777; font-size: 14px; }
.sw .choices { display: flex; flex-wrap: wrap; gap: 8px 18px; margin: 0 0 12px; }
.sw .choices label, .sw .row label { display: inline-flex; gap: 7px; align-items: center; cursor: pointer; margin: 0; font-size: 16px; letter-spacing: 0;
  text-transform: none; color: var(--ink); }
.sw .choices input, .sw .row input[type=checkbox] { width: 18px; height: 18px; margin: 0; accent-color: var(--terra); }
.sw .packname { font-weight: 700; margin: 12px 0 6px; display: flex; gap: 10px; align-items: baseline; }
.sw .packname small { font-weight: 400; color: var(--soft); }
.sw .pics { display: grid; grid-template-columns: repeat(auto-fill, minmax(86px, 1fr)); gap: 10px; }
.sw .pic { appearance: none; border: 2px solid var(--rule); border-radius: 10px; background: #fff; padding: 0; cursor: pointer; overflow: hidden;
  aspect-ratio: 1 / 1; position: relative; min-height: 0; box-shadow: none; }
.sw .pic img { width: 100%; height: 100%; object-fit: cover; display: block; }
.sw .pic.on { border-color: var(--terra); box-shadow: 0 0 0 3px var(--terra); }
.sw .pic.add { display: grid; place-items: center; color: var(--soft); font-size: 13px; border-style: dashed; padding: 6px; text-align: center; }
.sw .row { display: flex; flex-wrap: wrap; gap: 10px 22px; align-items: center; margin: 14px 0 0; }
.sw .row input[type=range] { width: 200px; }
.sw .modes { display: grid; grid-template-columns: repeat(auto-fill, minmax(190px, 1fr)); gap: 10px; }
.sw .mode { appearance: none; text-align: left; border: 2px solid var(--rule); border-radius: 12px; background: var(--paper, #fff); color: var(--ink);
  padding: 10px 12px; cursor: pointer; font: 600 15px var(--serif); min-height: 0; box-shadow: none; display: flex; flex-direction: column;
  align-items: flex-start; justify-content: center; gap: 3px; }
.sw .mode small { color: var(--soft); font-size: 12.5px; font-weight: 400; }
.sw .mode.on { border-color: var(--terra); box-shadow: 0 0 0 3px var(--terra); }
.sw .say { min-height: 1.4em; color: var(--soft); }
.sw .say.bad { color: #9b2c1f; }
@media (max-width: 640px) { .sw .homegrid { grid-template-columns: 1fr; } .sw .frame { width: 150px; } }
"""


def sleepwall_page(config, user, csrf, person, people):
    """Customization → Sleep and wallpaper: `person`'s Home background and sleep screen, the same on all their Kindles
    (gzhub/sleepwall.py). A manager can choose whose (`people`). Its script (static/sleepwall.js) fills it in."""
    pre = escape(config.prefix)
    whose = ""
    if user["is_admin"] and len(people) > 1:
        options = "".join('<option value="%d"%s>%s</option>' % (one["id"], " selected" if one["id"] == person["id"] else "",
                                                                 escape("You" if one["id"] == user["id"] else person_name(one)))
                          for one in people)
        whose = ('<form method="get" action="%s/sleep-and-wallpaper" class="tools"><label>Whose <select name="person" aria-label="Whose">%s</select></label>'
                 '<button class="plain">Show</button></form>' % (pre, options))
    mine = person["id"] == user["id"]
    note = ("How %s Kindles look between books: the picture behind Home and the tabs, and the sleep screen. Set here, they're the same on every Kindle "
            "of %s, from each one's next check-in; a change made on a Kindle shows here after its check-in."
            % (("your", "yours") if mine else (escape(person_name(person)) + "'s", escape(person_name(person)) + "'s")))
    body = ('<style>%s%s</style><div class="userhead"><h1>Customization</h1></div>%s%s<p class="note">%s</p>'
            '<div id="sleepwall" class="sw" data-prefix="%s" data-csrf="%s" data-person="%d" data-mine="%s" data-name="%s">'
            '<p class="note">This page needs JavaScript.</p></div><script src="%s/static/sleepwall.js"></script>'
            % (NOTES_STYLE, SLEEPWALL_STYLE, custom_tabs(config, "sleep", user), whose, note, pre, escape(csrf or ""), person["id"], "1" if mine else "",
               escape(person_name(person)), pre))
    return page(config, "Sleep and wallpaper", body, user, csrf, "sleep")


NOTES_STYLE = """
.subtabs { display: flex; gap: 8px; margin: -6px 0 14px; flex-wrap: wrap; }
.subtab { display: inline-flex; align-items: center; gap: 7px; padding: 7px 16px; border-radius: 999px; border: 1.5px solid var(--rule); color: var(--soft);
  text-decoration: none; font-weight: 600; font-size: 15px; }
.subtab:hover { color: var(--ink); border-color: var(--soft); }
.subtab.on { background: var(--terra); border-color: var(--terra); color: #fffaf0; }
"""


def pictures_page(config, user, csrf, kind):
    """The Papers page: packs of pages as the Stickers page shows packs of stickers (a manager's every pack, a member's own).
    Its script (static/pictures.js) fills it in."""
    words = PICTURES_WORDS[kind]
    manager = bool(user["is_admin"])
    head = '<div class="userhead"><h1>Customization</h1></div>%s' % custom_tabs(config, kind, user)
    note = (words["note"] + " " + OWNERS_NOTE) if manager else MEMBER_NOTES[kind]
    body = ('<style>%s%s%s</style>%s'
            '<p class="note">%s</p>'
            '<div id="pictures" class="stk pages" data-prefix="%s" data-csrf="%s" data-kind="%s" data-title="%s" data-noun="%s" data-nouns="%s" data-fit="%s" data-format="%s"'
            ' data-manager="%s">'
            '<p class="note">This page needs JavaScript.</p></div>'
            '<script src="%s/static/inline.js"></script><script src="%s/static/subpacks.js"></script><script src="%s/static/packfile.js"></script><script src="%s/static/pictures.js"></script>'
            % (STICKERS_STYLE, PICTURES_STYLE, NOTES_STYLE, head, escape(note), escape(config.prefix), escape(csrf or ""), escape(kind),
               escape(words["title"]), escape(words["noun"]), escape(words["nouns"]), escape(words["fit"]), escape(words["format"]), "1" if manager else "",
               escape(config.prefix), escape(config.prefix), escape(config.prefix), escape(config.prefix)))
    return page(config, words["title"], body, user, csrf, kind)


def stickers_page(config, user, csrf):
    """The Stickers page: the Kindle's own sticker window, to edit (a manager's every pack, a member's own). Its script
    (static/stickers.js) fills it in."""
    manager = bool(user["is_admin"])
    note = ("The sticker packs Kindles joined to this hub can download (their Stickers window, + Packs). A Kindle keeps the packs it downloaded as they are "
            "here, from its next check-in. " + OWNERS_NOTE) if manager else MEMBER_NOTES["stickers"]
    body = ('<style>%s%s</style><div class="userhead"><h1>Customization</h1></div>%s'
            '<p class="note">%s</p>'
            '<div id="stickers" class="stk" data-prefix="%s" data-csrf="%s" data-manager="%s"><p class="note">This page needs JavaScript.</p></div>'
            '<script src="%s/static/inline.js"></script><script src="%s/static/subpacks.js"></script><script src="%s/static/packfile.js"></script><script src="%s/static/stickers.js"></script>'
            % (STICKERS_STYLE, NOTES_STYLE, custom_tabs(config, "stickers", user), escape(note), escape(config.prefix), escape(csrf or ""), "1" if manager else "",
               escape(config.prefix), escape(config.prefix), escape(config.prefix), escape(config.prefix)))
    return page(config, "Stickers", body, user, csrf, "stickers")
def game_page(config, user, csrf, game, events, names, may_change, notice=None, error=None):
    """One game: who plays and how it stands, its board (boards.py: what its events say it looks like), a few facts,
    what happened in it (the newest 200), and (its maker or a manager) its room and settings."""
    from . import boards
    me = user["id"]
    status, cls = game_status(game, me)
    setup = game.get("setup") or {}
    timeline = "".join('<li><span>%s</span><time title="%s">%s</time></li>' % (escape(event_words(e, names, game["kind"])), escape(stamp(e["at"])), escape(ago(e["at"])))
                       for e in reversed(events[-200:]))
    board = boards.board_html(game, events, names)
    board = ('<div class="card pad" id="board"><h2>%s</h2>%s</div>' % ("How it ended" if game["state"] == "over" else "How it stands", board)) if board else ""
    rows = []
    for label, value, when in boards.facts(game, events, names):
        if when:
            value = '<time title="%s">%s</time>' % (escape(stamp(when)), escape(ago(when)))
        else:
            value = escape(value or "")
        rows.append("<dt>%s</dt><dd>%s</dd>" % (escape(label), value))
    details = '<div class="card pad" id="details"><h2>Details</h2><dl class="facts">%s</dl></div>' % "".join(rows)
    controls = ""
    if may_change and game["state"] != "over":
        base = "%s/games/%d" % (config.prefix, game["id"])
        lobby = ('<form method="post" action="%s/%s">%s<button class="plain">%s</button></form>'
                 % (escape(base), "shut" if game["open"] else "open", hidden(csrf), "Close the room to new players" if game["open"] else "Open the room to anyone"))
        fields = []
        if setup.get("every"):
            fields.append('<label for="ev">Seconds between balls (3 to 120)</label><input id="ev" type="text" name="every" inputmode="numeric" value="%s">' % escape(str(setup["every"])))
        if game["turn"] is not None or setup.get("pace"):
            fields.append('<label for="pa">Turn limit in days (1 to 14; "none" for none)</label><input id="pa" type="text" name="pace" value="%s">'
                          % escape(str(setup.get("pace") or "none")))
        fields.append('<label for="se">Seats (at least those taken, at most 12)</label><input id="se" type="text" name="seats" inputmode="numeric" value="%s">'
                      % escape(str(game.get("seats") or "")))
        controls = ('<div class="card pad" id="room"><h2>Room and settings</h2><div class="tools">%s</div>'
                    '<form method="post" action="%s/settings">%s%s<p><button>Save the settings</button></p></form>'
                    '<form method="post" action="%s/close" class="tools">%s<button class="danger">Close the game</button>'
                    '<span class="note">It\'s over for everyone, with nobody winning.</span></form></div>'
                    % (lobby, escape(base), hidden(csrf), "".join(fields), escape(base), hidden(csrf)))
    flash = ('<p class="flash ok" role="status">%s</p>' % escape(notice) if notice else "") + ('<p class="flash err" role="alert">%s</p>' % escape(error) if error else "")
    body = ('%s<div class="userhead"><a href="%s/games" class="iconbtn" aria-label="Back to games">%s</a><h1 style="display:flex;align-items:center;gap:10px">%s%s</h1>'
            '<span class="state %s">%s</span></div><div class="gamesplit"><div class="gamesmain">%s%s%s%s</div>'
            '<aside class="card pad feed"><h2>What happened</h2>%s</aside></div>'
            % (flash, escape(config.prefix), icon("back", 20, 2), game_icon(game["kind"], 30), escape(game_name(game["kind"])), cls, escape(status),
               game_card(config, game, names, me).replace('<a class="card game"', '<div class="card game big"').replace("</a>", "</div>"), board, details, controls,
               ('<ul class="feed">%s</ul>' % timeline) if timeline else '<p class="note">Nothing yet.</p>'))
    return page(config, game_name(game["kind"]), body, user, csrf, "games")


# The activity log's kinds, as the page marks them: (what the mark says, its class: warn marks what's worth a look)
ACTIVITY_MARKS = {
    "signin": ("Sign-in", ""), "signout": ("Sign-in", ""), "signin_failed": ("Failed sign-in", "warn"), "signin_held": ("Held back", "warn"),
    "oidc_link": ("Sign-in", ""), "setup": ("Hub", ""), "password": ("Password", "warn"),
    "person_added": ("People", ""), "person_renamed": ("People", ""), "person_removed": ("People", "warn"), "role": ("People", "warn"),
    "device_code": ("Kindles", ""), "device_joined": ("Kindles", "warn"), "device_left": ("Kindles", ""), "enrol_failed": ("Kindles", "warn"),
    "device_renamed": ("Kindles", ""), "device_moved": ("Kindles", ""), "device_removed": ("Kindles", ""), "device_auto_update": ("Kindles", ""),
    "game_open": ("Games", ""), "game_shut": ("Games", ""), "game_settings": ("Games", ""), "game_close": ("Games", "warn"), "game_leave": ("Games", ""), "games_settings": ("Games", ""),
    "hub_backup": ("Hub", ""), "hub_backup_downloaded": ("Hub", "warn"),
    "packs_exported": ("Packs", ""), "packs_imported": ("Packs", ""),
    "backup_made": ("Backups", ""), "backup_taken": ("Backups", "warn"), "backup_deleted": ("Backups", ""), "backup_every": ("Backups", ""),
    "action_asked": ("Kindles", ""), "action_cancelled": ("Kindles", ""), "action_done": ("Kindles", ""), "action_failed": ("Kindles", "warn"),
    "vault_started": ("Vault", ""), "person_key": ("Vault", ""), "key_handed": ("Vault", "warn"), "person_rekey": ("Vault", "warn"),
    "signin_saved": ("Vault", ""), "signin_removed": ("Vault", ""), "paper": ("Paper", ""), "paper_feeds": ("Paper", ""),
}


def activity_page(config, user, csrf, rows, more, names, person, manager):
    """The activity log, newest first: when, what kind, what happened (and from which address, for a manager)."""
    choose = ""
    if manager:
        options = '<option value="">Everyone</option>' + "".join('<option value="%d"%s>%s</option>' % (pid, " selected" if pid == person else "", escape(name))
                                                                 for pid, name in sorted(names.items(), key=lambda kv: kv[1].lower()))
        choose = ('<form method="get" action="%s/activity" class="tools"><select name="person" aria-label="Whose">%s</select><button class="plain">Show</button></form>'
                  % (escape(config.prefix), options))
    lines = []
    for row in rows:
        mark, cls = ACTIVITY_MARKS.get(row["kind"]) or ACTIVITY_MARKS_MORE.get(row["kind"], ("Hub", ""))
        lines.append('<tr data-kind="%s"><td class="when"><time datetime="%s" title="%s">%s</time></td><td><span class="mark %s">%s</span></td><td>%s</td>%s</tr>'
                     % (escape(row["kind"]), time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(row["at"])), escape(stamp(row["at"])), escape(ago(row["at"])),
                        cls, escape(mark), escape(row["text"]), ('<td class="note">%s</td>' % escape(row["origin"])) if manager else ""))
    older = ""
    if more and rows:
        older = '<p><a class="button plain" href="%s/activity?%sbefore=%d">Older</a></p>' % (
            escape(config.prefix), ("person=%d&amp;" % person) if manager and person is not None else "", rows[-1]["id"])
    body = ('<div class="userhead"><h1>Activity</h1>%s</div>'
            '<div class="card pad log">%s</div>%s'
            '<p class="note">%s Kept for %d days.</p>'
            % (choose, ('<table>%s</table>' % "".join(lines)) if lines else '<p class="note">Nothing yet.</p>', older,
               "Sign-ins, Kindles joining and leaving, keys handed over and sign-ins changed, for everyone in the household."
               if manager else "What was done on the hub by you, or to your account and Kindles.", getattr(config, "activity_days", 365)))
    return page(config, "Activity", body, user, csrf, "activity")


def link_oidc(config, user, csrf, address):
    """The step between pressing Link and the provider: a link to follow (see the server's note on why not a redirect)."""
    body = ('<h2>Link %s</h2><div class="card"><p>Sign in at %s once, and it will open this account (%s) from then on.</p>'
            '<p><a class="button" id="link-go" href="%s" rel="noreferrer">Continue to %s</a> '
            '<a class="button plain" href="%s/">Cancel</a></p></div>'
            % (escape(config.oidc_name), escape(config.oidc_name), escape(user["username"]), escape(address), escape(config.oidc_name), escape(config.prefix)))
    return page(config, "Link single sign-on", body, user, csrf)


def added(config, user, csrf, code, minutes, for_person=None):
    address = config.base_url or "this hub's address"
    body = (
        "<h2>Add a device</h2><div class=\"card\"><p>On the Kindle: Settings → Accounts and services → Device hub "
        "(or the setup page's Hub tab), then enter</p>"
        "<p>Hub address<br><code>%s</code></p><p>Code</p><div class=\"code\">%s</div>"
        "<p class=\"note\">The code works once, for %d minutes. The device joins as %s.</p></div>"
        '<p><a class="button plain" href="%s/">Back</a></p>'
        % (escape(address), escape(code), minutes, (escape(for_person) + "'s") if for_person else "yours", escape(config.prefix)))
    return page(config, "Add a device", body, user, csrf)


def message(config, title, text, user=None, csrf=None):
    body = "<h2>%s</h2><p>%s</p><p><a class=\"button plain\" href=\"%s/\">Back</a></p>" % (escape(title), escape(text), escape(config.prefix))
    return page(config, title, body, user, csrf)
