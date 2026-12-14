#!/usr/bin/env python3
"""Compile the recorded Metal shader variants with the offline compiler."""
import hashlib
import os
import re
import shutil
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
SHADERS = HERE.parent
CSS = SHADERS.parent
LOADER = CSS / "togl/metal"
TOOL = Path(sys.argv[1]).resolve() / "tools/metal-precompile"


def tool():
    """Builds the loader tool when its sources changed; returns its path."""
    sources = [HERE / "precompile.mm", LOADER / "mtlmodule.mm", LOADER / "mtlmodule.h"]
    if not TOOL.exists() or any(s.stat().st_mtime > TOOL.stat().st_mtime for s in sources):
        TOOL.parent.mkdir(parents=True, exist_ok=True)
        new = TOOL.with_name(f"{TOOL.name}.new.{os.getpid()}")
        subprocess.run(["xcrun", "clang++", "-std=c++17", "-O1", "-fno-objc-arc", "-Wno-deprecated-declarations",
                        "-I", str(LOADER), str(HERE / "precompile.mm"), str(LOADER / "mtlmodule.mm"),
                        "-framework", "Metal", "-framework", "Foundation", "-o", str(new)], check=True)
        new.replace(TOOL)
    return TOOL


def flags(list_path, texts):
    """The list's combinations with their -D options, and the program texts written into texts."""
    texts.mkdir(parents=True, exist_ok=True)
    run = subprocess.run([str(tool()), "flags", str(SHADERS), str(list_path), str(texts)],
                         capture_output=True, text=True, check=True)
    if run.stderr:
        sys.stderr.write(run.stderr)
    return [line.split() for line in run.stdout.splitlines() if line.strip()]


def check_skinning(rows):
    """Ensure abbreviated copies never omit matrices used by a skinned draw."""
    source = (LOADER / "mtlbackend.mm").read_text()
    rules = source.split("static bool usesRigidRegisters(", 1)[1].split("};", 1)[0]
    masks = {name: int(mask) for name, mask in
             re.findall(r'\{"([a-z0-9_]+_vs20)", (\d+)\}', rules)}
    if not masks:
        raise SystemExit("Cannot find the reviewed vertex register table.")
    for name, st, dy, features, *defines in rows:
        mask = masks.get(name.lower())
        if mask is None:
            continue  # Unreviewed programs always get the complete register file.
        flags = [opt for opt in defines if opt.startswith("-DSKINNING=")]
        expected = f"-DSKINNING={int(bool(int(dy) & mask))}"
        if (flags or mask) and flags != [expected]:
            raise SystemExit(f"{name} {st}/{dy}/{features}: expected {expected}, got {flags}. "
                             "Review usesRigidRegisters before compiling.")


def main():
    out = Path(sys.argv[1])
    jobs = int(sys.argv[2]) if len(sys.argv) > 2 else os.cpu_count()
    metal = subprocess.run(["xcrun", "-f", "metal"], capture_output=True, text=True, check=True).stdout.strip()
    compiler = subprocess.run([metal, "--version"], capture_output=True, text=True).stdout.splitlines()[0]
    language = subprocess.run([str(tool()), "version"], capture_output=True, text=True, check=True).stdout.strip()
    # The game compiles with the default language version, vertex shaders without fast math and pixel shaders with
    # it (mtlmodule.mm, MetalModuleCompile); a file is a vertex shader when its name ends in _v... (MetalModuleLoad).
    def options_for(name):
        vertex = name.lower().rsplit("_", 1)[-1].startswith("v")
        return [f"-std=metal{language}", "-fno-fast-math" if vertex else "-ffast-math", "-w"]
    rows = flags(SHADERS / "precompile-list.txt", out / "texts")
    if not rows:
        raise SystemExit("The shader variant list is empty.")
    check_skinning(rows)
    wanted = {}
    for name, st, dy, feat, *defines in rows:
        wanted.setdefault(name, {})[f"{st}_{dy}_{feat}.metallib"] = defines
    todo = []
    for name, files in wanted.items():
        folder = out / "compiled" / name
        text = (out / "texts" / f"{name}.metal").read_bytes()
        key = hashlib.sha256(text + "\0".join([compiler, *options_for(name)]).encode()).hexdigest()
        stamp = folder / ".key"
        if not stamp.exists() or stamp.read_text() != key:
            shutil.rmtree(folder, ignore_errors=True)
            folder.mkdir(parents=True)
            stamp.write_text(key)
        failed = set((folder / ".failed").read_text().split()) if (folder / ".failed").exists() else set()
        for f in folder.glob("*.metallib"):
            if f.name not in files:
                f.unlink()
        for file, defines in files.items():
            if not (folder / file).exists() and file not in failed:
                todo.append((name, file, defines))
    for folder in (out / "compiled").iterdir():
        if folder.name not in wanted:
            shutil.rmtree(folder)

    def compile_one(item):
        name, file, defines = item
        target = out / "compiled" / name / file
        part = target.with_suffix(".part")
        run = subprocess.run([metal, *options_for(name), *defines, str(out / "texts" / f"{name}.metal"), "-o",
                              str(part)],
                             capture_output=True, text=True)
        if run.returncode:
            return name, file, run.stderr.strip().splitlines()[-1:] or ["failed"]
        part.replace(target)
        return name, file, None

    start = time.time()
    failures = 0
    with ThreadPoolExecutor(jobs) as pool:
        for name, file, error in pool.map(compile_one, todo):
            if error:
                failures += 1
                with open(out / "compiled" / name / ".failed", "a") as f:
                    f.write(file + "\n")
                print(f"precompile: {name} {file}: {error[0]}", file=sys.stderr)
    files = list((out / "compiled").glob("*/*.metallib"))
    size = sum(f.stat().st_size for f in files)
    print(f"precompile: {len(files)} combinations compiled ahead ({len(todo) - failures} new in "
          f"{time.time() - start:.0f} s, {failures} failed), {size / 1048576:.1f} MB, Metal {language}, {compiler}")
    if len(files) != sum(map(len, wanted.values())):
        raise SystemExit("The shader inventory is incomplete. See compiler diagnostics above.")


if __name__ == "__main__":
    main()
