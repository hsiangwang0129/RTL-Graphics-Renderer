module core #(
    parameter SCREEN_CACHE_ENTRIES = 65536,
    parameter SCREEN_CACHE_ENABLE = 1
) (
    input             clk,
    input             rstn,
    input      [7:0]  width,
    input      [7:0]  height,
    input      [15:0] nvertex,
    input      [15:0] ntriangle,
    input      [31:0] matrix,
    input             valid,
    output reg        finish,
    output reg [19:0] addrv,
    output reg        wev,
    output reg [31:0] wdatav,
    input      [31:0] rdatav,
    output reg [19:0] addri,
    output reg        wei,
    output reg [31:0] wdatai,
    input      [31:0] rdatai,
    output reg [19:0] addrf,
    output reg        wef,
    output reg [31:0] wdataf,
    input      [31:0] rdataf
);
    // ===== FSM state encoding (numeric values preserved) =====
    localparam WAIT_MATRIX    = 6'd0;
    localparam READ_X_ADDR    = 6'd1;
    localparam READ_X_WAIT    = 6'd2;
    localparam READ_X_CAPTURE = 6'd3;
    localparam READ_Y_CAPTURE = 6'd6;
    localparam READ_Z_CAPTURE = 6'd9;
    localparam VIEW_CAPTURE   = 6'd10;
    localparam PROJ_CAPTURE   = 6'd11;
    localparam HOLD           = 6'd12;
    localparam NDC_CAPTURE    = 6'd13;
    localparam SCREEN_CAPTURE = 6'd14;
    localparam WRITE_Y        = 6'd16;
    localparam WRITE_DONE     = 6'd18;
    localparam READ_I_ADDR    = 6'd20;
    localparam READ_I_WAIT    = 6'd21;
    localparam READ_I_CAPTURE = 6'd22;
    localparam READ_J_CAPTURE = 6'd25;
    localparam READ_K_CAPTURE = 6'd28;
    localparam READ_TRI_ADDR    = 6'd29;
    localparam READ_TRI_WAIT    = 6'd30;
    localparam READ_TRI_CAPTURE = 6'd31;
    localparam BBOX_CAPTURE    = 6'd32;
    localparam PIXEL_SCAN      = 6'd34;
    localparam NEXT_TRIANGLE   = 6'd35;
    localparam READ_TRI_Y_CAPTURE = 6'd36;

    // ===== Constants =====
    localparam [31:0] FP_ONE  = 32'h3F800000;  // Homogeneous coordinate w = 1
    localparam [31:0] FP_HALF = 32'h3F000000;

    // ===== Matrix capture (streaming input from `matrix` port) =====
    reg [31:0] matrix_buf        [0:31];
    reg [4:0]  matrix_count;
    reg [4:0]  next_matrix_count;
    reg        matrix_done;
    integer matrix_reset_idx;

    // ===== Vertex iteration =====
    reg [15:0] vertex_idx;
    reg [19:0] vertex_base;

    // ===== FSM registers =====
    reg [5:0] state;
    reg [5:0] next_state;

    // ===== Stage 1: raw vertex read-back (from vertex memory) =====
    reg  [31:0] vertex_x;
    reg  [31:0] vertex_y;
    reg  [31:0] vertex_z;
    wire [31:0] q [0:3];  // Homogeneous coordinate (x, y, z, 1)

    // ===== Stage 2: view transform q' = Mv * q =====
    wire [31:0] view_result [0:3];  // Combinational dot-product outputs
    reg  [31:0] view_x;
    reg  [31:0] view_y;
    reg  [31:0] view_z;
    reg  [31:0] view_w;             // Captured version of view_result

    // ===== Stage 3: projection transform q'' = Mp * q' =====
    wire [31:0] clip_result [0:3];  // Combinational dot-product outputs
    reg  [31:0] clip_x;
    reg  [31:0] clip_y;
    reg  [31:0] clip_z;
    reg  [31:0] clip_w;             // Captured version of clip_result

    // ===== Stage 4: perspective divide from clip space to NDC =====
    wire [31:0] ndc_x_result;
    wire [31:0] ndc_y_result;
    wire [31:0] ndc_z_result;
    wire [7:0] ndc_x_status;
    wire [7:0] ndc_y_status;
    wire [7:0] ndc_z_status;

    reg [31:0] ndc_x;
    reg [31:0] ndc_y;
    reg [31:0] ndc_z;

    // ===== Stage 5: convert NDC to screen space =====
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

    // ===== Stage 6: triangle assembly ======
    reg [15:0] triangle_idx;
    reg [19:0] triangle_base;
    reg [31:0] tri_i;
    reg [31:0] tri_j;
    reg [31:0] tri_k;
    reg [31:0] tri_ix, tri_iy;
    reg [31:0] tri_jx, tri_jy;
    reg [31:0] tri_kx, tri_ky;
    reg [2:0]  tri_coord_count;
    reg [2:0] next_tri_coord_count;
    reg [31:0] tri_miss_x;
    wire [31:0] tri_vertex_id = (tri_coord_count == 3'd0) ? tri_i :
        (tri_coord_count == 3'd2) ? tri_j : tri_k;
    wire tri_cache_hit;
    wire [31:0] tri_cache_x, tri_cache_y;

    generate
        if (SCREEN_CACHE_ENABLE) begin : g_screen_cache
            screen_vertex_cache #(.ENTRIES(SCREEN_CACHE_ENTRIES)) u_cache (
                .clk(clk), .rstn(rstn),
                .lookup_en(state == READ_TRI_ADDR), .lookup_tag(tri_vertex_id[15:0]),
                .hit(tri_cache_hit), .x(tri_cache_x), .y(tri_cache_y),
                .fill_en(state == READ_TRI_Y_CAPTURE),
                .fill_x(tri_miss_x), .fill_y(rdatav)
            );
        end else begin : g_no_screen_cache
            assign tri_cache_hit = 1'b0;
            assign tri_cache_x = 32'd0;
            assign tri_cache_y = 32'd0;
        end
    endgenerate
    reg        bbox_outside;
    wire        tri_ix_lt_jx;
    wire [31:0] min_ij_x;
    wire [31:0] max_ij_x;
    wire min_ij_x_lt_kx;
    wire max_ij_x_lt_kx;
    wire [31:0] bbox_min_x_result;
    wire [31:0] bbox_max_x_result;
    wire        tri_iy_lt_jy;
    wire [31:0] min_ij_y;
    wire [31:0] max_ij_y;
    wire min_ij_y_lt_ky;
    wire max_ij_y_lt_ky;
    wire [31:0] bbox_min_y_result;
    wire [31:0] bbox_max_y_result;
    wire bbox_max_x_lt_zero;
    wire bbox_min_x_eq_width;
    wire bbox_min_x_gt_width;
    wire bbox_max_y_lt_zero;
    wire bbox_min_y_eq_height;
    wire bbox_min_y_gt_height;
    wire bbox_outside_x;
    wire bbox_outside_y;
    wire bbox_outside_result;

    // Inclusive integer pixel bounds; use only when bbox_outside is low.
    reg [7:0] bbox_x_start, bbox_x_end;
    reg [7:0] bbox_y_start, bbox_y_end;
    wire bbox_max_x_gt_width;
    wire bbox_max_y_gt_height;
    wire [31:0] bbox_min_x_clamped, bbox_max_x_clamped;
    wire [31:0] bbox_min_y_clamped, bbox_max_y_clamped;
    wire [31:0] bbox_min_x_int, bbox_max_x_int;
    wire [31:0] bbox_min_y_int, bbox_max_y_int;
    wire [7:0] bbox_min_x_int_status, bbox_max_x_int_status;
    wire [7:0] bbox_min_y_int_status, bbox_max_y_int_status;
    wire [7:0] viewport_max_x, viewport_max_y;
    wire [7:0] bbox_x_start_result, bbox_x_end_result;
    wire [7:0] bbox_y_start_result, bbox_y_end_result;

    // ===== Stage 7: row-major traversal of bbox candidates =====
    reg [7:0] pixel_x, pixel_y;
    wire [31:0] pixel_x_fp, pixel_y_fp;
    wire [31:0] pixel_center_x, pixel_center_y;
    wire [7:0] pixel_x_fp_status, pixel_y_fp_status;
    wire [7:0] pixel_center_x_status, pixel_center_y_status;

    // ===== Stage 8: signed-area coverage for the current sample center =====
    wire [31:0] tri_area2;
    wire [31:0] edge_value [0:2];  // ijp, jkp, kip
    wire tri_area_gt_zero, tri_area_lt_zero, tri_area_unordered;
    wire [2:0] edge_eq_zero, edge_lt_zero, edge_gt_zero, edge_unordered;
    wire all_edges_nonnegative, all_edges_nonpositive;
    wire pixel_covered;  // Valid candidate coverage only during PIXEL_SCAN.

    // ===== Datapath: homogeneous input vector =====
    assign q[0] = vertex_x;
    assign q[1] = vertex_y;
    assign q[2] = vertex_z;
    assign q[3] = FP_ONE;

    // ===== Datapath: view transform =====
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

    // ===== Datapath: projection transform =====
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

    // ===== Datapath: clip space to NDC =====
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

    // ===== Datapath: integer viewport dimensions to FP32 =====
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

    // ===== Datapath: NDC offset and viewport scaling =====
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

    // ===== Datapath: pixel indices to FP32 sample centers =====
    // Combinational outputs for the current candidate; use during PIXEL_SCAN.
    // No extra state or register is needed between conversion and addition.
    DW_fp_i2flt #(
        .sig_width(23),
        .exp_width(8),
        .isize(32),
        .isign(0)
    ) u_pixel_x_to_fp (
        .a({24'd0, pixel_x}),
        .rnd(3'b000),
        .z(pixel_x_fp),
        .status(pixel_x_fp_status)
    );

    DW_fp_i2flt #(
        .sig_width(23),
        .exp_width(8),
        .isize(32),
        .isign(0)
    ) u_pixel_y_to_fp (
        .a({24'd0, pixel_y}),
        .rnd(3'b000),
        .z(pixel_y_fp),
        .status(pixel_y_fp_status)
    );

    DW_fp_add #(
        .sig_width(23),
        .exp_width(8),
        .ieee_compliance(0)
    ) u_pixel_center_x (
        .a(pixel_x_fp),
        .b(FP_HALF),
        .rnd(3'b000),
        .z(pixel_center_x),
        .status(pixel_center_x_status)
    );

    DW_fp_add #(
        .sig_width(23),
        .exp_width(8),
        .ieee_compliance(0)
    ) u_pixel_center_y (
        .a(pixel_y_fp),
        .b(FP_HALF),
        .rnd(3'b000),
        .z(pixel_center_y),
        .status(pixel_center_y_status)
    );

    // ===== Datapath: triangle orientation and three parallel edge tests =====
    fp_edge u_triangle_area (
        .ax(tri_ix), .ay(tri_iy), .bx(tri_jx), .by(tri_jy),
        .px(tri_kx), .py(tri_ky), .area2(tri_area2)
    );
    fp_edge u_edge_ij (
        .ax(tri_ix), .ay(tri_iy), .bx(tri_jx), .by(tri_jy),
        .px(pixel_center_x), .py(pixel_center_y), .area2(edge_value[0])
    );
    fp_edge u_edge_jk (
        .ax(tri_jx), .ay(tri_jy), .bx(tri_kx), .by(tri_ky),
        .px(pixel_center_x), .py(pixel_center_y), .area2(edge_value[1])
    );
    fp_edge u_edge_ki (
        .ax(tri_kx), .ay(tri_ky), .bx(tri_ix), .by(tri_iy),
        .px(pixel_center_x), .py(pixel_center_y), .area2(edge_value[2])
    );

    DW_fp_cmp #(.sig_width(23), .exp_width(8), .ieee_compliance(0)) u_cmp_triangle_area (
        .a(tri_area2), .b(32'd0), .zctr(1'b0),
        .aeqb(), .altb(tri_area_lt_zero), .agtb(tri_area_gt_zero),
        .unordered(tri_area_unordered), .z0(), .z1(), .status0(), .status1()
    );
    genvar edge_idx;
    generate
        for (edge_idx = 0; edge_idx < 3; edge_idx = edge_idx + 1) begin : g_edge_compare
            DW_fp_cmp #(.sig_width(23), .exp_width(8), .ieee_compliance(0)) u_cmp_zero (
                .a(edge_value[edge_idx]), .b(32'd0), .zctr(1'b0),
                .aeqb(edge_eq_zero[edge_idx]), .altb(edge_lt_zero[edge_idx]),
                .agtb(edge_gt_zero[edge_idx]), .unordered(edge_unordered[edge_idx]),
                .z0(), .z1(), .status0(), .status1()
            );
        end
    endgenerate

    // Equality includes either sign of FP zero, so triangle edges are covered.
    // A zero-area main triangle satisfies neither strict orientation test.
    assign all_edges_nonnegative = &(edge_gt_zero | edge_eq_zero);
    assign all_edges_nonpositive = &(edge_lt_zero | edge_eq_zero);
    assign pixel_covered = (state == PIXEL_SCAN) && !bbox_outside &&
                           !tri_area_unordered && !(|edge_unordered) &&
                           ((tri_area_gt_zero && all_edges_nonnegative) ||
                            (tri_area_lt_zero && all_edges_nonpositive));

    // ===== DW_fp comparison for triangle bounding box =====
    DW_fp_cmp #(
        .sig_width(23),
        .exp_width(8),
        .ieee_compliance(0)
    ) u_cmp_ix_jx (
        .a(tri_ix),
        .b(tri_jx),
        .zctr(1'b0),
        .aeqb(),
        .altb(tri_ix_lt_jx),
        .agtb(),
        .unordered(),
        .z0(),
        .z1(),
        .status0(),
        .status1()
    );

    assign min_ij_x = tri_ix_lt_jx ? tri_ix : tri_jx;
    assign max_ij_x = tri_ix_lt_jx ? tri_jx : tri_ix;

    DW_fp_cmp #(
        .sig_width(23),
        .exp_width(8),
        .ieee_compliance(0)
    ) u_cmp_min_ij_x_kx (
        .a(min_ij_x),
        .b(tri_kx),
        .zctr(1'b0),
        .aeqb(),
        .altb(min_ij_x_lt_kx),
        .agtb(),
        .unordered(),
        .z0(),
        .z1(),
        .status0(),
        .status1()
    );

    DW_fp_cmp #(
        .sig_width(23),
        .exp_width(8),
        .ieee_compliance(0)
    ) u_cmp_max_ij_x_kx (
        .a(max_ij_x),
        .b(tri_kx),
        .zctr(1'b0),
        .aeqb(),
        .altb(max_ij_x_lt_kx),
        .agtb(),
        .unordered(),
        .z0(),
        .z1(),
        .status0(),
        .status1()
    );

    assign bbox_min_x_result =
        min_ij_x_lt_kx ? min_ij_x : tri_kx;

    assign bbox_max_x_result =
        max_ij_x_lt_kx ? tri_kx : max_ij_x;

    DW_fp_cmp #(
        .sig_width(23),
        .exp_width(8),
        .ieee_compliance(0)
    ) u_cmp_iy_jy (
        .a(tri_iy),
        .b(tri_jy),
        .zctr(1'b0),
        .aeqb(),
        .altb(tri_iy_lt_jy),
        .agtb(),
        .unordered(),
        .z0(),
        .z1(),
        .status0(),
        .status1()
    );

    assign min_ij_y = tri_iy_lt_jy ? tri_iy : tri_jy;
    assign max_ij_y = tri_iy_lt_jy ? tri_jy : tri_iy;

    DW_fp_cmp #(
        .sig_width(23),
        .exp_width(8),
        .ieee_compliance(0)
    ) u_cmp_min_ij_y_ky (
        .a(min_ij_y),
        .b(tri_ky),
        .zctr(1'b0),
        .aeqb(),
        .altb(min_ij_y_lt_ky),
        .agtb(),
        .unordered(),
        .z0(),
        .z1(),
        .status0(),
        .status1()
    );

    DW_fp_cmp #(
        .sig_width(23),
        .exp_width(8),
        .ieee_compliance(0)
    ) u_cmp_max_ij_y_ky (
        .a(max_ij_y),
        .b(tri_ky),
        .zctr(1'b0),
        .aeqb(),
        .altb(max_ij_y_lt_ky),
        .agtb(),
        .unordered(),
        .z0(),
        .z1(),
        .status0(),
        .status1()
    );

    assign bbox_min_y_result =
        min_ij_y_lt_ky ? min_ij_y : tri_ky;

    assign bbox_max_y_result =
        max_ij_y_lt_ky ? tri_ky : max_ij_y;

    // Compare the combinational bbox results so the bounds and outside flag
    // describe the same triangle when captured together in BBOX_CAPTURE.
    DW_fp_cmp #(
        .sig_width(23),
        .exp_width(8),
        .ieee_compliance(0)
    ) u_cmp_bbox_max_x_zero (
        .a(bbox_max_x_result),
        .b(32'h00000000),
        .zctr(1'b0),
        .aeqb(),
        .altb(bbox_max_x_lt_zero),
        .agtb(),
        .unordered(),
        .z0(),
        .z1(),
        .status0(),
        .status1()
    );

    DW_fp_cmp #(
        .sig_width(23),
        .exp_width(8),
        .ieee_compliance(0)
    ) u_cmp_bbox_min_x_width (
        .a(bbox_min_x_result),
        .b(width_fp),
        .zctr(1'b0),
        .aeqb(bbox_min_x_eq_width),
        .altb(),
        .agtb(bbox_min_x_gt_width),
        .unordered(),
        .z0(),
        .z1(),
        .status0(),
        .status1()
    );

    DW_fp_cmp #(
        .sig_width(23),
        .exp_width(8),
        .ieee_compliance(0)
    ) u_cmp_bbox_max_y_zero (
        .a(bbox_max_y_result),
        .b(32'h00000000),
        .zctr(1'b0),
        .aeqb(),
        .altb(bbox_max_y_lt_zero),
        .agtb(),
        .unordered(),
        .z0(),
        .z1(),
        .status0(),
        .status1()
    );

    DW_fp_cmp #(
        .sig_width(23),
        .exp_width(8),
        .ieee_compliance(0)
    ) u_cmp_bbox_min_y_height (
        .a(bbox_min_y_result),
        .b(height_fp),
        .zctr(1'b0),
        .aeqb(bbox_min_y_eq_height),
        .altb(),
        .agtb(bbox_min_y_gt_height),
        .unordered(),
        .z0(),
        .z1(),
        .status0(),
        .status1()
    );

    // Conservative rejection only; remaining candidates still need coverage.
    assign bbox_outside_x =
        (width == 8'd0) || bbox_max_x_lt_zero ||
        bbox_min_x_eq_width || bbox_min_x_gt_width;

    assign bbox_outside_y =
        (height == 8'd0) || bbox_max_y_lt_zero ||
        bbox_min_y_eq_height || bbox_min_y_gt_height;

    assign bbox_outside_result = bbox_outside_x || bbox_outside_y;

    // Clamp bbox conversion inputs in FP32 before integer conversion.
    // Vertex coordinates and the original FP32 bbox remain available for
    // coverage and rejection; clamping only limits the pixel search range.
    DW_fp_cmp #(
        .sig_width(23),
        .exp_width(8),
        .ieee_compliance(0)
    ) u_cmp_bbox_max_x_width (
        .a(bbox_max_x_result),
        .b(width_fp),
        .zctr(1'b0),
        .aeqb(),
        .altb(),
        .agtb(bbox_max_x_gt_width),
        .unordered(),
        .z0(),
        .z1(),
        .status0(),
        .status1()
    );

    DW_fp_cmp #(
        .sig_width(23),
        .exp_width(8),
        .ieee_compliance(0)
    ) u_cmp_bbox_max_y_height (
        .a(bbox_max_y_result),
        .b(height_fp),
        .zctr(1'b0),
        .aeqb(),
        .altb(),
        .agtb(bbox_max_y_gt_height),
        .unordered(),
        .z0(),
        .z1(),
        .status0(),
        .status1()
    );

    assign bbox_min_x_clamped =
        bbox_min_x_result[31] ? 32'h00000000 :
        (bbox_min_x_eq_width || bbox_min_x_gt_width) ? width_fp :
        bbox_min_x_result;

    assign bbox_max_x_clamped =
        bbox_max_x_result[31] ? 32'h00000000 :
        bbox_max_x_gt_width ? width_fp : bbox_max_x_result;

    assign bbox_min_y_clamped =
        bbox_min_y_result[31] ? 32'h00000000 :
        (bbox_min_y_eq_height || bbox_min_y_gt_height) ? height_fp :
        bbox_min_y_result;

    assign bbox_max_y_clamped =
        bbox_max_y_result[31] ? 32'h00000000 :
        bbox_max_y_gt_height ? height_fp : bbox_max_y_result;

    // All conversion inputs are nonnegative and bounded by width/height
    // (at most 255). Rounding toward zero therefore implements floor.
    DW_fp_flt2i #(
        .sig_width(23),
        .exp_width(8),
        .isize(32),
        .ieee_compliance(0)
    ) u_bbox_min_x_to_int (
        .a(bbox_min_x_clamped),
        .rnd(3'b001),
        .z(bbox_min_x_int),
        .status(bbox_min_x_int_status)
    );

    DW_fp_flt2i #(
        .sig_width(23),
        .exp_width(8),
        .isize(32),
        .ieee_compliance(0)
    ) u_bbox_max_x_to_int (
        .a(bbox_max_x_clamped),
        .rnd(3'b001),
        .z(bbox_max_x_int),
        .status(bbox_max_x_int_status)
    );

    DW_fp_flt2i #(
        .sig_width(23),
        .exp_width(8),
        .isize(32),
        .ieee_compliance(0)
    ) u_bbox_min_y_to_int (
        .a(bbox_min_y_clamped),
        .rnd(3'b001),
        .z(bbox_min_y_int),
        .status(bbox_min_y_int_status)
    );

    DW_fp_flt2i #(
        .sig_width(23),
        .exp_width(8),
        .isize(32),
        .ieee_compliance(0)
    ) u_bbox_max_y_to_int (
        .a(bbox_max_y_clamped),
        .rnd(3'b001),
        .z(bbox_max_y_int),
        .status(bbox_max_y_int_status)
    );

    // Dimensions are pixel counts: the last valid index is dimension - 1.
    // Guard zero dimensions to avoid unsigned subtraction wrapping to 255.
    assign viewport_max_x = (width == 8'd0) ? 8'd0 : width - 8'd1;
    assign viewport_max_y = (height == 8'd0) ? 8'd0 : height - 8'd1;

    assign bbox_x_start_result =
        (bbox_min_x_int > {24'd0, viewport_max_x}) ?
        viewport_max_x : bbox_min_x_int[7:0];
    assign bbox_x_end_result =
        (bbox_max_x_int > {24'd0, viewport_max_x}) ?
        viewport_max_x : bbox_max_x_int[7:0];
    assign bbox_y_start_result =
        (bbox_min_y_int > {24'd0, viewport_max_y}) ?
        viewport_max_y : bbox_min_y_int[7:0];
    assign bbox_y_end_result =
        (bbox_max_y_int > {24'd0, viewport_max_y}) ?
        viewport_max_y : bbox_max_y_int[7:0];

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

    // ===== Triangle coordinate counter: combinational next value and clocked register =====
    always @(*) begin
        next_tri_coord_count = tri_coord_count;

        if (state == READ_K_CAPTURE)
            next_tri_coord_count = 3'd0;
        else if (((state == READ_TRI_ADDR) && tri_cache_hit) ||
                 (state == READ_TRI_Y_CAPTURE)) begin
            if (tri_coord_count == 3'd4)
                next_tri_coord_count = 3'd5;
            else
                next_tri_coord_count = tri_coord_count + 3'd2;
        end
    end

    always @(posedge clk or negedge rstn) begin
        if (!rstn) begin
            matrix_count <= 5'd0;
            tri_coord_count <= 3'd0;
        end else begin
            matrix_count <= next_matrix_count;
            tri_coord_count <= next_tri_coord_count;
        end
    end

    // ===== Matrix data and completion registers =====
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
            READ_X_CAPTURE: next_state = READ_Y_CAPTURE;
            READ_Y_CAPTURE: next_state = READ_Z_CAPTURE;
            READ_Z_CAPTURE: next_state = VIEW_CAPTURE;
            VIEW_CAPTURE:   next_state = PROJ_CAPTURE;
            PROJ_CAPTURE:   next_state = NDC_CAPTURE;
            NDC_CAPTURE:    next_state = SCREEN_CAPTURE;
            SCREEN_CAPTURE: next_state = WRITE_Y;
            WRITE_Y:        next_state = WRITE_DONE;
            // SRAM commits the y write on this edge; then advance or finish.
            WRITE_DONE: begin
                if (vertex_idx == nvertex - 16'd1) begin
                    if (ntriangle == 16'd0)
                        next_state = HOLD;
                    else
                        next_state = READ_I_ADDR;
                end else begin
                    next_state = READ_X_ADDR;
                end
            end
            READ_I_ADDR:    next_state = READ_I_WAIT;
            READ_I_WAIT:    next_state = READ_I_CAPTURE;
            READ_I_CAPTURE: next_state = READ_J_CAPTURE;
            READ_J_CAPTURE: next_state = READ_K_CAPTURE;
            READ_K_CAPTURE: next_state = READ_TRI_ADDR;
            READ_TRI_ADDR: begin
                if (!tri_cache_hit)
                    next_state = READ_TRI_WAIT;
                else if (tri_coord_count == 3'd4)
                    next_state = BBOX_CAPTURE;
                else
                    next_state = READ_TRI_ADDR;
            end
            READ_TRI_WAIT: next_state = READ_TRI_CAPTURE;
            READ_TRI_CAPTURE: next_state = READ_TRI_Y_CAPTURE;
            READ_TRI_Y_CAPTURE: begin
                if (tri_coord_count == 3'd4)
                    next_state = BBOX_CAPTURE;
                else
                    next_state = READ_TRI_ADDR;
            end

            BBOX_CAPTURE: begin
                // The registered outside flag still belongs to the previous bbox.
                if (bbox_outside_result)
                    next_state = NEXT_TRIANGLE;
                else
                    next_state = PIXEL_SCAN;
            end
            PIXEL_SCAN: begin
                if ((pixel_x == bbox_x_end) && (pixel_y == bbox_y_end))
                    next_state = NEXT_TRIANGLE;
                else
                    next_state = PIXEL_SCAN;
            end

            // The final candidate's registered Frame write commits on the
            // edge leaving this state, before finish becomes visible.
            NEXT_TRIANGLE: begin
                if (triangle_idx == ntriangle - 16'd1)
                    next_state = HOLD;
                else
                    next_state = READ_I_ADDR;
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
            addrv        <= 20'd0;
            wev          <= 1'b0;
            wdatav       <= 32'd0;
            vertex_x     <= 32'd0;
            vertex_y     <= 32'd0;
            vertex_z     <= 32'd0;
            view_x       <= 32'd0;
            view_y       <= 32'd0;
            view_z       <= 32'd0;
            view_w       <= 32'd0;
            clip_x       <= 32'd0;
            clip_y       <= 32'd0;
            clip_z       <= 32'd0;
            clip_w       <= 32'd0;
            ndc_x        <= 32'd0;
            ndc_y        <= 32'd0;
            ndc_z        <= 32'd0;
            tri_i        <= 32'd0;
            tri_j        <= 32'd0;
            tri_k        <= 32'd0;
            tri_miss_x   <= 32'd0;
            vertex_idx   <= 16'd0;
            vertex_base  <= 20'd0;
            triangle_idx <= 16'd0;
            triangle_base <= 20'd0;
            finish       <= 1'b0;
            addri        <= 20'd0;
            wei          <= 1'b0;
            wdatai       <= 32'd0;
            addrf        <= 20'd0;
            wef          <= 1'b0;
            wdataf       <= 32'd0;
            tri_ix       <= 32'd0;
            tri_iy       <= 32'd0;
            tri_jx       <= 32'd0;
            tri_jy       <= 32'd0;
            tri_kx       <= 32'd0;
            tri_ky       <= 32'd0;
            bbox_outside <= 1'b0;
            bbox_x_start <= 8'd0;
            bbox_x_end   <= 8'd0;
            bbox_y_start <= 8'd0;
            bbox_y_end   <= 8'd0;
            pixel_x      <= 8'd0;
            pixel_y      <= 8'd0;
        end else begin
            // Index memory is read-only; Frame writes are enabled only for
            // covered candidates below. SRAM consumes these registered outputs
            // on the following rising edge, including in NEXT_TRIANGLE.
            // Assign normal-operation values as well as reset values: reset-only
            // assignments would describe unnecessary reset-controlled storage.
            // Registered completion: the terminal transition occurs only
            // after vertex writes / the NEXT_TRIANGLE Frame-write drain.
            finish <= (next_state == HOLD);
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
                READ_X_WAIT: begin
                    // SRAM is reading x on this edge; queue y for the next edge.
                    addrv <= vertex_base + 20'd1;
                end
                READ_X_CAPTURE: begin
                    // Capture x while queuing z; rdatav is from an earlier address.
                    vertex_x <= rdatav;
                    addrv <= vertex_base + 20'd2;
                end
                READ_Y_CAPTURE: vertex_y <= rdatav;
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
                    // Capture screen x directly in the registered SRAM outputs.
                    addrv  <= vertex_base;
                    wdatav <= screen_x_result;
                    wev    <= 1'b1;
                end
                WRITE_Y: begin
                    // ndc_y holds until the next vertex, so this result is stable.
                    addrv  <= vertex_base + 20'd1;
                    wdatav <= screen_y_result;
                    wev    <= 1'b1;
                end
                WRITE_DONE: begin
                    // The old outputs commit y; disable further writes and advance.
                    wev <= 1'b0;
                    if (vertex_idx != nvertex - 16'd1) begin
                        vertex_idx  <= vertex_idx + 16'd1;
                        vertex_base <= vertex_base + 20'd3;
                    end
                end
                READ_I_ADDR: begin
                    addri <= triangle_base;
                    wei   <= 1'b0;
                end
                READ_I_WAIT: begin
                    // SRAM is reading i on this edge; queue j for the next edge.
                    addri <= triangle_base + 20'd1;
                end
                READ_I_CAPTURE: begin
                    // Capture i while queuing k. rdatai is from an earlier address.
                    tri_i <= rdatai;
                    addri <= triangle_base + 20'd2;
                end
                READ_J_CAPTURE: begin
                    tri_j <= rdatai;
                end
                READ_K_CAPTURE: begin
                    tri_k <= rdatai;
                end
                READ_TRI_ADDR: begin
                    if (tri_cache_hit) begin
                        case (tri_coord_count)
                            3'd0: begin tri_ix <= tri_cache_x; tri_iy <= tri_cache_y; end
                            3'd2: begin tri_jx <= tri_cache_x; tri_jy <= tri_cache_y; end
                            3'd4: begin tri_kx <= tri_cache_x; tri_ky <= tri_cache_y; end
                            default: begin end
                        endcase
                    end else begin
                        addrv <= 3*tri_vertex_id;
                    end
                    wev   <= 1'b0;
                end
                READ_TRI_WAIT: begin
                    // SRAM consumes x now; queue y while x is in flight.
                    addrv <= 3*tri_vertex_id + 20'd1;
                end
                READ_TRI_CAPTURE: begin
                    tri_miss_x <= rdatav;
                end
                READ_TRI_Y_CAPTURE: begin
                    // Capture the pair and fill the cache on this same edge.
                    case (tri_coord_count)
                        3'd0: begin tri_ix <= tri_miss_x; tri_iy <= rdatav; end
                        3'd2: begin tri_jx <= tri_miss_x; tri_jy <= rdatav; end
                        3'd4: begin tri_kx <= tri_miss_x; tri_ky <= rdatav; end
                        default: begin end
                    endcase
                end

                BBOX_CAPTURE: begin
                    bbox_outside <= bbox_outside_result;
                    if (bbox_outside_result) begin
                        bbox_x_start <= 8'd0;
                        bbox_x_end   <= 8'd0;
                        bbox_y_start <= 8'd0;
                        bbox_y_end   <= 8'd0;
                    end else begin
                        bbox_x_start <= bbox_x_start_result;
                        bbox_x_end   <= bbox_x_end_result;
                        bbox_y_start <= bbox_y_start_result;
                        bbox_y_end   <= bbox_y_end_result;
                        // Use this triangle's results, not the old bbox registers.
                        pixel_x <= bbox_x_start_result;
                        pixel_y <= bbox_y_start_result;
                    end
                end
                PIXEL_SCAN: begin
                    if (pixel_covered) begin
                        addrf  <= {4'd0, pixel_y, pixel_x}; // 256*y + x
                        wef    <= 1'b1;
                        wdataf <= 32'h000080FF;
                    end
                    // The current (pixel_x, pixel_y) is consumed on this edge.
                    // Row transitions take no extra cycle; hold the final pixel.
                    if (pixel_x < bbox_x_end) begin
                        pixel_x <= pixel_x + 8'd1;
                    end else if (pixel_y < bbox_y_end) begin
                        pixel_x <= bbox_x_start;
                        pixel_y <= pixel_y + 8'd1;
                    end
                end
                NEXT_TRIANGLE: begin
                    if (triangle_idx != ntriangle - 16'd1) begin
                        triangle_idx <= triangle_idx + 16'd1;
                        triangle_base <= triangle_base + 20'd3;
                    end
                end
                default: begin
                    // Clocked registers hold their previous values.
                end
            endcase
        end
    end
endmodule
