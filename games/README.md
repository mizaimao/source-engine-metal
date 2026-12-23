# Game targets

[Build and run](../README.md#building) · [Shader porting notes](../shaders/PORTING.md)

## Graphics controls

The launcher applies the initial video configuration only to a fresh profile.
Subsequent launches preserve the saved choices. The frame cap lives in
`video/fps-limit.txt` under the output directory. Change it in the main menu.

| Control | Behaviour |
|---|---|
| Frame timing | Low Latency keeps V-Sync off. V-Sync waits for the display. Both retain the selected frame cap. |
| Filtering | Up to 16× on mipmapped textures. Trilinear and anisotropic sampling stay separate. |
| Antialiasing | Off, Valve AA or FXAA. Both filters run on the scene before the HUD. These are single-sample render targets. |
| Bloom | The checkbox controls the saved post-processing setting. The result depends on the scene and HDR. |
| CS:S fog | Distance fog on the 18 official maps. Classic uses view depth. Restart after changing this option so the shader interface and fog constants change together. |
| HL2 field of view | Starts at 90°. Valve's original value is 75°. Zoom and scripted cameras may override it. Moving the slider applies immediately, including if the dialog is later cancelled. |

### Shared rendering

The Metal backend keeps a visibility query from clearing a previous result
when counting stops. This fixed a lamp that disappeared every fourth
frame in an HL2 check. A separate change keeps late GPU and display callbacks
from accessing freed state during shutdown. A black scene clear can now open
the sRGB view directly, reducing later per-draw colour conversions.

The game patches are applied in numeric order **for one target only**.
Each `0037-world` sets up fog, near clipping and additive sprites.
Each `0038-video` supplies the game's Advanced Video layout, post-processing
and font choices. CS:S `0039` addresses flashlight lighting on faces.
HL2 `0039` adds fog values to both game libraries and updates reflections.
Shared patch `0038` lists the usable fullscreen height on MacBooks with a camera cutout.
Each game's `0040` updates the frame timing menu. CS:S `0041` counts queued audio once.
Its `0042` adjusts reload cues for the SG552, Glock, Dual Elites, M4A1 and M249
when the model and event match. HL2 `0041` limits extra boost torque when
an axle spins faster than the vehicle. The HL2 shader files override the common shaders after the radial fog patch.

The 64-bit detail sprite change uses the four-pointer copy and indexed
reads in [Valve's Source SDK 2013](https://github.com/ValveSoftware/source-sdk-2013/blob/0759e2e8e179d5352d81d0d4aaded72c1704b7a9/src/game/client/detailobjectsystem.cpp).
Both public targets initialize unused entries in a partially filled group.
The tested HL2 package predates this extra CS:S guard.
The [upstream notices](../notices/) apply. This release contains source,
patches and lists of shader and pipeline keys. It contains no retail
game data or compiled shader libraries.

## What was checked

- Both patch sets applied to clean upstream checkouts. Five changed CS:S
  source files and three HL2 files compiled on Apple silicon with
  the existing game build flags. These checks stop before linking.
- CS:S Classic, CS:S Distance and HL2 shader sets prepared successfully.
  Every listed pipeline references two listed programs. The HL2 list
  includes 148 additional keys from play and campaign checks.
- The HL2 set covers all 1,475 distinct pipelines recorded across 69 maps.
  Low and Medium settings and a station scene in the packaged build needed
  no shader compilation during play. A new scene can still need a pipeline.
- The unchanged launcher was checked with a stand-in executable for first launch,
  saved settings, fog selection, cap changes and mismatched output folders.
  These checks do not establish a full playthrough or benchmark of this
  source distribution.

### Known limits

A scripted live shader-detail change on CS:S Port stalled in an earlier
test. A later run completed. HL2 flashlight shadows may need a restart
after switching from Medium to High. For CS:S use a local server with
the matching libraries. No compatibility with online servers is claimed.
