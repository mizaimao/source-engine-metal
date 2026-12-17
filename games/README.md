# Game targets

[Build and run](../README.md#building) · [Shader porting notes](../shaders/PORTING.md)

## Graphics controls

The launcher applies the initial video configuration only to a fresh profile.
Subsequent launches preserve the saved choices. The frame cap lives in
`video/fps-limit.txt` under the output directory. Change it in the main menu.

| Control | Behaviour |
|---|---|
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
The HL2 shader files override the common shaders after the radial fog patch.

The 64-bit detail sprite change uses the four-pointer copy and indexed
reads in [Valve's Source SDK 2013](https://github.com/ValveSoftware/source-sdk-2013/blob/0759e2e8e179d5352d81d0d4aaded72c1704b7a9/src/game/client/detailobjectsystem.cpp).
Both public targets initialize unused entries in a partially filled group.
The tested HL2 package predates this extra CS:S guard.
The [upstream notices](../notices/) apply. This release contains source,
patches and lists of shader and pipeline keys. It contains no retail
game data or compiled shader libraries.

## What was checked

- Both patch sets applied to clean checkouts of the pinned upstream revision.
  The changed graphics units in the two macOS build configurations compiled
  in 23 CS:S and 30 HL2 compiler invocations. The empty shader backend is
  outside those builds.
- The shader sources and lists for CS:S Classic, CS:S Distance and HL2
  matched the respective tested packages byte for byte. Those packages
  also contained game-specific changes outside this renderer.
- The HL2 set covers all 1,475 distinct pipelines recorded across 69 maps.
  Low and Medium settings and a station scene in the packaged build needed
  no shader compilation during play. A new scene can still need a pipeline.
- The launcher was checked with a stand-in executable for first launch,
  saved settings, fog selection, cap changes and mismatched output folders.
  These checks do not establish a full playthrough or benchmark of this
  source distribution.

### Known limits

A scripted live shader-detail change on CS:S Port stalled in an earlier
test. A later run completed. HL2 flashlight shadows may need a restart
after switching from Medium to High. For CS:S use a local server with
the matching libraries. No compatibility with online servers is claimed.
