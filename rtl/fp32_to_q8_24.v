// =============================================================================
// Module: fp32_to_q8_24
// Description:
//   KWT.F2X (funct3=3'b100): IEEE-754 Single-Precision Float (FP32) to
//   Signed Q8.24 Fixed-Point Converter with Zero-Detection Fast-Path.
//   Matches sw/kwt_lut_gen.py (hw_f2x) bit-for-bit.
//   100% Pure Verilog-2001, FPGA (ZedBoard) & ASIC ready.
// =============================================================================
module fp32_to_q8_24 (
    input  wire [31:0] fp32_in,
    input  wire        skip_zero,
    output reg  [31:0] q_out
);

    wire        sign = fp32_in[31];
    wire [7:0]  exp  = fp32_in[30:23];
    wire [22:0] frac = fp32_in[22:0];
    wire [23:0] mant = {1'b1, frac};

    wire signed [8:0] shift_amt = $signed({1'b0, exp}) - 9'sd126;
    wire [8:0]        rshift    = 9'd126 - {1'b0, exp};

    reg [31:0] shifted_left;
    reg [30:0] mag;

    always @(*) begin
        if (skip_zero || (exp == 8'd0)) begin
            // Zero (+0.0 / -0.0) or subnormal flushes to 0
            q_out = 32'd0;
        end else if (exp == 8'hFF) begin
            // Inf / NaN saturation
            q_out = sign ? 32'h8000_0000 : 32'h7FFF_FFFF;
        end else begin
            if (shift_amt >= 9'sd0) begin
                if (shift_amt >= 9'sd8) begin
                    mag = 31'h7FFF_FFFF;
                end else begin
                    shifted_left = {8'd0, mant} << shift_amt[2:0];
                    mag = shifted_left[31] ? 31'h7FFF_FFFF : shifted_left[30:0];
                end
            end else begin
                if (rshift >= 9'd24) begin
                    mag = 31'd0;
                end else begin
                    mag = {7'd0, (mant >> rshift[4:0])};
                end
            end
            q_out = sign ? (~{1'b0, mag} + 32'd1) : {1'b0, mag};
        end
    end

endmodule
