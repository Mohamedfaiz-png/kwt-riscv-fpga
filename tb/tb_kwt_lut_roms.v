`timescale 1ns/1ps

module tb_kwt_lut_roms;
    reg  [8:0]  exp_idx;
    reg  [8:0]  inv_idx;
    reg  [4:0]  gelu_idx;
    wire [31:0] exp_val;
    wire [31:0] inv_val;
    wire [31:0] gelu_val;

    kwt_lut_roms #(
        .LUT1_FILE("C:/Sem_5/Analog IC Design/RISC-V_Project_Dec/kwt_tiny_fpga/rtl/lut1_exp.hex"),
        .LUT2_FILE("C:/Sem_5/Analog IC Design/RISC-V_Project_Dec/kwt_tiny_fpga/rtl/lut2_inv.hex"),
        .LUT3_FILE("C:/Sem_5/Analog IC Design/RISC-V_Project_Dec/kwt_tiny_fpga/rtl/lut3_gelu.hex")
    ) dut (
        .exp_idx(exp_idx),
        .inv_idx(inv_idx),
        .gelu_idx(gelu_idx),
        .exp_val(exp_val),
        .inv_val(inv_val),
        .gelu_val(gelu_val)
    );

    integer errors;

    initial begin
        errors = 0;

        // Check key Q8.24 entries against Stage 1 Python values
        exp_idx = 9'd0; inv_idx = 9'd31; gelu_idx = 5'd16;
        #1;
        if (exp_val !== 32'h01000000) begin
            $display("FAIL LUT1[0]: got 0x%08x, exp 0x01000000", exp_val);
            errors = errors + 1;
        end
        if (inv_val !== 32'h01000000) begin
            $display("FAIL LUT2[31]: got 0x%08x, exp 0x01000000", inv_val);
            errors = errors + 1;
        end
        if (gelu_val !== 32'hfff6bdee) begin
            $display("FAIL LUT3[16]: got 0x%08x, exp 0xfff6bdee", gelu_val);
            errors = errors + 1;
        end

        exp_idx = 9'd32; inv_idx = 9'd63; gelu_idx = 5'd31;
        #1;
        if (exp_val !== 32'h005e2d59) begin
            $display("FAIL LUT1[32]: got 0x%08x, exp 0x005e2d59", exp_val);
            errors = errors + 1;
        end
        if (inv_val !== 32'h00800000) begin
            $display("FAIL LUT2[63]: got 0x%08x, exp 0x00800000", inv_val);
            errors = errors + 1;
        end

        // Out-of-bounds guard check
        exp_idx = 9'd320; inv_idx = 9'd400;
        #1;
        if (exp_val !== 32'd0 || inv_val !== 32'd0) begin
            $display("FAIL OOB guard: exp=0x%08x inv=0x%08x", exp_val, inv_val);
            errors = errors + 1;
        end

        if (errors == 0)
            $display("ALL KWT_LUT_ROMS TESTS PASSED!");
        else
            $display("KWT_LUT_ROMS FAILED with %0d errors.", errors);
        $finish;
    end
endmodule
