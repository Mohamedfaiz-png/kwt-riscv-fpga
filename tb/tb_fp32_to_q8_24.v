`timescale 1ns/1ps

module tb_fp32_to_q8_24;
    reg  [31:0] fp32_in;
    wire        skip_zero = ~(|fp32_in[30:0]);
    wire [31:0] q_out;

    fp32_to_q8_24 dut (
        .fp32_in(fp32_in),
        .skip_zero(skip_zero),
        .q_out(q_out)
    );

    integer errors;

    task check_case;
        input [255:0] label;
        input [31:0]  in_f;
        input [31:0]  exp_q;
        begin
            fp32_in = in_f;
            #1;
            if (q_out !== exp_q) begin
                $display("FAIL [%0s]: fp32=0x%08x -> got 0x%08x, exp 0x%08x",
                         label, fp32_in, q_out, exp_q);
                errors = errors + 1;
            end else begin
                $display("PASS [%0s]: q_out=0x%08x", label, q_out);
            end
        end
    endtask

    initial begin
        errors = 0;

        // Exact golden vectors from Stage 1 kwt_golden_vectors.hex (funct3=4)
        check_case("+0.0 zero-skip", 32'h0000_0000, 32'h0000_0000);
        check_case("-0.0 zero-skip", 32'h8000_0000, 32'h0000_0000);
        check_case("+1.0",           32'h3f80_0000, 32'h0100_0000);
        check_case("-1.5",           32'hbfc0_0000, 32'hfe80_0000);
        check_case("+3.25",          32'h4050_0000, 32'h0340_0000);
        check_case("-0.125",         32'hbe00_0000, 32'hffe0_0000);
        check_case("+200.0 sat",     32'h4348_0000, 32'h7fff_ffff);
        check_case("-200.0 sat",     32'hc348_0000, 32'h8000_0001);
        check_case("+Inf sat",       32'h7f80_0000, 32'h7fff_ffff);
        check_case("-Inf sat",       32'hff80_0000, 32'h8000_0000);

        if (errors == 0)
            $display("ALL FP32_TO_Q8_24 TESTS PASSED!");
        else
            $display("FP32_TO_Q8_24 FAILED with %0d errors.", errors);
        $finish;
    end
endmodule
