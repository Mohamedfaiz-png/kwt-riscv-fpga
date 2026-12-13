`timescale 1ns/1ps

module tb_compressed_booth_mul;
    reg  signed [7:0]  a8, b8;
    reg                iso8;
    wire signed [15:0] p8;

    reg  signed [31:0] a32, b32;
    reg                iso32;
    wire signed [63:0] p32;

    compressed_booth_mul #(.WIDTH(8)) dut8 (
        .a(a8), .b(b8), .isolate_zero(iso8), .prod(p8)
    );

    compressed_booth_mul #(.WIDTH(32)) dut32 (
        .a(a32), .b(b32), .isolate_zero(iso32), .prod(p32)
    );

    integer i, errors;
    reg signed [15:0] exp8;
    reg signed [63:0] exp32;

    task check8;
        input signed [7:0] ta, tb;
        input              tiso;
        begin
            a8 = ta; b8 = tb; iso8 = tiso;
            #1;
            exp8 = tiso ? 16'sd0 : (ta * tb);
            if (p8 !== exp8) begin
                $display("FAIL 8b: %0d * %0d (iso=%b) -> got %0d, exp %0d", ta, tb, tiso, p8, exp8);
                errors = errors + 1;
            end
        end
    endtask

    task check32;
        input signed [31:0] ta, tb;
        input               tiso;
        begin
            a32 = ta; b32 = tb; iso32 = tiso;
            #1;
            exp32 = tiso ? 64'sd0 : (ta * tb);
            if (p32 !== exp32) begin
                $display("FAIL 32b: %0d * %0d (iso=%b) -> got %0d, exp %0d", ta, tb, tiso, p32, exp32);
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        errors = 0;

        // Directed 8-bit corner cases (including INT8_MIN = -128 & zero-skip)
        check8(8'sd0,    8'sd127,  1'b1);
        check8(-8'sd128, 8'sd0,    1'b1);
        check8(-8'sd128, -8'sd128, 1'b0);
        check8(-8'sd128, 8'sd127,  1'b0);
        check8(8'sd127,  8'sd127,  1'b0);
        check8(-8'sd1,   -8'sd1,   1'b0);
        check8(8'sd45,   -8'sd19,  1'b0);

        // 100 random 8-bit signed tests
        for (i = 0; i < 100; i = i + 1) begin
            a8 = $random;
            b8 = $random;
            check8(a8, b8, (a8 == 0) || (b8 == 0));
        end

        // Directed 32-bit corner cases (including INT32_MIN = -2^31 & zero-skip)
        check32(32'sd0,           32'sd12345678,   1'b1);
        check32(-32'sd2147483648, 32'sd0,          1'b1);
        check32(-32'sd2147483648, -32'sd2147483648,1'b0);
        check32(-32'sd2147483648, 32'sd2147483647, 1'b0);
        check32(32'sd2147483647,  32'sd2147483647, 1'b0);
        check32(-32'sd1,          -32'sd1,         1'b0);
        check32(32'sd1024,        -32'sd512,       1'b0);

        // 100 random 32-bit signed tests
        for (i = 0; i < 100; i = i + 1) begin
            a32 = $random;
            b32 = $random;
            check32(a32, b32, (a32 == 0) || (b32 == 0));
        end

        if (errors == 0)
            $display("ALL 214 COMPRESSED_BOOTH_MUL (8b & 32b) TESTS PASSED!");
        else
            $display("COMPRESSED_BOOTH_MUL FAILED with %0d errors.", errors);
        $finish;
    end
endmodule
