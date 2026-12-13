// =============================================================================
// Module: zedboard_soc_top
// Description:
//   Top-Level End-to-End 100% Pure Verilog-2001 RISC-V + KWT-OPT SoC
//   for Digilent ZedBoard (XC7Z020-CLG484-1, 50 MHz).
//   Memory Map:
//     0x0000_0000 - 0x0000_FFFF : 64 kB Single-Port BRAM (bram_64kb)
//     0x1000_0000               : UART TX (W: [7:0] byte, R: [0] tx_busy)
//     0x1000_0004               : UART RX (R: [8] rx_avail, [7:0] rx_byte)
//     0x1000_0008               : GPIO    (W: [6:0] led, R: sw/btn/led)
//     0x1000_000C               : Zero-Skip Counter (R: 32-bit count)
// =============================================================================
module zedboard_soc_top #(
    parameter BRAM_INIT_FILE = "firmware.hex",
    parameter LUT1_FILE      = "lut1_exp.hex",
    parameter LUT2_FILE      = "lut2_inv.hex",
    parameter LUT3_FILE      = "lut3_gelu.hex"
)(
    input  wire       clk_100m,
    input  wire       rst_btn,
    input  wire       btn_start,
    input  wire [2:0] sw,
    input  wire       uart_rx_pin,
    output wire       uart_tx_pin,
    output wire [7:0] led
);

    // -------------------------------------------------------------------------
    // 1. Clock (100 MHz -> 50 MHz) & Synchronized Reset
    // -------------------------------------------------------------------------
    wire clk_50m;
    wire rst_n;

    clk_rst_gen u_clk_rst (
        .clk_100m(clk_100m),
        .rst_in(rst_btn),
        .clk_50m(clk_50m),
        .rst_n(rst_n)
    );

    // -------------------------------------------------------------------------
    // 2. RISC-V Processor (PicoRV32 RV32IM + Booth + Zero-Skip + PCPI)
    // -------------------------------------------------------------------------
    wire        trap;
    wire        mem_valid, mem_instr;
    reg         mem_ready;
    wire [31:0] mem_addr, mem_wdata;
    wire [3:0]  mem_wstrb;
    reg  [31:0] mmio_rdata;
    wire [31:0] mem_rdata;

    wire        pcpi_valid, pcpi_wr, pcpi_wait, pcpi_ready;
    wire [31:0] pcpi_insn, pcpi_rs1, pcpi_rs2, pcpi_rd;
    wire        zero_skip_flag;
    wire [31:0] zero_skip_cnt;

    picorv32 u_cpu (
        .clk(clk_50m),
        .resetn(rst_n),
        .trap(trap),
        .mem_valid(mem_valid),
        .mem_instr(mem_instr),
        .mem_ready(mem_ready),
        .mem_addr(mem_addr),
        .mem_wdata(mem_wdata),
        .mem_wstrb(mem_wstrb),
        .mem_rdata(mem_rdata),
        .pcpi_valid(pcpi_valid),
        .pcpi_insn(pcpi_insn),
        .pcpi_rs1(pcpi_rs1),
        .pcpi_rs2(pcpi_rs2),
        .pcpi_wr(pcpi_wr),
        .pcpi_rd(pcpi_rd),
        .pcpi_wait(pcpi_wait),
        .pcpi_ready(pcpi_ready)
    );

    // -------------------------------------------------------------------------
    // 3. KWT-OPT Custom Instruction Accelerator (ASIC Core)
    // -------------------------------------------------------------------------
    kwt_opt_pcpi_accel #(
        .LUT1_FILE(LUT1_FILE),
        .LUT2_FILE(LUT2_FILE),
        .LUT3_FILE(LUT3_FILE)
    ) u_accel (
        .clk(clk_50m),
        .rst_n(rst_n),
        .pcpi_valid(pcpi_valid),
        .pcpi_insn(pcpi_insn),
        .pcpi_rs1(pcpi_rs1),
        .pcpi_rs2(pcpi_rs2),
        .pcpi_wr(pcpi_wr),
        .pcpi_rd(pcpi_rd),
        .pcpi_wait(pcpi_wait),
        .pcpi_ready(pcpi_ready),
        .zero_skip_flag(zero_skip_flag),
        .zero_skip_cnt(zero_skip_cnt)
    );

    // -------------------------------------------------------------------------
    // 4. 64 kB Single-Port BRAM (0x0000_0000 - 0x0000_FFFF)
    // -------------------------------------------------------------------------
    wire sel_bram    = mem_valid && (mem_addr[31:16] == 16'h0000);
    wire sel_mmio    = mem_valid && (mem_addr[31:16] == 16'h1000);
    wire sel_uart_tx = sel_mmio  && (mem_addr[7:0]   == 8'h00);
    wire sel_uart_rx = sel_mmio  && (mem_addr[7:0]   == 8'h04);
    wire sel_gpio    = sel_mmio  && (mem_addr[7:0]   == 8'h08);
    wire sel_zcnt    = sel_mmio  && (mem_addr[7:0]   == 8'h0C);

    wire [31:0] bram_rdata;

    bram_64kb #(.INIT_FILE(BRAM_INIT_FILE)) u_bram (
        .clk(clk_50m),
        .en(sel_bram),
        .wstrb(mem_wstrb),
        .addr(mem_addr[15:2]),
        .wdata(mem_wdata),
        .rdata(bram_rdata)
    );

    // -------------------------------------------------------------------------
    // 5. UART RX / TX & GPIO Peripherals
    // -------------------------------------------------------------------------
    wire [7:0] rx_byte;
    wire       rx_valid;
    reg  [7:0] rx_buf;
    reg        rx_avail;

    uart_rx #(.CLK_FREQ_HZ(50000000), .BAUD_RATE(115200)) u_uart_rx (
        .clk(clk_50m),
        .rst_n(rst_n),
        .rx_pin(uart_rx_pin),
        .rx_data(rx_byte),
        .rx_valid(rx_valid)
    );

    reg        tx_start;
    reg  [7:0] tx_data;
    wire       tx_busy;

    uart_tx #(.CLK_FREQ_HZ(50000000), .BAUD_RATE(115200)) u_uart_tx (
        .clk(clk_50m),
        .rst_n(rst_n),
        .tx_start(tx_start),
        .tx_data(tx_data),
        .tx_pin(uart_tx_pin),
        .tx_busy(tx_busy)
    );

    wire [31:0] gpio_rdata;
    wire        gpio_we = sel_gpio && (|mem_wstrb) && !mem_ready;

    gpio_ctrl u_gpio (
        .clk(clk_50m),
        .rst_n(rst_n),
        .mmio_we(gpio_we),
        .mmio_wdata(mem_wdata),
        .sw_in(sw),
        .btn_in(btn_start),
        .mmio_rdata(gpio_rdata),
        .led_out(led)
    );

    // -------------------------------------------------------------------------
    // 6. Bus Handshake & MMIO Registers
    // -------------------------------------------------------------------------
    // bram_64kb is already synchronous (1-cycle latency), so mux bram_rdata directly
    assign mem_rdata = sel_bram ? bram_rdata : mmio_rdata;

    always @(posedge clk_50m or negedge rst_n) begin
        if (!rst_n) begin
            mem_ready  <= 1'b0;
            mmio_rdata <= 32'd0;
            tx_start   <= 1'b0;
            tx_data    <= 8'd0;
            rx_buf     <= 8'd0;
            rx_avail   <= 1'b0;
        end else begin
            mem_ready <= 1'b0;
            tx_start  <= 1'b0;

            if (rx_valid) begin
                rx_buf   <= rx_byte;
                rx_avail <= 1'b1;
            end

            if (mem_valid && !mem_ready) begin
                mem_ready <= 1'b1;

                if (sel_uart_tx) begin
                    if (|mem_wstrb) begin
                        tx_data  <= mem_wdata[7:0];
                        tx_start <= 1'b1;
                    end
                    mmio_rdata <= {31'd0, tx_busy};
                end else if (sel_uart_rx) begin
                    mmio_rdata <= {23'd0, rx_avail, rx_buf};
                    if (!(|mem_wstrb))
                        rx_avail <= 1'b0; // Clear flag on CPU read
                end else if (sel_gpio) begin
                    mmio_rdata <= gpio_rdata;
                end else if (sel_zcnt) begin
                    mmio_rdata <= zero_skip_cnt;
                end else begin
                    mmio_rdata <= 32'd0;
                end
            end
        end
    end

endmodule
