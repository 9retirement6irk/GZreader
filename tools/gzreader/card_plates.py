"""Export the Hub's vector plates for the offline reader. Run after changing the plates."""
from pathlib import Path
import json
import re

root = Path(__file__).resolve().parents[2]
source = (root / "hub/gzhub/static/cardart.js").read_text(encoding="utf-8")
plates = source.split("const plates = {", 1)[1].split("};", 1)[0]
data = json.loads("{" + re.sub(r'\b(\w+): \[', r'"\1": [', plates) + "}")
lines = ["-- Generated from hub/gzhub/static/cardart.js by tools/gzreader/card_plates.py.", "return {"]
for name, paths in data.items():
    assert len(paths) == 3
    lines.append("    %s = {%s}," % (name, ", ".join(json.dumps(path) for path in paths)))
figures = json.loads(source.split("const figures = ", 1)[1].split(";", 1)[0])
lines.append("    figures = {\n        " + ",\n        ".join(json.dumps(d) for d in figures) + ",\n    },")
(root / "plugins/gzreader.koplugin/gzreader_cardplates.lua").write_text("\n".join(lines) + "\n}\n", encoding="utf-8")
