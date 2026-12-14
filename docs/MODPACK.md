# The modpack

The launcher reads `modpack/manifest.json` from this repository's `main` branch at each start (and
falls back to the copy inside the app). Changing the modpack is a commit to that file; players get
it the next time they open the launcher, which then offers **Update modpack**.

## manifest.json

```jsonc
{
  "schema": 1,
  "modpack": { "name": "stalker-anomaly-silicon-apple", "version": "0.1.3" },   // bump on every change
  "game": {
    "name": "Anomaly 1.5.3",
    "download": { "url": "https://www.moddb.com/downloads/start/277404", "page": "...",
                  "file": "Anomaly-1.5.3-Full.2.7z", "size": 9742156148, "md5": "..." }
  },
  "mods": [                                   // load order: lowest priority first
    {
      "id": "screen-space-shaders",           // folder name under Mods/
      "name": "Screen Space Shaders",
      "author": "Ascii1457",
      "version": "23.5",
      "group": "Graphics",                    // heading in the launcher's list
      "description": "...",                   // optional, shown when the mod is off
      "download": {
        "url": "https://www.moddb.com/addons/start/<id>",   // ModDB start link, GitHub archive or release asset
        "page": "https://www.moddb.com/mods/stalker-anomaly/addons/<slug>",
        "file": "ScreenSpaceShaders_Update23_5.zip",
        "size": 123, "md5": "...", "sha256": "..."          // checked after download
      },
      "install": ["00 - MAIN FILE", "01 - AO"],  // archive folders, in order; later ones win
      "exclude": ["scripts/ssfx_weapons_dof.script"],      // optional: files left out
      "requires": ["mcm"],                    // optional: mods it needs
      "optional": true,                       // optional: shown as optional
      "defaultOff": true                      // optional: not ticked for new players
    }
  ],
  "fixes": { "id": "zz-silicon-apple-fixes", "name": "...", "path": "modpack/fixes", "files": ["..."] }
}
```

- `install`: each entry is an archive folder that holds `gamedata/` (or is the content of
  `gamedata`). `""` means: the archive root, or the single folder in it that holds `gamedata/`.
- `.7z` and `.zip` are unpacked with 7-Zip, `.rar` with macOS's `bsdtar`.
- A download whose size or hash does not match is not installed: the author has changed the file.
  Check the new version in game, then update the entry.
- Archives a player already has in `~/Downloads` with the right hash are used instead of a download.

## Fixes

`modpack/fixes/` becomes the last mod, `zz-silicon-apple-fixes`. Every file it uses must be listed in
`fixes.files` (the launcher downloads them one by one from GitHub).

- `gamedata/...`: whole files of our own.
- `fixes.json`:
  - `patches`: `{ "mod", "file", "diff" }`. The file is taken from that mod's installed copy,
    patched with the unified diff in `patches/`, and written into the fixes mod. The original mod
    folder is never changed.
  - `convert`: `{ "mod", "file", "to": "dds" }`. Re-encodes a texture the Metal loader cannot read
    (a PNG with a `.dds` name).
- `settings/user.ltx`, `settings/axr_options.ltx`: the recommended engine, graphics and MCM settings.
  The modpack's first install applies them (marked by `appdata/.recommended-settings`), and so does
  switching **Recommended settings** on again; the player's own changes in between stay. Key bindings
  (`bind*`) are kept. `vid_mode` becomes the main screen's pixels and `r__render_scale` keeps the 3D
  scene near 1920x1200 (`ScreenFit` in `Settings.swift`).

## Base pack

The reference setup has files that come from no listed archive (bundled packs) or
whose winning version differs from what the load order gives. They ship as one archive, attached
to the release tagged `base-1`, and installed as the mod `silicon-apple-base` near the end of the
order. To rebuild it after a modpack change, see `scripts/make-base-archive.py` (its header lists
the steps), upload it as a new `base-N` release, and update the entry's URL, size and hashes.

## Adding a mod

1. Find the archive's ModDB start link (`https://www.moddb.com/addons/start/<id>`) and page.
   `SiliconApple --probe <page>` prints the file name, size and MD5.
2. Look inside the archive (`7zz l`) and pick the folders to install, in the order the mod's
   instructions give.
3. Add the entry at the right place in the load order, bump `modpack.version`.
4. Test: `SILICONAPPLE_ROOT=/tmp/mz SILICONAPPLE_MANIFEST=modpack/manifest.json SiliconApple --install <id>`,
   then play.
