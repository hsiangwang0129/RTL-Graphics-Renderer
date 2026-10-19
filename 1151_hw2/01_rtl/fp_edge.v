// Signed twice-area of triangle (a, b, p), computed combinationally in FP32.
// E(a,b,p) = (bx-ax)*(py-ay) - (by-ay)*(px-ax).
// Only the sign is needed for coverage, so division by two is omitted.
module fp_edge (
    input  [31:0] ax, ay,
    input  [31:0] bx, by,
    input  [31:0] px, py,
    output [31:0] area2
);
    wire [31:0] dx, dy, px_offset, py_offset;
    wire [31:0] product_x, product_y;
    wire [7:0] dx_status, dy_status, px_status, py_status;
    wire [7:0] product_x_status, product_y_status, area_status;

    DW_fp_sub #(.sig_width(23), .exp_width(8), .ieee_compliance(0)) u_dx (
        .a(bx), .b(ax), .rnd(3'b000), .z(dx), .status(dx_status)
    );
    DW_fp_sub #(.sig_width(23), .exp_width(8), .ieee_compliance(0)) u_dy (
        .a(by), .b(ay), .rnd(3'b000), .z(dy), .status(dy_status)
    );
    DW_fp_sub #(.sig_width(23), .exp_width(8), .ieee_compliance(0)) u_px_offset (
        .a(px), .b(ax), .rnd(3'b000), .z(px_offset), .status(px_status)
    );
    DW_fp_sub #(.sig_width(23), .exp_width(8), .ieee_compliance(0)) u_py_offset (
        .a(py), .b(ay), .rnd(3'b000), .z(py_offset), .status(py_status)
    );
    DW_fp_mult #(.sig_width(23), .exp_width(8), .ieee_compliance(0)) u_product_x (
        .a(dx), .b(py_offset), .rnd(3'b000), .z(product_x), .status(product_x_status)
    );
    DW_fp_mult #(.sig_width(23), .exp_width(8), .ieee_compliance(0)) u_product_y (
        .a(dy), .b(px_offset), .rnd(3'b000), .z(product_y), .status(product_y_status)
    );
    DW_fp_sub #(.sig_width(23), .exp_width(8), .ieee_compliance(0)) u_area (
        .a(product_x), .b(product_y), .rnd(3'b000), .z(area2), .status(area_status)
    );
endmodule
