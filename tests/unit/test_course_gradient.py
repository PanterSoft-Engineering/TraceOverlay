"""
Tests for widgets.course_gradient – CourseGradient, palettes, helpers.
"""
import math
import re
import pytest
import numpy as np

from widgets.course_gradient import (
    CourseGradient,
    GRADIENT_PRESETS,
    DEFAULT_GRADIENT_NAME,
)


# ════════════════════════════════════════════════════════════════════
# GRADIENT_PRESETS
# ════════════════════════════════════════════════════════════════════


class TestGradientPresets:
    def test_default_exists(self):
        assert DEFAULT_GRADIENT_NAME in GRADIENT_PRESETS

    def test_all_presets_have_at_least_two_colors(self):
        for name, colors in GRADIENT_PRESETS.items():
            assert len(colors) >= 2, f"Preset '{name}' has < 2 colors"

    def test_all_colors_are_valid_hex(self):
        for name, colors in GRADIENT_PRESETS.items():
            for c in colors:
                assert re.fullmatch(r"#[0-9a-fA-F]{6}", c), \
                    f"Invalid color '{c}' in preset '{name}'"


# ════════════════════════════════════════════════════════════════════
# CourseGradient
# ════════════════════════════════════════════════════════════════════


class TestCourseGradientInit:
    def test_valid_palette(self):
        g = CourseGradient("Viridis")
        assert g.palette_name == "Viridis"

    def test_invalid_palette_falls_back(self):
        g = CourseGradient("NonExistent")
        assert g.palette_name == DEFAULT_GRADIENT_NAME

    def test_none_palette_falls_back(self):
        g = CourseGradient(None)
        assert g.palette_name == DEFAULT_GRADIENT_NAME


class TestCourseGradientPalette:
    def test_palette_length(self):
        g = CourseGradient()
        palette = g.get_palette()
        assert len(palette) == 256

    def test_palette_cached(self):
        g = CourseGradient()
        p1 = g.get_palette()
        p2 = g.get_palette()
        # Same list object from cache (not inverted)
        assert p1 is p2

    def test_inverted_palette_reversed(self):
        g = CourseGradient(inverted=False)
        normal = g.get_palette()
        g.inverted = True
        inv = g.get_palette()
        assert inv == normal[::-1]

    def test_palette_runs_from_first_to_last_preset_color(self):
        stops = GRADIENT_PRESETS[DEFAULT_GRADIENT_NAME]
        rgb = [tuple(int(c[i:i + 2], 16) for i in (1, 3, 5)) for c in stops]
        palette = CourseGradient().get_palette()
        assert (palette[0], palette[-1]) == (rgb[0], rgb[-1])


class TestCourseGradientLimits:
    def test_manual_limits(self):
        g = CourseGradient(manual_min=0.0, manual_max=100.0)
        lo, hi = g.resolve_limits()
        assert lo == 0.0
        assert hi == 100.0

    def test_min_greater_than_max_swapped(self):
        g = CourseGradient(manual_min=100.0, manual_max=0.0)
        lo, hi = g.resolve_limits()
        assert lo == 0.0
        assert hi == 100.0

    def test_equal_limits_get_padded(self):
        g = CourseGradient(manual_min=50.0, manual_max=50.0)
        lo, hi = g.resolve_limits()
        assert hi > lo

    def test_auto_limits(self):
        g = CourseGradient(auto_limits=True)
        arr = np.array([10.0, 20.0, 30.0, 40.0, 50.0])
        g.update_auto_range(arr)
        lo, hi = g.resolve_limits()
        assert lo == pytest.approx(10.0)
        assert hi == pytest.approx(50.0)

    def test_auto_limits_ignores_nan(self):
        g = CourseGradient(auto_limits=True)
        arr = np.array([float("nan"), 5.0, 10.0, float("nan")])
        g.update_auto_range(arr)
        lo, hi = g.resolve_limits()
        assert lo == pytest.approx(5.0)
        assert hi == pytest.approx(10.0)

    def test_no_limits_returns_none(self):
        g = CourseGradient()
        lo, hi = g.resolve_limits()
        assert lo is None
        assert hi is None

    def test_auto_range_all_nan(self):
        g = CourseGradient(auto_limits=True)
        g.update_auto_range(np.array([float("nan"), float("nan")]))
        lo, hi = g.resolve_limits()
        assert lo is None
        assert hi is None

    def test_auto_range_none_array(self):
        g = CourseGradient(auto_limits=True)
        g.update_auto_range(None)
        assert g._auto_min is None
        assert g._auto_max is None
