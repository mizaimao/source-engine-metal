#!/usr/bin/env python3
"""Apply this renderer to a checkout of the supported Source revision."""
import argparse
import os
from pathlib import Path
import subprocess
import tempfile

PIN = '9f9a2053b7a449ec8389c3eeaad693aa113396ec'
root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('engine', type=Path)
parser.add_argument('--game', choices=('cstrike', 'hl2'), default='cstrike')
args = parser.parse_args()
engine = args.engine.resolve()

def git(*words, env=None, data=None):
    return subprocess.run(['git', '-C', str(engine), *words], check=True, input=data,
                          stdout=subprocess.PIPE, env=env).stdout

if git('rev-parse', 'HEAD').decode().strip() != PIN:
    raise SystemExit('Expected upstream revision ' + PIN)
if git('status', '--porcelain', '--untracked-files=normal', '--ignore-submodules=none').strip():
    raise SystemExit('Apply the patch set to a clean upstream checkout.')
patches = sorted((root / 'patches').glob('*.patch'))
game_patches = sorted((root / 'games' / args.game / 'patches').glob('*.patch'))
if not patches or not game_patches:
    raise SystemExit('Missing shared or game-specific patches')
patches.extend(game_patches)
with tempfile.TemporaryDirectory() as temp:
    env = dict(os.environ, GIT_INDEX_FILE=str(Path(temp) / 'index'))
    git('read-tree', 'HEAD', env=env)
    for patch in patches:
        git('apply', '--cached', '--whitespace=nowarn', str(patch), env=env)
    for src in sorted((root / 'togl/metal').iterdir()):
        obj = git('hash-object', '-w', '--stdin', env=env, data=src.read_bytes()).decode().strip()
        git('update-index', '--add', '--cacheinfo', '100644', obj,
            src.relative_to(root).as_posix(), env=env)
    change = git('diff', '--cached', '--no-ext-diff', '--no-renames', '--binary', 'HEAD', env=env)
git('apply', '--check', '--whitespace=nowarn', '-', data=change)
git('apply', '--whitespace=nowarn', '-', data=change)

