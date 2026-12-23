# Half-Life 2 performance

[Back to the renderer](../README.md#performance) · [Game settings](../games/README.md)

## M5 MacBook Air at 4K

Two Metal play sessions used a 3840 × 2160 game picture on a 120 Hz display. These are observations from play before the shader list expansion. They include startup, loading, shader compilation and any stalls recorded in the reporting intervals. The sessions did not record wattage and had no OpenGL control.

| Session | Intervals | Median presented/s | Overall presented/s | Mean frame start to presentation |
|:---|---:|---:|---:|---:|
| 1 | 433 | 120.0 | 104.9 | 9.5 ms |
| 2 | 235 | 120.0 | 115.4 | 8.5 ms |

Each interval lasted about ten seconds. The overall rate divides the count of presented frames by the sum of the reported durations. The median gives every interval the same weight. It can stay at 120 even when a loading pause lowers the overall rate.

Delay is the mean of the interval averages weighted by the count of timed frames. The timer runs from the start of a frame to Metal's presentation timestamp. It excludes input sampling and display scanout. The renderer rounds interval lengths and means before reporting them.

### Coast power on the Air

On December 18, 2026, a packaged build loaded the same `d2_coast_07` save
at 3840 × 2160 on a 120 Hz display. The test used a 100.68° field of view,
trilinear filtering and a lit flashlight with suit drain disabled.

| Frame cap | Timing | Minutes | Presented/s | Delay | GPU | Whole Mac |
|---:|---|---:|---:|---:|---:|---:|
| 120 | V-Sync | 24 | 115.0 | 15.2 ms | 2.23 W | 14.04 W |
| 120 | Low Latency | 24 | 120.0 | 8.1 ms | 1.98 W | 13.51 W |
| 60 | Low Latency | 20 | 60.1 | 12.9 ms | 0.86 W | 9.78 W |

Each row is one launch. Starting temperatures varied from 34.4 to 45.0 °C.
The cap had the largest effect here. Low Latency uses V-Sync off. The
difference between timing modes at 120 applies to this scene and machine.
The two earlier play sessions above had no power readings.

## M1 Max replay comparison

Six recordings ran at 3024 × 1898 on the built-in display with a 120 fps cap and vsync off. Each pair replayed the same route on OpenGL and Metal, with 30 seconds of measurement per run. The first two pairs on each map used opposite renderer orders. These measurements used the original bloom and exposure path, before the new video defaults.

| Map | Pairs | OpenGL GPU ms | Metal GPU ms | OpenGL GPU W | Metal GPU W | OpenGL Mac W | Metal Mac W |
|:---|---:|---:|---:|---:|---:|---:|---:|
| City 17 street (`d3_c17_09`) | 2 | 4.13 | 2.69 | 2.84 | 2.58 | 26.05 | 24.01 |
| City 17 courtyards (`d3_c17_10a`) | 2 | 4.03 | 2.48 | 2.66 | 2.29 | 24.99 | 22.70 |
| Canals (`d1_canals_11`) | 3 | 4.46 | 2.57 | 2.78 | 2.65 | 25.39 | 25.33 |
| Ravenholm (`d1_town_02`) | 2 | 4.16 | 2.79 | 2.85 | 2.68 | 26.37 | 25.11 |
| Coast road (`d2_coast_10`) | 2 | 4.67 | 2.62 | 2.81 | 2.69 | 29.38 | 27.82 |
| Citadel (`d3_citadel_04`) | 2 | 3.96 | 2.63 | 2.72 | 2.46 | 24.97 | 23.08 |
| **All pairs** | **13** | **4.25** | **2.63** | **2.78** | **2.56** | **26.13** | **24.72** |

Each pair has equal weight. All 13 pairs count, including the unusually high first Metal reading on Canals (26.73 W, followed by 24.51 and 24.76 W). The cause of the spike is unknown. Counting only the first two pairs on every map gives 26.18 W for OpenGL and 24.72 W for Metal.

GPU time per target frame is process GPU time per second divided by 120. Mac power includes the entire computer. The engine started frames at 119.86/s on OpenGL and 119.95/s on Metal on average. This counter uses the main thread's event loop. It cannot tell how many pictures reached the screen. Frame spacing also varied with how the app was launched.

## Bloom and automatic exposure

Four more pairs compared two Metal paths. The launcher now selects `mat_metal_scene_bloom 2`. It reuses the CS:S path for bloom and automatic exposure. This comparison kept the meter stride at one.

| Map | Pair | Original path | Current path | Whole-Mac saving |
|:---|---:|---:|---:|---:|
| City 17 street | 1 | 23.87 W | 22.85 W | 1.02 W |
| City 17 street | 2 | 23.72 W | 22.76 W | 0.96 W |
| Coast road | 1 | 27.86 W | 27.02 W | 0.84 W |
| Coast road | 2 | 27.80 W | 27.08 W | 0.72 W |

These four pairs are separate from the OpenGL comparison. The two maps do not establish a saving across the entire campaign. A separate exposure check found the same counts in all 33,774 comparisons.
