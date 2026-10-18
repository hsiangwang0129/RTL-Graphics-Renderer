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

    reg [31:0] original_vertex [0:2];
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
        if ((rstn === 1'b1) && (wev === 1'b1))
            vertex_write_count = vertex_write_count + 1;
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
        select_pattern;
        $readmemh(vertex_file, vertex_mem.mem);
        for (integer k = 0; k < 3; k = k + 1)
            original_vertex[k] = vertex_mem.mem[k];
        $readmemh(index_file,  index_mem.mem);
        $readmemh(matrix_file, matrix_words);
        $readmemh(golden_file, golden);

        repeat (2) @(negedge clk);
        rstn = 1'b1;

        clear_frame_memory;
        drive_matrix_stream;
        wait_for_finish_and_check;
        
        $finish;
    end

    initial begin : check_first_vertex
        // 任一條件先發生，就結束另一條等待流程。
        fork : wait_or_timeout
            begin
                wait (rstn === 1'b1);
                wait (dut.state === dut.HOLD);
                @(negedge clk);
            end

            begin
                // 足以涵蓋目前 TB 的背景初始化與矩陣傳送。
                repeat (70000) @(negedge clk);
                $fatal(1, "FAIL: did not reach HOLD");
            end
        join_any
        disable wait_or_timeout;

        for (integer j = 0; j < 32; j = j + 1) begin
            if (dut.matrix_buf[j] !== matrix_words[j])
                $fatal(1, "FAIL: matrix_buf[%0d] mismatch", j);
        end

        // SRAM addresses 0 and 1 now contain screen coordinates.
        // Compare the raw vertex registers against the saved input instead.
        if (dut.vertex_x !== original_vertex[0])
            $fatal(1, "FAIL: vertex_x mismatch");

        if (dut.vertex_y !== original_vertex[1])
            $fatal(1, "FAIL: vertex_y mismatch");

        if (dut.vertex_z !== original_vertex[2])
            $fatal(1, "FAIL: vertex_z mismatch");


        $display("PASS: matrix reception and first vertex read");
        $display("vertex bits: x=%h y=%h z=%h",
                dut.vertex_x, dut.vertex_y, dut.vertex_z);

        // 下面的 view / clip / NDC 預期值只適用於 p1 第一個頂點。
        if (pattern != "p1")
            $fatal(1, "This first-vertex transformation check supports p1 only");

        if (dut.view_x !== 32'h3FC00000)
            $fatal(1, "FAIL: view_x expected=3fc00000 actual=%h",
                dut.view_x);

        if (dut.view_y !== 32'h3DBE26F0)
            $fatal(1, "FAIL: view_y expected=3dbe26f0 actual=%h",
                dut.view_y);

        if (dut.view_z !== 32'hC12BBB26)
            $fatal(1, "FAIL: view_z expected=c12bbb26 actual=%h",
                dut.view_z);

        if (dut.view_w !== 32'h3F800000)
            $fatal(1, "FAIL: view_w expected=3f800000 actual=%h",
                dut.view_w);

        $display("PASS: first vertex view transformation");
        $display("view: x=%h y=%h z=%h w=%h",
                dut.view_x, dut.view_y, dut.view_z, dut.view_w);

        // 獨立 FP32 參考值：各乘法與加法逐步捨入，使用 fp_dot4 的樹狀加總順序。
        // 檢查 PROJ_CAPTURE 存下的暫存器，確認投影運算與結果擷取皆正確。
        if (dut.clip_x !== 32'h4067C3B6)
            $fatal(1, "FAIL: clip_x expected=4067c3b6 actual=%h",
                dut.clip_x);

        if (dut.clip_y !== 32'h3E6588AC)
            $fatal(1, "FAIL: clip_y expected=3e6588ac actual=%h",
                dut.clip_y);

        if (dut.clip_z !== 32'h4128DF25)
            $fatal(1, "FAIL: clip_z expected=4128df25 actual=%h",
                dut.clip_z);

        if (dut.clip_w !== 32'h412BBB26)
            $fatal(1, "FAIL: clip_w expected=412bbb26 actual=%h",
                dut.clip_w);

        $display("PASS: first vertex projection transformation");
        $display("clip: x=%h y=%h z=%h w=%h",
                dut.clip_x, dut.clip_y, dut.clip_z, dut.clip_w);

        // 透視除法：對各 clip 分量除以 clip_w，結果捨入為 FP32。
        // 在 HOLD 後檢查 NDC_CAPTURE 實際存下的結果。
        if (dut.ndc_x !== 32'h3EACBEFB)
            $fatal(1, "FAIL: ndc_x expected=3eacbefb actual=%h",
                dut.ndc_x);

        if (dut.ndc_y !== 32'h3CAB155B)
            $fatal(1, "FAIL: ndc_y expected=3cab155b actual=%h",
                dut.ndc_y);

        if (dut.ndc_z !== 32'h3F7BBCCD)
            $fatal(1, "FAIL: ndc_z expected=3f7bbccd actual=%h",
                dut.ndc_z);

        $display("PASS: first vertex perspective division");
        $display("ndc: x=%h y=%h z=%h",
                dut.ndc_x, dut.ndc_y, dut.ndc_z);

        // 此檢查配合目前限定 p1 的階段測試。
        if (dut.width_fp !== 32'h43200000)
            $fatal(1, "FAIL: width_fp expected=43200000 actual=%h",
                dut.width_fp);

        if (dut.height_fp !== 32'h43200000)
            $fatal(1, "FAIL: height_fp expected=43200000 actual=%h",
                dut.height_fp);

        $display("PASS: frame dimensions converted to FP32");

        if (dut.x_offset !== 32'h3FAB2FBF)
            $fatal(1, "FAIL: x_offset expected=3fab2fbf actual=%h",
                dut.x_offset);

        if (dut.y_offset !== 32'h3F7AA755)
            $fatal(1, "FAIL: y_offset expected=3f7aa755 actual=%h",
                dut.y_offset);

        $display("PASS: screen coordinate offsets");

        if (dut.screen_x !== 32'h42D5FBAF)
            $fatal(1, "FAIL: screen_x expected=42d5fbaf actual=%h",
                dut.screen_x);

        if (dut.screen_y !== 32'h429CA895)
            $fatal(1, "FAIL: screen_y expected=429ca895 actual=%h",
                dut.screen_y);

        $display("PASS: first vertex screen transformation");
        $display("screen: x=%h y=%h", dut.screen_x, dut.screen_y);

        // Check committed SRAM contents, rather than only the output bus.
        if (vertex_mem.mem[0] !== 32'h42D5FBAF)
            $fatal(1, "FAIL: vertex SRAM[0] expected=42d5fbaf actual=%h",
                vertex_mem.mem[0]);

        if (vertex_mem.mem[1] !== 32'h429CA895)
            $fatal(1, "FAIL: vertex SRAM[1] expected=429ca895 actual=%h",
                vertex_mem.mem[1]);

        if (vertex_mem.mem[2] !== original_vertex[2])
            $fatal(1, "FAIL: vertex SRAM[2] changed expected=%h actual=%h",
                original_vertex[2], vertex_mem.mem[2]);

        if (vertex_write_count !== 2)
            $fatal(1, "FAIL: expected exactly 2 vertex writes, actual=%0d",
                vertex_write_count);

        if (wev !== 1'b0)
            $fatal(1, "FAIL: wev must be 0 after writeback, actual=%b", wev);

        // Observe two more write edges to catch a repeated write or HOLD exit.
        repeat (2) begin
            @(negedge clk);
            if ((dut.state !== dut.HOLD) || (wev !== 1'b0) ||
                (vertex_write_count !== 2))
                $fatal(1, "FAIL: unstable HOLD or repeated vertex write");
            if ((vertex_mem.mem[0] !== 32'h42D5FBAF) ||
                (vertex_mem.mem[1] !== 32'h429CA895) ||
                (vertex_mem.mem[2] !== original_vertex[2]))
                $fatal(1, "FAIL: vertex SRAM changed after writeback");
        end

        $display("PASS: first vertex SRAM writeback (2 writes, original z preserved)");
        $display("vertex SRAM: [0]=%h [1]=%h [2]=%h",
                vertex_mem.mem[0], vertex_mem.mem[1], vertex_mem.mem[2]);
        
        $finish;

    end
endmodule
