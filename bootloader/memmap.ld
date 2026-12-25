/****************************************************************************
 *                                                                          *
 *                   4 KB RP2040 Bootloader Linker Script                   *
 *                                                                          *
 *   FLASH: 0x10000000 .. 0x10000FFF (4 KB sector 0)                        *
 *     0x10000000 .. 0x100000FF : .boot2 second-stage QSPI loader             *
 *     0x10000100 .. 0x10000FFF : vectors, code, read-only data, .data load *
 *                                                                          *
 *   RAM:   0x20040100 .. 0x20041FFF (top of RP2040 SRAM)                     *
 *     0x20040100 .. 0x20041FFF : .data, .bss, stack                         *
 *     0x20040000 .. 0x200400FF : untouched, holds the double-tap magic     *
 *                                 words written by the bootloader         *
 *                                                                          *
 ****************************************************************************/

MEMORY
{
  FLASH (rx) : ORIGIN = 0x10000000, LENGTH = 4K
  RAM (rwx)  : ORIGIN = 0x20040100, LENGTH = 0x1F00
}

/* Stack grows down from the top of the bootloader RAM region. */
__stack_end = 0x20042000;

ENTRY(_start_rom);

SECTIONS
{
  .boot2 :
  {
    __boot2_start__ = .;
    KEEP (*(.boot2))
    __boot2_end__ = .;
  } > FLASH

  .vectors :
  {
    KEEP (*(.vectors))
  } > FLASH

  .text :
  {
    *(.text .text.* .gnu.linkonce.t*)
    *(.time_critical .time_critical.*)
    *(.gnu.warning)
  } > FLASH

  .ARM.extab   : { *(.ARM.extab* .gnu.linkonce.armextab.*) } > FLASH
  . = ALIGN(0x4);
  PROVIDE_HIDDEN (__exidx_start = .);
  .ARM.exidx   : { *(.ARM.exidx* .gnu.linkonce.armexidx.*) } > FLASH
  PROVIDE_HIDDEN (__exidx_end = .);

  .init  : { KEEP(*(.init)) } > FLASH
  .fini  : { KEEP(*(.fini)) } > FLASH

  .eh_frame_hdr :
  {
     __eh_frame_hdr = .;
    *(.eh_frame_hdr)
  } > FLASH

  __eh_frame_hdr_start = SIZEOF(.eh_frame_hdr) > 0 ? ADDR(.eh_frame_hdr) : 0;
  __eh_frame_hdr_end = SIZEOF(.eh_frame_hdr) > 0 ? . : 0;

  .eh_frame :
  {
     __eh_frame_start = .;
     KEEP (*(.eh_frame))
     __eh_frame_end = .;
  } > FLASH

  .preinit_array (ALIGN(4)) : {
     PROVIDE_HIDDEN (__preinit_array_start = .);
     KEEP (*(.preinit_array))
     PROVIDE_HIDDEN (__preinit_array_end = .);
  } > FLASH

  .init_array (ALIGN(4)) : {
     PROVIDE_HIDDEN (__init_array_start = .);
     KEEP (*(SORT(.init_array.*)))
     KEEP (*(.init_array))
     PROVIDE_HIDDEN (__init_array_end = .);
  } > FLASH

  .fini_array (ALIGN(4)) : {
     PROVIDE_HIDDEN (__fini_array_start = .);
     KEEP (*(SORT(.fini_array.*)))
     KEEP (*(.fini_array))
     PROVIDE_HIDDEN (__fini_array_end = .);
  } > FLASH

  .rodata :
  {
    *(.lit)
    *(.rodata .rodata.* .gnu.linkonce.r*)
    . = ALIGN(0x4);
    __rom_end = .;
  } > FLASH

  __data_load = __rom_end;
  .data : AT (__data_load)
  {
    __data_start = .;
    *(.data .data.* .gnu.linkonce.d*)
    . = ALIGN(0x4);
    __data_end = .;
  } > RAM
  __data_words = (__data_end - __data_start) >> 2;

  .bss (NOLOAD) :
  {
    . = ALIGN(0x8);
    __bss_start = .;
    *(.bss .bss.*)
    *(COMMON)
    . = ALIGN(0x8);
    __bss_end = .;

    __interrupt_stack_start = .;
    *(.noinit.interrupt_stacks)
    . = ALIGN(0x8);
    __interrupt_stack_end = .;

    __stack_start = .;
    __stack_start_core1 = .;
    __stack_end_core1 = __stack_end;

    _end = .;
    __heap_start = .;
    __heap_end = __stack_start;
  } > RAM

  __bss_words = (__bss_end - __bss_start) >> 2;

  ASSERT (__bss_end <= __stack_end, "bootloader RAM overflow")

  /* DWARF debug sections.  */
  .debug          0 : { *(.debug) }
  .line           0 : { *(.line) }
  .debug_srcinfo  0 : { *(.debug_srcinfo) }
  .debug_sfnames  0 : { *(.debug_sfnames) }
  .debug_aranges  0 : { *(.debug_aranges) }
  .debug_pubnames 0 : { *(.debug_pubnames) }
  .debug_info     0 : { *(.debug_info .gnu.linkonce.wi.*) }
  .debug_abbrev   0 : { *(.debug_abbrev) }
  .debug_line     0 : { *(.debug_line) }
  .debug_frame    0 : { *(.debug_frame) }
  .debug_str      0 : { *(.debug_str) }
  .debug_loc      0 : { *(.debug_loc) }
  .debug_macinfo  0 : { *(.debug_macinfo) }
  .debug_pubtypes 0 : { *(.debug_pubtypes) }
  .debug_ranges   0 : { *(.debug_ranges) }
  .gnu.attributes 0 : { KEEP (*(.gnu.attributes)) }
  /DISCARD/ : { *(.note.GNU-stack) *(.gnu_debuglink) *(.gnu.lto_*) }
}
