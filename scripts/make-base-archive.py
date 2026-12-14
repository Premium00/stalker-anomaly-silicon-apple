#!/usr/bin/env python3
"""Builds the "Base pack" archive: every file of the reference setup that the listed mods
do not provide, or provide in another version.

  1. Install the modpack with the launcher, without the base (untick it), into a test root:
       SILICONAPPLE_ROOT=/tmp/mz SILICONAPPLE_MANIFEST=modpack/manifest.json SiliconApple --install all
  2. Compare it with the reference game's gamedata and pack the difference:
       scripts/make-base-archive.py --reference <Anomaly>/gamedata --mods /tmp/mz/state/Mods \
           --out dist/silicon-apple-base.7z
  3. Upload the archive to a release and put its size, md5 and sha256 into modpack/manifest.json.
"""
import argparse, filecmp, hashlib, json, os, subprocess, sys, tempfile

SKIP_SUFFIXES = ('.orig-mac', '.png-orig', '.disabled-mac', '.bak', '.z-paczki')
# The reference setup's Polish voices and translation: the pack plays in the game's own languages.
SKIP_PREFIXES = ('sounds/characters_voice/', 'configs/text/pol/', 'configs/localization.ltx')
SKIP_MODS = {'silicon-apple-base'}


def merged_mods(mods_root):
    """lower-case path under gamedata -> file, the last enabled mod in modlist.json winning."""
    order = json.load(open(os.path.join(mods_root, 'modlist.json')))['mods']
    files = {}
    for entry in order:
        if not entry.get('enabled') or entry['id'] in SKIP_MODS:
            continue
        base = os.path.join(mods_root, entry['id'], 'content', 'gamedata')
        for d, _, names in os.walk(base):
            for n in names:
                p = os.path.join(d, n)
                files[os.path.relpath(p, base).lower()] = p
    return files


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--reference', required=True, help='gamedata folder of the reference game')
    ap.add_argument('--mods', required=True, help='Mods folder of a launcher install without the base')
    ap.add_argument('--out', required=True, help='archive to write (.7z)')
    ap.add_argument('--sevenzip', default='7zz')
    a = ap.parse_args()

    ours = merged_mods(a.mods)
    wanted, size = [], 0
    for d, _, names in os.walk(a.reference):
        for n in names:
            p = os.path.join(d, n)
            rel = os.path.relpath(p, a.reference)
            low = rel.lower().replace(os.sep, '/')
            if low.endswith(SKIP_SUFFIXES) or '.bak-' in low or low.startswith(SKIP_PREFIXES):
                continue
            mine = ours.get(rel.lower())
            if mine is None or not filecmp.cmp(mine, p, shallow=False):
                wanted.append('gamedata/' + rel)
                size += os.path.getsize(p)
    print(f'{len(wanted)} files, {size >> 20} MB', file=sys.stderr)
    if not wanted:
        return

    out = os.path.abspath(a.out)
    if os.path.exists(out):
        os.remove(out)
    with tempfile.NamedTemporaryFile('w', suffix='.txt', delete=False) as lst:
        lst.write('\n'.join(wanted) + '\n')
    subprocess.run([a.sevenzip, 'a', '-t7z', '-mx=5', '-mmt=on', out, '@' + lst.name, '-bso0', '-bsp0'],
                   cwd=os.path.dirname(os.path.abspath(a.reference)), check=True)
    os.remove(lst.name)

    md5, sha = hashlib.md5(), hashlib.sha256()
    with open(out, 'rb') as f:
        for chunk in iter(lambda: f.read(8 << 20), b''):
            md5.update(chunk); sha.update(chunk)
    print(json.dumps({'file': os.path.basename(out), 'size': os.path.getsize(out),
                      'md5': md5.hexdigest(), 'sha256': sha.hexdigest()}, indent=2))


if __name__ == '__main__':
    main()
