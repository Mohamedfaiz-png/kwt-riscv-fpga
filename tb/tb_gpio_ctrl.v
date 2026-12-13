`timescale 1ns/1ps

module tb_gpio_ctrl;
    reg         clk;
    reg         rst_n;
    reg         mmio_we;
    reg  [31:0] mmio_wdata;
    reg  [2:0]  sw_in;
    reg         btn_in;
    wire [31:0] mmio_rdata;
    wire [7:0]  led_out;

    gpio_ctrl dut (
        .clk(clk), .rst_n(rst_n),
        .mmio_we(mmio_we), .mmio_wdata(mmio_wdata),
        .sw_in(sw_in), .btn_in(btn_in),
        .mmio_rdata(mmio_rdata), .led_out(led_out)
    );

    initial clk = 1'b0;
    always #10 clk = ~clk;

    integer errors;

    initial begin
        errors = 0;
        rst_n = 1'b0; mmio_we = 1'b0; mmio_wdata = 32'd0;
        sw_in = 3'd0; btn_in = 1'b0;
        repeat (4) @(posedge clk);
        rst_n = 1'b1;

        // 1. Test switch & button 2-cycle synchronization
        @(negedge clk);
        sw_in = 3'b101; btn_in = 1'b1;
        repeat (3) @(posedge clk); #1;
        if (mmio_rdata[3:0] !== 4'b1_101) begin
            $display("FAIL sync: got 0x%x, exp 0x%x", mmio_rdata[3:0], 4'b1_101);
            errors = errors + 1;
        end else begin
            $display("PASS sync: sw+btn=0x%x", mmio_rdata[3:0]);
        end

        // 2. Test MMIO LED write (Done=1, Class=3'b010 ("up") -> 7'b000_010_1 = 7'h05)
        @(negedge clk);
        mmio_we    = 1'b1;
        mmio_wdata = 32'h0000_0005;
        @(posedge clk); #1;
        mmio_we = 1'b0;
        if (led_out[6:0] !== 7'h05) begin
            $display("FAIL led write: got 0x%02x, exp 0x05", led_out[6:0]);
            errors = errors + 1;
        end else begin
            $display("PASS led write: led_out[6:0]=0x%02x", led_out[6:0]);
        end

        if (errors == 0)
            $display("ALL GPIO_CTRL TESTS PASSED!");
        else
            $display("GPIO_CTRL FAILED with %0d errors.", errors);
        $finish;
    end
endmodule
