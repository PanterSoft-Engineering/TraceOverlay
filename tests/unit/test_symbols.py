"""The shipped symbol library: every image has a known source and license."""
import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
ICONS = ROOT / "assets" / "icons"


def test_every_shipped_png_is_indexed_with_a_license():
    index = json.loads((ICONS / "symbols.json").read_text())
    listed = {s["path"] for s in index}
    shipped = {p.relative_to(ROOT).as_posix() for p in ICONS.rglob("*.png")}
    assert listed == shipped
    for s in index:
        assert s["license"] and s["source"], s
        assert (ROOT / s["license_file"]).exists(), s


def test_third_party_folders_ship_their_license_text():
    for folder in (p for p in ICONS.iterdir() if p.is_dir() and p.name != "src"):
        assert (folder / "LICENSE").exists(), folder


def test_index_is_up_to_date(tmp_path):
    before = (ICONS / "symbols.json").read_text()
    subprocess.run([sys.executable, str(ROOT / "scripts" / "symbols_index.py")],
                   check=True, capture_output=True)
    assert (ICONS / "symbols.json").read_text() == before, \
        "run scripts/symbols_index.py and commit symbols.json"
