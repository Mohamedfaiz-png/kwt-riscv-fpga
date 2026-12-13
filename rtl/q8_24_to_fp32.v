// =============================================================================
// Module: q8_24_to_fp32
// Description:
//   KWT.X2F (funct3=3'b101): Signed Q8.24 Fixed-Point to IEEE-754
//   Single-Precision Float (FP32) Converter with Zero-Detection Fast-Path.
//   Uses a priority encoder (Leading-One Detector) + normalizer shifter.
//   Matches sw/kwt_lut_gen.py (hw_x2f) bit-for-bit.
//   100% Pure Verilog-2001, FPGA (ZedBoard) & ASIC ready.
// =============================================================================
module q8_24_to_fp32 (
    input  wire [31:0] q_in,
    input  wire        skip_zero,
    output reg  [31:0] fp32_out
);

    wire        sign = q_in[31];
    wire [31:0] mag  = sign ? (~q_in + 32'd1) : q_in;

    integer k;
    reg [4:0]  msb;
    reg [7:0]  exp;
    reg [31:0] norm_mag;

    always @(*) begin
        if (skip_zero || (q_in == 32'd0)) begin
            fp32_out = 32'd0;
        end else begin
            // Priority encoder: find highest set bit position (0..31)
            msb = 5'd0;
            for (k = 0; k < 32; k = k + 1) begin
                if (mag[k]) msb = k[4:0];
            end

            // IEEE-754 exponent = 127 + (msb - 24) = msb + 103
            exp = {3'd0, msb} + 8'd103;

            // Normalize implicit leading 1 to bit 23
            if (msb >= 5'd23)
                norm_mag = mag >> (msb - 5'd23);
            else
                norm_mag = mag << (5'd23 - msb);

            fp32_out = {sign, exp, norm_mag[22:0]};
        end
    end

endmodule
