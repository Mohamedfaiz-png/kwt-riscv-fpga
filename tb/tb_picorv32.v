`timescale 1ns/1ps

module tb_picorv32;
    reg         clk;
    reg         resetn;
    wire        trap;
    wire        mem_valid, mem_instr;
    reg         mem_ready;
    wire [31:0] mem_addr, mem_wdata;
    wire [3:0]  mem_wstrb;
    wire [31:0] mem_rdata;

    wire        pcpi_valid, pcpi_wr, pcpi_wait, pcpi_ready;
    wire [31:0] pcpi_insn, pcpi_rs1, pcpi_rs2, pcpi_rd;
    wire        zero_skip_flag;
    wire [31:0] zero_skip_cnt;

    bram_64kb u_ram (
        .clk(clk),
        .en(mem_valid),
        .wstrb(mem_wstrb),
        .addr(mem_addr[15:2]),
        .wdata(mem_wdata),
        .rdata(mem_rdata)
    );

    always @(posedge clk or negedge resetn) begin
        if (!resetn) mem_ready <= 1'b0;
        else         mem_ready <= mem_valid && !mem_ready;
    end

    kwt_opt_pcpi_accel #(
        .LUT1_FILE("C:/Sem_5/Analog IC Design/RISC-V_Project_Dec/kwt_tiny_fpga/rtl/lut1_exp.hex"),
        .LUT2_FILE("C:/Sem_5/Analog IC Design/RISC-V_Project_Dec/kwt_tiny_fpga/rtl/lut2_inv.hex"),
        .LUT3_FILE("C:/Sem_5/Analog IC Design/RISC-V_Project_Dec/kwt_tiny_fpga/rtl/lut3_gelu.hex")
    ) u_accel (
        .clk(clk), .rst_n(resetn),
        .pcpi_valid(pcpi_valid), .pcpi_insn(pcpi_insn),
        .pcpi_rs1(pcpi_rs1), .pcpi_rs2(pcpi_rs2),
        .pcpi_wr(pcpi_wr), .pcpi_rd(pcpi_rd),
        .pcpi_wait(pcpi_wait), .pcpi_ready(pcpi_ready),
        .zero_skip_flag(zero_skip_flag), .zero_skip_cnt(zero_skip_cnt)
    );

    picorv32 dut (
        .clk(clk), .resetn(resetn), .trap(trap),
        .mem_valid(mem_valid), .mem_instr(mem_instr), .mem_ready(mem_ready),
        .mem_addr(mem_addr), .mem_wdata(mem_wdata), .mem_wstrb(mem_wstrb), .mem_rdata(mem_rdata),
        .pcpi_valid(pcpi_valid), .pcpi_insn(pcpi_insn),
        .pcpi_rs1(pcpi_rs1), .pcpi_rs2(pcpi_rs2),
        .pcpi_wr(pcpi_wr), .pcpi_rd(pcpi_rd),
        .pcpi_wait(pcpi_wait), .pcpi_ready(pcpi_ready)
    );

    initial clk = 1'b0;
    always #10 clk = ~clk;

    initial begin
        // Load mini RISC-V machine code program into BRAM:
        // 0: ADDI x1, x0, 12       -> x1 = 12 (0x00c00093)
        // 1: ADDI x2, x0, -6       -> x2 = -6 (0xffa00113)
        // 2: MUL  x3, x1, x2       -> x3 = -72 via Compressed Booth (0x022081b3)
        // 3: LUI  x4, 0x0a000      -> x4 = 0x0a000000 (0x0a000237)
        // 4: ADDI x4, x4, 4        -> x4 = 0x0a000004 = {10,0,0,4} (0x00420213)
        // 5: ADDI x5, x0, 2        -> x5 = 2 (0x00200293)
        // 6: KWT.BMAC4 x6, x4, x5  -> 4*2 = 8 (2 zero lanes skipped!) (0x0052232b)
        // 7: KWT.ACC_RD x7, x0     -> x7 = 8 (0x000073ab)
        // 8: ADD  x8, x3, x7       -> x8 = -72 + 8 = -64 (0x00718433)
        // 9: SW   x8, 256(x0)      -> mem[word 64] = -64 (0x10802023)
        // 10: EBREAK               -> trap=1 (0x00100073)
        u_ram.mem[0]  = 32'h00c00093;
        u_ram.mem[1]  = 32'hffa00113;
        u_ram.mem[2]  = 32'h022081b3;
        u_ram.mem[3]  = 32'h0a000237;
        u_ram.mem[4]  = 32'h00420213;
        u_ram.mem[5]  = 32'h00200293;
        u_ram.mem[6]  = 32'h0052232b;
        u_ram.mem[7]  = 32'h000073ab;
        u_ram.mem[8]  = 32'h00718433;
        u_ram.mem[9]  = 32'h10802023;
        u_ram.mem[10] = 32'h00100073;

        resetn = 1'b0;
        repeat (5) @(posedge clk);
        resetn = 1'b1;

        wait (trap == 1'b1);
        @(posedge clk);

        if ($signed(u_ram.mem[64]) === -32'sd64) begin
            $display("PASS: RISC-V + Compressed Booth MUL + KWT.BMAC4 + KWT.ACC_RD = %0d (zero_skips=%0d)",
                     $signed(u_ram.mem[64]), zero_skip_cnt);
            $display("ALL PICORV32 CPU TESTS PASSED!");
        end else begin
            $display("FAIL: mem[64] = %0d, expected -64", $signed(u_ram.mem[64]));
        end
        $finish;
    end
endmodule
