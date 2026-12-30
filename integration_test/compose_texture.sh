#!/bin/bash
# Run on an Apple Silicon Mac from the repository root. All media is synthetic.
set -euo pipefail
tmp=$(mktemp -d "${TMPDIR:-/tmp}/compose_texture.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
fw=.fvm/flutter_sdk/bin/cache/artifacts/engine/darwin-x64/FlutterMacOS.xcframework/macos-arm64_x86_64
xcrun swiftc -O -emit-library -F "$fw" -framework FlutterMacOS integration_test/compose_texture.swift -o "$tmp/TextureProbe.dylib"
for color in red blue; do
  # Animated content, a fixed color patch for the fade and a moving white marker
  # to catch stale/reordered frames independently of the transition progress.
  ffmpeg -hide_banner -loglevel error -f lavfi -i "testsrc2=s=3840x2160:r=24" \
    -f lavfi -i "color=white:s=120x240:r=24" \
    -filter_complex "[0]drawbox=x=1600:y=800:w=640:h=560:color=$color:t=fill,drawbox=x=0:y=0:w=iw:h=240:color=black:t=fill[bg];[bg][1]overlay=x='80*(n-1)':y=0" \
    -frames:v 48 -c:v libx264 -pix_fmt yuv420p -preset ultrafast -crf 14 -bf 0 "$tmp/$color.mp4"
done
timeout 420 fvm flutter test --no-pub -d macos -r expanded \
  --dart-define="COMPOSE_TEXTURE_PROBE=$tmp" integration_test/compose_texture_test.dart
