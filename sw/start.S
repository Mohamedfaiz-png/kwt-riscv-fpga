/* ============================================================================
 * File: sw/start.S
 * Description:
 *   Bare-Metal RISC-V Startup Code for PicoRV32 (64 kB BRAM @ 0x00000000).
 *   Sets stack pointer to top of 64 kB BRAM, clears .bss, and calls main().
 * ============================================================================ */
    .section .text.init
    .global _start
_start:
    /* Initialize stack pointer to 0x00010000 (top of 64 kB BRAM) */
    lui  sp, 0x10

    /* Zero-initialize .bss section */
    la   t0, __bss_start
    la   t1, __bss_end
bss_loop:
    bgeu t0, t1, bss_done
    sw   zero, 0(t0)
    addi t0, t0, 4
    j    bss_loop
bss_done:

    /* Jump to C main() */
    call main

    /* Trap if main() ever returns */
halt:
    ebreak
    j    halt
