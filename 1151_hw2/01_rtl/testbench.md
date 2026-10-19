# Full rendering testbench

## Merged handoff states (2026-10-19)

`SCREEN_CAPTURE` now issues the x write directly from `screen_x_result`, and
`WRITE_Y` uses the stable `screen_y_result`. The intermediate screen registers
and `WRITE_X` are removed. `WRITE_DONE` commits y while advancing the vertex
index/base, removing `NEXT_VERTEX`; each vertex now takes 11 cycles.
`BBOX_CAPTURE` initializes the first pixel from the combinational start results
and branches using `bbox_outside_result`, removing `PIXEL_INIT`; each triangle
now takes `25 + Nscan` cycles. `NEXT_TRIANGLE` still drains the last Frame write.

Vertex checks now run on the falling edge after both screen writes commit,
including the final vertex's direct transition to `HOLD` with zero triangles.
The registered bbox is checked on its first scan/drain edge, before the first
candidate or skipped triangle is consumed. The external stress bbox hook follows
that observation point. Golden/reference arithmetic is unchanged.

Local Icarus / C FP32 / behavioral DW runs passed p1-p4 in detailed mode and p2
in normal mode against the original assignment Frame goldens:

| Pattern | Previous cycles | Current cycles | Additional saved cycles |
|---|---:|---:|---:|
| p1 | 64,862 | 62,590 | 2,272 |
| p2 | 1,361,305 | 1,278,227 | 83,078 |
| p3 | 1,333,354 | 1,250,276 | 83,078 |
| p4 | 1,340,253 | 1,257,175 | 83,078 |

Each public run saves exactly `2*nvertex + ntriangle` cycles. The current
nonempty-input formula is `11*nvertex + 25*ntriangle + sum(Nscan) + 1`.
See [public results](../02_verify/build/state_handoff_public/results.json) and
[optimize_handoff_states.md](optimize_handoff_states.md) for timing and server commands.

All 111 directed/random/count-limit stress scenes passed, including 65,535
vertices and 65,535 triangles. Every scene's cycle delta matches
`2*nvertex + processed_triangles`, and candidate/write counts match the preceding
revision. Current RTL/TB hashes match both result sets; memory and FP helper
modules are unchanged. The known p140 FP32-reference numerical diagnostic remains
excluded; exact geometric coverage is zero, and its reference/input is unchanged.
See [stress results](../02_verify/build/state_handoff/results.json) and
[cycle/hash verification](../02_verify/build/state_handoff/verification.json).

This revision has not run with the course VCS/DW or SpyGlass installation.
The following sections retain results from earlier revisions.

## Five-cycle raw vertex reads (2026-10-19)

Raw vertex x/y/z reads now take five cycles instead of nine, reducing each
vertex from 17 to 13 cycles. `READ_X_WAIT` issues y, and `READ_X_CAPTURE`
captures x while issuing z. The new `check_vertex_read` monitor checks consumed
addresses, original x/y/z responses, read enables and completion of the previous
vertex's screen writes. The transform and screen write sequence is unchanged.

Local Icarus / C FP32 / behavioral DW regression passed p1-p4 in detailed mode
against the original assignment Frame goldens, plus p2 in normal mode:

| Pattern | Previous index-optimized cycles | Current cycles | Additional saved cycles |
|---|---:|---:|---:|
| p1 | 67,646 | 64,862 | 2,784 |
| p2 | 1,463,241 | 1,361,305 | 101,936 |
| p3 | 1,435,290 | 1,333,354 | 101,936 |
| p4 | 1,442,189 | 1,340,253 | 101,936 |

All 111 previously passing directed/random/count-limit stress scenes passed,
including 65,535 vertices and 65,535 triangles. Every scene's incremental cycle
saving was verified as `4 * nvertex`. The known p140 FP32-reference numerical
diagnostic was excluded; its exact geometric coverage is zero, and neither its
input/reference nor the coverage arithmetic was changed.

Current source hashes match both result sets; memory and FP helper modules also
match the preceding revision. See [public results](../02_verify/build/xyz_read5_public/results.json),
[stress results](../02_verify/build/xyz_read5/results.json), and
[cycle/hash verification](../02_verify/build/xyz_read5/verification.json).
The current nonempty-input cycle formula is
`13*nvertex + 26*ntriangle + sum(Nscan) + 1`.

This revision has not run with the course VCS/DW or SpyGlass installation.
The schedule and server commands are in [optimize_read_xyz.md](optimize_read_xyz.md).
The following sections retain results from earlier revisions.

## Five-cycle triangle index reads (2026-10-19)

The i/j/k index read sequence now takes five cycles instead of nine. The TB
checks issued addresses on the SRAM consumption edges and compares captured
responses with the original index snapshot separately; the active address may
already refer to the next response. Six screen-coordinate reads remain unchanged.

Local Icarus / C FP32 / behavioral DW regression passed public p1-p4 in detailed
mode, plus p2 in normal mode, against the original assignment Frame goldens:

| Pattern | Baseline cycles | Optimized cycles | Saved cycles |
|---|---:|---:|---:|
| p1 | 71,166 | 67,646 | 3,520 |
| p2 | 1,591,681 | 1,463,241 | 128,440 |
| p3 | 1,563,730 | 1,435,290 | 128,440 |
| p4 | 1,570,629 | 1,442,189 | 128,440 |

The 111 previously passing directed/random/count-limit stress scenes all passed
again, including 65,535 vertices and 65,535 triangles. Each scene's cycle delta
was checked against `4 * processed_triangles`; scenes with no triangles save zero.
The known p140 FP32-reference numerical diagnostic was excluded from this
regression; its input/reference and the coverage arithmetic were not changed.
Results and source hashes are recorded in
[public results](../02_verify/build/ijk_read5_public/results.json),
[stress results](../02_verify/build/ijk_read5/results.json), and
[cycle/hash verification](../02_verify/build/ijk_read5/verification.json).

This revision has not run with the course VCS/DW or SpyGlass installation.
Earlier cycle tables below describe the baseline implementation. The updated
schedule and server commands are in [optimize_read_ijk.md](optimize_read_ijk.md).

## Additional hidden-style stress suite (2026-10-19)

The user's VCS screenshots confirm public p1-p4 PASS in normal golden mode.
The new reproducible suite in [02_verify](../02_verify/README.md) runs the actual
RTL from reset to finish, with independent Python full-viewport expectations,
per-triangle covered counts, external bbox/screen checks and memory canaries.
Locally, 111 directed/random/count-limit scenes passed. An additional adversarial
thin outside triangle exposes a seven-pixel discrepancy between full-viewport
per-operation FP32 edge tests and the RTL's bbox rejection. Exact geometry covers
zero pixels in that scene; the official golden is unknown. See
[stress results](../02_verify/RESULTS.md) before claiming hidden correctness.
These new scenes have not yet run against the course VCS/DW installation.

## What the test covers

The normal mode waits for `finish`, then compares all 65,536 Frame words with
that pattern's assignment golden. A timeout or any mismatch causes `$fatal`.

The existing `+CHECK_VERTICES` flag now enables detailed checks for the entire
render, while retaining its name for command compatibility:

1. Check all vertices against independent FP32 view, projection, divide and
   viewport reference calculations. Check every SRAM write to `3*i` / `3*i+1`
   and preservation of the original z word.
2. Snapshot all input indices. At each `READ_I_ADDR`, require sequential
   `triangle_idx` and `triangle_base=3*triangle_idx`, then reset that triangle's
   read/scan monitors. Compare the three index captures with the input snapshot.
3. Check all six screen-coordinate `ADDR -> WAIT -> CAPTURE` sequences for
   every triangle, including counter reset between triangles and SRAM responses.
4. On the first scan/drain edge after `BBOX_CAPTURE`, capture the integer bbox
   bounds. Require exactly one scan
   initialization per triangle and the expected row-major coordinate sequence,
   inclusive endpoint and candidate count. Outside bboxes produce no candidates.
5. Check each candidate's integer-to-FP32 conversion and center `(x+0.5,y+0.5)`.
   Independently calculate the main area and three edge values using per-operation
   FP32 rounding, then compare coverage for both windings, inclusive edges and
   strict nonzero main area.
6. At each SRAM-consumption edge, check the Frame write against the previous
   candidate's independently calculated coverage. Require exact enable, order,
   address `256*y+x` and color `32'h000080FF`; uncovered/idle cycles must not write.
7. At `NEXT_TRIANGLE`, check all captured indices/coordinates, scan completion,
   total committed writes and the final coordinate count of 5. The last candidate's
   pending write commits on this edge. Then allow the next triangle to start.
8. Require `finish` only in terminal `HOLD`, after every triangle is complete.
   Require idle write ports and persistent `finish` during two additional cycles.
   Empty input and zero triangles must complete without triangle reads.
9. Recheck vertex/index memory preservation, final vertex/triangle index and base,
   cumulative scan/write counts, and all 65,536 Frame words against the independent
   reference image. Finally compare the same memory with the assignment golden.

Expected transformed coordinates use saved input data and SystemVerilog
`shortreal` helpers, not the DUT's DW instances. Expected triangle data comes
from the input index snapshot. The reference image accumulates coverage from
all triangles, preserving earlier covered pixels.

## Run on ADFP

Run from `1151_hw2/01_rtl`, where VCS can access the course DW library:

```sh
vcs -f rtl.f +PATTERN=p1 -full64 -R -debug_access+all +v2k -sverilog
```

For detailed checks, add `+CHECK_VERTICES`:

```sh
vcs -f rtl.f +PATTERN=p1 -full64 -R -debug_access+all +v2k -sverilog +CHECK_VERTICES
```

Change `p1` to `p2`, `p3` or `p4`. The default is `p1`. Both modes render the
whole scene and compare with golden. Frame initialization is excluded from the
reported render cycles; counting starts after matrix transmission. The timeout
is 100,000,000 cycles. Detailed mode prints progress every 1,000 vertices and
triangles, then ends with output similar to:

```text
PASS: all vertex transformations and SRAM writeback
vertices=<count> writes=<2 * count> cycles=<count> final_idx=<count - 1> final_base=<3 * (count - 1)>
PASS: all <count> triangles, <count> candidate pixels, <count> covered samples/writes
PASS: Frame SRAM reference image (65536 pixels checked)
PASS: cycles=<count>
```

## SRAM and completion timing

The DUT registers memory outputs on rising edges. SRAM consumes the old output
values on that same edge and sees newly registered outputs at the following
rising edge. The monitor therefore checks the previous candidate's write first,
then queues the current candidate's expectation.

```text
last PIXEL_SCAN edge: register the final candidate's write; enter NEXT_TRIANGLE
NEXT_TRIANGLE edge:   SRAM commits that write; advance triangle or enter HOLD
last triangle only:   finish rises after that edge's nonblocking updates
```

A skipped bbox also passes through `NEXT_TRIANGLE`, with no pending Frame write.
No candidate or row-transition cycles were added; each triangle has one
`NEXT_TRIANGLE` cycle for iteration and write completion.

## Verification limits

- The scanner reference captures the DUT's integer bbox bounds. It validates
  traversal, but does not independently prove all FP min/max and conversion bounds.
  Golden comparison validates the final public output separately.
- The FP32 arithmetic association is this implementation's choice. Local behavioral
  doubles do not establish exact Synopsys special-number behavior.
- Actual DW models, hidden patterns, SpyGlass and synthesized timing must be
  checked with the course tools. No vendor IP was downloaded.

## Full-render local validation (2026-10-19)

The actual RTL and SRAM models ran from reset through matrix input, all vertex
transformations, all triangle reads/scans/writes and `finish`. All four public
patterns passed detailed checks and exact comparison of every Frame word with
the assignment golden:

| Pattern | Triangles | Candidate pixels | Committed writes | Render cycles |
|---|---:|---:|---:|---:|
| p1 | 880 | 32,933 | 7,173 | 71,166 |
| p2 | 32,110 | 195,152 | 26,688 | 1,591,681 |
| p3 | 32,110 | 167,201 | 20,387 | 1,563,730 |
| p4 | 32,110 | 174,100 | 19,851 | 1,570,629 |

Nine additional complete scenes passed detailed checks and independent
Python-generated frame expectations: empty input, vertices with zero triangles,
a single covered pixel, multiple triangles with nonmonotonic/repeated indices,
both windings, overlap, collinear/repeated vertices, outside triangles, a final
outside triangle, zero dimensions, maximum 255x255 viewport, and 65,535 triangles.
The maximum-count case processed indices 0 through 65,534, read the final Index
word at address 196,604, committed 65,535 writes and finished in 2,031,637 cycles.
The final covered pixel and a skipped final triangle both drained/finished
correctly. A separate normal-mode run of the mixed scene also passed golden.

These local runs use temporary C native FP32 arithmetic via Icarus VPI and
behavioral DW comparison/conversion doubles. The local TB copy replaces
unsupported Icarus `shortreal` operations with equivalent helpers. No vertex
transformation or SRAM access was bypassed in these complete runs. This is
local evidence with behavioral models; actual VCS/DW, hidden patterns, SpyGlass
and synthesized timing remain to be verified on ADFP.

RTL syntax also passed Verilog-2005 parsing; the repository TB passed
SystemVerilog parsing with unresolved DW modules ignored. `git diff --check`
passed.

## Earlier milestone validation (2026-10-19)

Icarus parsed the updated testbench and RTL with unresolved DesignWare modules
ignored (`-i`); this is a syntax check, not floating-point validation.

An isolated simulation reused the updated TB's index/coordinate monitors and
final assertions with the actual core FSM and SRAM model. It preloaded distinct
screen coordinates and bypassed vertex arithmetic. Nonmonotonic indices
`(1,5,0)`, repeated indices `(2,2,2)`, zero triangles, and empty input passed.
The same checks rejected four temporary RTL mutations: omitted WAIT, count
incremented in WAIT, incorrect final capture destination, and early HOLD.

These results validate read control and the new assertions. The complete
floating-point regression still requires VCS and DesignWare on ADFP.

After adding the scanner, an isolated simulation exercised the actual core's
`BBOX_CAPTURE -> PIXEL_INIT -> PIXEL_SCAN -> HOLD` path in 1,018 directed/random
cases. It checked every candidate in row-major order, exact scan length,
inclusive endpoints, outside/zero-dimension skips, unchanged triangle
coordinates, stable HOLD, and reset during a scan. Cases included a single
pixel, single row/column, and the maximum 255x255 viewport (65,025 candidates).
The new `test.v` scanner monitor tasks were also reused unchanged in an isolated
18-case run and passed. Vertex arithmetic was bypassed; bbox comparison and
conversion used behavioral test doubles, not Synopsys models. These runs do not
validate DesignWare floating-point behavior or final frame rendering.

After adding pixel centers, an isolated test checked all 65,536 pairs of 8-bit
indices against Python-generated FP32 bit patterns for the integer and half-pixel
coordinates. An 18-case scan integration run reused the updated scanner monitor
tasks and checked centers at every candidate, including row transitions and the
last pixel. Both passed, as did the updated RTL/TB syntax check. These local runs
used bounded behavioral doubles for `DW_fp_i2flt` and `DW_fp_add`; they verify
wiring and coordinate alignment, not vendor model behavior. No scan states or
cycles were added.

After adding coverage, the actual bbox/scanner/edge RTL passed 290 directed and
random triangle cases with 149,219 candidate samples, compared against
independent Python per-operation FP32 references. Cases included both windings,
edge and vertex centers, repeated/collinear vertices, thin triangles, clipping,
outside and empty viewports, maximum viewports, large finite coordinates, and
the first triangle's independently transformed coordinates from public p1-p4.
The updated scan/coverage monitor tasks also ran in this harness, with local
replacements for unsupported Icarus `shortreal` conversions. Additional checks
covered signed zero, unordered-result gating, and reset during scanning.

This local run bypassed SRAM reads and vertex transformation in the DUT. It used
native C FP32 arithmetic through a temporary Icarus VPI module as behavioral DW
test doubles; no vendor IP was downloaded. It does not validate Synopsys model
behavior, full-frame golden results, SpyGlass, or synthesized clock timing.
RTL syntax passed Verilog-2005 parsing, and the updated TB passed SystemVerilog
parsing with unresolved DW modules ignored.

After adding Frame writes, an isolated simulation reused the updated TB's
scan, coverage and Frame monitor tasks with the actual core and `memory.v` SRAM
model. The same 290 triangle cases passed 149,219 candidate checks and 73,808
committed writes. Every write's enable, address, color and order was checked at
the SRAM-consumption edge. All 65,536 Frame words were compared for every case
against both the TB reference image and Python-generated sample expectations.
Two pixels were prefilled with the covered color to verify preservation of
existing contents; outside, degenerate and empty cases correctly made no writes.

In 56 cases the terminal candidate was covered. Each was explicitly checked
while its write was still pending upon entry to `HOLD`, then after commit on
the next rising edge. Stable idle behavior and asynchronous reset canceling a
queued write also passed. This run used the same behavioral DW doubles and
bypassed vertex transformation/SRAM reads; actual Synopsys models, full-scene
golden comparison, SpyGlass and synthesized timing remain unverified locally.
