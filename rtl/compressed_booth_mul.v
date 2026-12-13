// =============================================================================
// Module: compressed_booth_mul
// Description:
//   Zero-Detected Compressed Booth Multiplier (Radix-4 Modified Booth Encoder
//   + Structural 4:2 Compressor Reduction Tree + Final CPA).
//   Supports WIDTH=8  (for 4-lane INT8 KWT.BMAC4: 4 Booth rows -> 4:2 tree)
//        and WIDTH=32 (for KWT.ZBMUL / RV32M: 16 Booth rows -> 3-level 4:2 tree).
//   Requires compressor_4to2.v.
//   100% Pure Verilog-2001, FPGA (ZedBoard) & ASIC ready.
// =============================================================================
module compressed_booth_mul #(
    parameter WIDTH = 8 // Must be 8 or 32
)(
    input  wire [WIDTH-1:0]   a,
    input  wire [WIDTH-1:0]   b,
    input  wire               isolate_zero,
    output wire [2*WIDTH-1:0] prod
);

    localparam P_W    = 2 * WIDTH;
    localparam N_ROWS = WIDTH / 2;

    // Stage 0: Operand Isolation (freeze switching when zero detected)
    wire [WIDTH-1:0] a_iso = isolate_zero ? {WIDTH{1'b0}} : a;
    wire [WIDTH-1:0] b_iso = isolate_zero ? {WIDTH{1'b0}} : b;

    // Stage 1: Radix-4 Modified Booth Partial Product Generation
    wire [WIDTH:0]   b_pad = {b_iso, 1'b0};
    wire [WIDTH:0]   a_pos1 = {a_iso[WIDTH-1], a_iso};
    wire [WIDTH:0]   a_pos2 = {a_iso, 1'b0};

    wire [P_W-1:0]   pp     [0:N_ROWS-1];
    wire [P_W-1:0]   pp_neg;
    assign pp_neg[P_W-1 : WIDTH] = {WIDTH{1'b0}};

    genvar i, j;
    generate
        for (i = 0; i < N_ROWS; i = i + 1) begin : gen_booth
            wire [2:0]     grp = b_pad[2*i + 2 : 2*i];
            reg  [WIDTH:0] mag;
            reg            neg_bit;

            always @(*) begin
                case (grp)
                    3'b000, 3'b111: begin mag = {(WIDTH+1){1'b0}}; neg_bit = 1'b0; end
                    3'b001, 3'b010: begin mag = a_pos1;            neg_bit = 1'b0; end
                    3'b011:         begin mag = a_pos2;            neg_bit = 1'b0; end
                    3'b100:         begin mag = ~a_pos2;           neg_bit = 1'b1; end
                    3'b101, 3'b110: begin mag = ~a_pos1;           neg_bit = 1'b1; end
                    default:        begin mag = {(WIDTH+1){1'b0}}; neg_bit = 1'b0; end
                endcase
            end

            // Sign-extend mag to P_W bits and shift left by 2*i
            wire [P_W-1:0] mag_sext = {{(WIDTH-1){mag[WIDTH]}}, mag};
            assign pp[i] = mag_sext << (2 * i);

            // Fold hot-1 negation carry into pp_neg at bit position 2*i
            assign pp_neg[2*i]     = neg_bit;
            assign pp_neg[2*i + 1] = 1'b0;
        end
    endgenerate

    // Stage 2: 4:2 Compressor Reduction Tree
    wire [P_W-1:0] final_sum;
    wire [P_W-1:0] final_carry;

    generate
        if (WIDTH == 8) begin : gen_tree_8
            // 4 Booth rows -> 2 rows via one 4:2 compressor layer
            wire [P_W-1:0] s0, c0_raw, cout0;
            wire [P_W-1:0] c0 = {c0_raw[P_W-2:0], 1'b0};
            for (j = 0; j < P_W; j = j + 1) begin : gen_c0
                wire cin_j = (j == 0) ? 1'b0 : cout0[j-1];
                compressor_4to2 u_c0 (
                    .x1(pp[0][j]), .x2(pp[1][j]), .x3(pp[2][j]), .x4(pp[3][j]),
                    .cin(cin_j), .sum(s0[j]), .carry(c0_raw[j]), .cout(cout0[j])
                );
            end

            // Reduce (s0, c0, pp_neg, 0) -> (final_sum, final_carry)
            wire [P_W-1:0] fc_raw, cout1;
            assign final_carry = {fc_raw[P_W-2:0], 1'b0};
            for (j = 0; j < P_W; j = j + 1) begin : gen_c1
                wire cin_j = (j == 0) ? 1'b0 : cout1[j-1];
                compressor_4to2 u_c1 (
                    .x1(s0[j]), .x2(c0[j]), .x3(pp_neg[j]), .x4(1'b0),
                    .cin(cin_j), .sum(final_sum[j]), .carry(fc_raw[j]), .cout(cout1[j])
                );
            end
        end else begin : gen_tree_32
            // Level 1: 16 Booth rows -> 8 rows (4 parallel 4:2 layers)
            wire [P_W-1:0] l1_s [0:3];
            wire [P_W-1:0] l1_c [0:3];
            genvar g;
            for (g = 0; g < 4; g = g + 1) begin : gen_l1_grp
                wire [P_W-1:0] c_raw, cout_w;
                assign l1_c[g] = {c_raw[P_W-2:0], 1'b0};
                for (j = 0; j < P_W; j = j + 1) begin : gen_l1_bit
                    wire cin_j = (j == 0) ? 1'b0 : cout_w[j-1];
                    compressor_4to2 u_l1 (
                        .x1(pp[4*g+0][j]), .x2(pp[4*g+1][j]),
                        .x3(pp[4*g+2][j]), .x4(pp[4*g+3][j]),
                        .cin(cin_j), .sum(l1_s[g][j]), .carry(c_raw[j]), .cout(cout_w[j])
                    );
                end
            end

            // Level 2: 8 rows -> 4 rows (2 parallel 4:2 layers)
            wire [P_W-1:0] l2_s [0:1];
            wire [P_W-1:0] l2_c [0:1];
            for (g = 0; g < 2; g = g + 1) begin : gen_l2_grp
                wire [P_W-1:0] c_raw, cout_w;
                assign l2_c[g] = {c_raw[P_W-2:0], 1'b0};
                for (j = 0; j < P_W; j = j + 1) begin : gen_l2_bit
                    wire cin_j = (j == 0) ? 1'b0 : cout_w[j-1];
                    compressor_4to2 u_l2 (
                        .x1(l1_s[2*g][j]),   .x2(l1_c[2*g][j]),
                        .x3(l1_s[2*g+1][j]), .x4(l1_c[2*g+1][j]),
                        .cin(cin_j), .sum(l2_s[g][j]), .carry(c_raw[j]), .cout(cout_w[j])
                    );
                end
            end

            // Level 3: 4 rows -> 2 rows
            wire [P_W-1:0] l3_s, l3_c, l3_c_raw, l3_cout;
            assign l3_c = {l3_c_raw[P_W-2:0], 1'b0};
            for (j = 0; j < P_W; j = j + 1) begin : gen_l3_bit
                wire cin_j = (j == 0) ? 1'b0 : l3_cout[j-1];
                compressor_4to2 u_l3 (
                    .x1(l2_s[0][j]), .x2(l2_c[0][j]),
                    .x3(l2_s[1][j]), .x4(l2_c[1][j]),
                    .cin(cin_j), .sum(l3_s[j]), .carry(l3_c_raw[j]), .cout(l3_cout[j])
                );
            end

            // Fold pp_neg into final (final_sum, final_carry)
            wire [P_W-1:0] fc_raw, fc_cout;
            assign final_carry = {fc_raw[P_W-2:0], 1'b0};
            for (j = 0; j < P_W; j = j + 1) begin : gen_l4_bit
                wire cin_j = (j == 0) ? 1'b0 : fc_cout[j-1];
                compressor_4to2 u_l4 (
                    .x1(l3_s[j]), .x2(l3_c[j]), .x3(pp_neg[j]), .x4(1'b0),
                    .cin(cin_j), .sum(final_sum[j]), .carry(fc_raw[j]), .cout(fc_cout[j])
                );
            end
        end
    endgenerate

    // Stage 3: Final Carry-Propagate Adder
    wire [P_W-1:0] prod_raw = final_sum + final_carry;
    assign prod = isolate_zero ? {P_W{1'b0}} : prod_raw;

endmodule
