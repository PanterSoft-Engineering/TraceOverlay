#!/usr/bin/env bash
# Rasterise the icon sources in assets/icons/src/ into what the app ships:
#   app_icon.svg       -> macOS AppIcon set + Windows .ico (release/profile builds)
#   app_icon_debug.svg -> macOS AppIcon-Debug set + Windows debug .ico (debug builds,
#                         so a locally-run debug build is visually distinct from CI's release)
#   <name>.svg         -> assets/icons/<name>.png (overlay images, at the SVG's own size)
#   tabler/<name>.svg  -> assets/icons/tabler/<name>.png (512 px, light strokes)
#   assets/icons/symbols.json: the symbol library index the app shows
# Needs cairosvg (`pip install cairosvg`) and ImageMagick (`magick`).
# The in-app UI icons are Dart paths in app/lib/app_icons.dart, not built here.
set -euo pipefail
cd "$(dirname "$0")/.."

# cairosvg loads libcairo via ctypes; Homebrew's lib dir isn't on its default path.
export DYLD_FALLBACK_LIBRARY_PATH="${DYLD_FALLBACK_LIBRARY_PATH:-/opt/homebrew/lib}"

src=assets/icons/src

build_variant() {
  local svgname=$1 dir=$2 ico=$3
  for s in 16 32 64 128 256 512 1024; do
    cairosvg "$src/$svgname.svg" --output-width "$s" --output-height "$s" -o "$dir/${svgname}_$s.png"
  done
  # Windows icons are full-bleed: crop away the macOS margin (824px body on 1024).
  magick "$dir/${svgname}_1024.png" -crop 824x824+100+100 +repage \
    -define icon:auto-resize=256,64,48,32,24,16 "app/windows/runner/resources/$ico"
}
build_variant app_icon app/macos/Runner/Assets.xcassets/AppIcon.appiconset app_icon.ico
build_variant app_icon_debug app/macos/Runner/Assets.xcassets/AppIcon-Debug.appiconset app_icon_debug.ico

for f in "$src"/*.svg; do
  name=$(basename "$f" .svg)
  [ "$name" = app_icon ] && continue
  [ "$name" = app_icon_debug ] && continue
  cairosvg "$f" -o "assets/icons/$name.png"
done

# Tabler Icons (MIT, assets/icons/src/tabler/LICENSE): outline strokes in
# currentColor, drawn light so they read on video.
mkdir -p assets/icons/tabler
cp "$src/tabler/LICENSE" assets/icons/tabler/LICENSE
for f in "$src"/tabler/*.svg; do
  sed 's/currentColor/#F2F3F5/' "$f" |
    cairosvg - --output-width 512 --output-height 512 -o "assets/icons/tabler/$(basename "$f" .svg).png"
done

python3 scripts/symbols_index.py
echo "icons built"
