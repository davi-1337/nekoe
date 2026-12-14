#!/bin/bash
# Optional maintainer task. Requires the models, Luciana, Samantha and ffmpeg.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
command -v ffmpeg >/dev/null || { echo "Install ffmpeg to build the banner." >&2; exit 1; }
out=".build/gallery"
mkdir -p "$out"
swift_flags=(-swift-version 5 -target arm64-apple-macosx14.0 -parse-as-library)
inputs=()
for name in Sources/*.swift; do
  [[ "$name" == Sources/Nekoe.swift ]] || inputs+=("$name")
done
xcrun swiftc "${swift_flags[@]}" "${inputs[@]}" Tests/Render.swift -o "$out/screens"
"$out/screens" "$out/views"
cp "$out/views/"{example,example-en,home,home-en,listening,settings,setup}.png docs/
xcrun swiftc "${swift_flags[@]}" Sources/{PixelArt,Rooftop}.swift Scripts/Artwork.swift -o "$out/paint"
"$out/paint" "$out/frames" --frames
ffmpeg -v error -y -framerate 8 -i "$out/frames/%03d.png" \
  -filter_complex '[0:v]split[a][b];[a]palettegen=stats_mode=full:max_colors=256[p];[b][p]paletteuse=dither=none:diff_mode=rectangle' \
  -loop 0 docs/rooftop.gif
