"""
Lap-Timing-Logik für das CourseWidget.

Kapselt die gesamte Runden-Erkennung:
  - Vorberechnung aller Crossings aus vorhandenen GPS-Daten
  - Lap-State-Tracking bei Timeline-Scrubbing
  - Rundenzeit-Statistik (best/current/recent)
  - Overlay-Text-Erzeugung
"""
from __future__ import annotations

import bisect
import math
from typing import Optional, Tuple, List

import numpy as np
import pandas as pd

from widgets.course_projection import safe_float, CourseProjection
import logging


# ──────────────────────────────────────────────────────────────────

class LapTracker:
    """Eigenständige Runden-Erkennung und -Statistik."""

    MIN_AUTOGUARD_LAP_TIME = 1.0
    CROSSING_TIME_TOLERANCE = 0.05
    RECENT_LAP_HISTORY_LENGTH = 3

    def __init__(
        self,
        widget_id: str = "course",
        lap_trigger_enabled: bool = False,
        lap_trigger_latitude: Optional[float] = None,
        lap_trigger_longitude: Optional[float] = None,
        lap_trigger_radius_m: float = 5.0,
        lap_min_time_s: Optional[float] = None,
        lap_trigger_track_percent: Optional[float] = None,
        lap_finish_track_percent: Optional[float] = None,
    ) -> None:
        self.logger = logging.getLogger(f"LapTracker-{widget_id}")

        self.lap_trigger_enabled = bool(lap_trigger_enabled)
        self.lap_trigger_latitude = safe_float(lap_trigger_latitude)
        self.lap_trigger_longitude = safe_float(lap_trigger_longitude)

        radius_val = safe_float(lap_trigger_radius_m)
        self.lap_trigger_radius_m = max(0.1, radius_val) if radius_val else 5.0

        min_time_val = safe_float(lap_min_time_s)
        self.lap_min_time_s = (
            max(0.1, min_time_val)
            if min_time_val is not None and min_time_val > 0
            else None
        )

        percent_val = safe_float(lap_trigger_track_percent)
        if percent_val is not None:
            percent_val = max(0.0, min(100.0, percent_val))
        self.lap_trigger_track_percent = percent_val

        # Ziel-Trigger für Einzel-Hotlaps (kein geschlossener Rundkurs).
        # None = klassischer Rundkurs (Start = Ziel).
        self.lap_finish_track_percent = normalize_finish_percent(
            lap_finish_track_percent
        )

        # State
        self._lap_crossings: List[float] = []
        self._last_reported_crossing_index: int = -1
        self._lap_start_timestamp: Optional[float] = None
        self._last_timestamp: Optional[float] = None
        self.lap_times: List[float] = []
        self.best_lap: Optional[float] = None
        self._last_track_percent: Optional[float] = None
        self._lap_detection_active = bool(
            self.lap_trigger_enabled
        )

    # ── State-Management ─────────────────────────────────────────

    def reset(self) -> None:
        self._lap_start_timestamp = None
        self._last_timestamp = None
        self.lap_times = []
        self.best_lap = None
        self._last_track_percent = None
        self._lap_crossings = []
        self._last_reported_crossing_index = -1

    def update_detection_requirements(self, average_laps_enabled: bool) -> bool:
        """Aktualisiert ``_lap_detection_active`` und gibt True zurück bei Änderung."""
        want_active = bool(self.lap_trigger_enabled or average_laps_enabled)
        previous = self._lap_detection_active
        if want_active == previous:
            return False
        self._lap_detection_active = want_active
        if not want_active:
            self.reset()
        return True

    @property
    def detection_active(self) -> bool:
        return self._lap_detection_active

    @property
    def crossings(self) -> List[float]:
        return self._lap_crossings

    @property
    def hotlap_mode(self) -> bool:
        """True = Start/Ziel-Paare statt geschlossener Rundkurs."""
        return self.lap_finish_track_percent is not None

    def lap_segments(self) -> List[Tuple[float, float]]:
        """(start, ende) je Runde. Hotlap: Paare, sonst aufeinanderfolgende Crossings."""
        cr = self._lap_crossings
        if self.hotlap_mode:
            return list(zip(cr[0::2], cr[1::2]))
        return list(zip(cr, cr[1:]))

    # ── Statistik ────────────────────────────────────────────────

    def lap_durations(self, until_timestamp: Optional[float] = None) -> List[float]:
        """Gültige Rundenzeiten; optional nur Runden, die bis ``until_timestamp`` fertig sind."""
        return [
            end - start
            for start, end in self.lap_segments()
            if (until_timestamp is None or end <= until_timestamp)
            and end - start > 0
            and end - start >= self.MIN_AUTOGUARD_LAP_TIME
            and (self.lap_min_time_s is None or end - start >= self.lap_min_time_s)
        ]

    def recalculate_stats(self) -> None:
        durations = self.lap_durations()
        self.lap_times = durations
        self.best_lap = min(durations) if durations else None

    # ── Crossing-Registrierung ───────────────────────────────────

    def record_crossing(self, timestamp: float) -> Tuple[bool, Optional[float], Optional[int]]:
        """Sortiert einfügen, dedupliziert, prüft Min-Zeit."""
        if timestamp is None or not math.isfinite(timestamp):
            return False, None, None

        idx = bisect.bisect_left(self._lap_crossings, timestamp)

        if (
            idx < len(self._lap_crossings)
            and abs(self._lap_crossings[idx] - timestamp) <= self.CROSSING_TIME_TOLERANCE
        ):
            return False, None, idx
        if idx > 0 and abs(timestamp - self._lap_crossings[idx - 1]) <= self.CROSSING_TIME_TOLERANCE:
            return False, None, idx

        self._lap_crossings.insert(idx, timestamp)

        lap_time = None
        if idx > 0:
            prev_ts = self._lap_crossings[idx - 1]
            lap_time = timestamp - prev_ts
            if (
                lap_time <= 0
                or lap_time < self.MIN_AUTOGUARD_LAP_TIME
                or (self.lap_min_time_s is not None and lap_time < self.lap_min_time_s)
            ):
                self._lap_crossings.pop(idx)
                return False, None, idx

        self.recalculate_stats()
        return True, lap_time, idx

    def register_crossing(self, timestamp: float) -> bool:
        """High-level Crossing-Registrierung mit Logging."""
        inserted, lap_time, idx = self.record_crossing(timestamp)
        if not inserted:
            return False

        if idx is None:
            idx = len(self._lap_crossings) - 1
        self._last_reported_crossing_index = max(
            self._last_reported_crossing_index, idx
        )

        if len(self._lap_crossings) == 1:
            self.logger.info("Lap trigger armed (first crossing).")
            return True

        if idx is not None and idx != len(self._lap_crossings) - 1:
            return True

        if lap_time is not None:
            self.logger.info(f"Lap completed in {lap_time:.3f} s")
        return True

    # ── Vorberechnung ────────────────────────────────────────────

    def precompute_crossings(
        self,
        course_time_array: Optional[np.ndarray],
        course_lat_array: Optional[np.ndarray],
        course_lon_array: Optional[np.ndarray],
        projection: CourseProjection,
        course_points: list,
    ) -> None:
        """Berechnet alle Lap-Crossings vorab aus den vollständigen GPS-Daten."""
        self._lap_crossings = []
        self._last_reported_crossing_index = -1
        self._lap_start_timestamp = None

        if not self._lap_detection_active:
            self.recalculate_stats()
            return

        if (
            course_time_array is None
            or course_lat_array is None
            or course_lon_array is None
        ):
            self.recalculate_stats()
            return

        try:
            time_arr = np.asarray(course_time_array, dtype=float)
            lat_arr = np.asarray(course_lat_array, dtype=float)
            lon_arr = np.asarray(course_lon_array, dtype=float)
        except Exception as exc:
            self.logger.debug(f"Array conversion error: {exc}")
            self.recalculate_stats()
            return

        min_len = min(time_arr.size, lat_arr.size, lon_arr.size)
        if min_len < 2:
            self.recalculate_stats()
            return
        time_arr = time_arr[:min_len]
        lat_arr = lat_arr[:min_len]
        lon_arr = lon_arr[:min_len]

        valid = np.isfinite(time_arr) & np.isfinite(lat_arr) & np.isfinite(lon_arr)
        if not np.any(valid):
            self.recalculate_stats()
            return
        if not np.all(valid):
            time_arr = time_arr[valid]
            lat_arr = lat_arr[valid]
            lon_arr = lon_arr[valid]
            if time_arr.size < 2:
                self.recalculate_stats()
                return

        # ponytail: Erkennung läuft ausschließlich über den Trigger-Radius.
        # Strecken-Prozent wird vorab in einen Kurspunkt übersetzt – nur so
        # wird jede Runde erkannt (ein Prozentwert über der Gesamtaufnahme
        # würde genau einmal ausgelöst).
        if (
            self.lap_trigger_latitude is None
            and self.lap_trigger_longitude is None
            and self.lap_trigger_track_percent is not None
        ):
            self.apply_track_percent_trigger(course_points)

        inside_flags = self._compute_inside_flags(
            lat_arr, lon_arr, self.lap_trigger_latitude, self.lap_trigger_longitude,
        )
        if inside_flags is None:
            self.recalculate_stats()
            return

        new_crossings = self._scan_crossings(time_arr, inside_flags)

        if self.hotlap_mode:
            finish_point = self.get_finish_point(course_points)
            finish_flags = (
                self._compute_inside_flags(lat_arr, lon_arr, *finish_point)
                if finish_point is not None
                else None
            )
            finish_crossings = (
                self._scan_crossings(time_arr, finish_flags)
                if finish_flags is not None
                else []
            )
            new_crossings = pair_start_finish(new_crossings, finish_crossings)

        self._lap_crossings = new_crossings
        self.recalculate_stats()

        if new_crossings:
            self.logger.info(
                f"Precomputed {len(new_crossings)} lap trigger crossings."
            )

    def _compute_inside_flags(
        self,
        lat_arr: np.ndarray,
        lon_arr: np.ndarray,
        trigger_lat: Optional[float],
        trigger_lon: Optional[float],
    ) -> Optional[np.ndarray]:
        if trigger_lat is None or trigger_lon is None:
            return None
        try:
            trigger_lat_rad = math.radians(float(trigger_lat))
            trigger_lon_rad = math.radians(float(trigger_lon))
            lat_rad = np.deg2rad(lat_arr)
            lon_rad = np.deg2rad(lon_arr)
            dlat = lat_rad - trigger_lat_rad
            dlon = lon_rad - trigger_lon_rad
            a = (
                np.sin(dlat / 2.0) ** 2
                + np.cos(trigger_lat_rad) * np.cos(lat_rad) * np.sin(dlon / 2.0) ** 2
            )
            np.clip(a, 0.0, 1.0, out=a)
            c = 2.0 * np.arctan2(np.sqrt(a), np.sqrt(1.0 - a))
            distances = 6_371_000.0 * c
            return distances <= float(self.lap_trigger_radius_m)
        except Exception as exc:
            self.logger.debug(f"Unable to compute trigger radius mask: {exc}")
            return None

    @staticmethod
    def _scan_crossings(
        time_arr: np.ndarray, inside_flags: np.ndarray,
    ) -> List[float]:
        """Zeitpunkte, zu denen der Trigger-Radius betreten wird."""
        new_crossings: List[float] = []
        prev_inside = False

        for idx, ts in enumerate(time_arr):
            if not math.isfinite(ts):
                continue
            inside = bool(inside_flags[idx])

            if inside and not prev_inside:
                crossing_ts = float(ts)
                if (
                    not new_crossings
                    or (crossing_ts - new_crossings[-1])
                    > LapTracker.CROSSING_TIME_TOLERANCE
                ):
                    new_crossings.append(crossing_ts)

            prev_inside = inside

        return new_crossings

    # ── Timeline-State ───────────────────────────────────────────

    def update_state_for_timestamp(
        self,
        current_timestamp: Optional[float],
        previous_timestamp: Optional[float],
    ) -> None:
        """Aktualisiert Lap-State bei Timeline-Navigation (bisect)."""
        if not self._lap_detection_active or not self._lap_crossings:
            return

        if current_timestamp is None or not math.isfinite(current_timestamp):
            return

        if (
            previous_timestamp is None
            or not math.isfinite(previous_timestamp)
            or current_timestamp < previous_timestamp
        ):
            idx = bisect.bisect_right(self._lap_crossings, current_timestamp) - 1
            self._lap_start_timestamp = (
                self._lap_crossings[idx] if idx >= 0 else None
            )
            self._last_reported_crossing_index = idx
            return

        start_idx = bisect.bisect_right(self._lap_crossings, previous_timestamp)
        end_idx = bisect.bisect_right(self._lap_crossings, current_timestamp)

        if end_idx > start_idx:
            for idx in range(start_idx, end_idx):
                if idx <= self._last_reported_crossing_index:
                    continue
                if idx == 0 or (self.hotlap_mode and idx % 2 == 0):
                    self.logger.info("Lap trigger armed (first crossing).")
                else:
                    lap_time = (
                        self._lap_crossings[idx] - self._lap_crossings[idx - 1]
                    )
                    if lap_time >= self.MIN_AUTOGUARD_LAP_TIME and (
                        self.lap_min_time_s is None or lap_time >= self.lap_min_time_s
                    ):
                        self.logger.info(f"Lap completed in {lap_time:.3f} s")
            self._last_reported_crossing_index = end_idx - 1
            self._lap_start_timestamp = self._lap_crossings[end_idx - 1]

    # ── Overlay-Text ─────────────────────────────────────────────

    def format_overlay_text(
        self, current_timestamp: Optional[float]
    ) -> Optional[str]:
        """Erzeugt den Lap-Overlay-String (best/current/recent)."""
        best_line = "Best: --"
        if self.best_lap is not None and math.isfinite(self.best_lap):
            best_line = f"Best: {self.best_lap:.2f}s"

        current_line = "Current: --"
        prev_crossing = None
        if (
            current_timestamp is not None
            and math.isfinite(current_timestamp)
            and self._lap_crossings
        ):
            idx = bisect.bisect_right(self._lap_crossings, current_timestamp) - 1
            # Hotlap: ungerader Index = hinter dem Ziel, keine laufende Runde
            if idx >= 0 and not (self.hotlap_mode and idx % 2 == 1):
                prev_crossing = self._lap_crossings[idx]

        if (
            prev_crossing is not None
            and current_timestamp is not None
            and math.isfinite(current_timestamp)
            and current_timestamp >= prev_crossing
        ):
            current_value = current_timestamp - prev_crossing
            if current_value >= 0:
                current_line = f"Current: {current_value:.2f}s"

        target_recent = self.RECENT_LAP_HISTORY_LENGTH
        # Nur Runden, die vor der aktuellen Timeline-Position beendet wurden.
        if current_timestamp is not None and math.isfinite(current_timestamp):
            completed = self.lap_durations(current_timestamp)
        else:
            completed = self.lap_times
        if completed:
            recent = completed[-target_recent:]
            recent_strings = [
                f"{lap:.2f}s" for lap in reversed(recent) if math.isfinite(lap)
            ]
            if recent_strings:
                label_count = min(target_recent, len(recent_strings))
                recent_line = f"Last {label_count}: " + " / ".join(recent_strings)
            else:
                recent_line = f"Last {target_recent}: --"
        else:
            recent_line = f"Last {target_recent}: --"

        return "\n".join([best_line, current_line, recent_line])

    # ── Trigger-Konfiguration ────────────────────────────────────

    def apply_track_percent_trigger(self, course_points: list) -> bool:
        """Setzt Trigger-Lat/Lon basierend auf ``lap_trigger_track_percent``."""
        point = point_at_percent(course_points, self.lap_trigger_track_percent)
        if point is None:
            return False
        self.lap_trigger_latitude, self.lap_trigger_longitude = point
        return True

    def get_finish_point(self, course_points: list) -> Optional[Tuple[float, float]]:
        """(lat, lon) des Ziel-Triggers oder None im Rundkurs-Modus."""
        return point_at_percent(course_points, self.lap_finish_track_percent)

    # ── Lap-Info-API ─────────────────────────────────────────────

    def get_lap_times(self) -> List[float]:
        return list(self.lap_times)

    def get_current_lap_info(
        self,
        timestamp: Optional[float] = None,
        normalize_fn=None,
    ) -> Tuple[int, Optional[float]]:
        if timestamp is None:
            timestamp = self._last_timestamp
        elif normalize_fn is not None:
            timestamp = normalize_fn(timestamp)
        if (
            timestamp is None
            or not math.isfinite(timestamp)
            or not self._lap_crossings
        ):
            return 0, None

        idx = bisect.bisect_right(self._lap_crossings, timestamp) - 1
        if idx < 0:
            return 0, None

        if self.hotlap_mode:
            lap_number = idx // 2 + 1
            if idx % 2 == 1:  # zwischen zwei Hotlaps
                return lap_number, None
            lap_start = self._lap_crossings[idx]
            return lap_number, max(0.0, timestamp - lap_start)

        lap_start = self._lap_crossings[idx]
        lap_number = max(1, idx + 1)
        if timestamp < lap_start:
            return lap_number, None
        return lap_number, timestamp - lap_start


# ──────────────────────────────────────────────────────────────────
# Standalone helpers
# ──────────────────────────────────────────────────────────────────

def normalize_finish_percent(value) -> Optional[float]:
    """Ziel-Prozent normalisieren. Negativ/leer = kein Ziel-Trigger (Rundkurs)."""
    percent = safe_float(value)
    if percent is None or not math.isfinite(percent) or percent < 0.0:
        return None
    return min(100.0, percent)


def pair_start_finish(
    starts: List[float], finishes: List[float],
) -> List[float]:
    """Verschachtelt Start-/Ziel-Crossings zu [start, ziel, start, ziel, ...]."""
    paired: List[float] = []
    fi = 0
    for start in starts:
        if paired and start <= paired[-1]:
            continue  # Start liegt noch in der vorherigen Runde
        while fi < len(finishes) and finishes[fi] <= start:
            fi += 1
        if fi >= len(finishes):
            break
        paired.extend((start, finishes[fi]))
        fi += 1
    return paired


def point_at_percent(
    course_points: list, percent: Optional[float],
) -> Optional[Tuple[float, float]]:
    """Kurspunkt (lat, lon) an einer Streckenposition in Prozent."""
    if percent is None or not course_points or not math.isfinite(percent):
        return None
    percent = max(0.0, min(100.0, float(percent)))
    last = len(course_points) - 1
    index = max(0, min(last, int(round((percent / 100.0) * last))))
    lat, lon = course_points[index]
    lat_val = safe_float(lat)
    lon_val = safe_float(lon)
    if lat_val is None or lon_val is None:
        return None
    if not math.isfinite(lat_val) or not math.isfinite(lon_val):
        return None
    return lat_val, lon_val


def convert_timestamp_series(
    series: Optional[pd.Series],
) -> Tuple[Optional[np.ndarray], Optional[float]]:
    """Konvertiert Pandas-Timestamps → float-Array mit Offset-Basis."""
    if series is None:
        return None, None
    try:
        data = series if isinstance(series, pd.Series) else pd.Series(series)
    except Exception:
        return None, None

    if data.empty:
        return None, None

    try:
        if pd.api.types.is_datetime64_any_dtype(data):
            dt_series = data.astype("datetime64[ns]")
            arr = (
                dt_series.to_numpy(dtype="datetime64[ns]")
                .astype(np.int64)
                .astype(np.float64)
                / 1e9
            )
        else:
            arr = pd.to_numeric(data, errors="coerce").to_numpy(dtype=float)
    except Exception:
        arr = pd.to_numeric(data, errors="coerce").to_numpy(dtype=float)

    if arr.size == 0:
        return None, None

    finite_mask = np.isfinite(arr)
    if not finite_mask.any():
        return None, None

    base = arr[finite_mask][0]
    arr = arr.astype(float, copy=True)
    arr[finite_mask] = arr[finite_mask] - base
    return arr, float(base)
