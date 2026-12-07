"""
Join clips into one video without re-encoding.

    python src/prepare_video.py out.mp4 part1.mp4 part2.mp4 [...]

Clips are joined in the order given, via ffmpeg's concat demuxer, so they must
share codec and resolution -- as consecutive files from one camera do.
"""
import os
import subprocess
import sys
import tempfile

from hardware_encoder import FFMPEG


def concat(output: str, inputs: list[str]) -> None:
    with tempfile.NamedTemporaryFile(mode='w', delete=False, suffix='.txt') as f:
        for path in inputs:
            f.write(f"file '{os.path.abspath(path)}'\n")
        list_file = f.name
    try:
        subprocess.run([FFMPEG, "-f", "concat", "-safe", "0", "-i", list_file,
                        "-c", "copy", output], check=True)
    finally:
        os.remove(list_file)


if __name__ == "__main__":
    if len(sys.argv) < 4:
        sys.exit(__doc__)
    concat(sys.argv[1], sys.argv[2:])
