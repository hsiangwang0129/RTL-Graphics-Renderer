// Reusable 1,048,576 x 32-bit single-port SRAM behavioral model.
// Contract:
//   * Inputs are consumed on the rising clock edge.
//   * we=1 writes wdata to mem[addr]. rdata retains its previous value.
//   * we=0 reads mem[addr] into rdata on that rising edge (one-cycle
//     synchronous read from address presentation to observed rdata).
//   * A read and a write are not performed in the same cycle.
module single_port_sram #(
    parameter ADDR_WIDTH = 20,
    parameter DATA_WIDTH = 32,
    parameter DEPTH      = (1 << ADDR_WIDTH)
) (
    input  wire                  clk,
    input  wire [ADDR_WIDTH-1:0] addr,
    input  wire                  we,
    input  wire [DATA_WIDTH-1:0] wdata,
    output reg  [DATA_WIDTH-1:0] rdata
);

    reg [DATA_WIDTH-1:0] mem [0:DEPTH-1];

    always @(posedge clk) begin
        if (we)
            mem[addr] <= wdata;
        else
            rdata <= mem[addr];
    end

endmodule
