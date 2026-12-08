"""
Gradient colouring of the Course Widget.

Holds the colour palettes and the limits of the value → colour mapping.
"""
from __future__ import annotations

import math
from typing import Optional, Tuple, List, Dict

import numpy as np

from widgets.course_projection import safe_float


# ──────────────────────────────────────────────────────────────────
# Preset-Paletten
# ──────────────────────────────────────────────────────────────────

GRADIENT_PRESETS: Dict[str, List[str]] = {
    "Turbo": [
        "#30123b", "#4145a8", "#2fb3f2", "#20f39d",
        "#fee75d", "#f47327", "#8a1c3c",
    ],
    "Viridis": [
        "#440154", "#3b518b", "#208f8c", "#35b779",
        "#95d840", "#fde725",
    ],
    "Inferno": [
        "#000004", "#2c105c", "#711f81", "#b63655",
        "#f68f44", "#fcffa4",
    ],
    "Magma": [
        "#000004", "#1b0c41", "#4f0a6d", "#881c56",
        "#bc3754", "#f7764a", "#fcfdbf",
    ],
    "Plasma": [
        "#0d0887", "#6a00a8", "#b12a90", "#e16462",
        "#fca636", "#f0f921",
    ],
    "Cividis": [
        "#00224e", "#213768", "#455979", "#6a7c84",
        "#8fa093", "#b6c49f", "#dee6aa",
    ],
    "IceFire": [
        "#000000", "#1e3f66", "#5f9ed1", "#ffffff",
        "#f45b69", "#7f1c32",
    ],
    "Sunset": [
        "#421b9b", "#6a329f", "#9c4ea0", "#c76f9a",
        "#e99787", "#f6c177", "#f9e4b7",
    ],
    "CoolWarm": [
        "#3b4cc0", "#5673e0", "#7aa6f7", "#adcbe3",
        "#f1d4b3", "#f79d5c", "#b40426",
    ],
    "Spectral": [
        "#5e4fa2", "#3288bd", "#66c2a5", "#abdda4",
        "#e6f598", "#fee08b", "#fdae61", "#f46d43",
        "#d53e4f", "#9e0142",
    ],
    "Rainbow": [
        "#ff0000", "#ffa500", "#ffff00", "#00ff00",
        "#00ffff", "#0000ff", "#800080",
    ],
    "Greyscale": [
        "#000000", "#2b2b2b", "#555555", "#808080",
        "#aaaaaa", "#d4d4d4", "#ffffff",
    ],
}

DEFAULT_GRADIENT_NAME = "Turbo"

RGB = Tuple[int, int, int]


# ──────────────────────────────────────────────────────────────────
# CourseGradient
# ──────────────────────────────────────────────────────────────────

class CourseGradient:
    """Holds the palette cache and the auto limits."""

    def __init__(
        self,
        palette_name: str = DEFAULT_GRADIENT_NAME,
        inverted: bool = False,
        manual_min: Optional[float] = None,
        manual_max: Optional[float] = None,
        auto_limits: bool = False,
    ) -> None:
        self.palette_name = (
            palette_name
            if isinstance(palette_name, str) and palette_name in GRADIENT_PRESETS
            else DEFAULT_GRADIENT_NAME
        )
        self.inverted = bool(inverted)
        self._manual_min = manual_min
        self._manual_max = manual_max
        self._min_input = manual_min
        self._max_input = manual_max
        self.auto_limits = bool(auto_limits)
        self._auto_min: Optional[float] = None
        self._auto_max: Optional[float] = None
        self._palette_cache: Dict[str, List[RGB]] = {}

    # ── Palette ──────────────────────────────────────────────────

    def get_palette(self) -> List[RGB]:
        name = self.palette_name
        if name not in GRADIENT_PRESETS:
            name = DEFAULT_GRADIENT_NAME
        cached = self._palette_cache.get(name)
        if cached is None:
            cached = self._build_palette(name)
            self._palette_cache[name] = cached
        if self.inverted:
            return list(reversed(cached))
        return cached

    @staticmethod
    def _build_palette(name: str, steps: int = 256) -> List[RGB]:
        base_colors = GRADIENT_PRESETS.get(name, GRADIENT_PRESETS[DEFAULT_GRADIENT_NAME])
        steps = max(steps, 2)
        rgb = np.array([[int(c[i:i + 2], 16) for i in (1, 3, 5)] for c in base_colors],
                       dtype=float)
        positions = np.linspace(0.0, 1.0, len(rgb))
        t = np.linspace(0.0, 1.0, steps)
        channels = [np.interp(t, positions, rgb[:, k]) for k in range(3)]
        return [tuple(int(round(ch[i])) for ch in channels) for i in range(steps)]

    # ── Limits ───────────────────────────────────────────────────

    def update_auto_range(self, color_array: Optional[np.ndarray]) -> None:
        if color_array is None:
            self._auto_min = self._auto_max = None
            return
        try:
            arr = np.asarray(color_array, dtype=float)
        except Exception:
            self._auto_min = self._auto_max = None
            return
        finite = arr[np.isfinite(arr)]
        if finite.size == 0:
            self._auto_min = self._auto_max = None
            return
        self._auto_min = float(np.min(finite))
        self._auto_max = float(np.max(finite))
        if self.auto_limits:
            self._min_input = self._auto_min
            self._max_input = self._auto_max

    def resolve_limits(
        self,
        data_min: Optional[float] = None,
        data_max: Optional[float] = None,
    ) -> Tuple[Optional[float], Optional[float]]:
        if self.auto_limits:
            min_val = data_min if data_min is not None else self._auto_min
            max_val = data_max if data_max is not None else self._auto_max
        else:
            min_val = safe_float(self._min_input)
            max_val = safe_float(self._max_input)

            if min_val is None:
                if data_min is not None and math.isfinite(data_min):
                    min_val = float(data_min)
                else:
                    min_val = self._auto_min

            if max_val is None:
                if data_max is not None and math.isfinite(data_max):
                    max_val = float(data_max)
                else:
                    max_val = self._auto_max

        if min_val is None or max_val is None:
            return None, None
        if min_val > max_val:
            min_val, max_val = max_val, min_val
        if math.isclose(min_val, max_val, abs_tol=1e-12):
            max_val = min_val + 1.0
        return float(min_val), float(max_val)
