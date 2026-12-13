# Early renderer experiments

[Experiment guide and latest results](README.md) · [100 follow-up trials](trials.md)

These M1 Max studies used different controls and displays. Compare within each
experiment. Most early runs used an external 4K 60 Hz display at a 120 fps cap.
The internal display ran at 120 Hz. Whole-system power excludes the external monitor.

## Scene rendering and exposure

| Trial | Change | Result |
|---|---|---|
| E1 | Reuse the scene for bloom | 3.063 ms of GPU time per target frame at 4K |
| E2 | Compute exposure on the GPU | 3.555 ms |
| E3 | Count exposure in tiles | 3.036 ms |
| E4 | Draw the composite directly into the display buffer | 2.921 ms |
| E5 | Combine scene reuse, tiled metering and direct output | 2.85 ms, down from 3.33–3.35 ms for the initial Metal control |
| E6 | Sum exposure in one dispatch | GPU time fell 3.3%. Power remained within noise. |
| E7 | Limit the display pool to two buffers | No clear power benefit. Kernel CPU use remained high. |
| E8 | Compare direct output with an offscreen target in the same frame | Exact match in this diagnostic. |

E1 through E4 each have a single 4K reading in this comparison.

## CPU and SDL

| Trial | Change | Result |
|---|---|---|
| Four-pixel reads | Read four neighboring texels at once for exposure | GPU time fell 1.36%. Whole-system power did not improve. |
| Draw-state reuse | Avoid repeating setup and pipeline selection in one pass | 2.45% fewer CPU instructions. The power saving did not repeat. |
| E11 | Use utility scheduling priority | No consistent saving. The worst frame took longer. |
| E12 | Skip loading bloom color that will be overwritten | No repeatable saving. |
| E13 | Single-thread the material system | Images diverged under automatic exposure. |
| E14 | Reuse finished vertex and index buffers | No clear power benefit across both orders. |
| E15 | Wait on events in worker threads | Fewer wakeups. Power moved in opposite directions in replay and live play. |
| E16 | Run SDL3 through the SDL2 compatibility library | Mean paired power difference under 0.01 W. |
| E17 | Rebuild with legacy SDL2 and native SDL3 | Both used about 0.8 W more GPU power with an older sRGB shader. |
| E18 | Restore E5's shader libraries | Both SDL builds matched E5 in the seeded comparison. |

## HUD and color

| Trial | Change | Result |
|---|---|---|
| E19 | Sum tile counts in one GPU dispatch | GPU time fell in seven of seven pairs. No consistent power saving. |
| E20 | Drop depth and stencil from three smaller bloom passes | No repeatable gain. |
| E21 | Skip repeated clears when the values are already correct | Difference smaller than the spread of the E18 repeats. |
| E22 | Keep the HUD pass color-only until depth or stencil is needed | GPU power fell 4.0% on the external screen and 5.5% on the internal panel. |
| E23 | Cache shader lookups | Game CPU power fell 4.1%. Whole-system power was unchanged. |
| E24 | Combine E22 and E23 | CPU power fell but GPU power increased. Whole-system results differed by display. |
| E25 | Match the GPU's sRGB rounding with lookup tables | Exact match against OpenGL rose from 99.482% to 99.897%. GPU power rose 0.48 W. |
| E26 | Reduce the number of table comparisons | Matched the E25 color checks but remained slower than E18 in a blended-draw microbenchmark. |
| E27 | Limit the lookup cache to the scene | 4.07% fewer CPU instructions. No whole-system saving. |

## Camera cuts, input and menus

| Trial | Change or question | Result |
|---|---|---|
| E28 | Check light halos after a camera cut | A Metal visibility query could arrive one frame later. Settled halos matched visually. |
| E29 | Poll input after the frame limiter waits | Modeled response improved by about 6.3 ms in one replay. Live input latency was not measured. |
| E30 | Copy fewer shader registers on eligible draws | Fewer instructions, no consistent whole-system saving. |
| E31c | Avoid redundant work on the round-end panel while preserving color conversion | With the panel visible, power fell from 25.04 to 24.13 W on the internal display. |
| E32 | Merge a clear with the first scoreboard stencil draw | One pair dominated the apparent 0.47 W saving. A repeat is needed. |
