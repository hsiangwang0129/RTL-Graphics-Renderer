`timescale 1ns/1ps

module test;
    localparam DEFAULT_PATTERN   = "p1";
    localparam FRAME_WORDS       = 65536;
    localparam MAX_RENDER_CYCLES = 100000000;

    reg         clk;
    reg         rstn;
    reg [7:0]   width;
    reg [7:0]   height;
    reg [15:0]  nvertex;
    reg [15:0]  ntriangle;
    reg [31:0]  matrix;
    reg         valid;

    wire        finish;
    wire [19:0] addrv;
    wire        wev;
    wire [31:0] wdatav;
    wire [31:0] rdatav;
    wire [19:0] addri;
    wire        wei;
    wire [31:0] wdatai;
    wire [31:0] rdatai;
    wire [19:0] addrf;
    wire        wef;
    wire [31:0] wdataf;
    wire [31:0] rdataf;

    // Testbench owns the frame SRAM port until the 256x256 clear completes.
    reg [19:0] tb_addrf;
    reg        tb_wef;
    reg [31:0] tb_wdataf;
    reg        tb_owns_frame_port;
    wire [19:0] frame_addr  = tb_owns_frame_port ? tb_addrf  : addrf;
    wire        frame_we    = tb_owns_frame_port ? tb_wef    : wef;
    wire [31:0] frame_wdata = tb_owns_frame_port ? tb_wdataf : wdataf;

    reg [31:0] golden [0:FRAME_WORDS-1];
    reg [8*255:1] pattern;
    string vertex_file;
    string index_file;
    string matrix_file;
    string golden_file;
    integer i;
    integer mismatch_count;
    integer first_mismatch;
    integer render_cycles;

    // Testbench-only snapshots and independent expected screen coordinates.
    localparam MAX_VERTICES = 65535;
    reg [31:0] original_vertex [0:3*MAX_VERTICES-1];
    reg [31:0] expected_screen_x [0:MAX_VERTICES-1];
    reg [31:0] expected_screen_y [0:MAX_VERTICES-1];
    reg check_vertices;
    integer vertex_write_count;
    localparam MAX_TRIANGLES = 65535;
    reg [31:0] original_index [0:3*MAX_TRIANGLES-1];
    integer checked_triangles;
    integer total_scan_pixels;
    integer total_covered_samples;
    integer index_capture_count;
    integer tri_coord_capture_count;
    integer tri_read_phase;  // 0: ADDR, 1: WAIT, 2: CAPTURE
    integer scan_init_count;
    integer scan_pixel_count;
    integer scan_expected_count;
    integer scan_covered_count;
    integer scan_x_start, scan_x_end, scan_y_start, scan_y_end;
    // One-edge delay from a candidate to the SRAM's write-consumption edge.
    reg frame_expected_we;
    reg [19:0] frame_expected_addr;
    integer frame_write_count;
    reg [31:0] expected_frame [0:FRAME_WORDS-1];

    core dut (
        .clk     (clk),
        .rstn    (rstn),
        .width   (width),
        .height  (height),
        .nvertex (nvertex),
        .ntriangle(ntriangle),
        .matrix  (matrix),
        .valid   (valid),
        .finish  (finish),
        .addrv   (addrv),
        .wev     (wev),
        .wdatav  (wdatav),
        .rdatav  (rdatav),
        .addri   (addri),
        .wei     (wei),
        .wdatai  (wdatai),
        .rdatai  (rdatai),
        .addrf   (addrf),
        .wef     (wef),
        .wdataf  (wdataf),
        .rdataf  (rdataf)
    );

    single_port_sram vertex_mem (
        .clk   (clk),
        .addr  (addrv),
        .we    (wev),
        .wdata (wdatav),
        .rdata (rdatav)
    );

    single_port_sram index_mem (
        .clk   (clk),
        .addr  (addri),
        .we    (wei),
        .wdata (wdatai),
        .rdata (rdatai)
    );

    single_port_sram frame_mem (
        .clk   (clk),
        .addr  (frame_addr),
        .we    (frame_we),
        .wdata (frame_wdata),
        .rdata (rdataf)
    );

    always #5 clk = ~clk;

    // Count writes on the same edge on which the vertex SRAM consumes them.
    always @(posedge clk) begin
        if ((rstn === 1'b1) && (wev === 1'b1)) begin
            // Internal storage contract: screen x/y at 3*i and 3*i+1.
            // This layout is our design choice, not an assignment output requirement.
            if (check_vertices &&
                (addrv !== 3*(vertex_write_count/2) + vertex_write_count%2))
                $fatal(1, "FAIL: vertex write #%0d expected addr=%0d actual=%0d",
                    vertex_write_count,
                    3*(vertex_write_count/2) + vertex_write_count%2, addrv);
            vertex_write_count = vertex_write_count + 1;
        end
    end

    // At each capture edge rdatai must already contain the requested index.
    // Count logical captures, not SRAM read cycles (we=0 reads every cycle).
    always @(posedge clk) begin
        if (check_vertices && (rstn === 1'b1)) begin
            // Check the previous candidate before queuing the current one.
            check_frame_write;
            frame_expected_we = 1'b0;
            if (wei !== 1'b0)
                $fatal(1, "FAIL: index SRAM must remain read-only, wei=%b", wei);
            if ((dut.state !== dut.PIXEL_SCAN) && (dut.pixel_covered !== 1'b0))
                $fatal(1, "FAIL: pixel_covered asserted outside PIXEL_SCAN");
            if (finish !== (dut.state == dut.HOLD))
                $fatal(1, "FAIL: finish must assert only upon entering terminal HOLD");
            if (finish && (checked_triangles != ((nvertex != 0) ? ntriangle : 0)))
                $fatal(1, "FAIL: finish before all triangles completed");
            // BBOX_CAPTURE initializes bounds and the first pixel together.
            // Observe their registered values on the first scan/drain edge.
            if (((dut.state == dut.PIXEL_SCAN) || (dut.state == dut.NEXT_TRIANGLE)) &&
                (scan_init_count == 0))
                prepare_scan_check;
            case (dut.state)
                dut.READ_X_ADDR: check_vertex_read(0);
                dut.READ_X_WAIT: check_vertex_read(1);
                dut.READ_X_CAPTURE: check_vertex_read(2);
                dut.READ_Y_CAPTURE: check_vertex_read(3);
                dut.READ_Z_CAPTURE: check_vertex_read(4);
                dut.READ_I_ADDR: prepare_triangle_check;
                dut.NEXT_TRIANGLE: check_triangle_complete;
                dut.READ_I_WAIT: check_index_address(0);
                dut.READ_I_CAPTURE: begin
                    check_index_address(1);
                    check_index_response(0);
                end
                dut.READ_J_CAPTURE: begin
                    check_index_address(2);
                    check_index_response(1);
                end
                dut.READ_K_CAPTURE: check_index_response(2);
                dut.READ_TRI_ADDR: check_triangle_read(0);
                dut.READ_TRI_WAIT: check_triangle_read(1);
                dut.READ_TRI_CAPTURE: check_triangle_read(2);
                dut.PIXEL_SCAN: check_scan_pixel;
                default: begin end
            endcase
        end
    end

    task select_pattern;
        begin
            if (!$value$plusargs("PATTERN=%s", pattern))
                pattern = DEFAULT_PATTERN;

            if (pattern == "p1") begin
                width     = 8'd160;
                height    = 8'd160;
                nvertex   = 16'd696;
                ntriangle = 16'd880;
            end
            else if ((pattern == "p2") || (pattern == "p3") || (pattern == "p4")) begin
                width     = 8'd180;
                height    = 8'd240;
                nvertex   = 16'd25484;
                ntriangle = 16'd32110;
            end
            else begin
                $display("ERROR: unsupported PATTERN=%0s; use p1, p2, p3, or p4", pattern);
                $finish;
            end
			$display("\nPATTERN: %0s", pattern);

            vertex_file = $sformatf("../00_testdata/%0s_v.mem", pattern);
            index_file  = $sformatf("../00_testdata/%0s_i.mem", pattern);
            matrix_file = $sformatf("../00_testdata/%0s_m.mem", pattern);
            golden_file = $sformatf("../00_testdata/%0s_golden.mem", pattern);
        end
    endtask

    task clear_frame_memory;
        begin
            tb_owns_frame_port = 1'b1;
            tb_wef             = 1'b1;
            tb_wdataf          = 32'hFFFFFFFF;
            for (i = 0; i < FRAME_WORDS; i = i + 1) begin
                @(negedge clk);
                tb_addrf = i[19:0];
            end
            @(negedge clk);
            tb_wef             = 1'b0;
            tb_owns_frame_port = 1'b0;
            $display("Frame memory initialized to FFFFFFFF");
        end
    endtask

    // Matrix storage is separate from the DUT-visible SRAMs.
    reg [31:0] matrix_words [0:31];

    task drive_matrix_stream;
        begin
            @(negedge clk);
            valid = 1'b1;
            matrix = matrix_words[0];
            for (i = 1; i < 32; i = i + 1) begin
                @(negedge clk);
                matrix = matrix_words[i];
            end
            @(negedge clk);
            valid  = 1'b0;
            matrix = 32'h00000000;
        end
    endtask

    task wait_for_finish_and_check;
        begin
            render_cycles = 0;
            while ((finish !== 1'b1) && (render_cycles < MAX_RENDER_CYCLES)) begin
                @(negedge clk);
                render_cycles = render_cycles + 1;
            end

            if (finish !== 1'b1) begin
                $fatal(1, "FAIL: timed out after %0d rendering cycles", render_cycles);
            end

            check_golden_frame;
        end
    endtask

    task check_golden_frame;
        begin
            mismatch_count = 0;
            first_mismatch = -1;
            for (i = 0; i < FRAME_WORDS; i = i + 1) begin
                if (frame_mem.mem[i] !== golden[i]) begin
                    mismatch_count = mismatch_count + 1;
                    if (first_mismatch == -1) begin
                        first_mismatch = i;
                        $display("MISMATCH: addr=%0d, x=%0d y=%0d, expected=%h, actual=%h",
                                 i, i % 256, i / 256, golden[i], frame_mem.mem[i]);
                    end
                end
            end

            if (mismatch_count == 0)
                $display("PASS: cycles=%0d\n", render_cycles);
            else
                $fatal(1, "FAIL: cycles=%0d, mismatches=%0d, first_mismatch_addr=%0d",
                         render_cycles, mismatch_count, first_mismatch);
        end
    endtask

	//initial begin
	//	$fsdbDumpfile("waveform.fsdb");
	//	$fsdbDumpvars("+mda");
	//end

    initial begin
        clk                = 1'b0;
        rstn               = 1'b0;
        width              = 8'd0;
        height             = 8'd0;
        nvertex            = 16'd0;
        ntriangle          = 16'd0;
        matrix             = 32'h00000000;
        valid              = 1'b0;
        tb_addrf           = 20'd0;
        tb_wef             = 1'b0;
        tb_wdataf          = 32'h00000000;
        tb_owns_frame_port = 1'b1;

        vertex_write_count = 0;
        checked_triangles = 0;
        total_scan_pixels = 0;
        total_covered_samples = 0;
        index_capture_count = 0;
        tri_coord_capture_count = 0;
        tri_read_phase = 0;
        scan_init_count = 0;
        scan_pixel_count = 0;
        scan_expected_count = 0;
        scan_covered_count = 0;
        frame_expected_we = 1'b0;
        frame_expected_addr = 20'd0;
        frame_write_count = 0;
        check_vertices = $test$plusargs("CHECK_VERTICES");
        if (check_vertices)
            for (integer k = 0; k < FRAME_WORDS; k = k + 1)
                expected_frame[k] = 32'hFFFFFFFF;
        select_pattern;
        $readmemh(vertex_file, vertex_mem.mem);
        for (integer k = 0; k < 3 * nvertex; k = k + 1)
            original_vertex[k] = vertex_mem.mem[k];
        $readmemh(index_file,  index_mem.mem);
        if (ntriangle != 0)
            for (integer k = 0; k < 3*ntriangle; k = k + 1)
                original_index[k] = index_mem.mem[k];
        $readmemh(matrix_file, matrix_words);
        $readmemh(golden_file, golden);

        repeat (2) @(negedge clk);
        if (check_vertices &&
            ((dut.tri_i !== 32'd0) || (dut.tri_j !== 32'd0) ||
             (dut.tri_k !== 32'd0)))
            $fatal(1, "FAIL: triangle index registers were not reset");
        if (check_vertices &&
            ((dut.tri_coord_count !== 3'd0) ||
             (dut.tri_ix !== 32'd0) || (dut.tri_iy !== 32'd0) ||
             (dut.tri_jx !== 32'd0) || (dut.tri_jy !== 32'd0) ||
             (dut.tri_kx !== 32'd0) || (dut.tri_ky !== 32'd0)))
            $fatal(1, "FAIL: triangle coordinate registers/counter were not reset");
        if (check_vertices && ({dut.pixel_x, dut.pixel_y} !== 16'd0))
            $fatal(1, "FAIL: pixel scan registers were not reset");
        rstn = 1'b1;

        clear_frame_memory;
        drive_matrix_stream;
        if (check_vertices)
            wait_for_vertices_and_check;
        else
            wait_for_finish_and_check;

        $finish;
    end

    // These functions are testbench reference arithmetic, not synthesizable RTL.
    // Each shortreal assignment rounds one operation to FP32. Do not use the
    // DUT's DW modules to calculate their own expected answers.
    function automatic [31:0] ref_mul(input [31:0] a, input [31:0] b);
        shortreal result;
        begin
            result = $bitstoshortreal(a) * $bitstoshortreal(b);
            ref_mul = $shortrealtobits(result);
        end
    endfunction

    function automatic [31:0] ref_add(input [31:0] a, input [31:0] b);
        shortreal result;
        begin
            result = $bitstoshortreal(a) + $bitstoshortreal(b);
            ref_add = $shortrealtobits(result);
        end
    endfunction

    function automatic [31:0] ref_sub(input [31:0] a, input [31:0] b);
        shortreal result;
        begin
            result = $bitstoshortreal(a) - $bitstoshortreal(b);
            ref_sub = $shortrealtobits(result);
        end
    endfunction

    function automatic [31:0] ref_div(input [31:0] a, input [31:0] b);
        shortreal result;
        begin
            result = $bitstoshortreal(a) / $bitstoshortreal(b);
            ref_div = $shortrealtobits(result);
        end
    endfunction

    function automatic [31:0] ref_uint(input integer unsigned value);
        shortreal result;
        begin
            result = value;
            ref_uint = $shortrealtobits(result);
        end
    endfunction

    function automatic [31:0] ref_edge(
        input [31:0] ax, ay, bx, by, px, py
    );
        reg [31:0] dx, dy, px_offset, py_offset;
        begin
            dx = ref_sub(bx, ax);
            dy = ref_sub(by, ay);
            px_offset = ref_sub(px, ax);
            py_offset = ref_sub(py, ay);
            ref_edge = ref_sub(ref_mul(dx, py_offset), ref_mul(dy, px_offset));
        end
    endfunction

    function automatic [31:0] ref_dot4(
        input [31:0] a0, a1, a2, a3,
        input [31:0] b0, b1, b2, b3
    );
        reg [31:0] p0, p1, p2, p3;
        begin
            p0 = ref_mul(a0, b0);
            p1 = ref_mul(a1, b1);
            p2 = ref_mul(a2, b2);
            p3 = ref_mul(a3, b3);
            // Same documented association as fp_dot4: (p0+p1)+(p2+p3).
            ref_dot4 = ref_add(ref_add(p0, p1), ref_add(p2, p3));
        end
    endfunction

    task automatic check_word(
        input integer idx,
        input string name,
        input [31:0] actual,
        input [31:0] expected
    );
        begin
            if (actual !== expected)
                $fatal(1, "FAIL: vertex=%0d %s expected=%h actual=%h",
                    idx, name, expected, actual);
        end
    endtask

    task prepare_triangle_check;
        begin
            if ((checked_triangles >= ntriangle) ||
                (dut.triangle_idx !== checked_triangles) ||
                (dut.triangle_base !== 3*checked_triangles))
                $fatal(1, "FAIL: triangle iteration expected=%0d actual=%0d base=%0d",
                    checked_triangles, dut.triangle_idx, dut.triangle_base);
            index_capture_count = 0;
            tri_coord_capture_count = 0;
            tri_read_phase = 0;
            scan_init_count = 0;
            scan_pixel_count = 0;
            scan_expected_count = 0;
            scan_covered_count = 0;
        end
    endtask

    // Raw x/y/z requests overlap their responses. Check the address consumed
    // by SRAM and the older response captured by Core independently, pre-NBA.
    task automatic check_vertex_read(input integer phase);
        integer base;
        integer expected_addr;
        begin
            base = 3*dut.vertex_idx;
            if ((dut.vertex_idx >= nvertex) || (dut.vertex_base !== base) ||
                (vertex_write_count !== 2*dut.vertex_idx) || (wev !== 1'b0))
                $fatal(1, "FAIL: raw vertex read phase=%0d idx=%0d base=%0d writes=%0d wev=%b",
                    phase, dut.vertex_idx, dut.vertex_base, vertex_write_count, wev);
            if (phase != 0) begin
                expected_addr = base + ((phase == 1) ? 0 : (phase == 2) ? 1 : 2);
                if (addrv !== expected_addr)
                    $fatal(1, "FAIL: raw vertex request phase=%0d expected addr=%0d actual=%0d",
                        phase, expected_addr, addrv);
            end
            if (phase >= 2)
                check_word(dut.vertex_idx, $sformatf("raw response slot %0d", phase-2),
                    rdatav, original_vertex[base+phase-2]);
        end
    endtask

    // Check each issued address on the edge when the SRAM consumes it.
    // With overlapping requests, this address is ahead of the captured response.
    task automatic check_index_address(input integer slot);
        begin
            if (addri !== 3*checked_triangles + slot)
                $fatal(1, "FAIL: triangle index request slot=%0d expected addr=%0d actual=%0d",
                    slot, 3*checked_triangles + slot, addri);
        end
    endtask

    task automatic check_index_response(input integer slot);
        begin
            if ((nvertex == 0) || (ntriangle == 0))
                $fatal(1, "FAIL: index capture without a vertex/triangle input");
            if (vertex_write_count !== 2*nvertex)
                $fatal(1, "FAIL: triangle read started before all vertices were written");
            if (index_capture_count !== slot)
                $fatal(1, "FAIL: triangle capture slot=%0d count=%0d",
                    slot, index_capture_count);
            if (rdatai !== original_index[3*checked_triangles + slot])
                $fatal(1, "FAIL: triangle index response slot=%0d expected=%h actual=%h",
                    slot, original_index[3*checked_triangles + slot], rdatai);
            index_capture_count = index_capture_count + 1;
        end
    endtask

    // Observe pre-NBA values on the same rising edge as the DUT and SRAM.
    // ADDR presents its new address after this edge. WAIT consumes that address;
    // only CAPTURE may use the response produced by the WAIT edge.
    task automatic check_triangle_read(input integer phase);
        integer vertex_id;
        integer expected_addr;
        reg [31:0] expected_coord;
        begin
            if ((nvertex == 0) || (ntriangle == 0) ||
                (vertex_write_count !== 2*nvertex) || (index_capture_count !== 3))
                $fatal(1, "FAIL: triangle coordinate read before vertices/indices are ready");
            if ((tri_coord_capture_count >= 6) || (tri_read_phase !== phase))
                $fatal(1, "FAIL: triangle read sequence phase=%0d expected_phase=%0d captures=%0d",
                    phase, tri_read_phase, tri_coord_capture_count);
            if (dut.tri_coord_count !== tri_coord_capture_count)
                $fatal(1, "FAIL: triangle coordinate counter phase=%0d expected=%0d actual=%0d",
                    phase, tri_coord_capture_count, dut.tri_coord_count);
            if ((wev !== 1'b0) || (wei !== 1'b0) || (wef !== 1'b0))
                $fatal(1, "FAIL: SRAM write enabled during triangle coordinate read");

            // Derive the source from the input snapshot, not DUT selection logic.
            vertex_id = original_index[3*checked_triangles + tri_coord_capture_count/2];
            if ((vertex_id < 0) || (vertex_id >= nvertex))
                $fatal(1, "FAIL: reference triangle index outside vertex range");
            expected_addr = 3*vertex_id + tri_coord_capture_count%2;
            if ((phase != 0) && (addrv !== expected_addr))
                $fatal(1, "FAIL: triangle coordinate address slot=%0d expected=%0d actual=%0d",
                    tri_coord_capture_count, expected_addr, addrv);

            if (phase == 2) begin
                if (tri_coord_capture_count%2 == 0)
                    expected_coord = expected_screen_x[vertex_id];
                else
                    expected_coord = expected_screen_y[vertex_id];
                check_word(vertex_id, $sformatf("triangle coordinate response slot=%0d",
                    tri_coord_capture_count), rdatav, expected_coord);
                tri_coord_capture_count = tri_coord_capture_count + 1;
                tri_read_phase = 0;
            end else begin
                tri_read_phase = phase + 1;
            end
        end
    endtask

    // Observe outputs before NBA updates, exactly when SRAM consumes them.
    task check_frame_write;
        begin
            if (wef !== frame_expected_we)
                $fatal(1, "FAIL: frame write enable expected=%b actual=%b",
                    frame_expected_we, wef);
            if (frame_expected_we) begin
                if (tb_owns_frame_port || (addrf !== frame_expected_addr) ||
                    (wdataf !== 32'h000080FF))
                    $fatal(1, "FAIL: frame write #%0d expected addr=%0d color=000080ff actual addr=%0d color=%h",
                        frame_write_count, frame_expected_addr, addrf, wdataf);
                frame_write_count = frame_write_count + 1;
            end
        end
    endtask

    // Check traversal independently of bbox construction: snapshot the registered
    // bounds, then derive each expected coordinate from its ordinal (div/mod).
    task prepare_scan_check;
        begin
            scan_init_count = scan_init_count + 1;
            if ((scan_init_count != 1) ||
                (^{dut.bbox_outside, dut.bbox_x_start, dut.bbox_x_end,
                   dut.bbox_y_start, dut.bbox_y_end} === 1'bx))
                $fatal(1, "FAIL: repeated scan initialization or unknown bbox");
            if ((wev !== 1'b0) || (wef !== 1'b0) || (finish !== 1'b0))
                $fatal(1, "FAIL: unexpected write/finish at scan entry");
            scan_x_start = dut.bbox_x_start;
            scan_x_end = dut.bbox_x_end;
            scan_y_start = dut.bbox_y_start;
            scan_y_end = dut.bbox_y_end;
            if (dut.bbox_outside) begin
                scan_expected_count = 0;
            end else begin
                if ((width == 0) || (height == 0) ||
                    (scan_x_start > scan_x_end) || (scan_y_start > scan_y_end) ||
                    (scan_x_end >= width) || (scan_y_end >= height))
                    $fatal(1, "FAIL: invalid bbox scan bounds");
                scan_expected_count = (scan_x_end - scan_x_start + 1) *
                                      (scan_y_end - scan_y_start + 1);
            end
        end
    endtask

    task automatic check_pixel_coverage(input integer x, y);
        reg [31:0] ix, iy, jx, jy, kx, ky;
        reg [31:0] sample_x, sample_y;
        reg [31:0] area2, ijp, jkp, kip;
        reg expected_covered;
        begin
            // Use saved input indices and independent vertex results, not DUT
            // triangle registers, to calculate the expected area/edge values.
            ix = expected_screen_x[original_index[3*checked_triangles + 0]];
            iy = expected_screen_y[original_index[3*checked_triangles + 0]];
            jx = expected_screen_x[original_index[3*checked_triangles + 1]];
            jy = expected_screen_y[original_index[3*checked_triangles + 1]];
            kx = expected_screen_x[original_index[3*checked_triangles + 2]];
            ky = expected_screen_y[original_index[3*checked_triangles + 2]];
            sample_x = ref_add(ref_uint(x), 32'h3F000000);
            sample_y = ref_add(ref_uint(y), 32'h3F000000);
            area2 = ref_edge(ix, iy, jx, jy, kx, ky);
            ijp = ref_edge(ix, iy, jx, jy, sample_x, sample_y);
            jkp = ref_edge(jx, jy, kx, ky, sample_x, sample_y);
            kip = ref_edge(kx, ky, ix, iy, sample_x, sample_y);
            expected_covered =
                (($bitstoshortreal(area2) > 0.0) &&
                 ($bitstoshortreal(ijp) >= 0.0) &&
                 ($bitstoshortreal(jkp) >= 0.0) &&
                 ($bitstoshortreal(kip) >= 0.0)) ||
                (($bitstoshortreal(area2) < 0.0) &&
                 ($bitstoshortreal(ijp) <= 0.0) &&
                 ($bitstoshortreal(jkp) <= 0.0) &&
                 ($bitstoshortreal(kip) <= 0.0));
            check_word(-1, "triangle twice-area", dut.tri_area2, area2);
            check_word(-1, "edge ijp", dut.edge_value[0], ijp);
            check_word(-1, "edge jkp", dut.edge_value[1], jkp);
            check_word(-1, "edge kip", dut.edge_value[2], kip);
            if (dut.pixel_covered !== expected_covered)
                $fatal(1, "FAIL: pixel (%0d,%0d) coverage expected=%b actual=%b",
                    x, y, expected_covered, dut.pixel_covered);
            frame_expected_we = expected_covered;
            if (expected_covered) begin
                scan_covered_count = scan_covered_count + 1;
                frame_expected_addr = 256*y + x;
                expected_frame[256*y + x] = 32'h000080FF;
            end
        end
    endtask

    task check_scan_pixel;
        integer row_width;
        integer expected_x, expected_y;
        begin
            if ((scan_init_count != 1) || (scan_pixel_count >= scan_expected_count))
                $fatal(1, "FAIL: extra scan pixel or scan of outside bbox");
            row_width = scan_x_end - scan_x_start + 1;
            expected_x = scan_x_start + scan_pixel_count % row_width;
            expected_y = scan_y_start + scan_pixel_count / row_width;
            if ((dut.pixel_x !== expected_x) || (dut.pixel_y !== expected_y))
                $fatal(1, "FAIL: scan #%0d expected (%0d,%0d), actual (%0d,%0d)",
                    scan_pixel_count, expected_x, expected_y, dut.pixel_x, dut.pixel_y);
            check_word(-1, "pixel x integer-to-FP32", dut.pixel_x_fp,
                ref_uint(expected_x));
            check_word(-1, "pixel y integer-to-FP32", dut.pixel_y_fp,
                ref_uint(expected_y));
            check_word(-1, "pixel center x", dut.pixel_center_x,
                ref_add(ref_uint(expected_x), 32'h3F000000));
            check_word(-1, "pixel center y", dut.pixel_center_y,
                ref_add(ref_uint(expected_y), 32'h3F000000));
            check_pixel_coverage(expected_x, expected_y);
            if ((wev !== 1'b0) || (finish !== 1'b0))
                $fatal(1, "FAIL: unexpected vertex write/finish during candidate scan");
            scan_pixel_count = scan_pixel_count + 1;
        end
    endtask

    task check_scan_complete;
        begin
            if (scan_init_count != ((nvertex != 0) && (ntriangle != 0)))
                $fatal(1, "FAIL: missing/unexpected bbox scan initialization");
            if (scan_pixel_count != scan_expected_count)
                $fatal(1, "FAIL: scan count expected=%0d actual=%0d",
                    scan_expected_count, scan_pixel_count);
            if ((scan_expected_count > 0) &&
                ((dut.pixel_x !== scan_x_end) || (dut.pixel_y !== scan_y_end)))
                $fatal(1, "FAIL: final scan coordinates did not hold at endpoint");
        end
    endtask

    task check_rendered_frame;
        integer addr;
        begin
            if ((frame_write_count != total_covered_samples) ||
                (frame_expected_we !== 1'b0) || (wef !== 1'b0))
                $fatal(1, "FAIL: frame writes expected=%0d actual=%0d or pending write not drained",
                    total_covered_samples, frame_write_count);
            for (addr = 0; addr < FRAME_WORDS; addr = addr + 1)
                if (frame_mem.mem[addr] !== expected_frame[addr])
                    $fatal(1, "FAIL: rendered frame[%0d] expected=%h actual=%h",
                        addr, expected_frame[addr], frame_mem.mem[addr]);
            if (checked_triangles != ((nvertex != 0) ? ntriangle : 0))
                $fatal(1, "FAIL: completed triangles expected=%0d actual=%0d",
                    (nvertex != 0) ? ntriangle : 0, checked_triangles);
            if ((checked_triangles > 0) &&
                ((dut.triangle_idx !== ntriangle-1) ||
                 (dut.triangle_base !== 3*(ntriangle-1))))
                $fatal(1, "FAIL: incorrect final triangle index/base");
            for (addr = 0; addr < 3*ntriangle; addr = addr + 1)
                if (index_mem.mem[addr] !== original_index[addr])
                    $fatal(1, "FAIL: index SRAM changed at %0d", addr);
            $display("PASS: all %0d triangles, %0d candidate pixels, %0d covered samples/writes",
                checked_triangles, total_scan_pixels, total_covered_samples);
            $display("PASS: Frame SRAM reference image (65536 pixels checked)");
        end
    endtask

    // Called on the edge that drains the last candidate's Frame write.
    task check_triangle_complete;
        integer slot, vertex_id;
        begin
            if ((checked_triangles >= ntriangle) ||
                (dut.triangle_idx !== checked_triangles) ||
                (dut.triangle_base !== 3*checked_triangles) ||
                (index_capture_count !== 3) || (tri_coord_capture_count !== 6) ||
                (tri_read_phase !== 0) || (dut.tri_coord_count !== 3'd5))
                $fatal(1, "FAIL: incomplete triangle %0d", checked_triangles);
            check_word(-1, "triangle index i", dut.tri_i, original_index[3*checked_triangles]);
            check_word(-1, "triangle index j", dut.tri_j, original_index[3*checked_triangles+1]);
            check_word(-1, "triangle index k", dut.tri_k, original_index[3*checked_triangles+2]);
            for (slot = 0; slot < 3; slot = slot + 1) begin
                vertex_id = original_index[3*checked_triangles+slot];
                case (slot)
                    0: begin
                        check_word(vertex_id, "triangle ix", dut.tri_ix, expected_screen_x[vertex_id]);
                        check_word(vertex_id, "triangle iy", dut.tri_iy, expected_screen_y[vertex_id]);
                    end
                    1: begin
                        check_word(vertex_id, "triangle jx", dut.tri_jx, expected_screen_x[vertex_id]);
                        check_word(vertex_id, "triangle jy", dut.tri_jy, expected_screen_y[vertex_id]);
                    end
                    2: begin
                        check_word(vertex_id, "triangle kx", dut.tri_kx, expected_screen_x[vertex_id]);
                        check_word(vertex_id, "triangle ky", dut.tri_ky, expected_screen_y[vertex_id]);
                    end
                endcase
            end
            check_scan_complete;
            total_scan_pixels = total_scan_pixels + scan_pixel_count;
            total_covered_samples = total_covered_samples + scan_covered_count;
            if (frame_write_count != total_covered_samples)
                $fatal(1, "FAIL: triangle %0d did not drain its last write", checked_triangles);
            checked_triangles = checked_triangles + 1;
            if ((checked_triangles == 1) || (checked_triangles == ntriangle) ||
                (checked_triangles % 1000 == 0))
                $display("Checked triangle %0d/%0d", checked_triangles, ntriangle);
        end
    endtask

    // Called at the falling edge after WRITE_DONE: both screen writes have committed.
    // The index/base have advanced, while datapath results still belong to idx.
    task automatic check_vertex(input integer idx);
        reg [31:0] v [0:3];
        reg [31:0] c [0:3];
        reg [31:0] nx, ny, nz, ox, oy, hx, hy, sx, sy;
        integer base;
        integer row;
        begin
            base = 3 * idx;
            if ((dut.vertex_idx !== ((idx == nvertex-1) ? idx : idx+1)) ||
                (dut.vertex_base !== ((idx == nvertex-1) ? base : base+3)))
                $fatal(1, "FAIL: vertex=%0d did not advance/hold correctly, actual idx=%0d base=%0d",
                    idx, dut.vertex_idx, dut.vertex_base);

            check_word(idx, "raw x", dut.vertex_x, original_vertex[base]);
            check_word(idx, "raw y", dut.vertex_y, original_vertex[base+1]);
            check_word(idx, "raw z", dut.vertex_z, original_vertex[base+2]);

            for (row = 0; row < 4; row = row + 1)
                v[row] = ref_dot4(
                    matrix_words[4*row], matrix_words[4*row+1],
                    matrix_words[4*row+2], matrix_words[4*row+3],
                    original_vertex[base], original_vertex[base+1],
                    original_vertex[base+2], 32'h3F800000);

            check_word(idx, "view_x", dut.view_x, v[0]);
            check_word(idx, "view_y", dut.view_y, v[1]);
            check_word(idx, "view_z", dut.view_z, v[2]);
            check_word(idx, "view_w", dut.view_w, v[3]);

            for (row = 0; row < 4; row = row + 1)
                c[row] = ref_dot4(
                    matrix_words[16+4*row], matrix_words[17+4*row],
                    matrix_words[18+4*row], matrix_words[19+4*row],
                    v[0], v[1], v[2], v[3]);

            check_word(idx, "clip_x", dut.clip_x, c[0]);
            check_word(idx, "clip_y", dut.clip_y, c[1]);
            check_word(idx, "clip_z", dut.clip_z, c[2]);
            check_word(idx, "clip_w", dut.clip_w, c[3]);

            if (c[3][30:0] == 31'd0)
                $fatal(1, "FAIL: reference clip_w is zero at vertex=%0d", idx);
            nx = ref_div(c[0], c[3]);
            ny = ref_div(c[1], c[3]);
            nz = ref_div(c[2], c[3]);
            check_word(idx, "ndc_x", dut.ndc_x, nx);
            check_word(idx, "ndc_y", dut.ndc_y, ny);
            check_word(idx, "ndc_z", dut.ndc_z, nz);

            ox = ref_add(nx, 32'h3F800000);
            oy = ref_sub(32'h3F800000, ny);
            hx = ref_mul(ox, 32'h3F000000);
            hy = ref_mul(oy, 32'h3F000000);
            sx = ref_mul(hx, ref_uint(width));
            sy = ref_mul(hy, ref_uint(height));
            expected_screen_x[idx] = sx;
            expected_screen_y[idx] = sy;
            check_word(idx, "width_fp", dut.width_fp, ref_uint(width));
            check_word(idx, "height_fp", dut.height_fp, ref_uint(height));
            check_word(idx, "x_offset", dut.x_offset, ox);
            check_word(idx, "y_offset", dut.y_offset, oy);
            check_word(idx, "x_half", dut.x_half, hx);
            check_word(idx, "y_half", dut.y_half, hy);
            check_word(idx, "screen_x_result", dut.screen_x_result, sx);
            check_word(idx, "screen_y_result", dut.screen_y_result, sy);
            check_word(idx, "SRAM x", vertex_mem.mem[base], sx);
            check_word(idx, "SRAM y", vertex_mem.mem[base+1], sy);
            // A no-stray-write check for unused storage, not a z-transform check.
            // Transformed z values are independently checked above.
            check_word(idx, "unused vertex slot unchanged", vertex_mem.mem[base+2],
                original_vertex[base+2]);

            if ((wev !== 1'b0) || (vertex_write_count !== 2*(idx+1)))
                $fatal(1, "FAIL: vertex=%0d expected writes=%0d actual=%0d wev=%b",
                    idx, 2*(idx+1), vertex_write_count, wev);
        end
    endtask

    task wait_for_vertices_and_check;
        integer checked_vertices;
        integer vertex_cycles;
        integer cycle_limit;
        integer j;
        begin
            checked_vertices = 0;
            vertex_cycles = 0;
            // Starts after matrix transmission, so frame initialization is excluded.
            cycle_limit = MAX_RENDER_CYCLES;
            $display("Checking all %0d vertices, all triangles and the full-scene golden", nvertex);

            while ((finish !== 1'b1) && (vertex_cycles < cycle_limit)) begin
                @(negedge clk);
                vertex_cycles = vertex_cycles + 1;
                // Even write count means y has committed. Check after that edge's
                // NBA updates, including a final WRITE_DONE -> HOLD transition.
                if (vertex_write_count/2 > checked_vertices) begin
                    if (checked_vertices >= nvertex)
                        $fatal(1, "FAIL: processed more vertices than nvertex");
                    check_vertex(checked_vertices);
                    if ((checked_vertices == 0) ||
                        (checked_vertices == nvertex-1) ||
                        ((checked_vertices+1) % 1000 == 0))
                        $display("Checked vertex %0d/%0d: screen_x=%h screen_y=%h",
                            checked_vertices+1, nvertex,
                            dut.screen_x_result, dut.screen_y_result);
                    checked_vertices = checked_vertices + 1;
                end
            end

            if ((finish !== 1'b1) || (dut.state !== dut.HOLD))
                $fatal(1, "FAIL: rendering timed out after %0d cycles", vertex_cycles);
            render_cycles = vertex_cycles;
            if ((checked_vertices !== nvertex) || (vertex_write_count !== 2*nvertex))
                $fatal(1, "FAIL: checked=%0d expected=%0d writes=%0d expected_writes=%0d",
                    checked_vertices, nvertex, vertex_write_count, 2*nvertex);
            if (nvertex != 0) begin
                if ((dut.vertex_idx !== nvertex-1) ||
                    (dut.vertex_base !== 3*(nvertex-1)))
                    $fatal(1, "FAIL: incorrect final vertex index/base");
            end

            for (j = 0; j < 32; j = j + 1)
                check_word(-1, $sformatf("matrix_buf[%0d]", j),
                    dut.matrix_buf[j], matrix_words[j]);

            // NEXT_TRIANGLE has drained the final write before finish.
            // Require finish to stay high and all write ports to remain idle.
            repeat (2) begin
                @(negedge clk);
                if ((dut.state !== dut.HOLD) || (wev !== 1'b0) ||
                    (wei !== 1'b0) || (wef !== 1'b0) || (finish !== 1'b1) ||
                    (vertex_write_count !== 2*nvertex))
                    $fatal(1, "FAIL: unstable HOLD or repeated vertex write");
            end

            // Recheck all saved results: later vertices must not clobber earlier ones.
            for (j = 0; j < nvertex; j = j + 1) begin
                check_word(j, "final SRAM x", vertex_mem.mem[3*j], expected_screen_x[j]);
                check_word(j, "final SRAM y", vertex_mem.mem[3*j+1], expected_screen_y[j]);
                check_word(j, "final unused vertex slot unchanged", vertex_mem.mem[3*j+2], original_vertex[3*j+2]);
            end

            $display("PASS: all vertex transformations and SRAM writeback");
            $display("vertices=%0d writes=%0d cycles=%0d final_idx=%0d final_base=%0d",
                checked_vertices, vertex_write_count, vertex_cycles,
                dut.vertex_idx, dut.vertex_base);
            check_rendered_frame;
            check_golden_frame;
        end
    endtask
endmodule
