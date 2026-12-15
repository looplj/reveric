#!/usr/bin/env bash
set -euo pipefail
depth_root=$(cd "$(dirname "$0")/../.." && pwd)
if [[ "${1:-}" != --build-local ]]; then
  exec python3 "$depth_root/third/depth-native/sdk.py"
fi
depth_work="$depth_root/build/depth-native"
mkdir -p "$depth_work"
# Only headers and licenses come from NuGet. The runtime is built from source.
depth_archive="$depth_work/microsoft.ml.onnxruntime.1.31.0.nupkg"
depth_hash=7e35fdb4f5adb62f01e60798e2e5ed05108f5fbbe1cca03fbcc37903cf7c5e3b
if [ ! -f "$depth_archive" ]; then
  curl -fL --retry 2 --connect-timeout 30 --max-time 900 \
    https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime/1.31.0/microsoft.ml.onnxruntime.1.31.0.nupkg \
    -o "$depth_archive.part"
  printf '%s  %s\n' "$depth_hash" "$depth_archive.part" | shasum -a 256 -c -
  mv "$depth_archive.part" "$depth_archive"
fi
printf '%s  %s\n' "$depth_hash" "$depth_archive" | shasum -a 256 -c -
depth_dist="$depth_work/ort-reduced-1.31.0/dist"
mkdir -p "$depth_dist/include"
unzip -qjo "$depth_archive" 'build/native/include/*' -d "$depth_dist/include"
unzip -qo "$depth_archive" LICENSE ThirdPartyNotices.txt -d "$depth_dist"
bash "$depth_root/third/depth-native/build-reduced-macos.sh"
python3 "$depth_root/third/depth-native/package_reduced.py" "$depth_work"
