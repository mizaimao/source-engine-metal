#!/bin/bash
# Build each game separately from the same pinned upstream checkout.
set -euo pipefail
root=$(cd "$(dirname "$0")" && pwd)
game=${1:-cstrike}
[[ $# -le 1 && ( "$game" == cstrike || "$game" == hl2 ) ]] || { echo "Usage: ./build.sh [cstrike|hl2]" >&2; exit 2; }
[[ $(uname -s) == Darwin && $(uname -m) == arm64 ]] || { echo "This build requires Apple silicon macOS." >&2; exit 1; }
for tool in git python3 cmake pkg-config xcrun rsync patch; do command -v "$tool" >/dev/null; done
xcrun -f metal >/dev/null
export SOURCE_METAL_JOBS=${SOURCE_METAL_JOBS:-4}
[[ "$SOURCE_METAL_JOBS" =~ ^[1-9][0-9]*$ ]] || { echo "Invalid job count" >&2; exit 2; }
jobs=$SOURCE_METAL_JOBS
export MACOSX_DEPLOYMENT_TARGET=${MACOSX_DEPLOYMENT_TARGET:-26.7}
default="$root/out"
if [[ "$game" == hl2 ]]; then default="$root/out-hl2"; fi
mkdir -p "${SOURCE_METAL_BUILD_DIR:-$default}"
out=$(cd "${SOURCE_METAL_BUILD_DIR:-$default}" && pwd)
exec 9>"$out/build.lock"
python3 -c 'import fcntl; fcntl.flock(9, fcntl.LOCK_EX)'
if [[ -f "$out/game.txt" ]]; then
    [[ $(cat "$out/game.txt") == "$game" ]] || { echo "Use a separate output folder per game." >&2; exit 1; }
elif [[ "$game" != cstrike && -d "$out/runtime/cstrike/bin" ]]; then
    echo "This folder already contains a CS:S runtime." >&2
    exit 1
fi
printf '%s\n' "$game" >"$out/game.txt"
pin=9f9a2053b7a449ec8389c3eeaad693aa113396ec
key=$(
    cd "$root"
    { printf '%s\n' "$pin" "$game" "$MACOSX_DEPLOYMENT_TARGET"
      shasum -a 256 patches/*.patch games/"$game"/patches/*.patch togl/metal/* tools/apply.py tools/dependencies.sh
    } | shasum -a 256 | cut -d' ' -f1
)
source="$out/sources/$key"
mkdir -p "$out/sources"
if [[ ! -d "$source" ]]; then
    temporary=$(mktemp -d "$out/sources/preparing.XXXXXXXX")
    git clone --quiet --no-checkout https://github.com/nillerusr/source-engine.git "$temporary"
    git -C "$temporary" checkout --quiet --detach "$pin"
    git -C "$temporary" submodule update --init --recursive
    python3 "$root/tools/apply.py" --game "$game" "$temporary"
    mv "$temporary" "$source"
fi
deps="$out/deps/$key"
"$root/tools/dependencies.sh" "$source" "$deps"
export PKG_CONFIG_PATH="$deps/prefix/lib/pkgconfig"
pkg-config --exact-version=3.4.22 sdl3
export CFLAGS="-Wno-unused-command-line-argument"
export CXXFLAGS="$CFLAGS -include alloca.h -w"
stage=$(mktemp -d "$out/staging.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
cd "$source"
python3 waf configure -j"$jobs" --out="$out/waf/$key" --sdl-major=3 -T release --prefix='' --build-games="$game"
python3 waf build -j"$jobs"
python3 waf install -j"$jobs" --destdir="$stage/runtime"
python3 "$root/tools/bundle-libs.py" "$stage/runtime" "$deps/prefix"
cp "$root/games/$game/fonts.conf" "$stage/runtime/"
cfg="$stage/runtime/$game/custom/metal-video"
mkdir -p "$cfg/cfg"
cp "$root/games/$game/video.cfg" "$cfg/cfg/metal-video.cfg"
if [[ "$game" == hl2 ]]; then cp "$root/games/hl2/dxsupport_override.cfg" "$cfg/"; fi

# Each variant needs its own compiler cache. Include the target OS in its key.
prepare_shaders() {
    local mode=$1
    shift
    local folder="$stage/input$mode" cache="$out/shader-build/$key/$mode"
    python3 "$root/tools/prepare-shaders.py" "$game" "$folder" "$@"
    python3 "$folder/shaders/tools/precompile.py" "$cache" "$jobs"
    mkdir "$stage/metal-shaders$mode"
    cp "$folder"/shaders/*.metal "$folder"/shaders/*-list.txt "$stage/metal-shaders$mode/"
    rsync -a "$cache/compiled/" "$stage/metal-shaders$mode/compiled/"
}
prepare_shaders ""
if [[ "$game" == cstrike ]]; then prepare_shaders "-classic" --classic; fi
# Preserve game content, user configs and saves when updating an existing runtime.
mkdir -p "$out/runtime"
rsync -a --checksum "$stage/runtime/" "$out/runtime/"
for dir in "$stage"/metal-shaders*; do
    rsync -a --checksum --delete "$dir/" "$out/$(basename "$dir")/"
done
printf 'Engine: %s/runtime/hl2_launcher\nAfter adding your game data, run ./run.sh %s\n' "$out" "$game"
