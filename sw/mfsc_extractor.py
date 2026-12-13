"""
MFSC (Mel-Frequency Spectral Coefficients) Feature Extractor & INT8 Quantizer
for 5-Class KWT-Tiny ("yes", "no", "up", "down", "unknown").

Produces [16, 26] INT8 MFSC features (416 bytes = 104 packed 32-bit words)
without DCT, preserving local spectral correlations and eliminating DCT hardware.
"""

import math
import os
import struct
import wave
import numpy as np

CLASSES = ("yes", "no", "up", "down", "unknown")
NUM_MELS = 16
NUM_FRAMES = 26
SAMPLE_RATE = 16000
N_FFT = 512
WIN_LEN = 400
MFSC_SCALE_POW2 = 5  # Scale factor 2^5 = 32 (matching KWT-Tiny-Q input scaling)


def hz_to_mel(hz: float) -> float:
    return 2595.0 * math.log10(1.0 + hz / 700.0)


def mel_to_hz(mel: float) -> float:
    return 700.0 * (10.0 ** (mel / 2595.0) - 1.0)


def build_mel_filterbank(
    sr: int = SAMPLE_RATE,
    n_fft: int = N_FFT,
    n_mels: int = NUM_MELS,
    fmin: float = 20.0,
    fmax: float = 8000.0,
) -> np.ndarray:
    """Build (n_mels, n_fft//2 + 1) triangular Mel filterbank matrix."""
    mel_min = hz_to_mel(fmin)
    mel_max = hz_to_mel(fmax)
    mel_points = np.linspace(mel_min, mel_max, n_mels + 2)
    hz_points = np.array([mel_to_hz(m) for m in mel_points])
    bins = np.floor((n_fft + 1) * hz_points / sr).astype(int)

    n_freqs = n_fft // 2 + 1
    fbank = np.zeros((n_mels, n_freqs), dtype=np.float32)
    for m in range(1, n_mels + 1):
        f_left, f_center, f_right = bins[m - 1], bins[m], bins[m + 1]
        if f_center > f_left:
            for k in range(f_left, f_center):
                if 0 <= k < n_freqs:
                    fbank[m - 1, k] = (k - f_left) / (f_center - f_left)
        if f_right > f_center:
            for k in range(f_center, f_right):
                if 0 <= k < n_freqs:
                    fbank[m - 1, k] = (f_right - k) / (f_right - f_center)
    return fbank


_MEL_FBANK = build_mel_filterbank()
_HAMMING = np.hamming(WIN_LEN).astype(np.float32)


def load_wav_mono_16k(wav_path: str) -> np.ndarray:
    """Load a 16-bit PCM WAV file and pad/trim to 16,000 samples in [-1, 1]."""
    with wave.open(wav_path, "rb") as wf:
        n_channels = wf.getnchannels()
        sampwidth = wf.getsampwidth()
        fr = wf.getframerate()
        n_frames = wf.getnframes()
        raw = wf.readframes(n_frames)

    if sampwidth != 2:
        raise ValueError(f"Expected 16-bit PCM WAV, got {sampwidth * 8}-bit")

    samples = np.frombuffer(raw, dtype=np.int16).astype(np.float32) / 32768.0
    if n_channels > 1:
        samples = samples.reshape(-1, n_channels).mean(axis=1)
    if fr != SAMPLE_RATE:
        # Simple linear resample if framerate differs from 16 kHz
        target_len = int(round(len(samples) * SAMPLE_RATE / fr))
        x_old = np.linspace(0.0, 1.0, len(samples), endpoint=False)
        x_new = np.linspace(0.0, 1.0, target_len, endpoint=False)
        samples = np.interp(x_new, x_old, samples).astype(np.float32)

    if len(samples) < SAMPLE_RATE:
        samples = np.pad(samples, (0, SAMPLE_RATE - len(samples)))
    else:
        samples = samples[:SAMPLE_RATE]
    return samples


def extract_mfsc_float(audio: np.ndarray) -> np.ndarray:
    """
    Extract [16, 26] float32 Log-Mel (MFSC) spectrogram (no DCT).
    audio: 1D float32 array of length 16,000.
    """
    if len(audio) < SAMPLE_RATE:
        audio = np.pad(audio, (0, SAMPLE_RATE - len(audio)))
    else:
        audio = audio[:SAMPLE_RATE]

    # Pre-emphasis filter: y[n] = x[n] - 0.97 * x[n-1]
    preemph = np.empty_like(audio)
    preemph[0] = audio[0]
    preemph[1:] = audio[1:] - 0.97 * audio[:-1]

    # 26 frames evenly spaced across 16,000 samples
    hop = (SAMPLE_RATE - WIN_LEN) // (NUM_FRAMES - 1)  # 624 samples (~39 ms)
    mfsc = np.zeros((NUM_MELS, NUM_FRAMES), dtype=np.float32)

    for t in range(NUM_FRAMES):
        start = t * hop
        frame = preemph[start : start + WIN_LEN] * _HAMMING
        spectrum = np.fft.rfft(frame, n=N_FFT)
        power = (np.abs(spectrum) ** 2) / float(N_FFT)
        mel_energy = _MEL_FBANK @ power
        mfsc[:, t] = np.log(np.maximum(mel_energy, 1e-6))

    # Normalize per-clip zero-mean/unit-ish range for stable INT8 quantization
    mfsc = (mfsc - np.mean(mfsc)) / (np.std(mfsc) + 1e-5)
    return mfsc


def quantize_mfsc_int8(mfsc_float: np.ndarray, scale_pow2: int = MFSC_SCALE_POW2) -> np.ndarray:
    """Quantize [16, 26] float MFSC to signed INT8 using power-of-2 scaling."""
    scaled = np.round(mfsc_float * (1 << scale_pow2))
    return np.clip(scaled, -128, 127).astype(np.int8)


def pack_mfsc_words(mfsc_int8: np.ndarray) -> list[int]:
    """
    Pack [16, 26] INT8 MFSC column-by-column into 104 32-bit unsigned words.
    Each time patch t (16 bytes) -> 4 words: {bin3, bin2, bin1, bin0} little-endian.
    """
    assert mfsc_int8.shape == (NUM_MELS, NUM_FRAMES)
    words = []
    for t in range(NUM_FRAMES):
        col = mfsc_int8[:, t].astype(np.uint8)
        for k in range(0, NUM_MELS, 4):
            w = (
                int(col[k])
                | (int(col[k + 1]) << 8)
                | (int(col[k + 2]) << 16)
                | (int(col[k + 3]) << 24)
            )
            words.append(w & 0xFFFFFFFF)
    return words


def generate_synthetic_clip(class_idx: int, seed: int = 0) -> np.ndarray:
    """
    Generate deterministic 1s 16 kHz speech-like test waveforms for the 5 classes
    (0: yes, 1: no, 2: up, 3: down, 4: unknown) for offline testing & simulation.
    Each class has distinct formant frequencies, temporal envelope, and onset timing.
    """
    rng = np.random.default_rng(seed + class_idx * 101)
    t = np.linspace(0.0, 1.0, SAMPLE_RATE, endpoint=False, dtype=np.float32)

    # Class-specific acoustic signatures (formants + temporal envelope)
    if class_idx == 0:  # "yes": rising-falling mid/high energy (y-e-s sibilant tail)
        env = np.exp(-((t - 0.42) ** 2) / 0.015)
        sig = 0.5 * np.sin(2 * np.pi * 420 * t) + 0.4 * np.sin(2 * np.pi * 2100 * t)
        sibilant = np.exp(-((t - 0.58) ** 2) / 0.008) * rng.normal(0, 0.35, SAMPLE_RATE)
        audio = env * sig + sibilant
    elif class_idx == 1:  # "no": strong low-mid nasal/vowel formant
        env = np.exp(-((t - 0.48) ** 2) / 0.020)
        sig = 0.7 * np.sin(2 * np.pi * 280 * t) + 0.5 * np.sin(2 * np.pi * 850 * t)
        audio = env * sig
    elif class_idx == 2:  # "up": short sharp burst + plosive
        env = np.exp(-((t - 0.35) ** 2) / 0.007)
        sig = 0.6 * np.sin(2 * np.pi * 620 * t) + 0.4 * np.sin(2 * np.pi * 1350 * t)
        burst = np.exp(-((t - 0.46) ** 2) / 0.002) * rng.normal(0, 0.4, SAMPLE_RATE)
        audio = env * sig + burst
    elif class_idx == 3:  # "down": voiced onset + falling glide
        env = np.exp(-((t - 0.52) ** 2) / 0.025)
        freq_glide = 520.0 - 220.0 * t
        sig = 0.6 * np.sin(2 * np.pi * freq_glide * t) + 0.4 * np.sin(2 * np.pi * 1150 * t)
        audio = env * sig
    else:  # "unknown": broadband / multi-tone background speech
        env = np.exp(-((t - 0.50) ** 2) / 0.040)
        sig = (
            0.35 * np.sin(2 * np.pi * 330 * t)
            + 0.35 * np.sin(2 * np.pi * 1650 * t)
            + 0.30 * np.sin(2 * np.pi * 3100 * t)
        )
        audio = env * sig + rng.normal(0, 0.08, SAMPLE_RATE)

    audio = audio + rng.normal(0, 0.02, SAMPLE_RATE)
    peak = np.max(np.abs(audio)) + 1e-6
    return (audio / peak * 0.85).astype(np.float32)


if __name__ == "__main__":
    print("Testing MFSC [16, 26] Extractor for 5 classes:")
    for idx, name in enumerate(CLASSES):
        wav = generate_synthetic_clip(idx, seed=42)
        mfsc_f = extract_mfsc_float(wav)
        mfsc_q = quantize_mfsc_int8(mfsc_f)
        words = pack_mfsc_words(mfsc_q)
        zero_cnt = int(np.sum(mfsc_q == 0))
        print(
            f"  Class {idx} ({name:7s}): shape={mfsc_q.shape}, "
            f"min={mfsc_q.min():4d}, max={mfsc_q.max():4d}, "
            f"zeros={zero_cnt:3d}/416, packed_words={len(words)}"
        )
