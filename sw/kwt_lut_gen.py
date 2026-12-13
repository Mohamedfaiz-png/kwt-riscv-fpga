"""
Q8.24 Hardware Lookup Table (LUT) & Golden Test Vector Generator
for KWT-OPT Custom Instructions (opcode = custom-1 = 7'b0101011).

Generates:
  - ../rtl/lut1_exp.hex   (320 x 32-bit Q8.24: exp(-z) for z in [0, 10))
  - ../rtl/lut2_inv.hex   (320 x 32-bit Q8.24: 1/z for z in (0, 10])
  - ../rtl/lut3_gelu.hex  ( 32 x 32-bit Q8.24: GELU(x) for x in [-1.857, 1.595])
  - ../tb/kwt_golden_vectors.hex (bit-exact vectors for Verilog unit testbench)
"""

import math
import os
import struct

Q_FRAC = 24
Q_ONE = 1 << Q_FRAC  # 0x01000000 = 1.0 in Q8.24
GELU_MIN = -1.857
GELU_MAX = 1.595


def u32(val: int) -> int:
    return val & 0xFFFFFFFF


def s32(val: int) -> int:
    val &= 0xFFFFFFFF
    return val - 0x100000000 if (val & 0x80000000) else val


def float_to_q8_24(x: float) -> int:
    """Convert Python float to 32-bit unsigned representation of signed Q8.24."""
    scaled = int(round(x * Q_ONE))
    if scaled > 0x7FFFFFFF:
        scaled = 0x7FFFFFFF
    elif scaled < -0x80000000:
        scaled = -0x80000000
    return u32(scaled)


def q8_24_to_float(q_u32: int) -> float:
    return s32(q_u32) / float(Q_ONE)


def float_to_fp32_bits(x: float) -> int:
    return struct.unpack("<I", struct.pack("<f", float(x)))[0]


def fp32_bits_to_float(bits: int) -> float:
    return struct.unpack("<f", struct.pack("<I", u32(bits)))[0]


def hw_f2x(fp32_bits: int) -> int:
    """
    Bit-accurate hardware model of KWT.F2X (IEEE-754 FP32 -> Q8.24).
    Matches fp32_to_q8_24.v (with zero fast-path).
    """
    fp32_bits = u32(fp32_bits)
    if (fp32_bits & 0x7FFFFFFF) == 0:
        return 0
    sign = (fp32_bits >> 31) & 1
    exp = (fp32_bits >> 23) & 0xFF
    frac = fp32_bits & 0x7FFFFF
    if exp == 0:
        return 0  # Subnormals flush to 0
    if exp == 0xFF:
        return 0x80000000 if sign else 0x7FFFFFFF
    mant = (1 << 23) | frac  # 24-bit significand (1.frac * 2^23)
    # Value = mant * 2^(exp - 127 - 23); in Q8.24 -> mant * 2^(exp - 127 + 1)
    shift = exp - 126
    if shift >= 0:
        if shift >= 31:
            mag = 0x7FFFFFFF
        else:
            mag = mant << shift
            if mag > 0x7FFFFFFF:
                mag = 0x7FFFFFFF
    else:
        rshift = -shift
        mag = 0 if rshift >= 24 else (mant >> rshift)
    res = -mag if sign else mag
    return u32(res)


def hw_x2f(q_u32: int) -> int:
    """
    Bit-accurate hardware model of KWT.X2F (Q8.24 -> IEEE-754 FP32).
    Matches q8_24_to_fp32.v (with zero fast-path).
    """
    q_s32 = s32(q_u32)
    if q_s32 == 0:
        return 0
    sign = 1 if q_s32 < 0 else 0
    mag = -q_s32 if q_s32 < 0 else q_s32
    if mag > 0xFFFFFFFF:
        mag = 0xFFFFFFFF
    msb = mag.bit_length() - 1  # 0..31
    exp = 127 + (msb - 24)
    if msb >= 23:
        mant = (mag >> (msb - 23)) & 0x7FFFFF
    else:
        mant = (mag << (23 - msb)) & 0x7FFFFF
    return u32((sign << 31) | ((exp & 0xFF) << 23) | mant)


def build_luts() -> tuple[list[int], list[int], list[int]]:
    """Build LUT1 (exp), LUT2 (inv), LUT3 (gelu) as 32-bit Q8.24 lists."""
    # LUT1: 320 entries, z = i / 32.0 in [0, 10)
    lut1_exp = [float_to_q8_24(math.exp(-(i / 32.0))) for i in range(320)]
    # LUT2: 320 entries, z = (i + 1) / 32.0 in (0, 10]
    lut2_inv = [float_to_q8_24(1.0 / ((i + 1) / 32.0)) for i in range(320)]
    # LUT3: 32 entries over [-1.857, 1.595]
    step = (GELU_MAX - GELU_MIN) / 32.0
    lut3_gelu = []
    for i in range(32):
        x = GELU_MIN + (i + 0.5) * step
        g = 0.5 * x * (1.0 + math.erf(x / math.sqrt(2.0)))
        lut3_gelu.append(float_to_q8_24(g))
    return lut1_exp, lut2_inv, lut3_gelu


LUT1_EXP, LUT2_INV, LUT3_GELU = build_luts()
Q_GELU_MIN = float_to_q8_24(GELU_MIN)
Q_GELU_MAX = float_to_q8_24(GELU_MAX)
# Reciprocal scale for mapping [GELU_MIN, GELU_MAX] -> [0..31] in fixed point:
# 32 / (1.595 - (-1.857)) = 32 / 3.452 = 9.269988...
GELU_INV_SPAN_Q8_24 = float_to_q8_24(32.0 / (GELU_MAX - GELU_MIN))


def hw_exp(q_u32: int) -> int:
    """Hardware KWT.EXP on Q8.24 input z >= 0 (Zero-detect fast-paths exp(0)=1.0)."""
    q_s = s32(q_u32)
    if q_s <= 0:
        return Q_ONE
    # idx = floor(z * 32) = q_s >> 19
    idx = q_s >> 19
    if idx >= 320:
        return 0
    return LUT1_EXP[idx]


def hw_inv(q_u32: int) -> int:
    """Hardware KWT.INV on Q8.24 input z > 0."""
    q_s = s32(q_u32)
    if q_s <= 0:
        return 0
    idx = (q_s >> 19) - 1
    if idx < 0:
        idx = 0
    elif idx >= 320:
        idx = 319
    return LUT2_INV[idx]


def hw_gelu(q_u32: int) -> int:
    """Hardware KWT.GELU on Q8.24 input x (Zero-detect fast-paths GELU(0)=0)."""
    q_s = s32(q_u32)
    if q_s == 0:
        return 0
    if q_s > s32(Q_GELU_MAX):
        return u32(q_s)
    if q_s < s32(Q_GELU_MIN):
        return 0
    diff = q_s - s32(Q_GELU_MIN)  # >= 0 in Q8.24
    # idx = floor(diff * (32 / span)) -> (diff * GELU_INV_SPAN_Q8_24) >> 48
    idx = (diff * s32(GELU_INV_SPAN_Q8_24)) >> 48
    if idx < 0:
        idx = 0
    elif idx >= 32:
        idx = 31
    return LUT3_GELU[idx]


def write_hex_file(path: str, words: list[int]) -> None:
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        for w in words:
            f.write(f"{u32(w):08x}\n")


def generate_all(base_dir: str) -> None:
    rtl_dir = os.path.join(base_dir, "rtl")
    tb_dir = os.path.join(base_dir, "tb")
    write_hex_file(os.path.join(rtl_dir, "lut1_exp.hex"), LUT1_EXP)
    write_hex_file(os.path.join(rtl_dir, "lut2_inv.hex"), LUT2_INV)
    write_hex_file(os.path.join(rtl_dir, "lut3_gelu.hex"), LUT3_GELU)

    # Generate unit test vectors: (funct3, rs1_hex, rs2_hex, expected_rd_hex)
    vectors = []
    # 1. KWT.EXP (funct3=0)
    for val in [0.0, 0.5, 1.0, 2.5, 5.0, 9.9]:
        q_in = float_to_q8_24(val)
        vectors.append((0, q_in, 0, hw_exp(q_in)))
    # 2. KWT.INV (funct3=1)
    for val in [0.25, 1.0, 2.0, 4.5, 9.5]:
        q_in = float_to_q8_24(val)
        vectors.append((1, q_in, 0, hw_inv(q_in)))
    # 3. KWT.GELU (funct3=3)
    for val in [0.0, -3.0, -1.5, -0.5, 0.5, 1.2, 2.5]:
        q_in = float_to_q8_24(val)
        vectors.append((3, q_in, 0, hw_gelu(q_in)))
    # 4. KWT.F2X (funct3=4) and KWT.X2F (funct3=5)
    for val in [0.0, 1.0, -1.5, 3.25, -0.125]:
        fb = float_to_fp32_bits(val)
        qx = hw_f2x(fb)
        vectors.append((4, fb, 0, qx))
        vectors.append((5, qx, 0, hw_x2f(qx)))
    # 5. KWT.ZBMUL (funct3=6) including zero-skipping cases
    for a, b in [(0, 12345), (-99, 0), (17, -25), (-128, -128), (1024, 512)]:
        vectors.append((6, u32(a), u32(b), u32(a * b)))

    os.makedirs(tb_dir, exist_ok=True)
    vec_path = os.path.join(tb_dir, "kwt_golden_vectors.hex")
    with open(vec_path, "w", encoding="utf-8") as f:
        for f3, r1, r2, exp_rd in vectors:
            f.write(f"{f3:01x}_{u32(r1):08x}_{u32(r2):08x}_{u32(exp_rd):08x}\n")

    print(f"Generated LUTs in {rtl_dir}:")
    print(f"  lut1_exp.hex  : {len(LUT1_EXP)} words ({len(LUT1_EXP)*4} bytes)")
    print(f"  lut2_inv.hex  : {len(LUT2_INV)} words ({len(LUT2_INV)*4} bytes)")
    print(f"  lut3_gelu.hex : {len(LUT3_GELU)} words ({len(LUT3_GELU)*4} bytes)")
    print(f"  Golden vectors: {len(vectors)} cases -> {vec_path}")


if __name__ == "__main__":
    script_dir = os.path.dirname(os.path.abspath(__file__))
    project_root = os.path.dirname(script_dir)
    generate_all(project_root)
