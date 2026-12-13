// =============================================================================
// Module: kwt_exp_inv_unit
// Description:
//   KWT.EXP (funct3=3'b000) & KWT.INV (funct3=3'b001) Index Calculator and
//   Zero Fast-Path Unit for SoftMax Acceleration.
//   Operates on signed Q8.24 fixed-point inputs:
//     - EXP: floor(z * 32) = q_in >> 19; fast-paths z <= 0 -> 1.0 (0x01000000)
//     - INV: floor(z * 32) - 1, clamped to [0, 319]; returns 0 if z <= 0
//   100% Pure Verilog-2001, FPGA (ZedBoard) & ASIC ready.
// =============================================================================
module kwt_exp_inv_unit (
    input  wire [31:0] q_in,
    input  wire        is_inv,
    input  wire        skip_exp_0,
    input  wire [31:0] lut1_val,
    input  wire [31:0] lut2_val,
    output wire [8:0]  lut1_idx,
    output wire [8:0]  lut2_idx,
    output wire [31:0] q_out
);

    localparam [31:0] Q8_24_ONE = 32'h0100_0000;

    wire is_nonpos = q_in[31] | (~(|q_in)); // q_in <= 0 in signed Q8.24
    // Positive Q8.24 >> 19 gives floor(z * 32) as 12-bit unsigned integer
    wire [11:0] raw_idx = q_in[30:19];

    // EXP index: clamp >= 320 to 320 (triggers 0 output in kwt_lut_roms)
    assign lut1_idx = (skip_exp_0 || is_nonpos) ? 9'd0 :
                      (raw_idx >= 12'd320)      ? 9'd320 :
                                                  raw_idx[8:0];

    // INV index: (raw_idx - 1), clamped to [0, 319]
    wire [11:0] inv_sub = (raw_idx == 12'd0) ? 12'd0 : (raw_idx - 12'd1);
    assign lut2_idx = is_nonpos            ? 9'd0 :
                      (inv_sub >= 12'd320) ? 9'd319 :
                                             inv_sub[8:0];

    // Output selection with Zero-Detection fast-paths
    wire [31:0] exp_res = (skip_exp_0 || is_nonpos) ? Q8_24_ONE : lut1_val;
    wire [31:0] inv_res = is_nonpos                 ? 32'd0     : lut2_val;

    assign q_out = is_inv ? inv_res : exp_res;

endmodule
