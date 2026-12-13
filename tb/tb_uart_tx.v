`timescale 1ns/1ps

module tb_uart_tx;
    localparam CLK_PERIOD = 20; // 50 MHz

    reg        clk;
    reg        rst_n;
    reg        tx_start;
    reg  [7:0] tx_data;
    wire       tx_pin;
    wire       tx_busy;
    wire [7:0] rx_data;
    wire       rx_valid;

    uart_tx #(.CLK_FREQ_HZ(50000000), .BAUD_RATE(115200)) dut_tx (
        .clk(clk), .rst_n(rst_n),
        .tx_start(tx_start), .tx_data(tx_data),
        .tx_pin(tx_pin), .tx_busy(tx_busy)
    );

    // Loopback into uart_rx to verify exact serial framing
    uart_rx #(.CLK_FREQ_HZ(50000000), .BAUD_RATE(115200)) u_rx_check (
        .clk(clk), .rst_n(rst_n),
        .rx_pin(tx_pin), .rx_data(rx_data), .rx_valid(rx_valid)
    );

    initial clk = 1'b0;
    always #(CLK_PERIOD/2) clk = ~clk;

    integer i, errors;
    reg [7:0] msg [0:3];

    initial begin
        errors = 0;
        msg[0] = "Y";
        msg[1] = "E";
        msg[2] = "S";
        msg[3] = 8'h0A; // '\n'

        rst_n = 1'b0; tx_start = 1'b0; tx_data = 8'd0;
        repeat (10) @(posedge clk);
        rst_n = 1'b1;
        repeat (10) @(posedge clk);

        for (i = 0; i < 4; i = i + 1) begin
            @(negedge clk);
            tx_data  = msg[i];
            tx_start = 1'b1;
            @(posedge clk);
            @(negedge clk);
            tx_start = 1'b0;

            @(posedge rx_valid);
            if (rx_data !== msg[i]) begin
                $display("FAIL idx=%0d: got 0x%02x, exp 0x%02x", i, rx_data, msg[i]);
                errors = errors + 1;
            end else begin
                $display("PASS idx=%0d: transmitted & received 0x%02x ('%c')", i, rx_data, rx_data);
            end
            wait (!tx_busy);
            repeat (5) @(posedge clk);
        end

        if (errors == 0)
            $display("ALL UART_TX LOOPBACK TESTS PASSED!");
        else
            $display("UART_TX FAILED with %0d errors.", errors);
        $finish;
    end
endmodule
