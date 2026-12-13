`timescale 1ns/1ps

module tb_kwt_gelu_unit;
    reg  [31:0] q_in;
    wire        skip_gelu_0 = ~(|q_in);
    wire [4:0]  lut3_idx;
    wire [31:0] lut1_unused, lut2_unused, lut3_val;
    wire [31:0] q_out;

    kwt_lut_roms #(
        .LUT1_FILE("C:/Sem_5/Analog IC Design/RISC-V_Project_Dec/kwt_tiny_fpga/rtl/lut1_exp.hex"),
        .LUT2_FILE("C:/Sem_5/Analog IC Design/RISC-V_Project_Dec/kwt_tiny_fpga/rtl/lut2_inv.hex"),
        .LUT3_FILE("C:/Sem_5/Analog IC Design/RISC-V_Project_Dec/kwt_tiny_fpga/rtl/lut3_gelu.hex")
    ) u_roms (
        .exp_idx(9'd0),
        .inv_idx(9'd0),
        .gelu_idx(lut3_idx),
        .exp_val(lut1_unused),
        .inv_val(lut2_unused),
        .gelu_val(lut3_val)
    );

    kwt_gelu_unit dut (
        .q_in(q_in),
        .skip_gelu_0(skip_gelu_0),
        .lut3_val(lut3_val),
        .lut3_idx(lut3_idx),
        .q_out(q_out)
    );

    integer errors;

    task check_case;
        input [255:0] label;
        input [31:0]  in_q;
        input [31:0]  exp_q;
        begin
            q_in = in_q;
            #1;
            if (q_out !== exp_q) begin
                $display("FAIL [%0s]: q_in=0x%08x -> got 0x%08x, exp 0x%08x (idx=%0d)",
                         label, q_in, q_out, exp_q, lut3_idx);
                errors = errors + 1;
            end else begin
                $display("PASS [%0s]: q_out=0x%08x (idx=%0d)", label, q_out, lut3_idx);
            end
        end
    endtask

    initial begin
        errors = 0;

        // Exact golden values from Stage 1 kwt_golden_vectors.hex (funct3=3)
        check_case("GELU(0.0) zero-skip", 32'h0000_0000, 32'h0000_0000);
        check_case("GELU(-3.0) < min",    32'hfd00_0000, 32'h0000_0000);
        check_case("GELU(-1.5)",          32'hfe80_0000, 32'hffe5_ac65);
        check_case("GELU(-0.5)",          32'hff80_0000, 32'hffd8_38f6);
        check_case("GELU(0.5)",           32'h0080_0000, 32'h0050_4048);
        check_case("GELU(1.2)",           32'h0133_3333, 32'h0114_d862);
        check_case("GELU(2.5) > max",     32'h0280_0000, 32'h0280_0000);

        if (errors == 0)
            $display("ALL KWT_GELU_UNIT TESTS PASSED!");
        else
            $display("KWT_GELU_UNIT FAILED with %0d errors.", errors);
        $finish;
    end
endmodule
