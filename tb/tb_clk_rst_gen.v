`timescale 1ns/1ps

module tb_clk_rst_gen;
    reg  clk_100m;
    reg  rst_in;
    wire clk_50m;
    wire rst_n;

    clk_rst_gen dut (
        .clk_100m(clk_100m),
        .rst_in(rst_in),
        .clk_50m(clk_50m),
        .rst_n(rst_n)
    );

    // 100 MHz clock (10 ns period)
    initial clk_100m = 1'b0;
    always #5 clk_100m = ~clk_100m;

    integer errors;
    time t_rise1, t_rise2, period_50m;

    initial begin
        errors = 0;
        rst_in = 1'b1;
        #25;
        if (rst_n !== 1'b0 || clk_50m !== 1'b0) begin
            $display("FAIL reset assert: rst_n=%b clk_50m=%b", rst_n, clk_50m);
            errors = errors + 1;
        end else begin
            $display("PASS reset assert: rst_n=0, clk_50m=0");
        end

        rst_in = 1'b0;
        // Measure 50 MHz period
        @(posedge clk_50m); t_rise1 = $time;
        @(posedge clk_50m); t_rise2 = $time;
        period_50m = t_rise2 - t_rise1;
        if (period_50m !== 20) begin
            $display("FAIL 50MHz period: got %0t ns, exp 20 ns", period_50m);
            errors = errors + 1;
        end else begin
            $display("PASS 50MHz clock period: %0t ns (50 MHz)", period_50m);
        end

        // Wait for synchronized rst_n release (4 clk_50m cycles)
        wait (rst_n == 1'b1);
        $display("PASS synchronized rst_n released at t=%0t ns", $time);

        if (errors == 0)
            $display("ALL CLK_RST_GEN TESTS PASSED!");
        else
            $display("CLK_RST_GEN FAILED with %0d errors.", errors);
        $finish;
    end
endmodule
