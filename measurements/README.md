# Counter-Strike: Source renderer measurements

These tests explored lower power use at a 120 fps cap while checking delivery,
frame-start-to-screen time and image accuracy. The [project README](../README.md)
compares OpenGL and E91 on Dust II. The current renderer includes E31c,
E91 and the two round-end images from E162.

## Choose a direction

| Question | Experiments | What we learned |
|---|---|---|
| Which early changes helped? | [Scene rendering and exposure](history.md#scene-rendering-and-exposure) | Reusing the scene, counting exposure in tiles and drawing directly reduced GPU time from 3.33–3.35 to 2.85 ms per target frame at 4K. |
| Did SDL3 affect power? | [CPU and SDL](history.md#cpu-and-sdl) | Both SDL builds regressed with the older color conversion. Restoring the shader removed the regression. |
| Which graphics changes preserved color? | [HUD and color](history.md#hud-and-color) | E22 avoided depth and stencil transfers. E25 improved agreement with OpenGL, but cost another 0.48 GPU watts. |
| What happened in particular scenes? | [Camera cuts, input and menus](history.md#camera-cuts-input-and-menus) | E31c saved about 0.91 W while the round-end panel was on screen. |
| Can the renderer do less work per draw? | [State reuse](trials.md#state-reuse) | Individual changes were small. E40 also changed the picture. |
| Can display synchronization cut kernel CPU use? | [Frame scheduling](trials.md#frame-scheduling) | Yes, at a latency cost. In a separate four-block check E50 saved 4.45 W but added 4.94 ms against E31c. |
| Does display synchronization save the same on every Mac? | [Display synchronization on two Macs](#display-synchronization-on-two-macs) | No. It saved 4.36 W on the M1 Max and 0.46 W on the M5 Air for a similar delay. The difference is unexplained. |
| Does less memory traffic save energy? | [Memory and exposure](trials.md#memory-and-exposure) | Check frames shown as well as watts. E61 saved power but presented fewer frames. |
| Which combination held up? | [CPU work and deadlines](trials.md#cpu-work-and-deadlines) | E91 saved power across repeated comparisons with little change in delay. |
| What still needs testing? | [Follow-ups to E91](trials.md#follow-ups-to-e91) | E117 reused shader inputs on 64.7% of draws. Eight new pairs failed to reproduce the saving. |

## E162 on Inferno

The avatar glow and MVP star used to force a full depth and stencil
restore on the round-end card. E162 applies the background star's
existing checks to these two materials. The depth comparison must
pass against the known clear value, and the stencil test must preserve
that value. The same material list protects the sRGB view during the
pass change. Text that needs stencil still triggers a restore.

| M5 MacBook Air, 4K, four pairs | E91 | E162 |
|---|---:|---:|
| Whole Mac, 30 seconds | 10.761 W | 10.447 W |
| Whole Mac, middle ten seconds containing the card | 11.542 W | 10.699 W |
| GPU power, 30 seconds | 1.668 W | 1.553 W |
| Frame start to presentation | 8.949 ms | 9.053 ms |
| Presentations per second | 119.63 | 119.57 |
| Whole-machine energy per presentation | 89.95 mJ | 87.37 mJ |

We alternated the order in four pairs with the same Inferno demo,
automatic exposure, a 120 fps cap and vsync off. Both versions used
the expanded shader lists. The 3840 x 2160 game ran on a 120 Hz
external display with a 5120 x 2880 desktop backing. The measured
builds included diagnostic counters omitted from this source release.

The 30-second sample used less power in all four pairs. During the
middle interval the count of depth and stencil restores fell from
789–806 to zero. The other two intervals averaged just 0.051 W less
and split evenly. A full match will have a different share of card time.
The delay fell in two pairs and rose in two. The timestamp measures
presentation, excluding input sampling and physical scanout.

On the M1 Max built-in panel at 3024 x 1898, GPU time fell in all
four pairs from 2.215 to 2.157 ms on average. Whole power fell in
only two, averaging 24.969 and 24.843 W. Delay averaged 10.139 and
10.103 ms. The power effect on that machine is unresolved.

In a separate fixed-step replay on the Air, both launches of each
version matched exactly at all 11 frames. Between versions, 9,694 of
91,238,400 pixels changed (99.9894% exact). Fourteen changed by two
levels in at least one 8-bit channel. The rest changed by one. Small
differences also occurred before the card appeared. No new programs
or pipelines compiled during those runs.

## E162 on Dust II, December 14

E162 and E91 measure the same on the Dust II replay. That replay never shows
the round-end card, which is the one thing E162 draws differently.

| M5 Air, Dust II | Whole Mac W | GPU W | Game CPU W | GPU ms | Delay ms | Presented/s |
|---|---:|---:|---:|---:|---:|---:|
| E91 | 10.190 | 1.260 | 0.195 | 5.270 | 8.284 | 119.73 |
| E162 | 10.200 | 1.270 | 0.195 | 5.244 | 8.275 | 119.64 |
| E162 minus E91 | +0.010 | +0.010 | 0.000 | -0.025 | -0.010 | -0.09 |

Values and changes are rounded separately. Four matched pairs ran in one
session, with E91 first in the first and last pair and E162 first in the
middle two. E162 was release 1.0.162 as installed, with its own shader lists.
E91 was the December 13 test build. The replay, the display (3840 x 2160 at
120 Hz), the 120 fps cap, vsync off and the method are those of
[the December 13 rows](#dust-ii-and-office-december-13). The Air was on its
charger at 100% charge.

Whole-Mac differences in the four pairs were +0.02, +0.05, -0.04 and +0.01 W.
No shaders or pipelines were built during the samples. In the first E91 run
another process briefly used 81% of a core. The other three pairs give
+0.007 W.

The same E91 build read 10.633 W, 1.463 W and 4.690 ms on December 13. On
December 14 the GPU's mean clock while active was 528 MHz, against 601 MHz
that day. A lower clock lowers GPU power and lengthens GPU time per frame.
Why the clock differed is not known. Compare versions within one session.

## Display synchronization on two Macs

`mat_metal_sync 1` synchronizes the display layer: frames go to the screen at
its refresh while the game keeps vsync off and its 120 fps cap. With the
default `0`, each frame goes to the screen at once. The setting was measured
on both test Macs.

| Sync on compared with off | M1 Max, internal display | M5 MacBook Air, 4K display at 120 Hz |
|---|---:|---:|
| Whole Mac | -4.36 W in 4 of 4 pairs | -0.46 W in one pair |
| Frame start to screen | 9.30 to 15.48 ms | 9.36 to 14.72 ms |
| Frames shown per second | +8.64, from about 106.6 | 119.7 to 113.5 |
| Kernel, share of one core | 85.8% to 11.6% | 9.8% to 8.5% |
| GPU power | -0.033 W | -0.03 W |

- M1 Max: trial E42 against E22 on the seeded Dust II replay at 3024 x 1898,
  four pairs. E42 kept the direct path while the layer was synchronized. Chip
  CPU power fell 0.92 W and memory power 0.59 W. About 2.8 W of the saving
  belongs to no measured part. See [State reuse](trials.md#state-reuse).
- M5 Air: E162 on the Inferno replay at 3840 x 2160, on the charger, one
  launch per setting. The released switch also turns direct presentation off,
  so both launches ran with it off to isolate the synchronization. Compared with
  the default of direct presentation on and sync off (11.01 W, 9.16 ms),
  `mat_metal_sync 1` drew about 0.2 W more. The Air's kernel share is
  `kernel_task` in `top`. The M1 Max's comes from process counters.

The difference between the two Macs is unexplained. With sync off the M1 Max
kernel uses most of a core and the M5 kernel about a tenth of one, and
synchronization removes that cost where it exists. The cause may be a hardware
difference between the two chips. Nothing here tests that. The two measurements
also differ in display, resolution, map and build, and the Air figure is a
single pair.

Sync stays off by default. `mat_metal_sync 1` suits a Mac that shows the
M1 Max's kernel cost if about 6 ms more delay is acceptable.

## What changed in E91

- The frame limiter in engine patch 0014 calls `SourceMetalFrameDue`. With a
  120 fps cap, a 120 Hz screen and game vsync off, the renderer advances an
  absolute deadline for each frame. It resets the deadline after a long stall.
- Before switching to an offscreen copy when two display buffers are outstanding,
  the direct path waits up to 150 microseconds for one to become available.
- The Metal encoder remembers pipeline state, textures, samplers, vertex inputs
  and buffers. It updates changed properties and discards its cache on a clear
  or encoder change. The shader lookup checks the full key even on a cache hit.
- Reviewed rigid vertex programs need only the first 64 of 256 constant registers.
  Skinned draws and unrecognized programs take the full copy. Review the table in
  `usesRigidRegisters` when editing shader registers or the order of dynamic options.
- The E31c round-end panel keeps hardware colour blending when the sRGB view
  changes. The measured E91 release shipped 2,124 variants, 187 startup
  combinations and 1,000 startup pipelines. A later coverage pass added 161
  pipeline configurations using the same shaders. All 1,161 linked offline.
  All 36 game replays prepared 1,159 at startup. The last two additions
  came from those replays.
  A later pass added one program and 15 pipeline configurations. The
  working lists contain 2,125 compiled variants and 188 startup combinations.
  All 1,176 pipelines linked offline. The E91 Dust II and
  Office trials predate these additions.

## Dust II and Office, December 13

These trials used the E91 release candidate and the earlier E31c renderer in the
same client. The public version removes the experiment counters. The timed replays
exclude live bot AI and server simulation.

| Machine and map | Renderer | Whole Mac W | GPU W | Game CPU W | GPU ms | Delay ms | Presented/s |
|---|---|---:|---:|---:|---:|---:|---:|
| M5, Dust II | E31c | 10.208 | 1.475 | 0.240 | 4.657 | 8.278 | 119.61 |
| M5, Dust II | E91 | 10.633 | 1.463 | 0.205 | 4.690 | 8.351 | 119.44 |
| M1 Max, Dust II | E31c | 23.340 | 1.688 | 0.410 | 1.952 | 10.200 | 99.57 |
| M1 Max, Dust II | E91 | 22.835 | 1.693 | 0.351 | 1.923 | 10.263 | 98.54 |
| M1 Max, Office | E31c | 23.690 | 1.635 | 0.477 | 1.791 | 9.729 | 105.13 |
| M1 Max, Office | E91 | 22.385 | 1.640 | 0.394 | 1.773 | 10.098 | 101.37 |

Four blocks per machine reversed order in alternating blocks. Both Macs ran
macOS 27.2.1 at 120 Hz with vsync off, automatic exposure and a 120 fps cap.
The M5 used a 3840 x 2160 game image on an external display. The M1 Max used
3024 x 1898 on its internal display. Each power sample lasted 30 seconds.
Game CPU power covers the game process alone. GPU ms divides its GPU time per
second by 120. Delay runs from frame start to Metal's presentation timestamp.
The M1 Max rows use the same four ten-second reports after startup on each map.
The M5 rows use all full reports after startup.

On the M5, game CPU power fell 14.5% and instructions per second fell 14.4%.
The laptop was charging and other processes were active. One 12.77 W E91 run
raised the mean. Median whole-machine power was 10.08 W for E31c and 10.00 W
for E91. The result does not establish a whole-machine saving on the M5.

On the M1 Max, whole-system power fell in all four pairs on each map. Removing
pairs with elevated background activity left three per map, with reductions of
0.62 W on Dust II and 1.41 W on Office. Office presented 3.76 fewer frames per
second on average with E91. A 120 fps engine cap does not guarantee 120 distinct
presentations.

Dust II used direct presentation during bloom. Office used a separate fullscreen
transfer. Disabling direct presentation on Dust II cost 0.68 W on the M1 Max in
four pairs. The switch also changes drawable access and HUD optimizations. Its
cost cannot be assigned to the transfer alone or extrapolated to other maps.

## Earlier 30-comparison Dust II study

**E91 saved 0.320 W on average, about 1.4% of whole-system power.**
It used less power in 28 of 30 comparisons on an M1 Max. The earlier four pairs
averaged 0.401 W less and two additional pairs averaged 0.348 W less.

| M1 Max, 120 Hz internal display | Paired E31c | E91 | Mean difference |
|---|---:|---:|---:|
| Whole Mac, W | 23.363 | 23.043 | -0.320 |
| CPU, W | 1.486 | 1.415 | -0.071 |
| GPU, W | 1.700 | 1.691 | -0.010 |
| Memory, W | 2.333 | 2.282 | -0.052 |
| Kernel CPU, % of one core | 85.13 | 86.25 | +1.11 |
| Frame start to screen, ms | 9.321 | 9.394 | +0.072 |
| Presentations per second | 105.85 | 106.25 | +0.40 |
| Estimated whole-system energy per presentation, mJ | 220.75 | 216.89 | -3.86 |

Deltas use unrounded pairs. The CPU, GPU and memory counters explain about 0.132 W
of the total difference. The rest is unattributed. E91 still incurred high kernel CPU use.

The final 40 trials tested changes to E91. Eight passed the relative screening limits.
None averaged the absolute 119.9 engine fps target, which the controls also rarely reached.
E103 and E110 each beat E91 in only one of two fresh pairs. E117 avoided copying
identical shader inputs on 64.7% of draws. It saved 0.188 W in the initial comparison
and won three of four pairs. The median absolute difference between adjacent E31c
readings was 0.195 W. In eight new pairs, E117 averaged 23.17 W and E91 averaged
23.03 W. E117 used less power twice and tied once. Frame-start delay averaged
8.90 versus 8.97 ms, and the twelve image checks matched. E91 remains the
reference.

### Image checks

The E91 renderer matched both E31c controls in the final study at all six ticks
under fixed and automatic exposure. E111's first automatic capture differed at
10,174 pixels. Two repeats matched. The original discrepancy remains unexplained.
A separate game-code check differed from E31c at 513 pixels by at most two levels.
With the same game changes the earlier renderer reproduced all 513 differences.

The 4K OpenGL comparison used a different set of captures. Across 49,766,400
pixels, 99.482% matched Metal exactly, 607 differed by more than one channel level
and 57 by more than eight. The largest difference was 137. A match against
another Metal build does not imply a match against OpenGL.

## How to read the data

The main studies replayed the same seeded nine-bot Dust II recording on the
M1 Max internal display. The game image was 3024 x 1898 in a 3600 x 2260
drawable. The cap was 120 fps with game vsync off. A few trials synchronized
the display layer separately. Playback excludes live server and bot simulation.
Power covers 30 seconds. Delivery and latency use five steady ten-second intervals.
Presentation timestamps come from Metal. They measure neither physical screen
response nor the player's input delay. Whole-system energy per presentation
is approximate because the time windows differ.
