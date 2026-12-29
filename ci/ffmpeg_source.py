"""Where the source of the FFmpeg we ship is. FFmpeg is GPL: each installer says so for its exact build."""
from __future__ import annotations

import platform
import subprocess
from pathlib import Path

# Per platform we release for (macOS and Windows: one CPU each), from tools/ffmpeg-sources.json of the pinned imageio-ffmpeg:
# version as `ffmpeg -version` prints it, source of exactly that version, build scripts.
FFMPEG = {
    "darwin": ("9.0", "https://ffmpeg.org/releases/ffmpeg-9.0.tar.xz",
               "https://www.osxexperts.net/ (ffmpeg9arm.zip)"),
    "win32": ("9.0.2-essentials_build-www.gyan.dev", "https://ffmpeg.org/releases/ffmpeg-9.0.2.tar.xz",
              "https://github.com/GyanD/codexffmpeg/releases/tag/9.0.2"),
    "linux": ("n9.0.2-17-g2a571b6068-20260930", "https://github.com/FFmpeg/FFmpeg/archive/2a571b606854520cf89804d8030c8b328e621689.tar.gz",
              "https://github.com/BtbN/FFmpeg-Builds/tree/6c9aec5fc9a72ec3abedd1fa84db141fa18cf52b"),
}


def source_text(version_output: str, system: str) -> str:
    """The notice for the binary that printed `version_output`; stops when it is not the version recorded above."""
    version, source, build = FFMPEG[system]
    if not version_output.startswith(f"ffmpeg version {version} "):
        raise SystemExit(f"expected FFmpeg {version}, got: {version_output[:80]!r}; correct FFMPEG in ci/ffmpeg_source.py")
    return (
        "TraceOverlay runs this unmodified FFmpeg as a separate program. It is licensed\n"
        "under the GPL; the text is in gpl-3.0.txt.\n\n"
        f"Version: {version}\n"
        f"Source: {source}\n"
        f"Built by, with x264, x265 and the other libraries listed below: {build}\n\n"
        "Source you cannot find there: open an issue at\n"
        "https://github.com/PanterSoft-Engineering/TraceOverlay/issues\n\n"
        f"Output of ffmpeg -version:\n\n{version_output.strip()}\n"
    )


def write_source(ffmpeg: Path, system: str, out: Path):
    cpu = platform.machine().lower()
    if (system, cpu) in (("darwin", "x86_64"), ("win32", "arm64")):
        raise SystemExit(f"no FFmpeg source recorded for {system} {cpu}: we release no installer for it; "
                         "its FFmpeg is another build, see tools/ffmpeg-sources.json of imageio-ffmpeg")
    text = subprocess.run([str(ffmpeg), "-version"], check=True, capture_output=True, text=True).stdout
    out.write_text(source_text(text, system), encoding="utf-8")
