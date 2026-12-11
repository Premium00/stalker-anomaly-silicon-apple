# How it fits together

## The app

```
stalker-anomaly-silicon-apple.app/
  Contents/MacOS/SiliconApple             the launcher (SwiftUI)
  Contents/Resources/anomaly.app       the engine: upstream port + patches/engine
  Contents/Resources/7zz               7-Zip, to unpack .7z and .zip
  Contents/Resources/manifest.json     fallback copy of the modpack definition
  Contents/Resources/fixes/            fallback copy of the Mac fixes and settings
  Contents/Resources/licenses/
```

## Updates

At start the launcher asks the GitHub API for the latest release (`releases/latest`, so `base-N`
releases made with `--latest=false` are never offered). When its tag is newer than the app's
`CFBundleShortVersionString`, it shows an update banner. **Update** downloads
`stalker-anomaly-silicon-apple.dmg`, checks it against the `.sha256` asset, copies the app out of the
image next to the running one, and a small shell script swaps the two after the launcher quits, then
opens the new version. There are no incremental patches: every update is the full latest release.

## The data folder

Everything is written to `~/Library/Application Support/stalker-anomaly-silicon-apple/`:

```
Anomaly/                 the game data (about 16 GB): db/, fsgame.ltx
state/                   ANOMALY_STATE_ROOT
  Application Support/Anomaly/appdata/   saves, user.ltx, axr_options.ltx, logs, screenshots
  Caches/Anomaly/        compiled shaders, script caches
  Mods/<id>/content/gamedata/            one folder per mod
  Mods/modlist.json      load order and on/off, the port's format
downloads/               archives while they download and get checked
installed-modpack.json   which archive each mod was installed from
logs/                    launcher and game logs
```

## Starting the game

```
ANOMALY_STATE_ROOT=<state> anomaly.app/Contents/MacOS/anomaly --data-root <Anomaly> --no-launcher [--mods-off]
```

The engine mounts the mods from `state/Mods` in `modlist.json` order; nothing is copied into the
game folder. For modded play the launcher writes `--graphics-profile none` into the engine's
`commandline.txt`, so the full PC options menu is available and the engine's Mac presets do not
override the player's settings. Vanilla play keeps the engine's Mac profile.

## ModDB downloads

ModDB sits behind Cloudflare, which refuses plain HTTP clients. The launcher loads the `start` page in
a hidden `WKWebView`, follows the mirror link, and WebKit hands over the file as a download. If
ModDB asks for a human check, the launcher shows the page. GitHub files use `URLSession`.

## Signing

There is no Apple Developer ID: the app is signed ad hoc, inside out (engine, 7-Zip, launcher).
Players remove the quarantine flag once (see the README).
