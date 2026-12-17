# source-engine-metal

A native Metal renderer for **Counter-Strike: Source** and the **Half-Life 2 base game** on Apple silicon Macs. It builds on [nillerusr/source-engine](https://github.com/nillerusr/source-engine). You'll need your own game files. [Build and run](#building) · [Graphics settings and test coverage](games/README.md)

## Supported games

| Game | Build | Launch | Shader variants | Pipelines |
|---|---|---|---:|---:|
| Counter-Strike: Source | `./build.sh cstrike` | `./run.sh cstrike` | 2,130 per fog mode | 1,680 per mode |
| Half-Life 2 (base game) | `./build.sh hl2` | `./run.sh hl2` | 6,397 | 8,336 |

**Half-Life 2** has its own shader set, HDR fog, reflections and field-of-view controls. New profiles start at 90° and the menu marks the original 75°. The shader lists cover all 1,475 distinct pipeline combinations recorded across 69 campaign maps. Support is experimental. A full playthrough remains unverified.

**Counter-Strike: Source** adds a choice between distance fog and Classic fog, lighting fixes and updated Advanced Video controls. The target is intended for local play.

Both games support up to 16× anisotropic filtering, Valve AA or FXAA, bloom and a 60 or 120 FPS cap. The defaults are 120 FPS, AA off and motion blur off. Episode One, Episode Two, Lost Coast and Portal are outside the current release.

I share this work as is and may occasionally push updates for my own use. Issues and pull requests are closed. I grant no additional licence or rights beyond the applicable upstream terms. This project is for noncommercial use. The existing terms for third-party files are listed under **Licence**.

[Renderer experiments and results](measurements/README.md) · [Early tests](measurements/history.md) · [100 follow-up trials](measurements/trials.md)

## Earlier CS:S measurements

The results below cover earlier CS:S builds. They do not measure the current settings or Half-Life 2.

**E162** drew the round-end avatar glow
and MVP star with fewer full-screen buffer operations. On the M5 Air
the ten seconds containing the card used **0.84 W less** than E91.
The saving depends on how often the card appears.
[Inferno power, latency and image checks](measurements/README.md#e162-on-inferno)

## OpenGL vs. Metal E162 on Dust II

On the M5 MacBook Air, E162 presented **119.64 fps at 4K** while the GPU averaged
**1.27 W**, about one seventh of the earlier OpenGL reading.

| M5 MacBook Air, Dust II | OpenGL | Metal E162 |
|:---|---:|---:|
| GPU power | 8.70 W | **1.27 W** |
| GPU time per target frame | 6.29 ms | **5.24 ms** |
| Whole Mac power | 30.2 W | **10.20 W** |

Both sessions used the same Dust II replay at 3840 × 2160 on a 120 Hz external
display, with a 120 fps cap and vsync off. GPU time per target frame is the
game's GPU time per second divided by 120.

**These were separate tests.** OpenGL ran three times in the earlier E22 session and
E162 ran four times on December 14. Each power sample lasted 30 seconds.
Readings also vary from one session to the next, so the whole-Mac difference
cannot be attributed to the renderer alone.
[E162 on Dust II](measurements/README.md#e162-on-dust-ii-december-14)

I also played matches with 12 bots on my M5 MacBook Air (10-core GPU).
The whole Mac drew **9.5–12 W** on most maps. The most demanding map so far
was `cs_militia`, where the Air sometimes drew **about 2 W more**. The
fanless Air felt a little warmer, but I saw no thermal throttling. Heat was
never an issue on my actively cooled M1 Max.

## How the renderer evolved

| Version | What changed | Measured result |
|:---|:---|:---|
| OpenGL | ToGL translated Direct3D 9 calls to OpenGL. | At 4K, the M5 Air GPU averaged 8.70 W and 6.29 ms per target frame. |
| [Metal E22](measurements/history.md#hud-and-color) | Metal kept HUD draws color-only until they needed depth or stencil. | In the same test, GPU power fell **84%** to 1.38 W and GPU time fell **27%** to 4.62 ms. |
| [Metal E31](measurements/history.md#camera-cuts-input-and-menus) | E31c drew the round-end panel with fewer operations and the same colors. | With the panel visible, the M1 Max drew **0.91 W less** (25.04 W to 24.13 W). |
| [Metal E91](measurements/README.md#what-changed-in-e91) | The engine set frame deadlines. Metal reused bindings and copied fewer shader constants. | The M5 Air averaged **8.35 ms** from frame start to presentation at 4K. Game CPU power was 0.205 W. |
| [Metal E162](measurements/README.md#e162-on-inferno) | Two more round-end images can keep the HUD pass color-only. | In a 30-second Inferno replay on the M5 Air, whole power fell from 10.76 to 10.45 W. Frame start to presentation averaged 8.95 and 9.05 ms. |

The CS:S E162M graphics changes and the HL2 target are described in [Game targets](games/README.md).

The M1 Max panel test used the built-in display. A separate 4K test on an
external 60 Hz display paired OpenGL with E22. Whole-Mac power fell from
26.30 W to 22.39 W, while kernel CPU use rose from 15.1% to 87.6% of one core.

[OpenGL and E22 measurements](https://github.com/mizaimao/source-engine-metal/blob/a5db3b846cff88453f1177eecc9e7a6ba9952c3e/README.md#earlier-opengl-comparison-with-metal-e22) · [Dust II and Office results](measurements/README.md#dust-ii-and-office-december-13) · [Image checks](measurements/README.md#image-checks)

## Image accuracy and frame pacing

- In an earlier six-frame 4K comparison, 99.48% of Metal pixels
  matched OpenGL exactly. 607 pixels differ by more than one level of 255 and 57 by more than
  eight, the largest by 137. Two OpenGL runs of the same frames match each other exactly.
- de_port: the water close to the camera is darker than with OpenGL. Both renderers store the
  same colours in the refraction texture, and the texture asks for sRGB decoding. Metal decodes
  it; Apple's OpenGL, at that draw, does not. Why OpenGL skips it is not found.
- Frame pacing: on some displays, for a few seconds at a time, finished frames wait in line for
  the display, which adds 2 to 3 ms of latency in that stretch.

## Scope

On Apple silicon, OpenGL runs on top of Metal (the game reports `2.1 Metal`). The engine reaches
OpenGL through ToGL, its layer that turns Direct3D 9 calls into OpenGL calls. This repo adds a
second backend to ToGL that turns the same Direct3D 9 calls into Metal (`togl/metal`), and a
set of hand-ported Metal shaders (`shaders/` and `games/hl2/shaders/`). The engine uses
Metal only when started with `-metal`; otherwise it runs on OpenGL.

E91 also fixes SDL3 menu shortcuts, HUD text scaling and crouch animation.

The [validation notes](games/README.md) describe what was checked in packaged games and what was checked against this source distribution.

Apple silicon macOS only. Some earlier patches also affect OpenGL, including
Retina fullscreen, high-DPI menus, frame limiting and SDL3.

## Building

Use Git, Python 3, CMake, pkg-config and Xcode with its Metal compiler.
Choose one target, or build both in separate output folders.

```sh
./build.sh cstrike   # default, also ./build.sh
./build.sh hl2
```

The build uses [upstream 9f9a2053](https://github.com/nillerusr/source-engine/commit/9f9a2053b7a449ec8389c3eeaad693aa113396ec), SDL 3.4.22, libpng 1.6.55 and fontconfig 2.15.0. It defaults to four parallel jobs and a macOS 26.7 deployment target. Set `SOURCE_METAL_JOBS` to change the job count. The default output folders are `out` for CS:S and `out-hl2` for HL2. If using `SOURCE_METAL_BUILD_DIR`, set it for both build and launch and give each target its own folder.

### Game data and launch

1. Copy content from your own installation into the target's `runtime` folder. Include `hl2/` and `platform/` for both games, plus `cstrike/` for CS:S. Preserve the newly built launcher, libraries, `bin/` directories and `custom/metal-video/`.
2. The tested retail versions use some different shader indices. Drawing with mismatched tables can leave surfaces invisible. Use the matching Half-Life 2 Demo VPK index and shard 003 to extract the overrides for your target into an empty folder.
3. Launch the game with its matching script. Open **Options > Video > Advanced**.

```sh
# Counter-Strike: Source, for local play
python3 tools/extract-shaders.py "/path/to/demo-vpks" \
  out/runtime/hl2/hl2_misc_dir.vpk out/runtime/cstrike/custom/source-shaders
./run.sh cstrike

# Half-Life 2
python3 tools/extract-shaders.py "/path/to/demo-vpks" \
  out-hl2/runtime/hl2/hl2_misc_dir.vpk out-hl2/runtime/hl2/custom/source-shaders
./run.sh hl2
```

The wrapper selects Metal, a shader folder and a saved cap before startup.
Launching `hl2_launcher` directly still defaults to OpenGL. Keep the two
games' libraries separate. The HL2 fog fields change the data exchanged
by the client and server. Use a separate profile and keep existing saves
safe when trying an experimental build.

## Patches

The build applies the shared patches to 9f9a2053, followed by the selected game patches.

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
- `0035` connects radial fog, filtering and mesh lifetime fixes.
- `0036` corrects font metrics, small glyph handling and chat scaling.
- `0037-detail-sprites` corrects 64-bit detail sprite indexing.
- [Game patches](games/README.md) apply the matching world, video and lighting changes.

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
