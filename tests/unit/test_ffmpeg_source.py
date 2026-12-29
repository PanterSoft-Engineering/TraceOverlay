"""The installers name the exact source of the FFmpeg they contain (GPL)."""
import re
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "ci"))
from ffmpeg_source import FFMPEG, source_text, write_source  # noqa: E402


@pytest.mark.parametrize("system", FFMPEG)
def test_notice_names_version_source_and_build(system):
    version, source, build = FFMPEG[system]
    text = source_text(f"ffmpeg version {version} Copyright (c)\nconfiguration: --enable-gpl\n", system)
    for part in (source, build, "gpl-3.0.txt", "configuration: --enable-gpl"):
        assert part in text


def test_another_ffmpeg_stops_the_build():
    with pytest.raises(SystemExit, match="expected FFmpeg 9.0"):
        source_text("ffmpeg version 9.0.2 Copyright (c)\n", "darwin")


def test_notices_list_the_same_sources():
    notices = (ROOT / "THIRD_PARTY_NOTICES.md").read_text(encoding="utf-8")
    rows = {r[0].split()[0]: r[1:] for r in
            ([c.strip() for c in line.strip("|").split("|")] for line in notices.splitlines() if line.startswith("|"))}
    for name, system in (("macOS", "darwin"), ("Windows", "win32"), ("Linux", "linux")):
        version, source, build = FFMPEG[system]
        assert version.lstrip("n").startswith(rows[name][0])
        assert rows[name][1:] == [source, build.split()[0]]


def test_ffmpeg_version_is_pinned():
    assert re.search(r"^imageio-ffmpeg==[\d.]+$", (ROOT / "ci/requirements.txt").read_text(), re.M)


def test_a_cpu_without_an_installer_stops_with_a_reason(monkeypatch, tmp_path):
    monkeypatch.setattr("platform.machine", lambda: "x86_64")
    with pytest.raises(SystemExit, match="we release no installer"):
        write_source(tmp_path / "ffmpeg", "darwin", tmp_path / "out.txt")


def test_writes_the_output_of_the_shipped_binary(tmp_path):
    exe = tmp_path / "ffmpeg"
    exe.write_text(f"#!/bin/sh\necho 'ffmpeg version {FFMPEG['linux'][0]} Copyright'\n")
    exe.chmod(0o755)
    if sys.platform == "win32":
        pytest.skip("needs a shell script")
    write_source(exe, "linux", tmp_path / "out.txt")
    assert FFMPEG["linux"][1] in (tmp_path / "out.txt").read_text()
