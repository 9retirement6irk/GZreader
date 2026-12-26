// Shared artwork for Last Card and Property Sets. Match gzreader_cardart.lua.
// Only these fixed paths become geometry. Theme text is always a text node.
(function () {
  "use strict";
  // Paths in a 60-unit square (buildings use the top 36 units). Body, accent and lines.
  const plates = {
    Home: ["M7 32V16L20 4H40L53 16V32Z", "M3 17L19 3H40L56 17H30L19 8 8 17ZM15 32V20H22V32ZM42 4V1H47V9Z", "M2 33H58M30 17V33M35 21H40V27H35ZM44 21H49V27H44ZM20 12V16"],
    Shop: ["M7 32V11H53V32ZM9 4H51V11H9Z", "M8 9H52L56 16Q51 23 46 16Q41 23 36 16Q30 23 24 16Q19 23 14 16Q9 23 4 16ZM37 22H47V32H37Z", "M2 33H58M13 22H31V28H13ZM14 16L17 9M24 16L25 9M36 16L35 9M46 16L43 9M21 22V28"],
    Park: ["M6 22H29V27H6ZM6 16H29V20H6Z", "M39 25C27 26 27 15 33 12C32 0 49-2 50 11C60 14 55 27 45 25Z", "M2 33H58M10 27V33M25 27V33M42 32V11M36 16L42 22 50 15M5 27H30"],
    Rent: ["M2 18L46 7 58 37 14 50ZM4 26L51 16 57 46 10 55Z", "M5 19H55V49H5ZM17 34A13 13 0 1 0 43 34A13 13 0 1 0 17 34", "M30 24V44M36 29C25 23 21 33 30 34S35 45 24 39M10 34H14M46 34H50"],
    Bid: ["M7 47L31 23 37 29 13 53Q6 54 7 47ZM20 18L33 5 53 25 40 38Z", "M17 20L35 2 39 6 21 24ZM35 38L53 20 57 24 39 42ZM26 49H53L57 54H22Z", "M22 55H57M30 46H50M27 19L43 35M33 13L49 29M7 15L13 21M5 27H11M47 9L52 4"],
    Reef: ["M25 51L26 38Q9 37 9 27L3 18 8 16 14 23 14 9 20 9 20 27 26 30 27 4H33L34 21 40 17 43 8 49 10 46 20 34 29 34 38 46 34 50 23 56 25 51 40 34 46 35 51Z","M9 55Q30 42 51 55Z","M30 10V42M17 29L23 33M39 41L47 38"],
    Wave: ["M3 45Q14 44 21 23C30-2 54 5 57 25Q43 15 38 29Q36 43 57 43L50 50H10Z","M18 36Q32 1 52 19Q37 13 30 34Q27 41 16 44Z","M5 54Q13 49 21 54T37 54T53 54M5 36L10 32M12 19L16 15M41 33Q45 38 53 35"],
    Shell: ["M23 51L5 28Q0 16 13 16Q14 8 23 10Q30 1 37 10Q46 8 47 16Q60 16 55 28L37 51Z","M20 53L23 46H37L40 53Z","M30 9V45M23 11L27 45M37 11L33 45M13 16L24 44M47 16L36 44M8 24L21 41M52 24L39 41"],
    Sail: ["M27 5L5 38H27ZM34 15Q46 23 53 38H34Z","M3 42H57L48 50H12ZM31 4L45 8 31 13Z","M31 4V42M12 34L23 17M39 24L46 34M7 55Q13 51 19 55T31 55T43 55T55 55"],
    Moon: ["M39 6A25 25 0 1 0 54 41A21 21 0 0 1 39 6Z","M40 13L43 21 52 24 43 27 40 35 37 27 28 24 37 21Z","M18 15Q1 39 29 50M50 10V16M47 13H53"],
    Sun: ["M30 3L36 14 49 10 46 23 58 30 46 37 49 50 36 46 30 57 24 46 11 50 14 37 2 30 14 23 11 10 24 14Z","M17 30A13 13 0 1 0 43 30A13 13 0 1 0 17 30","M22 30Q22 23 30 22M31 38Q38 37 38 30"],
    Star: ["M30 4L37 21 56 23 42 35 46 54 30 44 14 54 18 35 4 23 23 21Z","M30 4V31L37 21ZM4 23L30 31 18 35ZM46 54L30 31 30 44Z","M14 54L30 31 56 23"],
    Comet: ["M6 10L42 21A18 18 0 1 1 20 42Z","M26 37A11 11 0 1 0 48 37A11 11 0 1 0 26 37","M3 22L12 35M20 6L42 15M31 35L34 32M19 23L24 27"],
    Leaf: ["M7 51Q1 8 54 6Q58 54 7 51Z","M7 51L47 13Q43 47 7 51Z","M4 56L47 13M16 42V28M26 33V19M26 33H43M16 42H31"],
    Flower: ["M30 14C45-8 59 14 43 23C69 24 56 51 40 40C47 62 13 62 20 40C4 51-9 24 17 23C1 14 15-8 30 14Z","M19 30A11 11 0 1 0 41 30A11 11 0 1 0 19 30","M30 14V19M43 23L40 26M40 40L37 37M20 40L23 37M17 23L20 26M26 30H34M30 26V34"],
    Fox: ["M5 6L22 15H38L55 6 51 35 30 54 9 35Z","M10 29L22 32 30 44 38 32 50 29 30 54Z","M11 14L17 20M49 14L43 20M18 26L23 28M42 26L37 28M27 47H33"],
    Owl: ["M9 5L30 13 51 5 48 21Q59 52 30 54Q1 52 12 21Z","M30 24C26 8 4 17 13 30Q19 40 30 30Q41 40 47 30C56 17 34 8 30 24Z","M18 25H23M37 25H42M27 33L30 38 33 33M19 40L23 43 26 40M34 40L37 43 41 40M26 46L30 49 34 46"],
    Hare: ["M21 26Q5-1 20 4Q27 9 29 24H32Q34 1 45 4Q52 10 40 26Q62 52 30 55Q-2 52 21 26Z","M22 46Q23 37 30 41Q37 37 38 46Q30 59 22 46Z","M18 10L24 22M43 10L37 22M19 34H23M37 34H41M27 42H33M30 42V47"],
    Bear: ["M12 22C-7 12 16-5 21 13H39C44-5 67 12 48 22Q63 54 30 54Q-3 54 12 22Z","M17 41Q30 18 43 41Q43 52 30 52Q17 52 17 41Z","M17 26H22M38 26H43M25 38H35L30 42ZM30 42V46M26 47H34"],
    Gem: ["M4 22L15 8H45L56 22 30 54Z","M19 22L30 8 41 22 30 54Z","M4 22H56M15 8L19 22M45 8L41 22"],
    Crown: ["M5 14L18 26 30 6 42 26 55 14 48 49H12Z","M11 39H49V49H11ZM30 21L36 29 30 36 24 29Z","M17 44H43M12 26L16 35M48 26L44 35"]
  };
  // Single-weight figures, not dependent on the device's typeface.
  const figures = [
    "M34 34L50 23V78M34 78H66",
    "M31 37C34 13 72 17 68 39C66 52 42 60 32 78H69",
    "M31 23H67L47 46C77 40 76 80 49 80Q34 80 28 68",
    "M57 80V22L27 62H72",
    "M68 23H35L32 49C58 32 80 54 64 73Q46 89 28 70",
    "M64 23Q31 18 31 60C31 86 68 87 68 61S34 38 31 60",
    "M28 23H71Q50 48 41 81M37 50H64"
  ];
  const aliases = { Rose: "Flower", Lily: "Flower", Fern: "Leaf", Ivy: "Leaf" };
  const emblems = ["Gem", "Crown", "Star", "Leaf", "Moon", "Sun", "Wave", "Sail"];
  const colors = ["#00665d", "#964027", "#244b87", "#793865"];
  const districts = ["#077b56", "#1662ae", "#c43340", "#83419b"];
  function draw(root, title, suit, suits, last, hand = {}) {
    const rank = last ? title.split(" ")[0] : title;
    const power = last ? title.slice(rank.length).trim() : "";
    const index = Math.max(0, suits.indexOf(suit));
    const action = !last && (title === "Bid" || title === "Rent");
    const ink = colors[index % 4];
    const gold = "#efb850", cream = "#fffbec", dark = "#171d29";
    const motif = Object.prototype.hasOwnProperty.call(aliases, suit) ? aliases[suit] : suit;
    const offset = Array.from(suits.join("")).length % emblems.length;
    const key = last ? motif : title;
    const art = Object.prototype.hasOwnProperty.call(plates, key) ? plates[key] : plates[emblems[(offset + index) % emblems.length]];
    function add(tag, attrs) {
      const node = document.createElementNS("http://www.w3.org/2000/svg", tag);
      Object.keys(attrs).forEach(k => node.setAttribute(k, attrs[k]));
      image.appendChild(node);
      return node;
    }
    function path(d, fill, stroke, width, transform) {
      add("path", {d, fill, stroke, "stroke-width": width, transform: transform || ""});
    }
    function text(x, y, size, word, color) {
      const node = add("text", {x, y, "font-size": size, fill: color});
      node.textContent = word;
      return node;
    }
    const image = document.createElementNS("http://www.w3.org/2000/svg", "svg");
    image.setAttribute("viewBox", "0 0 100 140");
    image.setAttribute("text-anchor", "middle");
    image.setAttribute("font-family", "Georgia, serif");
    image.setAttribute("font-weight", "bold");
    image.setAttribute("stroke-linejoin", "round");
    image.setAttribute("aria-hidden", "true");
    root.setAttribute("aria-label", title + " · " + suit);
    if (root.tagName !== "BUTTON") root.setAttribute("role", "img");
    root.appendChild(image);
    if (!last) {
      // Keep the two coin indices clear of the district stripe. A market
      // hand from an older room has no bank and therefore no indices.
      const black = "#14181e", white = "#fffefa";
      const band = action ? (title === "Rent" ? "#cf243a" : "#f4af21") : districts[index % 4];
      const value = hand.bank_value, banking = hand.banking;
      const caption = action ? "ACTION" : "PROPERTY";
      const district = suit.toUpperCase();
      const rent = title === "Rent";
      const effect = banking ? ["BANK", value + " COINS"] : !action ? ["1 POINT"] :
        rent ? [hand.rent ? "UP TO " + hand.rent : "COLLECT", "PER RIVAL"] : ["PAY 2", "OR BANK"];
      image.setAttribute("font-family", "Arial, sans-serif");
      root.setAttribute("aria-label", title + " · " + suit + " · " + effect.join(" ") +
        (value && !banking ? " · Bank for " + value + " coins" : ""));
      add("rect", {width: 100, height: 140, rx: 7, fill: white});
      add("rect", {x: 4, y: 4, width: 92, height: 132, rx: 4, fill: white, stroke: black, "stroke-width": 2});
      text(value ? 61 : 50, 21, action ? 14 : 11, caption, black);
      if (action) {
        path("M5 30H95V103H5Z", band, black, 1.8);
        // A tilted title and a white cutout distinguish actions even in greyscale.
        path("M5 40L95 30V58L5 68Z", white, black, 2);
        text(50, 57, 23, title.toUpperCase(), black).setAttribute("transform", "rotate(-6 50 49)");
        art.forEach((d,i) => path(d, [white, "#ffce45", "none"][i], black, 3, "translate(31 65) scale(.63)"));
      } else {
        path("M5 30H95V55H5Z", band, black, 1.8);
        text(50, 48, Math.min(18, 83 / Math.max(1, Array.from(district).length)), district, white);
        text(50, 73, 18, title.toUpperCase(), black);
        art.forEach((d,i) => path(d, [white, band, "none"][i], black, 2.6, banking ? "translate(25 75) scale(.82)" : "translate(20 75)"));
      }
      if (value) {
        for (const angle of [0, 180]) {
          const transform = "rotate(" + angle + " 50 70)";
          add("circle", {cx: 17, cy: 17, r: 10.5, fill: banking ? black : white, stroke: black, "stroke-width": 2, transform});
          text(17, 23, 17, value, banking ? white : black).setAttribute("transform", transform);
        }
      }
      const x = value ? 38 : 50;
      if (effect.length === 1) {
        path(value ? "M10 114H68" : "M21 114H79", "none", black, 1.5);
        text(x, 129, 12, effect[0], black);
      } else {
        text(x, 117, 13, effect[0], black);
        text(x, 130, 11, effect[1], black);
      }
      return;
    }
    add("rect", {width: 100, height: 140, rx: 7, fill: cream});
    if (last && figures[Number(rank)-1]) {
      image.setAttribute("font-family", "Arial, sans-serif");
      add("rect", {x: 4, y: 4, width: 92, height: 132, rx: 5, fill: ink});
      path("M4 81L25 110H4ZM96 33L75 4H96Z", cream, "none", 0);
      path("M4 72L31 110M69 4L96 42", "none", cream, 2);
      path(figures[Number(rank)-1], "none", cream, 11, "translate(5 0) skewX(-6)");
      text(16, 25, 20, rank, cream);
      path("M4 110H96V131Q96 136 91 136H9Q4 136 4 131Z", cream, "none", 0);
      if (power) text(50, 103, 15, power.toUpperCase(), cream);
      art.forEach((d,i) => path(d, [ink, cream, "none"][i], dark, 3, "translate(6 112) scale(.36)"));
      text(60, 129, Math.min(17, 98 / Array.from(suit).length), suit, dark);
      return;
    }
    add("rect", {x: 4, y: 4, width: 92, height: 132, rx: 5, fill: ink});
    path("M10 18Q18 18 18 10H82Q82 18 90 18V122Q82 122 82 130H18Q18 122 10 122Z", "none", gold, 1.5);
    for (let i = 0; i < 24; i++) {
      path("M47 25L50 16 53 25 50 29Z", i % 2 ? gold : cream, "none", 0, "rotate(" + i * 15 + " 50 60)");
    }
    add("circle", {cx: 50, cy: 60, r: 34, fill: cream, stroke: dark, "stroke-width": 2});
    add("circle", {cx: 50, cy: 60, r: 31, fill: "none", stroke: gold, "stroke-width": 2});
    art.forEach((d,i) => path(d, [ink, gold, "none"][i], dark, 2, "translate(23 33) scale(.9)"));
    path("M7 7H93V27H7Z", ink, gold, 1);
    text(50, 23, 18, title, cream);
    path("M22 121H44L50 115 56 121H78L50 126Z", gold, "none", 0);
    path("M3 91L16 95H84L97 91 94 103 97 115 84 111H16L3 115 6 103Z", cream, dark, 1.7);
    text(50, 109, Math.min(17, 95 / Array.from(suit).length), suit, dark);
  }
  window.cardArt = draw;
  window.cardArt.districts = districts;
  function preview(box, names) {
    box.textContent = "";
    ["1 Skip", "3 Turn", "Home", "Shop"].forEach((title, i) => {
      const card = document.createElement("div");
      box.appendChild(card);
      draw(card, title, names[i], names, i < 2, {bank_value: 2});
    });
  }
  const edit = document.getElementById("deckeditor");
  if (edit) {
    document.querySelectorAll("article [data-preview]").forEach(box => preview(box, box.dataset.preview.split("|")));
    function change() {
      const names = ["First", "Second", "Third", "Fourth"].map((key, i) => edit.elements[key].value.trim() || ["Reef","Wave","Shell","Sail"][i]);
      preview(edit.querySelector("[data-preview]"), names);
    }
    edit.addEventListener("input", change);
    change();
  }
})();
