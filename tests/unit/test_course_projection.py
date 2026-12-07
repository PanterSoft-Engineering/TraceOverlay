"""
Tests for widgets.course_projection – CourseProjection, safe_float, get_track_percent.
"""
import math
import pytest
import numpy as np

from widgets.course_projection import CourseProjection, safe_float, get_track_percent


# ════════════════════════════════════════════════════════════════════
# safe_float
# ════════════════════════════════════════════════════════════════════


class TestSafeFloat:
    @pytest.mark.parametrize("value, expected", [
        (1, 1.0),
        (3.14, 3.14),
        ("2.5", 2.5),
        (0, 0.0),
        (-7.2, -7.2),
        (np.float64(9.9), 9.9),
    ])
    def test_valid_values(self, value, expected):
        assert safe_float(value) == pytest.approx(expected)

    @pytest.mark.parametrize("value", [
        None,
        float("nan"),
        float("inf"),
        float("-inf"),
        "abc",
        "",
        [],
        object(),
    ])
    def test_invalid_values_return_none(self, value):
        assert safe_float(value) is None


# ════════════════════════════════════════════════════════════════════
# get_track_percent
# ════════════════════════════════════════════════════════════════════


class TestGetTrackPercent:
    def test_start(self):
        assert get_track_percent(0, 101) == pytest.approx(0.0)

    def test_end(self):
        assert get_track_percent(100, 101) == pytest.approx(100.0)

    def test_midpoint(self):
        assert get_track_percent(50, 101) == pytest.approx(50.0)

    def test_single_point(self):
        assert get_track_percent(0, 1) == pytest.approx(0.0)

    def test_zero_total_returns_none(self):
        assert get_track_percent(0, 0) is None

    def test_negative_total_returns_none(self):
        assert get_track_percent(0, -5) is None

    def test_index_clamped_to_range(self):
        # index > total-1 gets clamped
        assert get_track_percent(200, 101) == pytest.approx(100.0)

    def test_negative_index_clamped(self):
        assert get_track_percent(-5, 101) == pytest.approx(0.0)


# ════════════════════════════════════════════════════════════════════
# CourseProjection
# ════════════════════════════════════════════════════════════════════


@pytest.fixture
def gps_data():
    """Simulated GPS data for a small rectangular track."""
    n = 100
    lats = np.concatenate([
        np.linspace(48.0, 48.01, n // 4),   # north
        np.full(n // 4, 48.01),               # east
        np.linspace(48.01, 48.0, n // 4),     # south
        np.full(n // 4, 48.0),                # west
    ])
    lons = np.concatenate([
        np.full(n // 4, 11.0),
        np.linspace(11.0, 11.01, n // 4),
        np.full(n // 4, 11.01),
        np.linspace(11.01, 11.0, n // 4),
    ])
    return lats, lons


class TestCourseProjection:
    # ── Initialer Zustand ──────────────────────────────────────────

    def test_initial_state_invalid(self):
        proj = CourseProjection()
        assert not proj.is_valid

    # ── calculate_bounds ───────────────────────────────────────────

    def test_calculate_bounds_sets_valid(self, gps_data):
        lats, lons = gps_data
        proj = CourseProjection()
        proj.calculate_bounds(lats, lons)
        assert proj.is_valid
        assert proj.lat_min == pytest.approx(48.0)
        assert proj.lat_max == pytest.approx(48.01)
        assert proj.lon_min == pytest.approx(11.0)
        assert proj.lon_max == pytest.approx(11.01)

    def test_calculate_bounds_cos_phi(self, gps_data):
        lats, lons = gps_data
        proj = CourseProjection()
        proj.calculate_bounds(lats, lons)
        expected_cos = math.cos(math.radians(float(np.nanmean(lats))))
        assert proj._cos_phi0 == pytest.approx(expected_cos, abs=1e-6)

    def test_constant_latitude_gets_padded(self):
        """If all points share the same latitude, bounds are padded."""
        lats = np.array([48.0, 48.0, 48.0])
        lons = np.array([11.0, 11.01, 11.02])
        proj = CourseProjection()
        proj.calculate_bounds(lats, lons)
        assert proj.is_valid
        assert proj.view_lat_max > proj.view_lat_min

    def test_constant_longitude_gets_padded(self):
        lats = np.array([48.0, 48.01, 48.02])
        lons = np.array([11.0, 11.0, 11.0])
        proj = CourseProjection()
        proj.calculate_bounds(lats, lons)
        assert proj.is_valid
        assert proj.view_lon_max > proj.view_lon_min

    # ── scale_coordinates ──────────────────────────────────────────

    def test_scale_coordinates_corner_cases(self, gps_data):
        lats, lons = gps_data
        proj = CourseProjection()
        proj.calculate_bounds(lats, lons, zoom_percent=100)
        width, height = 800, 600

        # Top-left of view → near (0, 0)
        x, y = proj.scale_coordinates(proj.view_lat_max, proj.view_lon_min, width, height)
        assert x == pytest.approx(0.0, abs=1.0)
        assert y == pytest.approx(0.0, abs=1.0)

        # Bottom-right of view → near (width, height)
        x, y = proj.scale_coordinates(proj.view_lat_min, proj.view_lon_max, width, height)
        assert x == pytest.approx(width, abs=1.0)
        assert y == pytest.approx(height, abs=1.0)

    def test_scale_coordinates_invalid_proj_returns_zero(self):
        proj = CourseProjection()
        x, y = proj.scale_coordinates(48.0, 11.0, 800, 600)
        assert x == 0.0
        assert y == 0.0

    # ── map_pixels_to_geo ──────────────────────────────────────────

    def test_roundtrip_geo_pixel_geo(self, gps_data):
        lats, lons = gps_data
        proj = CourseProjection()
        proj.calculate_bounds(lats, lons, zoom_percent=100)
        w, h = 800, 600
        lat, lon = 48.005, 11.005
        px, py = proj.scale_coordinates(lat, lon, w, h)
        result = proj.map_pixels_to_geo(px, py, w, h)
        assert result is not None
        lat_back, lon_back = result
        assert lat_back == pytest.approx(lat, abs=1e-4)
        assert lon_back == pytest.approx(lon, abs=1e-4)

    def test_map_pixels_invalid_proj_returns_none(self):
        proj = CourseProjection()
        assert proj.map_pixels_to_geo(100, 100, 800, 600) is None

    def test_map_pixels_zero_dimension_returns_none(self, gps_data):
        lats, lons = gps_data
        proj = CourseProjection()
        proj.calculate_bounds(lats, lons)
        assert proj.map_pixels_to_geo(100, 100, 0, 600) is None
        assert proj.map_pixels_to_geo(100, 100, 800, 0) is None

    # ── find_nearest_course_index ──────────────────────────────────

    def test_find_nearest_index_exact_point(self, gps_data):
        lats, lons = gps_data
        proj = CourseProjection()
        idx = proj.find_nearest_course_index(lats[0], lons[0], lats, lons)
        assert idx == 0

    def test_find_nearest_index_empty_arrays(self):
        proj = CourseProjection()
        assert proj.find_nearest_course_index(48.0, 11.0, np.array([]), np.array([])) is None

    def test_find_nearest_index_none_arrays(self):
        proj = CourseProjection()
        assert proj.find_nearest_course_index(48.0, 11.0, None, None) is None

    def test_find_nearest_index_nan_position(self, gps_data):
        lats, lons = gps_data
        proj = CourseProjection()
        assert proj.find_nearest_course_index(float("nan"), 11.0, lats, lons) is None

    # ── calculate_distance_meters ──────────────────────────────────

    def test_zero_distance(self):
        d = CourseProjection.calculate_distance_meters(48.0, 11.0, 48.0, 11.0)
        assert d == pytest.approx(0.0, abs=0.01)

    def test_known_distance(self):
        """~111 km between 1° latitude at equator."""
        d = CourseProjection.calculate_distance_meters(0.0, 0.0, 1.0, 0.0)
        assert 110_000 < d < 112_000

    # ── compute_cumulative_distance ────────────────────────────────

    def test_cumulative_starts_at_zero(self, gps_data):
        lats, lons = gps_data
        proj = CourseProjection()
        dists = proj.compute_cumulative_distance(lats, lons)
        assert dists[0] == 0.0
        assert len(dists) == len(lats)

    def test_cumulative_monotonically_increasing(self, gps_data):
        lats, lons = gps_data
        proj = CourseProjection()
        dists = proj.compute_cumulative_distance(lats, lons)
        for i in range(1, len(dists)):
            assert dists[i] >= dists[i - 1]

    def test_cumulative_single_point(self):
        proj = CourseProjection()
        dists = proj.compute_cumulative_distance(np.array([48.0]), np.array([11.0]))
        assert len(dists) == 1
        assert dists[0] == 0.0

    def test_cumulative_nan_handling(self):
        """NaN points should not reduce cumulative distance."""
        lats = np.array([48.0, float("nan"), 48.001])
        lons = np.array([11.0, float("nan"), 11.001])
        proj = CourseProjection()
        dists = proj.compute_cumulative_distance(lats, lons)
        assert dists[0] == 0.0
        assert dists[1] == dists[0]  # unchanged at NaN point
        assert dists[2] >= 0.0
