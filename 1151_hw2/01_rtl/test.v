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
                $display("ERROR: timed out after %0d rendering cycles", render_cycles);
                $finish;
            end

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
                $display("FAIL: cycles=%0d, mismatches=%0d, first_mismatch_addr=%0d\n",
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
        check_vertices = $test$plusargs("CHECK_VERTICES");
        select_pattern;
        $readmemh(vertex_file, vertex_mem.mem);
        for (integer k = 0; k < 3 * nvertex; k = k + 1)
            original_vertex[k] = vertex_mem.mem[k];
        $readmemh(index_file,  index_mem.mem);
        $readmemh(matrix_file, matrix_words);
        $readmemh(golden_file, golden);

        repeat (2) @(negedge clk);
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

    // Called at the falling edge in NEXT_VERTEX: both screen writes have committed,
    // and the index/base and intermediate registers still belong to this vertex.
    task automatic check_vertex(input integer idx);
        reg [31:0] v [0:3];
        reg [31:0] c [0:3];
        reg [31:0] nx, ny, nz, ox, oy, hx, hy, sx, sy;
        integer base;
        integer row;
        begin
            base = 3 * idx;
            if ((dut.vertex_idx !== idx) || (dut.vertex_base !== base))
                $fatal(1, "FAIL: expected vertex=%0d base=%0d, actual idx=%0d base=%0d",
                    idx, base, dut.vertex_idx, dut.vertex_base);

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
            check_word(idx, "screen_x", dut.screen_x, sx);
            check_word(idx, "screen_y", dut.screen_y, sy);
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
            cycle_limit = 32 * nvertex + 100;
            $display("Checking all %0d vertices (not the final frame)", nvertex);

            while ((dut.state !== dut.HOLD) && (vertex_cycles < cycle_limit)) begin
                @(negedge clk);
                vertex_cycles = vertex_cycles + 1;
                if (dut.state === dut.NEXT_VERTEX) begin
                    if (checked_vertices >= nvertex)
                        $fatal(1, "FAIL: processed more vertices than nvertex");
                    check_vertex(checked_vertices);
                    if ((checked_vertices == 0) ||
                        (checked_vertices == nvertex-1) ||
                        ((checked_vertices+1) % 1000 == 0))
                        $display("Checked vertex %0d/%0d: screen_x=%h screen_y=%h",
                            checked_vertices+1, nvertex,
                            dut.screen_x, dut.screen_y);
                    checked_vertices = checked_vertices + 1;
                end
            end

            if (dut.state !== dut.HOLD)
                $fatal(1, "FAIL: vertex stage timed out after %0d cycles", vertex_cycles);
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

            // Ensure HOLD remains stable and no further SRAM writes occur.
            repeat (2) begin
                @(negedge clk);
                if ((dut.state !== dut.HOLD) || (wev !== 1'b0) ||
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
        end
    endtask
endmodule
