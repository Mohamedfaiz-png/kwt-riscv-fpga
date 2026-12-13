/* ============================================================================
 * File: sw/kwt_inference.c
 * Description:
 *   Bare-Metal RISC-V C Firmware for 5-Class KWT-Tiny-Q on ZedBoard
 *   ("yes", "no", "up", "down", "unknown" | DIM=16, MLP_DIM=32, DEPTH=1).
 *   Uses KWT-OPT custom-1 (0x2B) inline assembly instructions:
 *     KWT.EXP (0), KWT.INV (1), KWT.BMAC4 (2), KWT.GELU (3),
 *     KWT.F2X (4), KWT.X2F (5), KWT.ZBMUL (6), KWT.ACC_RD (7).
 *   Zero OS / zero libc / zero libm dependencies — fits in 64 kB BRAM.
 * ============================================================================ */

#include <stdint.h>
#include "kwt_weights.h"

/* ----------------------------------------------------------------------------
 * ZedBoard SoC MMIO Register Map (matches rtl/zedboard_soc_top.v)
 * ---------------------------------------------------------------------------- */
#define MMIO_UART_TX   (*(volatile uint32_t *)0x10000000U)
#define MMIO_UART_RX   (*(volatile uint32_t *)0x10000004U)
#define MMIO_GPIO      (*(volatile uint32_t *)0x10000008U)
#define MMIO_ZSKIP_CNT (*(volatile uint32_t *)0x1000000CU)

#define W_SCALE_POW2   6
#define IN_SCALE_POW2  5
#define Q8_24_SCALE    16777216.0f
#define INV_SQRT_8     0.35355339f

/* ----------------------------------------------------------------------------
 * KWT-OPT Custom-1 (opcode = 0x2B) Inline Assembly Macros
 * ---------------------------------------------------------------------------- */
static inline int32_t kwt_exp_q(int32_t q_in) {
    int32_t rd;
    __asm__ volatile (".insn r 0x2b, 0, 0, %0, %1, x0" : "=r"(rd) : "r"(q_in));
    return rd;
}

static inline int32_t kwt_inv_q(int32_t q_in) {
    int32_t rd;
    __asm__ volatile (".insn r 0x2b, 1, 0, %0, %1, x0" : "=r"(rd) : "r"(q_in));
    return rd;
}

static inline int32_t kwt_bmac4(uint32_t packed_a, uint32_t packed_w) {
    int32_t rd;
    __asm__ volatile (".insn r 0x2b, 2, 0, %0, %1, %2" : "=r"(rd) : "r"(packed_a), "r"(packed_w));
    return rd;
}

static inline int32_t kwt_gelu_q(int32_t q_in) {
    int32_t rd;
    __asm__ volatile (".insn r 0x2b, 3, 0, %0, %1, x0" : "=r"(rd) : "r"(q_in));
    return rd;
}

static inline int32_t kwt_f2x(float val) {
    union { float f; uint32_t u; } conv;
    int32_t rd;
    conv.f = val;
    __asm__ volatile (".insn r 0x2b, 4, 0, %0, %1, x0" : "=r"(rd) : "r"(conv.u));
    return rd;
}

static inline float kwt_x2f(int32_t q_in) {
    union { float f; uint32_t u; } conv;
    __asm__ volatile (".insn r 0x2b, 5, 0, %0, %1, x0" : "=r"(conv.u) : "r"(q_in));
    return conv.f;
}

static inline int32_t kwt_zbmul(int32_t a, int32_t b) {
    int32_t rd;
    __asm__ volatile (".insn r 0x2b, 6, 0, %0, %1, %2" : "=r"(rd) : "r"(a), "r"(b));
    return rd;
}

static inline int32_t kwt_acc_rd(uint32_t shift_amt) {
    int32_t rd;
    __asm__ volatile (".insn r 0x2b, 7, 0, %0, %1, x0" : "=r"(rd) : "r"(shift_amt));
    return rd;
}

static inline uint32_t read_cycles(void) {
    uint32_t cyc;
    __asm__ volatile ("rdcycle %0" : "=r"(cyc));
    return cyc;
}

/* ----------------------------------------------------------------------------
 * Lightweight Bare-Metal UART & Helper Functions
 * ---------------------------------------------------------------------------- */
static void uart_putc(char c) {
    while (MMIO_UART_TX & 0x1U) {
        /* Wait while tx_busy */
    }
    MMIO_UART_TX = (uint32_t)(uint8_t)c;
}

static void uart_puts(const char *s) {
    while (*s) {
        if (*s == '\n') uart_putc('\r');
        uart_putc(*s++);
    }
}

static void uart_put_u32(uint32_t v) {
    char buf[12];
    int i = 0;
    if (v == 0U) {
        uart_putc('0');
        return;
    }
    while (v > 0U) {
        buf[i++] = (char)('0' + (v % 10U));
        v /= 10U;
    }
    while (i > 0) {
        uart_putc(buf[--i]);
    }
}

static void uart_put_i32(int32_t v) {
    if (v < 0) {
        uart_putc('-');
        uart_put_u32((uint32_t)(-v));
    } else {
        uart_put_u32((uint32_t)v);
    }
}

static int uart_getc_nonblock(uint8_t *out_byte) {
    uint32_t reg = MMIO_UART_RX;
    if (reg & 0x100U) {
        *out_byte = (uint8_t)(reg & 0xFFU);
        return 1;
    }
    return 0;
}

static uint8_t uart_getc_blocking(void) {
    uint8_t b = 0;
    while (!uart_getc_nonblock(&b)) {
        /* Poll until byte arrives */
    }
    return b;
}

static inline int8_t clip_i8(int32_t v) {
    if (v > 127)  return 127;
    if (v < -128) return -128;
    return (int8_t)v;
}

static inline uint32_t pack4_i8(int8_t b0, int8_t b1, int8_t b2, int8_t b3) {
    return ((uint32_t)(uint8_t)b0)        |
           (((uint32_t)(uint8_t)b1) << 8)  |
           (((uint32_t)(uint8_t)b2) << 16) |
           (((uint32_t)(uint8_t)b3) << 24);
}

/* Fast float reciprocal sqrt (Quake-style Newton-Raphson, no libm needed) */
static float fast_inv_sqrt(float x) {
    union { float f; uint32_t i; } u;
    float xhalf = 0.5f * x;
    u.f = x;
    u.i = 0x5f3759dfU - (u.i >> 1);
    u.f = u.f * (1.5f - xhalf * u.f * u.f);
    u.f = u.f * (1.5f - xhalf * u.f * u.f);
    return u.f;
}

/* ----------------------------------------------------------------------------
 * Accelerated Matrix Multiply via KWT.BMAC4 + KWT.ACC_RD
 * C[M x N] = (A[M x K] * B[K x N]) >> shift_pow2  (K must be multiple of 4)
 * ---------------------------------------------------------------------------- */
static void bmac4_matmul_i32(
    const int8_t *A, const int8_t *B, int32_t *C,
    int M, int K, int N, uint32_t shift_pow2
) {
    int i, j, k;
    for (i = 0; i < M; i++) {
        const int8_t *a_row = &A[i * K];
        for (j = 0; j < N; j++) {
            for (k = 0; k < K; k += 4) {
                uint32_t pa = pack4_i8(a_row[k], a_row[k + 1], a_row[k + 2], a_row[k + 3]);
                uint32_t pw = pack4_i8(
                    B[(k + 0) * N + j],
                    B[(k + 1) * N + j],
                    B[(k + 2) * N + j],
                    B[(k + 3) * N + j]
                );
                (void)kwt_bmac4(pa, pw);
            }
            C[i * N + j] = kwt_acc_rd(shift_pow2);
        }
    }
}

/* ----------------------------------------------------------------------------
 * Static Activation Buffers (zero malloc, fits inside 64 kB BRAM)
 * ---------------------------------------------------------------------------- */
static int8_t  g_mfsc[KWT_NUM_FRAMES * KWT_NUM_MELS];       /* 26 x 16 = 416 B */
static int8_t  g_tokens[KWT_SEQLEN * KWT_DIM];              /* 27 x 16 = 432 B */
static int8_t  g_q[KWT_SEQLEN * KWT_DIM_HEAD];              /* 27 x 8  = 216 B */
static int8_t  g_k[KWT_SEQLEN * KWT_DIM_HEAD];              /* 27 x 8  = 216 B */
static int8_t  g_v[KWT_SEQLEN * KWT_DIM_HEAD];              /* 27 x 8  = 216 B */
static int32_t g_scores[KWT_SEQLEN * KWT_SEQLEN];           /* 27 x 27 = 2916 B */
static int8_t  g_attn_pad[KWT_SEQLEN * 28];                 /* 27 x 28 = 756 B (pad for BMAC4) */
static int8_t  g_v_pad[28 * KWT_DIM_HEAD];                  /* 28 x 8  = 224 B */
static int8_t  g_ctx[KWT_SEQLEN * KWT_DIM_HEAD];            /* 27 x 8  = 216 B */
static int32_t g_tmp_i32[KWT_SEQLEN * KWT_MLP_DIM];         /* 27 x 32 = 3456 B */
static int8_t  g_mlp_act[KWT_SEQLEN * KWT_MLP_DIM];         /* 27 x 32 = 864 B */
static float   g_ln1_f[KWT_SEQLEN * KWT_DIM];               /* 27 x 16 = 1728 B */
static int8_t  g_ln1_q[KWT_SEQLEN * KWT_DIM];               /* 27 x 16 = 432 B */

static const char *CLASS_NAMES[KWT_NUM_CLASSES] = {
    "yes", "no", "up", "down", "unknown"
};

/* ----------------------------------------------------------------------------
 * Full 5-Class KWT-Tiny-Q Inference Pipeline
 * ---------------------------------------------------------------------------- */
static int run_kwt_inference(int32_t logits_out[KWT_NUM_CLASSES]) {
    int r, c;

    /* 1. Patch Linear Projection: (26x16) @ (16x16) + b0 + X_cls + X_pos */
    bmac4_matmul_i32(g_mfsc, kwt_W0, g_tmp_i32, KWT_NUM_FRAMES, KWT_NUM_MELS, KWT_DIM, W_SCALE_POW2);

    /* Row 0: [CLS] token + X_pos[0] */
    for (c = 0; c < KWT_DIM; c++) {
        int32_t val = ((int32_t)kwt_X_cls[c] >> 1) + ((int32_t)kwt_X_pos[c] >> 1);
        g_tokens[c] = clip_i8(val);
    }
    /* Rows 1..26: projected MFSC patches + b0 + X_pos */
    for (r = 0; r < KWT_NUM_FRAMES; r++) {
        for (c = 0; c < KWT_DIM; c++) {
            int32_t val = g_tmp_i32[r * KWT_DIM + c]
                        + ((int32_t)kwt_b0[c] >> 1)
                        + ((int32_t)kwt_X_pos[(r + 1) * KWT_DIM + c] >> 1);
            g_tokens[(r + 1) * KWT_DIM + c] = clip_i8(val);
        }
    }

    /* 2. Q, K, V Projections: (27x16) @ (16x8) -> (27x8) */
    bmac4_matmul_i32(g_tokens, kwt_Wq, g_tmp_i32, KWT_SEQLEN, KWT_DIM, KWT_DIM_HEAD, W_SCALE_POW2);
    for (r = 0; r < KWT_SEQLEN * KWT_DIM_HEAD; r++) g_q[r] = clip_i8(g_tmp_i32[r]);

    bmac4_matmul_i32(g_tokens, kwt_Wk, g_tmp_i32, KWT_SEQLEN, KWT_DIM, KWT_DIM_HEAD, W_SCALE_POW2);
    for (r = 0; r < KWT_SEQLEN * KWT_DIM_HEAD; r++) g_k[r] = clip_i8(g_tmp_i32[r]);

    bmac4_matmul_i32(g_tokens, kwt_Wv, g_tmp_i32, KWT_SEQLEN, KWT_DIM, KWT_DIM_HEAD, W_SCALE_POW2);
    for (r = 0; r < KWT_SEQLEN * KWT_DIM_HEAD; r++) g_v[r] = clip_i8(g_tmp_i32[r]);

    /* 3. Attention Scores: Q @ K^T -> (27x27), 8/4 = 2 BMAC4 calls per dot product */
    for (r = 0; r < KWT_SEQLEN; r++) {
        const int8_t *q_row = &g_q[r * KWT_DIM_HEAD];
        uint32_t q0 = pack4_i8(q_row[0], q_row[1], q_row[2], q_row[3]);
        uint32_t q1 = pack4_i8(q_row[4], q_row[5], q_row[6], q_row[7]);
        for (c = 0; c < KWT_SEQLEN; c++) {
            const int8_t *k_row = &g_k[c * KWT_DIM_HEAD];
            uint32_t k0 = pack4_i8(k_row[0], k_row[1], k_row[2], k_row[3]);
            uint32_t k1 = pack4_i8(k_row[4], k_row[5], k_row[6], k_row[7]);
            (void)kwt_bmac4(q0, k0);
            (void)kwt_bmac4(q1, k1);
            g_scores[r * KWT_SEQLEN + c] = kwt_acc_rd(IN_SCALE_POW2);
        }
    }

    /* 4. Row-wise SoftMax using KWT.F2X, KWT.EXP, KWT.INV, KWT.X2F */
    for (r = 0; r < KWT_SEQLEN; r++) {
        float row_f[KWT_SEQLEN];
        float max_v = -1e9f;
        int32_t exp_q[KWT_SEQLEN];
        int32_t exp_sum_q = 0;
        float inv_sum_f;

        for (c = 0; c < KWT_SEQLEN; c++) {
            row_f[c] = ((float)g_scores[r * KWT_SEQLEN + c] / 32.0f) * INV_SQRT_8;
            if (row_f[c] > max_v) max_v = row_f[c];
        }
        for (c = 0; c < KWT_SEQLEN; c++) {
            int32_t z_q = kwt_f2x(max_v - row_f[c]);
            exp_q[c] = kwt_exp_q(z_q);
            exp_sum_q += exp_q[c];
        }
        inv_sum_f = kwt_x2f(kwt_inv_q(exp_sum_q));
        for (c = 0; c < KWT_SEQLEN; c++) {
            float prob = kwt_x2f(exp_q[c]) * inv_sum_f;
            g_attn_pad[r * 28 + c] = clip_i8((int32_t)(prob * 32.0f + 0.5f));
        }
        g_attn_pad[r * 28 + 27] = 0;
    }

    /* Pad V (27->28) for BMAC4 alignment */
    for (r = 0; r < KWT_SEQLEN * KWT_DIM_HEAD; r++) g_v_pad[r] = g_v[r];
    for (c = 0; c < KWT_DIM_HEAD; c++) g_v_pad[27 * KWT_DIM_HEAD + c] = 0;

    /* 5. Context Vectors (attn @ V) & Output Projection (ctx @ Wo) */
    bmac4_matmul_i32(g_attn_pad, g_v_pad, g_tmp_i32, KWT_SEQLEN, 28, KWT_DIM_HEAD, IN_SCALE_POW2);
    for (r = 0; r < KWT_SEQLEN * KWT_DIM_HEAD; r++) g_ctx[r] = clip_i8(g_tmp_i32[r]);

    bmac4_matmul_i32(g_ctx, kwt_Wo, g_tmp_i32, KWT_SEQLEN, KWT_DIM_HEAD, KWT_DIM, W_SCALE_POW2);

    /* 6. Residual + LayerNorm 1 */
    for (r = 0; r < KWT_SEQLEN; r++) {
        float row_v[KWT_DIM];
        float mean = 0.0f, var = 0.0f, inv_std;
        for (c = 0; c < KWT_DIM; c++) {
            float v = (float)(g_tokens[r * KWT_DIM + c] + g_tmp_i32[r * KWT_DIM + c]) / 32.0f;
            row_v[c] = v;
            mean += v;
        }
        mean *= (1.0f / (float)KWT_DIM);
        for (c = 0; c < KWT_DIM; c++) {
            float d = row_v[c] - mean;
            var += d * d;
        }
        inv_std = fast_inv_sqrt(var * (1.0f / (float)KWT_DIM) + 1e-5f);
        for (c = 0; c < KWT_DIM; c++) {
            float g_val = (float)kwt_ln1_g[c] / 64.0f;
            float b_val = (float)kwt_ln1_b[c] / 64.0f;
            float out_f = ((row_v[c] - mean) * inv_std) * g_val + b_val;
            g_ln1_f[r * KWT_DIM + c] = out_f;
            g_ln1_q[r * KWT_DIM + c] = clip_i8((int32_t)(out_f * 32.0f));
        }
    }

    /* 7. MLP: (27x16) @ (16x32) -> KWT.GELU -> (27x32) @ (32x16) */
    bmac4_matmul_i32(g_ln1_q, kwt_W1, g_tmp_i32, KWT_SEQLEN, KWT_DIM, KWT_MLP_DIM, W_SCALE_POW2);
    for (r = 0; r < KWT_SEQLEN; r++) {
        for (c = 0; c < KWT_MLP_DIM; c++) {
            float val_f = (float)(g_tmp_i32[r * KWT_MLP_DIM + c] + ((int32_t)kwt_b1[c] >> 1)) / 32.0f;
            float g_f = kwt_x2f(kwt_gelu_q(kwt_f2x(val_f)));
            g_mlp_act[r * KWT_MLP_DIM + c] = clip_i8((int32_t)(g_f * 32.0f));
        }
    }
    bmac4_matmul_i32(g_mlp_act, kwt_W2, g_tmp_i32, KWT_SEQLEN, KWT_MLP_DIM, KWT_DIM, W_SCALE_POW2);

    /* 8. Residual + LayerNorm 2 (only row 0 [CLS] is needed for classification!) */
    {
        float row_v[KWT_DIM];
        float mean = 0.0f, var = 0.0f, inv_std;
        int8_t cls_q[KWT_DIM];
        for (c = 0; c < KWT_DIM; c++) {
            float v = g_ln1_f[c] + ((float)(g_tmp_i32[c] + ((int32_t)kwt_b2[c] >> 1)) / 32.0f);
            row_v[c] = v;
            mean += v;
        }
        mean *= (1.0f / (float)KWT_DIM);
        for (c = 0; c < KWT_DIM; c++) {
            float d = row_v[c] - mean;
            var += d * d;
        }
        inv_std = fast_inv_sqrt(var * (1.0f / (float)KWT_DIM) + 1e-5f);
        for (c = 0; c < KWT_DIM; c++) {
            float g_val = (float)kwt_ln2_g[c] / 64.0f;
            float b_val = (float)kwt_ln2_b[c] / 64.0f;
            float out_f = ((row_v[c] - mean) * inv_std) * g_val + b_val;
            cls_q[c] = clip_i8((int32_t)(out_f * 32.0f));
        }

        /* 9. Final 5-Class Linear Head (1x16 @ 16x5) */
        bmac4_matmul_i32(cls_q, kwt_W_head, logits_out, 1, KWT_DIM, KWT_NUM_CLASSES, W_SCALE_POW2);
        for (c = 0; c < KWT_NUM_CLASSES; c++) {
            logits_out[c] += ((int32_t)kwt_b_head[c] >> 1);
        }
    }

    /* Argmax across 5 classes */
    {
        int best = 0;
        for (c = 1; c < KWT_NUM_CLASSES; c++) {
            if (logits_out[c] > logits_out[best]) best = c;
        }
        return best;
    }
}

/* ----------------------------------------------------------------------------
 * Main Bare-Metal Event Loop (Button/Switch Mode + Live UART Streaming Mode)
 * ---------------------------------------------------------------------------- */
int main(void) {
    uint8_t prev_btn = 0;
    uint8_t rx_state = 0; /* 0: wait 0xAA, 1: wait 0x55 */

    uart_puts("\n[KWT-OPT] ZedBoard 5-Class Transformer Ready (yes/no/up/down/unknown)\n");
    uart_puts("Press BTNC to run SW[2:0] clip, or stream 416B MFSC via UART RX.\n");

    while (1) {
        uint32_t gpio = MMIO_GPIO;
        uint8_t sw_val = (uint8_t)(gpio & 0x7U);
        uint8_t btn_now = (uint8_t)((gpio >> 3) & 0x1U);
        uint8_t b = 0;
        int trigger = 0;
        int i;

        /* Mode A: Push-button BTNC rising edge -> load preloaded test clip */
        if (btn_now && !prev_btn) {
            uint8_t clip_id = (sw_val < KWT_NUM_CLASSES) ? sw_val : 4U;
            for (i = 0; i < KWT_NUM_FRAMES * KWT_NUM_MELS; i++) {
                g_mfsc[i] = kwt_test_mfsc[clip_id][i];
            }
            trigger = 1;
        }
        prev_btn = btn_now;

        /* Mode B: Live UART RX (0xAA 0x55 + 416-byte MFSC payload) */
        if (!trigger && uart_getc_nonblock(&b)) {
            if (rx_state == 0 && b == 0xAAU) {
                rx_state = 1;
            } else if (rx_state == 1) {
                if (b == 0x55U) {
                    for (i = 0; i < KWT_NUM_FRAMES * KWT_NUM_MELS; i++) {
                        g_mfsc[i] = (int8_t)uart_getc_blocking();
                    }
                    trigger = 1;
                }
                rx_state = 0;
            } else {
                rx_state = 0;
            }
        }

        if (trigger) {
            int32_t logits[KWT_NUM_CLASSES];
            uint32_t cyc0 = read_cycles();
            uint32_t zsk0 = MMIO_ZSKIP_CNT;
            int pred = run_kwt_inference(logits);
            uint32_t cyc_elapsed = read_cycles() - cyc0;
            uint32_t zsk_elapsed = MMIO_ZSKIP_CNT - zsk0;

            /* Update ZedBoard LEDs: LD0=Done, LD[3:1]=Class 0..4, LD4=ZeroSkip */
            MMIO_GPIO = 0x1U | (((uint32_t)pred & 0x7U) << 1) | ((zsk_elapsed > 0U) ? 0x10U : 0U);

            /* Report prediction, logits, cycles, and zero-skips over UART */
            uart_puts("[KWT-OPT] Pred: ");
            uart_puts(CLASS_NAMES[pred]);
            uart_puts(" (Class ");
            uart_put_u32((uint32_t)pred);
            uart_puts(") | Logits=[");
            for (i = 0; i < KWT_NUM_CLASSES; i++) {
                uart_put_i32(logits[i]);
                if (i + 1 < KWT_NUM_CLASSES) uart_puts(", ");
            }
            uart_puts("] | Cycles=");
            uart_put_u32(cyc_elapsed);
            uart_puts(" | ZeroSkips=");
            uart_put_u32(zsk_elapsed);
            uart_puts("\n");
        }
    }
    return 0;
}
