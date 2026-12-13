`timescale 1ns/1ps

module tb_zero_skip_alu_addsub;
    reg  [31:0] a;
    reg  [31:0] b;
    reg         is_sub;
    wire [31:0] res;
    wire        skipped;

    zero_skip_alu_addsub dut (
        .a(a),
        .b(b),
        .is_sub(is_sub),
        .res(res),
        .skipped(skipped)
    );

    integer errors;
    integer i;
    reg [31:0] exp_res;
    reg        exp_skip;

    task check;
        input [255:0] label;
        input [31:0]  e_res;
        input         e_skip;
        begin
            #1;
            if (res !== e_res || skipped !== e_skip) begin
                $display("FAIL [%0s]: a=0x%08x b=0x%08x sub=%b -> got res=0x%08x skip=%b, exp res=0x%08x skip=%b",
                         label, a, b, is_sub, res, skipped, e_res, e_skip);
                errors = errors + 1;
            end else begin
                $display("PASS [%0s]: res=0x%08x skip=%b", label, res, skipped);
            end
        end
    endtask

    initial begin
        errors = 0;

        // Directed zero-skipping tests
        a = 32'd100; b = 32'd0; is_sub = 1'b0;
        check("ADD A+0", 32'd100, 1'b1);

        a = 32'd0; b = 32'd250; is_sub = 1'b0;
        check("ADD 0+B", 32'd250, 1'b1);

        a = 32'd0; b = 32'd0; is_sub = 1'b0;
        check("ADD 0+0", 32'd0, 1'b1);

        a = 32'hFFFF_FF9C; b = 32'd0; is_sub = 1'b1; // -100 - 0
        check("SUB A-0", 32'hFFFF_FF9C, 1'b1);

        a = 32'h1234_5678; b = 32'h1234_5678; is_sub = 1'b1;
        check("SUB A-A", 32'd0, 1'b1);

        a = 32'd0; b = 32'd75; is_sub = 1'b1; // 0 - 75 = -75 (must NOT skip!)
        check("SUB 0-B (active)", -32'sd75, 1'b0);

        a = 32'd45; b = 32'd55; is_sub = 1'b0;
        check("ADD 45+55 (active)", 32'd100, 1'b0);

        a = 32'd100; b = 32'd35; is_sub = 1'b1;
        check("SUB 100-35 (active)", 32'd65, 1'b0);

        // 20 randomized tests
        for (i = 0; i < 20; i = i + 1) begin
            a = $random;
            b = $random;
            is_sub = i[0];
            exp_res  = is_sub ? (a - b) : (a + b);
            exp_skip = is_sub ? ((b == 0) || (a == b)) : ((a == 0) || (b == 0));
            #1;
            if (res !== exp_res || skipped !== exp_skip) begin
                $display("FAIL rand %0d", i);
                errors = errors + 1;
            end
        end

        if (errors == 0)
            $display("ALL ZERO_SKIP_ALU_ADDSUB TESTS PASSED!");
        else
            $display("ZERO_SKIP_ALU_ADDSUB FAILED with %0d errors.", errors);
        $finish;
    end
endmodule
