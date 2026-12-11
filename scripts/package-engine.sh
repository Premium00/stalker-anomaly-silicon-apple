#!/bin/bash
# Zips the engine alone (for people who manage the game and mods themselves).
#
#   scripts/package-engine.sh [--engine <anomaly.app>] [--version 0.1.0]
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
engine="$repo/engine/build/macos-arm64-release/src/Platform/App/anomaly.app"
version="0.1.0"
while [ $# -gt 0 ]; do
  case "$1" in
    --engine) engine="$2"; shift 2 ;;
    --version) version="$2"; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
[ -d "$engine" ] || { echo "no engine at $engine (run scripts/build-engine.sh)" >&2; exit 2; }

# A release must not carry folders of the build machine (user name).
leak_check() {
  local hits
  hits=$(find "$1" -type f -exec strings -a {} \; 2>/dev/null | grep -c "$HOME/" || true)
  if [ "$hits" != "0" ]; then
    echo "error: $hits strings in $1 name $HOME. Rebuild the engine with scripts/build-engine.sh --clean." >&2
    exit 1
  fi
}

dist="$repo/dist"
mkdir -p "$dist"
stage="$dist/.engine"
rm -rf "$stage"; mkdir -p "$stage"
ditto "$engine" "$stage/anomaly.app"
strip -S "$stage/anomaly.app/Contents/MacOS/anomaly"   # debug symbols name the build folders
leak_check "$stage/anomaly.app"
codesign --force --deep --sign - "$stage/anomaly.app"
cp "$repo/licenses/X-Ray-Engine-License.txt" "$stage/"
cat > "$stage/README.txt" <<TXT
Native S.T.A.L.K.E.R. Anomaly 1.5.3 engine for Apple Silicon (arm64, Metal).

Run it against an Anomaly 1.5.3 folder:
  ANOMALY_STATE_ROOT=<folder for saves and settings> anomaly.app/Contents/MacOS/anomaly --data-root <Anomaly folder>

Most people want the launcher instead (the .dmg), which downloads the game and the modpack.
TXT
zip="$dist/anomaly-engine-arm64.zip"
rm -f "$zip"
(cd "$stage" && ditto -c -k --sequesterRsrc --keepParent . "$zip")
rm -rf "$stage"
(cd "$(dirname "$zip")" && shasum -a 256 "$(basename "$zip")") | tee "$zip.sha256"
