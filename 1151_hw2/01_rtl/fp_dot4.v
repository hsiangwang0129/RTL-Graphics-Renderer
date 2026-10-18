module fp_dot4 (
    input  [31:0] a0, a1, a2, a3,   // 向量 a 的四個分量
    input  [31:0] b0, b1, b2, b3,   // 向量 b 的四個分量
    output [31:0] result            // a0*b0 + a1*b1 + a2*b2 + a3*b3
);

    wire [31:0] p0, p1, p2, p3;
    wire [31:0] sum01, sum23;
    wire [7:0]  status_p0, status_p1, status_p2, status_p3;
    wire [7:0]  status_sum01, status_sum23, status_result;       // DW 元件會有 status output

    DW_fp_mult #(.sig_width(23), .exp_width(8), .ieee_compliance(0)) u_mult0 (
        .a      (a0),
        .b      (b0),
        .rnd    (3'b000),
        .z      (p0),
        .status (status_p0)
    );
    DW_fp_mult #(.sig_width(23), .exp_width(8), .ieee_compliance(0)) u_mult1 (
        .a      (a1),
        .b      (b1),
        .rnd    (3'b000),
        .z      (p1),
        .status (status_p1)
    );
    DW_fp_mult #(.sig_width(23), .exp_width(8), .ieee_compliance(0)) u_mult2 (
        .a      (a2),
        .b      (b2),
        .rnd    (3'b000),
        .z      (p2),
        .status (status_p2)
    );
    DW_fp_mult #(.sig_width(23), .exp_width(8), .ieee_compliance(0)) u_mult3 (
        .a      (a3),
        .b      (b3),
        .rnd    (3'b000),
        .z      (p3),
        .status (status_p3)
    );
    // TODO 2: 用 3 顆 DW_fp_add,樹狀相加:
    DW_fp_add #(.sig_width(23), .exp_width(8), .ieee_compliance(0)) u_add0 (
        .a      (p0),
        .b      (p1),
        .rnd    (3'b000),
        .z      (sum01),
        .status (status_sum01)
    );
    DW_fp_add #(.sig_width(23), .exp_width(8), .ieee_compliance(0)) u_add1 (
        .a      (p2),
        .b      (p3),
        .rnd    (3'b000),
        .z      (sum23),
        .status (status_sum23)
    );
    DW_fp_add #(.sig_width(23), .exp_width(8), .ieee_compliance(0)) u_add2 (
        .a      (sum01),
        .b      (sum23),
        .rnd    (3'b000),
        .z      (result),
        .status (status_result)
    );
endmodule