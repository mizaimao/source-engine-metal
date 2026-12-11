#!/usr/bin/env python3
"""Make the staged arm64 Source runtime independent of the build Mac."""
from pathlib import Path
import shutil
import subprocess
import sys

runtime, *prefixes = (Path(s).resolve() for s in sys.argv[1:])
bindir = runtime / "bin"
program = runtime / "hl2_launcher"

def output(*args):
    return subprocess.check_output(args, text=True)

def dependencies(binary):
    return [line.strip().split(" (compatibility version", 1)[0]
            for line in output("otool", "-L", binary).splitlines()[1:] if line.strip()]

def library_id(binary):
    lines = output("otool", "-D", binary).splitlines()
    return lines[1].strip() if len(lines) > 1 else None

pending = [program, *sorted(runtime.rglob("*.dylib"))]
seen = set()
while pending:
    binary = pending.pop().resolve()
    if binary in seen:
        continue
    seen.add(binary)
    if "arm64" not in output("lipo", "-archs", binary).split():
        raise RuntimeError(f"Missing arm64 architecture in {binary}")
    old_id = library_id(binary) if binary != program else None
    changes = []
    if old_id:
        changes += ["-id", "@rpath/" + binary.name]
    for ref in dependencies(binary):
        if ref == old_id or ref.startswith(("/usr/lib/", "/System/Library/")):
            continue
        name = Path(ref).name
        bundled = bindir / name
        if not bundled.is_file():
            library = next((p / "lib" / name for p in prefixes if (p / "lib" / name).is_file()), None)
            if library is None:
                raise RuntimeError(f"{binary.name} requires an unavailable library: {ref}")
            shutil.copy2(library.resolve(), bundled)
            pending.append(bundled)
        new = "@executable_path/bin/" + name
        if ref != new:
            changes += ["-change", ref, new]
    if changes:
        binary.chmod(binary.stat().st_mode | 0o200)
        subprocess.run(["install_name_tool", *changes, binary], check=True)
    subprocess.run(["codesign", "--force", "--sign", "-", binary], check=True)
