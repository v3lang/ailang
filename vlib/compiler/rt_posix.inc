/* =====================================================================
 * V 0.0.1 -- shared POSIX raw-syscall runtime body
 *   The including platform file must define:
 *     SYS_READ, SYS_WRITE, SYS_OPEN, SYS_CLOSE, SYS_EXIT
 *     OPEN_TRUNC_FLAGS, OPEN_APPEND_FLAGS
 *     CHECK_ERR target  -> branch to target on syscall error
 *   Linux uses negative errno in rax; BSD/macOS use the carry flag.
 * ===================================================================== */
.intel_syntax noprefix
.include "v001.inc"

.text
.globl rt_write
rt_write:
    test rsi, rsi
    jz .Lw_done
    mov rax, SYS_WRITE+0
    mov rdx, rsi
    mov rsi, rdi
    mov rdi, 1
    syscall
.Lw_done:
    ret

/* write to fd 2; same ABI as rt_write */
.globl rt_write_err
rt_write_err:
    test rsi, rsi
    jz .Lwe_done
    mov rax, SYS_WRITE+0
    mov rdx, rsi
    mov rsi, rdi
    mov rdi, 2
    syscall
.Lwe_done:
    ret

/* ---------------- write_file: rdi=path rsi=data rdx=append -------- */
.globl rt_write_file
rt_write_file:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 16
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    mov rdi, r13
    call rt_strlen
    mov r15, rax
    mov rax, SYS_OPEN+0
    mov rdi, r12
    mov esi, OPEN_TRUNC_FLAGS+0
    test r14, r14
    jz .Lwf_flags
    mov esi, OPEN_APPEND_FLAGS+0
.Lwf_flags:
    mov edx, 420              /* 0644 */
    syscall
    CHECK_ERR .Lwf_fail
    mov rbx, rax
    mov rax, SYS_WRITE+0
    mov rdi, rbx
    mov rsi, r13
    mov rdx, r15
    syscall
    mov rax, SYS_CLOSE+0
    mov rdi, rbx
    syscall
    mov eax, 1
    add rsp, 16
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.Lwf_fail:
    lea rdi, [rip + msg_open_file]
    call rt_error

/* ---------------- exit: rdi=code ---------------- */
.globl rt_exit
rt_exit:
    mov rax, SYS_EXIT+0
    syscall
    hlt

/* ---------------- read whole file: rdi=path -> rax=ptr, rdx=len --- */
.globl rt_read_file
rt_read_file:
    push rbx
    push r12
    push r13
    push r14
    sub rsp, 8
    mov r14, rdi
    mov rax, SYS_OPEN+0
    mov rdi, r14
    xor rsi, rsi                /* O_RDONLY */
    xor rdx, rdx
    syscall
    CHECK_ERR .Lr_fail
    mov rbx, rax                /* fd */
    mov rdi, 1048577          /* 1 MiB + NUL; 1048576 rounds to exactly 1 MiB */
    call rt_alloc
    mov r12, rax
    mov rax, SYS_READ+0
    mov rdi, rbx
    mov rsi, r12
    mov rdx, 1048576
    syscall
    CHECK_ERR .Lr_fail
    mov r13, rax
    mov byte ptr [r12 + r13], 0
    mov rax, SYS_CLOSE+0
    mov rdi, rbx
    syscall
    mov rax, r12
    mov rdx, r13
    add rsp, 8
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.Lr_fail:
    lea rdi, [rip + msg_no_file]
    call rt_error

.ifndef DARWIN
.section .note.GNU-stack,"",@progbits
.endif
