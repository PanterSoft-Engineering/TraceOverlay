"""
Hardware Encoder Detection and Configuration

Detects available hardware video encoders (VideoToolbox, NVENC, QuickSync, AMF)
and provides optimal FFmpeg encoding parameters with quality presets.
Supports both H.264 and H.265/HEVC codec families with optional custom bitrate.
"""

import os
import shutil
import subprocess
import sys
import re
import logging

# ponytail: a system ffmpeg first, since it is the one with the hardware
# encoders. Release builds ship a plain static one beside the frozen bridge
# (ci/package.py), which a Finder-launched .app needs: its PATH has no brew.
FFMPEG = shutil.which("ffmpeg") or os.path.join(
    os.path.dirname(sys.executable), "ffmpeg.exe" if os.name == "nt" else "ffmpeg")


class HardwareEncoder:
    """Manages hardware encoder detection and configuration with quality presets"""

    # Quality presets
    QUALITY_PRESETS = {
        'fast': {
            'name': 'Fast Export',
            'description': 'Maximum speed, lower quality - for quick previews',
            'bitrate_multiplier': 0.6,
            'preset_priority': 'speed'
        },
        'balanced': {
            'name': 'Balanced',
            'description': 'Good balance of speed and quality - recommended for most exports',
            'bitrate_multiplier': 1.0,
            'preset_priority': 'balanced'
        },
        'quality': {
            'name': 'High Quality',
            'description': 'Maximum quality, slower export - for final production',
            'bitrate_multiplier': 1.5,
            'preset_priority': 'quality'
        }
    }

    # H.264 encoder priority (first available will be used)
    ENCODER_PRIORITY = [
        'h264_videotoolbox',  # macOS VideoToolbox (best for Mac)
        'h264_nvenc',         # NVIDIA NVENC
        'h264_qsv',           # Intel QuickSync
        'h264_amf',           # AMD AMF
        'libx264',            # Software fallback
    ]

    # H.265/HEVC encoder priority
    ENCODER_PRIORITY_H265 = [
        'hevc_videotoolbox',  # macOS VideoToolbox HEVC
        'hevc_nvenc',         # NVIDIA NVENC HEVC
        'hevc_qsv',           # Intel QuickSync HEVC
        'hevc_amf',           # AMD AMF HEVC
        'libx265',            # Software fallback
    ]

    def __init__(self, quality_preset='balanced'):
        self.available_encoders = []
        self.available_encoders_h265 = []
        self.selected_encoder = None
        self.encoder_params = {}
        self.quality_preset = quality_preset
        self._codec_family = 'h264'       # 'h264' or 'h265'
        self._custom_bitrate_mbps = None  # None = use preset, float = override
        self.logger = logging.getLogger("HardwareEncoder")
        self._detect_encoders()
        self._configure_encoder_params()

    def set_codec_family(self, family: str) -> None:
        """
        Switch between H.264 and H.265/HEVC codec families.

        Args:
            family: 'h264' or 'h265'
        """
        if family not in ('h264', 'h265'):
            self.logger.warning(f"Unknown codec family '{family}', ignoring")
            return
        self._codec_family = family
        self._select_best_encoder()
        self._configure_encoder_params()
        self.logger.info(f"Codec family set to: {family.upper()}")

    def set_custom_bitrate(self, bitrate_mbps: float) -> None:
        """
        Override the preset-derived bitrate with a fixed value.

        Args:
            bitrate_mbps: Target bitrate in Mbps. Pass None to revert to preset.
        """
        self._custom_bitrate_mbps = bitrate_mbps
        self._configure_encoder_params()
        if bitrate_mbps is not None:
            self.logger.info(f"Custom bitrate set to: {bitrate_mbps} Mbps")
        else:
            self.logger.info("Custom bitrate cleared, using preset bitrate")

    def get_codec_family(self) -> str:
        """Return current codec family ('h264' or 'h265')."""
        return self._codec_family

    def get_custom_bitrate(self):
        """Return custom bitrate in Mbps, or None if using preset."""
        return self._custom_bitrate_mbps

    def set_quality_preset(self, preset: str) -> None:
        """
        Set the quality preset for encoding.

        Args:
            preset: One of 'fast', 'balanced', 'quality'
        """
        if preset not in self.QUALITY_PRESETS:
            self.logger.warning(f"Unknown quality preset '{preset}', using 'balanced'")
            preset = 'balanced'

        self.quality_preset = preset
        self._configure_encoder_params()
        self.logger.info(f"Quality preset changed to: {self.QUALITY_PRESETS[preset]['name']}")

    def get_quality_presets(self):
        """Get available quality presets"""
        return self.QUALITY_PRESETS.copy()

    def _detect_encoders(self):
        """Detect available H.264 and H.265 hardware encoders via FFmpeg."""
        try:
            self.logger.debug("Detecting available hardware encoders...")

            result = subprocess.run(
                [FFMPEG, '-hide_banner', '-encoders'],
                capture_output=True,
                text=True,
                timeout=5
            )
            encoder_output = result.stdout

            # Only the first working encoder of a family is ever used, so stop
            # there: each probe is a test-encode subprocess.
            for priority, found in ((self.ENCODER_PRIORITY, self.available_encoders),
                                    (self.ENCODER_PRIORITY_H265, self.available_encoders_h265)):
                for encoder in priority:
                    pattern = rf'\s+{re.escape(encoder)}\s+'
                    if (re.search(pattern, encoder_output, re.MULTILINE)
                            and self._encoder_works(encoder)):
                        found.append(encoder)
                        break

            self._select_best_encoder()
            self.logger.info(
                f"Encoder: {self.selected_encoder} ({self.get_encoder_name()}) | "
                f"H.265 available: {bool(self.available_encoders_h265)}"
            )

        except Exception as e:
            self.logger.error(f"Error detecting hardware encoders: {e}")
            self.logger.info("Falling back to software encoding (libx264)")
            self.selected_encoder = 'libx264'

    def _encoder_works(self, encoder: str) -> bool:
        """
        Whether *encoder* can actually open on this machine.

        ``-encoders`` lists what FFmpeg was built with, not what the hardware
        and driver support: a build with NVENC on a machine whose NVIDIA driver
        is too old lists h264_nvenc, then fails on the first frame and takes
        the whole export down. A one-frame test encode is the reliable check.
        Software encoders are always usable once listed.
        """
        if encoder.startswith('lib'):
            return True
        try:
            result = subprocess.run(
                [FFMPEG, '-hide_banner', '-loglevel', 'error',
                 '-f', 'lavfi', '-i', 'color=black:s=256x256:d=0.1',
                 '-frames:v', '1', '-pix_fmt', 'yuv420p', '-c:v', encoder,
                 '-f', 'null', '-'],
                capture_output=True,
                text=True,
                timeout=10
            )
        except (OSError, subprocess.TimeoutExpired) as e:
            self.logger.warning(f"{encoder} test encode failed: {e}")
            return False
        if result.returncode != 0:
            # The first line names the cause (e.g. the driver being too old);
            # the rest is FFmpeg unwinding.
            reason = (result.stderr or '').strip().splitlines()[:1]
            self.logger.warning(
                f"{encoder} is listed by FFmpeg but unusable here: "
                f"{reason[0] if reason else f'exit code {result.returncode}'}"
            )
            return False
        return True

    def _select_best_encoder(self) -> None:
        """Pick the best available encoder for the current codec family."""
        if self._codec_family == 'h265':
            priority_list = self.available_encoders_h265
            fallback = 'libx265'
        else:
            priority_list = self.available_encoders
            fallback = 'libx264'

        self.selected_encoder = priority_list[0] if priority_list else fallback
        if not priority_list:
            self.logger.warning(
                f"No {self._codec_family.upper()} hardware encoders found, "
                f"falling back to {fallback}"
            )

    def _effective_bitrate(self, base_mbps: float) -> float:
        """Return the bitrate to use: custom override or preset-scaled base."""
        if self._custom_bitrate_mbps is not None:
            return float(self._custom_bitrate_mbps)
        return base_mbps * self.QUALITY_PRESETS[self.quality_preset]['bitrate_multiplier']

    def _configure_encoder_params(self):
        """Configure optimal parameters for the selected encoder and quality preset."""
        if not self.selected_encoder:
            return

        encoder = self.selected_encoder

        # ── H.265/HEVC encoders ────────────────────────────────────────
        if encoder == 'hevc_videotoolbox':
            br = self._effective_bitrate(6)
            self.encoder_params = {
                'codec': 'hevc_videotoolbox',
                'params': [
                    '-tag:v', 'hvc1',
                    '-b:v', f'{br:.1f}M',
                    '-allow_sw', '1',
                ],
            }

        elif encoder == 'hevc_nvenc':
            br = self._effective_bitrate(8)
            preset_map = {'fast': 'p1', 'balanced': 'p4', 'quality': 'p7'}
            self.encoder_params = {
                'codec': 'hevc_nvenc',
                'params': [
                    '-preset', preset_map[self.quality_preset],
                    '-tag:v', 'hvc1',
                    '-b:v', f'{br:.1f}M',
                    '-maxrate:v', f'{br * 1.5:.1f}M',
                    '-bufsize:v', f'{br * 2:.1f}M',
                    '-rc', 'vbr',
                ],
            }

        elif encoder == 'hevc_qsv':
            br = self._effective_bitrate(8)
            preset_map = {'fast': 'fast', 'balanced': 'medium', 'quality': 'slow'}
            self.encoder_params = {
                'codec': 'hevc_qsv',
                'params': [
                    '-preset', preset_map[self.quality_preset],
                    '-b:v', f'{br:.1f}M',
                    '-maxrate:v', f'{br * 1.5:.1f}M',
                ],
            }

        elif encoder == 'hevc_amf':
            br = self._effective_bitrate(8)
            quality_map = {'fast': 'speed', 'balanced': 'balanced', 'quality': 'quality'}
            self.encoder_params = {
                'codec': 'hevc_amf',
                'params': [
                    '-quality', quality_map[self.quality_preset],
                    '-b:v', f'{br:.1f}M',
                    '-maxrate:v', f'{br * 1.5:.1f}M',
                ],
            }

        elif encoder == 'libx265':
            crf_map = {'fast': '28', 'balanced': '24', 'quality': '20'}
            preset_map = {'fast': 'ultrafast', 'balanced': 'medium', 'quality': 'slow'}
            params = [
                '-preset', preset_map[self.quality_preset],
                '-tag:v', 'hvc1',
            ]
            if self._custom_bitrate_mbps is not None:
                params += ['-b:v', f'{self._custom_bitrate_mbps:.1f}M']
            else:
                params += ['-crf', crf_map[self.quality_preset]]
            self.encoder_params = {'codec': 'libx265', 'params': params}

        # ── H.264 encoders ─────────────────────────────────────────────
        elif encoder == 'h264_videotoolbox':
            br = self._effective_bitrate(5)
            if self.quality_preset == 'fast':
                self.encoder_params = {
                    'codec': 'h264_videotoolbox',
                    'params': [
                        '-profile:v', 'main',
                        '-b:v', f'{br:.1f}M',
                        '-allow_sw', '1',
                        '-realtime', '1',
                    ]
                }
            else:
                self.encoder_params = {
                    'codec': 'h264_videotoolbox',
                    'params': [
                        '-profile:v', 'high',
                        '-b:v', f'{br:.1f}M',
                        '-maxrate:v', f'{br * 1.2:.1f}M',
                        '-allow_sw', '1',
                    ]
                }

        elif encoder == 'h264_nvenc':
            br = self._effective_bitrate(8)
            preset_map = {'fast': 'p1', 'balanced': 'p4', 'quality': 'p7'}
            self.encoder_params = {
                'codec': 'h264_nvenc',
                'params': [
                    '-preset', preset_map[self.quality_preset],
                    '-profile:v', 'high',
                    '-level', '4.2',
                    '-b:v', f'{br:.1f}M',
                    '-maxrate:v', f'{br * 1.5:.1f}M',
                    '-bufsize:v', f'{br * 2:.1f}M',
                    '-rc', 'vbr',
                    '-multipass', 'fullres' if self.quality_preset == 'quality' else 'qres',
                ]
            }

        elif encoder == 'h264_qsv':
            br = self._effective_bitrate(8)
            preset_map = {'fast': 'fast', 'balanced': 'medium', 'quality': 'slow'}
            self.encoder_params = {
                'codec': 'h264_qsv',
                'params': [
                    '-preset', preset_map[self.quality_preset],
                    '-profile:v', 'high',
                    '-level', '4.2',
                    '-b:v', f'{br:.1f}M',
                    '-maxrate:v', f'{br * 1.5:.1f}M',
                    '-bufsize:v', f'{br * 2:.1f}M',
                    '-look_ahead', '1' if self.quality_preset != 'fast' else '0',
                ]
            }

        elif encoder == 'h264_amf':
            br = self._effective_bitrate(8)
            quality_map = {'fast': 'speed', 'balanced': 'balanced', 'quality': 'quality'}
            self.encoder_params = {
                'codec': 'h264_amf',
                'params': [
                    '-quality', quality_map[self.quality_preset],
                    '-profile:v', 'high',
                    '-level', '4.2',
                    '-b:v', f'{br:.1f}M',
                    '-maxrate:v', f'{br * 1.5:.1f}M',
                    '-bufsize:v', f'{br * 2:.1f}M',
                ]
            }

        else:
            # Software encoding (libx264) - fallback
            preset_map = {'fast': 'ultrafast', 'balanced': 'medium', 'quality': 'slow'}
            crf_map = {'fast': '28', 'balanced': '23', 'quality': '18'}
            params = [
                '-preset', preset_map[self.quality_preset],
                '-profile:v', 'high',
                '-level', '4.2',
                '-movflags', '+faststart',
            ]
            if self._custom_bitrate_mbps is not None:
                params += ['-b:v', f'{self._custom_bitrate_mbps:.1f}M']
            else:
                params += ['-crf', crf_map[self.quality_preset]]
            self.encoder_params = {'codec': 'libx264', 'params': params}

    def get_ffmpeg_params(self):
        """
        Get FFmpeg encoding parameters for the selected encoder

        Returns:
            list: FFmpeg command line parameters
        """
        return ['-c:v', self.encoder_params['codec']] + self.encoder_params['params']

    def is_hardware_accelerated(self) -> bool:
        """Check if the selected encoder uses hardware acceleration."""
        return self.selected_encoder not in ('libx264', 'libx265')

    def get_encoder_name(self) -> str:
        """Get human-readable name of the selected encoder."""
        names = {
            'h264_videotoolbox': 'Apple VideoToolbox H.264 (Hardware)',
            'h264_nvenc': 'NVIDIA NVENC H.264 (Hardware)',
            'h264_qsv': 'Intel QuickSync H.264 (Hardware)',
            'h264_amf': 'AMD AMF H.264 (Hardware)',
            'libx264': 'x264 H.264 (Software)',
            'hevc_videotoolbox': 'Apple VideoToolbox H.265 (Hardware)',
            'hevc_nvenc': 'NVIDIA NVENC H.265 (Hardware)',
            'hevc_qsv': 'Intel QuickSync H.265 (Hardware)',
            'hevc_amf': 'AMD AMF H.265 (Hardware)',
            'libx265': 'x265 H.265 (Software)',
        }
        return names.get(self.selected_encoder, self.selected_encoder)


# Global hardware encoder instance (singleton)
_hardware_encoder = None


def get_hardware_encoder(
    quality_preset: str = 'balanced',
    codec_family: str = 'h264',
    custom_bitrate_mbps=None,
) -> HardwareEncoder:
    """
    Get or create the global hardware encoder instance.

    Args:
        quality_preset: Quality preset ('fast', 'balanced', 'quality')
        codec_family: Codec family ('h264' or 'h265')
        custom_bitrate_mbps: Fixed bitrate override in Mbps, or None to use preset

    Returns:
        HardwareEncoder: Configured encoder instance
    """
    global _hardware_encoder
    if _hardware_encoder is None:
        _hardware_encoder = HardwareEncoder(quality_preset)

    if _hardware_encoder.quality_preset != quality_preset:
        _hardware_encoder.set_quality_preset(quality_preset)
    if _hardware_encoder.get_codec_family() != codec_family:
        _hardware_encoder.set_codec_family(codec_family)
    if _hardware_encoder.get_custom_bitrate() != custom_bitrate_mbps:
        _hardware_encoder.set_custom_bitrate(custom_bitrate_mbps)

    return _hardware_encoder
