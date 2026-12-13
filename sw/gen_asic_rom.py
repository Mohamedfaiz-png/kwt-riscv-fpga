import os
import sys

sys.path.insert(0, r"C:\Sem_5\Analog IC Design\RISC-V_Project_Dec\kwt_tiny_fpga\sw")
from kwt_lut_gen import LUT1_EXP, LUT2_INV, LUT3_GELU

out_path = r"C:\Sem_5\Analog IC Design\RISC-V_Project_Dec\kwt_tiny_fpga\rtl\kwt_lut_roms_asic.v"
with open(out_path, "w", encoding="utf-8") as f:
    f.write("// =============================================================================\n")
    f.write("// Module: kwt_lut_roms (ASIC Combinational Case ROM for Cadence Genus)\n")
    f.write("// Description:\n")
    f.write("//   0-Flip-Flop pure combinational ROMs (2.69 kB total) for LUT1, LUT2, LUT3.\n")
    f.write("//   Drop-in replacement for kwt_lut_roms.v in Cadence Genus synthesis.\n")
    f.write("//   100% Pure Verilog-2001.\n")
    f.write("// =============================================================================\n")
    f.write("module kwt_lut_roms #(\n")
    f.write('    parameter LUT1_FILE = "",\n')
    f.write('    parameter LUT2_FILE = "",\n')
    f.write('    parameter LUT3_FILE = ""\n')
    f.write(")(\n")
    f.write("    input  wire [8:0]  exp_idx,\n")
    f.write("    input  wire [8:0]  inv_idx,\n")
    f.write("    input  wire [4:0]  gelu_idx,\n")
    f.write("    output reg  [31:0] exp_val,\n")
    f.write("    output reg  [31:0] inv_val,\n")
    f.write("    output reg  [31:0] gelu_val\n")
    f.write(");\n\n")

    f.write("    always @(*) begin\n        case (exp_idx)\n")
    for i, v in enumerate(LUT1_EXP):
        f.write(f"            9'd{i}: exp_val = 32'h{v:08x};\n")
    f.write("            default: exp_val = 32'd0;\n        endcase\n    end\n\n")

    f.write("    always @(*) begin\n        case (inv_idx)\n")
    for i, v in enumerate(LUT2_INV):
        f.write(f"            9'd{i}: inv_val = 32'h{v:08x};\n")
    f.write("            default: inv_val = 32'd0;\n        endcase\n    end\n\n")

    f.write("    always @(*) begin\n        case (gelu_idx)\n")
    for i, v in enumerate(LUT3_GELU):
        f.write(f"            5'd{i}: gelu_val = 32'h{v:08x};\n")
    f.write("            default: gelu_val = 32'd0;\n        endcase\n    end\n\n")

    f.write("endmodule\n")

print("Generated", out_path)
