# source-engine-metal

This is an experimental personal project to test whether a native Metal backend can reduce GPU time and power in Counter-Strike: Source on Apple silicon Macs. It builds on [nillerusr/source-engine](https://github.com/nillerusr/source-engine).

I share this work as is and may occasionally push updates for my own use. Issues and pull requests are closed. I grant no additional licence or rights beyond the applicable upstream terms. This project is for noncommercial use. The existing terms for third-party files are listed under **Licence**.

[Renderer experiments and results](measurements/README.md) · [Early tests](measurements/history.md) · [100 follow-up trials](measurements/trials.md)

## Current version, E91

E91 combines engine frame scheduling with a Metal draw path that uses less CPU power. The renderer
reuses unchanged bindings, copies fewer constants for rigid geometry and draws
the round-end panel with less depth and stencil traffic. The engine patches also
fix SDL3 menu shortcuts, HUD text scaling and crouch animation.

| Replay at a 120 fps cap | E31c whole Mac | E91 whole Mac | E31c game CPU | E91 game CPU | Frame start to presentation, E31c / E91 |
|---|---:|---:|---:|---:|---:|
| M5 Air, Dust II, 4K | 10.21 W | 10.63 W | 0.240 W | 0.205 W | 8.28 / 8.35 ms |
| M1 Max, Dust II, 3024 x 1898 | 23.34 W | 22.84 W | 0.410 W | 0.351 W | 10.20 / 10.26 ms |
| M1 Max, Office, 3024 x 1898 | 23.69 W | 22.39 W | 0.477 W | 0.394 W | 9.73 / 10.10 ms |

Four paired runs per row used the same game code and changed only the renderer.
Game CPU power fell in all 12 pairs. Whole-Mac power fell in all eight M1 Max
pairs. On the Air one high reading moved the mean, and the whole-system result
was inconclusive. On Office the M1 Max presented 101.4 frames/s with E91 and
105.1 with E31c. [Full results, image checks and limitations](measurements/README.md)

## Earlier OpenGL comparison with Metal E22

These are historical measurements. There is no matched OpenGL versus E91 run.

Both comparisons used playback of a recorded nine-bot Dust II match at 3840 x 2160, a 120 fps cap,
vsync off and 30-second samples. Each Mac alternated renderers in its own session.

MacBook Air (M5) on a 120 Hz external display, three runs each.

| | OpenGL | Metal E22 | Saved |
|---|---|---|---|
| Whole Mac power | 30.2 W | 14.3 W | 15.9 W (53%) |
| GPU power | 8.70 W | 1.38 W | 7.3 W (84%) |
| GPU time per frame | 6.29 ms | 4.62 ms | 27% |

M1 Max with the lid open, on its external 3840 x 2160, 60 Hz display. Four alternating
pairs used OpenGL and Metal from the same engine build. Whole-Mac power excludes the display.
Each percentage for a process is a share of one CPU core.

| M1 Max | OpenGL | Metal E22 |
|---|---:|---:|
| Whole Mac power | 26.30 W | 22.39 W |
| GPU power | 3.17 W | 2.27 W |
| DRAM power | 3.83 W | 2.38 W |
| Chip CPU power | 0.64 W | 1.52 W |
| Game GPU time per target frame | 4.60 ms | 2.28 ms |
| Game CPU | 70.0% | 55.1% |
| Kernel CPU | 15.1% | 87.6% |
| WindowServer CPU | 23.7% | 21.4% |

Metal saved 3.91 W across the Mac (14.9%) and 0.90 W of GPU power (28.4%). Both fell in all four
pairs. Chip CPU power rose in every pair.

Game GPU time divides process GPU time by the sampling duration and the 120 fps target.
The 60 Hz display can show at most 60 distinct frames per second.

### Image accuracy, CPU and frame pacing

- In the earlier six-frame 4K comparison, 99.48% of Metal pixels
  matched OpenGL exactly. 607 pixels differ by more than one level of 255 and 57 by more than
  eight, the largest by 137. Two OpenGL runs of the same frames match each other exactly.
- On the M1 Max internal 120 Hz display, four earlier Metal runs also used 83 to 86% of one
  core in the kernel. The matched CPU comparison above uses the external display.
- de_port: the water close to the camera is darker than with OpenGL. Both renderers store the
  same colours in the refraction texture, and the texture asks for sRGB decoding. Metal decodes
  it; Apple's OpenGL, at that draw, does not. Why OpenGL skips it is not found.
- Frame pacing: on some displays, for a few seconds at a time, finished frames wait in line for
  the display, which adds 2 to 3 ms of latency in that stretch.
- On the Air, other programs were running during the tests, so its whole-Mac figures are
  rough. The power comparison covers one demo and two Macs.

## Scope

On Apple silicon, OpenGL runs on top of Metal (the game reports `2.1 Metal`). The engine reaches
OpenGL through ToGL, its layer that turns Direct3D 9 calls into OpenGL calls. This repo adds a
second backend to ToGL that turns the same Direct3D 9 calls into Metal (`togl/metal`), and a
set of hand-ported Metal shaders for the tested CS:S workloads (`shaders/`). The engine uses
Metal only when started with `-metal`; otherwise it runs on OpenGL.

Tested with Counter-Strike: Source on an M1 Max (macOS 26.7) and an M5 MacBook Air
(macOS 27.2). Other games on the engine (Half-Life 2, Portal and the rest) are untested and
probably use shader programs that have no Metal version yet.

macOS on Apple silicon only. The patches also change how the Mac version behaves with OpenGL
(Retina fullscreen and resolutions, high-DPI menus, a frame limiter that sleeps, SDL3), and
nothing here has been built or tested on Windows or Linux.

## Building

```sh
./build.sh
```

This clones nillerusr/source-engine at
[9f9a2053](https://github.com/nillerusr/source-engine/commit/9f9a2053b7a449ec8389c3eeaad693aa113396ec),
applies the patches, copies `togl/metal` in, builds the engine with SDL 3.4.22 and compiles the
Metal shaders. You need Git, Python 3, CMake, pkg-config and Xcode with its Metal compiler. The
script fetches SDL 3.4.22, libpng 1.6.55 and fontconfig 2.15.0 at those versions.

It produces:

- `out/runtime/hl2_launcher`, `out/runtime/bin` and `out/runtime/cstrike/bin`: the engine and
  the game libraries.
- `out/metal-shaders`: the shader sources, their lists and the compiled variants.

### Running Counter-Strike: Source

Use your own compatible game content. Place the contents of the game's `cstrike/`, `hl2/` and
`platform/` directories under the matching directories in `out/runtime/`. Preserve the built
game libraries in `cstrike/bin/`. The tested retail game build (25338318) also needed shader
bytecode matching this engine's variant tables. Using the retail tables alone left some Dust II
walls invisible. Given the matching Half-Life 2 Demo VPK directory index and shard 003, this
command creates the verified overrides from your files:

```sh
python3 tools/extract-shaders.py "/path/to/demo-vpks" \
  out/runtime/hl2/hl2_misc_dir.vpk out/runtime/cstrike/custom/source-shaders
```

The direct engine launch defaults to OpenGL. To use Metal with the settings used for the
comparison, run from the repository directory:

```sh
export CSS_METAL_SHADERS="$PWD/out/metal-shaders"
export CSS_METAL_DIRECT_BLOOM=1
cd out/runtime
./hl2_launcher -game cstrike -metal -source-retina +mat_metal_scene_bloom 2 \
  +mat_metal_meter_stride 1 +fps_max 120 +mat_vsync 0
```

## Patches

All against 9f9a2053.

- `0002` uses the header of the libjpeg the engine links (a build fix).
- `0003` fullscreen at the display's own pixel size on Retina displays.
- `0009` OpenGL: marks vertex positions invariant in the shader translator, so surfaces drawn
  in two passes line up (hostages' shirts under the flashlight).
- `0012` the Metal device: `shaderapimetal` and `togl/metal`, loaded only with `-metal`, and
  the build script changes.
- `0013` raises the window once when the mouse grab starts instead of every frame (each raise
  cost about 1 ms a frame).
- `0014` the frame limiter sleeps until the next frame instead of spinning.
- `0015`, `0020`, `0022` the video options list Retina resolutions, every screen shape and
  each display's own modes.
- `0016` mouse movement scaled correctly in Retina fullscreen.
- `0017` fixes a crash on quit after a match, when the shader API still held a deleted
  material.
- `0018` high-DPI menus and text.
- `0019` Metal with vsync runs the material system on one thread.
- `0026`, `0027` Metal only: the automatic exposure meter.
- `0028` Metal only: the scene bloom path.
- `0029` native SDL3.
- `0030` enables macOS text composition only while an editable field has keyboard focus.
  This keeps movement keys and Escape available during play with an input method active.
- `0031` handles letters, digits and keypad shortcuts in menus outside editable fields.
- `0032` scales chat and the location below the radar with the HUD.
- `0033` handles animation layers with four missing timing values, seen in crouch poses.
- `0034` adds a player name field to the standalone client's multiplayer options.

Patch `0014` asks the backend for the next frame deadline. E91 handles the case
where both the cap and display are 120 Hz with vsync off. The round-end panel
optimization preserves the original colour conversion when the target changes.
See [the implementation notes](measurements/README.md#what-changed-in-e91).

## Licence

This repository follows the pinned upstream licensing terms and adds no project-wide licence. The
Source 1 SDK licence permits free distribution of the SDK and directs commercial-use inquiries to
Valve. `tools/proccost.c` and `tools/socpower.c` come from xash3d-metal and stay under GPL-3.0
(`tools/COPYING-GPL-3.0`). The engine's own licence and third-party notices are in `notices/`.

The patches change, and quote as context, code from nillerusr/source-engine, which is based on
Valve's code and is not ours to license. The `.metal` files are translations of Valve's shader
programs. The upstream notices are included. This repository grants no additional rights to Valve's material.
