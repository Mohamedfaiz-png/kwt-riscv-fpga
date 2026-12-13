// =============================================================================
// Module: picorv32
// Description:
//   100% Pure Verilog-2001 RV32IM RISC-V Processor Core with PCPI Coprocessor
//   Interface, RDCYCLE CSR, Zero-Skipping ADD/SUB ALU, and Zero-Detected
//   Compressed Booth Multiplier for RV32M (MUL/MULH).
//   Requires: zero_skip_alu_addsub.v, compressed_booth_mul.v, compressor_4to2.v.
//   Vivado-ready for Digilent ZedBoard (XC7Z020).
// =============================================================================
module picorv32 (
    input  wire        clk,
    input  wire        resetn,
    output reg         trap,

    // Unified Memory / MMIO Bus
    output reg         mem_valid,
    output reg         mem_instr,
    input  wire        mem_ready,
    output reg  [31:0] mem_addr,
    output reg  [31:0] mem_wdata,
    output reg  [3:0]  mem_wstrb,
    input  wire [31:0] mem_rdata,

    // Pico Co-Processor Interface (PCPI) -> kwt_opt_pcpi_accel
    output reg         pcpi_valid,
    output reg  [31:0] pcpi_insn,
    output reg  [31:0] pcpi_rs1,
    output reg  [31:0] pcpi_rs2,
    input  wire        pcpi_wr,
    input  wire [31:0] pcpi_rd,
    input  wire        pcpi_wait,
    input  wire        pcpi_ready
);

    // Opcodes (RV32I + M + SYSTEM + CUSTOM1)
    localparam [6:0] OP_LUI     = 7'b0110111;
    localparam [6:0] OP_AUIPC   = 7'b0010111;
    localparam [6:0] OP_JAL     = 7'b1101111;
    localparam [6:0] OP_JALR    = 7'b1100111;
    localparam [6:0] OP_BRANCH  = 7'b1100011;
    localparam [6:0] OP_LOAD    = 7'b0000011;
    localparam [6:0] OP_STORE   = 7'b0100011;
    localparam [6:0] OP_IMM     = 7'b0010011;
    localparam [6:0] OP_REG     = 7'b0110011;
    localparam [6:0] OP_SYSTEM  = 7'b1110011;
    localparam [6:0] OP_CUSTOM1 = 7'b0101011;

    localparam [2:0] ST_FETCH      = 3'd0;
    localparam [2:0] ST_FETCH_WAIT = 3'd1;
    localparam [2:0] ST_EXEC       = 3'd2;
    localparam [2:0] ST_MEM_WAIT   = 3'd3;
    localparam [2:0] ST_PCPI_WAIT  = 3'd4;
    localparam [2:0] ST_DIV        = 3'd5;
    localparam [2:0] ST_MUL        = 3'd6;
    localparam [2:0] ST_TRAP       = 3'd7;

    reg [2:0]  state;
    reg [31:0] pc;
    reg [31:0] insn;
    reg [63:0] cycle_cnt;
    reg [63:0] mul_prod_reg;
    reg [2:0]  mul_funct3;
    reg [4:0]  mul_rd;

    // 32 x 32-bit Register File (x0 hardwired to 0)
    reg [31:0] regs [0:31];
    integer r_idx;

    // Instruction Decode Fields
    wire [6:0] opcode = insn[6:0];
    wire [4:0] rd     = insn[11:7];
    wire [2:0] funct3 = insn[14:12];
    wire [4:0] rs1    = insn[19:15];
    wire [4:0] rs2    = insn[24:20];
    wire [6:0] funct7 = insn[31:25];

    wire [31:0] rs1_val = (rs1 == 5'd0) ? 32'd0 : regs[rs1];
    wire [31:0] rs2_val = (rs2 == 5'd0) ? 32'd0 : regs[rs2];

    // Immediates
    wire [31:0] imm_i = {{20{insn[31]}}, insn[31:20]};
    wire [31:0] imm_s = {{20{insn[31]}}, insn[31:25], insn[11:7]};
    wire [31:0] imm_b = {{19{insn[31]}}, insn[31], insn[7], insn[30:25], insn[11:8], 1'b0};
    wire [31:0] imm_u = {insn[31:12], 12'd0};
    wire [31:0] imm_j = {{11{insn[31]}}, insn[31], insn[19:12], insn[20], insn[30:21], 1'b0};

    // -------------------------------------------------------------------------
    // Internal Zero-Skipping ADD/SUB ALU
    // -------------------------------------------------------------------------
    wire is_reg_sub = (opcode == OP_REG) && (funct3 == 3'b000) && funct7[5];
    wire [31:0] alu_op_a = (opcode == OP_AUIPC) ? pc : rs1_val;
    wire [31:0] alu_op_b = (opcode == OP_REG)   ? rs2_val :
                           (opcode == OP_STORE) ? imm_s   :
                           (opcode == OP_AUIPC) ? imm_u   : imm_i;
    wire [31:0] alu_addsub_res;
    wire        alu_addsub_skipped;

    zero_skip_alu_addsub u_cpu_addsub (
        .a(alu_op_a),
        .b(alu_op_b),
        .is_sub(is_reg_sub),
        .res(alu_addsub_res),
        .skipped(alu_addsub_skipped)
    );

    // -------------------------------------------------------------------------
    // Internal Zero-Detected Compressed Booth Multiplier (RV32M MUL / MULH)
    // -------------------------------------------------------------------------
    wire        mul_iso_zero = (~(|rs1_val)) | (~(|rs2_val));
    wire [63:0] mul_prod;

    compressed_booth_mul #(.WIDTH(32)) u_cpu_booth_mul (
        .a(rs1_val),
        .b(rs2_val),
        .isolate_zero(mul_iso_zero),
        .prod(mul_prod)
    );

    // -------------------------------------------------------------------------
    // Branch Comparator
    // -------------------------------------------------------------------------
    reg branch_taken;
    always @(*) begin
        case (funct3)
            3'b000:  branch_taken = (rs1_val == rs2_val);                          // BEQ
            3'b001:  branch_taken = (rs1_val != rs2_val);                          // BNE
            3'b100:  branch_taken = ($signed(rs1_val) <  $signed(rs2_val));        // BLT
            3'b101:  branch_taken = ($signed(rs1_val) >= $signed(rs2_val));        // BGE
            3'b110:  branch_taken = (rs1_val <  rs2_val);                          // BLTU
            3'b111:  branch_taken = (rs1_val >= rs2_val);                          // BGEU
            default: branch_taken = 1'b0;
        endcase
    end

    // -------------------------------------------------------------------------
    // ALU Logic / Shift Operations
    // -------------------------------------------------------------------------
    wire [4:0] shamt = (opcode == OP_REG) ? rs2_val[4:0] : insn[24:20];
    reg [31:0] alu_res;
    always @(*) begin
        case (funct3)
            3'b000: alu_res = alu_addsub_res;                                      // ADD / ADDI / SUB
            3'b001: alu_res = rs1_val << shamt;                                    // SLL / SLLI
            3'b010: alu_res = ($signed(rs1_val) < $signed(alu_op_b)) ? 32'd1 : 32'd0; // SLT / SLTI
            3'b011: alu_res = (rs1_val < alu_op_b) ? 32'd1 : 32'd0;                // SLTU / SLTIU
            3'b100: alu_res = rs1_val ^ alu_op_b;                                  // XOR / XORI
            3'b101: begin // SRA/SRL (keep signed >>> out of mixed-signedness ternary)
                if (funct7[5]) alu_res = $signed(rs1_val) >>> shamt;
                else           alu_res = rs1_val >> shamt;
            end
            3'b110: alu_res = rs1_val | alu_op_b;                                  // OR / ORI
            3'b111: alu_res = rs1_val & alu_op_b;                                  // AND / ANDI
        endcase
    end

    // -------------------------------------------------------------------------
    // 32-Cycle Integer Divider (DIV / DIVU / REM / REMU)
    // -------------------------------------------------------------------------
    reg [5:0]  div_cnt;
    reg [31:0] div_quot, div_rem, div_denom;
    reg        div_neg_q, div_neg_r;
    reg [2:0]  div_funct3;
    reg [4:0]  div_rd;

    // Latched Load/Store Metadata
    reg [2:0]  mem_funct3;
    reg [4:0]  mem_rd;
    reg [1:0]  mem_byte_off;
    reg        mem_is_load;

    wire [31:0] pc_plus4 = pc + 32'd4;
    wire [31:0] load_shifted = mem_rdata >> ({mem_byte_off, 3'b000});

    always @(posedge clk or negedge resetn) begin
        if (!resetn) begin
            state      <= ST_FETCH;
            pc         <= 32'd0;
            insn       <= 32'd0;
            cycle_cnt  <= 64'd0;
            trap       <= 1'b0;
            mem_valid  <= 1'b0;
            mem_instr  <= 1'b0;
            mem_addr   <= 32'd0;
            mem_wdata  <= 32'd0;
            mem_wstrb  <= 4'd0;
            pcpi_valid <= 1'b0;
            pcpi_insn  <= 32'd0;
            pcpi_rs1     <= 32'd0;
            pcpi_rs2     <= 32'd0;
            mul_prod_reg <= 64'd0;
            mul_funct3   <= 3'd0;
            mul_rd       <= 5'd0;
            for (r_idx = 0; r_idx < 32; r_idx = r_idx + 1)
                regs[r_idx] <= 32'd0;
        end else begin
            cycle_cnt <= cycle_cnt + 64'd1;
            regs[0]   <= 32'd0;

            case (state)
                ST_FETCH: begin
                    mem_valid <= 1'b1;
                    mem_instr <= 1'b1;
                    mem_addr  <= pc;
                    mem_wstrb <= 4'b0000;
                    state     <= ST_FETCH_WAIT;
                end

                ST_FETCH_WAIT: begin
                    if (mem_ready) begin
                        mem_valid <= 1'b0;
                        mem_instr <= 1'b0;
                        insn      <= mem_rdata;
                        state     <= ST_EXEC;
                    end
                end

                ST_EXEC: begin
                    case (opcode)
                        OP_LUI: begin
                            if (rd != 5'd0) regs[rd] <= imm_u;
                            pc <= pc_plus4;
                            state <= ST_FETCH;
                        end

                        OP_AUIPC: begin
                            if (rd != 5'd0) regs[rd] <= alu_addsub_res;
                            pc <= pc_plus4;
                            state <= ST_FETCH;
                        end

                        OP_JAL: begin
                            if (rd != 5'd0) regs[rd] <= pc_plus4;
                            pc <= pc + imm_j;
                            state <= ST_FETCH;
                        end

                        OP_JALR: begin
                            if (rd != 5'd0) regs[rd] <= pc_plus4;
                            pc <= (alu_addsub_res) & ~32'd1;
                            state <= ST_FETCH;
                        end

                        OP_BRANCH: begin
                            pc <= branch_taken ? (pc + imm_b) : pc_plus4;
                            state <= ST_FETCH;
                        end

                        OP_LOAD: begin
                            mem_valid    <= 1'b1;
                            mem_instr    <= 1'b0;
                            mem_addr     <= {alu_addsub_res[31:2], 2'b00};
                            mem_wstrb    <= 4'b0000;
                            mem_funct3   <= funct3;
                            mem_rd       <= rd;
                            mem_byte_off <= alu_addsub_res[1:0];
                            mem_is_load  <= 1'b1;
                            state        <= ST_MEM_WAIT;
                        end

                        OP_STORE: begin
                            mem_valid    <= 1'b1;
                            mem_instr    <= 1'b0;
                            mem_addr     <= {alu_addsub_res[31:2], 2'b00};
                            mem_is_load  <= 1'b0;
                            case (funct3[1:0])
                                2'b00: begin // SB
                                    mem_wstrb <= 4'b0001 << alu_addsub_res[1:0];
                                    mem_wdata <= {4{rs2_val[7:0]}};
                                end
                                2'b01: begin // SH
                                    mem_wstrb <= alu_addsub_res[1] ? 4'b1100 : 4'b0011;
                                    mem_wdata <= {2{rs2_val[15:0]}};
                                end
                                default: begin // SW
                                    mem_wstrb <= 4'b1111;
                                    mem_wdata <= rs2_val;
                                end
                            endcase
                            state <= ST_MEM_WAIT;
                        end

                        OP_IMM: begin
                            if (rd != 5'd0) regs[rd] <= alu_res;
                            pc <= pc_plus4;
                            state <= ST_FETCH;
                        end

                        OP_REG: begin
                            if (funct7 == 7'b0000001) begin
                                // RV32M
                                if (!funct3[2]) begin
                                    // MUL / MULH / MULHSU / MULHU via Compressed Booth (1-cycle pipeline)
                                    mul_prod_reg <= mul_prod;
                                    mul_funct3   <= funct3;
                                    mul_rd       <= rd;
                                    state        <= ST_MUL;
                                end else begin
                                    // DIV / DIVU / REM / REMU
                                    div_funct3 <= funct3;
                                    div_rd     <= rd;
                                    if (rs2_val == 32'd0) begin
                                        if (rd != 5'd0)
                                            regs[rd] <= funct3[1] ? rs1_val : 32'hFFFF_FFFF;
                                        pc <= pc_plus4;
                                        state <= ST_FETCH;
                                    end else begin
                                        div_neg_q <= !funct3[0] && (rs1_val[31] ^ rs2_val[31]);
                                        div_neg_r <= !funct3[0] && rs1_val[31];
                                        div_quot  <= (!funct3[0] && rs1_val[31]) ? (~rs1_val + 32'd1) : rs1_val;
                                        div_denom <= (!funct3[0] && rs2_val[31]) ? (~rs2_val + 32'd1) : rs2_val;
                                        div_rem   <= 32'd0;
                                        div_cnt   <= 6'd32;
                                        state     <= ST_DIV;
                                    end
                                end
                            end else begin
                                if (rd != 5'd0) regs[rd] <= alu_res;
                                pc <= pc_plus4;
                                state <= ST_FETCH;
                            end
                        end

                        OP_SYSTEM: begin
                            // CSRRS/CSRRC/CSRRW for RDCYCLE (0xC00) & RDCYCLEH (0xC80)
                            if (funct3 != 3'b000) begin
                                if (rd != 5'd0) begin
                                    if (insn[31:20] == 12'hC80) regs[rd] <= cycle_cnt[63:32];
                                    else                         regs[rd] <= cycle_cnt[31:0];
                                end
                                pc <= pc_plus4;
                                state <= ST_FETCH;
                            end else begin
                                trap  <= 1'b1;
                                state <= ST_TRAP;
                            end
                        end

                        OP_CUSTOM1: begin
                            pcpi_valid <= 1'b1;
                            pcpi_insn  <= insn;
                            pcpi_rs1   <= rs1_val;
                            pcpi_rs2   <= rs2_val;
                            state      <= ST_PCPI_WAIT;
                        end

                        default: begin
                            trap  <= 1'b1;
                            state <= ST_TRAP;
                        end
                    endcase
                end

                ST_MEM_WAIT: begin
                    if (mem_ready) begin
                        mem_valid <= 1'b0;
                        mem_wstrb <= 4'b0000;
                        if (mem_is_load && (mem_rd != 5'd0)) begin
                            case (mem_funct3)
                                3'b000: regs[mem_rd] <= {{24{load_shifted[7]}},  load_shifted[7:0]};   // LB
                                3'b001: regs[mem_rd] <= {{16{load_shifted[15]}}, load_shifted[15:0]};  // LH
                                3'b010: regs[mem_rd] <= mem_rdata;                                     // LW
                                3'b100: regs[mem_rd] <= {24'd0, load_shifted[7:0]};                    // LBU
                                3'b101: regs[mem_rd] <= {16'd0, load_shifted[15:0]};                   // LHU
                                default: regs[mem_rd] <= mem_rdata;
                            endcase
                        end
                        pc    <= pc_plus4;
                        state <= ST_FETCH;
                    end
                end

                ST_PCPI_WAIT: begin
                    if (pcpi_ready) begin
                        pcpi_valid <= 1'b0;
                        if (pcpi_wr && (rd != 5'd0))
                            regs[rd] <= pcpi_rd;
                        pc    <= pc_plus4;
                        state <= ST_FETCH;
                    end
                end

                ST_DIV: begin
                    if (div_cnt != 6'd0) begin
                        if ({div_rem[30:0], div_quot[31]} >= div_denom) begin
                            div_rem  <= {div_rem[30:0], div_quot[31]} - div_denom;
                            div_quot <= {div_quot[30:0], 1'b1};
                        end else begin
                            div_rem  <= {div_rem[30:0], div_quot[31]};
                            div_quot <= {div_quot[30:0], 1'b0};
                        end
                        div_cnt <= div_cnt - 6'd1;
                    end else begin
                        if (div_rd != 5'd0) begin
                            if (div_funct3[1]) // REM / REMU
                                regs[div_rd] <= div_neg_r ? (~div_rem + 32'd1) : div_rem;
                            else               // DIV / DIVU
                                regs[div_rd] <= div_neg_q ? (~div_quot + 32'd1) : div_quot;
                        end
                        pc    <= pc_plus4;
                        state <= ST_FETCH;
                    end
                end

                ST_MUL: begin
                    if (mul_rd != 5'd0)
                        regs[mul_rd] <= (mul_funct3 == 3'b000) ? mul_prod_reg[31:0] : mul_prod_reg[63:32];
                    pc    <= pc_plus4;
                    state <= ST_FETCH;
                end

                ST_TRAP: begin
                    trap <= 1'b1;
                end

                default: state <= ST_FETCH;
            endcase
        end
    end

endmodule
