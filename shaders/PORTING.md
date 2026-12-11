# Source shader programs in Metal

The filename is the lowercase program label used by ToGL. The device selects the vertex and
pixel programs, their static and dynamic combinations, and the render state for the pipeline.
A missing program or failed compilation skips that draw and records its label.

The upstream HLSL lives in `materialsystem/stdshaders/`. Keep the combination ranges and
register assignments in sync with its generated headers. Shared include files in this directory
define the vertex layout, constants, sampler conversions and feature flags.

`tools/precompile.py` expands the program combinations from `precompile-list.txt`. The
renderer reads their libraries from `compiled/`. The vertex stage disables fast math and the
pixel stage enables it. The warm and pipeline lists describe combinations seen in CS:S.
