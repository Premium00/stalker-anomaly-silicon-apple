#!/bin/bash
# Everything for a GitHub release, into dist/:
#   stalker-anomaly-silicon-apple.dmg   the launcher with the engine inside
#   anomaly-engine-arm64.zip            the engine alone
# The names carry no version (the release tag does), so .../releases/latest/download/<name> always
# points at the newest release.
#
#   scripts/release.sh --version 0.1.0 --game-dir <Anomaly 1.5.3 folder> [--skip-engine-build]
#
# --game-dir gives the engine the Anomaly logo as its icon (see scripts/build-engine.sh).
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
version=""
build=1
game_args=()
while [ $# -gt 0 ]; do
  case "$1" in
    --version) version="$2"; shift 2 ;;
    --skip-engine-build) build=0; shift ;;
    --game-dir) game_args=(--game-dir "$2"); shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
[ -n "$version" ] || { echo "--version is required" >&2; exit 2; }

if [ $build -eq 1 ]; then "$repo/scripts/build-engine.sh" ${game_args[@]+"${game_args[@]}"}; fi
engine="$repo/engine/build/macos-arm64-release/src/Platform/App/anomaly.app"
"$repo/scripts/package-engine.sh" --engine "$engine" --version "$version"
"$repo/scripts/package-launcher.sh" --engine "$engine" --version "$version"
ls -lh "$repo/dist"
