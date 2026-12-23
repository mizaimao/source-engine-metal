"""Prepare the HL2 Citadel monitor override from the player's game archive."""
import argparse
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import vpk

MATERIAL = Path("materials/models/effects/portalrift_sheet.vmt")
HD = b'"$basetexture" "_rt_CameraHD"'
CAMERA = b'"$basetexture" "_rt_Camera"'


def prepare(game):
    index = game / "hl2_misc_dir.vpk"
    entries = [entry for path, entry in vpk.entries(
        index.read_bytes(), {"vmt"}, "materials/models/effects")
        if path == MATERIAL]
    if len(entries) != 1:
        raise ValueError(f"Expected exactly one {MATERIAL} in {index}")
    original = vpk.read(index, entries[0])
    if (original.lower().count(b'"$basetexture"') != 1 or
            original.count(HD) + original.count(CAMERA) != 1):
        raise ValueError("Unrecognized portal camera binding. Check the game files.")
    expected = original.replace(HD, CAMERA)
    target = game / "custom/metal-video" / MATERIAL
    for folder in target.relative_to(game).parents:
        if (game / folder).is_symlink():
            raise ValueError(f"Refusing to follow a symlink at {game / folder}")
    if target.is_symlink():
        raise ValueError(f"Refusing to follow a symlink at {target}")
    if target.exists():
        if target.read_bytes() != expected:
            raise ValueError(f"Preserving an existing custom material at {target}")
        return
    if original == expected:
        return
    target.parent.mkdir(parents=True, exist_ok=True)
    with target.open("xb") as output:
        output.write(expected)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("game", type=Path, help="HL2 content directory under the build's runtime")
    prepare(parser.parse_args().game)
