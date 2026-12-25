SECTIONS {
  .bss 0x90000 (NOLOAD) : { *(.bss .bss.* COMMON) }  /* in memory, not in the flash; set before it is read */
  . = 0xfffc0000;
  .text : { *(.text .text.* .rodata .rodata.* .data) }
  . = 0xffffff00;
  .text16 : { *(.text16) }
  . = 0xfffffff0;
  .reset : { *(.reset) }
  .fill 0xfffffffc : { LONG(0x4b4f4f4b) }
  /DISCARD/ : { *(.comment .note* .eh_frame) }
}
