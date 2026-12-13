`timescale 1ns/1ps

module tb_uart_rx;
    localparam CLK_PERIOD = 20; // 50 MHz
    localparam BIT_CLKS   = 50000000 / 115200; // 434

    reg        clk;
    reg        rst_n;
    reg        rx_pin;
    wire [7:0] rx_data;
    wire       rx_valid;

    uart_rx #(
        .CLK_FREQ_HZ(50000000),
        .BAUD_RATE(115200)
    ) dut (
        .clk(clk),
        .rst_n(rst_n),
        .rx_pin(rx_pin),
        .rx_data(rx_data),
        .rx_valid(rx_valid)
    );

    initial clk = 1'b0;
    always #(CLK_PERIOD/2) clk = ~clk;

    task send_uart_byte;
        input [7:0] b;
        integer i;
        begin
            // Start bit
            rx_pin = 1'b0;
            repeat (BIT_CLKS) @(posedge clk);
            // 8 data bits LSB first
            for (i = 0; i < 8; i = i + 1) begin
                rx_pin = b[i];
                repeat (BIT_CLKS) @(posedge clk);
            end
            // Stop bit
            rx_pin = 1'b1;
            repeat (BIT_CLKS) @(posedge clk);
        end
    endtask

    integer errors;
    reg [7:0] test_bytes [0:3];
    integer idx;

    initial begin
        errors = 0;
        test_bytes[0] = 8'hAA; // Sync byte 0
        test_bytes[1] = 8'h55; // Sync byte 1
        test_bytes[2] = 8'hC5; // Sample MFSC INT8 (-59)
        test_bytes[3] = 8'h48; // Sample MFSC INT8 (+72)

        rst_n  = 1'b0;
        rx_pin = 1'b1;
        repeat (10) @(posedge clk);
        rst_n = 1'b1;
        repeat (10) @(posedge clk);

        for (idx = 0; idx < 4; idx = idx + 1) begin
            fork
                send_uart_byte(test_bytes[idx]);
                begin
                    @(posedge rx_valid);
                    if (rx_data !== test_bytes[idx]) begin
                        $display("FAIL idx=%0d: got 0x%02x, expected 0x%02x", idx, rx_data, test_bytes[idx]);
                        errors = errors + 1;
                    end else begin
                        $display("PASS idx=%0d: received MFSC/sync byte 0x%02x", idx, rx_data);
                    end
                end
            join
        end

        if (errors == 0)
            $display("ALL UART_RX TESTS PASSED!");
        else
            $display("UART_RX FAILED with %0d errors.", errors);
        $finish;
    end
endmodule
