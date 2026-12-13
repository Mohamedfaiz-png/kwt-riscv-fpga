`timescale 1ns/1ps

module tb_q8_24_to_fp32;
    reg  [31:0] q_in;
    wire        skip_zero = ~(|q_in);
    wire [31:0] fp32_out;

    q8_24_to_fp32 dut (
        .q_in(q_in),
        .skip_zero(skip_zero),
        .fp32_out(fp32_out)
    );

    integer errors;

    task check_case;
        input [255:0] label;
        input [31:0]  in_q;
        input [31:0]  exp_f;
        begin
            q_in = in_q;
            #1;
            if (fp32_out !== exp_f) begin
                $display("FAIL [%0s]: q_in=0x%08x -> got 0x%08x, exp 0x%08x",
                         label, q_in, fp32_out, exp_f);
                errors = errors + 1;
            end else begin
                $display("PASS [%0s]: fp32_out=0x%08x", label, fp32_out);
            end
        end
    endtask

    initial begin
        errors = 0;

        // Exact golden vectors from Stage 1 kwt_golden_vectors.hex (funct3=5)
        check_case("0.0 zero-skip",   32'h0000_0000, 32'h0000_0000);
        check_case("+1.0",            32'h0100_0000, 32'h3f80_0000);
        check_case("-1.5",            32'hfe80_0000, 32'hbfc0_0000);
        check_case("+3.25",           32'h0340_0000, 32'h4050_0000);
        check_case("-0.125",          32'hffe0_0000, 32'hbe00_0000);
        check_case("2^-24 (LSB=1)",   32'h0000_0001, 32'h3380_0000);
        check_case("-128.0 (INT_MIN)",32'h8000_0000, 32'hc300_0000);

        if (errors == 0)
            $display("ALL Q8_24_TO_FP32 TESTS PASSED!");
        else
            $display("Q8_24_TO_FP32 FAILED with %0d errors.", errors);
        $finish;
    end
endmodule
