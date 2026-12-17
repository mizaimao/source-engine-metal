#!/bin/bash
# Start the matching game libraries, shader interface and saved choices together.
set -euo pipefail
root=$(cd "$(dirname "$0")" && pwd)
game=${1:-cstrike}
if [[ $# -gt 0 ]]; then shift; fi
for arg in "$@"; do
    case "$arg" in
        -game|-noshaderapi|-gl|-opengl) echo "Choose the game once. This launcher always uses Metal." >&2; exit 2 ;;
    esac
done
case "$game" in
    cstrike) default="$root/out" ;;
    hl2) default="$root/out-hl2" ;;
    *) echo "Usage: ./run.sh [cstrike|hl2] [engine arguments ...]" >&2; exit 2 ;;
esac
out=$(cd "${SOURCE_METAL_BUILD_DIR:-$default}" && pwd)
[[ -f "$out/game.txt" && $(cat "$out/game.txt") == "$game" ]] || { echo "Build this game first." >&2; exit 1; }
cd "$out/runtime"
[[ -x ./hl2_launcher && -f "$game/gameinfo.txt" ]] || { echo "Missing launcher or $game/gameinfo.txt. See README.md." >&2; exit 1; }
export FONTCONFIG_FILE="$PWD/fonts.conf"
export CSS_METAL_SHADERS="$out/metal-shaders" CSS_METAL_DIRECT_BLOOM=1
unset CSS_METAL_FOG CSS_METAL_FOG_FILE CSS_METAL_LIMIT_FILE HL2_METAL_LIMIT_FILE
prefs="$out/video"
mkdir -p "$prefs"
cap=120
if [[ -f "$prefs/fps-limit.txt" && $(cat "$prefs/fps-limit.txt") == 60 ]]; then cap=60; fi
args=(-game "$game" -metal -source-retina +mat_metal_scene_bloom 2 +mat_metal_meter_stride 1 +fps_max "$cap")
if [[ "$game" == cstrike ]]; then
    export CSS_METAL_FOG_FILE="$prefs/distance-fog.txt" CSS_METAL_LIMIT_FILE="$prefs/fps-limit.txt"
    if [[ ! -e "$CSS_METAL_FOG_FILE" ]]; then printf '1\n' >"$CSS_METAL_FOG_FILE"; fi
    if [[ $(cat "$CSS_METAL_FOG_FILE") == 1 ]]; then
        export CSS_METAL_FOG=distance
    else
        export CSS_METAL_FOG=classic CSS_METAL_SHADERS="$out/metal-shaders-classic"
    fi
    args+=(-insecure -nomaster +sv_lan 1)
else
    export HL2_METAL_LIMIT_FILE="$prefs/fps-limit.txt"
fi
[[ -s "$CSS_METAL_SHADERS/precompile-list.txt" && -d "$CSS_METAL_SHADERS/compiled" ]] || { echo "Missing shader folder." >&2; exit 1; }
if [[ ! -s "$game/videoconfig_mac.cfg" && ! -s "$game/cfg/config.cfg" ]]; then
    args+=(+exec metal-video.cfg)
fi
exec ./hl2_launcher "${args[@]}" "$@"
