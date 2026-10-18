module core (
    input clk, 
    input rstn,
    input [7:0] width, 
    input [7:0] height,
    input [15:0] nvertex, 
    input [15:0] ntriangle,
    input [31:0] matrix, 
    input valid,
    output reg finish,
    output reg [19:0] addrv, 
    output reg wev, 
    output reg [31:0] wdatav, 
    input [31:0] rdatav,
    output reg [19:0] addri, 
    output reg wei, 
    output reg [31:0] wdatai, 
    input [31:0] rdatai,
    output reg [19:0] addrf, 
    output reg wef, 
    output reg [31:0] wdataf, 
    input [31:0] rdataf
);
    // ===== FSM state encoding =====
    localparam WAIT_MATRIX    = 5'd0;
    localparam READ_X_ADDR    = 5'd1;
    localparam READ_X_WAIT    = 5'd2;
    localparam READ_X_CAPTURE = 5'd3;
    localparam READ_Y_ADDR    = 5'd4;
    localparam READ_Y_WAIT    = 5'd5;
    localparam READ_Y_CAPTURE = 5'd6;
    localparam READ_Z_ADDR    = 5'd7;
    localparam READ_Z_WAIT    = 5'd8;
    localparam READ_Z_CAPTURE = 5'd9;
    localparam VIEW_CAPTURE   = 5'd10;
    localparam PROJ_CAPTURE   = 5'd11;
    localparam HOLD           = 5'd12;
    localparam NDC_CAPTURE    = 5'd13;
    localparam SCREEN_CAPTURE = 5'd14;
    localparam WRITE_X    = 5'd15;
    localparam WRITE_Y    = 5'd16;
    localparam WRITE_DONE = 5'd18;
    localparam NEXT_VERTEX = 5'd19;

    // ===== Constants =====
    localparam [31:0] FP_ONE = 32'h3F800000;    // Homogeneous coordinate w = 1
    localparam [31:0] FP_HALF = 32'h3F000000;

    // ===== FSM state register =====
    reg [4:0] state;
    reg [4:0] next_state;

    // ===== Matrix capture (streaming input from `matrix` port) =====
    reg [31:0] matrix_buf [0:31];
    reg [4:0]  matrix_count;
    reg [4:0]  next_matrix_count;
    reg        matrix_done;
    integer matrix_reset_idx;

    // ===== Stage 1: raw vertex read-back (from vertex memory) =====
    reg  [31:0] vertex_x;
    reg  [31:0] vertex_y;
    reg  [31:0] vertex_z;
    wire [31:0] q [0:3];              // homogeneous coordinate (x, y, z, 1)

    // ===== Stage 2: view transform  q' = Mv * q =====
    wire [31:0] view_result [0:3];    // combinational dot-product outputs
    reg  [31:0] view_x;
    reg  [31:0] view_y;
    reg  [31:0] view_z;
    reg  [31:0] view_w;               // captured version of view_result

    // ===== Stage 3: projection transform  q'' = Mp * q' =====
    wire [31:0] clip_result [0:3];    // combinational dot-product outputs
    reg  [31:0] clip_x;
    reg  [31:0] clip_y;
    reg  [31:0] clip_z;
    reg  [31:0] clip_w;               // captured version of clip_result
    
    // ===== Stage 4: clip space to NDC (perspective divide) =====
    wire [31:0] ndc_x_result;
    wire [31:0] ndc_y_result;
    wire [31:0] ndc_z_result;
    wire [7:0] ndc_x_status;
    wire [7:0] ndc_y_status;
    wire [7:0] ndc_z_status;

    reg [31:0] ndc_x;
    reg [31:0] ndc_y;
    reg [31:0] ndc_z;

    // ===== Stage 5: Convert the NDC of the vertex to screen space =====
    wire [31:0] width_fp;
    wire [31:0] height_fp;
    wire [7:0] width_fp_status;
    wire [7:0] height_fp_status;

    wire [31:0] x_offset;
    wire [31:0] y_offset;
    wire [7:0] x_offset_status;
    wire [7:0] y_offset_status;

    wire [31:0] x_half;
    wire [31:0] y_half;
    wire [31:0] screen_x_result;
    wire [31:0] screen_y_result;

    wire [7:0] x_half_status;
    wire [7:0] y_half_status;
    wire [7:0] screen_x_status;
    wire [7:0] screen_y_status;

    reg [31:0] screen_x;
    reg [31:0] screen_y;

    // ===== process all vertices
    reg [15:0] vertex_idx;
    reg [19:0] vertex_base;

    //datapath
    assign q[0] = vertex_x;
    assign q[1] = vertex_y;
    assign q[2] = vertex_z;
    assign q[3] = FP_ONE;

    fp_dot4 u_view_x (
        .a0(matrix_buf[0]),
        .a1(matrix_buf[1]),
        .a2(matrix_buf[2]),
        .a3(matrix_buf[3]),

        .b0(q[0]),
        .b1(q[1]),
        .b2(q[2]),
        .b3(q[3]),

        .result(view_result[0])
    );

    fp_dot4 u_view_y (
        .a0(matrix_buf[4]),
        .a1(matrix_buf[5]),
        .a2(matrix_buf[6]),
        .a3(matrix_buf[7]),

        .b0(q[0]),
        .b1(q[1]),
        .b2(q[2]),
        .b3(q[3]),

        .result(view_result[1])
    );

    fp_dot4 u_view_z (
        .a0(matrix_buf[8]),
        .a1(matrix_buf[9]),
        .a2(matrix_buf[10]),
        .a3(matrix_buf[11]),

        .b0(q[0]),
        .b1(q[1]),
        .b2(q[2]),
        .b3(q[3]),

        .result(view_result[2])
    );

    fp_dot4 u_view_w (
        .a0(matrix_buf[12]),
        .a1(matrix_buf[13]),
        .a2(matrix_buf[14]),
        .a3(matrix_buf[15]),

        .b0(q[0]),
        .b1(q[1]),
        .b2(q[2]),
        .b3(q[3]),

        .result(view_result[3])
    );

    fp_dot4 u_proj_x (
        .a0(matrix_buf[16]),
        .a1(matrix_buf[17]),
        .a2(matrix_buf[18]),
        .a3(matrix_buf[19]),

        .b0(view_x),
        .b1(view_y),
        .b2(view_z),
        .b3(view_w),

        .result(clip_result[0])
    );

    fp_dot4 u_proj_y (
        .a0(matrix_buf[20]),
        .a1(matrix_buf[21]),
        .a2(matrix_buf[22]),
        .a3(matrix_buf[23]),

        .b0(view_x),
        .b1(view_y),
        .b2(view_z),
        .b3(view_w),

        .result(clip_result[1])
    );
    fp_dot4 u_proj_z (
        .a0(matrix_buf[24]),
        .a1(matrix_buf[25]),
        .a2(matrix_buf[26]),
        .a3(matrix_buf[27]),

        .b0(view_x),
        .b1(view_y),
        .b2(view_z),
        .b3(view_w),

        .result(clip_result[2])
    );

    fp_dot4 u_proj_w (
        .a0(matrix_buf[28]),
        .a1(matrix_buf[29]),
        .a2(matrix_buf[30]),
        .a3(matrix_buf[31]),

        .b0(view_x),
        .b1(view_y),
        .b2(view_z),
        .b3(view_w),

        .result(clip_result[3])
    );
    
    DW_fp_div #(
        .sig_width(23),
        .exp_width(8),
        .ieee_compliance(0)
    ) u_ndc_x (
        .a(clip_x),
        .b(clip_w),
        .rnd(3'b000),
        .z(ndc_x_result),
        .status(ndc_x_status)
    );

    DW_fp_div #(
        .sig_width(23),
        .exp_width(8),
        .ieee_compliance(0)
    ) u_ndc_y (
        .a(clip_y),
        .b(clip_w),
        .rnd(3'b000),
        .z(ndc_y_result),
        .status(ndc_y_status)
    );

    DW_fp_div #(
        .sig_width(23),
        .exp_width(8),
        .ieee_compliance(0)
    ) u_ndc_z (
        .a(clip_z),
        .b(clip_w),
        .rnd(3'b000),
        .z(ndc_z_result),
        .status(ndc_z_status)
    );

    DW_fp_i2flt #(
        .sig_width(23),
        .exp_width(8),
        .isize(32),
        .isign(0)
    ) u_width_to_fp (
        .a({24'd0, width}),
        .rnd(3'b000),
        .z(width_fp),
        .status(width_fp_status)
    );

    DW_fp_i2flt #(
        .sig_width(23),
        .exp_width(8),
        .isize(32),
        .isign(0)
    ) u_height_to_fp (
        .a({24'd0, height}),
        .rnd(3'b000),
        .z(height_fp),
        .status(height_fp_status)
    );

    DW_fp_add #(
        .sig_width(23),
        .exp_width(8),
        .ieee_compliance(0)
    ) u_x_offset (
        .a(ndc_x),
        .b(FP_ONE),
        .rnd(3'b000),
        .z(x_offset),
        .status(x_offset_status)
    );

    DW_fp_sub #(
        .sig_width(23),
        .exp_width(8),
        .ieee_compliance(0)
    ) u_y_offset (
        .a(FP_ONE),
        .b(ndc_y),
        .rnd(3'b000),
        .z(y_offset),
        .status(y_offset_status)
    );

    DW_fp_mult #(
        .sig_width(23),
        .exp_width(8),
        .ieee_compliance(0)
    ) u_x_half (
        .a(x_offset),
        .b(FP_HALF),
        .rnd(3'b000),
        .z(x_half),
        .status(x_half_status)
    );

    DW_fp_mult #(
        .sig_width(23),
        .exp_width(8),
        .ieee_compliance(0)
    ) u_screen_x (
        .a(x_half),
        .b(width_fp),
        .rnd(3'b000),
        .z(screen_x_result),
        .status(screen_x_status)
    );

    DW_fp_mult #(
        .sig_width(23),
        .exp_width(8),
        .ieee_compliance(0)
    ) u_y_half (
        .a(y_offset),
        .b(FP_HALF),
        .rnd(3'b000),
        .z(y_half),
        .status(y_half_status)
    );

    DW_fp_mult #(
        .sig_width(23),
        .exp_width(8),
        .ieee_compliance(0)
    ) u_screen_y (
        .a(y_half),
        .b(height_fp),
        .rnd(3'b000),
        .z(screen_y_result),
        .status(screen_y_status)
    );

    // ===== Matrix counter: combinational next value and clocked register =====
    always @(*) begin
        next_matrix_count = matrix_count;
        if (valid && !matrix_done) begin
            if (matrix_count == 5'd31)
                next_matrix_count = 5'd0;
            else
                next_matrix_count = matrix_count + 5'd1;
        end
    end

    always @(posedge clk or negedge rstn) begin
        if (!rstn)
            matrix_count <= 5'd0;
        else
            matrix_count <= next_matrix_count;
    end

    // Reset all matrix registers so rstn is not inferred as their data enable.
    always @(posedge clk or negedge rstn) begin
        if (!rstn) begin
            matrix_done <= 1'b0;
            for (matrix_reset_idx = 0; matrix_reset_idx < 32;
                 matrix_reset_idx = matrix_reset_idx + 1)
                matrix_buf[matrix_reset_idx] <= 32'd0;
        end else if (valid && !matrix_done) begin
            matrix_buf[matrix_count] <= matrix;
            if (matrix_count == 5'd31)
                matrix_done <= 1'b1;
        end
    end

    // ===== FSM next-state logic: no storage and no clocked assignments =====
    always @(*) begin
        next_state = WAIT_MATRIX;
        case (state)
            WAIT_MATRIX: begin
                next_state = WAIT_MATRIX;
                if (matrix_done) begin
                    if (nvertex == 16'd0)
                        next_state = HOLD;
                    else
                        next_state = READ_X_ADDR;
                end
            end
            READ_X_ADDR:    next_state = READ_X_WAIT;
            READ_X_WAIT:    next_state = READ_X_CAPTURE;
            READ_X_CAPTURE: next_state = READ_Y_ADDR;
            READ_Y_ADDR:    next_state = READ_Y_WAIT;
            READ_Y_WAIT:    next_state = READ_Y_CAPTURE;
            READ_Y_CAPTURE: next_state = READ_Z_ADDR;
            READ_Z_ADDR:    next_state = READ_Z_WAIT;
            READ_Z_WAIT:    next_state = READ_Z_CAPTURE;
            READ_Z_CAPTURE: next_state = VIEW_CAPTURE;
            VIEW_CAPTURE:   next_state = PROJ_CAPTURE;
            PROJ_CAPTURE:   next_state = NDC_CAPTURE;
            NDC_CAPTURE:    next_state = SCREEN_CAPTURE;
            SCREEN_CAPTURE: next_state = WRITE_X;
            WRITE_X:        next_state = WRITE_Y;
            WRITE_Y:        next_state = WRITE_DONE;
            WRITE_DONE:     next_state = NEXT_VERTEX;
            NEXT_VERTEX: begin
                if (vertex_idx == nvertex - 16'd1)
                    next_state = HOLD;
                else
                    next_state = READ_X_ADDR;
            end
            HOLD: next_state = HOLD;
            default: next_state = WAIT_MATRIX;
        endcase
    end

    // ===== FSM state register =====
    always @(posedge clk or negedge rstn) begin
        if (!rstn)
            state <= WAIT_MATRIX;
        else
            state <= next_state;
    end

    // ===== Clocked datapath and SRAM outputs =====
    // Outputs retain their rising-edge timing after separating the FSM logic.
    always @(posedge clk or negedge rstn) begin
        if (!rstn) begin
            addrv       <= 20'd0;
            wev         <= 1'b0;
            wdatav      <= 32'd0;
            vertex_x    <= 32'd0;
            vertex_y    <= 32'd0;
            vertex_z    <= 32'd0;
            view_x      <= 32'd0;
            view_y      <= 32'd0;
            view_z      <= 32'd0;
            view_w      <= 32'd0;
            clip_x      <= 32'd0;
            clip_y      <= 32'd0;
            clip_z      <= 32'd0;
            clip_w      <= 32'd0;
            ndc_x       <= 32'd0;
            ndc_y       <= 32'd0;
            ndc_z       <= 32'd0;
            screen_x    <= 32'd0;
            screen_y    <= 32'd0;
            vertex_idx  <= 16'd0;
            vertex_base <= 20'd0;
            finish      <= 1'b0;
            addri       <= 20'd0;
            wei         <= 1'b0;
            wdatai      <= 32'd0;
            addrf       <= 20'd0;
            wef         <= 1'b0;
            wdataf      <= 32'd0;
        end else begin
            // These interfaces are idle until triangle/frame processing is added.
            // Assign normal-operation values as well as reset values: reset-only
            // assignments would describe unnecessary reset-controlled storage.
            finish <= 1'b0;
            addri  <= 20'd0;
            wei    <= 1'b0;
            wdatai <= 32'd0;
            addrf  <= 20'd0;
            wef    <= 1'b0;
            wdataf <= 32'd0;

            case (state)
                READ_X_ADDR: begin
                    addrv <= vertex_base;
                    wev   <= 1'b0;
                end
                READ_X_CAPTURE: vertex_x <= rdatav;
                READ_Y_ADDR: begin
                    addrv <= vertex_base + 20'd1;
                    wev   <= 1'b0;
                end
                READ_Y_CAPTURE: vertex_y <= rdatav;
                READ_Z_ADDR: begin
                    addrv <= vertex_base + 20'd2;
                    wev   <= 1'b0;
                end
                READ_Z_CAPTURE: vertex_z <= rdatav;
                VIEW_CAPTURE: begin
                    view_x <= view_result[0];
                    view_y <= view_result[1];
                    view_z <= view_result[2];
                    view_w <= view_result[3];
                end
                PROJ_CAPTURE: begin
                    clip_x <= clip_result[0];
                    clip_y <= clip_result[1];
                    clip_z <= clip_result[2];
                    clip_w <= clip_result[3];
                end
                NDC_CAPTURE: begin
                    ndc_x <= ndc_x_result;
                    ndc_y <= ndc_y_result;
                    ndc_z <= ndc_z_result;
                end
                SCREEN_CAPTURE: begin
                    screen_x <= screen_x_result;
                    screen_y <= screen_y_result;
                end
                WRITE_X: begin
                    addrv  <= vertex_base;
                    wdatav <= screen_x;
                    wev    <= 1'b1;
                end
                WRITE_Y: begin
                    addrv  <= vertex_base + 20'd1;
                    wdatav <= screen_y;
                    wev    <= 1'b1;
                end
                WRITE_DONE: wev <= 1'b0;
                NEXT_VERTEX: begin
                    if (vertex_idx != nvertex - 16'd1) begin
                        vertex_idx  <= vertex_idx + 16'd1;
                        vertex_base <= vertex_base + 20'd3;
                    end
                end
                default: begin
                    // Clocked registers hold their previous values.
                end
            endcase
        end
    end
endmodule
