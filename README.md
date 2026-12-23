# source-engine-metal

A native Metal renderer for **Counter-Strike: Source** and **Half-Life 2 (base game)** on Apple silicon Macs. Built on [nillerusr/source-engine](https://github.com/nillerusr/source-engine). You'll need your own game files.

[Performance](#performance) · [Features](#features) · [Supported games](#supported-games) · [Renderer history](#how-the-renderer-evolved) · [Build and run](#building)

## Performance

### M5 MacBook Air at 4K

CS:S presented **119.6 frames/s** on Dust II and Inferno. Half-Life 2 had a median of **120 frames/s** across ten-second intervals in each play session. Its full-session averages include loading and stalls.

| Metal at 3840 × 2160 | Presented/s | Frame start to presentation | GPU power | Whole Mac |
|:---|---:|---:|---:|---:|
| CS:S · Dust II | 119.64 | 8.28 ms | 1.27 W | 10.20 W |
| CS:S · Inferno | 119.57 | 9.05 ms | 1.55 W | 10.45 W |
| Half-Life 2 · play session 1 | 104.9 | 9.5 ms | Unmeasured | Unmeasured |
| Half-Life 2 · play session 2 | 115.4 | 8.5 ms | Unmeasured | Unmeasured |

CS:S used four 30-second samples per map on E162. The Half-Life 2 sessions predate the expanded shader lists. The delay ends at Metal's presentation timestamp and excludes input sampling and physical display scanout.

In a separate 4K Half-Life 2 test on the Air, the same Coast save drew **13.51 W at 120 fps** and **9.78 W at 60 fps** with V-Sync off. [Settings, durations and limits](measurements/hl2.md#coast-power-on-the-air)

### OpenGL vs. Metal

| Test | Renderer | GPU time per target frame | GPU power | Whole Mac |
|:---|:---|---:|---:|---:|
| CS:S · M5 Air · Dust II | OpenGL | 6.29 ms | 8.70 W | 30.2 W |
| CS:S · M5 Air · Dust II | Metal E22 | 4.62 ms | 1.38 W | 14.3 W |
| CS:S · M5 Air · Dust II | Metal E162 | 5.24 ms | 1.27 W | 10.20 W |
| Half-Life 2 · M1 Max · six maps | OpenGL | 4.25 ms | 2.78 W | 26.13 W |
| Half-Life 2 · M1 Max · six maps | Metal | 2.63 ms | 2.56 W | 24.72 W |

- **CS:S** used the same 4K Dust II replay. OpenGL and E22 ran three times each in alternating order. E162 ran in a separate session, so the whole-Mac difference can include other factors.
- **Half-Life 2** used 13 matched pairs at 3024 × 1898 on the built-in display. Metal cut GPU time by **38%** and whole-Mac power by **1.41 W** on average. The newer bloom and exposure path saved a further 0.72–1.02 W in four separate pairs on two maps.

Both tests used a 120 fps cap with vsync off. GPU time per target frame is GPU time per second divided by 120. These measurements predate the latest graphics defaults.

[CS:S results](measurements/README.md) · [Half-Life 2 results by map and method](measurements/hl2.md)

## Features

- **Graphics controls.** Hover over a setting in **Options > Video > Advanced** for an explanation. Stars mark recommended choices. New profiles start with 16× anisotropic filtering, Very High textures, bloom enabled, a 120 fps cap, and motion blur and antialiasing off.
- **Antialiasing and frame rate.** Choose Valve AA or FXAA to smooth scene edges before drawing the HUD. Select a 60 or 120 fps cap independently of Low Latency or V-Sync. Each game saves its own settings.
- **Shader preparation.** The build precompiles Metal shader variants. The launcher selects the matching lists so the engine can prepare known graphics pipelines before play. New scenes can still require a pipeline.
- **Mac display and input.** Native Retina fullscreen modes that account for the MacBook camera area, high-DPI text and menus, SDL3 input and keyboard shortcuts, and a frame limiter that sleeps between frames.
- **Counter-Strike: Source.** Switch between distance fog and Classic fog on the 18 stock maps. Fixes cover flashlight shadows, lighting on faces, glowing lamps and the placement of grass textures. Chat and the location label scale with the HUD. Audio fixes reduce excess buffering and retime eight reload cues on five weapons.
- **Half-Life 2.** A 90° starting field of view with Valve's 75° marked on the slider, HDR fog, corrected reflections and fixes for flickering lamp glows, buggy wheelspin and the Citadel reactor image.

[Graphics settings, shader coverage and known limits](games/README.md)

## Supported games

| Game | Build | Launch | Shader variants | Pipelines |
|---|---|---|---:|---:|
| Counter-Strike: Source | `./build.sh cstrike` | `./run.sh cstrike` | 2,130 per fog mode | 1,680 per mode |
| Half-Life 2 (base game) | `./build.sh hl2` | `./run.sh hl2` | 6,397 | 8,484 |

CS:S targets local play. Half-Life 2 support is experimental. A player finished the base campaign on packaged Mac builds across several revisions. The public source release has separate [verification limits](games/README.md#what-was-checked). Episode One, Episode Two, Lost Coast and Portal are outside this release.

## How the renderer evolved

| Version | What changed | Measured result |
|:---|:---|:---|
| OpenGL | ToGL translated Direct3D 9 calls to OpenGL. | At 4K, the M5 Air GPU averaged 8.70 W and 6.29 ms per target frame. |
| [Metal E22](measurements/history.md#hud-and-color) | Metal kept HUD draws color-only until they needed depth or stencil. | In the same test, GPU power fell **84%** to 1.38 W and GPU time fell **27%** to 4.62 ms. |
| [Metal E31](measurements/history.md#camera-cuts-input-and-menus) | E31c drew the round-end panel with fewer operations and the same colors. | With the panel visible, the M1 Max drew **0.91 W less** (25.04 W to 24.13 W). |
| [Metal E91](measurements/README.md#what-changed-in-e91) | The engine set frame deadlines. Metal reused bindings and copied fewer shader constants. | The M5 Air averaged **8.35 ms** from frame start to presentation at 4K. Game CPU power was 0.205 W. |
| [Metal E162](measurements/README.md#e162-on-inferno) | Two more round-end images can keep the HUD pass color-only. | In a 30-second Inferno replay on the M5 Air, whole power fell from 10.76 to 10.45 W. Frame start to presentation averaged 8.95 and 9.05 ms. |
| [CS:S E162M](games/README.md) | Added saved video choices, two fog modes and precompiled shader sets for each. | Each mode has 2,130 shader variants and 1,680 pipeline entries. |
| [Half-Life 2](measurements/hl2.md) | Ported the campaign shaders and reused the CS:S bloom and exposure path. | The two exposure paths agreed on all 33,774 counts in a comparison run. |

In CS:S, **E162** drew the round-end avatar glow
and MVP star with fewer full-screen buffer operations. On the M5 Air
the ten seconds containing the card used **0.84 W less** than E91.
The saving depends on how often the card appears.
[Inferno power, latency and image checks](measurements/README.md#e162-on-inferno)

I also played CS:S matches with 12 bots on my M5 MacBook Air (10-core GPU).
The whole Mac drew **9.5–12 W** on most maps. The most demanding map so far
was `cs_militia`, where the Air sometimes drew **about 2 W more**. The
fanless Air felt a little warmer, but I saw no thermal throttling. Heat was
never an issue on my actively cooled M1 Max.

The M1 Max panel test used the built-in display. A separate 4K test on an
external 60 Hz display paired OpenGL with E22. Whole-Mac power fell from
26.30 W to 22.39 W, while kernel CPU use rose from 15.1% to 87.6% of one core.

[OpenGL and E22 measurements](https://github.com/mizaimao/source-engine-metal/blob/a5db3b846cff88453f1177eecc9e7a6ba9952c3e/README.md#earlier-opengl-comparison-with-metal-e22) · [Dust II and Office results](measurements/README.md#dust-ii-and-office-december-13) · [Image checks](measurements/README.md#image-checks)

[Early tests](measurements/history.md) · [100 follow-up trials](measurements/trials.md)

## CS:S image accuracy and frame pacing

- In an earlier six-frame 4K comparison, 99.48% of Metal pixels
  matched OpenGL exactly. 607 pixels differ by more than one level of 255 and 57 by more than
  eight, the largest by 137. Two OpenGL runs of the same frames match each other exactly.
- On `de_port`, the water close to the camera is darker than with OpenGL. Both renderers store the
  same colours in the refraction texture, and the texture asks for sRGB decoding. Metal decodes
  it. Apple's OpenGL skips that step for this draw. The reason is still unknown.
- On some displays, for a few seconds at a time, finished frames wait in line for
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
python3 tools/portalrift.py out-hl2/runtime/hl2
./run.sh hl2
```

The HL2 helper reads the reactor material from your archive and writes a local override under `hl2/custom/metal-video`. It leaves your archive intact and refuses to overwrite an edited material. Remove that override to revert the change.

The wrapper selects Metal, a shader folder and a saved cap before startup.
Launching `hl2_launcher` directly still defaults to OpenGL. Keep the two
games' libraries separate. The HL2 fog fields change the data exchanged
by the client and server. Use a separate profile and keep existing saves
safe when trying an experimental build.

## Patches

The build starts from [upstream 9f9a2053](https://github.com/nillerusr/source-engine/commit/9f9a2053b7a449ec8389c3eeaad693aa113396ec). It applies 26 shared engine patches in filename order, then six for CS:S or five for HL2. [The patch tool](tools/apply.py) checks the revision, requires a clean checkout and verifies the combined change before writing it. Both sets applied cleanly at this revision. Shader preparation applies the [radial fog patch](games/radial-fog.patch) separately for Half-Life 2 and CS:S Distance. A newer checkout needs a fresh check.

We backport selected rendering changes from later Source code. For example, [the 64-bit grass fix](patches/0037-detail-sprites.patch) adapts [Valve's SDK 2013 sprite code](https://github.com/ValveSoftware/source-sdk-2013/blob/0759e2e8e179d5352d81d0d4aaded72c1704b7a9/src/game/client/detailobjectsystem.cpp) and initializes unused entries in the final group. Other fixes, such as distance fog on the stock CS:S maps, reproduce behaviour observed in the retail game. The scope here is graphics and the Mac interface. The broader command parser, map, model, caption and save fixes in the tested game packages are outside this patch set.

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

I share this work as is and may occasionally push updates for my own use. Issues and pull requests are closed. I grant no additional licence or rights beyond the applicable upstream terms. This project is for noncommercial use.

This repository follows the pinned upstream licensing terms and adds no project-wide licence. The
Source 1 SDK licence permits free distribution of the SDK and directs commercial-use inquiries to
Valve. `tools/proccost.c` and `tools/socpower.c` come from xash3d-metal and stay under GPL-3.0
(`tools/COPYING-GPL-3.0`). The engine's own licence and third-party notices are in `notices/`.

The patches change, and quote as context, code from nillerusr/source-engine, which is based on
Valve's code and is not ours to license. The `.metal` files are translations of Valve's shader
programs. The upstream notices are included. This repository grants no additional rights to Valve's material.
