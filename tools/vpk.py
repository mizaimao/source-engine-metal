"""Read selected resource entries from Valve VPK archives used by CS:S."""
from pathlib import Path
import struct
import zlib


def entries(data, extensions, folder_prefix=""):
    signature, version, tree_size = struct.unpack_from("<III", data)
    if signature != 0x55AA1234 or version not in (1, 2):
        raise ValueError("Unsupported Valve VPK directory")
    cursor = 12 if version == 1 else 28
    end = cursor + tree_size

    def string():
        nonlocal cursor
        stop = data.index(b"\0", cursor, end)
        value = data[cursor:stop].decode("utf-8")
        cursor = stop + 1
        return value

    while extension := string():
        while folder := string():
            while name := string():
                crc, preload, shard, offset, size, marker = struct.unpack_from("<IHHIIH", data, cursor)
                cursor += 18
                if marker != 0xFFFF or cursor + preload > end:
                    raise ValueError("Invalid VPK entry")
                if extension in extensions and folder.startswith(folder_prefix):
                    path = Path(folder, name + "." + extension)
                    if path.is_absolute() or ".." in path.parts:
                        raise ValueError(f"Unexpected VPK path {path}")
                    if shard == 0x7FFF:
                        offset += end
                    yield path, (crc, shard, offset, size, data[cursor:cursor + preload])
                cursor += preload


def read(index, entry):
    crc, shard, offset, size, preload = entry
    source = index if shard == 0x7FFF else index.with_name(index.name.replace("_dir.vpk", f"_{shard:03d}.vpk"))
    with source.open("rb") as f:
        f.seek(offset)
        content = preload + f.read(size)
    if len(content) != len(preload) + size or zlib.crc32(content) != crc:
        raise ValueError(f"Invalid VPK content at {source}:{offset}")
    return content
