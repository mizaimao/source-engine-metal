# 100 renderer trials

[Experiment guide and latest results](README.md) · [Earlier experiments](history.md)

The tables show initial results on the M1 Max internal 120 Hz display. Compare
each change with the control named above its table. E93 has no renderer results.

- **Lower W / pairs** counts how often the trial used less whole-system power.
- Negative watts and milliseconds are better. Positive **shown/s** means more presentations per second.
- **Fixed px** and **Auto px** count differing pixels in six frames at fixed and automatic exposure.
  Each set covers 34,437,312 pixels. The table reports the larger difference against two
  reference captures. A dash means that capture was omitted. Small changes also
  occurred between repeats of the same build.

## State reuse

The control was E22. E42 synchronized the display layer while the game kept vsync off.

| Trial | Change | Lower W / pairs | Mac W change | Delay change, ms | Shown/s change | Fixed px | Auto px |
|---|---|---:|---:|---:|---:|---:|---:|
| E33 | Reuse the viewport, scissor, culling, bias, blend and depth state when the complete draw state repeats | 2/4 | -0.028 | +0.017 | +0.03 | 0 | 10 |
| E34 | Suppress rebinding a texture or sampler already in the correct fragment slot | 1/4 | +0.147 | +0.008 | +0.29 | 0 | 10 |
| E35 | Reuse the vertex streams and vertex field descriptions separately | 1/4 | +0.067 | -0.022 | -0.04 | 0 | 10 |
| E36 | Update only the offsets when the same constant buffer stays bound | 1/4 | +0.127 | -0.007 | -0.38 | 0 | 10 |
| E37 | Reuse the preceding constant allocation after comparing all 4,912 bytes including the clip and alpha values | 1/4 | +0.079 | -0.059 | -0.40 | 0 | 10 |
| E38 | Cache the last complete pipeline key and avoid redundant pipeline binds | 1/4 | +0.021 | +0.078 | -0.60 | 0 | 10 |
| E39 | Combine E33 through E38 | 2/4 | -0.036 | -0.005 | -0.71 | 0 | 10 |
| E40 | Start an sRGB pass on the first eligible translucent HUD draw in a pass using a non-sRGB target | 0/4 | +0.066 | -0.053 | +0.47 | 124,279 | 157,006 |
| E41 | Give the display one 250 microsecond sleep request when two drawables are outstanding before direct composition | 0/4 | +0.259 | +0.104 | +2.31 | 0 | 10 |
| E42 | Synchronize the display layer while retaining the direct path and the game's 120 fps cap | 4/4 | -4.356 | +6.183 | +8.64 | 0 | 10 |

## Frame scheduling

The control was E31c. These trials explored the delay that came with E42.

| Trial | Change | Lower W / pairs | Mac W change | Delay change, ms | Shown/s change | Fixed px | Auto px |
|---|---|---:|---:|---:|---:|---:|---:|
| E43 | Send the scene to the GPU before the final composite and HUD | 2/4 | +0.049 | +0.127 | -1.27 | 0 | 0 |
| E44 | Allow one outstanding GPU frame submission instead of two | 2/4 | +0.143 | +0.021 | -0.47 | 0 | 0 |
| E45 | Count exposure in 256 x 8 tiles, eight columns per lane | 1/4 | +0.112 | -0.079 | +0.34 | 0 | 0 |
| E46 | Count exposure in 256 x 1 tiles with one 32-lane group and no shared subtotal barrier | 0/4 | +0.336 | -0.081 | +0.89 | 10 | 0 |
| E47 | Combine E39 state reuse with the original constant upload, removing the 4,912-byte comparison | 1/4 | +0.097 | -0.017 | -0.92 | 0 | 0 |
| E48 | Start frames 4.5 ms before a refresh predicted from the display link, ordinary presentation | 2/4 | +0.070 | -0.036 | -0.51 | 0 | 0 |
| E49 | Use E48 timing with E42 display synchronization | 4/4 | -4.336 | +6.376 | +11.39 | 0 | 0 |
| E50 | Use E42 synchronization and time starts from the previous presentation | 4/4 | -4.466 | +5.082 | +2.98 | 10 | 10 |
| E51 | Use E42 synchronization with two display buffers instead of three | 4/4 | -4.265 | +5.759 | +5.20 | 18,424 | 0 |
| E52 | Combine E49 timing and synchronization with E43's earlier GPU submission | 4/4 | -4.388 | +6.379 | +10.96 | 0 | 0 |

## Memory and exposure

The control was E31c. A separate packaging check also found fewer presentations with E61.

| Trial | Change | Lower W / pairs | Mac W change | Delay change, ms | Shown/s change | Fixed px | Auto px |
|---|---|---:|---:|---:|---:|---:|---:|
| E53 | Discard prior color only for the full opaque scene and bloom composite | 0/4 | +0.092 | +0.052 | -0.18 | 0 | 0 |
| E54 | Discard prior color for a scaled or format-converting copy that fills its entire destination | 0/4 | +0.160 | +0.040 | -0.58 | 0 | 10 |
| E55 | Combine both load rules and reuse the two level-zero copy samplers | 0/4 | +0.146 | +0.005 | -0.48 | 0 | 0 |
| E56 | Meter the same pixels with 16 x 16 threads covering 64 x 16 pixels | 1/4 | +0.099 | +0.070 | -1.10 | 0 | 0 |
| E57 | Each of 256 threads meters an adjacent 2 x 2 block instead of four separated pixels | 0/4 | +0.131 | +0.208 | -1.19 | 0 | 10 |
| E58 | Count eight pixels per lane and combine nonempty group totals directly in the result | 1/4 | +0.146 | +0.044 | -0.69 | 0 | 0 |
| E59 | Combine adjacent 2 x 2 reads with one atomic addition per nonempty group | 0/4 | +0.147 | +0.084 | -0.80 | 0 | 0 |
| E60 | Combine E55 with E59 to reduce memory transfers and GPU work | 1/4 | +0.167 | -0.010 | -0.36 | 0 | 0 |
| E61 | Combine E47 with a larger verified shader lookup cache | 4/4 | -0.180 | +0.046 | -1.52 | 10 | 0 |
| E62 | Request write-combined memory for staging buffers and new per-draw data | 2/4 | -0.009 | -0.039 | -1.38 | 0 | 0 |
| E63 | Combine E60 and E61 | 4/4 | -0.170 | +0.048 | -1.51 | 0 | 0 |
| E64 | Use the existing engine path for drawing on the main thread at the 120 fps cap | 0/4 | +0.297 | -0.042 | -1.03 | 0 | 0 |
| E65 | Add full-key sampler and pipeline caches to E61 | 4/4 | -0.229 | +0.196 | -2.16 | 0 | 0 |
| E66 | Combine E60 and E65 | 3/4 | -0.173 | +0.126 | -2.39 | 0 | 0 |
| E67 | Try E66 on the engine’s main-thread material path | 1/4 | +0.016 | +0.062 | -3.13 | 0 | 0 |
| E68 | Stop the diagnostic display-link wakeups with game vsync off. Keep presentation timestamps | 1/4 | +0.117 | +0.161 | -1.23 | 0 | 0 |
| E69 | Send each drawable to Metal from the scheduled callback | 1/4 | +0.107 | +0.038 | -0.11 | 0 | 0 |
| E70 | Send each drawable from the completed callback. Keep the same swap count rules | 4/4 | -0.198 | +1.876 | -11.37 | 0 | 0 |
| E71 | Request utility priority for the render worker alone during the replay | 0/4 | +0.179 | +0.009 | +0.40 | 0 | 0 |
| E72 | Request utility priority on the engine thread at the existing 120 fps limiter | 2/4 | +0.070 | +0.032 | -0.28 | 0 | 0 |

## CPU work and deadlines

The control was E31c. E91 saved 0.401 W in this screen. In 30 later comparisons it saved 0.320 W on average.

| Trial | Change | Lower W / pairs | Mac W change | Delay change, ms | Shown/s change | Fixed px | Auto px |
|---|---|---:|---:|---:|---:|---:|---:|
| E73 | E31c with two verified shader entries per bucket. No draw state reuse | 1/3 | +0.013 | -0.107 | +0.32 | 0 | - |
| E74 | E61 copies 64 of 256 vertex registers for reviewed rigid programs. All other programs keep the full block | 4/4 | -0.319 | -0.031 | -1.00 | 0 | 10 |
| E75 | E61 updates only the fixed draw settings that changed when a full state comparison misses | 3/4 | -0.252 | +0.041 | -1.59 | 10 | 10 |
| E76 | E61 skips a nested autorelease pool for an unchanged pass and avoids texture queries on normal draws | 2/3 | +0.027 | +0.016 | -1.31 | 0 | - |
| E77 | E61 records each shared buffer’s address and length at allocation for subsequent uploads | 2/3 | -0.065 | -0.017 | -1.18 | 0 | - |
| E78 | E61 checks the complete sampler settings per slot before another map lookup | 4/4 | -0.226 | +0.050 | -1.08 | 0 | 10 |
| E79 | E61 with the five changes in E74 through E78 | 4/4 | -0.360 | +0.052 | -1.56 | 0 | 10 |
| E80 | E79 with the pipeline and sampler caches from E65 | 4/4 | -0.393 | -0.083 | -1.04 | 0 | 10 |
| E81 | E61 with one atomic sum per nonempty 128 x 8 exposure tile and no second reduction | 4/4 | -0.306 | +0.064 | -1.65 | 0 | 10 |
| E82 | E61 gathers four adjacent samples per channel for each full 2 x 2 area. Edges use individual reads | 4/4 | -0.267 | +0.097 | -1.35 | 0 | 10 |
| E83 | E61 with E55’s guarded color load skips and reuse of copy samplers | 4/4 | -0.191 | -0.044 | -0.61 | 0 | 10 |
| E84 | E80 with E81’s meter and E83’s full-overwrite path | 2/3 | -0.093 | -0.038 | -1.72 | 0 | - |
| E85 | E61 waits up to 150 microseconds for a returned drawable if both are outstanding at the composite | 4/4 | -0.203 | +0.150 | -0.36 | 0 | 10 |
| E86 | E85 with a 400 microsecond limit | 2/3 | +0.000 | +0.470 | +0.20 | 0 | - |
| E87 | E86 also submits existing GPU work before waiting for a drawable | 1/3 | -0.017 | +0.011 | +3.54 | 0 | - |
| E88 | E79 with the E85 drawable wait | 4/4 | -0.239 | +0.085 | +0.04 | 0 | 10 |
| E89 | E61 sleeps to an absolute frame deadline with mach_wait_until. Caps catch-up after a stall | 2/3 | +0.158 | -0.054 | -1.86 | 0 | - |
| E90 | E89 uses the engine’s existing timer for the deadline | 4/4 | -0.179 | +0.015 | -1.11 | 0 | 10 |
| E91 | E88 adds E90’s frame deadline | 4/4 | -0.401 | +0.058 | +0.10 | 0 | 10 |
| E92 | E84 adds E90’s frame deadline | 4/4 | -0.410 | +0.025 | -1.51 | 0 | 10 |

## Follow-ups to E91

The control was E91. E103 and E110 each won only one of two fresh pairs. E111’s initial image difference disappeared in two repeat captures.

| Trial | Change | Lower W / pairs | Mac W change | Delay change, ms | Shown/s change | Fixed px | Auto px |
|---|---|---:|---:|---:|---:|---:|---:|
| E94 | Go directly to the offscreen output path if both drawable slots are waiting | 3/4 | -0.128 | +0.066 | -2.44 | 0 | 0 |
| E95 | Cap the early wait for a returned drawable at 60 microseconds instead of 150 | 3/4 | -0.120 | -0.010 | -0.77 | 0 | 0 |
| E96 | Allow up to 350 microseconds to reuse the direct path | 0/2 | +0.390 | +0.094 | +1.64 | 0 | 0 |
| E97 | Wait up to 400 microseconds near the predicted display callback and 60 otherwise | 3/4 | -0.172 | -0.013 | -1.54 | 0 | 0 |
| E98 | Submit pending commands before the 150 microsecond wait so the GPU can begin | 2/4 | -0.052 | +0.059 | -1.10 | 0 | 0 |
| E99 | Allow the limiter to recover at most one quarter frame after a late start | 2/4 | -0.030 | +0.035 | -0.29 | 0 | 0 |
| E100 | Limit catch-up to one half frame | 2/4 | +0.122 | +0.232 | -2.04 | 0 | 0 |
| E101 | Permit 1.5 frames of catch-up before resuming the normal schedule | 2/4 | -0.077 | +0.080 | -0.83 | 0 | 0 |
| E102 | Wait on the renderer clock in place of returning the deadline to the engine | 0/2 | +0.070 | +0.070 | -2.31 | 0 | 0 |
| E103 | Use a quarter-frame recovery budget while a drawable is outstanding and a full frame otherwise | 3/4 | -0.193 | -0.060 | +0.53 | 0 | 0 |
| E104 | Remove E91's short copy for programs with a known short register range | 0/2 | +0.085 | +0.019 | -0.12 | 0 | 0 |
| E105 | Remove E91's property-by-property updates when fixed state changes | 3/4 | -0.105 | +0.049 | -0.64 | 0 | 0 |
| E106 | Remove the hot encoder shortcut, texture descriptor shortcut and lazy format query together | 2/4 | -0.053 | -0.056 | +0.31 | 0 | 0 |
| E107 | Revert cached buffer mapping and length for each allocation | 2/4 | +0.002 | +0.080 | -0.27 | 0 | 0 |
| E108 | Remove the last sampler shortcut for each texture slot | 1/4 | +0.050 | -0.015 | -0.18 | 0 | 0 |
| E109 | Check a second entry if the first library key collides, verifying both names and flags | 2/4 | +0.117 | -0.011 | -0.07 | 0 | 0 |
| E110 | Use 4,096 slots and mix more address bits for library lookups | 4/4 | -0.268 | +0.034 | -0.82 | 0 | 0 |
| E111 | Reuse pipeline map entries on exact key matches | 3/4 | -0.172 | +0.006 | -0.25 | 0 | 10,174 |
| E112 | Add a shared sampler map shortcut after the per-slot check | 0/2 | +0.245 | +0.040 | -0.92 | 0 | 0 |
| E113 | Combine pipeline and sampler lookup shortcuts | 3/4 | -0.125 | +0.006 | -0.81 | 0 | 0 |
| E114 | Try the last transient allocation block first, then the original search | 3/4 | -0.220 | +0.235 | -2.08 | 0 | 0 |
| E115 | Pool transient allocations in 2 MiB blocks instead of 4 MiB | 2/4 | +0.003 | -0.041 | -0.30 | 0 | 0 |
| E116 | Use the CPU write-combined cache mode for transient GPU uploads | 3/4 | -0.133 | -0.125 | +0.30 | 0 | 0 |
| E117 | Reuse the last live constant range when all used registers and auxiliary fields match | 3/4 | -0.188 | -0.026 | -0.19 | 0 | 0 |
| E118 | Also skip both offset bindings when the previous constant range remains bound | 0/2 | +0.095 | +0.072 | -1.52 | 0 | 0 |
| E119 | Skip loading prior color for a guarded full-coverage scene composite | 0/2 | +0.375 | -0.001 | -0.37 | 0 | 0 |
| E120 | Skip loading prior color for a full-level copy into a compatible destination | 2/4 | -0.035 | -0.001 | -0.80 | 0 | 0 |
| E121 | Apply both full-overwrite rules and reuse eligible copy samplers | 3/4 | -0.115 | -0.011 | -0.29 | 0 | 0 |
| E122 | Sum exposure counts atomically in one pass with the original tile layout | 2/4 | -0.033 | -0.017 | -0.60 | 0 | 0 |
| E123 | Process aligned groups of four pixels per lane with texture gathers and explicit edges | 1/4 | +0.040 | +0.026 | -0.14 | 0 | 0 |
| E124 | Use 256 x 8 exposure tiles with atomic accumulation | 3/4 | -0.130 | +0.109 | -1.41 | 0 | 0 |
| E125 | Use 64 x 16 tiles and read adjacent 2 x 2 texels per lane with atomic accumulation | 2/4 | -0.020 | -0.065 | +0.24 | 0 | 0 |
| E126 | Combine gathered 2 x 2 exposure reads with a one-pass atomic total | 0/2 | +0.320 | +0.001 | -1.13 | 0 | 0 |
| E127 | Combine both guarded color loads, copy sampler reuse and atomic exposure | 3/4 | -0.087 | +0.048 | -0.85 | 0 | 0 |
| E128 | Add both map caches, load rules, copy samplers and atomic exposure to E91 | 3/4 | -0.135 | +0.050 | -0.93 | 0 | 0 |
| E129 | Wait only if using offscreen output and about to give up presenting, capped at 150 microseconds | 0/2 | +0.015 | +0.059 | -0.74 | 0 | 0 |
| E130 | Update the waiting count under the callback mutex and notify after unlock | 4/4 | -0.095 | -0.021 | -0.06 | 0 | 0 |
| E131 | Disable the statistics display link while retaining drawable callbacks and the limiter | 3/4 | -0.145 | -0.050 | +0.49 | 0 | 0 |
| E132 | Combine two-way library lookup, both map caches, last-block allocation and both load rules | 2/4 | -0.017 | -0.021 | -0.36 | 0 | 0 |
| E133 | Combine last-block allocation, constant and offset reuse, both load rules and half-frame recovery, dropping the per-slot sampler shortcut | 4/4 | -0.228 | +0.010 | -0.89 | 0 | 0 |
