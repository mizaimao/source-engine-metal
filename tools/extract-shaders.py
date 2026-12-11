#!/usr/bin/env python3
"""Extract this engine's shader variants, leaving stock assets with matching CRCs in place."""
import hashlib
from pathlib import Path
import vpk
import sys
import zlib


def shader_index(data):
    return dict(vpk.entries(data, {"vcs"}, "shaders/"))


def verified(path, digest):
    data = path.read_bytes()
    if hashlib.sha256(data).hexdigest() != digest:
        raise ValueError(f"Unexpected Valve demo data in {path}")
    return data


def main():
    demo, retail_index, out = map(Path, sys.argv[1:])
    if out.exists() and any(out.iterdir()):
        raise SystemExit("Choose an empty game-content override directory.")
    demo_index = verified(demo / "hl2_misc_dir.vpk", "01943ce93cb9bedecba74bd00c1823ab8d7024259283823eb4dd9fe50aa2dd14")
    shard = verified(demo / "hl2_misc_003.vpk", "169d8b264c14960fead76ded8ac8728fb11bb2700602154a6e9fd0e2fb42c1f6")
    retail = shader_index(retail_index.read_bytes())
    written = set()
    for path, (crc, index, offset, size, preload) in shader_index(demo_index).items():
        if path in retail and retail[path][0] == crc:
            continue
        bytecode = preload + shard[offset:offset + size]
        if index != 3 or len(bytecode) != len(preload) + size or zlib.crc32(bytecode) != crc:
            raise ValueError(f"Invalid shader data for {path}")
        target = out / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(bytecode)
        written.add(target)
    if out / "shaders/fxc/lightmappedgeneric_ps20b.vcs" not in written:
        raise ValueError("Expected a replacement for the world-surface shader")
    print(f"Packaged {len(written)} compatible shaders")


if __name__ == "__main__":
    main()
