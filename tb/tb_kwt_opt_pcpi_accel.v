`timescale 1ns/1ps

module tb_kwt_opt_pcpi_accel;
    reg         clk;
    reg         rst_n;
    reg         pcpi_valid;
    reg  [31:0] pcpi_insn;
    reg  [31:0] pcpi_rs1;
    reg  [31:0] pcpi_rs2;
    wire        pcpi_wr;
    wire [31:0] pcpi_rd;
    wire        pcpi_wait;
    wire        pcpi_ready;
    wire        zero_skip_flag;
    wire [31:0] zero_skip_cnt;

    kwt_opt_pcpi_accel #(
        .LUT1_FILE("C:/Sem_5/Analog IC Design/RISC-V_Project_Dec/kwt_tiny_fpga/rtl/lut1_exp.hex"),
        .LUT2_FILE("C:/Sem_5/Analog IC Design/RISC-V_Project_Dec/kwt_tiny_fpga/rtl/lut2_inv.hex"),
        .LUT3_FILE("C:/Sem_5/Analog IC Design/RISC-V_Project_Dec/kwt_tiny_fpga/rtl/lut3_gelu.hex")
    ) dut (
        .clk(clk), .rst_n(rst_n),
        .pcpi_valid(pcpi_valid), .pcpi_insn(pcpi_insn),
        .pcpi_rs1(pcpi_rs1), .pcpi_rs2(pcpi_rs2),
        .pcpi_wr(pcpi_wr), .pcpi_rd(pcpi_rd),
        .pcpi_wait(pcpi_wait), .pcpi_ready(pcpi_ready),
        .zero_skip_flag(zero_skip_flag), .zero_skip_cnt(zero_skip_cnt)
    );

    initial clk = 1'b0;
    always #10 clk = ~clk; // 50 MHz

    integer errors;

    function [31:0] make_custom1;
        input [2:0] f3;
        begin
            // R-type: funct7=0, rs2=2, rs1=1, funct3=f3, rd=3, opcode=7'b0101011
            make_custom1 = {7'b0000000, 5'd2, 5'd1, f3, 5'd3, 7'b0101011};
        end
    endfunction

    task exec_insn;
        input [255:0] label;
        input [2:0]   f3;
        input [31:0]  r1;
        input [31:0]  r2;
        input [31:0]  exp_rd;
        begin
            @(negedge clk);
            pcpi_valid = 1'b1;
            pcpi_insn  = make_custom1(f3);
            pcpi_rs1   = r1;
            pcpi_rs2   = r2;
            @(posedge clk); #1;
            if (!pcpi_ready || !pcpi_wr || pcpi_rd !== exp_rd) begin
                $display("FAIL [%0s]: f3=%0d r1=0x%08x r2=0x%08x -> got 0x%08x, exp 0x%08x",
                         label, f3, r1, r2, pcpi_rd, exp_rd);
                errors = errors + 1;
            end else begin
                $display("PASS [%0s]: rd=0x%08x skip=%b total_skips=%0d",
                         label, pcpi_rd, zero_skip_flag, zero_skip_cnt);
            end
            pcpi_valid = 1'b0;
            @(posedge clk);
        end
    endtask

    initial begin
        errors = 0;
        rst_n = 1'b0;
        pcpi_valid = 1'b0;
        pcpi_insn = 32'd0;
        pcpi_rs1 = 32'd0;
        pcpi_rs2 = 32'd0;
        repeat (4) @(posedge clk);
        rst_n = 1'b1;

        // 1. Test KWT.BMAC4 (4xINT8) + KWT.ACC_RD
        // rs1 = {+10, 0, -5, +4}, rs2 = {+2, +9, +3, 0} -> 10*2 + 0*9 + (-5)*3 + 4*0 = 20 - 15 = 5 (2 lanes skipped!)
        exec_insn("BMAC4 #1 (2 zero lanes)", 3'b010, 32'h0a_00_fb_04, 32'h02_09_03_00, 32'sd5);
        // rs1 = {+12, +1, +2, +3}, rs2 = {-6, +10, +10, +10} -> -72 + 10 + 20 + 30 = -12; acc = 5 + (-12) = -7
        exec_insn("BMAC4 #2 (12*-6=-72)",    3'b010, 32'h0c_01_02_03, 32'hfa_0a_0a_0a, -32'sd7);
        // Add all-zero lanes -> acc_add_skipped=1, 4 lane skips + 1 add skip = +5 skips, acc stays -7
        exec_insn("BMAC4 #3 (all zero)",     3'b010, 32'h00_00_00_00, 32'h11_22_33_44, -32'sd7);
        // ACC_RD with shift=0 -> returns -7 and clears acc_reg
        exec_insn("ACC_RD shift=0",          3'b111, 32'd0,           32'd0,           -32'sd7);
        // Verify acc_reg was cleared: BMAC4 {1,0,0,0}*{100,0,0,0} = 100, then shift >> 2 = 25
        exec_insn("BMAC4 after clear",       3'b010, 32'h01_00_00_00, 32'h64_00_00_00, 32'sd100);
        exec_insn("ACC_RD shift=2 (>>2)",    3'b111, 32'd2,           32'd0,           32'sd25);

        // 2. Test KWT.ZBMUL (funct3=6)
        exec_insn("ZBMUL zero-skip",         3'b110, 32'd0,           32'd12345,       32'd0);
        exec_insn("ZBMUL 17 * -25",          3'b110, 32'd17,          -32'sd25,        -32'sd425);

        // 3. Test KWT.EXP, KWT.INV, KWT.GELU, KWT.F2X, KWT.X2F
        exec_insn("EXP(0.0)",                3'b000, 32'h0000_0000,   32'd0,           32'h0100_0000);
        exec_insn("EXP(1.0)",                3'b000, 32'h0100_0000,   32'd0,           32'h005e_2d59);
        exec_insn("INV(2.0)",                3'b001, 32'h0200_0000,   32'd0,           32'h0080_0000);
        exec_insn("GELU(0.0)",               3'b011, 32'h0000_0000,   32'd0,           32'h0000_0000);
        exec_insn("GELU(1.2)",               3'b011, 32'h0133_3333,   32'd0,           32'h0114_d862);
        exec_insn("F2X(-1.5)",               3'b100, 32'hbfc0_0000,   32'd0,           32'hfe80_0000);
        exec_insn("X2F(-1.5)",               3'b101, 32'hfe80_0000,   32'd0,           32'hbfc0_0000);

        if (errors == 0)
            $display("ALL 15 KWT_OPT_PCPI_ACCEL TESTS PASSED! (Total Zero-Skips=%0d)", zero_skip_cnt);
        else
            $display("KWT_OPT_PCPI_ACCEL FAILED with %0d errors.", errors);
        $finish;
    end
endmodule
