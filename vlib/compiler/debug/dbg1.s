.intel_syntax noprefix
.include "v001.inc"
.section .rodata
d1: .asciz "A\n"
d2: .asciz "B len="
d3: .asciz "\nC\n"
d4: .asciz "D tokens="
d5: .asciz "\n"
.text
.globl _start
_start:
    mov r12, qword ptr [rsp]
    lea r13, [rsp + 8]
    call rt_init
    lea rdi, [rip + d1]
    mov esi, 2
    call rt_write
    mov rdi, qword ptr [r13 + 8]
    call rt_read_file
    mov r15, rax
    mov r14, rdx
    lea rdi, [rip + d2]
    mov esi, 6
    call rt_write
    mov rdi, r14
    call rt_print_int
    lea rdi, [rip + d3]
    mov esi, 3
    call rt_write
    mov qword ptr [rip + g_src], r15
    mov qword ptr [rip + g_src_len], r14
    call lex_all
    lea rdi, [rip + d4]
    mov esi, 9
    call rt_write
    mov rdi, qword ptr [rip + g_tok_count]
    call rt_print_int
    lea rdi, [rip + d5]
    mov esi, 1
    call rt_write
    xor edi, edi
    call rt_exit
