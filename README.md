<p align="center">
  <img src="app/macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_256.png" width="120" alt="TraceOverlay icon">
</p>

<h1 align="center">TraceOverlay</h1>

<p align="center">
  Flutter desktop app + Python backend for overlaying MF4 signal data on synchronized video.
</p>

<p align="center">
  <a href="https://pantersoft.de/en/projects/traceoverlay/">Project page on pantersoft.de</a>
</p>

## Features

- 🎥 Synchronized video + MF4 playback
- 📊 Custom dashboard widgets (chart, bar, indicator, text, g-force, course, rotation)
- 🎨 Export video with rendered signal overlays, hardware-accelerated
- 🔄 Precise timestamp sync between video and data
- 🖼️ Symbol library for image widgets (own symbols and [Tabler Icons](https://tabler.io/icons), all MIT)
- 💾 Save/load widget layouts as `.cfg` projects. A project can hold Python processing code, which runs with your rights: on load the app asks before running it.

## Download

Installers are on the [Releases page](https://github.com/PanterSoft-Engineering/TraceOverlay/releases). They include Python and FFmpeg.

| System | File |
|---|---|
| macOS (Apple Silicon) | `TraceOverlay-macos-arm64.dmg` |
| Windows (x64) | `TraceOverlay-windows-x64-setup.exe` |
| Linux (x86_64 / arm64) | `TraceOverlay-linux-*.AppImage` |

The macOS build is signed and notarized by Apple. The Windows build is not signed with a certificate, so the system warns on first start:

- **Windows:** in the SmartScreen dialog, click More info → Run anyway.
- **Linux:** run `chmod +x TraceOverlay-*.AppImage` before starting it.

## Requirements

To build and run from source:

- Flutter (desktop)
- Python 3.12 (as CI and the release builds; 3.10 is the minimum)
- FFmpeg

## Install

```bash
make deps   # installs everything missing: venv, FFmpeg, desktop toolchain, Flutter SDK
make setup  # just the Python venv
```

On Windows, install GNU make first (`winget install GnuWin32.Make`); admin rights needed for VS/Developer Mode steps.

## Run

```bash
make run            # flutter run -d macos; spawns src/bridge.py from .venv
make run_release     # compiled, for realistic playback performance
```

No data at hand? `assets/sample/` holds a synthetic video and MF4 log.

**Workflow:** File → Load Video → Load MF4 Data → Sync Screen (align timestamps) → Widgets → Add Widget → File → Export Video with Overlay

## Translations

The app is written in English; every other language is one file, `app/assets/l10n/<code>.json`, mapping each English text to its translation:

```json
{ "_language": "Deutsch", "Load Video": "Video laden", "{n} signals": "{n} Signale" }
```

To add a language, copy `de.json` to `<code>.json` (e.g. `fr.json`), set `_language` and translate the values. Keep `{placeholders}` as they are. The app finds the file on the next build and offers it under Preferences → General. `make ui_test` and `make test` list any English text a catalog still lacks.

## Build releases

```bash
.venv/bin/pip install pyinstaller imageio-ffmpeg
.venv/bin/python ci/package.py 1.2.3     # -> dist/TraceOverlay-<os>-<arch>.<ext>
```

`ci/package.py` freezes `src/bridge.py`, builds the Flutter app, and wraps both in a DMG (macOS), Inno Setup installer (Windows) or AppImage (Linux). GitHub Actions runs this on `v*` tags and drafts a release.

## Project structure

```
TraceOverlay/
├── app/          Flutter desktop UI (screens, dialogs, overlay painters)
│   └── assets/l10n/       UI translations, one JSON file per language
├── src/          Python backend
│   ├── bridge.py          JSON-lines RPC the UI talks to
│   ├── widget_schemas.py  Overlay widget parameters
│   ├── legacy_labels.py   German labels of old configs (frozen)
│   ├── hardware_encoder.py  GPU encoder detection for the export
│   ├── widgets/           Course geometry, lap timing, field types
│   └── prepare_video.py   CLI: join clips with ffmpeg
├── assets/       Symbol library (icons/, symbols.json), synthetic sample data
├── scripts/      Dependency setup, icon and sample-data generators
├── tests/        Python tests (app/test/ has the Dart ones)
├── benchmark/    Bridge performance benchmark (make bench)
├── ci/           Release packaging
└── requirements.txt
```

## License

MIT, see [LICENSE](LICENSE). Installers bundle third-party software, including GPL and LGPL components: see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## Author

Nico Mattes. A [PanterSoft Engineering](https://github.com/PanterSoft-Engineering) project.

## Credits

asammdf · FFmpeg · media_kit
