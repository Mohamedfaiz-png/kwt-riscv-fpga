// =============================================================================
// Module: gpio_ctrl
// Description:
//   Memory-Mapped GPIO Controller for Digilent ZedBoard:
//     - Synchronizes SW[2:0] (clip select) and BTNC (inference trigger)
//     - Latches CPU-written status onto LD[6:0] (LD0=Done, LD[3:1]=Class 0..4)
//     - Drives LD[7] with a 50 MHz heartbeat counter (~1.5 Hz)
//   100% Pure Verilog-2001, Vivado-ready.
// =============================================================================
module gpio_ctrl (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        mmio_we,
    input  wire [31:0] mmio_wdata,
    input  wire [2:0]  sw_in,
    input  wire        btn_in,
    output wire [31:0] mmio_rdata,
    output wire [7:0]  led_out
);

    // Two-stage synchronizers for external mechanical switches & button
    reg [2:0] sw_sync_0, sw_sync_1;
    reg       btn_sync_0, btn_sync_1;

    reg [6:0]  led_reg;
    reg [24:0] hb_cnt;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sw_sync_0  <= 3'd0;
            sw_sync_1  <= 3'd0;
            btn_sync_0 <= 1'b0;
            btn_sync_1 <= 1'b0;
            led_reg    <= 7'd0;
            hb_cnt     <= 25'd0;
        end else begin
            sw_sync_0  <= sw_in;
            sw_sync_1  <= sw_sync_0;
            btn_sync_0 <= btn_in;
            btn_sync_1 <= btn_sync_0;

            if (mmio_we) begin
                led_reg <= mmio_wdata[6:0];
            end

            hb_cnt <= hb_cnt + 25'd1;
        end
    end

    assign led_out    = {hb_cnt[24], led_reg};
    assign mmio_rdata = {20'd0, led_out, btn_sync_1, sw_sync_1};

endmodule
