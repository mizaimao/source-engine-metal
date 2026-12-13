# Counter-Strike: Source renderer measurements

These tests explored lower power use at a 120 fps cap while checking delivery,
frame-start-to-screen time and image accuracy. The [project README](../README.md)
compares OpenGL with the public Metal implementation. **E31c, E91 and the later
trials are research builds.** Their changes are not included in this repository.

## What we tried

| Direction | What happened |
|---|---|
| Scene rendering and bloom | Reusing the finished scene, counting exposure in tiles and drawing the final image directly reduced GPU time. The early combined build E5 used 2.85 ms per target frame at 4K, down from 3.33–3.35 ms for the initial Metal control. |
| SDL and shader changes | The E17 rebuild cost about 0.8 W of GPU power with either SDL version. Restoring the earlier color conversion removed the regression in E18. |
| HUD and results panels | E22 avoided unnecessary depth and stencil transfers. E31c preserved the color conversion on the results panel while removing redundant work. On the internal display, 25.04 W fell to 24.13 W while that panel was visible. This measures a particular scene. |
| Display synchronization | E42 lowered kernel CPU use from 85% to 11% of one core in a direct comparison. E50 retained a 4.45 W saving against E31c but added 4.94 ms. The tradeoff was too large for low-latency play. |
| CPU work and timing | E91 reused draw state and shader lookups, shortened some constant uploads, limited how long it waited for a display buffer and changed the frame deadline. It was the most consistent low-latency improvement. |
| Image accuracy | E25 used the GPU's measured sRGB rounding. Pixels differing from OpenGL fell from 0.518% to 0.103%, but GPU power rose by 0.48 W. The 57 pixels differing by more than eight channel levels remained. |

[Early trials](history.md) cover scene rendering through E27.
[The next 100 variants](trials.md) list each change, how often it saved power,
its effect on delay and delivery, and its image differences.

## Latest results, December 13

**E91 saved 0.320 W in the latest comparison, about 1.4% of whole-system power.**
It used less power in 28 of 30 comparisons on an M1 Max. The earlier four pairs
averaged 0.401 W less and two additional pairs averaged 0.348 W less.
There is no equivalent E91 measurement on the M5 Air.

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
readings was 0.195 W. E117 needs an independent repeat.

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

| Measurements | Contents |
|---|---|
| [Trial comparisons](comparisons.csv) | Mean changes against each study's controls. Positive watts or delay cost more. Positive delivery means more frames shown. |
| [Timed launches](runs.csv) | Power, latency, delivered frames, process and kernel CPU, GPU time and draw counters for 613 launches. |
| [Control assignments](pairs.csv) | The controls used to reproduce the comparisons. Shared controls make the results correlated. |
| [Capture launches](captures.csv) and [pixel counts](images.csv) | Separate image runs, including controls and repeats. No screenshots or player profiles. |
| [Earlier runs](earlier-runs.csv) | 170 measurements including the two 4K OpenGL comparisons, the HUD, isolated panel tests and shader changes. |
| [Methods and column definitions](methods.md) | Hardware and study labels, sampling, exclusions, early stopping and how the deltas were calculated. |

These files contain measurement data and experiment descriptions. The test
binaries, game files, replay, raw console logs and process lists are excluded.
