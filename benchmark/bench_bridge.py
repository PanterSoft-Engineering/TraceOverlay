"""
Bridge benchmark: times the calls the UI waits on, against a real MF4.

    .venv/bin/python benchmark/bench_bridge.py [file.mf4]   (or `make bench`)

Each call runs on a freshly opened file (nothing cached) REPEAT times and the
median is reported, so the numbers compare across commits on one machine.
"""
import os
import statistics
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "src"))
import bridge  # noqa: E402

MF4 = sys.argv[1] if len(sys.argv) > 1 else os.path.join(
    ROOT, "assets", "sample", "sample.mf4")
REPEAT = 5
LAT, LON = "GPS_Latitude", "GPS_Longitude"


def timed(fn):
    runs = []
    for _ in range(REPEAT):
        names = [s["name"] for s in bridge.open_mf4(MF4)["signals"]]
        start = time.perf_counter()
        fn(names)
        runs.append(time.perf_counter() - start)
    return statistics.median(runs) * 1000


def dense(names, n):
    return sorted(names, key=bridge._count, reverse=True)[:n]


def course(names, **kw):
    bridge.course_path(LAT, LON, dense(names, 1)[0], downsample_factor=1, **kw)


CASES = {
    "open_mf4": lambda names: bridge.open_mf4(MF4),
    "signal x40 (densest)": lambda names: [bridge.signal(n) for n in dense(names, 40)],
    "signal x all": lambda names: [bridge.signal(n) for n in names],
    # What the UI actually waits for: the responses encoded for the pipe.
    "signal x40 on the wire": lambda names: [
        bridge._encode({"id": 1, "ok": True, "result": bridge.signal(n)})
        for n in dense(names, 40)],
    "process (3 channels)": lambda names: bridge.process(
        " + ".join(__import__("data_processor").signal_to_variable_name(n)
                   for n in dense(names, 3))),
    "course_path": course,
    "course_path + laps": lambda names: course(names, lap_finish_track_percent=50),
}

if __name__ == "__main__":
    print(f"{os.path.basename(MF4)}, median of {REPEAT}")
    for label, fn in CASES.items():
        print(f"  {label:<24} {timed(fn):8.1f} ms")
