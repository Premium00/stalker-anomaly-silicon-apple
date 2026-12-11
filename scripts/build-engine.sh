#!/bin/bash
# Builds the native engine (anomaly.app) from the upstream port in engine/ plus our patches.
#
#   scripts/build-engine.sh [--clean] [--game-dir <Anomaly 1.5.3 folder>]
#
#   --clean      drop the previous build tree first
#   --game-dir   an Anomaly install with AnomalyLauncher.exe: the app then gets the Anomaly logo as its
#                icon (otherwise the port's fallback icon). Use it for releases.
#
# Needs macOS on Apple Silicon, Xcode, CMake 3.28+ and Ninja. Output:
#   engine/build/macos-arm64-release/src/Platform/App/anomaly.app
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
engine="$repo/engine"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

echo "== sources"
git -C "$repo" submodule update --init engine
git -C "$engine" submodule update --init --depth 1 \
  external/SDL external/openal-soft external/LuaJIT external/ogg external/vorbis external/theora \
  external/SPIRV-Cross external/vkd3d external/sse2neon external/libarchive external/xz

echo "== patches"
for p in "$repo"/patches/engine/*.patch; do
  if git -C "$engine" apply --reverse --check "$p" 2>/dev/null; then
    echo "already applied: $(basename "$p")"
  else
    git -C "$engine" apply "$p"
    echo "applied: $(basename "$p")"
  fi
done

clean=0
game_dir=""
while [ $# -gt 0 ]; do
  case "$1" in
    --clean) clean=1; shift ;;
    --game-dir) game_dir="$2"; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
[ $clean -eq 1 ] && rm -rf "$engine/build/macos-arm64-release"
icon_args=()
if [ -n "$game_dir" ]; then
  [ -f "$game_dir/AnomalyLauncher.exe" ] || { echo "no AnomalyLauncher.exe in $game_dir" >&2; exit 2; }
  icon_args=(-DANOMALY_GAME_DIR="$game_dir")
fi

echo "== build"
cd "$engine"
# Source paths are written relative to engine/, so no folder of the build machine ends up in the binary.
prefix_map="-ffile-prefix-map=$engine/=./ -ffile-prefix-map=$repo/=./ -ffile-prefix-map=$HOME/=~/"
cmake --preset macos-arm64-release -DANOMALY_BUILD_ALL_MODULES=ON -DCMAKE_C_FLAGS="$prefix_map" -DCMAKE_CXX_FLAGS="$prefix_map" \
  -DCMAKE_OBJC_FLAGS="$prefix_map" -DCMAKE_OBJCXX_FLAGS="$prefix_map" ${icon_args[@]+"${icon_args[@]}"}
cmake --build --preset macos-arm64-release --target anomaly
echo "engine: $engine/build/macos-arm64-release/src/Platform/App/anomaly.app"
