"""Round-trip checks for the Flutter stdio bridge."""
import base64
import io
import json
import os
import sys

import numpy as np
import pytest

sys.path.insert(0, "src")
import bridge  # noqa: E402


def call(method, **params):
    """Drive bridge.main() with one request line and return the response."""
    req = json.dumps({"id": 7, "method": method, "params": params})
    stdin, stdout, stderr = sys.stdin, sys.stdout, sys.stderr
    raw = io.BytesIO()
    out = io.TextIOWrapper(raw, encoding="utf-8")
    sys.stdin, sys.stdout, sys.stderr = io.StringIO(req + "\n"), out, io.StringIO()
    try:
        bridge.main()
        # Only the response may appear here; anything a handler prints is
        # diverted to stderr, which is what keeps the protocol parseable.
        return decode(raw.getvalue())
    finally:
        sys.stdin, sys.stdout, sys.stderr = stdin, stdout, stderr


def decode(wire: bytes) -> dict:
    """One response off the wire, its {"$bin": i} markers swapped for bytes."""
    line, _, body = wire.partition(b"\n")
    msg = json.loads(line)
    blobs, at = [], 0
    for n in msg.pop("bin", []):
        blobs.append(body[at:at + n])
        at += n
    assert at == len(body), "trailing bytes after the last blob"

    def fill(o):
        if isinstance(o, dict):
            return blobs[o["$bin"]] if "$bin" in o else {k: fill(v) for k, v in o.items()}
        return [fill(v) for v in o] if isinstance(o, list) else o
    return fill(msg)


def test_ping():
    assert call("ping") == {"id": 7, "ok": True, "result": {"pong": True}}


def test_unknown_method_reports_error_without_dying():
    r = call("nope")
    assert r["ok"] is False and r["id"] == 7 and "KeyError" in r["error"]


def test_malformed_line_reports_error():
    stdin, stdout, stderr = sys.stdin, sys.stdout, sys.stderr
    raw = io.BytesIO()
    out = io.TextIOWrapper(raw, encoding="utf-8")
    sys.stdin, sys.stdout, sys.stderr = io.StringIO("{not json\n"), out, io.StringIO()
    try:
        bridge.main()
    finally:
        sys.stdin, sys.stdout, sys.stderr = stdin, stdout, stderr
    assert decode(raw.getvalue())["ok"] is False


def test_a_handler_that_prints_does_not_corrupt_the_protocol():
    """hardware_encoder logs to stdout on first use; that must not be parsed."""
    bridge.METHODS["_noisy"] = lambda: (print("chatter"), {"fine": True})[1]
    try:
        assert call("_noisy") == {"id": 7, "ok": True, "result": {"fine": True}}
    finally:
        del bridge.METHODS["_noisy"]


def test_open_then_fetch_signal_round_trips_the_curve():
    t = np.array([0.0, 0.5, 1.0])
    v = np.array([10.0, 20.0, 30.0])
    bridge._signals.clear()
    bridge._signals["Speed"] = (t, v)
    bridge._units["Speed"] = "kph"

    assert bridge._describe("Speed") == {
        "name": "Speed", "unit": "kph", "count": 3,
        "min": 10.0, "max": 30.0, "t0": 0.0, "t1": 1.0,
    }
    r = call("signal", name="Speed")["result"]
    assert np.allclose(np.frombuffer(bytes(r["t"]), np.float32), t)
    assert np.allclose(np.frombuffer(bytes(r["v"]), np.float32), v)


def test_missing_signal_is_an_error_not_a_crash():
    bridge._signals.clear()
    assert call("signal", name="ghost")["ok"] is False


def test_open_real_mf4():
    """The one end-to-end check: a real file yields describable signals."""
    path = "assets/sample/sample.mf4"
    res = call("open_mf4", path=path)
    assert res["ok"] is True, res.get("error")
    sigs = res["result"]["signals"]
    assert sigs, "no numeric channels extracted"
    assert all(s["t1"] >= s["t0"] and s["count"] > 0 for s in sigs)
    # and every advertised signal is actually fetchable
    assert call("signal", name=sigs[0]["name"])["ok"] is True


def test_open_does_not_decode_channels_until_they_are_asked_for():
    """The listing comes from metadata; a 200 MB file must not land in RAM."""
    call("open_mf4", path="assets/sample/sample.mf4")
    name = sorted(bridge._meta)[0]
    assert bridge._meta[name]["min"] is None
    assert not bridge._signals, "open_mf4 decoded channels nobody asked for"

    described = call("describe", name=name)["result"]
    assert described["min"] is not None and described["max"] is not None
    assert list(bridge._signals) == [name]


def test_widget_types_returns_schemas_for_every_registered_widget():
    r = call("widget_types")
    assert r["ok"] is True, r.get("error")
    types = r["result"]["types"]
    names = {t["name"] for t in types}
    assert {"Gauge Widget", "Text Widget", "Course Widget"} <= names
    for t in types:
        assert t["fields"], f"{t['name']} has no schema"
        for f in t["fields"]:
            assert {"name", "type", "label", "default"} <= f.keys()
            # everything must survive a JSON round trip
            json.dumps(f)


def test_config_round_trip_preserves_paths_offset_markers_and_widgets(tmp_path):
    cfg = str(tmp_path / "layout.cfg")
    widgets = [{"widget_id": "speed", "widget_type": "Text Widget",
                "parameters": {"signal_name": "V", "text_size": 14},
                "x": 0.1, "y": 0.9}]
    call("save_config", path=cfg, video_path="/v.mp4", mf4_path="/d.mf4",
         timestamp_offset=1.25, markers=[3.5, 12.0], widgets=widgets)
    got = call("load_config", path=cfg)["result"]
    assert got == {"video_path": "/v.mp4", "mf4_path": "/d.mf4",
                   "timestamp_offset": 1.25, "markers": [3.5, 12.0],
                   "widgets": widgets}


def test_load_config_survives_a_corrupt_position_entry(tmp_path):
    cfg = tmp_path / "bad.cfg"
    cfg.write_text(
        "[Paths]\nvideo_path = \nmf4_path = \n"
        "[Offsets]\ntimestamp_offset = 0\n"
        "[WidgetPositions]\ngood = 0.5,0.5\nbad = not-a-point\n"
        "[DynamicWidgets]\n"
        'good = {"widget_type": "Ghost", "widget_id": "good", "parameters": {}}\n'
        'bad = {"widget_type": "Ghost", "widget_id": "bad", "parameters": {}}\n'
    )
    got = call("load_config", path=str(cfg))["result"]
    good, bad = got["widgets"]
    assert (good["x"], good["y"]) == (0.5, 0.5)
    assert "x" not in bad


def test_every_registered_widget_is_covered_by_the_dart_render_tests():
    """
    Adding a widget type in Python must not silently ship an unrendered box in
    the Flutter UI. The Dart suite renders one spec per type; this pins the two
    lists together.
    """
    dart = open("app/test/overlay_test.dart").read()
    registered = {t["name"] for t in call("widget_types")["result"]["types"]}
    missing = {n for n in registered if f"'{n}':" not in dart}
    assert not missing, f"not rendered by the Flutter UI tests: {sorted(missing)}"


def test_jsonable_coerces_defaults_json_cannot_carry():
    """
    Widget schemas are written by hand across 13 classes; a numpy default
    there must degrade to a string, not take the whole schema request down
    and leave the config dialog empty.
    """
    class Awkward:
        def __repr__(self):
            return "<awkward>"

    assert bridge._jsonable(np.float32(2.5)) == "2.5"
    assert bridge._jsonable(Awkward()) == "<awkward>"
    for v in (None, True, 3, 2.5, "x"):
        assert bridge._jsonable(v) is v


def test_presets_are_exposed_with_names_descriptions_and_widgets():
    r = call("presets")
    assert r["ok"] is True, r.get("error")
    names = {p["name"] for p in r["result"]["presets"]}
    assert "Motorsport Basis" in names
    for p in r["result"]["presets"]:
        assert p["widgets"], f"preset {p['name']} is empty"
        for w in p["widgets"]:
            assert "widget_type" in w and "parameters" in w


def test_preset_widget_types_all_exist_in_the_registry():
    """A preset naming a type nobody registered would add an invisible widget."""
    known = {t["name"] for t in call("widget_types")["result"]["types"]}
    for p in call("presets")["result"]["presets"]:
        for w in p["widgets"]:
            assert w["widget_type"] in known, \
                f"preset '{p['name']}' uses unknown type {w['widget_type']!r}"


def _gps_fixture():
    """A closed square lap, walked twice, at ~48N 9E."""
    t = np.linspace(0, 20, 400)
    ang = np.linspace(0, 4 * np.pi, 400)
    bridge._signals.clear()
    bridge._signals["LAT"] = (t, 48.0 + 0.001 * np.sin(ang))
    bridge._signals["LON"] = (t, 9.0 + 0.001 * np.cos(ang))
    bridge._signals["SPD"] = (t, 50 + 30 * np.sin(ang))
    return t


def test_course_path_returns_normalised_points():
    _gps_fixture()
    r = call("course_path", lat_signal="LAT", lon_signal="LON",
             downsample_factor=1)
    assert r["ok"] is True, r.get("error")
    res = r["result"]
    xs = np.frombuffer(bytes(res["x"]), np.float32)
    ys = np.frombuffer(bytes(res["y"]), np.float32)
    assert res["count"] == len(xs) == len(ys)
    # The widget scales these by its own size, so they must be a unit square.
    assert xs.min() >= -0.01 and xs.max() <= 1.01
    assert ys.min() >= -0.01 and ys.max() <= 1.01
    assert np.ptp(xs) > 0.5 and np.ptp(ys) > 0.5, "track collapsed to a point"


def test_course_path_timestamps_line_up_with_the_points():
    _gps_fixture()
    res = call("course_path", lat_signal="LAT", lon_signal="LON",
               downsample_factor=1)["result"]
    ts = np.frombuffer(bytes(res["t"]), np.float32)
    assert len(ts) == res["count"]
    assert np.all(np.diff(ts) >= 0), "timestamps must stay monotonic"


def test_course_path_downsampling_thins_the_trace():
    _gps_fixture()
    full = call("course_path", lat_signal="LAT", lon_signal="LON",
                downsample_factor=1)["result"]["count"]
    thin = call("course_path", lat_signal="LAT", lon_signal="LON",
                downsample_factor=10)["result"]["count"]
    assert thin < full and thin > 10


def test_course_path_colours_every_point_when_a_colour_signal_is_given():
    _gps_fixture()
    res = call("course_path", lat_signal="LAT", lon_signal="LON",
               color_signal="SPD", downsample_factor=1)["result"]
    colors = np.frombuffer(bytes(res["colors"]), np.uint32)
    assert len(colors) == res["count"]
    assert (colors >> 24 == 0xFF).all(), "colours must be opaque"
    assert len(set(colors.tolist())) > 10, "gradient collapsed to one colour"


def test_course_path_without_a_colour_signal_reports_no_colours():
    _gps_fixture()
    res = call("course_path", lat_signal="LAT", lon_signal="LON")["result"]
    assert res["colors"] is None


def test_course_path_resamples_longitude_onto_the_latitude_clock():
    """The two GPS channels are logged independently and need not align."""
    bridge._signals.clear()
    bridge._signals["LAT"] = (np.linspace(0, 10, 100), np.linspace(48, 48.01, 100))
    bridge._signals["LON"] = (np.linspace(0, 10, 37), np.linspace(9, 9.01, 37))
    res = call("course_path", lat_signal="LAT", lon_signal="LON",
               downsample_factor=1)["result"]
    assert res["count"] == 100


def test_course_path_rejects_missing_gps_signals():
    bridge._signals.clear()
    assert call("course_path", lat_signal="nope", lon_signal="also")["ok"] is False


def test_course_path_rejects_a_trace_with_no_usable_fix():
    bridge._signals.clear()
    nan = np.full(50, np.nan)
    bridge._signals["LAT"] = (np.linspace(0, 5, 50), nan)
    bridge._signals["LON"] = (np.linspace(0, 5, 50), nan)
    r = call("course_path", lat_signal="LAT", lon_signal="LON")
    assert r["ok"] is False and "valid GPS" in r["error"]


def test_course_path_finds_laps_from_a_track_percent_trigger():
    _gps_fixture()
    res = call("course_path", lat_signal="LAT", lon_signal="LON",
               downsample_factor=1, lap_finish_track_percent=0.0,
               lap_min_time_s=1.0)["result"]
    assert res.get("lap_error") is None, res.get("lap_error")
    assert res["finish"] is not None
    for start, end in res["laps"]:
        assert end > start


@pytest.fixture(autouse=True)
def isolated_settings(tmp_path, monkeypatch):
    """Never touch the developer's real ~/.traceoverlay/settings.json."""
    monkeypatch.setattr(bridge, "SETTINGS_PATH", str(tmp_path / "settings.json"))


def test_settings_start_from_defaults_when_no_file_exists():
    s = call("load_settings")["result"]
    assert s == bridge.SETTINGS_DEFAULTS
    assert s["quality_preset"] == "balanced" and s["use_gpu"] is True


def test_saving_one_setting_leaves_the_others_alone():
    call("save_settings", theme="light")
    s = call("load_settings")["result"]
    assert s["theme"] == "light"
    assert s["codec"] == "h264"


def test_unknown_settings_keys_are_dropped():
    # Otherwise a renamed key accumulates forever in everyone's settings file.
    call("save_settings", theme="light", nonsense=1)
    assert "nonsense" not in call("load_settings")["result"]


def test_a_corrupt_settings_file_falls_back_to_defaults():
    with open(bridge.SETTINGS_PATH, "w") as fh:
        fh.write("{not json")
    assert call("load_settings")["result"] == bridge.SETTINGS_DEFAULTS


def test_recent_files_are_newest_first_without_duplicates():
    call("remember_recent", kind="video", path="/a.mp4")
    call("remember_recent", kind="video", path="/b.mp4")
    call("remember_recent", kind="video", path="/a.mp4")
    assert call("load_settings")["result"]["recent_video"] == ["/a.mp4", "/b.mp4"]


def test_recent_files_respect_the_configured_maximum():
    call("save_settings", max_recent_files=3)
    for i in range(6):
        call("remember_recent", kind="video", path=f"/{i}.mp4")
    recent = call("load_settings")["result"]["recent_video"]
    assert recent == ["/5.mp4", "/4.mp4", "/3.mp4"]


def test_recent_lists_are_kept_apart_by_kind():
    call("remember_recent", kind="video", path="/v.mp4")
    call("remember_recent", kind="mf4", path="/d.mf4")
    s = call("load_settings")["result"]
    assert s["recent_video"] == ["/v.mp4"] and s["recent_mf4"] == ["/d.mf4"]


def test_an_unknown_recent_kind_is_an_error():
    assert call("remember_recent", kind="bogus", path="/x")["ok"] is False


VIDEO = "assets/sample/sample.mp4"


def test_probe_video_reports_a_usable_timeline():
    r = call("probe_video", path=VIDEO)
    assert r["ok"] is True, r.get("error")
    info = r["result"]
    assert info["width"] > 0 and info["height"] > 0
    assert info["fps"] > 0 and info["frame_count"] > 0
    assert info["duration"] == pytest.approx(
        info["frame_count"] / info["fps"])


def test_probe_video_reports_the_displayed_shape_of_non_square_pixels(tmp_path):
    # An action cam's 3072x2304 at SAR 9:16 plays as a 3:4 portrait; exporting
    # the stored 4:3 frame squashed it and put every widget in the wrong place.
    import subprocess
    from hardware_encoder import FFMPEG

    src = str(tmp_path / "sar.mp4")
    subprocess.run([FFMPEG, "-v", "error", "-f", "lavfi", "-i",
                    "color=black:s=320x240:d=0.2", "-vf", "setsar=9/16",
                    src], check=True)
    info = call("probe_video", path=src)["result"]
    assert (info["width"], info["height"]) == (180, 240)


def test_probe_video_reports_a_rotated_clip_upright(tmp_path):
    # A clip stored 3072x2304 with a 90 degree flag plays portrait; ffmpeg
    # rotates it on decode, so a landscape plan squeezed it into landscape.
    import subprocess
    from hardware_encoder import FFMPEG

    flat, src = str(tmp_path / "flat.mp4"), str(tmp_path / "rot.mp4")
    subprocess.run([FFMPEG, "-v", "error", "-f", "lavfi", "-i",
                    "color=black:s=320x240:d=0.2", flat], check=True)
    # -display_rotation needs ffmpeg >= 6; older ffmpeg (Ubuntu 22.04 CI)
    # writes the same display matrix from the "rotate" stream tag.
    if subprocess.run([FFMPEG, "-v", "error", "-display_rotation", "90",
                       "-i", flat, "-c", "copy", src]).returncode != 0:
        subprocess.run([FFMPEG, "-v", "error", "-y", "-i", flat, "-c", "copy",
                        "-metadata:s:v:0", "rotate=90", src], check=True)
    info = call("probe_video", path=src)["result"]
    assert (info["width"], info["height"]) == (240, 320)


def test_probe_video_rejects_a_file_it_cannot_read(tmp_path):
    junk = tmp_path / "not-a-video.mp4"
    junk.write_bytes(b"nope")
    r = call("probe_video", path=str(junk))
    assert r["ok"] is False and "cannot read video" in r["error"]


def test_export_plan_builds_a_runnable_ffmpeg_command(tmp_path):
    out = str(tmp_path / "out.mp4")
    plan = call("export_plan", video_path=VIDEO, output_path=out)["result"]
    argv = plan["argv"]
    assert os.path.basename(argv[0]).startswith("ffmpeg")
    assert argv[-1] == out
    # Source first, overlay pipe second -- the filter graph indexes them.
    assert argv.index("-i") < argv.index("-")
    assert VIDEO in argv
    assert "rawvideo" in argv and "rgba" in argv
    assert any("overlay=0:0" in a for a in argv)
    assert "-c:v" in argv, "no encoder selected"
    assert plan["encoder"] and isinstance(plan["hardware"], bool)


def test_export_plan_carries_the_source_audio_across():
    plan = call("export_plan", video_path=VIDEO, output_path="/tmp/o.mp4")["result"]
    argv = plan["argv"]
    # Optional mapping: a video with no audio track must still export.
    assert "0:a:0?" in argv
    assert "aac" in argv


def test_export_plan_tags_bt709_so_colours_do_not_shift():
    plan = call("export_plan", video_path=VIDEO, output_path="/tmp/o.mp4")["result"]
    graph = next(a for a in plan["argv"] if "overlay=" in a)
    assert "out_color_matrix=bt709" in graph
    assert "colorspace=bt709" in graph


@pytest.mark.parametrize("preset,expected", [
    ("native", None), ("720p", (1280, 720)), ("1080p", (1920, 1080)),
    ("4k", (3840, 2160)),
])
def test_export_plan_honours_the_resolution_preset(preset, expected):
    plan = call("export_plan", video_path=VIDEO, output_path="/tmp/o.mp4",
                settings={"resolution": preset})["result"]
    if expected is None:
        assert (plan["width"], plan["height"]) == (
            plan["source_width"], plan["source_height"])
    else:
        assert (plan["width"], plan["height"]) == expected


def test_export_plan_keeps_a_portrait_source_upright(tmp_path):
    """A preset must not squeeze a portrait video into a landscape frame."""
    import subprocess
    tall = str(tmp_path / "tall.mp4")
    made = subprocess.run(
        ["ffmpeg", "-y", "-f", "lavfi",
         "-i", "testsrc=size=480x640:rate=10:duration=1", tall],
        capture_output=True)
    if made.returncode != 0:
        pytest.skip("ffmpeg unavailable")

    plan = call("export_plan", video_path=tall, output_path="/tmp/o.mp4",
                settings={"resolution": "720p"})["result"]
    assert (plan["width"], plan["height"]) == (720, 960)
    assert "setsar=1" in plan["argv"][plan["argv"].index("-filter_complex") + 1]


def test_export_plan_always_yields_even_dimensions(tmp_path):
    """yuv420p cannot encode an odd width or height."""
    import subprocess
    odd = str(tmp_path / "odd.mp4")
    made = subprocess.run(
        ["ffmpeg", "-y", "-f", "lavfi",
         "-i", "testsrc=size=321x241:rate=10:duration=1",
         "-pix_fmt", "yuv444p", odd],
        capture_output=True)
    if made.returncode != 0:
        pytest.skip("ffmpeg unavailable")

    native = call("export_plan", video_path=odd, output_path="/tmp/o.mp4")["result"]
    assert (native["source_width"], native["source_height"]) == (321, 241)
    assert native["width"] % 2 == 0 and native["height"] % 2 == 0
    assert (native["width"], native["height"]) == (320, 240)


def test_export_plan_applies_a_custom_bitrate_only_when_enabled():
    def bitrate(**settings):
        argv = call("export_plan", video_path=VIDEO, output_path="/tmp/o.mp4",
                    settings=settings)["result"]["argv"]
        return argv[argv.index("-b:v") + 1] if "-b:v" in argv else None

    assert bitrate(custom_bitrate_enabled=True, custom_bitrate_mbps=25.0) == "25.0M"
    assert bitrate(custom_bitrate_enabled=False, custom_bitrate_mbps=25.0) != "25.0M"


def test_export_plan_switches_codec_family():
    def codec(family):
        argv = call("export_plan", video_path=VIDEO, output_path="/tmp/o.mp4",
                    settings={"codec": family})["result"]["argv"]
        return argv[argv.index("-c:v") + 1]

    assert "264" in codec("h264")
    assert "265" in codec("h265") or "hevc" in codec("h265")


def test_export_plan_overlay_stream_matches_the_output_size():
    plan = call("export_plan", video_path=VIDEO, output_path="/tmp/o.mp4",
                settings={"resolution": "720p"})["result"]
    argv = plan["argv"]
    assert argv[argv.index("-video_size") + 1] == "1280x720"
    assert argv[argv.index("-framerate") + 1] == str(plan["fps"])


def test_encode_image_writes_each_supported_format(tmp_path):
    import cv2
    rgba = np.zeros((4, 6, 4), dtype=np.uint8)
    rgba[:, :, 0] = 255      # red
    rgba[:, :, 3] = 255      # opaque
    payload = base64.b64encode(rgba.tobytes()).decode()
    for fmt, ext in [("png", ".png"), ("jpeg", ".jpg"), ("bmp", ".bmp")]:
        path = str(tmp_path / f"shot.{fmt}")
        got = call("encode_image", rgba=payload, width=6, height=4,
                   path=path, image_format=fmt)
        assert got["ok"] is True, got.get("error")
        written = got["result"]["path"]
        assert written.endswith(ext)
        img = cv2.imread(written)
        assert img.shape[:2] == (4, 6)
        # cv2 is BGR: our red must survive the channel swap.
        assert img[0, 0][2] > 200 and img[0, 0][0] < 50


def test_encode_image_rejects_a_buffer_of_the_wrong_size(tmp_path):
    r = call("encode_image", rgba=base64.b64encode(b"\x00" * 8).decode(),
             width=100, height=100, path=str(tmp_path / "x.png"))
    assert r["ok"] is False and "expected" in r["error"]


REAL_CONFIG = "assets/sample/legacy.cfg"


def test_a_legacy_config_loads_with_schema_field_names():
    """
    Old .cfg files key parameters by their German dialog label, not by the
    schema field name, so an untranslated load leaves every widget on defaults.
    """
    cfg = call("load_config", path=REAL_CONFIG)["result"]
    by_id = {w["widget_id"]: w for w in cfg["widgets"]}

    awd = by_id["AWD_Torque"]["parameters"]
    assert awd["fl_signal"] == "Motor1_TorqueCurrent"
    assert awd["rr_signal"] == "Motor4_TorqueCurrent"
    assert awd["bar_width"] == 50 and awd["max_val"] == 100.0

    dual = by_id["Driver Inputs"]["parameters"]
    assert dual["signal1_name"] == "Driver_Apps"
    assert dual["signal2_name"] == "Driver_Brakpresf"
    assert dual["signal3_name"] == "Driver_Brakpresr"

    chart = by_id["Driver Input Chart"]["parameters"]
    assert chart["y_max"] == 100.0 and chart["time_window"] == 10.0
    assert chart["signal1_name"] == "Driver_Apps"
    assert chart["show_border"] is False

    rot = by_id["Steering_Wheel"]["parameters"]
    assert rot["max_angle_left"] == -90.0 and rot["max_angle_right"] == 90.0


def test_qcolor_parameters_become_hex_strings():
    """The UI reads colours as #RRGGBB; a QColor dict renders as nothing."""
    cfg = call("load_config", path=REAL_CONFIG)["result"]
    chart = next(w for w in cfg["widgets"]
                 if w["widget_id"] == "Driver Input Chart")["parameters"]
    assert chart["signal1_color"] == "#05ED00"
    assert chart["signal2_color"] == "#F5092C"
    for key, value in chart.items():
        assert not isinstance(value, dict), f"{key} did not survive translation"


def test_legacy_positions_land_on_their_widgets_despite_case_folding():
    """
    configparser folded "AWD_Torque" to "awd_torque" in old files; an
    exact-case match would leave every widget at the default spot.
    """
    cfg = call("load_config", path=REAL_CONFIG)["result"]
    assert "AWD_Torque" in [w["widget_id"] for w in cfg["widgets"]]
    for w in cfg["widgets"]:
        assert "x" in w and "y" in w, w["widget_id"]


def test_every_widget_in_a_real_config_maps_onto_its_schema():
    """A leftover label means that parameter silently does nothing."""
    cfg = call("load_config", path=REAL_CONFIG)["result"]
    schemas = {t["name"]: {f["name"] for f in t["fields"]}
               for t in call("widget_types")["result"]["types"]}
    for w in cfg["widgets"]:
        known = schemas.get(w["widget_type"])
        if known is None:
            continue
        unknown = set(w["parameters"]) - known
        assert not unknown, f"{w['widget_id']}: untranslated {sorted(unknown)}"


def test_an_unknown_widget_type_keeps_its_raw_parameters(tmp_path):
    cfg = tmp_path / "x.cfg"
    cfg.write_text(
        "[Paths]\nvideo_path = \nmf4_path = \n[Offsets]\ntimestamp_offset = 0\n"
        "[WidgetPositions]\n[DynamicWidgets]\n"
        'ghost = {"widget_type": "Ghost", "widget_id": "g", '
        '"parameters": {"Breite": 5}}\n'
    )
    got = call("load_config", path=str(cfg))["result"]
    assert got["widgets"][0]["parameters"] == {"Breite": 5}


def test_course_widget_exposes_the_lap_overlay_position():
    """The kwargs existed but were not configurable from the dialog."""
    types = {t["name"]: t for t in call("widget_types")["result"]["types"]}
    fields = {f["name"]: f for f in types["Course Widget"]["fields"]}
    for axis in ("x", "y"):
        f = fields[f"lap_overlay_pos_{axis}_percent"]
        assert f["default"] == 50.0, "the PyQt default is centred"
        assert f["min"] == 0.0 and f["max"] == 100.0
        assert f["group"] == "Lap-Trigger"


def test_course_path_fits_the_whole_track_by_default():
    """
    calculate_bounds reads zoom_percent as a quantile, which on a real lap
    crops the ends of the track: at the old default of 95 on this file, 348 of
    4439 points fell outside the box and y reached 5.3. The PyQt scene does not
    clip so that overflow drew over its neighbours; clipped, it is a cut-off
    track.
    """
    _gps_fixture()
    res = call("course_path", lat_signal="LAT", lon_signal="LON",
               downsample_factor=1)["result"]
    xs = np.frombuffer(bytes(res["x"]), np.float32)
    ys = np.frombuffer(bytes(res["y"]), np.float32)
    assert xs.min() >= -1e-6 and xs.max() <= 1 + 1e-6
    assert ys.min() >= -1e-6 and ys.max() <= 1 + 1e-6
    # ...and it fills the box, rather than fitting by shrinking to a dot.
    assert np.ptp(xs) > 0.99 and np.ptp(ys) > 0.99


def test_course_zoom_percent_zooms_about_the_centre():
    _gps_fixture()

    def spread(zoom):
        res = call("course_path", lat_signal="LAT", lon_signal="LON",
                   downsample_factor=1, zoom_percent=zoom)["result"]
        xs = np.frombuffer(bytes(res["x"]), np.float32)
        return np.ptp(xs)

    assert spread(100) == pytest.approx(1.0, abs=1e-3)
    assert spread(50) == pytest.approx(2.0, abs=1e-2), "50 % shows half the box"
    assert spread(25) > spread(50) > spread(100)


def test_course_zoom_percent_is_clamped():
    """A zoom of 0 divides the view to nothing and blows the coordinates up."""
    _gps_fixture()

    def spread(zoom):
        res = call("course_path", lat_signal="LAT", lon_signal="LON",
                   downsample_factor=1, zoom_percent=zoom)["result"]
        return np.ptp(np.frombuffer(bytes(res["x"]), np.float32))

    assert spread(0) == pytest.approx(spread(1))
    assert spread(-10) == pytest.approx(spread(1))
    assert spread(500) == pytest.approx(spread(100))


def test_the_course_schema_default_fits():
    types = {t["name"]: t for t in call("widget_types")["result"]["types"]}
    fields = {f["name"]: f for f in types["Course Widget"]["fields"]}
    assert fields["zoom_percent"]["default"] == 100


def test_course_path_drops_samples_with_no_gps_fix():
    """
    A receiver with no fix reports exactly (0, 0). Those points stretch the
    bounds from a few hundred metres to half the planet, leaving the real track
    a dot in the corner -- and a quantile crop does not remove them, because on
    a real log they are 3.1 % of the file, past the 2.5 % default.
    """
    bridge._signals.clear()
    t = np.linspace(0, 10, 100)
    lat = np.full(100, 45.75)
    lon = np.full(100, 16.07)
    lat[:20] += np.linspace(0, 0.001, 20)
    lon[:20] += np.linspace(0, 0.001, 20)
    lat[50:55] = 0.0          # dropout
    lon[50:55] = 0.0
    bridge._signals["LAT"] = (t, lat)
    bridge._signals["LON"] = (t, lon)

    res = call("course_path", lat_signal="LAT", lon_signal="LON",
               downsample_factor=1)["result"]
    assert res["count"] == 95, "the five no-fix samples should be gone"
    xs = np.frombuffer(bytes(res["x"]), np.float32)
    ys = np.frombuffer(bytes(res["y"]), np.float32)
    assert xs.min() >= -1e-6 and xs.max() <= 1 + 1e-6
    assert np.ptp(xs) > 0.99 and np.ptp(ys) > 0.99


def test_course_path_drops_impossible_coordinates():
    bridge._signals.clear()
    t = np.linspace(0, 10, 50)
    lat = np.linspace(45.0, 45.01, 50)
    lon = np.linspace(16.0, 16.01, 50)
    lat[10] = 500.0     # out of range, not a dropout
    lon[20] = -900.0
    bridge._signals["LAT"] = (t, lat)
    bridge._signals["LON"] = (t, lon)
    res = call("course_path", lat_signal="LAT", lon_signal="LON",
               downsample_factor=1)["result"]
    # The timeline follows the latitude channel, which lost one sample; the
    # bad longitude is dropped from its own channel and interpolated over.
    assert res["count"] == 49
    xs = np.frombuffer(bytes(res["x"]), np.float32)
    assert xs.min() >= -1e-6 and xs.max() <= 1 + 1e-6


def test_a_sample_exactly_on_the_equator_is_treated_as_a_dropout():
    """
    Exactly 0 is the no-fix marker. A real reading lands on 0.0 to the last bit
    essentially never, and dropping that one sample changes nothing: the
    neighbours interpolate straight through it.
    """
    bridge._signals.clear()
    t = np.linspace(0, 10, 41)
    lat = np.linspace(-0.01, 0.01, 41)
    assert lat[20] == 0.0
    bridge._signals["LAT"] = (t, lat)
    bridge._signals["LON"] = (t, np.linspace(9.0, 9.01, 41))
    res = call("course_path", lat_signal="LAT", lon_signal="LON",
               downsample_factor=1)["result"]
    assert res["count"] == 40
    ys = np.frombuffer(bytes(res["y"]), np.float32)
    # Still one straight run: the gap where the sample was is simply twice the
    # usual spacing, not a kink or a jump.
    steps = np.abs(np.diff(ys))
    assert np.all(np.diff(ys) < 0) or np.all(np.diff(ys) > 0)
    assert steps.max() <= 3 * np.median(steps)


def test_a_dropout_in_one_channel_is_removed_before_resampling():
    """
    The channels have their own clocks, so filtering the pair after np.interp
    misses it: a zero latitude blended with a real longitude gives a point
    halfway to Null Island, which no paired test catches. On a real log
    that left 1200 GPS points up to 1.7 degrees off the track.
    """
    bridge._signals.clear()
    t = np.linspace(0, 10, 101)
    lat = np.full(101, 45.75)
    # Longitude on its own clock, so interpolation would smear the dropout.
    lon_t = np.linspace(0, 10, 61)
    lat = lat + np.linspace(0, 0.002, 101)
    lat[40:45] = 0.0        # zeroed after the ramp, or they are not dropouts
    bridge._signals["LAT"] = (t, lat)
    bridge._signals["LON"] = (lon_t, 16.07 + np.linspace(0, 0.002, 61))
    res = call("course_path", lat_signal="LAT", lon_signal="LON",
               downsample_factor=1)["result"]
    ys = np.frombuffer(bytes(res["y"]), np.float32)
    assert res["count"] == 96
    assert ys.min() >= -1e-6 and ys.max() <= 1 + 1e-6
    # No point stranded far from its neighbours.
    assert np.abs(np.diff(ys)).max() < 0.2


def test_a_dropout_in_the_longitude_channel_is_removed_too():
    """The mirror of the latitude case; both channels drop out."""
    bridge._signals.clear()
    lat_t = np.linspace(0, 10, 101)
    lon_t = np.linspace(0, 10, 61)
    lon = 16.07 + np.linspace(0, 0.002, 61)
    lon[25:30] = 0.0
    bridge._signals["LAT"] = (lat_t, 45.75 + np.linspace(0, 0.002, 101))
    bridge._signals["LON"] = (lon_t, lon)
    res = call("course_path", lat_signal="LAT", lon_signal="LON",
               downsample_factor=1)["result"]
    xs = np.frombuffer(bytes(res["x"]), np.float32)
    assert xs.min() >= -1e-6 and xs.max() <= 1 + 1e-6
    # A smeared dropout shows up as one point stranded far from its neighbours.
    assert np.abs(np.diff(xs)).max() < 0.2


def test_course_path_fits_a_real_gps_channel_with_dropouts():
    call("open_mf4", path="assets/sample/sample.mf4")
    res = call("course_path", lat_signal="GPS_Latitude",
               lon_signal="GPS_Longitude", zoom_percent=100)["result"]
    xs = np.frombuffer(bytes(res["x"]), np.float32)
    ys = np.frombuffer(bytes(res["y"]), np.float32)
    assert np.ptp(xs) == pytest.approx(1.0, abs=1e-3)
    assert np.ptp(ys) == pytest.approx(1.0, abs=1e-3)
    assert xs.min() >= -1e-6 and xs.max() <= 1 + 1e-6


def _barcelona_track(strays: int = 0):
    """A 200 m track, optionally with a few fixes from the wrong continent."""
    n = 400
    t = np.linspace(0, 40, n)
    ang = np.linspace(0, 2 * np.pi, n)
    lat = 41.5734 + 0.0009 * np.sin(ang)
    lon = 2.2611 + 0.0009 * np.cos(ang)
    for i in range(strays):
        lat[10 + i * 3] = 33.0        # neither zero nor out of range: just wrong
        lon[10 + i * 3] = 32.3
    bridge._signals.clear()
    bridge._signals["LAT"] = (t, lat)
    bridge._signals["LON"] = (t, lon)


def _projected(**kw):
    res = call("course_path", lat_signal="LAT", lon_signal="LON",
               downsample_factor=1, **kw)["result"]
    return (np.frombuffer(bytes(res["x"]), np.float32),
            np.frombuffer(bytes(res["y"]), np.float32),
            res["count"])


def test_a_stray_fix_does_not_collapse_the_course():
    """
    A receiver still acquiring emits coordinates that are neither zero nor out
    of range, just wrong. Nico_Endu_FSS.mf4 has 35 of them 2400-2700 km from a
    Barcelona track whose own points span 190 m; fitting to those bounds leaves
    the course a dot in the corner.
    """
    _barcelona_track(strays=12)
    xs, ys, count = _projected()
    assert count == 388, "the strays should be gone"
    # ...and the track fills the widget rather than hiding in a corner.
    assert np.ptp(xs) > 0.99 and np.ptp(ys) > 0.99
    assert np.hypot(np.diff(xs), np.diff(ys)).max() < 0.1


def test_a_clean_track_is_left_alone():
    _barcelona_track()
    _, _, before = _projected()
    assert before == 400


def test_a_long_course_is_not_mistaken_for_strays():
    """A 20 km circuit is still a course; only hundreds of km is a bad fix."""
    n = 300
    t = np.linspace(0, 30, n)
    ang = np.linspace(0, 2 * np.pi, n)
    bridge._signals.clear()
    bridge._signals["LAT"] = (t, 41.5 + 0.09 * np.sin(ang))   # ~20 km across
    bridge._signals["LON"] = (t, 2.2 + 0.09 * np.cos(ang))
    _, _, count = _projected()
    assert count == n


def test_when_most_fixes_look_stray_nothing_is_dropped():
    """The median landed in the noise; cropping would hide the track."""
    n = 100
    t = np.linspace(0, 10, n)
    lat = np.full(n, 41.57)
    lon = np.full(n, 2.26)
    lat[:70] = np.linspace(30.0, 45.0, 70)   # scattered over thousands of km
    lon[:70] = np.linspace(2.0, 30.0, 70)
    bridge._signals.clear()
    bridge._signals["LAT"] = (t, lat)
    bridge._signals["LON"] = (t, lon)
    _, _, count = _projected()
    assert count == n


def test_export_plan_trims_to_the_requested_range():
    full = call("export_plan", video_path=VIDEO, output_path="/tmp/o.mp4")["result"]
    part = call("export_plan", video_path=VIDEO, output_path="/tmp/o.mp4",
                start=0.5, end=1.0)["result"]
    argv = part["argv"]
    # Seek must be an input option, before the source's -i.
    assert argv.index("-ss") < argv.index(VIDEO)
    assert part["start"] == 0.5
    assert part["frame_count"] == round(0.5 * full["fps"])
    bad = call("export_plan", video_path=VIDEO, output_path="/tmp/o.mp4",
               start=1.0, end=0.5)
    assert bad["ok"] is False


def test_config_travels_with_its_folder_to_another_pc(tmp_path):
    """Files beside the config are stored relative; a foreign absolute path
    falls back to the same name beside the config."""
    src, dst = tmp_path / "pc1", tmp_path / "pc2"
    src.mkdir()
    for f in ("run.mp4", "run.mf4", "logo.png"):
        (src / f).write_bytes(b"x")
    widgets = [{"widget_id": "img", "widget_type": "Image Widget",
                "parameters": {"image_path": str(src / "logo.png"),
                               "icon": "assets/icons/fan.png"}}]
    cfg = str(src / "layout.cfg")
    call("save_config", path=cfg, video_path=str(src / "run.mp4"),
         mf4_path="C:\\Users\\someone\\run.mf4", widgets=widgets)
    assert json.load(open(cfg))["video_path"] == "run.mp4"

    src.rename(dst)
    got = call("load_config", path=str(dst / "layout.cfg"))["result"]
    assert got["video_path"] == str(dst / "run.mp4")
    assert got["mf4_path"] == str(dst / "run.mf4")
    params = got["widgets"][0]["parameters"]
    assert params["image_path"] == str(dst / "logo.png")
    assert params["icon"] == "assets/icons/fan.png"


def test_channels_of_one_group_share_their_time_base():
    """The UI lists the time bases it holds and is not sent them again."""
    bridge.open_mf4("assets/sample/sample.mf4")
    try:
        names = [n for n in sorted(bridge._meta) if bridge._meta[n]["_at"][0] ==
                 bridge._meta["GPS_Latitude"]["_at"][0]][:2]
        first = call("signal", name=names[0])["result"]
        second = call("signal", name=names[1], known=[first["tkey"]])["result"]
        assert first["tkey"] and second["tkey"] == first["tkey"]
        assert "t" not in second
        t = np.frombuffer(first["t"], np.float32)
        assert t.size == np.frombuffer(second["v"], np.float32).size
        assert "t" in call("signal", name=names[1])["result"]
    finally:
        bridge._signals.clear()


def test_signal_to_variable_name():
    assert bridge.signal_to_variable_name("Vehicle Speed [km/h]") == "vehicle_speed_km_h"
    assert bridge.signal_to_variable_name("4WD") == "_4wd"
    assert bridge.signal_to_variable_name("class") == "class_"
    assert bridge.signal_to_variable_name("---") == "signal_value"
