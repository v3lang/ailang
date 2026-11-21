.intel_syntax noprefix
.include "v001.inc"
.section .rodata
sv1: .asciz "SIGSEGV rip=0x"
sv2: .asciz " rsp=0x"
sv3: .asciz "\n"
sv4: .asciz " addr=0x"
hexd: .asciz "0123456789abcdef"
.text
.globl setup_segv
setup_segv:
    push rbx
    lea rax, [rip + handler]
    mov qword ptr [rip + act], rax
    mov qword ptr [rip + act + 8], 0x04000004
    lea rax, [rip + restorer]
    mov qword ptr [rip + act + 16], rax
    mov qword ptr [rip + act + 24], 0
    mov rax, 13
    mov edi, 11
    lea rsi, [rip + act]
    xor edx, edx
    mov r10d, 8
    syscall
    pop rbx
    ret

print_hex:                 /* rdi = value */
    push rbx
    push r12
    mov r12, rdi
    lea rdi, [rip + sv1]
    mov esi, 15
    call rt_write
    mov ebx, 60
.loop:
    mov rax, r12
    mov rcx, rbx
    shr rax, cl
    and rax, 15
    lea rdi, [rip + hexd]
    add rdi, rax
    mov esi, 1
    mov r13, rax
    call rt_write
    sub ebx, 4
    jns .loop
    lea rdi, [rip + sv3]
    mov esi, 1
    call rt_write
    pop r12
    pop rbx
    ret

restorer:
    mov rax, 60
    mov edi, 1
    syscall
    hlt

handler:
    push rbx
    push r12
    mov rbx, rdx
    mov r12, rsi
    mov rdi, qword ptr [rbx + 168]
    call print_hex
    lea rdi, [rip + sv4]
    mov esi, 9
    call rt_write
    mov rdi, qword ptr [r12 + 16]
    call print_hex
    mov rax, 13
    mov edi, 11
    xor esi, esi
    xor edx, edx
    mov r10d, 8
    syscall
    mov edi, 1
    call rt_exit

.bss
act: .zero 32
.section .note.GNU-stack,"",@progbits
