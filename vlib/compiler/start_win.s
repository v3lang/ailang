/* =====================================================================
 * V 0.0.1 (assembly edition) -- Windows entry
 *   GetCommandLineA -> argv[] -> path + --tokens/--ast -> run_source
 * ===================================================================== */
.intel_syntax noprefix
.include "v001.inc"

.section .rodata
msg_usage:  .asciz "usage: v001.exe <file.v> [--tokens] [--ast]"
f_tokens:   .asciz "--tokens"
f_ast:      .asciz "--ast"

.section .bss
win_argp:   .zero 2048
win_arg_buf:.zero 8192

.text
.globl _start
_start:
    and rsp, -16
    sub rsp, 0x20
    call rt_wininit
    call qword ptr [rip + __imp_GetCommandLineA]
    mov rsi, rax
    lea rbx, [rip + win_arg_buf]     /* current string cell */
    lea rbp, [rip + win_argp]        /* pointer array */
    xor r12d, r12d                   /* argc */

.Ltok_skip:
    cmp byte ptr [rsi], ' '
    je .Ltok_skip1
    cmp byte ptr [rsi], 9
    jne .Ltok_start
.Ltok_skip1:
    inc rsi
    jmp .Ltok_skip
.Ltok_start:
    cmp byte ptr [rsi], 0
    je .Ltok_done
    cmp r12d, 255
    jae .Ltok_done
    mov qword ptr [rbp + r12*8], rbx
    inc r12d
    xor r15d, r15d
    cmp byte ptr [rsi], '"'
    jne .Ltok_copy
    mov r15d, 1
    inc rsi
.Ltok_copy:
    mov al, byte ptr [rsi]
    cmp al, 0
    je .Ltok_end
    test r15d, r15d
    jnz .Ltok_qcheck
    cmp al, ' '
    je .Ltok_end
    cmp al, 9
    je .Ltok_end
    jmp .Ltok_store
.Ltok_qcheck:
    cmp al, '"'
    je .Ltok_qend
.Ltok_store:
    mov byte ptr [rbx], al
    inc rbx
    inc rsi
    jmp .Ltok_copy
.Ltok_qend:
    inc rsi
.Ltok_end:
    mov byte ptr [rbx], 0
    inc rbx
    jmp .Ltok_skip

.Ltok_done:
    mov qword ptr [rip + g_argc], r12
    lea rbx, [rip + win_argp]
    mov qword ptr [rip + g_argv], rbx
    cmp r12, 2
    jb .Lusage

    /* path = argv[1] */
    mov r13, qword ptr [rbx + 8]

    /* flags from argv[2..] */
    mov r14d, 2
.Lflag_loop:
    cmp r14, r12
    jae .Lhave_args
    mov rsi, qword ptr [rbx + r14*8]
    lea rdi, [rip + f_tokens]
    xor ecx, ecx
.Lcmp_tok:
    cmp ecx, 8
    jae .Lset_tok
    mov al, byte ptr [rdi + rcx]
    cmp al, byte ptr [rsi + rcx]
    jne .Ltry_ast
    test al, al
    jz .Lset_tok
    inc ecx
    jmp .Lcmp_tok
.Lset_tok:
    mov qword ptr [rip + g_dbg_tokens], 1
    jmp .Lflag_next
.Ltry_ast:
    lea rdi, [rip + f_ast]
    xor ecx, ecx
.Lcmp_ast:
    cmp ecx, 5
    jae .Lset_ast
    mov al, byte ptr [rdi + rcx]
    cmp al, byte ptr [rsi + rcx]
    jne .Lflag_next
    inc ecx
    jmp .Lcmp_ast
.Lset_ast:
    mov qword ptr [rip + g_dbg_ast], 1
.Lflag_next:
    inc r14
    jmp .Lflag_loop

.Lhave_args:
    call rt_init
    mov rdi, r13
    call run_source
    xor edi, edi
    call rt_exit
.Lusage:
    lea rdi, [rip + msg_usage]
    call rt_error

.section .note.GNU-stack,"",@progbits
