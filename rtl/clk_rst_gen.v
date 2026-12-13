// =============================================================================
// Module: clk_rst_gen
// Description:
//   ZedBoard 100 MHz -> 50 MHz Clock Divider & 4-Stage Reset Synchronizer.
//   Asynchronous reset assertion + synchronous de-assertion after 4 clk_50m
//   cycles for glitch-free startup across PicoRV32, BRAM, and KWT-OPT.
//   100% Pure Verilog-2001, Vivado-ready.
// =============================================================================
module clk_rst_gen (
    input  wire clk_100m,
    input  wire rst_in,
    output reg  clk_50m,
    output wire rst_n
);

    // Divide 100 MHz input clock by 2 -> exact 50% duty-cycle 50 MHz clock
    always @(posedge clk_100m or posedge rst_in) begin
        if (rst_in)
            clk_50m <= 1'b0;
        else
            clk_50m <= ~clk_50m;
    end

    // 4-stage reset synchronizer (async assert, sync de-assert on clk_50m)
    reg [3:0] rst_sync;

    always @(posedge clk_50m or posedge rst_in) begin
        if (rst_in)
            rst_sync <= 4'b0000;
        else
            rst_sync <= {rst_sync[2:0], 1'b1};
    end

    assign rst_n = rst_sync[3];

endmodule
