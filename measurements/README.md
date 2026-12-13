# Counter-Strike: Source renderer measurements

These tests explored lower power use at a 120 fps cap while checking delivery,
frame-start-to-screen time and image accuracy. The [project README](../README.md)
compares OpenGL with the public Metal implementation. **E31c, E91 and the later
trials are research builds.** Their changes are not included in this repository.

## Choose a direction

| Question | Experiments | What we learned |
|---|---|---|
| Which early changes helped? | [Scene rendering and exposure](history.md#scene-rendering-and-exposure) | Reusing the scene, counting exposure in tiles and drawing directly reduced GPU time from 3.33–3.35 to 2.85 ms per target frame at 4K. |
| Did SDL3 affect power? | [CPU and SDL](history.md#cpu-and-sdl) | Both SDL builds regressed with the older color conversion. Restoring the shader removed the regression. |
| Which graphics changes preserved color? | [HUD and color](history.md#hud-and-color) | E22 avoided depth and stencil transfers. E25 improved agreement with OpenGL, but cost another 0.48 GPU watts. |
| What happened in particular scenes? | [Camera cuts, input and menus](history.md#camera-cuts-input-and-menus) | E31c saved about 0.91 W while the round-end panel was on screen. |
| Can the renderer do less work per draw? | [State reuse](trials.md#state-reuse) | Individual changes were small. E40 also changed the picture. |
| Can display synchronization cut kernel CPU use? | [Frame scheduling](trials.md#frame-scheduling) | Yes, at a latency cost. In a separate four-block check E50 saved 4.45 W but added 4.94 ms against E31c. |
| Does less memory traffic save energy? | [Memory and exposure](trials.md#memory-and-exposure) | Check frames shown as well as watts. E61 saved power but presented fewer frames. |
| Which combination held up? | [CPU work and deadlines](trials.md#cpu-work-and-deadlines) | E91 saved power across repeated comparisons with little change in delay. |
| What still needs testing? | [Follow-ups to E91](trials.md#follow-ups-to-e91) | E117 reused shader inputs on 64.7% of draws. The power difference needs an independent repeat. |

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
