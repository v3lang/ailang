/* =====================================================================
 * V 0.0.1 (assembly edition) -- Windows platform runtime
 *   kernel32 only; every call goes through a slot in .winimp that the
 *   PE import table (added by pewrap.py) fills in at load time.
 *   Internal calling convention stays SysV (rdi/rsi/rdx), because every
 *   other module in this project uses it; these wrappers translate.
 * ===================================================================== */
.intel_syntax noprefix
.include "v001.inc"

.section .winimp,"aw"
.globl __imp_GetStdHandle
__imp_GetStdHandle: .quad 0
.globl __imp_WriteFile
__imp_WriteFile:     .quad 0
.globl __imp_ExitProcess
__imp_ExitProcess:   .quad 0
.globl __imp_CreateFileA
__imp_CreateFileA:   .quad 0
.globl __imp_ReadFile
__imp_ReadFile:      .quad 0
.globl __imp_CloseHandle
__imp_CloseHandle:   .quad 0
.globl __imp_SetFilePointerEx
__imp_SetFilePointerEx: .quad 0
.globl __imp_GetCommandLineA
__imp_GetCommandLineA: .quad 0

.section .bss
.globl g_stdout
g_stdout:   .zero 8
.globl g_stderr
g_stderr:   .zero 8
g_written:  .zero 8
g_nread:    .zero 8

.text
/* ---------------- one-time Win32 setup: cache stdout handle -------- */
.globl rt_wininit
rt_wininit:
    push rbp
    mov rbp, rsp
    and rsp, -16
    sub rsp, 0x20
    mov ecx, -11                    /* STD_OUTPUT_HANDLE */
    call qword ptr [rip + __imp_GetStdHandle]
    mov qword ptr [rip + g_stdout], rax
    mov ecx, -12                    /* STD_ERROR_HANDLE */
    call qword ptr [rip + __imp_GetStdHandle]
    mov qword ptr [rip + g_stderr], rax
    mov rsp, rbp
    pop rbp
    ret

/* ---------------- write: rdi=ptr rsi=len -------------------------- */
.globl rt_write
rt_write:
    test rsi, rsi
    jz .Lw_done
    push rbp
    mov rbp, rsp
    and rsp, -16
    sub rsp, 0x30
    mov r8, rsi
    mov rdx, rdi
    mov rcx, qword ptr [rip + g_stdout]
    lea r9, [rip + g_written]
    mov qword ptr [rsp + 0x20], 0
    call qword ptr [rip + __imp_WriteFile]
    mov rsp, rbp
    pop rbp
.Lw_done:
    ret

/* write to stderr; same ABI as rt_write */
.globl rt_write_err
rt_write_err:
    test rsi, rsi
    jz .Lwe_done
    push rbp
    mov rbp, rsp
    and rsp, -16
    sub rsp, 0x30
    mov r8, rsi
    mov rdx, rdi
    mov rcx, qword ptr [rip + g_stderr]
    lea r9, [rip + g_written]
    mov qword ptr [rsp + 0x20], 0
    call qword ptr [rip + __imp_WriteFile]
    mov rsp, rbp
    pop rbp
.Lwe_done:
    ret

/* ---------------- exit: rdi=code ---------------------------------- */
.globl rt_exit
rt_exit:
    push rbp
    mov rbp, rsp
    and rsp, -16
    sub rsp, 0x20
    mov ecx, edi
    call qword ptr [rip + __imp_ExitProcess]

/* ---------------- read whole file: rdi=path -> rax=buf rdx=len ---- */
.globl rt_read_file
rt_read_file:
    push rbp
    mov rbp, rsp
    and rsp, -16
    sub rsp, 0x70
    mov qword ptr [rsp + 0x58], rdi     /* path */

    mov rcx, rdi
    mov rdx, 0x80000000                /* GENERIC_READ */
    xor r8d, r8d                       /* no sharing */
    xor r9d, r9d                       /* no security */
    mov qword ptr [rsp + 0x20], 3      /* OPEN_EXISTING */
    mov qword ptr [rsp + 0x28], 0x80   /* FILE_ATTRIBUTE_NORMAL */
    mov qword ptr [rsp + 0x30], 0
    call qword ptr [rip + __imp_CreateFileA]
    cmp rax, -1
    je .Lr_fail
    mov qword ptr [rsp + 0x50], rax    /* handle */

    mov edi, 1048576
    call rt_alloc
    mov qword ptr [rsp + 0x48], rax    /* buffer */

    mov rcx, qword ptr [rsp + 0x50]
    mov rdx, rax
    mov r8d, 1048576
    lea r9, [rip + g_nread]
    mov qword ptr [rsp + 0x20], 0
    call qword ptr [rip + __imp_ReadFile]
    test eax, eax
    jz .Lr_close_fail

    mov rcx, qword ptr [rsp + 0x50]
    call qword ptr [rip + __imp_CloseHandle]

    mov rdx, qword ptr [rip + g_nread]
    mov rax, qword ptr [rsp + 0x48]
    mov byte ptr [rax + rdx], 0
    mov rsp, rbp
    pop rbp
    ret

.Lr_close_fail:
    mov rcx, qword ptr [rsp + 0x50]
    call qword ptr [rip + __imp_CloseHandle]
.Lr_fail:
    lea rdi, [rip + msg_no_file]
    call rt_error


.globl rt_write_file
rt_write_file:
    push rbp
    mov rbp, rsp
    and rsp, -16
    sub rsp, 0x80
    mov qword ptr [rsp + 0x58], rdi     /* path */
    mov qword ptr [rsp + 0x60], rsi     /* data */
    mov qword ptr [rsp + 0x68], rdx     /* append flag */
    mov rcx, rdi
    mov rdx, 0x40000000                /* GENERIC_WRITE */
    xor r8d, r8d
    xor r9d, r9d
    mov qword ptr [rsp + 0x20], 2      /* CREATE_ALWAYS */
    cmp qword ptr [rsp + 0x68], 0
    je .Lwf_disp
    mov qword ptr [rsp + 0x20], 4      /* OPEN_ALWAYS */
.Lwf_disp:
    mov qword ptr [rsp + 0x28], 0x80
    mov qword ptr [rsp + 0x30], 0
    call qword ptr [rip + __imp_CreateFileA]
    cmp rax, -1
    je .Lwf_fail
    mov qword ptr [rsp + 0x50], rax
    cmp qword ptr [rsp + 0x68], 0
    je .Lwf_after_seek
    mov rcx, rax
    xor edx, edx
    xor r8d, r8d
    mov r9d, 2                         /* FILE_END */
    call qword ptr [rip + __imp_SetFilePointerEx]
.Lwf_after_seek:
    mov rdi, qword ptr [rsp + 0x60]
    call rt_strlen
    mov r8, rax
    mov rcx, qword ptr [rsp + 0x50]
    mov rdx, qword ptr [rsp + 0x60]
    lea r9, [rip + g_nread]
    mov qword ptr [rsp + 0x20], 0
    call qword ptr [rip + __imp_WriteFile]
    mov rcx, qword ptr [rsp + 0x50]
    call qword ptr [rip + __imp_CloseHandle]
    mov eax, 1
    mov rsp, rbp
    pop rbp
    ret
.Lwf_fail:
    lea rdi, [rip + msg_open_file]
    call rt_error

.section .note.GNU-stack,"",@progbits
