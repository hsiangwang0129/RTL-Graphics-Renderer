
`timescale 1ns/1ps

module tb_fp_dot4;
    reg  [31:0] a0, a1, a2, a3;
    reg  [31:0] b0, b1, b2, b3;
    wire [31:0] result;

    fp_dot4 dut (
        .a0(a0), .a1(a1), .a2(a2), .a3(a3),
        .b0(b0), .b1(b1), .b2(b2), .b3(b3),
        .result(result)
    );

    initial begin
        // Test 1:
        // a = (1.0, 2.0, 3.0, 4.0)
        // b = (1.0, 1.0, 1.0, 1.0)
        // Expected = 10.0

        a0 = 32'h3F800000; // 1.0
        a1 = 32'h40000000; // 2.0
        a2 = 32'h40400000; // 3.0
        a3 = 32'h40800000; // 4.0

        b0 = 32'h3F800000; // 1.0
        b1 = 32'h3F800000; // 1.0
        b2 = 32'h3F800000; // 1.0
        b3 = 32'h3F800000; // 1.0

        #10;

        if (result === 32'h41200000)
            $display("Test 1 PASS: result = %h (10.0)", result);
        else
            $display("Test 1 FAIL: result = %h, expected = 41200000", result);


        // Test 2:
        // a = (1.0, 2.0, 3.0, 4.0)
        // b = (2.0, 2.0, 2.0, 2.0)
        // Expected = 20.0

        b0 = 32'h40000000;
        b1 = 32'h40000000;
        b2 = 32'h40000000;
        b3 = 32'h40000000;

        #10;

        if (result === 32'h41A00000)
            $display("Test 2 PASS: result = %h (20.0)", result);
        else
            $display("Test 2 FAIL: result = %h, expected = 41A00000", result);


        // Test 3:
        // a = (1.0, 2.0, 3.0, 4.0)
        // b = (0.0, 0.0, 0.0, 0.0)
        // Expected = 0.0

        b0 = 32'h00000000;
        b1 = 32'h00000000;
        b2 = 32'h00000000;
        b3 = 32'h00000000;

        #10;

        if (result === 32'h00000000)
            $display("Test 3 PASS: result = %h (0.0)", result);
        else
            $display("Test 3 FAIL: result = %h, expected = 00000000", result);

        $finish;
    end

endmodule
