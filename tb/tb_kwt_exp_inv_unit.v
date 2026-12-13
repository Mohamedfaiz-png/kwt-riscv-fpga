`timescale 1ns/1ps

module tb_kwt_exp_inv_unit;
    reg  [31:0] q_in;
    reg         is_inv;
    wire        skip_exp_0 = ~(|q_in);
    wire [8:0]  lut1_idx, lut2_idx;
    wire [31:0] lut1_val, lut2_val, lut3_unused;
    wire [31:0] q_out;

    kwt_lut_roms #(
        .LUT1_FILE("C:/Sem_5/Analog IC Design/RISC-V_Project_Dec/kwt_tiny_fpga/rtl/lut1_exp.hex"),
        .LUT2_FILE("C:/Sem_5/Analog IC Design/RISC-V_Project_Dec/kwt_tiny_fpga/rtl/lut2_inv.hex"),
        .LUT3_FILE("C:/Sem_5/Analog IC Design/RISC-V_Project_Dec/kwt_tiny_fpga/rtl/lut3_gelu.hex")
    ) u_roms (
        .exp_idx(lut1_idx),
        .inv_idx(lut2_idx),
        .gelu_idx(5'd0),
        .exp_val(lut1_val),
        .inv_val(lut2_val),
        .gelu_val(lut3_unused)
    );

    kwt_exp_inv_unit dut (
        .q_in(q_in),
        .is_inv(is_inv),
        .skip_exp_0(skip_exp_0),
        .lut1_val(lut1_val),
        .lut2_val(lut2_val),
        .lut1_idx(lut1_idx),
        .lut2_idx(lut2_idx),
        .q_out(q_out)
    );

    integer errors;

    task check_case;
        input [255:0] label;
        input [31:0]  in_q;
        input         in_inv;
        input [31:0]  exp_q;
        begin
            q_in = in_q; is_inv = in_inv;
            #1;
            if (q_out !== exp_q) begin
                $display("FAIL [%0s]: q_in=0x%08x inv=%b -> got 0x%08x, exp 0x%08x",
                         label, q_in, is_inv, q_out, exp_q);
                errors = errors + 1;
            end else begin
                $display("PASS [%0s]: q_out=0x%08x", label, q_out);
            end
        end
    endtask

    initial begin
        errors = 0;

        // KWT.EXP tests (matching Stage 1 Python values)
        check_case("EXP(0.0) zero-skip", 32'h0000_0000, 1'b0, 32'h0100_0000);
        check_case("EXP(-1.0) clamp",    32'hFF00_0000, 1'b0, 32'h0100_0000);
        check_case("EXP(1.0)",           32'h0100_0000, 1'b0, 32'h005e_2d59);
        check_case("EXP(0.5)",           32'h0080_0000, 1'b0, 32'h009b_4598);
        check_case("EXP(12.0) OOB->0",   32'h0C00_0000, 1'b0, 32'h0000_0000);

        // KWT.INV tests
        check_case("INV(0.0) guard",     32'h0000_0000, 1'b1, 32'h0000_0000);
        check_case("INV(1.0)",           32'h0100_0000, 1'b1, 32'h0100_0000);
        check_case("INV(2.0)",           32'h0200_0000, 1'b1, 32'h0080_0000);
        check_case("INV(0.25)",          32'h0040_0000, 1'b1, 32'h0400_0000);

        if (errors == 0)
            $display("ALL KWT_EXP_INV_UNIT TESTS PASSED!");
        else
            $display("KWT_EXP_INV_UNIT FAILED with %0d errors.", errors);
        $finish;
    end
endmodule
