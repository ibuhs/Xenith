// The test program's first instructions: where an x86 begins, 16 bytes below 4 GB, in 16-bit mode.
.code16
.section .text16, "ax"
.globl begin16
begin16:
  cli
  lgdtl %cs:gdt_pointer - 0xffff0000
  movl %cr0, %eax
  orl $1, %eax
  movl %eax, %cr0
  ljmpl $8, $begin32
.align 8
gdt:
  .quad 0
  .quad 0x00cf9b000000ffff
  .quad 0x00cf93000000ffff
gdt_pointer:
  .word 23
  .long gdt
.code32
begin32:
  movw $16, %ax
  movw %ax, %ds
  movw %ax, %es
  movw %ax, %ss
  movl $0x80000, %esp
  // FPU and SSE on.
  movl %cr0, %eax
  andl $~0x0c, %eax
  orl $0x22, %eax
  movl %eax, %cr0
  movl %cr4, %eax
  orl $0x600, %eax
  movl %eax, %cr4
  fninit
  jmp program
.section .reset, "ax"
.code16
  jmp begin16
