# Third-party notices

TraceOverlay's own source code and its own icons and symbols (`assets/icons/`, except `tabler/`) are MIT licensed (see `LICENSE`).
`assets/icons/symbols.json` lists every shipped symbol with its source and license.
The installers also contain third-party software under its own licenses.

| Component | Used for | License | Source |
|---|---|---|---|
| FFmpeg (static binary from imageio-ffmpeg, built with x264 and x265) | video export, run as a separate program | GPL | see [FFmpeg](#ffmpeg) |
| libmpv and its FFmpeg libraries (via media_kit; on Linux the distribution's build) | video playback | LGPL or GPL, depending on the platform build | https://github.com/mpv-player/mpv, https://github.com/media-kit/media-kit |
| asammdf | reading MF4 files | LGPL-3.0-or-later | https://github.com/danielhrisca/asammdf |
| NumPy, pandas | signal processing | BSD | https://numpy.org, https://pandas.pydata.org |
| OpenCV (opencv-python) | video probing | Apache-2.0, with bundled third-party libraries | https://github.com/opencv/opencv-python |
| media_kit | video playback bindings | MIT | https://github.com/media-kit/media-kit |
| Flutter and Dart packages | user interface | BSD-3-Clause and others | https://flutter.dev |
| Tabler Icons 3.56.0 (24 symbols in `assets/icons/tabler/`, recoloured and rasterised) | overlay symbol library | MIT, © 2020-2026 Paweł Kuna; text in `assets/icons/tabler/LICENSE` | https://tabler.io/icons |
| PyInstaller bootloader | packaging the backend | GPL-2.0-or-later with bootloader exception | https://pyinstaller.org |
| GTK and other system libraries (Linux AppImage) | desktop integration | mostly LGPL | the Ubuntu 22.04 source packages |

The GPL-3.0 and LGPL-3.0 texts are in `licenses/`. Installers carry these files
and the license files of the bundled Python packages in `bridge/licenses/`.

## FFmpeg

TraceOverlay starts FFmpeg as a separate, unmodified program. This is the
FFmpeg in the installers of TraceOverlay 1.0.0 to 1.1.1 and of the next
release. Installers after 1.1.1 also contain `bridge/licenses/FFMPEG-SOURCE.txt`
with the version, source and full configuration.

| Installer | Version | Source | Build |
|---|---|---|---|
| macOS arm64 | 9.0 | https://ffmpeg.org/releases/ffmpeg-9.0.tar.xz | https://www.osxexperts.net/ |
| Windows x64 | 9.0.2 | https://ffmpeg.org/releases/ffmpeg-9.0.2.tar.xz | https://github.com/GyanD/codexffmpeg/releases/tag/9.0.2 |
| Linux x86_64, arm64 | 9.0.2-17-g2a571b6068 | https://github.com/FFmpeg/FFmpeg/archive/2a571b606854520cf89804d8030c8b328e621689.tar.gz | https://github.com/BtbN/FFmpeg-Builds/tree/6c9aec5fc9a72ec3abedd1fa84db141fa18cf52b |

Source of a GPL or LGPL component that you cannot find through these links:
open an issue in this repository.
