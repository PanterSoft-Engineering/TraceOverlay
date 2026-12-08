# Third-party notices

TraceOverlay's own source code and its own icons and symbols (`assets/icons/`, except `tabler/`) are MIT licensed (see `LICENSE`).
`assets/icons/symbols.json` lists every shipped symbol with its source and license.
The installers also contain third-party software under its own licenses.

| Component | Used for | License | Source |
|---|---|---|---|
| FFmpeg (static binary from imageio-ffmpeg, built with x264 and x265) | video export, run as a separate program | GPL | https://ffmpeg.org, https://github.com/imageio/imageio-binaries |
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

The corresponding source of any GPL or LGPL component in a release is
available on request: open an issue in this repository.
