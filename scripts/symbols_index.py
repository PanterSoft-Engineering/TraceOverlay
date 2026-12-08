#!/usr/bin/env python3
"""Write assets/icons/symbols.json, the symbol library the app offers for image fields.

Every PNG under assets/icons/ is listed with its source and license, so nothing
ships without one. Run by scripts/build_icons.sh.
"""
import json
from pathlib import Path

ICONS = Path(__file__).resolve().parent.parent / "assets" / "icons"
SOURCES = {
    "": {"source": "TraceOverlay", "license": "MIT", "license_file": "LICENSE"},
    "tabler": {"source": "Tabler Icons 3.56.0, https://tabler.io/icons",
               "license": "MIT", "license_file": "assets/icons/tabler/LICENSE"},
}


def main():
    symbols = []
    for png in sorted(ICONS.rglob("*.png")):
        folder = png.parent.relative_to(ICONS).as_posix()
        folder = "" if folder == "." else folder
        if folder not in SOURCES:
            raise SystemExit(f"{png}: no source/license known for folder '{folder}'")
        name = png.stem.replace("-", " ").replace("_", " ")
        name = "".join(" " + c.lower() if c.isupper() else c for c in name).strip()
        symbols.append({"name": name[:1].upper() + name[1:],
                        "path": png.relative_to(ICONS.parent.parent).as_posix(),
                        **SOURCES[folder]})
    (ICONS / "symbols.json").write_text(json.dumps(symbols, indent=1) + "\n")
    print(f"{len(symbols)} symbols indexed")


if __name__ == "__main__":
    main()
