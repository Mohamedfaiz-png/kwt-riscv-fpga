// =============================================================================
// Module: compressor_4to2
// Description:
//   Structural 4:2 Compressor Cell for Partial Product Reduction (PPR) in the
//   Compressed Booth Multiplier. Compresses 4 vertical partial-product bits
//   (x1..x4) + 1 horizontal carry-in (cin) into sum (weight 2^i), carry
//   (weight 2^(i+1)), and horizontal cout (weight 2^(i+1)).
//   Critical property: cout depends ONLY on x1..x3 (independent of cin),
//   eliminating horizontal carry ripple and bounding delay to 3 XOR levels.
//   100% Pure Verilog-2001, FPGA (ZedBoard) & ASIC ready.
// =============================================================================
module compressor_4to2 (
    input  wire x1,
    input  wire x2,
    input  wire x3,
    input  wire x4,
    input  wire cin,
    output wire sum,
    output wire carry,
    output wire cout
);

    wire x12_xor = x1 ^ x2;
    wire x34_xor = x3 ^ x4;
    wire p       = x12_xor ^ x34_xor;

    assign cout  = (x1 & x2) | (x12_xor & x3);
    assign sum   = p ^ cin;
    assign carry = (p & cin) | (~p & x4);

endmodule
