"""
Tests for widgets.course_lap_tracker – LapTracker, helpers.
"""
import math
import pytest
import numpy as np
import pandas as pd

from widgets.course_lap_tracker import (
    LapTracker,
    convert_timestamp_series,
    pair_start_finish,
)
from widgets.course_projection import CourseProjection


# ════════════════════════════════════════════════════════════════════
# convert_timestamp_series
# ════════════════════════════════════════════════════════════════════


class TestConvertTimestampSeries:
    def test_numeric_series(self):
        s = pd.Series([10.0, 20.0, 30.0])
        arr, base = convert_timestamp_series(s)
        assert arr is not None
        assert base == pytest.approx(10.0)
        assert arr[0] == pytest.approx(0.0)
        assert arr[2] == pytest.approx(20.0)

    def test_empty_series(self):
        arr, base = convert_timestamp_series(pd.Series(dtype=float))
        assert arr is None
        assert base is None

    def test_none_input(self):
        arr, base = convert_timestamp_series(None)
        assert arr is None
        assert base is None

    def test_all_nan(self):
        s = pd.Series([float("nan"), float("nan")])
        arr, base = convert_timestamp_series(s)
        assert arr is None
        assert base is None


# ════════════════════════════════════════════════════════════════════
# LapTracker
# ════════════════════════════════════════════════════════════════════


class TestLapTrackerInit:
    def test_defaults(self):
        lt = LapTracker()
        assert lt.lap_trigger_enabled is False
        assert lt.lap_trigger_latitude is None
        assert lt.lap_trigger_longitude is None
        assert lt.lap_trigger_radius_m == 5.0
        assert lt.lap_min_time_s is None
        assert lt.lap_trigger_track_percent is None
        assert lt.lap_times == []
        assert lt.best_lap is None

    def test_with_trigger(self):
        lt = LapTracker(
            lap_trigger_enabled=True,
            lap_trigger_latitude=48.0,
            lap_trigger_longitude=11.0,
            lap_trigger_radius_m=10.0,
            lap_min_time_s=5.0,
        )
        assert lt.lap_trigger_enabled is True
        assert lt.lap_trigger_latitude == pytest.approx(48.0)
        assert lt.lap_trigger_longitude == pytest.approx(11.0)
        assert lt.lap_trigger_radius_m == pytest.approx(10.0)
        assert lt.lap_min_time_s == pytest.approx(5.0)

    def test_invalid_radius_clamped(self):
        lt = LapTracker(lap_trigger_radius_m=-5.0)
        assert lt.lap_trigger_radius_m == pytest.approx(0.1)  # clamped to min 0.1

    def test_nan_radius_fallback(self):
        lt = LapTracker(lap_trigger_radius_m=float("nan"))
        assert lt.lap_trigger_radius_m == 5.0

    def test_track_percent_clamped(self):
        lt = LapTracker(lap_trigger_track_percent=150.0)
        assert lt.lap_trigger_track_percent == pytest.approx(100.0)

    def test_track_percent_negative_clamped(self):
        lt = LapTracker(lap_trigger_track_percent=-10.0)
        assert lt.lap_trigger_track_percent == pytest.approx(0.0)


class TestLapTrackerReset:
    def test_reset_clears_state(self):
        lt = LapTracker(lap_trigger_enabled=True)
        lt.lap_times = [10.0, 20.0]
        lt.best_lap = 10.0
        lt._lap_crossings = [1.0, 11.0]
        lt.reset()
        assert lt.lap_times == []
        assert lt.best_lap is None
        assert lt._lap_crossings == []


class TestLapTrackerCrossings:
    def test_record_first_crossing(self):
        lt = LapTracker(lap_trigger_enabled=True)
        inserted, lap_time, idx = lt.record_crossing(0.0)
        assert inserted is True
        assert lap_time is None  # no previous crossing
        assert len(lt._lap_crossings) == 1

    def test_record_second_crossing_with_lap_time(self):
        lt = LapTracker(lap_trigger_enabled=True)
        lt.record_crossing(0.0)
        inserted, lap_time, idx = lt.record_crossing(15.0)
        assert inserted is True
        assert lap_time == pytest.approx(15.0)
        assert len(lt.lap_times) == 1
        assert lt.best_lap == pytest.approx(15.0)

    def test_duplicate_crossing_rejected(self):
        lt = LapTracker(lap_trigger_enabled=True)
        lt.record_crossing(5.0)
        inserted, _, _ = lt.record_crossing(5.0)
        assert inserted is False
        assert len(lt._lap_crossings) == 1

    def test_too_close_crossing_rejected(self):
        lt = LapTracker(lap_trigger_enabled=True)
        lt.record_crossing(5.0)
        inserted, _, _ = lt.record_crossing(5.01)  # within CROSSING_TIME_TOLERANCE
        assert inserted is False

    def test_below_min_autoguard_rejected(self):
        lt = LapTracker(lap_trigger_enabled=True)
        lt.record_crossing(0.0)
        inserted, _, _ = lt.record_crossing(0.5)  # < MIN_AUTOGUARD_LAP_TIME (1.0)
        assert inserted is False

    def test_below_custom_min_time_rejected(self):
        lt = LapTracker(lap_trigger_enabled=True, lap_min_time_s=10.0)
        lt.record_crossing(0.0)
        inserted, _, _ = lt.record_crossing(5.0)  # < 10.0s
        assert inserted is False

    def test_nan_timestamp_rejected(self):
        lt = LapTracker(lap_trigger_enabled=True)
        inserted, _, _ = lt.record_crossing(float("nan"))
        assert inserted is False

    def test_crossings_sorted(self):
        lt = LapTracker(lap_trigger_enabled=True)
        lt.record_crossing(10.0)
        lt.record_crossing(30.0)
        lt.record_crossing(20.0)  # out of order
        assert lt._lap_crossings == sorted(lt._lap_crossings)

    def test_register_crossing_returns_true_on_insert(self):
        lt = LapTracker(lap_trigger_enabled=True)
        assert lt.register_crossing(0.0) is True
        assert lt.register_crossing(10.0) is True

    def test_register_crossing_returns_false_on_duplicate(self):
        lt = LapTracker(lap_trigger_enabled=True)
        lt.register_crossing(5.0)
        assert lt.register_crossing(5.0) is False


class TestLapTrackerStats:
    def test_recalculate_multiple_laps(self):
        lt = LapTracker(lap_trigger_enabled=True)
        lt._lap_crossings = [0.0, 10.0, 25.0, 32.0]
        lt.recalculate_stats()
        assert len(lt.lap_times) == 3
        assert lt.lap_times == [10.0, 15.0, 7.0]
        assert lt.best_lap == pytest.approx(7.0)

    def test_recalculate_with_min_time(self):
        lt = LapTracker(lap_trigger_enabled=True, lap_min_time_s=12.0)
        lt._lap_crossings = [0.0, 10.0, 25.0]
        lt.recalculate_stats()
        # 10.0s < 12.0s → filtered; 15.0s >= 12.0s → kept
        assert len(lt.lap_times) == 1
        assert lt.lap_times == [15.0]

    def test_recalculate_empty(self):
        lt = LapTracker()
        lt.recalculate_stats()
        assert lt.lap_times == []
        assert lt.best_lap is None


class TestLapTrackerDetection:
    def test_update_detection_requirements(self):
        lt = LapTracker(lap_trigger_enabled=False)
        assert lt.detection_active is False
        changed = lt.update_detection_requirements(average_laps_enabled=True)
        assert changed is True
        assert lt.detection_active is True

    def test_update_detection_no_change(self):
        lt = LapTracker(lap_trigger_enabled=True)
        changed = lt.update_detection_requirements(average_laps_enabled=False)
        assert changed is False  # already active from lap_trigger_enabled

    def test_deactivation_resets_state(self):
        lt = LapTracker(lap_trigger_enabled=False)
        lt._lap_detection_active = True
        lt._lap_crossings = [1.0, 2.0]
        lt.update_detection_requirements(average_laps_enabled=False)
        assert lt._lap_crossings == []


class TestLapTrackerOverlayText:
    def test_no_laps(self):
        lt = LapTracker()
        text = lt.format_overlay_text(5.0)
        assert "Best: --" in text
        assert "Current: --" in text

    def test_with_laps(self):
        lt = LapTracker(lap_trigger_enabled=True)
        lt._lap_crossings = [0.0, 10.0, 22.0]
        lt.recalculate_stats()
        text = lt.format_overlay_text(25.0)
        assert "Best: 10.00s" in text
        assert "Current:" in text
        # current = 25.0 - 22.0 = 3.0
        assert "3.00s" in text

    def test_none_timestamp(self):
        lt = LapTracker()
        text = lt.format_overlay_text(None)
        assert "Current: --" in text

    def test_recent_lap_line(self):
        lt = LapTracker()
        lt.lap_times = [10.5, 12.3, 11.1]
        text = lt.format_overlay_text(None)
        assert "Last 3:" in text
        assert "10.50s" in text

    def test_recent_laps_relative_to_current_lap(self):
        # Runden: 10s, 15s, 20s, 25s, 30s
        lt = LapTracker(lap_trigger_enabled=True)
        lt._lap_crossings = [0.0, 10.0, 25.0, 45.0, 70.0, 100.0]
        lt.recalculate_stats()
        # Mitten in der letzten Runde: nur die davor beendeten Runden zaehlen.
        assert "Last 3: 25.00s / 20.00s / 15.00s" in lt.format_overlay_text(80.0)
        # Am Ende: die drei letzten Runden der Session.
        assert "Last 3: 30.00s / 25.00s / 20.00s" in lt.format_overlay_text(110.0)


class TestLapTrackerTimeline:
    def test_update_state_for_timestamp_forward(self):
        lt = LapTracker(lap_trigger_enabled=True)
        lt._lap_detection_active = True
        lt._lap_crossings = [0.0, 10.0, 20.0]
        lt.recalculate_stats()

        lt.update_state_for_timestamp(15.0, 5.0)
        assert lt._lap_start_timestamp == pytest.approx(10.0)

    def test_update_state_backward_jump(self):
        lt = LapTracker(lap_trigger_enabled=True)
        lt._lap_detection_active = True
        lt._lap_crossings = [0.0, 10.0, 20.0]

        lt.update_state_for_timestamp(5.0, 15.0)  # backward
        assert lt._lap_start_timestamp == pytest.approx(0.0)

    def test_update_state_none_timestamp(self):
        lt = LapTracker(lap_trigger_enabled=True)
        lt._lap_detection_active = True
        lt._lap_crossings = [0.0, 10.0]
        lt.update_state_for_timestamp(None, 5.0)
        # Should not crash

    def test_update_state_inactive(self):
        lt = LapTracker(lap_trigger_enabled=False)
        lt._lap_crossings = [0.0, 10.0]
        lt.update_state_for_timestamp(5.0, 0.0)
        # Should not crash, detection is off


class TestLapTrackerInfo:
    def test_get_lap_times_copy(self):
        lt = LapTracker()
        lt.lap_times = [10.0, 20.0]
        result = lt.get_lap_times()
        result.append(30.0)
        assert len(lt.lap_times) == 2  # original unchanged

    def test_get_current_lap_info_no_crossings(self):
        lt = LapTracker()
        lap_num, elapsed = lt.get_current_lap_info(timestamp=5.0)
        assert lap_num == 0
        assert elapsed is None

    def test_get_current_lap_info_between_crossings(self):
        lt = LapTracker(lap_trigger_enabled=True)
        lt._lap_crossings = [0.0, 10.0, 20.0]
        lap_num, elapsed = lt.get_current_lap_info(timestamp=15.0)
        assert lap_num == 2
        assert elapsed == pytest.approx(5.0)

    def test_get_current_lap_info_before_first_crossing(self):
        lt = LapTracker(lap_trigger_enabled=True)
        lt._lap_crossings = [5.0]
        lap_num, elapsed = lt.get_current_lap_info(timestamp=2.0)
        assert lap_num == 0
        assert elapsed is None


class TestLapTrackerApplyPercentTrigger:
    def test_apply_percent_trigger(self):
        lt = LapTracker(lap_trigger_track_percent=50.0)
        points = [(48.0 + i * 0.001, 11.0 + i * 0.001) for i in range(101)]
        result = lt.apply_track_percent_trigger(points)
        assert result is True
        assert lt.lap_trigger_latitude is not None
        assert lt.lap_trigger_longitude is not None

    def test_no_percent_no_trigger(self):
        lt = LapTracker()
        assert lt.apply_track_percent_trigger([(48.0, 11.0)]) is False

    def test_empty_points(self):
        lt = LapTracker(lap_trigger_track_percent=50.0)
        assert lt.apply_track_percent_trigger([]) is False


class TestLapTrackerHotlap:
    """Start/Ziel-Trigger für nicht geschlossene Runden (Einzel-Hotlap)."""

    def test_disabled_by_default_and_for_negative_percent(self):
        assert LapTracker().hotlap_mode is False
        assert LapTracker(lap_finish_track_percent=-1.0).hotlap_mode is False
        assert LapTracker(lap_finish_track_percent=80.0).hotlap_mode is True

    def test_pair_start_finish_interleaves(self):
        assert pair_start_finish([0.0, 100.0], [50.0, 150.0]) == [0.0, 50.0, 100.0, 150.0]

    def test_pair_start_finish_ignores_start_inside_open_lap(self):
        # zweiter Start vor dem ersten Ziel → verworfen
        assert pair_start_finish([0.0, 10.0, 100.0], [50.0, 150.0]) == [0.0, 50.0, 100.0, 150.0]

    def test_pair_start_finish_drops_trailing_start(self):
        assert pair_start_finish([0.0, 100.0], [50.0]) == [0.0, 50.0]

    def test_stats_use_start_finish_pairs(self):
        lt = LapTracker(lap_trigger_enabled=True, lap_finish_track_percent=80.0)
        lt._lap_crossings = [0.0, 50.0, 100.0, 170.0]
        lt.recalculate_stats()
        assert lt.lap_times == pytest.approx([50.0, 70.0])
        assert lt.best_lap == pytest.approx(50.0)
        assert lt.lap_segments() == [(0.0, 50.0), (100.0, 170.0)]

    def test_closed_loop_still_uses_consecutive_crossings(self):
        lt = LapTracker(lap_trigger_enabled=True)
        lt._lap_crossings = [0.0, 50.0, 100.0]
        lt.recalculate_stats()
        assert lt.lap_times == pytest.approx([50.0, 50.0])

    def test_lap_info_and_overlay_between_hotlaps(self):
        lt = LapTracker(lap_trigger_enabled=True, lap_finish_track_percent=80.0)
        lt._lap_crossings = [0.0, 50.0, 100.0, 170.0]
        lt.recalculate_stats()
        # während der zweiten Hotlap
        assert lt.get_current_lap_info(timestamp=120.0) == (2, pytest.approx(20.0))
        assert "Current: 20.00s" in lt.format_overlay_text(120.0)
        # zwischen den Hotlaps (Auslaufrunde)
        assert lt.get_current_lap_info(timestamp=60.0) == (1, None)
        assert "Current: --" in lt.format_overlay_text(60.0)

    def test_precompute_pairs_start_and_finish(self):
        # Zwei Durchfahrten über eine Strecke, Trigger bei 10 % und Ziel bei 90 %
        lt = LapTracker(lap_trigger_enabled=True, lap_trigger_track_percent=10.0,
                        lap_finish_track_percent=90.0)
        n = 201
        time_arr = np.arange(n, dtype=float)
        lat_arr = np.linspace(48.0, 48.02, n)
        lon_arr = np.full(n, 11.0)
        points = list(zip(lat_arr, lon_arr))
        lt.precompute_crossings(time_arr, lat_arr, lon_arr, CourseProjection(), points)

        assert lt.hotlap_mode is True
        assert len(lt.crossings) % 2 == 0
        assert lt.crossings, "keine Crossings gefunden"
        for start, end in lt.lap_segments():
            assert end > start
        assert lt.lap_times == pytest.approx([end - start for start, end in lt.lap_segments()])

    def test_precompute_finds_every_hotlap_not_just_the_first(self):
        # Drei Durchfahrten derselben Strecke hintereinander
        lt = LapTracker(lap_trigger_enabled=True, lap_trigger_track_percent=10.0,
                        lap_finish_track_percent=90.0)
        one_lap = np.linspace(48.0, 48.02, 101)
        lat_arr = np.concatenate([one_lap, one_lap, one_lap])
        lon_arr = np.full(lat_arr.size, 11.0)
        time_arr = np.arange(lat_arr.size, dtype=float)
        # Kurspunkte = eine Runde, Trigger bei 10 % / Ziel bei 90 % der Strecke
        points = list(zip(one_lap, np.full(one_lap.size, 11.0)))
        lt.precompute_crossings(time_arr, lat_arr, lon_arr, CourseProjection(), points)

        assert lt.lap_segments() == [(10.0, 90.0), (111.0, 191.0), (212.0, 292.0)]
