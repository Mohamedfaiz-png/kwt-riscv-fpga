// =============================================================================
// Module: kwt_opt_pcpi_accel
// Description:
//   KWT-OPT Custom ISA Accelerator & Standalone ASIC Core (opcode = 7'b0101011).
//   Integrates:
//     - 4-lane INT8 Zero-Skipping Compressed Booth MAC (KWT.BMAC4) + Acc (KWT.ACC_RD)
//     - 32-bit Zero-Skipping Compressed Booth Multiply (KWT.ZBMUL)
//     - SoftMax Q8.24 EXP/INV (KWT.EXP, KWT.INV) + 2.69 kB LUT ROMs
//     - MLP Piecewise GELU (KWT.GELU)
//     - IEEE-754 FP32 <-> Q8.24 Converters (KWT.F2X, KWT.X2F)
//     - Hardware Zero-Skip Benchmark Counter (zero_skip_cnt)
//   Requires: zero_detect_skip.v, zero_skip_alu_addsub.v, compressor_4to2.v,
//             compressed_booth_mul.v, kwt_lut_roms.v, kwt_exp_inv_unit.v,
//             kwt_gelu_unit.v, fp32_to_q8_24.v, q8_24_to_fp32.v.
//   100% Pure Verilog-2001, FPGA (ZedBoard) & ASIC ready.
// =============================================================================
module kwt_opt_pcpi_accel #(
    parameter LUT1_FILE = "lut1_exp.hex",
    parameter LUT2_FILE = "lut2_inv.hex",
    parameter LUT3_FILE = "lut3_gelu.hex"
)(
    input  wire        clk,
    input  wire        rst_n,
    input  wire        pcpi_valid,
    input  wire [31:0] pcpi_insn,
    input  wire [31:0] pcpi_rs1,
    input  wire [31:0] pcpi_rs2,
    output reg         pcpi_wr,
    output reg  [31:0] pcpi_rd,
    output wire        pcpi_wait,
    output reg         pcpi_ready,
    output reg         zero_skip_flag,
    output reg  [31:0] zero_skip_cnt
);

    localparam [6:0] OPCODE_CUSTOM1 = 7'b0101011;

    wire [6:0] opcode = pcpi_insn[6:0];
    wire [2:0] funct3 = pcpi_insn[14:12];
    wire [6:0] funct7 = pcpi_insn[31:25];

    wire is_custom1 = pcpi_valid && (opcode == OPCODE_CUSTOM1) && (funct7 == 7'b0000000);
    wire fire_op    = is_custom1 && !pcpi_ready;
    wire is_bmac4   = is_custom1 && (funct3 == 3'b010);

    assign pcpi_wait = 1'b0; // Single-cycle execution

    // -------------------------------------------------------------------------
    // 1. System-Wide Zero-Detection & Operand Isolation
    // -------------------------------------------------------------------------
    wire       skip_add_b0, skip_add_a0, skip_sub_eq, skip_mul_32;
    wire [3:0] skip_lane;
    wire       skip_gelu_0, skip_exp_0, skip_conv_0;

    zero_detect_skip u_zds (
        .op_a(pcpi_rs1),
        .op_b(pcpi_rs2),
        .is_bmac4(is_bmac4),
        .skip_add_b0(skip_add_b0),
        .skip_add_a0(skip_add_a0),
        .skip_sub_eq(skip_sub_eq),
        .skip_mul_32(skip_mul_32),
        .skip_lane(skip_lane),
        .skip_gelu_0(skip_gelu_0),
        .skip_exp_0(skip_exp_0),
        .skip_conv_0(skip_conv_0)
    );

    // -------------------------------------------------------------------------
    // 2. 4-Lane INT8 Zero-Skipping Compressed Booth MAC (KWT.BMAC4)
    // -------------------------------------------------------------------------
    wire signed [15:0] lane_prod0, lane_prod1, lane_prod2, lane_prod3;

    compressed_booth_mul #(.WIDTH(8)) u_bm_lane0 (
        .a(pcpi_rs1[7:0]),   .b(pcpi_rs2[7:0]),   .isolate_zero(skip_lane[0]), .prod(lane_prod0)
    );
    compressed_booth_mul #(.WIDTH(8)) u_bm_lane1 (
        .a(pcpi_rs1[15:8]),  .b(pcpi_rs2[15:8]),  .isolate_zero(skip_lane[1]), .prod(lane_prod1)
    );
    compressed_booth_mul #(.WIDTH(8)) u_bm_lane2 (
        .a(pcpi_rs1[23:16]), .b(pcpi_rs2[23:16]), .isolate_zero(skip_lane[2]), .prod(lane_prod2)
    );
    compressed_booth_mul #(.WIDTH(8)) u_bm_lane3 (
        .a(pcpi_rs1[31:24]), .b(pcpi_rs2[31:24]), .isolate_zero(skip_lane[3]), .prod(lane_prod3)
    );

    wire signed [31:0] bmac4_lane_sum =
        {{16{lane_prod0[15]}}, lane_prod0} +
        {{16{lane_prod1[15]}}, lane_prod1} +
        {{16{lane_prod2[15]}}, lane_prod2} +
        {{16{lane_prod3[15]}}, lane_prod3};

    reg  signed [31:0] acc_reg;
    wire        [31:0] acc_next;
    wire               acc_add_skipped;

    zero_skip_alu_addsub u_acc_adder (
        .a(acc_reg),
        .b(bmac4_lane_sum),
        .is_sub(1'b0),
        .res(acc_next),
        .skipped(acc_add_skipped)
    );

    wire [31:0] acc_shifted = $signed(acc_reg) >>> pcpi_rs1[4:0];

    // -------------------------------------------------------------------------
    // 3. 32-Bit Zero-Skipping Compressed Booth Multiply (KWT.ZBMUL)
    // -------------------------------------------------------------------------
    wire [63:0] mul32_prod;

    compressed_booth_mul #(.WIDTH(32)) u_bm_32 (
        .a(pcpi_rs1), .b(pcpi_rs2), .isolate_zero(skip_mul_32), .prod(mul32_prod)
    );

    // -------------------------------------------------------------------------
    // 4. 2.69 kB Q8.24 ROMs + SoftMax (EXP/INV) + MLP (GELU) + FP32<->Q8.24
    // -------------------------------------------------------------------------
    wire [8:0]  lut1_idx, lut2_idx;
    wire [4:0]  lut3_idx;
    wire [31:0] lut1_val, lut2_val, lut3_val;
    wire [31:0] exp_inv_q_out, gelu_q_out, f2x_q_out, x2f_fp32_out;

    kwt_lut_roms #(
        .LUT1_FILE(LUT1_FILE),
        .LUT2_FILE(LUT2_FILE),
        .LUT3_FILE(LUT3_FILE)
    ) u_roms (
        .exp_idx(lut1_idx),
        .inv_idx(lut2_idx),
        .gelu_idx(lut3_idx),
        .exp_val(lut1_val),
        .inv_val(lut2_val),
        .gelu_val(lut3_val)
    );

    kwt_exp_inv_unit u_exp_inv (
        .q_in(pcpi_rs1),
        .is_inv(funct3[0]),
        .skip_exp_0(skip_exp_0),
        .lut1_val(lut1_val),
        .lut2_val(lut2_val),
        .lut1_idx(lut1_idx),
        .lut2_idx(lut2_idx),
        .q_out(exp_inv_q_out)
    );

    kwt_gelu_unit u_gelu (
        .q_in(pcpi_rs1),
        .skip_gelu_0(skip_gelu_0),
        .lut3_val(lut3_val),
        .lut3_idx(lut3_idx),
        .q_out(gelu_q_out)
    );

    fp32_to_q8_24 u_f2x (
        .fp32_in(pcpi_rs1),
        .skip_zero(skip_conv_0),
        .q_out(f2x_q_out)
    );

    q8_24_to_fp32 u_x2f (
        .q_in(pcpi_rs1),
        .skip_zero(skip_conv_0),
        .fp32_out(x2f_fp32_out)
    );

    // -------------------------------------------------------------------------
    // 5. Result Multiplexer & Zero-Skip Event Tracking
    // -------------------------------------------------------------------------
    reg [31:0] next_rd;
    reg        cur_skip_flag;
    reg [3:0]  cur_skip_inc;

    always @(*) begin
        next_rd       = 32'd0;
        cur_skip_flag = 1'b0;
        cur_skip_inc  = 4'd0;

        case (funct3)
            3'b000: begin // KWT.EXP
                next_rd       = exp_inv_q_out;
                cur_skip_flag = skip_exp_0;
                cur_skip_inc  = {3'd0, skip_exp_0};
            end
            3'b001: begin // KWT.INV
                next_rd       = exp_inv_q_out;
                cur_skip_flag = 1'b0;
                cur_skip_inc  = 4'd0;
            end
            3'b010: begin // KWT.BMAC4
                next_rd       = acc_next;
                cur_skip_flag = (|skip_lane) | acc_add_skipped;
                cur_skip_inc  = {3'd0, skip_lane[0]} + {3'd0, skip_lane[1]} +
                                {3'd0, skip_lane[2]} + {3'd0, skip_lane[3]} +
                                {3'd0, acc_add_skipped};
            end
            3'b011: begin // KWT.GELU
                next_rd       = gelu_q_out;
                cur_skip_flag = skip_gelu_0;
                cur_skip_inc  = {3'd0, skip_gelu_0};
            end
            3'b100: begin // KWT.F2X
                next_rd       = f2x_q_out;
                cur_skip_flag = skip_conv_0;
                cur_skip_inc  = {3'd0, skip_conv_0};
            end
            3'b101: begin // KWT.X2F
                next_rd       = x2f_fp32_out;
                cur_skip_flag = skip_conv_0;
                cur_skip_inc  = {3'd0, skip_conv_0};
            end
            3'b110: begin // KWT.ZBMUL
                next_rd       = mul32_prod[31:0];
                cur_skip_flag = skip_mul_32;
                cur_skip_inc  = {3'd0, skip_mul_32};
            end
            3'b111: begin // KWT.ACC_RD
                next_rd       = acc_shifted;
                cur_skip_flag = ~(|acc_reg);
                cur_skip_inc  = 4'd0;
            end
        endcase
    end

    // -------------------------------------------------------------------------
    // 6. Sequential Registers (PCPI Handshake, Accumulator, Zero-Skip Counter)
    // -------------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pcpi_wr        <= 1'b0;
            pcpi_rd        <= 32'd0;
            pcpi_ready     <= 1'b0;
            acc_reg        <= 32'sd0;
            zero_skip_flag <= 1'b0;
            zero_skip_cnt  <= 32'd0;
        end else begin
            pcpi_wr        <= 1'b0;
            pcpi_ready     <= 1'b0;
            zero_skip_flag <= 1'b0;

            if (fire_op) begin
                pcpi_wr        <= 1'b1;
                pcpi_ready     <= 1'b1;
                pcpi_rd        <= next_rd;
                zero_skip_flag <= cur_skip_flag;
                zero_skip_cnt  <= zero_skip_cnt + {28'd0, cur_skip_inc};

                if (funct3 == 3'b010) begin
                    acc_reg <= acc_next;
                end else if (funct3 == 3'b111) begin
                    acc_reg <= 32'sd0; // Clear accumulator on KWT.ACC_RD
                end
            end
        end
    end

endmodule
