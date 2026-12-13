`timescale 1ns/1ps

module tb_zedboard_soc;
    localparam BIT_CLKS_50M = 50000000 / 115200; // 434

    reg        clk_100m;
    reg        rst_btn;
    reg        btn_start;
    reg  [2:0] sw;
    reg        uart_rx_pin;
    wire       uart_tx_pin;
    wire [7:0] led;

    zedboard_soc_top #(
        .LUT1_FILE("C:/Sem_5/Analog IC Design/RISC-V_Project_Dec/kwt_tiny_fpga/rtl/lut1_exp.hex"),
        .LUT2_FILE("C:/Sem_5/Analog IC Design/RISC-V_Project_Dec/kwt_tiny_fpga/rtl/lut2_inv.hex"),
        .LUT3_FILE("C:/Sem_5/Analog IC Design/RISC-V_Project_Dec/kwt_tiny_fpga/rtl/lut3_gelu.hex")
    ) dut (
        .clk_100m(clk_100m),
        .rst_btn(rst_btn),
        .btn_start(btn_start),
        .sw(sw),
        .uart_rx_pin(uart_rx_pin),
        .uart_tx_pin(uart_tx_pin),
        .led(led)
    );

    // 100 MHz board oscillator
    initial clk_100m = 1'b0;
    always #5 clk_100m = ~clk_100m;

    task send_pc_byte;
        input [7:0] b;
        integer i;
        begin
            uart_rx_pin = 1'b0;
            repeat (BIT_CLKS_50M * 2) @(posedge clk_100m);
            for (i = 0; i < 8; i = i + 1) begin
                uart_rx_pin = b[i];
                repeat (BIT_CLKS_50M * 2) @(posedge clk_100m);
            end
            uart_rx_pin = 1'b1;
            repeat (BIT_CLKS_50M * 2) @(posedge clk_100m);
        end
    endtask

    reg [7:0] rx_from_fpga;
    task recv_fpga_byte;
        integer i;
        begin
            @(negedge uart_tx_pin);
            repeat (BIT_CLKS_50M) @(posedge clk_100m); // Half-bit at 50MHz (= BIT_CLKS_50M at 100MHz)
            for (i = 0; i < 8; i = i + 1) begin
                repeat (BIT_CLKS_50M * 2) @(posedge clk_100m);
                rx_from_fpga[i] = uart_tx_pin;
            end
            repeat (BIT_CLKS_50M * 2) @(posedge clk_100m);
        end
    endtask

    initial begin
        // Mini end-to-end RISC-V program in BRAM:
        // 0: LUI  x10, 0x10000          -> x10 = 0x10000000 (MMIO base)
        // 1: LW   x11, 4(x10)           -> poll UART_RX (0x10000004)
        // 2: ANDI x12, x11, 0x100       -> check rx_avail bit 8
        // 3: BEQ  x12, x0, -8           -> loop back to instr 1
        // 4: ANDI x11, x11, 0xFF        -> x11 = received MFSC byte (0x04)
        // 5: ADDI x13, x0, 10           -> x13 = weight (10)
        // 6: KWT.BMAC4 x14, x11, x13    -> 4 * 10 = 40 (3 zero lanes skipped!)
        // 7: KWT.ACC_RD x15, x0         -> x15 = 40
        // 8: ADDI x16, x0, 5            -> x16 = 0x05 (LD0=Done=1, Class=2 "up")
        // 9: SW   x16, 8(x10)           -> write LEDs (0x10000008)
        // 10: ADDI x17, x0, 85          -> 'U' (ASCII 85)
        // 11: SW   x17, 0(x10)          -> send 'U' over UART_TX (0x10000000)
        // 12: JAL  x0, 0                -> idle loop
        dut.u_bram.mem[0]  = 32'h10000537;
        dut.u_bram.mem[1]  = 32'h00452583;
        dut.u_bram.mem[2]  = 32'h1005f613;
        dut.u_bram.mem[3]  = 32'hfe060ce3;
        dut.u_bram.mem[4]  = 32'h0ff5f593;
        dut.u_bram.mem[5]  = 32'h00a00693;
        dut.u_bram.mem[6]  = 32'h00d5a72b;
        dut.u_bram.mem[7]  = 32'h000077ab;
        dut.u_bram.mem[8]  = 32'h00500813;
        dut.u_bram.mem[9]  = 32'h01052423;
        dut.u_bram.mem[10] = 32'h05500893;
        dut.u_bram.mem[11] = 32'h01152023;
        dut.u_bram.mem[12] = 32'h0000006f;

        rst_btn = 1'b1; btn_start = 1'b0; sw = 3'b010; uart_rx_pin = 1'b1;
        #100;
        rst_btn = 1'b0;
        #1000;

        fork
            begin
                // Stream sample MFSC byte 0x04 from PC -> ZedBoard UART RX
                send_pc_byte(8'h04);
            end
            begin
                // Receive 'U' back from ZedBoard UART TX
                recv_fpga_byte();
                $display("UART TX from ZedBoard: '%c' (0x%02x)", rx_from_fpga, rx_from_fpga);
                $display("ZedBoard LEDs[6:0]: 0x%02x (LD0=%b, Class=%0d)", led[6:0], led[0], led[3:1]);
                $display("Accelerator Zero-Skips: %0d", dut.zero_skip_cnt);
                if (rx_from_fpga == "U" && led[3:0] == 4'b010_1 && dut.zero_skip_cnt == 32'd4)
                    $display("ALL ZEDBOARD FULL-SOC END-TO-END TESTS PASSED!");
                else
                    $display("ZEDBOARD FULL-SOC TEST FAILED!");
                $finish;
            end
        join
    end
endmodule
