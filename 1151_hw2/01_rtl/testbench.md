# Vertex transformation testbench

## What this test covers

With `+CHECK_VERTICES`, the testbench verifies the current per-vertex
transformation pipeline for every vertex in the selected pattern:

1. Read the original `x`, `y`, and `z` values from vertex SRAM.
2. Independently calculate and compare the view transform:
   `view = Mv * (x, y, z, 1)`.
3. Independently calculate and compare the projection transform:
   `clip = Mp * view`.
4. Compare the perspective divide results:
   `ndc = (clip_x / clip_w, clip_y / clip_w, clip_z / clip_w)`.
5. Compare the viewport transform results:
   `screen_x = (ndc_x + 1) * 0.5 * width`
   and
   `screen_y = (1 - ndc_y) * 0.5 * height`.
6. Verify screen coordinates are written to vertex SRAM at addresses `3*i`
   and `3*i+1`, while address `3*i+2` remains unchanged.
7. Verify all vertices are processed exactly once, the final index and base
   address are correct, and no additional writes occur after entering `HOLD`.

Expected floating-point values are calculated in the testbench with
SystemVerilog `shortreal` reference functions. These calculations do not use
the DUT's DesignWare instances.

## Run the vertex-stage checks

Run the command from `1151_hw2/01_rtl` on the course server, where VCS and the
DesignWare simulation library are available:

```sh
vcs test.v memory.v core.v fp_dot4.v -top test -y /usr/cad/synopsys/synthesis/cur/dw/sim_ver +libext+.v -full64 -R -debug_access+all +v2k -sverilog +PATTERN=p1 +CHECK_VERTICES
```

Change `p1` to `p2`, `p3`, or `p4` to check a different input pattern. The
testbench defaults to `p1` if `+PATTERN` is omitted.

A successful vertex-stage run ends with output similar to:

```text
PASS: all vertex transformations and SRAM writeback
vertices=<count> writes=<2 * count> cycles=<count> final_idx=<count - 1> final_base=<3 * (count - 1)>
```

The actual counts depend on the selected pattern.

## Testbench flow

```text
Initialize signals and keep reset asserted
    ↓
Select pattern dimensions, vertex/triangle counts, and input files
    ↓
Load vertex, index, matrix, and golden memories
    ↓
Save the original vertex data for independent checking
    ↓
Release reset
    ↓
Clear frame SRAM and stream the 32 matrix words
    ↓
With +CHECK_VERTICES: check every vertex until the DUT reaches HOLD
    ↓
Finish simulation
```

For each vertex, the testbench observes `NEXT_VERTEX` and checks the raw
coordinates, each transformation stage, the screen coordinates, and the SRAM
writeback. It then checks the total number of writes and scans vertex SRAM to
ensure later iterations did not overwrite earlier results.

## Scope and limitations

- The `+CHECK_VERTICES` mode tests vertex processing and vertex SRAM writeback;
  it does not compare the final rendered frame against the golden frame.
- The current writeback layout (`screen_x` at `3*i`, `screen_y` at `3*i+1`,
  and the original `z` at `3*i+2`) is an implementation choice for this stage,
  not an assignment-required output format.
- Triangle/index processing, frame rendering, and the final `finish` behavior
  are not covered by this vertex-stage test.
- Without `+CHECK_VERTICES`, the testbench uses the full-frame
  `wait_for_finish_and_check` flow. Use that mode only when the complete
  rendering path and `finish` behavior are implemented.
