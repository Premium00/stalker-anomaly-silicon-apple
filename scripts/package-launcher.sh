#!/bin/bash
# Builds "stalker-anomaly-silicon-apple.app" and a .dmg from the launcher, an engine build and 7-Zip.
#
#   scripts/package-launcher.sh --engine <path to anomaly.app> [--sevenzip <path to 7zz>] [--version 0.1.0]
#
# The engine comes from scripts/build-engine.sh. 7zz: Homebrew's sevenzip (brew install sevenzip).
# Output: dist/stalker-anomaly-silicon-apple.app and dist/stalker-anomaly-silicon-apple.dmg.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
engine=""
sevenzip="$(command -v 7zz || true)"
version="0.1.0"
while [ $# -gt 0 ]; do
  case "$1" in
    --engine) engine="$2"; shift 2 ;;
    --sevenzip) sevenzip="$2"; shift 2 ;;
    --version) version="$2"; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
[ -d "$engine" ] || { echo "--engine <anomaly.app> is required" >&2; exit 2; }
[ -x "$sevenzip" ] || { echo "7zz not found; pass --sevenzip" >&2; exit 2; }

# A release must not carry folders of the build machine (user name).
leak_check() {
  local hits
  hits=$(find "$1" -type f -exec strings -a {} \; 2>/dev/null | grep -c "$HOME/" || true)
  if [ "$hits" != "0" ]; then
    echo "error: $hits strings in $1 name $HOME. Rebuild the engine with scripts/build-engine.sh --clean." >&2
    exit 1
  fi
}

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
dist="$repo/dist"
app="$dist/stalker-anomaly-silicon-apple.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

echo "== launcher"
cp "$repo/modpack/manifest.json" "$repo/launcher/Sources/SiliconApple/Resources/manifest.json"
(cd "$repo/launcher" && swift build -c release --arch arm64)
bin="$(cd "$repo/launcher" && swift build -c release --arch arm64 --show-bin-path)"
cp "$bin/SiliconApple" "$app/Contents/MacOS/SiliconApple"
cp "$repo/launcher/Sources/SiliconApple/Resources/anomaly-153-files.json" "$app/Contents/Resources/"
cp "$repo/launcher/Sources/SiliconApple/Resources/logo.svg" "$app/Contents/Resources/"

echo "== resources"
cp "$repo/modpack/manifest.json" "$app/Contents/Resources/manifest.json"
cp -R "$repo/modpack/fixes" "$app/Contents/Resources/fixes"
cp "$sevenzip" "$app/Contents/Resources/7zz"
chmod 755 "$app/Contents/Resources/7zz"  # Homebrew ships it 0555; read-only blocks xattr -dr for users
mkdir -p "$app/Contents/Resources/licenses"
cp "$repo/licenses/"* "$app/Contents/Resources/licenses/" 2>/dev/null || true
# Our own icon, drawn by the launcher itself (IconView).
iconset="$dist/.AppIcon.iconset"
rm -rf "$iconset"; mkdir -p "$iconset"
"$bin/SiliconApple" --render-icon "$iconset/icon_512x512@2x.png"
for s in 16 32 128 256 512; do
  sips -z $s $s "$iconset/icon_512x512@2x.png" --out "$iconset/icon_${s}x${s}.png" >/dev/null
  d=$((s * 2)); [ $d -le 1024 ] && sips -z $d $d "$iconset/icon_512x512@2x.png" --out "$iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$app/Contents/Resources/AppIcon.icns"
rm -rf "$iconset"

echo "== engine"
ditto "$engine" "$app/Contents/Resources/anomaly.app"

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>stalker-anomaly-silicon-apple</string>
  <key>CFBundleDisplayName</key><string>stalker-anomaly-silicon-apple</string>
  <key>CFBundleIdentifier</key><string>app.siliconapple.launcher</string>
  <key>CFBundleExecutable</key><string>SiliconApple</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$version</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.games</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

strip -S "$app/Contents/Resources/anomaly.app/Contents/MacOS/anomaly" "$app/Contents/MacOS/SiliconApple"
leak_check "$app"

echo "== sign (ad hoc)"
# Inside out: the engine, 7-Zip, then the launcher bundle.
codesign --force --deep --sign - "$app/Contents/Resources/anomaly.app"
codesign --force --sign - "$app/Contents/Resources/7zz"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"

echo "== dmg"
dmg="$dist/stalker-anomaly-silicon-apple.dmg"
stage="$dist/.dmg"
rm -rf "$stage" "$dmg"
mkdir -p "$stage"
ditto "$app" "$stage/stalker-anomaly-silicon-apple.app"
ln -s /Applications "$stage/Applications"
hdiutil create -volname "stalker-anomaly-silicon-apple" -srcfolder "$stage" -fs APFS -format ULFO -ov "$dmg" >/dev/null
rm -rf "$stage"
(cd "$(dirname "$dmg")" && shasum -a 256 "$(basename "$dmg")") | tee "$dmg.sha256"
du -sh "$app" "$dmg"
