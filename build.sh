#!/bin/bash
# Build the engine and the runtime shader directory for macOS on Apple silicon.
set -euo pipefail
root=$(cd "$(dirname "$0")" && pwd)
[[ $(uname -s) == Darwin && $(uname -m) == arm64 ]] || { echo "This build requires Apple silicon macOS." >&2; exit 1; }
[[ $# == 0 ]] || { echo "Usage: ./build.sh" >&2; exit 2; }
for tool in git python3 cmake pkg-config xcrun; do command -v "$tool" >/dev/null; done
xcrun -f metal >/dev/null
mkdir -p "${SOURCE_METAL_BUILD_DIR:-$root/out}"
out=$(cd "${SOURCE_METAL_BUILD_DIR:-$root/out}" && pwd)
exec 9>"$out/build.lock"
python3 -c 'import fcntl; fcntl.flock(9, fcntl.LOCK_EX)'
pin=9f9a2053b7a449ec8389c3eeaad693aa113396ec
# A changed patch or backend gets a separate source checkout and Waf cache.
key=$(cd "$root" && shasum -a 256 patches/*.patch togl/metal/* tools/apply.py | shasum -a 256 | cut -d' ' -f1)
source="$out/sources/$key"
mkdir -p "$out/sources"
if [[ ! -d "$source" ]]; then
    temporary=$(mktemp -d "$out/sources/preparing.XXXXXXXX")
    git clone --quiet --no-checkout https://github.com/nillerusr/source-engine.git "$temporary"
    git -C "$temporary" checkout --quiet --detach "$pin"
    git -C "$temporary" submodule update --init --recursive
    python3 "$root/tools/apply.py" "$temporary"
    mv "$temporary" "$source"
fi
"$root/tools/dependencies.sh" "$source" "$out/deps"
export PKG_CONFIG_PATH="$out/deps/prefix/lib/pkgconfig"
pkg-config --exact-version=3.4.22 sdl3
export CFLAGS="-Wno-unused-command-line-argument"
export CXXFLAGS="$CFLAGS -include alloca.h -w"
cd "$source"
python3 waf configure --out="$out/waf/$key" --sdl-major=3 -T release --prefix='' --build-games=cstrike
python3 waf build -j"$(sysctl -n hw.ncpu)"
python3 waf install --destdir="$out/runtime"
python3 "$root/tools/bundle-libs.py" "$out/runtime" "$out/deps/prefix"
python3 "$root/shaders/tools/precompile.py" "$out/shader-build"
mkdir -p "$out/metal-shaders"
cp "$root"/shaders/*.metal "$root"/shaders/*-list.txt "$out/metal-shaders/"
rsync -a --delete "$out/shader-build/compiled/" "$out/metal-shaders/compiled/"
printf 'Engine: %s/runtime/hl2_launcher\nCSS_METAL_SHADERS=%s/metal-shaders\n' "$out" "$out"
