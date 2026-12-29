# Changelog

## Unreleased

- Each installer names the exact source of the FFmpeg it contains (`bridge/licenses/FFMPEG-SOURCE.txt`), and the FFmpeg version is pinned.

## 1.1.1 - 2026-12-08

- Gauge style and clock mode are now stored in English ("Three-quarter", "Clock time (MF4)"). Files saved with 1.1.0 or earlier load unchanged; files saved now show those widgets with the default style or mode in 1.1.0 and earlier.

## 1.1.0 - 2026-12-08

- English is now the default UI language. German stays available, and further languages are one JSON file each in `app/assets/l10n/` (see README → Translations). Error messages from data processing are translated too. Configurations saved with earlier versions load unchanged.
- Symbol library for image fields: the app's own symbols plus 24 Tabler Icons (MIT), each listed with its license.
- Removed the unused drag symbol; image fields no longer offer SVG, which the overlay cannot draw.

## 1.0.1 - 2026-12-08

- macOS: the app is signed with a Developer ID and notarized by Apple, so it opens without a security warning.

## 1.0.0 - 2026-12-08

- Synchronized playback of video and MF4 signal data, with timestamp offset adjustment.
- Dashboard widgets: chart, bar, indicator, text, g-force, course and rotation.
- Video export with rendered overlays, hardware-accelerated where available, and screenshots.
- Widget layouts saved and loaded as `.cfg` projects.
- Installers for macOS (Apple Silicon), Windows (x64) and Linux (x86_64, arm64) with in-app updates.
- Fixed: the export reported its final progress step twice.
- Opening a `.cfg` or layout file that contains Python code asks before running it.
- In-app updates check each download against the release's `SHA256SUMS`.
- Fixed: a rotated video reported its size sideways with OpenCV 4.14.

## 0.0.1 - 2026-12-08

- First public release of TraceOverlay.
