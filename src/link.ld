ENTRY(_start)
SECTIONS {
  . = image_base;
  .text : { KEEP(*(.entry)) *(.text .text.*) }
  .rodata : { *(.rodata .rodata.*) }
  .data : { *(.data .data.*) }
  .bss : { *(.bss .bss.* COMMON) }
  /DISCARD/ : { *(.eh_frame*) *(.note*) *(.comment*) }
}
ASSERT(SIZEOF(.bss) == 0, "boot units have no BSS loader")
ASSERT(_start == image_base, "wrong entry address")
