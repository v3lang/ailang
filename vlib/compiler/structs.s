/* struct schema helpers: C-like layout, fields are {name,len,offset,type} */
.intel_syntax noprefix
.include "v001.inc"

.text
/* struct_find: rdi=name rsi=len -> rax=entry / 0 */
.globl struct_find
struct_find:
    lea r8, [rip + struct_buf]
    mov r9, qword ptr [rip + g_struct_count]
.Lsf_loop:
    test r9, r9
    jz .Lsf_none
    cmp qword ptr [r8 + 8], rsi
    jne .Lsf_next
    mov r10, qword ptr [r8]
    xor ecx, ecx
.Lsf_cmp:
    cmp rcx, rsi
    jae .Lsf_hit
    mov al, byte ptr [r10 + rcx]
    cmp al, byte ptr [rdi + rcx]
    jne .Lsf_next
    inc rcx
    jmp .Lsf_cmp
.Lsf_hit:
    mov rax, r8
    ret
.Lsf_next:
    add r8, STRUCTSZ+0
    dec r9
    jmp .Lsf_loop
.Lsf_none:
    xor eax, eax
    ret

/* struct_field: rdi=schema id rsi=name rdx=len -> rax=field entry / 0 */
.globl struct_field
struct_field:
    mov rax, rdi
    imul rax, rax, STRUCTSZ+0
    lea r8, [rip + struct_buf]
    add r8, rax
    mov r9, qword ptr [r8 + 32]
    lea r10, [r8 + 40]
.Lsfl_loop:
    test r9, r9
    jz .Lsfl_none
    cmp qword ptr [r10 + 8], rdx
    jne .Lsfl_next
    mov r11, qword ptr [r10]
    xor ecx, ecx
.Lsfl_cmp:
    cmp rcx, rdx
    jae .Lsfl_hit
    mov al, byte ptr [r11 + rcx]
    cmp al, byte ptr [rsi + rcx]
    jne .Lsfl_next
    inc rcx
    jmp .Lsfl_cmp
.Lsfl_hit:
    mov rax, r10
    ret
.Lsfl_next:
    add r10, FIELDSZ+0
    dec r9
    jmp .Lsfl_loop
.Lsfl_none:
    xor eax, eax
    ret

.section .note.GNU-stack,"",@progbits

/* debug: print all schemas */
.section .rodata
s_struct: .ascii "struct "
s_off:    .ascii " off "
s_type:   .ascii " type "
s_sp2:    .ascii " "
s_nl2:    .ascii "\n"
.text
.globl struct_dump_all
struct_dump_all:
    push rbx
    push r12
    push r13
    push r14
    push r15
    xor r12d, r12d
.Lsd_loop:
    cmp r12, qword ptr [rip + g_struct_count]
    jae .Lsd_done
    mov rax, r12
    imul rax, rax, STRUCTSZ+0
    lea rbx, [rip + struct_buf]
    add rbx, rax
    lea rdi, [rip + s_struct]
    mov esi, 7
    call rt_write
    mov rdi, qword ptr [rbx]
    mov rsi, qword ptr [rbx + 8]
    call rt_write
    lea rdi, [rip + s_sp2]
    mov esi, 1
    call rt_write
    mov rdi, qword ptr [rbx + 16]
    call rt_print_int
    lea rdi, [rip + s_sp2]
    mov esi, 1
    call rt_write
    mov rdi, qword ptr [rbx + 32]
    call rt_print_int
    lea rdi, [rip + s_nl2]
    mov esi, 1
    call rt_write
    xor r13d, r13d
    lea r14, [rbx + 40]
.Lsd_f:
    cmp r13, qword ptr [rbx + 32]
    jae .Lsd_next
    mov rdi, qword ptr [r14]
    mov rsi, qword ptr [r14 + 8]
    call rt_write
    lea rdi, [rip + s_off]
    mov esi, 5
    call rt_write
    mov rdi, qword ptr [r14 + 16]
    call rt_print_int
    lea rdi, [rip + s_type]
    mov esi, 6
    call rt_write
    mov rdi, qword ptr [r14 + 24]
    call rt_print_int
    lea rdi, [rip + s_nl2]
    mov esi, 1
    call rt_write
    add r14, FIELDSZ+0
    inc r13
    jmp .Lsd_f
.Lsd_next:
    inc r12
    jmp .Lsd_loop
.Lsd_done:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
