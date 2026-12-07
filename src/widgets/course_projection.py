"""
Equirectangular-Projektion und Geo-Berechnungen für das CourseWidget.

Kapselt die gesamte Koordinaten-Mathematik:
  - Lat/Lon → Pixel-Umrechnung (und invers)
  - Bounds-Berechnung mit Quantil-Zoom
  - Haversine-Distanzen und kumulative Streckenlänge
  - Nächster-Punkt-Suche im Kurs
"""
from __future__ import annotations

import math
from typing import Optional, Tuple, List

import numpy as np


class CourseProjection:
    """Zustandsbehaftete Projektion: speichert Bounds/Scale nach ``calculate_bounds()``."""

    def __init__(self) -> None:
        self.lat_min: Optional[float] = None
        self.lat_max: Optional[float] = None
        self.lon_min: Optional[float] = None
        self.lon_max: Optional[float] = None
        self.view_lat_min: Optional[float] = None
        self.view_lat_max: Optional[float] = None
        self.view_lon_min: Optional[float] = None
        self.view_lon_max: Optional[float] = None
        self._cos_phi0: float = 1.0
        self._x_range: Optional[float] = None
        self._y_range: Optional[float] = None

    # ------------------------------------------------------------------
    # Bounds
    # ------------------------------------------------------------------

    def calculate_bounds(
        self,
        lats: np.ndarray,
        lons: np.ndarray,
        zoom_percent: int = 95,
    ) -> None:
        """Berechnet Min/Max, Quantil-View-Bounds und cos(φ₀)."""
        self.lat_min = float(np.nanmin(lats))
        self.lat_max = float(np.nanmax(lats))
        self.lon_min = float(np.nanmin(lons))
        self.lon_max = float(np.nanmax(lons))

        q = zoom_percent / 100.0
        lower = (1.0 - q) / 2.0
        upper = 1.0 - lower
        try:
            self.view_lat_min = float(np.nanquantile(lats, lower))
            self.view_lat_max = float(np.nanquantile(lats, upper))
            self.view_lon_min = float(np.nanquantile(lons, lower))
            self.view_lon_max = float(np.nanquantile(lons, upper))
        except Exception:
            self.view_lat_min, self.view_lat_max = self.lat_min, self.lat_max
            self.view_lon_min, self.view_lon_max = self.lon_min, self.lon_max

        if abs(self.view_lat_max - self.view_lat_min) < 1e-9:
            pad = max(1e-6, abs(self.lat_max - self.lat_min) * 0.01)
            self.view_lat_min -= pad
            self.view_lat_max += pad
        if abs(self.view_lon_max - self.view_lon_min) < 1e-9:
            pad = max(1e-6, abs(self.lon_max - self.lon_min) * 0.01)
            self.view_lon_min -= pad
            self.view_lon_max += pad

        phi0 = float(np.nanmean(lats))
        try:
            self._cos_phi0 = float(np.cos(np.deg2rad(phi0)))
            if not np.isfinite(self._cos_phi0) or self._cos_phi0 <= 1e-6:
                self._cos_phi0 = 1.0
        except Exception:
            self._cos_phi0 = 1.0

        self._x_range = max(
            (self.view_lon_max - self.view_lon_min) * self._cos_phi0, 1e-6
        )
        self._y_range = max(self.view_lat_max - self.view_lat_min, 1e-6)

    @property
    def is_valid(self) -> bool:
        return (
            self.view_lat_min is not None
            and self.view_lat_max is not None
            and self.view_lon_min is not None
            and self.view_lon_max is not None
        )

    # ------------------------------------------------------------------
    # Koordinaten-Transformation
    # ------------------------------------------------------------------

    def scale_coordinates(
        self, lat: float, lon: float, width: int, height: int
    ) -> Tuple[float, float]:
        """(lat, lon) → (x_pixel, y_pixel); numpy arrays map elementwise."""
        if not self.is_valid:
            return 0.0, 0.0
        x = ((lon - self.view_lon_min) * self._cos_phi0) / self._x_range * width
        y = (self.view_lat_max - lat) / self._y_range * height
        if np.ndim(x):
            return x, y
        return float(x), float(y)

    def map_pixels_to_geo(
        self, x: float, y: float, width: int, height: int
    ) -> Optional[Tuple[float, float]]:
        """(x_pixel, y_pixel) → (lat, lon) oder None."""
        if (
            not self.is_valid
            or self._x_range is None
            or self._y_range is None
            or width <= 0
            or height <= 0
        ):
            return None
        try:
            lon = (x / float(width)) * (
                self._x_range / max(self._cos_phi0, 1e-12)
            ) + self.view_lon_min
            lat = self.view_lat_max - (y / float(height)) * self._y_range
        except Exception:
            return None
        if not (math.isfinite(lat) and math.isfinite(lon)):
            return None
        return float(lat), float(lon)

    # ------------------------------------------------------------------
    # Nächster Punkt / Strecken-Prozent
    # ------------------------------------------------------------------

    def find_nearest_course_index(
        self,
        latitude: float,
        longitude: float,
        course_lat_array: np.ndarray,
        course_lon_array: np.ndarray,
    ) -> Optional[int]:
        """Gibt den Index des nächsten Kurspunkts zurück (Haversine)."""
        if course_lat_array is None or course_lon_array is None:
            return None
        lat_val = safe_float(latitude)
        lon_val = safe_float(longitude)
        if lat_val is None or lon_val is None:
            return None
        if course_lat_array.size == 0 or course_lon_array.size == 0:
            return None
        try:
            lat1 = math.radians(lat_val)
            lon1 = math.radians(lon_val)
            lat2 = np.deg2rad(course_lat_array)
            lon2 = np.deg2rad(course_lon_array)
            dlat = lat2 - lat1
            dlon = lon2 - lon1
            a = (
                np.sin(dlat / 2.0) ** 2
                + np.cos(lat1) * np.cos(lat2) * np.sin(dlon / 2.0) ** 2
            )
            np.clip(a, 0.0, 1.0, out=a)
            c = 2.0 * np.arctan2(np.sqrt(a), np.sqrt(1.0 - a))
            return int(np.nanargmin(c))
        except Exception:
            return None

    # ------------------------------------------------------------------
    # Distanz-Berechnungen
    # ------------------------------------------------------------------

    @staticmethod
    def calculate_distance_meters(
        lat1: float, lon1: float, lat2: float, lon2: float
    ) -> float:
        """Haversine-Distanz in Metern."""
        r = 6_371_000.0
        phi1 = math.radians(lat1)
        phi2 = math.radians(lat2)
        d_phi = math.radians(lat2 - lat1)
        d_lambda = math.radians(lon2 - lon1)
        a = (
            math.sin(d_phi / 2) ** 2
            + math.cos(phi1) * math.cos(phi2) * math.sin(d_lambda / 2) ** 2
        )
        c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a))
        return r * c

    def compute_cumulative_distance(
        self,
        latitudes: np.ndarray,
        longitudes: np.ndarray,
    ) -> np.ndarray:
        """Kumulierte Haversine-Distanz entlang eines Lat/Lon-Arrays."""
        count = min(latitudes.size, longitudes.size)
        distances = np.zeros(count, dtype=float)
        if count <= 1:
            return distances

        total = 0.0
        prev_lat = float(latitudes[0])
        prev_lon = float(longitudes[0])

        for idx in range(1, count):
            lat_val = float(latitudes[idx])
            lon_val = float(longitudes[idx])
            if not (
                math.isfinite(lat_val)
                and math.isfinite(lon_val)
                and math.isfinite(prev_lat)
                and math.isfinite(prev_lon)
            ):
                distances[idx] = total
                prev_lat, prev_lon = lat_val, lon_val
                continue

            segment = self.calculate_distance_meters(
                prev_lat, prev_lon, lat_val, lon_val
            )
            if math.isfinite(segment) and segment >= 0:
                total += segment
            distances[idx] = total
            prev_lat, prev_lon = lat_val, lon_val

        return distances


# ------------------------------------------------------------------
# Standalone helpers
# ------------------------------------------------------------------

def safe_float(value) -> Optional[float]:
    """Robuste float-Konvertierung mit NaN/None-Schutz."""
    if value is None:
        return None
    try:
        val = float(value)
    except (TypeError, ValueError):
        return None
    if not math.isfinite(val):
        return None
    return val


def get_track_percent(index: int, total_points: int) -> Optional[float]:
    """Index → Streckenprozent (0–100%)."""
    if total_points <= 0:
        return None
    total = total_points - 1
    if total <= 0:
        return 0.0
    idx = max(0, min(total, int(index)))
    return (idx / total) * 100.0
