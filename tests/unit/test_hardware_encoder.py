"""
Tests for hardware_encoder – encoder detection, selection and FFmpeg params.

Every test fakes ``ffmpeg -encoders`` output; nothing here shells out, so the
results do not depend on what the machine running the suite happens to have
installed.
"""
import subprocess
from unittest.mock import Mock, patch

import pytest

import hardware_encoder
from hardware_encoder import HardwareEncoder, get_hardware_encoder


# A trimmed but faithful slice of real `ffmpeg -hide_banner -encoders` output.
FULL_OUTPUT = """
 V....D h264_amf             AMD AMF H.264 Encoder (codec h264)
 V....D h264_nvenc           NVIDIA NVENC H.264 encoder (codec h264)
 V....D h264_qsv             H.264 / AVC (Intel Quick Sync Video) (codec h264)
 V....D h264_videotoolbox    VideoToolbox H.264 Encoder (codec h264)
 V....D libx264              libx264 H.264 / AVC / MPEG-4 AVC / MPEG-4 part 10
 V....D libx265              libx265 H.265 / HEVC
 V....D hevc_amf             AMD AMF HEVC encoder (codec hevc)
 V....D hevc_nvenc           NVIDIA NVENC hevc encoder (codec hevc)
 V....D hevc_qsv             HEVC (Intel Quick Sync Video) (codec hevc)
 V....D hevc_videotoolbox    VideoToolbox H.265 Encoder (codec hevc)
"""

SOFTWARE_ONLY = """
 V....D libx264              libx264 H.264 / AVC / MPEG-4 AVC / MPEG-4 part 10
 V....D libx265              libx265 H.265 / HEVC
"""

NVIDIA_ONLY = """
 V....D h264_nvenc           NVIDIA NVENC H.264 encoder (codec h264)
 V....D hevc_nvenc           NVIDIA NVENC hevc encoder (codec hevc)
 V....D libx264              libx264 H.264 / AVC / MPEG-4 AVC / MPEG-4 part 10
"""

NOTHING = "\n V....D gif                  GIF (Graphics Interchange Format)\n"


def _encoder(stdout=FULL_OUTPUT, preset="balanced"):
    """Build a HardwareEncoder against faked ffmpeg output."""
    with patch.object(hardware_encoder.subprocess, "run",
                      return_value=Mock(stdout=stdout, returncode=0)):
        return HardwareEncoder(preset)


@pytest.fixture(autouse=True)
def _reset_singleton():
    """get_hardware_encoder() caches globally; no test may inherit it."""
    hardware_encoder._hardware_encoder = None
    yield
    hardware_encoder._hardware_encoder = None


def _param(enc, flag):
    """Value following *flag* in the generated FFmpeg parameter list."""
    params = enc.get_ffmpeg_params()
    return params[params.index(flag) + 1] if flag in params else None


# ═══════════════════════════════════════════════════════════════════════
#  Detection
# ═══════════════════════════════════════════════════════════════════════

class TestDetection:
    def test_videotoolbox_wins_when_everything_is_available(self):
        assert _encoder().selected_encoder == "h264_videotoolbox"

    def test_priority_order_is_respected_when_videotoolbox_is_absent(self):
        assert _encoder(NVIDIA_ONLY).selected_encoder == "h264_nvenc"

    def test_software_only_machine_falls_back_to_libx264(self):
        assert _encoder(SOFTWARE_ONLY).selected_encoder == "libx264"

    def test_no_known_encoder_at_all_still_yields_libx264(self):
        enc = _encoder(NOTHING)
        assert enc.selected_encoder == "libx264"
        assert enc.available_encoders == []

    def test_missing_ffmpeg_falls_back_instead_of_raising(self):
        with patch.object(hardware_encoder.subprocess, "run",
                          side_effect=FileNotFoundError("no ffmpeg")):
            enc = HardwareEncoder()
        assert enc.selected_encoder == "libx264"
        assert enc.get_ffmpeg_params()[:2] == ["-c:v", "libx264"]

    def test_ffmpeg_timeout_falls_back_instead_of_raising(self):
        with patch.object(hardware_encoder.subprocess, "run",
                          side_effect=subprocess.TimeoutExpired("ffmpeg", 5)):
            enc = HardwareEncoder()
        assert enc.selected_encoder == "libx264"

    def test_listed_encoder_that_fails_its_test_encode_is_skipped(self):
        """An NVENC build on a too-old driver lists h264_nvenc but cannot open it."""
        def run(argv, **_):
            if '-encoders' in argv:
                return Mock(stdout=NVIDIA_ONLY, returncode=0)
            return Mock(stdout='', stderr='Driver does not support the required '
                        'nvenc API version', returncode=1)

        with patch.object(hardware_encoder.subprocess, "run", side_effect=run):
            enc = HardwareEncoder()
        assert "h264_nvenc" not in enc.available_encoders
        assert enc.selected_encoder == "libx264"

    def test_detection_does_not_confuse_substring_encoder_names(self):
        """`libx264rgb` must not register as `libx264rgb` support for h264_qsv etc."""
        enc = _encoder("\n V....D libx264rgb   libx264 H.264 / AVC (RGB)\n")
        assert "h264_qsv" not in enc.available_encoders
        assert "h264_nvenc" not in enc.available_encoders


# ═══════════════════════════════════════════════════════════════════════
#  Codec family
# ═══════════════════════════════════════════════════════════════════════

class TestCodecFamily:
    def test_switching_to_h265_picks_an_hevc_encoder(self):
        enc = _encoder()
        enc.set_codec_family("h265")
        assert enc.selected_encoder == "hevc_videotoolbox"
        assert enc.get_codec_family() == "h265"

    def test_h265_without_hardware_falls_back_to_libx265(self):
        enc = _encoder(SOFTWARE_ONLY)
        enc.set_codec_family("h265")
        assert enc.selected_encoder == "libx265"

    def test_h265_on_a_box_with_no_hevc_encoder_at_all_still_picks_libx265(self):
        enc = _encoder(NOTHING)
        enc.set_codec_family("h265")
        assert enc.selected_encoder == "libx265"

    def test_unknown_family_is_ignored_and_leaves_the_encoder_alone(self):
        enc = _encoder()
        before = enc.selected_encoder
        enc.set_codec_family("av1")
        assert enc.get_codec_family() == "h264"
        assert enc.selected_encoder == before

    def test_switching_back_to_h264_restores_the_h264_encoder(self):
        enc = _encoder()
        enc.set_codec_family("h265")
        enc.set_codec_family("h264")
        assert enc.selected_encoder == "h264_videotoolbox"

    def test_hevc_output_is_tagged_hvc1_for_quicktime_playback(self):
        enc = _encoder()
        enc.set_codec_family("h265")
        assert _param(enc, "-tag:v") == "hvc1"


# ═══════════════════════════════════════════════════════════════════════
#  Quality presets & bitrate
# ═══════════════════════════════════════════════════════════════════════

class TestQualityPresets:
    def test_preset_multiplier_scales_the_hardware_bitrate(self):
        """videotoolbox base is 5 Mbps: fast 0.6x, balanced 1.0x, quality 1.5x."""
        assert _param(_encoder(preset="fast"), "-b:v") == "3.0M"
        assert _param(_encoder(preset="balanced"), "-b:v") == "5.0M"
        assert _param(_encoder(preset="quality"), "-b:v") == "7.5M"

    def test_unknown_preset_falls_back_to_balanced(self):
        enc = _encoder()
        enc.set_quality_preset("insane")
        assert enc.quality_preset == "balanced"
        assert _param(enc, "-b:v") == "5.0M"

    def test_software_encoding_uses_crf_not_bitrate(self):
        enc = _encoder(SOFTWARE_ONLY)
        assert _param(enc, "-crf") == "23"
        assert _param(enc, "-b:v") is None

    def test_lower_crf_means_higher_quality(self):
        fast = _encoder(SOFTWARE_ONLY, preset="fast")
        quality = _encoder(SOFTWARE_ONLY, preset="quality")
        assert int(_param(quality, "-crf")) < int(_param(fast, "-crf"))

    def test_presets_are_returned_as_a_copy(self):
        enc = _encoder()
        enc.get_quality_presets()["fast"] = "tampered"
        assert enc.get_quality_presets()["fast"] != "tampered"


class TestCustomBitrate:
    def test_custom_bitrate_overrides_the_preset(self):
        enc = _encoder(preset="fast")
        enc.set_custom_bitrate(20)
        assert _param(enc, "-b:v") == "20.0M"

    def test_custom_bitrate_survives_a_preset_change(self):
        enc = _encoder()
        enc.set_custom_bitrate(20)
        enc.set_quality_preset("quality")
        assert _param(enc, "-b:v") == "20.0M"

    def test_clearing_the_override_restores_the_preset_bitrate(self):
        enc = _encoder()
        enc.set_custom_bitrate(20)
        enc.set_custom_bitrate(None)
        assert _param(enc, "-b:v") == "5.0M"
        assert enc.get_custom_bitrate() is None

    def test_software_encoding_swaps_crf_for_bitrate_never_both(self):
        """-crf and -b:v together make x264 ignore one of them."""
        enc = _encoder(SOFTWARE_ONLY)
        enc.set_custom_bitrate(12)
        params = enc.get_ffmpeg_params()
        assert "-crf" not in params
        assert _param(enc, "-b:v") == "12.0M"

    def test_x265_also_swaps_crf_for_bitrate(self):
        enc = _encoder(SOFTWARE_ONLY)
        enc.set_codec_family("h265")
        enc.set_custom_bitrate(12)
        params = enc.get_ffmpeg_params()
        assert "-crf" not in params
        assert _param(enc, "-b:v") == "12.0M"


# ═══════════════════════════════════════════════════════════════════════
#  Generated FFmpeg parameters
# ═══════════════════════════════════════════════════════════════════════

class TestFFmpegParams:
    def test_params_always_start_by_naming_the_codec(self):
        for output in (FULL_OUTPUT, NVIDIA_ONLY, SOFTWARE_ONLY, NOTHING):
            params = _encoder(output).get_ffmpeg_params()
            assert params[0] == "-c:v"
            assert params[1] == _encoder(output).selected_encoder

    def test_params_are_flat_strings_ffmpeg_can_consume(self):
        for output in (FULL_OUTPUT, NVIDIA_ONLY, SOFTWARE_ONLY):
            for family in ("h264", "h265"):
                enc = _encoder(output)
                enc.set_codec_family(family)
                params = enc.get_ffmpeg_params()
                assert all(isinstance(p, str) for p in params), params
                assert len(params) % 2 == 0, f"unpaired flag in {params}"

    def test_rate_control_ceilings_sit_above_the_target_bitrate(self):
        enc = _encoder(NVIDIA_ONLY)  # nvenc sets -b:v/-maxrate:v/-bufsize:v
        target = float(_param(enc, "-b:v").rstrip("M"))
        assert float(_param(enc, "-maxrate:v").rstrip("M")) > target
        assert float(_param(enc, "-bufsize:v").rstrip("M")) > target

    def test_hardware_flag_matches_the_selected_encoder(self):
        assert _encoder().is_hardware_accelerated() is True
        assert _encoder(SOFTWARE_ONLY).is_hardware_accelerated() is False

    def test_libx265_is_reported_as_software(self):
        enc = _encoder(SOFTWARE_ONLY)
        enc.set_codec_family("h265")
        assert enc.is_hardware_accelerated() is False

    def test_encoder_name_is_human_readable(self):
        assert "VideoToolbox" in _encoder().get_encoder_name()
        assert "Software" in _encoder(SOFTWARE_ONLY).get_encoder_name()

    def test_unknown_encoder_name_degrades_to_the_raw_id(self):
        enc = _encoder()
        enc.selected_encoder = "h266_future"
        assert enc.get_encoder_name() == "h266_future"


# ═══════════════════════════════════════════════════════════════════════
#  Singleton accessor
# ═══════════════════════════════════════════════════════════════════════

class TestGetHardwareEncoder:
    def test_the_instance_is_reused_across_calls(self):
        with patch.object(hardware_encoder.subprocess, "run",
                          return_value=Mock(stdout=FULL_OUTPUT, returncode=0)) as run:
            first = get_hardware_encoder()
            probes = run.call_count
            second = get_hardware_encoder()
        assert first is second
        assert run.call_count == probes, "ffmpeg must only be probed once"

    def test_requesting_different_settings_reconfigures_the_instance(self):
        with patch.object(hardware_encoder.subprocess, "run",
                          return_value=Mock(stdout=FULL_OUTPUT, returncode=0)):
            enc = get_hardware_encoder("fast", "h264", None)
            again = get_hardware_encoder("quality", "h265", 25.0)

        assert again is enc
        assert enc.quality_preset == "quality"
        assert enc.get_codec_family() == "h265"
        assert enc.get_custom_bitrate() == 25.0
        assert _param(enc, "-b:v") == "25.0M"

    def test_settings_are_reverted_when_asked_for_the_defaults_again(self):
        with patch.object(hardware_encoder.subprocess, "run",
                          return_value=Mock(stdout=FULL_OUTPUT, returncode=0)):
            get_hardware_encoder("quality", "h265", 25.0)
            enc = get_hardware_encoder("balanced", "h264", None)

        assert enc.selected_encoder == "h264_videotoolbox"
        assert enc.get_custom_bitrate() is None
        assert _param(enc, "-b:v") == "5.0M"
