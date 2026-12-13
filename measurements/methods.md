# Study labels and methods

Join the tables by **study and run**. A run name can recur in another study.
The last number in a run label denotes the variant. The label 31 denotes E31c.
A blank field means unavailable or inapplicable. The tables preserve original
precision up to seven decimal places. Sampling error is much larger.

## Main studies

| Study | Comparisons | Timed | Image launches |
|---|---|---:|---:|
| s33 | E33–E42 vs E22 | 64 | 24 |
| s43 | E43–E52 vs E31c | 64 | 24 |
| r43 | Image repeats for scheduling trials | 0 | 8 |
| direct | Four rotated blocks of E31c, E42, E49 and E50 | 16 | 0 |
| s53 | E53–E72 vs E31c | 104 | 44 |
| pack | Packaging check with three copies of E31c, E72 and E61 | 20 | 1 |
| s73 | E73–E92 vs E31c and E61 | 119 | 39 |
| r73 | Fresh E31c, E61, E82 and E91 readings | 10 | 0 |
| s94 | E94–E133 vs E31c and E91, including 30 E91 comparisons | 208 | 86 |
| r94 | Fresh E31c, E91, E103 and E110 readings | 8 | 0 |
| r111 | Automatic exposure repeats | 0 | 3 |

The three E31c copies in the packaging check had the same contents.
A was in the original directory, B used the same application bundle layout as
the candidates and C used a directory without the application suffix. X was E72
and Y was E61. The single image launch warmed B. E93 has no renderer measurements.

During s73 the decision to stop seven trials after three timing blocks was made
after seeing results. Five affected readings were replaced. The table uses the
corrected data, including the two new bracketing controls. The five superseded
readings are excluded. The fresh r73 checks are separate. The total, including
those five readings, was 173 launches.

In s94 each candidate ran twice in reversed order. A candidate that saved power
in neither run against either reference stopped there. The remaining 32 ran
twice more with different neighbors. All 40 kept their image checks. The
screen required mean savings of at least 0.30 W vs E31c and 0.10 W vs E91,
at least three wins in four against each, and both confirmation wins vs E91.
It allowed up to 0.15 ms extra delay and one fewer presentation per second.
Image differences, skipped draws and the absolute engine rate were checked
separately. Testing many candidates makes small apparent gains likely by chance.
The separate r94 and r111 checks bring that study to 305 launches.

## Reading the CSVs

- In [runs](runs.csv), system, CPU, GPU, memory (DRAM) and process power are in
  watts. The component counters do not sum to whole-system power. CPU percentages
  refer to one core. Instructions and cycles are billions per second for the
  game. GPU time is process GPU time per target frame at the 120 cap.
- Presentation time in milliseconds averages the interval from frame start
  to the reported presentation, weighted by frames shown. Displayed per second
  counts presentations. A 120 fps cap does not guarantee 120 presentations.
  Draws, skipped draws, runtime shader and pipeline builds, fallback events and
  reused uploads are counts. The upload counter exists only in applicable trials.
- In [pairs](pairs.csv), subtract the mean of the two indicated controls from
  the candidate. For the second comparison use the single secondary reference
  instead. A secondary reference pointing to itself only uses the first comparison.
  The direct, packaging and independent repeats have their own orders in the logs.
- In [comparisons](comparisons.csv), n counts comparisons. Lower system W counts
  strict power wins. Each change is the mean of paired differences, calculated
  before rounding. Estimate millijoules per presentation as 1,000 times watts
  divided by presentations per second for each launch before subtracting controls.
- In [captures](captures.csv) and [images](images.csv), fx means fixed exposure
  and au means automatic. The capture labels are independent of the timing order.
  Each six-tick set covers 34,437,312 pixels at 3024 x 1898. The uhd comparisons
  use 49,766,400 pixels at 3840 x 2160. For each pixel take the largest absolute
  channel change on an eight-bit scale. Changed, over1 and over8 count pixels above
  zero, one and eight. Max is the largest such change. A reference prefixed s94
  uses an earlier capture from that study. The release, repeat and legacy rows
  isolate game-code changes with the new renderer twice and the old renderer once.

## Earlier sessions

The [earlier runs](earlier-runs.csv) use the same units. Some early records only
preserve the range of interval means. These appear under min and max interval,
separate from full-run means. Compare builds within the same session.

| Session | Workload |
|---|---|
| scene-2160, scene-1440 | M1 Max, 4K or 2560 x 1440. Initial bloom, exposure and output trials. |
| GL-M1 | M1 Max, external 4K 60 Hz, four pairs. OpenGL and E22, same build. |
| GL-M5 | M5 Air, external 120 Hz, 4K game image. Three blocks of OpenGL, E5, E22 and a separate traced E22. Use plain E22 for the main comparison. |
| M1-external, M5-external | Separate 4K sessions at 60 and 120 Hz respectively. Other processes make M5 CPU and whole-system readings approximate. |
| meter, bloom, clears, HUD, cache, both, colour | M1 Max external 4K 60 Hz. E19, E20, E21, E22, E23, E24 and E25. A clock suffix denotes a separate run with GPU frequency sampling. An internal suffix denotes the 120 Hz internal display. |
| registers | M1 Max internal display. E30 reduced the number of shader registers copied for eligible draws. The process used fewer instructions but whole-system power did not fall consistently. |
| panel-4K, panel-internal, panel-scoreboard | Paused scene with results panel or scoreboard visible. Rows are windows in one process, unlike the replay runs. E32 merged a clear with the first stencil draw. Its apparent 0.47 W scoreboard gain was dominated by one pair. |

Two diagnostics answer different questions. E28 checked light halos after a camera
cut. A query result could arrive a frame later on Metal, and the settled halos
matched visually. E29 moved input polling past a wait. Its estimated response
opportunity improved by about 6.3 ms in one playback test. Live input delay
was not measured.
