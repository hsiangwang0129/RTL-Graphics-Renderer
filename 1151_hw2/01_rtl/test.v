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

        select_pattern;
        $readmemh(vertex_file, vertex_mem.mem);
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

endmodule
