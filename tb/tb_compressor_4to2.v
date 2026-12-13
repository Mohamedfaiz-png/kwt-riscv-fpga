`timescale 1ns/1ps

module tb_compressor_4to2;
    reg  x1, x2, x3, x4, cin;
    wire sum, carry, cout;

    compressor_4to2 dut (
        .x1(x1),
        .x2(x2),
        .x3(x3),
        .x4(x4),
        .cin(cin),
        .sum(sum),
        .carry(carry),
        .cout(cout)
    );

    integer i;
    integer errors;
    integer lhs, rhs;

    initial begin
        errors = 0;
        // Exhaustively test all 2^5 = 32 truth-table combinations
        for (i = 0; i < 32; i = i + 1) begin
            {x1, x2, x3, x4, cin} = i[4:0];
            #1;
            lhs = x1 + x2 + x3 + x4 + cin;
            rhs = sum + 2 * (carry + cout);
            if (lhs !== rhs) begin
                $display("FAIL vec=%b: lhs=%0d rhs=%0d (sum=%b carry=%b cout=%b)",
                         i[4:0], lhs, rhs, sum, carry, cout);
                errors = errors + 1;
            end
        end

        if (errors == 0)
            $display("ALL 32 COMPRESSOR_4TO2 TRUTH-TABLE CASES PASSED!");
        else
            $display("COMPRESSOR_4TO2 FAILED with %0d errors.", errors);
        $finish;
    end
endmodule
