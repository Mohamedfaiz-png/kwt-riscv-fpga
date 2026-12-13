`timescale 1ns/1ps

module tb_zero_detect_skip;
    reg  [31:0] op_a;
    reg  [31:0] op_b;
    reg         is_bmac4;
    wire        skip_add_b0;
    wire        skip_add_a0;
    wire        skip_sub_eq;
    wire        skip_mul_32;
    wire [3:0]  skip_lane;
    wire        skip_gelu_0;
    wire        skip_exp_0;
    wire        skip_conv_0;

    zero_detect_skip dut (
        .op_a(op_a),
        .op_b(op_b),
        .is_bmac4(is_bmac4),
        .skip_add_b0(skip_add_b0),
        .skip_add_a0(skip_add_a0),
        .skip_sub_eq(skip_sub_eq),
        .skip_mul_32(skip_mul_32),
        .skip_lane(skip_lane),
        .skip_gelu_0(skip_gelu_0),
        .skip_exp_0(skip_exp_0),
        .skip_conv_0(skip_conv_0)
    );

    integer errors;

    task check_case;
        input [255:0] label;
        input exp_b0, exp_a0, exp_eq, exp_m32;
        input [3:0] exp_lanes;
        input exp_g0, exp_e0, exp_c0;
        begin
            #1;
            if (skip_add_b0 !== exp_b0 || skip_add_a0 !== exp_a0 ||
                skip_sub_eq !== exp_eq || skip_mul_32 !== exp_m32 ||
                skip_lane   !== exp_lanes || skip_gelu_0 !== exp_g0 ||
                skip_exp_0  !== exp_e0 || skip_conv_0 !== exp_c0) begin
                $display("FAIL [%0s]: got b0=%b a0=%b eq=%b m32=%b lanes=%b g0=%b e0=%b c0=%b",
                         label, skip_add_b0, skip_add_a0, skip_sub_eq, skip_mul_32,
                         skip_lane, skip_gelu_0, skip_exp_0, skip_conv_0);
                errors = errors + 1;
            end else begin
                $display("PASS [%0s]", label);
            end
        end
    endtask

    initial begin
        errors = 0;

        // Case 1: op_a = 0, op_b = 123
        op_a = 32'd0; op_b = 32'd123; is_bmac4 = 1'b0;
        check_case("A=0, B=123", 0, 1, 0, 1, 4'b0000, 1, 1, 1);

        // Case 2: op_a = 456, op_b = 0
        op_a = 32'd456; op_b = 32'd0; is_bmac4 = 1'b0;
        check_case("A=456, B=0", 1, 0, 0, 1, 4'b0000, 0, 0, 0);

        // Case 3: op_a == op_b (non-zero)
        op_a = 32'h12345678; op_b = 32'h12345678; is_bmac4 = 1'b0;
        check_case("A==B", 0, 0, 1, 0, 4'b0000, 0, 0, 0);

        // Case 4: IEEE-754 negative zero (-0.0 = 0x80000000)
        op_a = 32'h80000000; op_b = 32'h00000001; is_bmac4 = 1'b0;
        check_case("FP32 -0.0", 0, 0, 0, 0, 4'b0000, 0, 0, 1);

        // Case 5: KWT.BMAC4 packed INT8 with zeros in lanes 0 (via B) and 2 (via A)
        op_a = 32'h11_00_33_44; op_b = 32'h55_66_77_00; is_bmac4 = 1'b1;
        check_case("BMAC4 lanes 0,2 zero", 0, 0, 0, 0, 4'b0101, 0, 0, 0);

        // Case 6: KWT.BMAC4 all active
        op_a = 32'h11_22_33_44; op_b = 32'h55_66_77_88; is_bmac4 = 1'b1;
        check_case("BMAC4 all non-zero", 0, 0, 0, 0, 4'b0000, 0, 0, 0);

        if (errors == 0)
            $display("ALL ZERO_DETECT_SKIP TESTS PASSED!");
        else
            $display("ZERO_DETECT_SKIP FAILED with %0d errors.", errors);
        $finish;
    end
endmodule
