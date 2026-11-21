/* =====================================================================
 * V 0.0.1 (assembly edition) -- shared program driver
 *   run_source(path): read file -> lex -> parse -> run fn main()
 * ===================================================================== */
.intel_syntax noprefix
.include "v001.inc"

.section .rodata
msg_nomain:  .asciz "no fn main() found"
name_main:   .asciz "main"

.text
.globl run_source
run_source:
    push rbx
    push r12
    push r13
    push r14
    push r15
    call rt_read_file
    mov qword ptr [rip + g_src], rax
    mov qword ptr [rip + g_src_len], rdx

    call lex_all
    cmp qword ptr [rip + g_dbg_tokens], 0
    je .Lno_dump
    call dump_tokens
.Lno_dump:
    call parse_program
    cmp qword ptr [rip + g_dbg_ast], 0
    je .Lno_ast
    call dump_program_ast
.Lno_ast:

    lea rdi, [rip + name_main]
    mov esi, 4
    call fn_find
    test rax, rax
    jz .Lnomain
    mov r13, rax
    sub rsp, FRAMESZ+0
    mov r14, rsp
    mov qword ptr [r14], 0
    mov qword ptr [r14 + 8], 0
    mov qword ptr [rip + g_cur_frame], r14
    mov qword ptr [rip + g_have_ret], 0
    mov rdi, qword ptr [r13 + 24]
    call exec_block
    xor edi, edi
    call rt_exit

.Lnomain:
    lea rdi, [rip + msg_nomain]
    call rt_error

.section .note.GNU-stack,"",@progbits
