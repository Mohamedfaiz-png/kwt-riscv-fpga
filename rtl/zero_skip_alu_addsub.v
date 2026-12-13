// =============================================================================
// Module: zero_skip_alu_addsub
// Description:
//   Zero-Skipping 32-Bit Adder / Subtractor with Operand Isolation.
//   Bypasses the 32-bit carry chain whenever:
//     - b == 0         -> outputs a   (ADD & SUB)
//     - a == 0 (ADD)   -> outputs b   (0 + b = b)
//     - a == b (SUB)   -> outputs 0   (a - a = 0)
//   Clamps internal adder inputs to 0 when skipped to save dynamic power.
//   Used in both PicoRV32's ALU and the KWT.BMAC4 accumulator.
//   100% Pure Verilog-2001, FPGA (ZedBoard) & ASIC ready.
// =============================================================================
module zero_skip_alu_addsub (
    input  wire [31:0] a,
    input  wire [31:0] b,
    input  wire        is_sub,
    output wire [31:0] res,
    output wire        skipped
);

    wire a_is_zero = ~(|a);
    wire b_is_zero = ~(|b);
    wire ab_equal  = ~(|(a ^ b));

    assign skipped = is_sub ? (b_is_zero | ab_equal) : (b_is_zero | a_is_zero);

    // Operand isolation: freeze carry-chain inputs when bypassed
    wire [31:0] a_iso   = skipped ? 32'd0 : a;
    wire [31:0] b_iso   = skipped ? 32'd0 : (is_sub ? ~b : b);
    wire        cin_iso = skipped ? 1'b0  : is_sub;

    wire [31:0] raw_sum = a_iso + b_iso + {31'd0, cin_iso};

    // Fast bypass MUX
    assign res = b_is_zero               ? a :
                 (!is_sub && a_is_zero)  ? b :
                 (is_sub  && ab_equal)   ? 32'd0 :
                                           raw_sum;

endmodule
