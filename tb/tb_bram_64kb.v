`timescale 1ns/1ps

module tb_bram_64kb;
    reg         clk;
    reg         en;
    reg  [3:0]  wstrb;
    reg  [13:0] addr;
    reg  [31:0] wdata;
    wire [31:0] rdata;

    bram_64kb dut (
        .clk(clk), .en(en), .wstrb(wstrb),
        .addr(addr), .wdata(wdata), .rdata(rdata)
    );

    initial clk = 1'b0;
    always #10 clk = ~clk;

    integer errors;

    initial begin
        errors = 0;
        en = 1'b0; wstrb = 4'b0000; addr = 14'd0; wdata = 32'd0;
        @(posedge clk);

        // 1. Full 32-bit word write (SW) at word 100
        @(negedge clk);
        en = 1'b1; wstrb = 4'b1111; addr = 14'd100; wdata = 32'hAABB_CCDD;
        @(posedge clk);
        @(negedge clk);
        wstrb = 4'b0000;
        @(posedge clk); #1;
        if (rdata !== 32'hAABB_CCDD) begin
            $display("FAIL SW: got 0x%08x, exp 0xAABBCCDD", rdata);
            errors = errors + 1;
        end else begin
            $display("PASS SW: rdata=0x%08x", rdata);
        end

        // 2. Byte write (SB) to byte lane 1 only
        @(negedge clk);
        wstrb = 4'b0010; addr = 14'd100; wdata = 32'h0000_5500;
        @(posedge clk);
        @(negedge clk);
        wstrb = 4'b0000;
        @(posedge clk); #1;
        if (rdata !== 32'hAABB_55DD) begin
            $display("FAIL SB: got 0x%08x, exp 0xAABB55DD", rdata);
            errors = errors + 1;
        end else begin
            $display("PASS SB: rdata=0x%08x", rdata);
        end

        // 3. Top address boundary (word 16383 = 64 kB - 4)
        @(negedge clk);
        wstrb = 4'b1111; addr = 14'd16383; wdata = 32'h1234_5678;
        @(posedge clk);
        @(negedge clk);
        wstrb = 4'b0000;
        @(posedge clk); #1;
        if (rdata !== 32'h1234_5678) begin
            $display("FAIL top addr: got 0x%08x, exp 0x12345678", rdata);
            errors = errors + 1;
        end else begin
            $display("PASS top addr: rdata=0x%08x", rdata);
        end

        if (errors == 0)
            $display("ALL BRAM_64KB TESTS PASSED!");
        else
            $display("BRAM_64KB FAILED with %0d errors.", errors);
        $finish;
    end
endmodule
