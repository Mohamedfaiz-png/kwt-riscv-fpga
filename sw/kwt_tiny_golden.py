"""
Bit-Accurate 5-Class KWT-Tiny-Q Reference Model with Quantization-Aware Training (QAT)
Architecture:
  INPUT_DIM = [16, 26] (MFSC INT8, scale 2^5)
  DIM       = 16
  DEPTH     = 1
  HEADS     = 1
  DIM_HEAD  = 8
  MLP_DIM   = 32
  SEQLEN    = 27 (1 [CLS] + 26 time patches)
  CLASSES   = 5 ("yes", "no", "up", "down", "unknown")

Exports:
  - sw/kwt_weights.h         (C header with packed INT8 weights + 5 test MFSC clips)
  - tb/mfsc_test_vectors.hex (Verilog testbench hex vectors)
"""

import math
import os
import numpy as np

from mfsc_extractor import (
    CLASSES,
    NUM_FRAMES,
    NUM_MELS,
    extract_mfsc_float,
    generate_synthetic_clip,
    pack_mfsc_words,
    quantize_mfsc_int8,
)
from kwt_lut_gen import (
    Q_ONE,
    float_to_fp32_bits,
    float_to_q8_24,
    hw_exp,
    hw_f2x,
    hw_gelu,
    hw_inv,
    hw_x2f,
    q8_24_to_float,
    s32,
    u32,
)

DIM = 16
DEPTH = 1
HEADS = 1
DIM_HEAD = 8
MLP_DIM = 32
SEQLEN = 27
NUM_CLASSES = 5
W_SCALE_POW2 = 6  # Weight scale 2^6 = 64
IN_SCALE_POW2 = 5  # Input/activation scale 2^5 = 32


def fake_quant_ste(x: np.ndarray, scale_pow2: int) -> np.ndarray:
    """Simulated INT8 quantization with Straight-Through Estimator (STE) for QAT."""
    scale = float(1 << scale_pow2)
    q = np.clip(np.round(x * scale), -128.0, 127.0) / scale
    return x + (q - x) * 0.0 + (q - x)  # Forward uses q; backward gradient passes 1.0


def gelu_float(x: np.ndarray) -> np.ndarray:
    return 0.5 * x * (1.0 + np.vectorize(math.erf)(x / math.sqrt(2.0)))


def softmax_float(x: np.ndarray, axis: int = -1) -> np.ndarray:
    e = np.exp(x - np.max(x, axis=axis, keepdims=True))
    return e / np.sum(e, axis=axis, keepdims=True)


def layernorm_float(x: np.ndarray, gamma: np.ndarray, beta: np.ndarray, eps: float = 1e-5):
    mean = np.mean(x, axis=-1, keepdims=True)
    var = np.var(x, axis=-1, keepdims=True)
    x_hat = (x - mean) / np.sqrt(var + eps)
    return x_hat * gamma + beta, x_hat, mean, var


class KWTTinyQAT:
    """5-Class KWT-Tiny model (DIM=16, MLP_DIM=32) with QAT in NumPy."""

    def __init__(self, seed: int = 123):
        rng = np.random.default_rng(seed)
        self.params = {
            "W0": rng.normal(0, 0.20, (NUM_MELS, DIM)).astype(np.float32),
            "b0": np.zeros((DIM,), dtype=np.float32),
            "X_cls": rng.normal(0, 0.15, (1, DIM)).astype(np.float32),
            "X_pos": rng.normal(0, 0.10, (SEQLEN, DIM)).astype(np.float32),
            "Wq": rng.normal(0, 0.20, (DIM, DIM_HEAD)).astype(np.float32),
            "Wk": rng.normal(0, 0.20, (DIM, DIM_HEAD)).astype(np.float32),
            "Wv": rng.normal(0, 0.20, (DIM, DIM_HEAD)).astype(np.float32),
            "Wo": rng.normal(0, 0.20, (DIM_HEAD, DIM)).astype(np.float32),
            "ln1_g": np.ones((DIM,), dtype=np.float32),
            "ln1_b": np.zeros((DIM,), dtype=np.float32),
            "W1": rng.normal(0, 0.18, (DIM, MLP_DIM)).astype(np.float32),
            "b1": np.zeros((MLP_DIM,), dtype=np.float32),
            "W2": rng.normal(0, 0.18, (MLP_DIM, DIM)).astype(np.float32),
            "b2": np.zeros((DIM,), dtype=np.float32),
            "ln2_g": np.ones((DIM,), dtype=np.float32),
            "ln2_b": np.zeros((DIM,), dtype=np.float32),
            "W_head": rng.normal(0, 0.25, (DIM, NUM_CLASSES)).astype(np.float32),
            "b_head": np.zeros((NUM_CLASSES,), dtype=np.float32),
        }

    def forward_qat(self, mfsc_f: np.ndarray, qat: bool = True):
        """
        mfsc_f: (16, 26) float32 MFSC.
        Returns logits (5,) and cache for backprop.
        """
        p = {}
        for k, v in self.params.items():
            p[k] = fake_quant_ste(v, W_SCALE_POW2) if qat else v

        patches = mfsc_f.T  # (26, 16)
        if qat:
            patches = fake_quant_ste(patches, IN_SCALE_POW2)

        proj = patches @ p["W0"] + p["b0"]  # (26, 16)
        tokens = np.vstack([p["X_cls"], proj]) + p["X_pos"]  # (27, 16)
        if qat:
            tokens = fake_quant_ste(tokens, IN_SCALE_POW2)

        Q = tokens @ p["Wq"]  # (27, 8)
        K = tokens @ p["Wk"]  # (27, 8)
        V = tokens @ p["Wv"]  # (27, 8)

        scores = (Q @ K.T) / math.sqrt(DIM_HEAD)  # (27, 27)
        attn = softmax_float(scores, axis=-1)
        ctx = attn @ V  # (27, 8)
        sa_out = ctx @ p["Wo"]  # (27, 16)

        res1 = tokens + sa_out
        ln1_out, xhat1, mean1, var1 = layernorm_float(res1, p["ln1_g"], p["ln1_b"])

        mlp_h = ln1_out @ p["W1"] + p["b1"]  # (27, 32)
        mlp_act = gelu_float(mlp_h)
        mlp_out = mlp_act @ p["W2"] + p["b2"]  # (27, 16)

        res2 = ln1_out + mlp_out
        ln2_out, _, _, _ = layernorm_float(res2, p["ln2_g"], p["ln2_b"])

        cls_vec = ln2_out[0]  # (16,)
        logits = cls_vec @ p["W_head"] + p["b_head"]  # (5,)
        cache = {
            "patches": patches,
            "tokens": tokens,
            "Q": Q,
            "K": K,
            "V": V,
            "attn": attn,
            "ctx": ctx,
            "ln1_out": ln1_out,
            "mlp_h": mlp_h,
            "mlp_act": mlp_act,
            "ln2_out": ln2_out,
            "cls_vec": cls_vec,
        }
        return logits, cache

    def train_qat(self, dataset: list[tuple[np.ndarray, int]], epochs: int = 80, lr: float = 0.02):
        """Train with QAT and cosine learning-rate decay for clean convergence."""
        for epoch in range(epochs):
            cur_lr = lr * 0.5 * (1.0 + math.cos(math.pi * epoch / epochs))
            total_loss = 0.0
            correct = 0
            for mfsc_f, label in dataset:
                logits, cache = self.forward_qat(mfsc_f, qat=True)
                probs = softmax_float(logits)
                total_loss -= math.log(max(float(probs[label]), 1e-9))
                if int(np.argmax(logits)) == label:
                    correct += 1

                # Cross-entropy gradient w.r.t. logits
                d_logits = probs.copy()
                d_logits[label] -= 1.0

                # Update Classifier Head
                d_Whead = np.outer(cache["cls_vec"], d_logits)
                d_bhead = d_logits
                d_cls = d_logits @ self.params["W_head"].T

                # Propagate through residual stream to MLP, Wo, W0, X_cls
                d_ln2 = np.zeros_like(cache["ln2_out"])
                d_ln2[0] = d_cls

                d_W2 = cache["mlp_act"].T @ d_ln2
                d_b2 = np.sum(d_ln2, axis=0)
                d_mlp_act = d_ln2 @ self.params["W2"].T
                # Approx GELU derivative
                sig = 1.0 / (1.0 + np.exp(-1.702 * cache["mlp_h"]))
                d_gelu = sig * (1.0 + 1.702 * cache["mlp_h"] * (1.0 - sig))
                d_mlp_h = d_mlp_act * d_gelu
                d_W1 = cache["ln1_out"].T @ d_mlp_h
                d_b1 = np.sum(d_mlp_h, axis=0)

                d_ln1 = d_ln2 + (d_mlp_h @ self.params["W1"].T)
                d_Wo = cache["ctx"].T @ d_ln1
                d_ctx = d_ln1 @ self.params["Wo"].T

                d_V = cache["attn"].T @ d_ctx
                d_attn = d_ctx @ cache["V"].T
                # Softmax jacobian row-wise
                d_scores = cache["attn"] * (
                    d_attn - np.sum(d_attn * cache["attn"], axis=-1, keepdims=True)
                )
                d_scores /= math.sqrt(DIM_HEAD)
                d_Q = d_scores @ cache["K"]
                d_K = d_scores.T @ cache["Q"]

                d_tokens = (
                    d_ln1
                    + d_Q @ self.params["Wq"].T
                    + d_K @ self.params["Wk"].T
                    + d_V @ self.params["Wv"].T
                )
                d_Wq = cache["tokens"].T @ d_Q
                d_Wk = cache["tokens"].T @ d_K
                d_Wv = cache["tokens"].T @ d_V
                d_W0 = cache["patches"].T @ d_tokens[1:]
                d_b0 = np.sum(d_tokens[1:], axis=0)
                d_Xcls = d_tokens[0:1]
                d_Xpos = d_tokens

                grads = {
                    "W_head": d_Whead,
                    "b_head": d_bhead,
                    "W2": d_W2,
                    "b2": d_b2,
                    "W1": d_W1,
                    "b1": d_b1,
                    "Wo": d_Wo,
                    "Wq": d_Wq,
                    "Wk": d_Wk,
                    "Wv": d_Wv,
                    "W0": d_W0,
                    "b0": d_b0,
                    "X_cls": d_Xcls,
                    "X_pos": d_Xpos,
                }
                for name, g in grads.items():
                    self.params[name] -= cur_lr * np.clip(g, -1.0, 1.0)

            if (epoch + 1) % 20 == 0 or epoch == epochs - 1:
                acc = 100.0 * correct / len(dataset)
                print(f"  QAT Epoch {epoch+1:2d}/{epochs}: loss={total_loss/len(dataset):.4f}, acc={acc:.1f}%")

    def quantize_params(self) -> dict[str, np.ndarray]:
        """Quantize all weights to INT8 (scale 2^6 = 64)."""
        q_params = {}
        for k, v in self.params.items():
            q_params[k] = np.clip(np.round(v * (1 << W_SCALE_POW2)), -128, 127).astype(np.int8)
        return q_params


def hw_bmac4_matmul(A_int8: np.ndarray, B_int8: np.ndarray, shift_pow2: int, stats: dict) -> np.ndarray:
    """
    Bit-accurate hardware-emulated matrix multiply (A @ B) using 4-lane KWT.BMAC4
    (Zero-Detected Compressed Booth) and KWT.ACC_RD right-shift.
    Counts zero-skipped lanes and zero-skipped adds.
    """
    M, K = A_int8.shape
    K2, N = B_int8.shape
    assert K == K2 and K % 4 == 0
    out = np.zeros((M, N), dtype=np.int32)
    for i in range(M):
        for j in range(N):
            acc = 0
            for k in range(0, K, 4):
                lane_sum = 0
                for lane in range(4):
                    a = int(A_int8[i, k + lane])
                    b = int(B_int8[k + lane, j])
                    stats["total_muls"] += 1
                    if a == 0 or b == 0:
                        stats["zero_skipped_muls"] += 1
                    else:
                        lane_sum += a * b
                stats["total_adds"] += 1
                if lane_sum == 0:
                    stats["zero_skipped_adds"] += 1
                else:
                    acc += lane_sum
            out[i, j] = acc >> shift_pow2
    return out


def hw_infer_kwt_tiny_q(mfsc_int8: np.ndarray, q_params: dict[str, np.ndarray]):
    """
    Run full bit-accurate KWT-Tiny-Q inference mimicking the RISC-V + KWT-OPT hardware.
    Returns (pred_class, logits_int32, stats).
    """
    stats = {"total_muls": 0, "zero_skipped_muls": 0, "total_adds": 0, "zero_skipped_adds": 0}

    # 1. Patch Linear Projection: (26, 16) @ (16, 16) -> shift by W_SCALE_POW2 (6)
    # Biases & X_cls/X_pos are quantized at 2^6, so >> 1 aligns them to activation scale 2^5
    patches = mfsc_int8.T  # (26, 16)
    proj = hw_bmac4_matmul(patches, q_params["W0"], W_SCALE_POW2, stats) + (q_params["b0"].astype(np.int32) >> 1)
    tokens = np.vstack([q_params["X_cls"].astype(np.int32) >> 1, proj]) + (q_params["X_pos"].astype(np.int32) >> 1)
    tokens_q = np.clip(tokens, -128, 127).astype(np.int8)

    # 2. Q, K, V Projections
    Q = np.clip(hw_bmac4_matmul(tokens_q, q_params["Wq"], W_SCALE_POW2, stats), -128, 127).astype(np.int8)
    K = np.clip(hw_bmac4_matmul(tokens_q, q_params["Wk"], W_SCALE_POW2, stats), -128, 127).astype(np.int8)
    V = np.clip(hw_bmac4_matmul(tokens_q, q_params["Wv"], W_SCALE_POW2, stats), -128, 127).astype(np.int8)

    # 3. Scaled Dot-Product Attention: Q @ K^T -> SoftMax via Q8.24 LUTs -> @ V
    scores_i32 = hw_bmac4_matmul(Q, K.T, IN_SCALE_POW2, stats)  # (27, 27)
    inv_sqrt_d = 1.0 / math.sqrt(DIM_HEAD)
    attn_q = np.zeros((SEQLEN, SEQLEN), dtype=np.int8)
    for r in range(SEQLEN):
        row_f = scores_i32[r].astype(np.float32) / float(1 << IN_SCALE_POW2) * inv_sqrt_d
        max_v = float(np.max(row_f))
        exps = np.zeros((SEQLEN,), dtype=np.float32)
        exp_sum_q = 0
        for c in range(SEQLEN):
            z_q = hw_f2x(float_to_fp32_bits(max_v - float(row_f[c])))
            e_q = hw_exp(z_q)
            exp_sum_q += s32(e_q)
            exps[c] = q8_24_to_float(e_q)
        inv_sum = q8_24_to_float(hw_inv(u32(exp_sum_q)))
        probs = exps * inv_sum
        attn_q[r] = np.clip(np.round(probs * (1 << IN_SCALE_POW2)), -128, 127).astype(np.int8)

    # Pad SEQLEN=27 -> 28 for BMAC4 alignment in software emulation
    attn_pad = np.pad(attn_q, ((0, 0), (0, 1)))
    V_pad = np.pad(V, ((0, 1), (0, 0)))
    ctx = np.clip(hw_bmac4_matmul(attn_pad, V_pad, IN_SCALE_POW2, stats), -128, 127).astype(np.int8)
    sa_out = hw_bmac4_matmul(ctx, q_params["Wo"], W_SCALE_POW2, stats)

    # 4. Residual + LayerNorm 1 (FP32)
    res1 = (tokens_q.astype(np.float32) + sa_out.astype(np.float32)) / float(1 << IN_SCALE_POW2)
    ln1_g = q_params["ln1_g"].astype(np.float32) / float(1 << W_SCALE_POW2)
    ln1_b = q_params["ln1_b"].astype(np.float32) / float(1 << W_SCALE_POW2)
    ln1_f, _, _, _ = layernorm_float(res1, ln1_g, ln1_b)
    ln1_q = np.clip(np.round(ln1_f * (1 << IN_SCALE_POW2)), -128, 127).astype(np.int8)

    # 5. MLP (16 -> 32 -> GELU LUT -> 16)
    mlp_h = hw_bmac4_matmul(ln1_q, q_params["W1"], W_SCALE_POW2, stats) + (q_params["b1"].astype(np.int32) >> 1)
    mlp_act_q = np.zeros_like(mlp_h, dtype=np.int8)
    for r in range(SEQLEN):
        for c in range(MLP_DIM):
            val_f = float(mlp_h[r, c]) / float(1 << IN_SCALE_POW2)
            q_in = hw_f2x(float_to_fp32_bits(val_f))
            g_f = q8_24_to_float(hw_gelu(q_in))
            mlp_act_q[r, c] = np.clip(int(round(g_f * (1 << IN_SCALE_POW2))), -128, 127)

    mlp_out = hw_bmac4_matmul(mlp_act_q, q_params["W2"], W_SCALE_POW2, stats) + (q_params["b2"].astype(np.int32) >> 1)

    # 6. Residual + LayerNorm 2 (FP32)
    res2 = ln1_f + (mlp_out.astype(np.float32) / float(1 << IN_SCALE_POW2))
    ln2_g = q_params["ln2_g"].astype(np.float32) / float(1 << W_SCALE_POW2)
    ln2_b = q_params["ln2_b"].astype(np.float32) / float(1 << W_SCALE_POW2)
    ln2_f, _, _, _ = layernorm_float(res2, ln2_g, ln2_b)
    cls_q = np.clip(np.round(ln2_f[0:1] * (1 << IN_SCALE_POW2)), -128, 127).astype(np.int8)

    # 7. Final 5-Class Linear Head (1x16 @ 16x5)
    logits_i32 = hw_bmac4_matmul(cls_q, q_params["W_head"], W_SCALE_POW2, stats)[0] + (q_params["b_head"].astype(np.int32) >> 1)
    pred = int(np.argmax(logits_i32))
    return pred, logits_i32, stats


def export_c_header(path: str, q_params: dict[str, np.ndarray], test_clips: list[tuple[int, np.ndarray]]) -> None:
    """Export quantized INT8 weights and 5 sample MFSC clips to C header."""
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        f.write("/* Auto-generated by sw/kwt_tiny_golden.py — 5-Class KWT-Tiny-Q (DIM=16, MLP_DIM=32) */\n")
        f.write("#ifndef KWT_WEIGHTS_H\n#define KWT_WEIGHTS_H\n#include <stdint.h>\n\n")
        f.write(f"#define KWT_NUM_MELS {NUM_MELS}\n#define KWT_NUM_FRAMES {NUM_FRAMES}\n")
        f.write(f"#define KWT_DIM {DIM}\n#define KWT_DIM_HEAD {DIM_HEAD}\n")
        f.write(f"#define KWT_MLP_DIM {MLP_DIM}\n#define KWT_SEQLEN {SEQLEN}\n")
        f.write(f"#define KWT_NUM_CLASSES {NUM_CLASSES}\n\n")

        total_bytes = 0
        for name, arr in q_params.items():
            flat = arr.flatten()
            total_bytes += flat.size
            vals = ", ".join(str(int(x)) for x in flat)
            f.write(f"static const int8_t kwt_{name}[{flat.size}] = {{ {vals} }};\n")

        f.write(f"\n/* Total model weights: {total_bytes} bytes */\n")
        f.write(f"static const int8_t kwt_test_mfsc[{len(test_clips)}][{NUM_MELS * NUM_FRAMES}] = {{\n")
        for idx, (lbl, mfsc_q) in enumerate(test_clips):
            flat = mfsc_q.T.flatten()  # (26, 16) patch-major for direct 4-word BMAC4 loading
            vals = ", ".join(str(int(x)) for x in flat)
            comma = "," if idx + 1 < len(test_clips) else ""
            f.write(f"  {{ {vals} }}{comma} /* Class {lbl}: {CLASSES[lbl]} */\n")
        f.write("};\n#endif\n")
    print(f"Exported C header ({total_bytes} weight bytes) -> {path}")


def export_tb_mfsc(path: str, test_clips: list[tuple[int, np.ndarray]]) -> None:
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        for lbl, mfsc_q in test_clips:
            words = pack_mfsc_words(mfsc_q)
            f.write(f"// Class {lbl} ({CLASSES[lbl]})\n")
            for w in words:
                f.write(f"{w:08x}\n")
    print(f"Exported Verilog MFSC test vectors -> {path}")


if __name__ == "__main__":
    print("=== Stage 1: 5-Class KWT-Tiny QAT (DIM=16, MLP_DIM=32) ===")
    # Build synthetic training & test sets across all 5 classes
    train_set = []
    for seed in range(16):
        for c in range(NUM_CLASSES):
            wav = generate_synthetic_clip(c, seed=seed * 7)
            train_set.append((extract_mfsc_float(wav), c))

    model = KWTTinyQAT(seed=42)
    model.train_qat(train_set, epochs=55, lr=0.015)
    q_params = model.quantize_params()

    total_params = sum(v.size for v in q_params.values())
    print(f"\nTotal Quantized Model Parameters: {total_params} bytes ({total_params/1024:.2f} kB)")

    print("\nRunning Bit-Accurate Hardware-Emulated Inference on 5-Class Test Clips:")
    test_clips = []
    correct = 0
    for c in range(NUM_CLASSES):
        wav = generate_synthetic_clip(c, seed=999)
        mfsc_q = quantize_mfsc_int8(extract_mfsc_float(wav))
        pred, logits, stats = hw_infer_kwt_tiny_q(mfsc_q, q_params)
        test_clips.append((c, mfsc_q))
        ok = pred == c
        correct += int(ok)
        z_mul_pct = 100.0 * stats["zero_skipped_muls"] / max(1, stats["total_muls"])
        z_add_pct = 100.0 * stats["zero_skipped_adds"] / max(1, stats["total_adds"])
        print(
            f"  True={CLASSES[c]:7s} | Pred={CLASSES[pred]:7s} | "
            f"Zero-Skip MUL={z_mul_pct:4.1f}% ADD={z_add_pct:4.1f}% | Logits={logits.tolist()}"
        )
    print(f"Hardware-Emulated INT8 Test Accuracy: {correct}/{NUM_CLASSES} ({100.0*correct/NUM_CLASSES:.1f}%)")

    base_dir = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    export_c_header(os.path.join(base_dir, "sw", "kwt_weights.h"), q_params, test_clips)
    export_tb_mfsc(os.path.join(base_dir, "tb", "mfsc_test_vectors.hex"), test_clips)
