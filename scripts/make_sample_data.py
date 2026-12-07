#!/usr/bin/env python3
"""Regenerate assets/sample/: synthetic data only, safe to publish.

    .venv/bin/python scripts/make_sample_data.py   # needs ffmpeg on PATH
"""
import subprocess
from pathlib import Path

import numpy as np
from asammdf import MDF, Signal

OUT = Path(__file__).resolve().parent.parent / "assets" / "sample"


def mf4():
    t = np.arange(0, 60, 0.02)
    lap = 2 * np.pi * t / 20
    lat = 48.0 + 0.0009 * np.sin(lap)
    lon = 11.0 + 0.0014 * np.cos(lap)
    lat[100:150] = lon[100:150] = 0.0  # no GPS fix, as real receivers report it
    throttle = 50 + 50 * np.sin(3 * lap)
    groups = [
        {"GPS_Latitude": lat, "GPS_Longitude": lon},
        {"Speed": 60 + 30 * np.sin(2 * lap), "Throttle": throttle,
         "Brake": np.clip(50 - throttle, 0, None),
         "SteeringAngle": 80 * np.sin(2 * lap)},
        {"Accel_X": 6 * np.cos(2 * lap), "Accel_Y": 9 * np.sin(2 * lap)},
    ]
    with MDF(version="4.10") as out:
        for group in groups:
            out.append([Signal(v, t, name=n) for n, v in group.items()])
        out.save(OUT / "sample.mf4", overwrite=True)


def video():
    subprocess.run(
        ["ffmpeg", "-y", "-loglevel", "error", "-f", "lavfi", "-i",
         "testsrc2=size=640x360:rate=30:duration=4", "-pix_fmt", "yuv420p",
         str(OUT / "sample.mp4")], check=True)


if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    mf4()
    video()
