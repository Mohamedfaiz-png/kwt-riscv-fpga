# RISC-V + KWT-Tiny Speech Recognition SoC (Xilinx ZedBoard FPGA)

A 50 MHz **RV32IM RISC-V (`picorv32`)** and **Keyword Transformer (KWT-Tiny)** 5-class speech recognition SoC (`yes`, `no`, `up`, `down`, `unknown`) implemented in pure **Verilog-2001** on the **Digilent ZedBoard (Xilinx Zynq-7000 `xc7z020clg484-1`)** using **AMD Xilinx Vivado 2025.1**.

## System Architecture

```mermaid
flowchart LR
    CLK["100 MHz Clock & Reset (clk_100m, rst_btn)"] --> CRG["clk_rst_gen (50 MHz clk_50m, rst_n)"]
    CRG --> CPU["picorv32 (RV32IM + Zero-Skip ALU + Booth Mul)"]

    CPU -- "PCPI Custom-1 Bus" --> ACC["kwt_opt_pcpi_accel (BMAC4, EXP/INV, GELU, FP32-Q8.24)"]
    ACC -- "pcpi_rd, zero_skip_cnt" --> CPU

    CPU -- "Memory / MMIO Bus" --> BRAM["bram_64kb (64 KB, 16x RAMB36E1)"]
    CPU -- "0x1000_0000 - 0x1000_0004" --> UART["uart_rx / uart_tx (115,200 baud 8-N-1)"]
    CPU -- "0x1000_0008" --> GPIO["gpio_ctrl (SW[2:0], BTNC, LD[7:0])"]

    UART --> PINS["uart_rx_pin / uart_tx_pin"]
    GPIO --> LEDS["ZedBoard Switches, Button & LEDs"]
```

## Key Features
- **Custom PCPI Transformer Accelerator (`kwt_opt_pcpi_accel.v`):**
  - 4-lane INT8 zero-skipping Compressed Booth MAC (`KWT.BMAC4`)
  - LUT-based SoftMax `EXP`/`INV` (`kwt_exp_inv_unit.v`) and piecewise GELU (`kwt_gelu_unit.v`)
  - IEEE-754 FP32 $\leftrightarrow$ Q8.24 fixed-point converters
- **RV32IM RISC-V Core (`picorv32.v`):** Custom PCPI coprocessor interface, zero-skipping ALU, and compressed Booth multiplier.
- **Memory & Peripherals:** 64 KB Block RAM (`16× RAMB36E1`), `115,200` baud UART RX/TX, and ZedBoard GPIO (switches, button, and status LEDs).
- **Python QAT Pipeline:** Quantization-aware training (`2,453` INT8 weight bytes) and MFSC test vector generation (`sw/kwt_tiny_golden.py`).

## Repository Structure
- `rtl/` — Synthesizable Verilog-2001 RTL (`zedboard_soc_top.v`, `picorv32.v`, `kwt_opt_pcpi_accel.v`, `bram_64kb.v`, UART/GPIO) and `.hex` memory/LUT initialization files.
- `constraints/` — Vivado XDC timing, clock (`50 MHz`), and ZedBoard I/O pin constraints (`zedboard.xdc`).
- `tb/` — Self-checking Verilog testbenches for module-level and full-SoC verification.
- `sw/` — Bare-metal RISC-V C firmware (`kwt_inference.c`), linker script, and Python QAT/MFSC scripts.

## Vivado 2025.1 Synthesis Summary (`xc7z020clg484-1` @ 50 MHz)
- **Block RAM (`RAMB36E1`):** 16
- **DSP Slices (`DSP48E1`):** 4
- **Errors:** 0

## Hardware Verification (ZedBoard)
1. Open the project in **Vivado 2025.1**, add `rtl/`, `constraints/zedboard.xdc`, and `tb/`.
2. Run Behavioral Simulation (`XSim`) or Generate Bitstream and program the ZedBoard via **Vivado Lab Edition**.
3. Select clip index on `SW[2:0]` (`000`–`100`), press `BTNC`, and observe predicted class on `LD[2:0]` (`LD7` heartbeat, `LD4` done) or via UART (`115,200` baud, 8-N-1).
