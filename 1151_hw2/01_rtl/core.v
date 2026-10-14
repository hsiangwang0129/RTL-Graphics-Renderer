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


endmodule
