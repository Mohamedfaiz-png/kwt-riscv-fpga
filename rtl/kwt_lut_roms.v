// =============================================================================
// Module: kwt_lut_roms
// Description:
//   2.69 kB Q8.24 Lookup Table ROMs for Transformer SoftMax & GELU:
//     - LUT1: 320 x 32-bit (1.28 kB) -> exp(-z) for z in [0, 10)
//     - LUT2: 320 x 32-bit (1.28 kB) -> 1/z     for z in (0, 10]
//     - LUT3:  32 x 32-bit (0.128 kB)-> GELU(x) for x in [-1.857, 1.595]
//   Initialized via $readmemh from Python Stage 1 .hex files.
//   100% Pure Verilog-2001, FPGA (ZedBoard) & ASIC ready.
// =============================================================================
module kwt_lut_roms #(
    parameter LUT1_FILE = "lut1_exp.hex",
    parameter LUT2_FILE = "lut2_inv.hex",
    parameter LUT3_FILE = "lut3_gelu.hex"
)(
    input  wire [8:0]  exp_idx,
    input  wire [8:0]  inv_idx,
    input  wire [4:0]  gelu_idx,
    output wire [31:0] exp_val,
    output wire [31:0] inv_val,
    output wire [31:0] gelu_val
);

    // Total ROM = (320 + 320 + 32) x 4 bytes = 2,688 bytes (~2.69 kB)
    (* rom_style = "distributed" *) reg [31:0] lut1_mem [0:319];
    (* rom_style = "distributed" *) reg [31:0] lut2_mem [0:319];
    (* rom_style = "distributed" *) reg [31:0] lut3_mem [0:31];

    initial begin
        $readmemh(LUT1_FILE, lut1_mem);
        $readmemh(LUT2_FILE, lut2_mem);
        $readmemh(LUT3_FILE, lut3_mem);
    end

    assign exp_val  = (exp_idx < 9'd320) ? lut1_mem[exp_idx] : 32'd0;
    assign inv_val  = (inv_idx < 9'd320) ? lut2_mem[inv_idx] : 32'd0;
    assign gelu_val = lut3_mem[gelu_idx];

endmodule
