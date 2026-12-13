"""
Host PC Live UART Streamer for ZedBoard KWT-Tiny-Q (5-Class MFSC).

Streams a 416-byte [16, 26] INT8 MFSC spectrogram over UART (115200 baud)
to the ZedBoard FPGA and prints the returned class prediction, logits,
clock cycles, and zero-skip counts.
"""

import argparse
import sys
import time
import numpy as np

from mfsc_extractor import (
    CLASSES,
    extract_mfsc_float,
    generate_synthetic_clip,
    load_wav_mono_16k,
    quantize_mfsc_int8,
)


def prepare_payload(wav_path: str | None, synth_class: int) -> bytes:
    if wav_path:
        audio = load_wav_mono_16k(wav_path)
    else:
        audio = generate_synthetic_clip(synth_class, seed=999)
    mfsc_q = quantize_mfsc_int8(extract_mfsc_float(audio))
    # Patch-major order: 26 time frames x 16 frequency bins = 416 signed bytes
    return mfsc_q.T.astype(np.int8).tobytes()


def main() -> None:
    parser = argparse.ArgumentParser(description="Stream [16,26] INT8 MFSC to ZedBoard via UART")
    parser.add_argument("--port", default="COM3", help="Serial port (e.g. COM3 or /dev/ttyUSB0)")
    parser.add_argument("--baud", type=int, default=115200, help="UART baud rate")
    parser.add_argument("--wav", default=None, help="Path to 16 kHz 16-bit PCM WAV file")
    parser.add_argument("--synth-class", type=int, default=0, choices=range(5), help="Synthetic class 0..4")
    parser.add_argument("--dry-run", action="store_true", help="Verify payload without opening serial port")
    args = parser.parse_args()

    payload = prepare_payload(args.wav, args.synth_class)
    assert len(payload) == 416, f"Expected 416 bytes, got {len(payload)}"
    src_desc = args.wav if args.wav else f"synthetic class {args.synth_class} ({CLASSES[args.synth_class]})"
    print(f"Prepared 416-byte MFSC payload from {src_desc} (first 8 bytes: {list(payload[:8])})")

    if args.dry_run:
        print("Dry-run complete. Ready for ZedBoard UART streaming.")
        return

    try:
        import serial  # type: ignore
    except ImportError:
        print("Error: pyserial is not installed. Run with: uv run --with numpy --with pyserial python pc_uart_streamer.py")
        sys.exit(1)

    with serial.Serial(args.port, args.baud, timeout=2.0) as ser:
        time.sleep(0.1)
        # Sync header 0xAA 0x55 followed by 416-byte MFSC payload
        ser.write(b"\xAA\x55" + payload)
        ser.flush()
        print("Sent 418 bytes to ZedBoard. Waiting for classification result...")
        while True:
            line = ser.readline().decode("ascii", errors="replace").strip()
            if not line:
                break
            print(f"  [ZedBoard] {line}")


if __name__ == "__main__":
    main()
