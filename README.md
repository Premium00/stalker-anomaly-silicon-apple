# S.T.A.L.K.E.R. Anomaly for Mac

> Built on [Reidond/stalker-anomaly-arm64](https://github.com/Reidond/stalker-anomaly-arm64)
> This project includes that port's source, adds a small set of patches on top, and wraps it in a
> launcher with a tested modpack.

**S.T.A.L.K.E.R. Anomaly for Mac**, released as **stalker-anomaly-silicon-apple**.
Website: https://stalker-anomaly-silicon-apple.ilikedoingstuff.com

Anomaly 1.5.3 running natively on Apple Silicon Macs: arm64 and Metal, with no Wine, CrossOver or
Rosetta. One download gets you a launcher with the engine inside. The launcher fetches the game
from ModDB, and can then install a modpack tested on the Mac, with Mac fixes applied on top.

## Download

| | |
|---|---|
| **[Download the launcher](https://github.com/Premium00/stalker-anomaly-silicon-apple/releases/latest/download/stalker-anomaly-silicon-apple.dmg)** | `stalker-anomaly-silicon-apple.dmg`: the launcher with the engine inside. This is what most people want. |
| [Download the engine only](https://github.com/Premium00/stalker-anomaly-silicon-apple/releases/latest/download/anomaly-engine-arm64.zip) | `anomaly-engine-arm64.zip`: for people who manage the game and mods themselves. |

Older versions: [Releases](https://github.com/Premium00/stalker-anomaly-silicon-apple/releases).

## Install

1. Open the `.dmg` and drag **stalker-anomaly-silicon-apple** into Applications.
2. The app is not signed with an Apple Developer ID, so macOS blocks it on the first start. Run once
   in Terminal:
   ```
   xattr -dr com.apple.quarantine "/Applications/stalker-anomaly-silicon-apple.app"
   ```
   Without Terminal: open the app once, then go to System Settings › Privacy & Security and click
   **Open Anyway**.
3. Start stalker-anomaly-silicon-apple and follow the two steps:
   - **Stalker Anomaly**: press **Download Anomaly** to get Anomaly 1.5.3 from ModDB (about 9.7 GB), or point the launcher to an
     Anomaly 1.5.3 folder or archive you already have. Every archive is checked.
   - **Modpack** (optional): installs the mods below. Each one downloads from its author's page.
4. Press **PLAY**. The **FPS counter** switch beside it shows Apple's Metal performance HUD in the game.

Downloads can be paused, resumed and cancelled, and show how long they have left. Everything (game,
mods, saves) goes to `~/Library/Application Support/stalker-anomaly-silicon-apple` unless you pick
another folder under **Install folder**, for example on an external SSD. **Move** takes an existing
install along.

### Updates

The launcher checks for a new version when it starts. When one is out, press **Update**: it downloads
the new launcher and engine, swaps them in and restarts. Your game, mods, saves and settings stay as they
are. If the app sits in a folder it cannot write to, it opens the release page instead.

Requirements: a Mac with Apple Silicon (M1 or newer), macOS 14 or newer, about 50 GB of free space
for the game, the modpack and the downloads while they install.

## The modpack

26 mods, in load order (lowest priority first). In the launcher you can switch mods off;
mods that need another mod are switched off with it, and come back with it.

| Group | Mod | Author |
|---|---|---|
| Core | [Anomaly Mod Configuration Menu](https://github.com/RAX-Anomaly/Anomaly-Mod-Configuration-Menu) | RAX |
| Core | [Demonized script dependencies](https://github.com/themrdemonized/anomaly-demonized-scripts) | TheMrDemonized |
| Core | [Ledge Grabbing script libraries](https://github.com/themrdemonized/Ledge-Grabbing-Mantling) | TheMrDemonized |
| Audio | [Soundscape Overhaul](https://www.moddb.com/mods/stalker-anomaly/addons/soundscape-overhaul-2) | Solarint |
| Graphics | [Beef's Shader Based NVGs](https://www.moddb.com/mods/stalker-anomaly/addons/beefs-shader-based-nvgs-v10) | theRealBeef |
| Graphics | [Screen Space Shaders](https://www.moddb.com/mods/stalker-anomaly/addons/screen-space-shaders) | Ascii1457 |
| Weapons | [Boomsticks and Sharpsticks](https://www.moddb.com/mods/stalker-anomaly/addons/boomsticks-and-sharpsticks) | Mich_Cartman |
| Weapons | [MSBS Grot](https://www.moddb.com/mods/stalker-anomaly/addons/msbs-grot) | bert |
| Weapons | [Pretty Reanimated Pistols](https://www.moddb.com/mods/stalker-anomaly/addons/pretty-reanimated-pistols) | FIREBREATH1001 |
| Weapons | [Pretty Pistols Pack](https://www.moddb.com/mods/stalker-anomaly/addons/pretty-pistols-pack) | Strogglet15 |
| Weapons | [BaS Pistols Reanimation Pack](https://www.moddb.com/mods/stalker-anomaly/addons/bas-pistols-reanimation-pack) | frostychun |
| Weapons | [AK Family Reanimation](https://www.moddb.com/mods/stalker-anomaly/addons/ak-reanimation-moddb-release) | NickolasNikova |
| Weapons | Mossberg 590A1 | SoulCrystal |
| Animations | [Camera Reanimation Project - I.N.E.R.T.I.A.](https://www.moddb.com/mods/stalker-anomaly/addons/camera-reanimation-project-inertia) | IENCE |
| Animations | [Weapon Cover Tilt](https://www.moddb.com/mods/stalker-anomaly/addons/weapon-cover-tilt-inertia) | TheMrDemonized |
| Animations | [Weapon Sway](https://www.moddb.com/mods/stalker-anomaly/addons/weapon-sway) | bvcx |
| Animations | [Fluid Aim](https://www.moddb.com/mods/stalker-anomaly/addons/fluid-aim-for-anomaly-151) | Skieppy |
| Animations | [Ledge Grabbing / Mantling](https://www.moddb.com/mods/stalker-anomaly/addons/modded-exes-ledge-grabbing-mantling) | TheMrDemonized |
| Animations | [Procedural Movement Animations](https://www.moddb.com/mods/stalker-anomaly/addons/procedural-movement-animations) | party_50 |
| UI | [Crook's Faction Identification UI](https://www.moddb.com/mods/stalker-anomaly/addons/crooks-faction-identification-ui) | Grokitach |
| UI | [Inventory Antifreeze](https://www.moddb.com/mods/stalker-anomaly/addons/inventory-antifreeze) | TheMrDemonized |
| UI | [Item Sources In Details](https://www.moddb.com/mods/stalker-anomaly/addons/item-sources-in-details) | SaloEater |
| UI | [iTheon's PDA Taskboard](https://www.moddb.com/mods/stalker-anomaly/addons/itheons-pda-taskboard) | iTheon |
| Gameplay | [Nitpicker's Modpack](https://www.moddb.com/mods/stalker-anomaly/addons/nitpickermodpack) | Ishmaeel |
| Gameplay | [Grok's Craft and Repair Overhaul](https://www.moddb.com/mods/stalker-anomaly/addons/groks-craft-and-repair-overhaul) | Grokitach |
| Core | Base pack | stalker-anomaly-silicon-apple |

On top of these the launcher installs the **Mac fixes** (`modpack/fixes`): patched shaders that hang or
render wrong on Metal, a nil guard in a mod script, a texture re-encoded so the Metal loader reads it,
and a vision config fix. Patched files go into their own mod, last in the load order, so the authors'
files stay untouched.

**Base pack** is one archive with the rest of the reference setup: extra weapon textures and sounds
from bundled packs, and the file versions that win in the reference load order.

**Recommended settings**: a switch in the launcher, on by default. The modpack's first install sets
the tested graphics and MCM options, fitted to your screen: its full resolution, with the 3D scene
kept near 1080p and scaled up by MetalFX on a Retina or 4K screen. After that your own changes stay;
switch it off and on again to get the recommended settings back. Key bindings stay yours.

Details: [docs/MODPACK.md](docs/MODPACK.md).

## Where things are

Everything the launcher writes lives in `~/Library/Application Support/stalker-anomaly-silicon-apple/`: the game files,
the mods, saves, settings and logs. Deleting that folder removes it all.

## Build from source

```
git clone https://github.com/Premium00/stalker-anomaly-silicon-apple.git
cd stalker-anomaly-silicon-apple
scripts/release.sh --version <version> --game-dir <your Anomaly 1.5.3 folder>
```

The build script fetches the engine's libraries itself. Needs Xcode, CMake 3.28+, Ninja and 7-Zip
(`brew install cmake ninja sevenzip`). Details:
[docs/BUILDING.md](docs/BUILDING.md).

## Repository layout

```
engine/            engine source: Reidond/stalker-anomaly-arm64 at a tested commit, with our patches
patches/engine/    our engine patches, each as a diff against that commit
launcher/          the launcher (SwiftUI, Swift package)
modpack/           manifest.json (mods, downloads, load order) and fixes/ (Mac fixes, settings)
scripts/           build, package and release scripts
docs/              how it is built and how the modpack works
licenses/          third-party licences shipped with the app
```

## Credits

- [Reidond](https://github.com/Reidond/stalker-anomaly-arm64): the native arm64 and Metal port of the engine.
- The Anomaly team and the Monolith / Modded Exes engine authors; GSC Game World for X-Ray and S.T.A.L.K.E.R.
- Every mod author listed above. Mods are downloaded from their pages.
- [7-Zip](https://www.7-zip.org) by Igor Pavlov, shipped inside the app to unpack archives.

This is a fan project, not affiliated with GSC Game World or the Anomaly team.

## Licences

- Launcher, scripts and modpack definition: MIT ([LICENSE](LICENSE)).
- Engine and engine patches: X-Ray Engine licence ([licenses/X-Ray-Engine-License.txt](licenses/X-Ray-Engine-License.txt)), non-commercial.
- Anomaly and the mods: their authors' terms.
