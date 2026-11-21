/* =====================================================================
 * V 0.0.1 (assembly edition) -- macOS x86_64 entry (experimental)
 *   Mach-O entry symbol is `_start`; link with `ld -e _start`.
 *   The kernel supplies argc at [rsp] and argv at rsp+8, as on ELF.
 * ===================================================================== */
.intel_syntax noprefix
.include "v001.inc"

.section __TEXT,__const
f_tokens:    .asciz "--tokens"
f_ast:       .asciz "--ast"

.section __TEXT,__text,regular,pure_instructions
.globl _start
_start:
    mov r12, qword ptr [rsp]        /* argc */
    lea r13, [rsp + 8]              /* argv */
    mov qword ptr [rip + g_argc], r12
    mov qword ptr [rip + g_argv], r13
    call rt_init

    xor r14d, r14d                  /* source path (0 = none) */
    mov r15d, 1                     /* index */
.Larg_loop:
    cmp r15, r12
    jae .Larg_done
    mov rdi, qword ptr [r13 + r15*8]
    lea rsi, [rip + f_tokens]
    call rt_str_eq
    test rax, rax
    jz .Larg_ast
    mov qword ptr [rip + g_dbg_tokens], 1
    jmp .Larg_next
.Larg_ast:
    mov rdi, qword ptr [r13 + r15*8]
    lea rsi, [rip + f_ast]
    call rt_str_eq
    test rax, rax
    jz .Larg_path
    mov qword ptr [rip + g_dbg_ast], 1
    jmp .Larg_next
.Larg_path:
    test r14, r14
    jnz .Larg_next
    mov r14, qword ptr [r13 + r15*8]
.Larg_next:
    inc r15
    jmp .Larg_loop
.Larg_done:
    test r14, r14
    jz .Lusage
    mov rdi, r14
    call run_source
    xor edi, edi
    call rt_exit
.Lusage:
    lea rdi, [rip + msg_usage_unix]
    call rt_error
