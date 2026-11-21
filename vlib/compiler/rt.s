/* =====================================================================
 * V 0.0.1 (assembly edition) -- runtime primitives
 *   - raw Linux syscalls (write / open / read / close / exit)
 *   - bump allocator over a 32 MiB .bss arena
 *   - integer -> string conversion, string concat / compare / length
 * ===================================================================== */
.intel_syntax noprefix
.include "v001.inc"

.section .rodata
err_prefix:     .asciz "v0.0.1: error: "
.equ err_prefix_len, . - err_prefix - 1
nl:             .asciz "\n"
.equ nl_len, . - nl - 1
sp_text:        .asciz " "
.equ sp_len, . - sp_text - 1
true_s:         .asciz "true"
.equ true_len, . - true_s - 1
false_s:        .asciz "false"
.equ false_len, . - false_s - 1
msg_arrbnd:  .asciz "array index out of range"
msg_oom:        .asciz "out of memory"
msg_undef_var:  .asciz "undefined variable"
msg_bad_type:   .asciz "type mismatch"
msg_div0:       .asciz "division by zero"
msg_undef_fn:   .asciz "undefined function"
.globl msg_immut
msg_immut:      .asciz "cannot assign to immutable variable"
msg_argc:       .asciz "wrong number of arguments"
msg_badcond:    .asciz "condition must be bool"
.globl msg_no_file
msg_no_file:    .asciz "cannot open source file"
msg_argidx:     .asciz "argument index out of range"
msg_argc_main:  .asciz "usage: v001 <file.v> [--tokens] [--ast]"
msg_not_fn:     .asciz "not an int"

.text
/* ---------------- init: set up heap + AST arena ---------------- */
.globl rt_init
rt_init:
    lea rax, [rip + heap_buf]
    mov qword ptr [rip + g_heap_cur], rax
    add rax, HEAPSZ+0
    mov qword ptr [rip + g_heap_end], rax

    lea rax, [rip + node_buf]
    mov qword ptr [rip + g_node_cur], rax
    add rax, NODEBYTES+0
    mov qword ptr [rip + g_node_end], rax
    ret

/* ---------------- raw write: rdi=ptr rsi=len ---------------- */
.globl rt_chr
rt_chr:
    push rbx
    mov rbx, rdi
    mov edi, 2
    call rt_alloc
    mov byte ptr [rax], bl
    mov byte ptr [rax + 1], 0
    pop rbx
    ret

.globl rt_arg
rt_arg:
    cmp rdi, qword ptr [rip + g_argc]
    jae .La_bad
    mov rax, qword ptr [rip + g_argv]
    mov rax, qword ptr [rax + rdi*8]
    ret
.La_bad:
    lea rdi, [rip + msg_argidx]
    call rt_error

.globl rt_alloc
rt_alloc:
    add rdi, 15
    and rdi, -16
    mov rax, qword ptr [rip + g_heap_cur]
    lea rdx, [rax + rdi]
    cmp rdx, qword ptr [rip + g_heap_end]
    jae .La_oom
    mov qword ptr [rip + g_heap_cur], rdx
    ret
.La_oom:
    lea rdi, [rip + msg_oom]
    call rt_error


/* ---------------- dynamic array helpers ---------------------------
 * header: +0 len, +8 cap, +16 data
 * element: 16 bytes (tag, payload)
 * ----------------------------------------------------------------- */
.globl rt_arr_new
rt_arr_new:
    push rdi
    mov edi, ARRHDR+0
    call rt_alloc
    mov qword ptr [rax], 0
    mov qword ptr [rax + 8], 0
    mov qword ptr [rax + 16], 0
    pop rdi
    ret

/* rt_arr_push: rdi=arr rsi=tag rdx=data */
.globl rt_arr_push
rt_arr_push:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 16
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, qword ptr [rbx]
    cmp r14, qword ptr [rbx + 8]
    jb .Lap_store
    mov rax, qword ptr [rbx + 8]
    test rax, rax
    jnz .Lap_double
    mov eax, 4
    jmp .Lap_grow
.Lap_double:
    shl rax, 1
.Lap_grow:
    mov qword ptr [rsp], rax          /* new cap */
    mov rdi, rax
    shl rdi, 4
    call rt_alloc
    mov qword ptr [rsp + 8], rax      /* new data */
    mov rsi, qword ptr [rbx + 16]     /* old data */
    mov rdi, rax
    mov rcx, r14
    shl rcx, 1                        /* len * 2 qwords */
    rep movsq
    mov rax, qword ptr [rsp + 8]
    mov qword ptr [rbx + 16], rax
    mov rax, qword ptr [rsp]
    mov qword ptr [rbx + 8], rax
.Lap_store:
    mov rax, qword ptr [rbx + 16]
    mov rcx, r14
    shl rcx, 4
    add rax, rcx
    mov qword ptr [rax], r12
    mov qword ptr [rax + 8], r13
    inc qword ptr [rbx]
    add rsp, 16
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
/* rt_arr_get: rdi=arr rsi=idx -> rax=tag rdx=data */
.globl rt_arr_get
rt_arr_get:
    cmp rsi, qword ptr [rdi]
    jae .Lag_bad
    mov rax, qword ptr [rdi + 16]
    mov rcx, rsi
    shl rcx, 4
    add rax, rcx
    mov rdx, qword ptr [rax + 8]
    mov rax, qword ptr [rax]
    ret
.Lag_bad:
    lea rdi, [rip + msg_arrbnd]
    call rt_error

/* rt_arr_set: rdi=arr rsi=idx rdx=tag rcx=data */
.globl rt_arr_set
rt_arr_set:
    cmp rsi, qword ptr [rdi]
    jae .Las_bad
    mov rax, qword ptr [rdi + 16]
    shl rsi, 4
    add rax, rsi
    mov qword ptr [rax], rdx
    mov qword ptr [rax + 8], rcx
    ret
.Las_bad:
    lea rdi, [rip + msg_arrbnd]
    call rt_error

/* ---------------- strlen: rdi=ptr -> rax ---------------- */
.globl rt_strlen
rt_strlen:
    xor eax, eax
.Ls_loop:
    cmp byte ptr [rdi + rax], 0
    je .Ls_done
    inc rax
    jmp .Ls_loop
.Ls_done:
    ret

/* ---------------- fixed-length compare: rdi=a rsi=b rdx=len -> rax 1/0 -- */
.globl rt_str_eq_len
rt_str_eq_len:
    xor rcx, rcx
.Le_loop:
    cmp rcx, rdx
    jae .Le_yes
    mov al, byte ptr [rdi + rcx]
    cmp al, byte ptr [rsi + rcx]
    jne .Le_no
    inc rcx
    jmp .Le_loop
.Le_yes:
    mov eax, 1
    ret
.Le_no:
    xor eax, eax
    ret

/* ---------------- zero-terminated compare: rdi=a rsi=b -> rax 1/0 ---- */
.globl rt_str_eq
rt_str_eq:
    xor rcx, rcx
.Lc_loop:
    mov al, byte ptr [rdi + rcx]
    cmp al, byte ptr [rsi + rcx]
    jne .Lc_no
    test al, al
    jz .Lc_yes
    inc rcx
    jmp .Lc_loop
.Lc_yes:
    mov eax, 1
    ret
.Lc_no:
    xor eax, eax
    ret

/* ---------------- itoa: rdi=value -> rax=new string ---------------- */
.globl rt_itoa
rt_itoa:
    push rbx
    push r12
    push r13
    sub rsp, 32
    mov r12, rdi
    mov rax, rdi
    xor r9d, r9d
    test rax, rax
    jns .Li_pos
    neg rax
    mov r9d, 1
.Li_pos:
    lea rbx, [rsp + 31]
    mov byte ptr [rbx], 0
    mov rcx, 10
.Li_digits:
    xor rdx, rdx
    div rcx
    add dl, 48
    dec rbx
    mov byte ptr [rbx], dl
    test rax, rax
    jnz .Li_digits
    test r9d, r9d
    jz .Li_go
    dec rbx
    mov byte ptr [rbx], 45
.Li_go:
    lea r13, [rsp + 31]
    sub r13, rbx              /* length */
    lea rdi, [r13 + 1]
    call rt_alloc
    mov qword ptr [rsp], rax  /* save base */
    mov rdi, rax
    mov rsi, rbx
    mov rcx, r13
    rep movsb
    mov byte ptr [rdi], 0
    mov rax, qword ptr [rsp]
    add rsp, 32
    pop r13
    pop r12
    pop rbx
    ret

/* ---------------- concat: rdi=a rsi=b -> rax=new string ------------ */
.globl rt_str_concat
rt_str_concat:
    push rbx
    push r12
    push r13
    push r14
    sub rsp, 8
    mov r12, rdi
    mov r13, rsi
    mov rdi, r12
    call rt_strlen
    mov rbx, rax
    mov rdi, r13
    call rt_strlen
    mov r14, rax
    lea rdi, [rbx + r14 + 1]
    call rt_alloc
    mov r9, rax
    mov rdi, r9
    mov rsi, r12
    mov rcx, rbx
    rep movsb
    mov rsi, r13
    mov rcx, r14
    rep movsb
    mov byte ptr [rdi], 0
    mov rax, r9
    add rsp, 8
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

/* ---------------- print int: rdi=value ---------------- */
.globl rt_print_int
rt_print_int:
    push rbx
    call rt_itoa
    mov rbx, rax
    mov rdi, rbx
    call rt_strlen
    mov rsi, rax
    mov rdi, rbx
    call rt_write
    pop rbx
    ret

/* ---------------- print one value: rdi=tag rsi=data --------------- */
.globl rt_print_val
rt_print_val:
    push rbx
    mov rbx, rsi
    cmp rdi, VT_INT+0
    jne .Lpv_str
    mov rdi, rbx
    call rt_print_int
    pop rbx
    ret
.Lpv_str:
    cmp rdi, VT_STR+0
    jne .Lpv_bool
    mov rdi, rbx
    call rt_strlen
    mov rsi, rax
    mov rdi, rbx
    call rt_write
    pop rbx
    ret
.Lpv_bool:
    test rbx, rbx
    jz .Lpv_false
    lea rdi, [rip + true_s]
    mov rsi, true_len
    call rt_write
    pop rbx
    ret
.Lpv_false:
    lea rdi, [rip + false_s]
    mov rsi, false_len
    call rt_write
    pop rbx
    ret

/* ---------------- error: rdi=msg (terminates the process) --------- */
.globl rt_error
rt_error:
    push rbx
    mov rbx, rdi
    lea rdi, [rip + err_prefix]
    mov rsi, err_prefix_len
    call rt_write
    mov rdi, rbx
    call rt_strlen
    mov rsi, rax
    mov rdi, rbx
    call rt_write
    lea rdi, [rip + nl]
    mov rsi, nl_len
    call rt_write
    mov edi, 2
    call rt_exit
    hlt

/* ---------------- read whole file: rdi=path -> rax=buf rdx=len ---- */
.globl rt_error2
rt_error2:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    lea rdi, [rip + err_prefix]
    mov rsi, err_prefix_len
    call rt_write
    mov rdi, rbx
    call rt_strlen
    mov rsi, rax
    mov rdi, rbx
    call rt_write
    lea rdi, [rip + colon]
    mov rsi, 2
    call rt_write
    mov rsi, r13
    mov rdi, r12
    call rt_write
    lea rdi, [rip + nl]
    mov rsi, nl_len
    call rt_write
    mov edi, 2
    call rt_exit
    hlt

.section .rodata
colon: .asciz ": "


.text
/* ---------------- error with token position: rdi=msg rsi=pos --------- */
.globl rt_error3
rt_error3:
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
    lea rdi, [rip + err_prefix]
    mov rsi, err_prefix_len
    call rt_write
    mov rdi, rbx
    call rt_strlen
    mov rsi, rax
    mov rdi, rbx
    call rt_write
    lea rdi, [rip + msg_at_tok]
    mov esi, 10
    call rt_write
    mov rdi, r12
    call rt_print_int
    lea rdi, [rip + nl]
    mov rsi, nl_len
    call rt_write
    mov edi, 2
    call rt_exit
    hlt

.section .rodata
msg_at_tok: .asciz " at token "
.equ msg_at_tok_len, . - msg_at_tok - 1


/* ---------------- print hex: rdi=value (no allocation) ------------- */
.text
.globl rt_print_hex
rt_print_hex:
    push rbx
    push r12
    sub rsp, 24
    mov r8, rdi
    lea rbx, [rsp]
    mov ecx, 16
.Lh_loop:
    mov rax, r8
    shr rax, 60
    and al, 15
    cmp al, 10
    jb .Lh_dig
    add al, 87
    jmp .Lh_st
.Lh_dig:
    add al, 48
.Lh_st:
    mov byte ptr [rbx], al
    inc rbx
    shl r8, 4
    dec ecx
    jnz .Lh_loop
    lea rdi, [rsp]
    mov esi, 16
    call rt_write
    add rsp, 24
    pop r12
    pop rbx
    ret

.section .note.GNU-stack,"",@progbits

