/* =====================================================================
 * V 0.0.1 (assembly edition) -- Linux platform runtime
 *   raw syscalls: write / exit / read whole file
 * ===================================================================== */
.intel_syntax noprefix
.include "v001.inc"

.text
.globl rt_write
rt_write:
    test rsi, rsi
    jz .Lw_done
    mov rax, 1
    mov rdx, rsi
    mov rsi, rdi
    mov rdi, 1
    syscall
.Lw_done:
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
    mov rax, 2
    mov rdi, r12
    mov esi, 577              /* O_WRONLY|O_CREAT|O_TRUNC */
    test r14, r14
    jz .Lwf_flags
    mov esi, 1089             /* O_WRONLY|O_CREAT|O_APPEND */
.Lwf_flags:
    mov edx, 420              /* 0644 */
    syscall
    test rax, rax
    js .Lwf_fail
    mov rbx, rax
    mov rax, 1
    mov rdi, rbx
    mov rsi, r13
    mov rdx, r15
    syscall
    mov rax, 3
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
    lea rdi, [rip + msg_no_file]
    call rt_error

/* ---------------- exit: rdi=code ---------------- */

.globl rt_exit
rt_exit:
    mov rax, 60
    syscall
    hlt

/* ---------------- bump allocator: rdi=size -> rax ---------------- */

.globl rt_read_file
rt_read_file:
    push rbx
    push r12
    push r13
    push r14
    sub rsp, 8
    mov r14, rdi
    mov rax, 2                  /* open */
    mov rdi, r14
    xor rsi, rsi                /* O_RDONLY */
    xor rdx, rdx
    syscall
    test rax, rax
    js .Lr_fail
    mov rbx, rax                /* fd */
    mov rdi, 1048576
    call rt_alloc
    mov r12, rax
    mov rax, 0                  /* read */
    mov rdi, rbx
    mov rsi, r12
    mov rdx, 1048576
    syscall
    test rax, rax
    js .Lr_fail
    mov r13, rax
    mov byte ptr [r12 + r13], 0
    mov rax, 3                  /* close */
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

.text
.text
/* ---------------- error with a name: rdi=msg rsi=ptr rdx=len ------- */
