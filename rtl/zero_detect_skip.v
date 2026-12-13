// =============================================================================
// Module: zero_detect_skip
// Description:
//   System-Wide Zero / Equality Detector & Operand-Isolation Controller.
//   Detects zero operands across ADD, SUB, 32-bit MUL, 4-lane packed INT8
//   KWT.BMAC4, GELU, EXP, and FP32<->Q8.24 conversions to freeze downstream
//   switching activity and enable 1-cycle fast-path bypass.
//   100% Pure Verilog-2001, FPGA (ZedBoard) & ASIC ready.
// =============================================================================
module zero_detect_skip (
    input  wire [31:0] op_a,
    input  wire [31:0] op_b,
    input  wire        is_bmac4,
    output wire        skip_add_b0,
    output wire        skip_add_a0,
    output wire        skip_sub_eq,
    output wire        skip_mul_32,
    output wire [3:0]  skip_lane,
    output wire        skip_gelu_0,
    output wire        skip_exp_0,
    output wire        skip_conv_0
);

    // 32-bit zero and equality detection (combinational NOR / XOR-NOR trees)
    wire a_is_zero = ~(|op_a);
    wire b_is_zero = ~(|op_b);
    wire ab_equal  = ~(|(op_a ^ op_b));

    assign skip_add_b0 = b_is_zero;
    assign skip_add_a0 = a_is_zero;
    assign skip_sub_eq = ab_equal;
    assign skip_mul_32 = a_is_zero | b_is_zero;

    // 4-lane packed INT8 zero detection for KWT.BMAC4
    wire lane0_az = ~(|op_a[7:0]);
    wire lane0_bz = ~(|op_b[7:0]);
    wire lane1_az = ~(|op_a[15:8]);
    wire lane1_bz = ~(|op_b[15:8]);
    wire lane2_az = ~(|op_a[23:16]);
    wire lane2_bz = ~(|op_b[23:16]);
    wire lane3_az = ~(|op_a[31:24]);
    wire lane3_bz = ~(|op_b[31:24]);

    assign skip_lane[0] = is_bmac4 ? (lane0_az | lane0_bz) : 1'b0;
    assign skip_lane[1] = is_bmac4 ? (lane1_az | lane1_bz) : 1'b0;
    assign skip_lane[2] = is_bmac4 ? (lane2_az | lane2_bz) : 1'b0;
    assign skip_lane[3] = is_bmac4 ? (lane3_az | lane3_bz) : 1'b0;

    // Activation & conversion zero fast-paths
    assign skip_gelu_0 = a_is_zero;
    assign skip_exp_0  = a_is_zero;
    // IEEE-754 +0.0 / -0.0 has op_a[30:0] == 0; Q8.24 zero also has op_a[30:0] == 0
    assign skip_conv_0 = ~(|op_a[30:0]);

endmodule
