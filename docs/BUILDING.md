# Building

Everything builds on a Mac with Apple Silicon.

| Tool | Install |
|---|---|
| Xcode (with its command line tools) | App Store |
| CMake 3.28+, Ninja | `brew install cmake ninja` |
| 7-Zip (`7zz`), shipped inside the app | `brew install sevenzip` |

## Engine

```
scripts/build-engine.sh --game-dir <Anomaly 1.5.3 folder>
```

`--game-dir` is optional: with an Anomaly install that has `AnomalyLauncher.exe`, the engine app gets the
Anomaly logo as its icon (the launcher has its own icon). Without it the port's fallback icon is used.

1. Checks out the third-party libraries the engine needs (submodules under `engine/external/`).
   `engine/` itself is the upstream port's source (Reidond/stalker-anomaly-arm64 at commit 316e17fa)
   with our patches already applied.
2. Configures and builds the `macos-arm64-release` preset (RelWithDebInfo). The first build takes
   about 25 minutes and needs about 6 GB.

Result: `engine/build/macos-arm64-release/src/Platform/App/anomaly.app`.

### Our engine patches

They are in `engine/` already; `patches/engine/` keeps each one as a diff against the upstream commit.

| Patch | Why |
|---|---|
| 0001 tolerate missing motion files and foreign Lua bytecode in saves | Mod models name `.omf` files that are not there; saves made on Windows carry LuaJIT 2.0 bytecode. Both were fatal. |
| 0002 start with R4 renderer flags before user.ltx names a renderer | A first start without `user.ltx` crashed in the Screen Space Shaders volumetric pass. |
| 0003 treat zero size and mip count in D3DX11 load info as file defaults | The bump-map fallback texture was created 0x0 (crash entering some levels). |
| 0004 read occlusion query results without stalling on the GPU | Busy-waiting cost up to 17% of the frame on Metal. |
| 0005 keep an own copy of script wallmark section names | Crash when Lua freed the string. |
| 0006 forget a stalker's best weapon once it leaves the inventory | Crash on a destroyed weapon. |
| 0007 convert when copying between RGBA8 and BGRA8 textures | Red and blue were swapped on the PDA and scopes. |
| 0008 keep visible lights through two failed occlusion tests | Lamps and campfires blinked. |
| 0009 start with r2_exp_donttest_shad on | The setting the build is tested with; the launcher also sets it in user.ltx before every start. |

### Moving to a newer upstream commit

```
cd engine && git fetch && git checkout <commit> && cd ..
scripts/build-engine.sh --clean
```

If a patch no longer applies, fix it against the new code (or drop it if upstream fixed the same
thing), test in game, and commit the new `engine` pointer with the patches.

## Launcher

```
cd launcher && swift build -c release
```

For development, run the binary against a test folder and the local manifest:

```
SILICONAPPLE_ROOT=/tmp/mz \
SILICONAPPLE_MANIFEST=$PWD/../modpack/manifest.json \
SILICONAPPLE_ENGINE=$PWD/../engine/build/macos-arm64-release/src/Platform/App/anomaly.app/Contents/MacOS/anomaly \
.build/release/SiliconApple
```

| Variable | Effect |
|---|---|
| `SILICONAPPLE_ROOT` | Folder for everything the launcher writes, instead of `~/Library/Application Support/stalker-anomaly-silicon-apple` |
| `SILICONAPPLE_MANIFEST` | A local `manifest.json` instead of the one on GitHub; the fixes come from the folder next to it |
| `SILICONAPPLE_ENGINE` | An engine binary instead of the one inside the app |
| `SILICONAPPLE_NO_USER_DOWNLOADS` | Do not reuse matching archives from `~/Downloads` |
| `SILICONAPPLE_VERSION` | Pretend to be this launcher version (to see the update banner) |
| `SILICONAPPLE_NO_UPDATE_CHECK` | Do not look for a newer release |

Command line modes, for testing without the window:

| Mode | What it does |
|---|---|
| `--adopt <Anomaly folder>` | Takes an existing Anomaly 1.5.3 folder as the game data (APFS clone, no extra space) |
| `--install all` or `--install id,id` | Installs the modpack or the named mods |
| `--play-test <script>` | Starts the modded game with an engine test script, quits after 7 minutes |
| `--fetch <dir> <url>...` | Downloads files, ModDB pages included |
| `--probe <page>...` | Prints a ModDB page's file name, size and MD5 as JSON |
| `--snapshot <png> [--expand]` | Renders the launcher window to a PNG |
| `--self-update` | Updates the app to the latest release, as the Update button does |
| `--transfer-test <dir> <url> [--finish]` | Downloads a file with a pause and a resume, then cancels it (or lets it finish) |
| `--extract-cancel-test <archive> <dir>` | Unpacks an archive and cancels after three seconds |
| `--move-test <folder>` | Moves the install there, as the Move button does |
| `--snapshot <png> --demo-transfer` | The window with a download in progress (for screenshots) |

## Release

```
scripts/release.sh --version 0.1.0 --game-dir <Anomaly 1.5.3 folder>
```

Builds the engine, then writes to `dist/`:

- `stalker-anomaly-silicon-apple.dmg`: the launcher with the engine, 7-Zip, the manifest and the fixes
  inside, signed ad hoc.
- `anomaly-engine-arm64.zip`: the engine alone.
- a `.sha256` file for each.

Upload both to a GitHub release tagged `v<version>`. The modpack definition itself is read from `main`,
so a modpack change needs no new release (see [MODPACK.md](MODPACK.md)).
