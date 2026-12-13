/* ============================================================================
 * File: sw/link.ld
 * Description:
 *   Bare-Metal Linker Script for 64 kB Single-Port BRAM (0x00000000..0x0000FFFF).
 *   Reserves 4 kB at top of BRAM for CPU stack.
 * ============================================================================ */
OUTPUT_ARCH( "riscv" )
ENTRY( _start )

MEMORY
{
    BRAM (rwx) : ORIGIN = 0x00000000, LENGTH = 64K
}

SECTIONS
{
    .text :
    {
        *(.text.init)
        *(.text*)
        *(.rodata*)
    } > BRAM

    .data :
    {
        *(.data*)
        *(.sdata*)
    } > BRAM

    .bss :
    {
        . = ALIGN(4);
        __bss_start = .;
        *(.bss*)
        *(.sbss*)
        *(COMMON)
        . = ALIGN(4);
        __bss_end = .;
    } > BRAM

    _stack_top = ORIGIN(BRAM) + LENGTH(BRAM);
}

/* Ensure at least 4 kB remains free for stack */
ASSERT(__bss_end <= (_stack_top - 4096), "Error: Firmware + BSS exceeds 60 kB!");
