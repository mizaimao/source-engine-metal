"""Assemble one game and fog mode without changing the checkout."""
import argparse
from pathlib import Path
import shutil
import subprocess

root = Path(__file__).resolve().parents[1]
p = argparse.ArgumentParser(description=__doc__)
p.add_argument('game', choices=['cstrike', 'hl2'])
p.add_argument('stage', type=Path, help='new directory for the shader inputs')
p.add_argument('--classic', action='store_true')
args = p.parse_args()
if args.classic and args.game != 'cstrike':
    p.error('Classic fog is a CS:S option')

args.stage.mkdir(parents=True, exist_ok=False)
(args.stage / 'togl').symlink_to(root / 'togl', target_is_directory=True)
shaders = args.stage / 'shaders'
shutil.copytree(root / 'shaders', shaders, ignore=shutil.ignore_patterns('__pycache__', '*.pyc'))
if not args.classic:
    with (root / 'games/radial-fog.patch').open('rb') as patch:
        subprocess.run(['patch', '-s', '-f', '-F', '0', '-p1'], stdin=patch, cwd=shaders, check=True)
if args.game == 'hl2':
    overlay = root / 'games/hl2/shaders'
    for name in ('precompile-list.txt', 'pipeline-list.txt', 'warm-list.txt'):
        if not (overlay / name).is_file():
            raise SystemExit(f'Missing HL2 shader list: {name}')
    for path in overlay.iterdir():
        if path.suffix == '.metal' or path.name.endswith('-list.txt'):
            shutil.copyfile(path, shaders / path.name)

def read_keys(name, lengths):
    rows = (shaders / name).read_text().splitlines()
    keys = {tuple(row.split()) for row in rows}
    if len(keys) != len(rows) or any(len(k) not in lengths for k in keys):
        raise SystemExit('Malformed or duplicate entries in ' + name)
    return keys

programs = read_keys('precompile-list.txt', {4})
pipes = read_keys('pipeline-list.txt', {21, 23})
needed = read_keys('warm-list.txt', {4}) | {k[i:i+4] for k in pipes for i in (0, 4)}
if not programs or not pipes or needed - programs:
    raise SystemExit(f'Empty list or missing program keys: {sorted(needed - programs)[:5]}')
print(f'{args.game}: {len(programs)} programs, {len(pipes)} pipelines')
