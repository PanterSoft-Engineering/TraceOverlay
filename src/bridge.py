"""
stdio bridge: Flutter UI (Dart) <-> Python data layer.

Newline-delimited JSON on stdin/stdout. One request per line:
    {"id": 1, "method": "open_mf4", "params": {"path": "..."}}
    {"id": 1, "ok": true, "result": {...}}

ponytail: stdio + json, not HTTP/gRPC. No port to bind, no auth to get
wrong, no codegen step; the child process dies with its parent. Move to a
local socket only if the UI ever needs to talk to a backend it did not spawn.

Signal data is shipped once per signal as raw float32 blobs, and the UI
interpolates locally -- there is no per-frame round trip. A response carrying
arrays lists their byte lengths under "bin" and the bytes follow its line
back to back; in the JSON each array is {"$bin": index}. Base64 inside the
JSON made one dash's curves 219 MB of text to encode, scan and decode.
"""
from __future__ import annotations  # 3.9 evaluates `dict | None` at def time

import base64
import configparser
import json
import keyword
import logging
import math
import ntpath
import os
import re
import sys
import traceback

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

# ponytail: channels are read from the file only when something asks for one.
# Loading all 497 channels of a 200 MB MF4 up front cost 1.3 GB of RAM for the
# dozen a dash actually shows, and the swapping is what made playback stutter.
# _meta holds the per-channel summary (read once, samples discarded), _signals
# caches the samples of the channels that were asked for.
_mdf = None
_meta: dict[str, dict] = {}  # name -> summary, incl. its (group, index)
_signals: dict[str, tuple[np.ndarray, np.ndarray]] = {}  # name -> (t, v)
_units: dict[str, str] = {}
# Every channel of a data group shares its time base; decoded once per group
# it is held (and shipped to the UI) once instead of once per channel.
_group_t: dict[int, np.ndarray] = {}

# Names bound for every processing run; excluded from its outputs.
_PROCESS_ENV = {"np": np, "math": math}


class UserMessage:
    """Mixin for errors the user reads: an English template plus its values.

    The response carries both, so the UI translates the template
    (assets/l10n/) and fills in the values; ``str()`` is the English text.
    """

    def _init_message(self, template: str, **args):
        self.template, self.values = template, args
        return template.format(**args)


class ProcessSyntaxError(UserMessage, SyntaxError):
    def __init__(self, template: str, **args):
        super().__init__(self._init_message(template, **args))


class ProcessValueError(UserMessage, ValueError):
    def __init__(self, template: str, **args):
        super().__init__(self._init_message(template, **args))


class Blob(bytes):
    """Raw array bytes; `_serve` sends them after the JSON line, not in it."""


def _f32(a) -> Blob:
    return Blob(np.ascontiguousarray(a, dtype=np.float32).tobytes())


def open_mf4(path: str) -> dict:
    """Summarise every numeric channel of an MF4; samples stay on disk."""
    global _mdf
    from asammdf import MDF

    if _mdf is not None:
        _mdf.close()
    _signals.clear()
    _group_t.clear()
    _units.clear()
    _meta.clear()
    _mdf = MDF(path)
    for gi, group in enumerate(_mdf.groups):
        cycles = group.channel_group.cycles_nr
        if not cycles:
            continue
        for ci, ch in enumerate(group.channels):
            # Channel types 2 and 3 are the group's own master (its time base),
            # and only data types 0..5 are integers and floats -- strings, byte
            # arrays and MIME blobs have no curve to draw.
            if ch.channel_type in (2, 3) or ch.data_type > 5:
                continue
            _units[ch.name] = ch.unit or ""
            _meta[ch.name] = {
                "name": ch.name,
                "unit": ch.unit or "",
                "count": int(cycles),
                "min": None,  # decoding every channel to find them cost 1.3 GB
                "max": None,
                # Zero until the channel is decoded: reading a group's time
                # base costs as much as reading the group. Nothing draws from
                # the summary -- the curve carries its own timestamps.
                "t0": 0.0,
                "t1": 0.0,
                "_at": (gi, ci),
            }
    try:
        # Recording start as epoch seconds, for the clock widget's wall time.
        start = _mdf.header.start_time.timestamp()
    except Exception:  # a header without a usable start time is not fatal
        start = None
    return {"path": path, "start": start,
            "signals": [_describe(n) for n in sorted(_meta)]}


def _describe(name: str) -> dict:
    if name not in _meta:
        _summarise(name)  # a channel held in memory, with no entry from a file
    return {k: v for k, v in _meta[name].items() if not k.startswith("_")}


def _summarise(name: str) -> None:
    """Fills in what only the samples can say: how many, and their range."""
    t, v = _signals[name]
    _meta.setdefault(name, {"name": name, "unit": _units.get(name, ""), "_at": None})
    _meta[name].update({
        "count": int(v.size),  # cycles_nr can differ from what decoding yields
        "min": float(np.nanmin(v)),
        "max": float(np.nanmax(v)),
        "t0": float(t[0]),
        "t1": float(t[-1]),
    })


def describe(name: str) -> dict:
    """Summary of one channel, decoded so that min/max are filled in."""
    _get(name)
    return _describe(name)


def _names() -> set[str]:
    """Every channel that can be asked for: listed in the file, or in memory."""
    return set(_meta) | set(_signals)


def _count(name: str) -> int:
    return int(_signals[name][1].size if name in _signals else _meta[name]["count"])


def _get(name: str) -> tuple[np.ndarray, np.ndarray]:
    """Samples of one channel, read from the file on first use and kept."""
    if name not in _signals:
        if name not in _meta:
            raise KeyError(f"no such signal: {name}")
        group, index = _meta[name]["_at"]
        sig = _mdf.get(name, group=group, index=index)
        if sig.samples.dtype.kind not in "fiu":
            # An enum channel: numeric on disk, text once its value-to-text
            # conversion is applied. The codes still plot.
            sig = _mdf.get(name, group=group, index=index, raw=True)
            if sig.samples.dtype.kind not in "fiu":
                raise KeyError(f"not a numeric signal: {name}")
        t = np.asarray(sig.timestamps, dtype=np.float64)
        v = np.asarray(sig.samples, dtype=np.float64)
        shared = _group_t.setdefault(group, t)
        if shared is not t and np.array_equal(shared, t):
            t = shared  # a channel with invalid samples dropped keeps its own
        _signals[name] = (t, v)
        _summarise(name)
    return _signals[name]


def signal(name: str, known: list | None = None) -> dict:
    """
    Full timestamp/value curve for one signal, as float32 blobs.

    ``tkey`` names the time base when the channel shares its group's; the
    caller lists the keys it already holds in ``known`` and gets no ``t`` for
    those -- a dash's worth of 100 Hz channels is half timestamps otherwise.
    """
    t, v = _get(name)
    group = _meta.get(name, {}).get("_at")
    tkey = f"g{group[0]}" if group and _group_t.get(group[0]) is t else None
    out = {"name": name, "count": int(v.size), "tkey": tkey, "v": _f32(v)}
    if tkey is None or tkey not in (known or ()):
        out["t"] = _f32(t)
    return out


def signal_to_variable_name(signal_name: str) -> str:
    """Convert a signal name to the Python variable name used in processing code."""
    var_name = re.sub(r'_+', '_', re.sub(r'[^a-zA-Z0-9_]', '_', signal_name).lower()).strip('_')
    if var_name and var_name[0].isdigit():
        var_name = '_' + var_name
    if keyword.iskeyword(var_name):
        var_name += '_'  # a signal called "class" would emit uncompilable code
    return var_name or 'signal_value'


def process(code: str) -> dict:
    """
    Run a widget's data-processing code over the loaded channels, vectorised.

    Every channel the code mentions is bound as a numpy array on a common time
    base, the code runs once, and every array it leaves behind comes back as a
    curve. The PyQt build re-executes the same snippet per frame; here it runs
    once per file and the UI interpolates the result like any other channel.
    """
    if not _names():
        raise RuntimeError("no MF4 loaded")
    var_to_signal = {signal_to_variable_name(n): n for n in _names()}
    used = {v: var_to_signal[v]
            for v in set(re.findall(r"[A-Za-z_]\w*", code)) if v in var_to_signal}
    if not used:
        raise ValueError("code references no loaded channel")

    # Densest referenced channel wins: resampling up invents nothing, and
    # resampling down would throw away the peaks the widgets are there to show.
    base = max(used.values(), key=_count)
    t = _get(base)[0]
    env = dict(_PROCESS_ENV, t=t)
    for var, name in used.items():
        env[var] = np.interp(t, *_get(name))

    # ponytail: exec, no sandbox. Code from a loaded file only gets here after
    # the user agreed to run it (app/lib/dialogs/code_trust.dart).
    try:
        # A field's snippet is usually just the expression for that field
        # ("vehicle_speed * 3.6"); only a multi-step one needs assignments.
        try:
            env["output"] = eval(compile(code, "<string>", "eval"), env)
        except SyntaxError:
            exec(code, env)
    except SyntaxError as e:
        # "invalid syntax (<string>, line 1)" says nothing in a dialog with no
        # line numbers; quote the line the user actually typed.
        lines = code.splitlines()
        source = lines[e.lineno - 1].strip() if e.lineno and e.lineno <= len(lines) else ""
        raise ProcessSyntaxError("Line {line}: {msg}\n    {source}",
                                 line=e.lineno or "?", msg=e.msg, source=source) from None
    except ValueError as e:
        if "truth value of an array" not in str(e):
            raise
        # The single most common first mistake: a channel is the whole
        # recording, so a per-sample `if` cannot decide anything.
        raise ProcessValueError(
            "A channel is the whole recording, not a single value -- an `if` "
            "cannot decide on it. Write conditions as "
            "`x = np.where(condition, then, otherwise)`, e.g. "
            "`out = np.where(speed > 0, speed, 0)`.") from None

    outputs = {k: v for k, v in env.items()
               if not k.startswith("_") and k not in used and k not in _PROCESS_ENV and k != "t"
               and isinstance(v, np.ndarray) and v.shape == t.shape}
    if not outputs:
        raise ValueError("code produced no array the length of the recording; "
                         "assign one, e.g. output = speed * 3.6")
    return {"t": _f32(t), "count": int(t.size),
            "outputs": {k: _f32(v) for k, v in outputs.items()}}


def ping() -> dict:
    return {"pong": True}


def widget_types() -> dict:
    """
    Every registered widget type and its configuration schema.

    The schemas stay in Python so the widget definitions have exactly one home;
    the Flutter config dialog is generated from what comes back here rather than
    re-declaring thirteen forms in Dart.
    """
    from widget_schemas import SCHEMAS

    out = []
    for name, fields in sorted(SCHEMAS.items()):
        out.append({
            "name": name,
            "fields": [{
                "name": f.name,
                "type": f.field_type,
                "label": f.label,
                "default": _jsonable(f.default),
                "min": f.min_val,
                "max": f.max_val,
                "step": f.step,
                "options": list(f.options),
                "translate_options": f.translate_options,
                "group": f.group,
                "description": f.description,
                "required": f.required,
            } for f in fields],
        })
    return {"types": out}


def _jsonable(v):
    """Schema defaults may be numpy scalars, which JSON cannot carry."""
    if v is None or isinstance(v, (bool, int, float, str)):
        return v
    return str(v)


def course_path(lat_signal: str, lon_signal: str, color_signal: str = "",
                zoom_percent: int = 100, downsample_factor: int = 5,
                gradient_palette: str = "Turbo", gradient_inverted: bool = False,
                gradient_min: float = 0, gradient_max: float = 0,
                auto_gradient_limits: bool = False,
                lap_trigger_enabled: bool = False,
                lap_trigger_latitude: float = 0, lap_trigger_longitude: float = 0,
                lap_trigger_radius_m: float = 5.0,
                lap_finish_track_percent: float = -1.0,
                lap_min_time_s: float = 1.0) -> dict:
    """
    Project a GPS trace to a unit square and colour it, for the course widget.

    The equirectangular projection, palette interpolation and lap detection all
    live in ``widgets/course_*.py`` already. Reimplementing
    any of it in Dart would be a second copy of geodesy to keep in step, so the
    UI gets normalised points and per-point colours and does nothing but draw.

    Returns x/y in 0..1, so the widget scales with whatever size it is drawn at.
    """
    from widgets.course_gradient import CourseGradient
    from widgets.course_lap_tracker import LapTracker
    from widgets.course_projection import CourseProjection

    names = _names()
    lat = _get(lat_signal) if lat_signal in names else None
    lon = _get(lon_signal) if lon_signal in names else None
    if lat is None or lon is None:
        raise KeyError(f"GPS signals not loaded: {lat_signal!r}, {lon_signal!r}")

    # Drop the no-fix samples from each channel *before* resampling.
    #
    # A receiver with no fix reports exactly 0. Filtering the pair after
    # interpolation misses it: the two channels have their own clocks, so
    # np.interp blends a zero latitude with a real longitude and produces a
    # point halfway to Null Island -- not (0, 0), so a paired test keeps it.
    # On a real log that leaves 1200 GPS points up to 1.7 degrees off
    # the track, drawn as long lines shooting across the widget.
    lat_t, lat_v = _valid_fixes(lat[0], lat[1], 90.0)
    lon_t, lon_v = _valid_fixes(lon[0], lon[1], 180.0)
    if lat_t.size < 2 or lon_t.size < 2:
        raise ValueError("not enough valid GPS samples")

    step = max(1, int(downsample_factor))
    t = lat_t[::step]
    lats = lat_v[::step]
    # The two channels are sampled independently; resample longitude onto the
    # latitude clock rather than assuming matching indices.
    lons = np.interp(t, lon_t, lon_v)

    keep = np.isfinite(lats) & np.isfinite(lons)
    t, lats, lons = t[keep], lats[keep], lons[keep]
    if t.size < 2:
        raise ValueError("not enough valid GPS samples")

    near = _drop_stray_fixes(lats, lons)
    t, lats, lons = t[near], lats[near], lons[near]
    if t.size < 2:
        raise ValueError("not enough valid GPS samples")

    proj = CourseProjection()
    # Fit the whole course, then apply zoom_percent as a zoom about the centre.
    #
    # calculate_bounds treats zoom_percent as a *quantile*, which on a real lap
    # throws away the ends of the track, not just bad fixes: at the default 95
    # on a real log, 348 of 4439 points land outside the box and y reaches
    # 5.3. The PyQt scene does not clip so the overflow just draws over its
    # neighbours; clipping it turns the same data into a cut-off track.
    proj.calculate_bounds(lats, lons, zoom_percent=100)
    _zoom_view(proj, zoom_percent)
    xs, ys = (np.broadcast_to(np.asarray(a, dtype=np.float32), t.shape).copy()
              for a in proj.scale_coordinates(lats, lons, 1, 1))

    out = {
        "count": int(t.size),
        "t": _f32(t),
        "x": _f32(xs),
        "y": _f32(ys),
        # The view box, so the UI can turn a click back into lat/lon (picking
        # the lap trigger) without a second copy of the projection in Dart.
        "view": [proj.view_lat_min, proj.view_lat_max,
                 proj.view_lon_min, proj.view_lon_max],
        "colors": None,
        "laps": [],
        "finish": None,
    }

    if color_signal and color_signal in _names():
        src = _get(color_signal)
        values = np.interp(t, src[0], src[1])
        grad = CourseGradient(
            palette_name=gradient_palette, inverted=gradient_inverted,
            manual_min=gradient_min or None, manual_max=gradient_max or None,
            auto_limits=auto_gradient_limits,
        )
        lo_v, hi_v = grad.resolve_limits(float(np.nanmin(values)),
                                         float(np.nanmax(values)))
        palette = grad.get_palette()
        if lo_v is not None and hi_v is not None and palette:
            idx = np.clip(
                ((values - lo_v) / (hi_v - lo_v) * (len(palette) - 1)).round(),
                0, len(palette) - 1).astype(np.int32)
            argb = np.array([0xFF000000 | r << 16 | g << 8 | b
                             for r, g, b in palette],
                            dtype=np.uint32)[idx]
            out["colors"] = Blob(
                np.ascontiguousarray(argb, dtype=np.uint32).tobytes())
            out["gradient_min"], out["gradient_max"] = lo_v, hi_v

    if lap_trigger_enabled or lap_finish_track_percent >= 0:
        points = list(zip(xs.tolist(), ys.tolist()))
        tracker = LapTracker(
            lap_trigger_enabled=lap_trigger_enabled,
            lap_trigger_latitude=lap_trigger_latitude,
            lap_trigger_longitude=lap_trigger_longitude,
            lap_trigger_radius_m=lap_trigger_radius_m,
            lap_finish_track_percent=lap_finish_track_percent,
            lap_min_time_s=lap_min_time_s,
        )
        try:
            tracker.apply_track_percent_trigger(points)
            tracker.precompute_crossings(t, lats, lons, proj, points)
            out["laps"] = [list(seg) for seg in tracker.lap_segments()]
            finish = tracker.get_finish_point(points)
            if finish:
                out["finish"] = [float(finish[0]), float(finish[1])]
        except Exception as exc:
            # Lap detection is an overlay on top of a track that must still
            # draw; a bad trigger configuration must not blank the widget.
            out["lap_error"] = f"{type(exc).__name__}: {exc}"

    return out


RESOLUTIONS = {
    "native": None, "720p": (1280, 720), "1080p": (1920, 1080), "4k": (3840, 2160),
}


def probe_video(path: str) -> dict:
    """Frame size, rate and count of a video file."""
    import cv2

    cap = cv2.VideoCapture(path)
    try:
        # Stored pixels on every OpenCV: from 4.14 the size is reported
        # already rotated, and the rotation below would undo it.
        cap.set(cv2.CAP_PROP_ORIENTATION_AUTO, 0)
        width = int(cap.get(cv2.CAP_PROP_FRAME_WIDTH))
        height = int(cap.get(cv2.CAP_PROP_FRAME_HEIGHT))
        fps = float(cap.get(cv2.CAP_PROP_FPS))
        frames = int(cap.get(cv2.CAP_PROP_FRAME_COUNT))
    finally:
        cap.release()
    # An unreadable file reports zeros for everything; the caller would then
    # divide by zero working out the frame timeline.
    if width <= 0 or height <= 0 or fps <= 0 or frames <= 0:
        raise ValueError(f"cannot read video: {path}")
    # cv2 reports stored pixels. The player -- and ffmpeg when it decodes for
    # the export -- shows the displayed frame: non-square pixels stretched
    # (3072x2304 at SAR 9:16) and a rotation flag applied (a phone or 360 cam
    # clip stored landscape but shot upright).
    sar, rotation = _display_transform(path)
    if sar != 1:
        width = round(width * sar)
    if rotation % 180 == 90:
        width, height = height, width
    return {"width": width, "height": height, "fps": fps,
            "frame_count": frames, "duration": frames / fps}


def _display_transform(path: str) -> tuple[float, int]:
    """Pixel aspect ratio and rotation (degrees) of the first video stream."""
    import subprocess
    from hardware_encoder import FFMPEG

    # ponytail: no ffprobe ships with the release builds, only ffmpeg, whose
    # stream info carries "SAR 9:16 DAR 3:4" and "rotation of 90.00 degrees".
    try:
        err = subprocess.run([FFMPEG, "-hide_banner", "-i", path],
                             capture_output=True, text=True, timeout=30).stderr
    except (OSError, subprocess.TimeoutExpired):
        return 1.0, 0
    sar = 1.0
    m = re.search(r"Video:.*?\bSAR (\d+):(\d+)", err)
    if m and int(m[1]) > 0 and int(m[2]) > 0:
        sar = int(m[1]) / int(m[2])
    r = re.search(r"rotation of (-?[\d.]+) degrees", err)
    return sar, round(float(r[1])) % 360 if r else 0


def export_plan(video_path: str, output_path: str, settings: dict | None = None,
                start: float = 0.0, end: float | None = None) -> dict:
    """
    Everything the UI needs to run an export: the ffmpeg argv and the timeline.

    FFmpeg does the compositing here, rather than the UI painting overlays onto
    decoded frames as the PyQt build does. The UI has the widgets but not the
    video pixels, so it renders *only* the overlays -- transparent RGBA at the
    output size -- and pipes them in as a second input for an ``overlay``
    filter. FFmpeg decodes the source and carries its audio across untouched.

    Encoder selection stays in ``hardware_encoder.py``: it is already written,
    already tested, and already knows about VideoToolbox/NVENC/QuickSync/AMF.

    ``start``/``end`` (seconds) export only that part of the source. The seek
    goes before ``-i`` so the output timeline starts at 0 and lines up with the
    overlay pipe, whose first frame is rendered for ``start``.
    """
    from hardware_encoder import FFMPEG, get_hardware_encoder

    cfg = dict(SETTINGS_DEFAULTS)
    cfg.update(settings or {})
    info = probe_video(video_path)

    src_w, src_h = info["width"], info["height"]
    target = RESOLUTIONS.get(str(cfg["resolution"]).lower())
    if target is None:
        out_w, out_h = src_w, src_h
    else:
        # A preset names the short side ("720p"), not a fixed frame: forcing a
        # portrait source into 1280x720 makes ffmpeg's scale keep the picture's
        # shape through non-square pixels, and the square-pixel overlays then
        # play back squashed. Keep the source's aspect instead.
        short = min(target)
        k = short / min(src_w, src_h)
        out_w, out_h = round(src_w * k), round(src_h * k)
    # H.264/H.265 need even dimensions for yuv420p.
    out_w, out_h = out_w - out_w % 2, out_h - out_h % 2

    encoder = get_hardware_encoder(
        quality_preset=str(cfg["quality_preset"]),
        codec_family=str(cfg["codec"]),
        custom_bitrate_mbps=(float(cfg["custom_bitrate_mbps"])
                             if cfg["custom_bitrate_enabled"] else None),
    )

    fps = info["fps"]
    start = min(max(float(start), 0.0), info["duration"])
    end = info["duration"] if end is None else min(float(end), info["duration"])
    if end <= start:
        raise ValueError(f"empty export range: {start}..{end}")
    frames = max(1, round((end - start) * fps))
    argv = [
        FFMPEG, "-y",
        "-ss", f"{start}", "-t", f"{end - start}",
        "-i", video_path,
        # Overlay stream: RGBA straight from the UI's canvas, no conversion.
        "-f", "rawvideo", "-pixel_format", "rgba",
        "-video_size", f"{out_w}x{out_h}", "-framerate", f"{fps}",
        "-i", "-",
        "-filter_complex",
        # Explicit BT.709 matrix and matching stream tags: without them ffmpeg
        # converts RGB as BT.601 while players assume BT.709 for HD, and the
        # export comes out colour-shifted.
        f"[0:v]scale={out_w}:{out_h}:out_color_matrix=bt709:out_range=tv,"
        # Square pixels, so the file plays at exactly the size the overlays
        # were drawn for.
        "setsar=1[bg];"
        "[bg][1:v]overlay=0:0:format=auto,"
        "setparams=color_primaries=bt709:color_trc=bt709:"
        "colorspace=bt709:range=tv[v]",
        "-map", "[v]", "-map", "0:a:0?",
    ]
    argv += encoder.get_ffmpeg_params()
    argv += ["-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "192k",
             "-shortest", output_path]

    return {
        "argv": argv,
        "width": out_w,
        "height": out_h,
        "fps": fps,
        "frame_count": frames,
        "duration": end - start,
        "start": start,
        "source_width": info["width"],
        "source_height": info["height"],
        "encoder": encoder.get_encoder_name(),
        "hardware": encoder.is_hardware_accelerated(),
    }


def encode_image(rgba: str, width: int, height: int, path: str,
                 image_format: str = "png") -> dict:
    """Write a UI-rendered RGBA buffer to disk in whatever format was chosen."""
    import cv2

    buf = np.frombuffer(base64.b64decode(rgba), dtype=np.uint8)
    expected = width * height * 4
    if buf.size != expected:
        raise ValueError(f"expected {expected} bytes, got {buf.size}")
    img = buf.reshape(height, width, 4)
    bgra = img[:, :, [2, 1, 0, 3]]
    ext = {"png": ".png", "jpeg": ".jpg", "jpg": ".jpg", "bmp": ".bmp"}.get(
        image_format.lower(), ".png")
    if not path.lower().endswith(ext):
        path = os.path.splitext(path)[0] + ext
    # cv2 drops the alpha channel itself for formats that have none, so BGRA
    # goes straight in for all three.
    if not cv2.imwrite(path, bgra):
        raise OSError(f"could not write {path}")
    return {"path": path}


SETTINGS_PATH = os.path.join(
    os.path.expanduser("~"), ".traceoverlay", "settings.json")

SETTINGS_DEFAULTS = {
    "language": "en",
    "theme": "dark",
    "max_recent_files": 10,
    "restore_window_size": True,
    "recent_video": [],
    "recent_mf4": [],
    "recent_config": [],
    # Same keys and defaults as UserPreferences.load_export_settings.
    "quality_preset": "balanced",
    "use_gpu": True,
    "resolution": "native",
    "codec": "h264",
    "custom_bitrate_enabled": False,
    "custom_bitrate_mbps": 10.0,
    "output_format": "mp4",
    "screenshot_format": "png",
    "screenshot_include_overlays": True,
}


def load_settings() -> dict:
    """Preferences, with every key present so the UI never sees a missing one."""
    out = dict(SETTINGS_DEFAULTS)
    try:
        with open(SETTINGS_PATH, encoding="utf-8") as fh:
            stored = json.load(fh)
        if isinstance(stored, dict):
            out.update({k: v for k, v in stored.items() if k in SETTINGS_DEFAULTS})
    except (OSError, json.JSONDecodeError):
        pass  # first run, or a file someone hand-edited into invalid JSON
    return out


def save_settings(**values) -> dict:
    """Persist preferences; unknown keys are dropped rather than accumulating."""
    merged = load_settings()
    merged.update({k: v for k, v in values.items() if k in SETTINGS_DEFAULTS})
    os.makedirs(os.path.dirname(SETTINGS_PATH), exist_ok=True)
    with open(SETTINGS_PATH, "w", encoding="utf-8") as fh:
        json.dump(merged, fh, indent=2)
    return merged


def remember_recent(kind: str, path: str) -> dict:
    """Push *path* onto the most-recent list for *kind*, newest first."""
    key = f"recent_{kind}"
    if key not in SETTINGS_DEFAULTS:
        raise KeyError(f"unknown recent list: {kind}")
    current = load_settings()
    items = [p for p in current[key] if p != path]
    items.insert(0, path)
    limit = max(1, int(current["max_recent_files"]))
    return save_settings(**{key: items[:limit]})


# A course widget shows a lap. The longest circuits are about 20 km around, so
# 50 km from the middle of the track is far beyond any of them -- and far short
# of a bad fix, which lands hundreds or thousands of km away.
MAX_COURSE_RADIUS_KM = 50.0


def _drop_stray_fixes(lats, lons):
    """Mask rejecting fixes implausibly far from the rest of the track.

    A receiver still acquiring emits coordinates that are neither zero nor out
    of range, just wrong: Nico_Endu_FSS.mf4 has 35 of them 2400-2700 km from a
    Barcelona track whose own points span 190 m. They stretch the bounds by
    four orders of magnitude, so the course collapses into a corner.

    The PyQt build hid this rather than fixing it: its quantile crop excluded
    them from the *bounds* (they are under 1 % of the file), and its scene does
    not clip, so the strays drew off-widget where nobody saw them.
    """
    mid_lat, mid_lon = np.median(lats), np.median(lons)
    km = np.hypot(lats - mid_lat,
                  (lons - mid_lon) * np.cos(np.deg2rad(mid_lat))) * 111.32
    keep = km <= MAX_COURSE_RADIUS_KM
    # If most of the file is "stray", the median landed in the wrong place and
    # cropping would hide the track instead of the noise.
    return keep if keep.sum() >= lats.size * 0.5 else np.ones(lats.shape, bool)


def _valid_fixes(ts, vs, limit: float):
    """Timestamps and values with dropouts removed.

    Exactly 0 is the no-fix marker; a real reading lands on 0.0 to the last
    bit essentially never, and if it does, dropping that one sample changes
    nothing -- the neighbours interpolate straight through it.
    """
    m = np.isfinite(vs) & (vs != 0) & (np.abs(vs) <= limit)
    return ts[m], vs[m]


def _zoom_view(proj, zoom_percent: float) -> None:
    """Shrinks the view box about its centre so 100 shows the whole course."""
    factor = max(1.0, min(100.0, float(zoom_percent))) / 100.0
    if factor >= 1.0:
        return
    for lo_name, hi_name in (("view_lat_min", "view_lat_max"),
                             ("view_lon_min", "view_lon_max")):
        lo, hi = getattr(proj, lo_name), getattr(proj, hi_name)
        mid, half = (lo + hi) / 2, (hi - lo) / 2 * factor
        setattr(proj, lo_name, mid - half)
        setattr(proj, hi_name, mid + half)
    # The cached ranges were computed from the old bounds.
    proj._x_range = max(
        (proj.view_lon_max - proj.view_lon_min) * proj._cos_phi0, 1e-6)
    proj._y_range = max(proj.view_lat_max - proj.view_lat_min, 1e-6)


def presets() -> dict:
    """The shipped widget presets, as `load_widget_preset` reads them."""
    path = os.path.join(
        os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
        "assets", "widget_presets.json")
    if not os.path.exists(path):
        return {"presets": []}
    with open(path, encoding="utf-8") as fh:
        raw = json.load(fh)
    return {"presets": [{
        "name": name,
        "description": data.get("description", ""),
        "widgets": data.get("widgets", []),
    } for name, data in raw.items()]}


def _normalise_params(widget_type: str, params: dict) -> dict:
    """
    Turn a stored parameter block into schema field names and JSON values.

    Legacy INI files key parameters by their German dialog
    *label* ("Balken-Breite") and store colours as QColor dicts.
    """
    from widget_schemas import translate_params

    params = translate_params(widget_type, params)

    out = {}
    for key, value in params.items():
        if isinstance(value, dict) and value.get("_type") == "QColor":
            out[key] = "#{:02X}{:02X}{:02X}".format(
                int(value.get("red", 0)), int(value.get("green", 0)),
                int(value.get("blue", 0)))
        else:
            out[key] = value
    return out


def load_config(path: str) -> dict:
    """
    Read a project file: widgets (each with its own ``x``/``y``), paths,
    offset and timeline markers.

    Files from before the JSON format are INI; those still open, converted by
    ``_load_legacy_config``, and are written back as JSON on the next save.
    """
    with open(path, encoding="utf-8") as fh:
        text = fh.read()
    if not text.lstrip().startswith("{"):
        return _localise(_load_legacy_config(path), path)
    cfg = json.loads(text)
    return _localise({
        "video_path": cfg.get("video_path", ""),
        "mf4_path": cfg.get("mf4_path", ""),
        "timestamp_offset": float(cfg.get("timestamp_offset", 0.0)),
        "markers": [float(m) for m in cfg.get("markers", [])],
        "widgets": cfg.get("widgets", []),
    }, path)


def _load_legacy_config(path: str) -> dict:
    """Convert an old INI .cfg into the shape ``load_config`` returns."""
    cp = configparser.ConfigParser(interpolation=None)
    cp.read(path)
    positions = {}
    if cp.has_section("WidgetPositions"):
        for wid, raw in cp["WidgetPositions"].items():
            try:
                x, y = (float(n) for n in raw.split(","))
                # configparser lower-cased the keys ("AWD_Torque" was stored
                # as "awd_torque"), so match them back to widgets by lower case.
                positions[wid.lower()] = [x, y]
            except ValueError:
                pass  # a malformed entry must not lose the rest of the layout
    widgets = []
    if cp.has_section("DynamicWidgets"):
        for raw in cp["DynamicWidgets"].values():
            try:
                w = json.loads(raw)
            except json.JSONDecodeError:
                continue
            w["parameters"] = _normalise_params(
                w.get("widget_type", ""), w.get("parameters", {}))
            xy = positions.get(str(w.get("widget_id", "")).lower())
            if xy:
                w["x"], w["y"] = xy
            widgets.append(w)
    return {
        "video_path": cp.get("Paths", "video_path", fallback=""),
        "mf4_path": cp.get("Paths", "mf4_path", fallback=""),
        "timestamp_offset": cp.getfloat("Offsets", "timestamp_offset", fallback=0.0),
        "markers": [],
        "widgets": widgets,
    }


def _is_abs(p: str) -> bool:
    """Absolute on any OS: a config may come from a Mac or a Windows PC."""
    return os.path.isabs(p) or ntpath.isabs(p)


def _portable(value, base: str):
    """A path inside *base* becomes relative to it, so the project folder can
    move to another PC as a whole. Paths elsewhere stay absolute."""
    if not isinstance(value, str) or not value or not os.path.isabs(value):
        return value
    try:
        rel = os.path.relpath(value, base)
    except ValueError:  # another drive on Windows
        return value
    return value if rel.startswith(os.pardir) else rel.replace(os.sep, "/")


def _local(value, base: str):
    """Inverse of `_portable`. An absolute path that does not exist here (the
    config came from another PC) falls back to the same file name beside the
    config. Anything else is returned untouched -- widget icons are relative
    to the app, and resolveAsset in the UI handles those."""
    if not isinstance(value, str) or not value or not os.path.splitext(value)[1]:
        return value
    if _is_abs(value):
        if os.path.exists(value):
            return value
        cand = os.path.join(base, ntpath.basename(value))  # splits / and \
    else:
        cand = os.path.join(base, value)
    return os.path.normpath(cand) if os.path.exists(cand) else value


def _map_paths(cfg: dict, fn) -> dict:
    """Apply *fn* to the file paths and to every widget parameter; *fn* leaves
    non-path values alone."""
    return {**cfg,
            "video_path": fn(cfg["video_path"]),
            "mf4_path": fn(cfg["mf4_path"]),
            "widgets": [{**w, "parameters": {
                k: fn(v) for k, v in w.get("parameters", {}).items()}}
                if isinstance(w.get("parameters"), dict) else w
                for w in cfg["widgets"]]}


def _localise(cfg: dict, path: str) -> dict:
    return _map_paths(cfg, lambda v: _local(v, os.path.dirname(os.path.abspath(path))))


def save_config(path: str, video_path: str = "", mf4_path: str = "",
                timestamp_offset: float = 0.0, markers: list | None = None,
                widgets: list | None = None) -> dict:
    """Write the project file as JSON, with files beside it stored relative."""
    base = os.path.dirname(os.path.abspath(path))
    with open(path, "w", encoding="utf-8") as fh:
        json.dump(_map_paths({
            "video_path": video_path,
            "mf4_path": mf4_path,
            "timestamp_offset": timestamp_offset,
            "markers": markers or [],
            "widgets": widgets or [],
        }, lambda v: _portable(v, base)), fh, indent=2)
    return {"path": path}


METHODS = {
    "ping": ping,
    "open_mf4": open_mf4,
    "signal": signal,
    "describe": describe,
    "process": process,
    "widget_types": widget_types,
    "presets": presets,
    "course_path": course_path,
    "load_settings": load_settings,
    "save_settings": save_settings,
    "remember_recent": remember_recent,
    "probe_video": probe_video,
    "export_plan": export_plan,
    "encode_image": encode_image,
    "load_config": load_config,
    "save_config": save_config,
}


def main() -> None:
    # stdout is the protocol. Anything that prints -- a logger, a third-party
    # import banner, a stray debug print -- would otherwise land in the middle
    # of a JSON line and desynchronise the UI. hardware_encoder does exactly
    # this on its first use, so responses go to the real stdout and everything
    # else is diverted to stderr.
    out = sys.stdout
    sys.stdout = sys.stderr
    logging.basicConfig(
        stream=sys.stderr, level=logging.INFO,
        format="%(asctime)s [%(levelname)s] %(name)s: %(message)s",
        datefmt="%H:%M:%S")
    try:
        _serve(out)
    finally:
        sys.stdout = out


def _serve(out) -> None:
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        req_id = None
        try:
            req = json.loads(line)
            req_id = req.get("id")
            fn = METHODS[req["method"]]
            response = {"id": req_id, "ok": True,
                        "result": fn(**req.get("params", {}))}
        except Exception as e:
            # Never die on a bad request: the UI has no way to restart us
            # mid-session, and one malformed line must not lose loaded data.
            response = {"id": req_id, "ok": False,
                        "error": f"{type(e).__name__}: {e}"}
            if isinstance(e, UserMessage):
                response["error_key"] = e.template
                response["error_args"] = {k: str(v) for k, v in e.values.items()}
            print(traceback.format_exc(), file=sys.stderr, flush=True)
        out.buffer.write(_encode(response))
        out.flush()


def _encode(response: dict) -> bytes:
    """One response on the wire: its JSON line, then its blobs' bytes."""
    blobs: list[bytes] = []

    def blob(o):
        if not isinstance(o, Blob):
            raise TypeError(f"not JSON serializable: {type(o).__name__}")
        blobs.append(o)
        return {"$bin": len(blobs) - 1}

    line = json.dumps(response, default=blob)
    if blobs:
        # The lengths go last, once every blob has been met.
        line = line[:-1] + ', "bin": [' + ", ".join(str(len(b)) for b in blobs) + "]}"
    return b"".join([line.encode(), b"\n", *blobs])


if __name__ == "__main__":
    main()
