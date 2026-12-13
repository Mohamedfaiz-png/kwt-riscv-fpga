// =============================================================================
// Module: bram_64kb
// Description:
//   64 kB Synchronous Single-Port Block RAM (16,384 x 32-bit words).
//   Supports byte-granular write strobes (wstrb[3:0]) for RISC-V SB/SH/SW
//   and infers Xilinx 36Kb BRAM primitives on ZedBoard (XC7Z020).
//   100% Pure Verilog-2001, Vivado-ready.
// =============================================================================
module bram_64kb #(
    parameter INIT_FILE = ""
)(
    input  wire        clk,
    input  wire        en,
    input  wire [3:0]  wstrb,
    input  wire [13:0] addr,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata
);

    (* ram_style = "block", ram_decomp = "power" *) reg [31:0] mem [0:16383];

    integer idx;
    initial begin
        if (INIT_FILE != "") begin
            $readmemh(INIT_FILE, mem);
        end else begin
            for (idx = 0; idx < 16384; idx = idx + 1)
                mem[idx] = 32'd0;
        end
    end

    always @(posedge clk) begin
        if (en) begin
            if (wstrb[0]) mem[addr][7:0]   <= wdata[7:0];
            if (wstrb[1]) mem[addr][15:8]  <= wdata[15:8];
            if (wstrb[2]) mem[addr][23:16] <= wdata[23:16];
            if (wstrb[3]) mem[addr][31:24] <= wdata[31:24];
            rdata <= mem[addr];
        end
    end

endmodule
