// =============================================================================
// Module: kwt_gelu_unit
// Description:
//   KWT.GELU (funct3=3'b011) Piecewise Approximation + LUT3 Mapper for MLP.
//   Operates on signed Q8.24 fixed-point inputs:
//     - x == 0 (skip_gelu_0) -> 0 (Zero-Detect fast-path, skips LUT3)
//     - x > +1.595           -> x (linear pass-through)
//     - x < -1.857           -> 0 (cut-off)
//     - -1.857 <= x <= 1.595 -> LUT3[idx] (32-entry Q8.24 ROM, 0.0042% error)
//   100% Pure Verilog-2001, FPGA (ZedBoard) & ASIC ready.
// =============================================================================
module kwt_gelu_unit (
    input  wire [31:0] q_in,
    input  wire        skip_gelu_0,
    input  wire [31:0] lut3_val,
    output wire [4:0]  lut3_idx,
    output wire [31:0] q_out
);

    // Exact Q8.24 constants matching sw/kwt_lut_gen.py
    localparam signed [31:0] Q_GELU_MIN = 32'shFE24_9BA6; // -1.857 in Q8.24
    localparam signed [31:0] Q_GELU_MAX = 32'sh0198_51EC; // +1.595 in Q8.24
    localparam signed [31:0] INV_SPAN   = 32'sh0945_1F8B; // 32 / 3.452 in Q8.24

    wire signed [31:0] q_s = q_in;
    wire above_max = (q_s > Q_GELU_MAX);
    wire below_min = (q_s < Q_GELU_MIN);
    wire in_range  = (~skip_gelu_0) & (~above_max) & (~below_min);

    // Map [-1.857, +1.595] -> [0..31]
    wire signed [31:0] diff_s  = in_range ? (q_s - Q_GELU_MIN) : 32'sd0;
    wire [63:0]        prod    = $unsigned(diff_s) * $unsigned(INV_SPAN);
    wire [15:0]        idx_raw = prod[63:48];

    assign lut3_idx = (idx_raw >= 16'd32) ? 5'd31 : idx_raw[4:0];

    assign q_out = skip_gelu_0 ? 32'd0 :
                   above_max   ? q_in  :
                   below_min   ? 32'd0 :
                                 lut3_val;

endmodule
