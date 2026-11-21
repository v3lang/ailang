/* =====================================================================
 * V 0.0.1 (assembly edition) -- evaluator
 *   tree-walking interpreter: eval_expr / exec_stmt / eval_call
 *   values are (tag, data): tag 0=int 1=string 2=bool
 * ===================================================================== */
.intel_syntax noprefix
.include "v001.inc"

.section .rodata
msg_undef_var: .asciz "undefined variable"
msg_type:      .asciz "type mismatch"
msg_div0:      .asciz "division by zero"
msg_undef_fn:  .asciz "undefined function"
msg_argc:      .asciz "wrong number of arguments"
msg_cond:      .asciz "condition must be bool"
msg_badnode:   .asciz "internal: bad AST node"
msg_strlen:    .asciz "value has no length"

b_println:  .asciz "println"
b_print:    .asciz "print"
b_str:      .asciz "str"
b_exit:     .asciz "exit"
b_arg:      .asciz "arg"
b_read_file: .asciz "read_file"
b_write_file: .asciz "write_file"
b_append_file: .asciz "append_file"
b_chr:      .asciz "chr"
b_argcn:    .asciz "argc"
b_sdump:    .asciz "sdump"

str_true:   .asciz "true"
str_false:  .asciz "false"
sp_text:    .asciz " "
nl_text:    .asciz "\n"

.text
/* ---------------- frame_bind: rdi=frame rsi=name rdx=len rcx=tag r8=data r10=mut */
.globl frame_bind
frame_bind:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    mov r15, r8
    mov rbp, r10
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    call frame_lookup_local
    test rax, rax
    jz .Lfb_new
    mov qword ptr [rax + 16], r14
    mov qword ptr [rax + 24], r15
    mov qword ptr [rax + 32], rbp
    jmp .Lfb_ret
.Lfb_new:
    mov rax, qword ptr [rbx + 8]
    cmp rax, FRAME_SLOTS+0
    jae .Lfb_full
    mov r9, rax
    lea r9, [r9 + r9*4]
    shl r9, 3
    lea r9, [rbx + r9 + 16]
    mov qword ptr [r9], r12
    mov qword ptr [r9 + 8], r13
    mov qword ptr [r9 + 16], r14
    mov qword ptr [r9 + 24], r15
    mov qword ptr [r9 + 32], rbp
    inc qword ptr [rbx + 8]
    jmp .Lfb_ret
.Lfb_full:
    lea rdi, [rip + msg_undef_var]
    call rt_error
.Lfb_ret:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

/* frame_lookup_local: rdi=frame rsi=name rdx=len -> rax slot/0 */
frame_lookup_local:
    mov r8, qword ptr [rdi + 8]
    lea r9, [rdi + 16]
.Lflo_slot:
    test r8, r8
    jz .Lflo_none
    cmp qword ptr [r9 + 8], rdx
    jne .Lflo_next
    mov r11, qword ptr [r9]
    xor eax, eax
.Lflo_cmp:
    cmp rax, rdx
    jae .Lflo_hit
    mov cl, byte ptr [r11 + rax]
    cmp cl, byte ptr [rsi + rax]
    jne .Lflo_next
    inc rax
    jmp .Lflo_cmp
.Lflo_hit:
    mov rax, r9
    ret
.Lflo_next:
    add r9, SLOTSZ+0
    dec r8
    jmp .Lflo_slot
.Lflo_none:
    xor eax, eax
    ret

/* ---------------- frame_lookup: rdi=name rsi=len -> rax slot / 0 ---- */
.globl frame_lookup
frame_lookup:
    mov r8, qword ptr [rip + g_cur_frame]
.Lfl_frame:
    test r8, r8
    jz .Lfl_none
    mov r9, qword ptr [r8 + 8]
    lea r10, [r8 + 16]
.Lfl_slot:
    test r9, r9
    jz .Lfl_up
    cmp qword ptr [r10 + 8], rsi
    jne .Lfl_next
    mov r11, qword ptr [r10]
    xor ecx, ecx
.Lfl_cmp:
    cmp rcx, rsi
    jae .Lfl_hit
    mov al, byte ptr [r11 + rcx]
    cmp al, byte ptr [rdi + rcx]
    jne .Lfl_next
    inc rcx
    jmp .Lfl_cmp
.Lfl_hit:
    mov rax, r10
    ret
.Lfl_next:
    add r10, SLOTSZ+0
    dec r9
    jmp .Lfl_slot
.Lfl_up:
    mov r8, qword ptr [r8]
    jmp .Lfl_frame
.Lfl_none:
    xor eax, eax
    ret

/* ---------------- fn_find: rdi=name rsi=len -> rax fdesc / 0 -------- */
.globl fn_find
fn_find:
    lea r8, [rip + fn_buf]
    mov r9, qword ptr [rip + g_fn_count]
.Lff_loop:
    test r9, r9
    jz .Lff_none
    cmp qword ptr [r8 + 8], rsi
    jne .Lff_next
    mov r10, qword ptr [r8]
    xor ecx, ecx
.Lff_cmp:
    cmp rcx, rsi
    jae .Lff_hit
    mov al, byte ptr [r10 + rcx]
    cmp al, byte ptr [rdi + rcx]
    jne .Lff_next
    inc rcx
    jmp .Lff_cmp
.Lff_hit:
    mov rax, r8
    ret
.Lff_next:
    add r8, FNSZ+0
    dec r9
    jmp .Lff_loop
.Lff_none:
    xor eax, eax
    ret

/* ---------------- eval_expr: rdi=node -> rax=tag rdx=data ---------- */
.globl eval_expr
eval_expr:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    mov r12, rdi
    mov rax, qword ptr [r12]
    cmp rax, N_INT+0
    je .Lx_int
    cmp rax, N_STR+0
    je .Lx_str
    cmp rax, N_BOOL+0
    je .Lx_bool
    cmp rax, N_VAR+0
    je .Lx_var
    cmp rax, N_BIN+0
    je .Lx_bin
    cmp rax, N_UN+0
    je .Lx_un
    cmp rax, N_CALL+0
    je .Lx_call
    cmp rax, N_LEN+0
    je .Lx_len
    cmp rax, N_INDEX+0
    je .Lx_index
    cmp rax, N_ARRAY+0
    je .Lx_array
    cmp rax, N_PUSH+0
    je .Lx_push
    cmp rax, N_FIELD+0
    je .Lx_field
    cmp rax, N_STRUCT+0
    je .Lx_struct
    lea rdi, [rip + msg_badnode]
    call rt_error

.Lx_int:
    xor eax, eax
    mov rdx, qword ptr [r12 + 8]
    jmp .Lx_done
.Lx_str:
    mov eax, VT_STR+0
    mov rdx, qword ptr [r12 + 8]
    jmp .Lx_done
.Lx_bool:
    mov eax, VT_BOOL+0
    mov rdx, qword ptr [r12 + 8]
    jmp .Lx_done

.Lx_var:
    mov rdi, qword ptr [r12 + 8]
    mov rsi, qword ptr [r12 + 16]
    call frame_lookup
    test rax, rax
    jz .Lx_var_undef
    mov rdx, qword ptr [rax + 24]
    mov rax, qword ptr [rax + 16]
    jmp .Lx_done
.Lx_var_undef:
    lea rdi, [rip + msg_undef_var]
    mov rsi, qword ptr [r12 + 8]
    mov rdx, qword ptr [r12 + 16]
    call rt_error2

.Lx_un:
    mov rdi, qword ptr [r12 + 16]
    call eval_expr
    mov rcx, qword ptr [r12 + 8]
    cmp rcx, 45
    jne .Lxu_not
    cmp rax, VT_INT+0
    jne .Lx_type
    neg rdx
    xor eax, eax
    jmp .Lx_done
.Lxu_not:
    cmp rax, VT_BOOL+0
    jne .Lx_type
    xor edx, 1
    mov eax, VT_BOOL+0
    jmp .Lx_done

.Lx_len:
    mov rdi, qword ptr [r12 + 8]
    call eval_expr
    cmp rax, VT_STR+0
    je .Lx_len_str
    cmp rax, VT_ARR+0
    je .Lx_len_arr
    jmp .Lx_type
.Lx_len_str:
    mov rdi, rdx
    call rt_strlen
    mov rdx, rax
    xor eax, eax
    jmp .Lx_done
.Lx_len_arr:
    mov rdx, qword ptr [rdx]
    xor eax, eax
    jmp .Lx_done

.Lx_index:
    mov rdi, qword ptr [r12 + 8]
    call eval_expr
    mov r13, rax
    mov r14, rdx
    mov rdi, qword ptr [r12 + 16]
    call eval_expr
    cmp rax, VT_INT+0
    jne .Lx_type
    mov r15, rdx
    test r15, r15
    js .Lx_type
    cmp r13, VT_STR+0
    je .Lx_idx_str
    cmp r13, VT_ARR+0
    je .Lx_idx_arr
    jmp .Lx_type
.Lx_idx_str:
    mov rdi, r14
    call rt_strlen
    cmp r15, rax
    jae .Lx_type
    movzx edx, byte ptr [r14 + r15]
    xor eax, eax
    jmp .Lx_done
.Lx_idx_arr:
    mov rdi, r14
    mov rsi, r15
    call rt_arr_get
    jmp .Lx_done

.Lx_array:
    call rt_arr_new
    mov r13, rax
    mov r14, qword ptr [r12 + 8]
.Lx_arr_loop:
    test r14, r14
    jz .Lx_arr_done
    mov rdi, qword ptr [r14 + 8]
    call eval_expr
    mov rdi, r13
    mov rsi, rax
    call rt_arr_push
    mov r14, qword ptr [r14 + 16]
    jmp .Lx_arr_loop
.Lx_arr_done:
    mov eax, VT_ARR+0
    mov rdx, r13
    jmp .Lx_done

.Lx_push:
    mov rdi, qword ptr [r12 + 8]
    call eval_expr
    cmp rax, VT_ARR+0
    jne .Lx_type
    mov r13, rdx
    mov rdi, qword ptr [r12 + 16]
    call eval_expr
    mov rdi, r13
    mov rsi, rax
    call rt_arr_push
    mov eax, VT_ARR+0
    mov rdx, r13
    jmp .Lx_done

.Lx_field:
    sub rsp, 24
    mov rax, qword ptr [r12 + 16]
    mov qword ptr [rsp], rax
    mov rax, qword ptr [r12 + 24]
    mov qword ptr [rsp + 8], rax
    mov rdi, qword ptr [r12 + 8]
    call eval_expr
    cmp rax, VT_OBJ_BASE+0
    jb .Lx_type
    mov r13, rax
    mov r14, rdx
    mov rdi, rax
    sub rdi, VT_OBJ_BASE+0
    mov rsi, qword ptr [rsp]
    mov rdx, qword ptr [rsp + 8]
    call struct_field
    test rax, rax
    jz .Lx_type
    mov r15, rax
    mov rax, qword ptr [r15 + 16]
    add rax, r14
    mov rcx, qword ptr [r15 + 24]
    add rsp, 24
    cmp rcx, 0
    je .Lx_fld_int
    cmp rcx, 1
    je .Lx_fld_str
    cmp rcx, 2
    je .Lx_fld_bool
    mov rdx, rax
    mov rax, rcx
    jmp .Lx_done
.Lx_fld_int:
    mov rdx, qword ptr [rax]
    xor eax, eax
    jmp .Lx_done
.Lx_fld_str:
    mov rdx, qword ptr [rax]
    mov eax, VT_STR+0
    jmp .Lx_done
.Lx_fld_bool:
    movzx edx, byte ptr [rax]
    mov eax, VT_BOOL+0
    jmp .Lx_done

.Lx_struct:
    sub rsp, 32
    mov rdi, qword ptr [r12 + 8]
    mov rsi, qword ptr [r12 + 16]
    call struct_find
    test rax, rax
    jz .Lx_type
    lea rcx, [rip + struct_buf]
    sub rax, rcx
    xor edx, edx
    mov rcx, STRUCTSZ+0
    div rcx
    mov qword ptr [rsp], rax          /* schema id */
    imul rax, STRUCTSZ+0
    lea rcx, [rip + struct_buf]
    add rax, rcx
    mov rdi, qword ptr [rax + 16]
    call rt_alloc
    mov qword ptr [rsp + 8], rax      /* destination */
    mov rdi, rax
    mov rax, qword ptr [rsp]
    imul rax, STRUCTSZ+0
    lea rcx, [rip + struct_buf]
    add rax, rcx
    mov rcx, qword ptr [rax + 16]
    xor eax, eax
    rep stosb
    mov rax, qword ptr [r12 + 24]
    mov qword ptr [rsp + 16], rax     /* field init list */
.Lx_st_loop:
    mov r15, qword ptr [rsp + 16]
    test r15, r15
    jz .Lx_st_done
    mov rdi, qword ptr [rsp]
    mov rsi, qword ptr [r15 + 8]
    mov rdx, qword ptr [r15 + 16]
    call struct_field
    test rax, rax
    jz .Lx_type
    mov qword ptr [rsp + 24], rax     /* field desc */
    mov rax, qword ptr [r15 + 32]
    mov qword ptr [rsp + 16], rax
    mov rdi, qword ptr [r15 + 24]
    call eval_expr
    mov rbx, qword ptr [rsp + 24]
    mov rcx, qword ptr [rbx + 24]
    mov rdi, qword ptr [rbx + 16]
    add rdi, qword ptr [rsp + 8]
    cmp rcx, 0
    je .Lx_st_int
    cmp rcx, 1
    je .Lx_st_str
    cmp rcx, 2
    je .Lx_st_bool
    cmp rax, rcx
    jne .Lx_type
    mov r8, rcx
    sub r8, VT_OBJ_BASE+0
    imul r8, STRUCTSZ+0
    lea r9, [rip + struct_buf]
    add r9, r8
    mov rcx, qword ptr [r9 + 16]
    mov rsi, rdx
    rep movsb
    jmp .Lx_st_loop
.Lx_st_int:
    cmp rax, VT_INT+0
    jne .Lx_type
    mov qword ptr [rdi], rdx
    jmp .Lx_st_loop
.Lx_st_str:
    cmp rax, VT_STR+0
    jne .Lx_type
    mov qword ptr [rdi], rdx
    jmp .Lx_st_loop
.Lx_st_bool:
    cmp rax, VT_BOOL+0
    jne .Lx_type
    mov byte ptr [rdi], dl
    jmp .Lx_st_loop
.Lx_st_done:
    mov rax, qword ptr [rsp]
    add rax, VT_OBJ_BASE+0
    mov rdx, qword ptr [rsp + 8]
    add rsp, 32
    jmp .Lx_done

.Lx_bin:
    mov rdi, qword ptr [r12 + 16]
    call eval_expr
    mov r13, rax
    mov r14, rdx
    mov r15, qword ptr [r12 + 8]
    cmp r15, P_AND+0
    je .Lx_and
    cmp r15, P_OR+0
    je .Lx_or
    mov rdi, qword ptr [r12 + 24]
    call eval_expr
    mov rbx, rax
    mov r8, rdx
    mov rdi, r15
    mov rsi, r13
    mov rdx, r14
    mov rcx, rbx
    call .apply_bin
    jmp .Lx_done
.Lx_and:
    cmp r13, VT_BOOL+0
    jne .Lx_cond
    test r14, r14
    jz .Lx_false
    mov rdi, qword ptr [r12 + 24]
    call eval_expr
    cmp rax, VT_BOOL+0
    jne .Lx_cond
    jmp .Lx_done
.Lx_or:
    cmp r13, VT_BOOL+0
    jne .Lx_cond
    test r14, r14
    jnz .Lx_true
    mov rdi, qword ptr [r12 + 24]
    call eval_expr
    cmp rax, VT_BOOL+0
    jne .Lx_cond
    jmp .Lx_done
.Lx_true:
    mov eax, VT_BOOL+0
    mov edx, 1
    jmp .Lx_done
.Lx_false:
    mov eax, VT_BOOL+0
    xor edx, edx
    jmp .Lx_done
.Lx_cond:
    lea rdi, [rip + msg_cond]
    call rt_error
.Lx_type:
    lea rdi, [rip + msg_type]
    call rt_error
.Lx_call:
    mov rdi, r12
    call eval_call
    jmp .Lx_done
.Lx_done:
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret

/* ---------------- binary operators -------------------------------- */
/* rdi=op rsi=ltag rdx=ldata rcx=rtag r8=rdata -> rax=tag rdx=data */
.apply_bin:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    mov r15, r8
    cmp rbx, 43
    je .Lb_add
    cmp rbx, 45
    je .Lb_sub
    cmp rbx, 42
    je .Lb_mul
    cmp rbx, 47
    je .Lb_div
    cmp rbx, 37
    je .Lb_mod
    cmp rbx, P_EQ+0
    je .Lb_eq
    cmp rbx, P_NE+0
    je .Lb_ne
    cmp rbx, 60
    je .Lb_lt
    cmp rbx, 62
    je .Lb_gt
    cmp rbx, P_LE+0
    je .Lb_le
    cmp rbx, P_GE+0
    je .Lb_ge
    jmp .Lb_type

.Lb_add:
    cmp r12, VT_STR+0
    je .Lb_concat
    cmp r14, VT_STR+0
    je .Lb_concat
    cmp r12, VT_INT+0
    jne .Lb_type
    cmp r14, VT_INT+0
    jne .Lb_type
    lea rdx, [r13 + r15]
    xor eax, eax
    jmp .Lb_done
.Lb_concat:
    cmp r12, VT_STR+0
    jne .Lb_type
    cmp r14, VT_STR+0
    jne .Lb_type
    mov rdi, r13
    mov rsi, r15
    call rt_str_concat
    mov rdx, rax
    mov eax, VT_STR+0
    jmp .Lb_done

.Lb_sub:
    cmp r12, VT_INT+0
    jne .Lb_type
    cmp r14, VT_INT+0
    jne .Lb_type
    mov rdx, r13
    sub rdx, r15
    xor eax, eax
    jmp .Lb_done
.Lb_mul:
    cmp r12, VT_INT+0
    jne .Lb_type
    cmp r14, VT_INT+0
    jne .Lb_type
    mov rdx, r13
    imul rdx, r15
    xor eax, eax
    jmp .Lb_done
.Lb_div:
    cmp r12, VT_INT+0
    jne .Lb_type
    cmp r14, VT_INT+0
    jne .Lb_type
    test r15, r15
    jz .Lb_div0
    mov rax, r13
    cqo
    idiv r15
    mov rdx, rax
    xor eax, eax
    jmp .Lb_done
.Lb_mod:
    cmp r12, VT_INT+0
    jne .Lb_type
    cmp r14, VT_INT+0
    jne .Lb_type
    test r15, r15
    jz .Lb_div0
    mov rax, r13
    cqo
    idiv r15
    xor eax, eax
    jmp .Lb_done
.Lb_eq:
    cmp r12, r14
    jne .Lb_false
    cmp r12, VT_STR+0
    je .Lb_streq
    cmp r12, VT_INT+0
    je .Lb_cmpi
    cmp r12, VT_BOOL+0
    je .Lb_cmpi
    jmp .Lb_false
.Lb_ne:
    cmp r12, r14
    jne .Lb_true
    cmp r12, VT_STR+0
    je .Lb_strne
    cmp r12, VT_INT+0
    je .Lb_cmpine
    cmp r12, VT_BOOL+0
    je .Lb_cmpine
    jmp .Lb_true
.Lb_cmpi:
    cmp r13, r15
    sete dl
    movzx edx, dl
    mov eax, VT_BOOL+0
    jmp .Lb_done
.Lb_cmpine:
    cmp r13, r15
    setne dl
    movzx edx, dl
    mov eax, VT_BOOL+0
    jmp .Lb_done
.Lb_streq:
    mov rdi, r13
    mov rsi, r15
    call rt_str_eq
    mov edx, eax
    mov eax, VT_BOOL+0
    jmp .Lb_done
.Lb_strne:
    mov rdi, r13
    mov rsi, r15
    call rt_str_eq
    xor eax, 1
    mov edx, eax
    mov eax, VT_BOOL+0
    jmp .Lb_done
.Lb_lt:
    cmp r12, VT_INT+0
    jne .Lb_type
    cmp r14, VT_INT+0
    jne .Lb_type
    cmp r13, r15
    setl dl
    movzx edx, dl
    mov eax, VT_BOOL+0
    jmp .Lb_done
.Lb_gt:
    cmp r12, VT_INT+0
    jne .Lb_type
    cmp r14, VT_INT+0
    jne .Lb_type
    cmp r13, r15
    setg dl
    movzx edx, dl
    mov eax, VT_BOOL+0
    jmp .Lb_done
.Lb_le:
    cmp r12, VT_INT+0
    jne .Lb_type
    cmp r14, VT_INT+0
    jne .Lb_type
    cmp r13, r15
    setle dl
    movzx edx, dl
    mov eax, VT_BOOL+0
    jmp .Lb_done
.Lb_ge:
    cmp r12, VT_INT+0
    jne .Lb_type
    cmp r14, VT_INT+0
    jne .Lb_type
    cmp r13, r15
    setge dl
    movzx edx, dl
    mov eax, VT_BOOL+0
    jmp .Lb_done
.Lb_true:
    mov eax, VT_BOOL+0
    mov edx, 1
    jmp .Lb_done
.Lb_false:
    mov eax, VT_BOOL+0
    xor edx, edx
    jmp .Lb_done
.Lb_div0:
    lea rdi, [rip + msg_div0]
    call rt_error
.Lb_type:
    lea rdi, [rip + msg_type]
    call rt_error
.Lb_done:
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

/* ---------------- function / builtin call -------------------------- */
.globl eval_call
eval_call:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 184
    mov rbx, rdi
    mov r12, qword ptr [rbx + 8]     /* name */
    mov r13, qword ptr [rbx + 16]    /* name length */

    cmp r13, 7
    jne .Lcall_c2
    lea rsi, [rip + b_println]
    mov rdi, r12
    mov edx, 7
    call rt_str_eq_len
    test rax, rax
    jnz .Lc_println
.Lcall_c2:
    cmp r13, 5
    jne .Lcall_c3
    lea rsi, [rip + b_print]
    mov rdi, r12
    mov edx, 5
    call rt_str_eq_len
    test rax, rax
    jnz .Lc_print
    lea rsi, [rip + b_sdump]
    mov rdi, r12
    mov edx, 5
    call rt_str_eq_len
    test rax, rax
    jnz .Lc_sdump
.Lcall_c3:
    cmp r13, 3
    jne .Lcall_c4
    lea rsi, [rip + b_str]
    mov rdi, r12
    mov edx, 3
    call rt_str_eq_len
    test rax, rax
    jnz .Lc_str
    lea rsi, [rip + b_arg]
    mov rdi, r12
    mov edx, 3
    call rt_str_eq_len
    test rax, rax
    jnz .Lc_arg
    lea rsi, [rip + b_chr]
    mov rdi, r12
    mov edx, 3
    call rt_str_eq_len
    test rax, rax
    jnz .Lc_chr
.Lcall_c4:
    lea rsi, [rip + b_argcn]
    mov rdi, r12
    mov edx, 4
    call rt_str_eq_len
    test rax, rax
    jnz .Lc_argcn
    cmp r13, 4
    jne .Lcall_c5
    lea rsi, [rip + b_exit]
    mov rdi, r12
    mov edx, 4
    call rt_str_eq_len
    test rax, rax
    jnz .Lc_exit
    jmp .Lcall_c5
.Lcall_c5:
    cmp r13, 9
    jne .Lcall_c10
    lea rsi, [rip + b_read_file]
    mov rdi, r12
    mov edx, 9
    call rt_str_eq_len
    test rax, rax
    jnz .Lc_read_file
    jmp .Lcall_c10
.Lcall_c10:
    cmp r13, 10
    jne .Lcall_c11
    lea rsi, [rip + b_write_file]
    mov rdi, r12
    mov edx, 10
    call rt_str_eq_len
    test rax, rax
    jnz .Lc_write_file
    jmp .Lcall_c11
.Lcall_c11:
    cmp r13, 11
    jne .Lc_user
    lea rsi, [rip + b_append_file]
    mov rdi, r12
    mov edx, 11
    call rt_str_eq_len
    test rax, rax
    jnz .Lc_append_file
    jmp .Lc_user

.Lc_println:
    xor r14d, r14d
    mov r15, qword ptr [rbx + 24]
.Lc_pl_loop:
    test r15, r15
    jz .Lc_pl_end
    test r14, r14
    jz .Lc_pl_nosp
    lea rdi, [rip + sp_text]
    mov rsi, 1
    call rt_write
.Lc_pl_nosp:
    mov rdi, qword ptr [r15 + 8]
    call eval_expr
    mov rdi, rax
    mov rsi, rdx
    call rt_print_val
    inc r14
    mov r15, qword ptr [r15 + 16]
    jmp .Lc_pl_loop
.Lc_pl_end:
    lea rdi, [rip + nl_text]
    mov rsi, 1
    call rt_write
    xor eax, eax
    xor edx, edx
    jmp .Lc_done

.Lc_sdump:
    call struct_dump_all
    xor eax, eax
    xor edx, edx
    jmp .Lc_done

.Lc_print:
    xor r14d, r14d
    mov r15, qword ptr [rbx + 24]
.Lc_pr_loop:
    test r15, r15
    jz .Lc_pr_end
    test r14, r14
    jz .Lc_pr_nosp
    lea rdi, [rip + sp_text]
    mov rsi, 1
    call rt_write
.Lc_pr_nosp:
    mov rdi, qword ptr [r15 + 8]
    call eval_expr
    mov rdi, rax
    mov rsi, rdx
    call rt_print_val
    inc r14
    mov r15, qword ptr [r15 + 16]
    jmp .Lc_pr_loop
.Lc_pr_end:
    xor eax, eax
    xor edx, edx
    jmp .Lc_done

.Lc_str:
    mov rdi, qword ptr [rbx + 24]
    test rdi, rdi
    jz .Lc_argc
    mov rdi, qword ptr [rdi + 8]
    call eval_expr
    cmp rax, VT_INT+0
    je .Lc_str_int
    cmp rax, VT_BOOL+0
    je .Lc_str_bool
    cmp rax, VT_STR+0
    je .Lc_done
    jmp .Lc_type
.Lc_str_int:
    mov rdi, rdx
    call rt_itoa
    mov rdx, rax
    mov eax, VT_STR+0
    jmp .Lc_done
.Lc_str_bool:
    test rdx, rdx
    jz .Lc_str_false
    lea rdx, [rip + str_true]
    mov eax, VT_STR+0
    jmp .Lc_done
.Lc_str_false:
    lea rdx, [rip + str_false]
    mov eax, VT_STR+0
    jmp .Lc_done

.Lc_arg:
    mov rdi, qword ptr [rbx + 24]
    test rdi, rdi
    jz .Lc_argc
    mov rdi, qword ptr [rdi + 8]
    call eval_expr
    cmp rax, VT_INT+0
    jne .Lc_type
    mov rdi, rdx
    call rt_arg
    mov rdx, rax
    mov eax, VT_STR+0
    jmp .Lc_done

.Lc_argcn:
    cmp qword ptr [rbx + 24], 0
    jne .Lc_argc
    mov rdx, qword ptr [rip + g_argc]
    mov eax, VT_INT+0
    jmp .Lc_done

.Lc_chr:
    mov rdi, qword ptr [rbx + 24]
    test rdi, rdi
    jz .Lc_argc
    mov rdi, qword ptr [rdi + 8]
    call eval_expr
    cmp rax, VT_INT+0
    jne .Lc_type
    mov rdi, rdx
    call rt_chr
    mov rdx, rax
    mov eax, VT_STR+0
    jmp .Lc_done

.Lc_read_file:
    mov rdi, qword ptr [rbx + 24]
    test rdi, rdi
    jz .Lc_argc
    mov rdi, qword ptr [rdi + 8]
    call eval_expr
    cmp rax, VT_STR+0
    jne .Lc_type
    mov rdi, rdx
    call rt_read_file
    mov rdx, rax
    mov eax, VT_STR+0
    jmp .Lc_done


.Lc_write_file:
    xor r12d, r12d
    jmp .Lc_file_io
.Lc_append_file:
    mov r12d, 1
.Lc_file_io:
    mov r14, qword ptr [rbx + 24]
    test r14, r14
    jz .Lc_type
    mov rdi, qword ptr [r14 + 8]
    call eval_expr
    cmp rax, VT_STR+0
    jne .Lc_type
    mov r15, rdx
    mov r14, qword ptr [r14 + 16]
    test r14, r14
    jz .Lc_type
    mov rdi, qword ptr [r14 + 8]
    call eval_expr
    cmp rax, VT_STR+0
    jne .Lc_type
    mov rdi, r15
    mov rsi, rdx
    mov rdx, r12
    call rt_write_file
    mov edx, 1
    mov eax, VT_BOOL+0
    jmp .Lc_done

.Lc_exit:
    mov rdi, qword ptr [rbx + 24]
    test rdi, rdi
    jz .Lc_argc
    mov rdi, qword ptr [rdi + 8]
    call eval_expr
    cmp rax, VT_INT+0
    jne .Lc_type
    mov rdi, rdx
    call rt_exit
    jmp .Lc_done

/* ---- user-defined function ---- */
.Lc_user:
    mov rdi, r12
    mov rsi, r13
    call fn_find
    test rax, rax
    jz .Lc_undef_fn
    mov r13, rax                     /* fdesc */
    mov r14, qword ptr [rbx + 24]    /* arg list */
    xor r15d, r15d                   /* arg count */
    mov rbx, rsp                     /* arg buffer base */
.Lc_arg_loop:
    test r14, r14
    jz .Lc_args_done
    cmp r15, 8
    jae .Lc_argc
    mov rdi, qword ptr [r14 + 8]
    call eval_expr
    mov rcx, r15
    shl rcx, 4
    mov qword ptr [rbx + rcx], rax
    mov qword ptr [rbx + rcx + 8], rdx
    inc r15
    mov r14, qword ptr [r14 + 16]
    jmp .Lc_arg_loop
.Lc_args_done:
    cmp r15, qword ptr [r13 + 16]
    jne .Lc_argc
    sub rsp, FRAMESZ+0
    mov r14, rsp                     /* new frame */
    mov qword ptr [r14], 0
    mov qword ptr [r14 + 8], 0
    mov r11, qword ptr [r13 + 16]
    xor r15d, r15d
.Lc_bind:
    cmp r15, r11
    jae .Lc_bind_done
    mov rax, r15
    shl rax, 4
    lea r10, [r13 + 32]
    add r10, rax
    mov rsi, qword ptr [r10]
    mov rdx, qword ptr [r10 + 8]
    mov rcx, qword ptr [rbx + rax]
    mov r8, qword ptr [rbx + rax + 8]
    xor r10d, r10d
    mov rdi, r14
    call frame_bind
    inc r15
    jmp .Lc_bind
.Lc_bind_done:
    mov r12, qword ptr [rip + g_cur_frame]
    mov qword ptr [rip + g_cur_frame], r14
    mov qword ptr [rip + g_have_ret], 0
    mov rdi, qword ptr [r13 + 24]
    call exec_block
    mov qword ptr [rip + g_cur_frame], r12
    add rsp, FRAMESZ+0
    cmp qword ptr [rip + g_have_ret], 0
    je .Lc_no_ret
    mov rax, qword ptr [rip + g_ret_tag]
    mov rdx, qword ptr [rip + g_ret_data]
    jmp .Lc_done
.Lc_no_ret:
    xor eax, eax
    xor edx, edx
    jmp .Lc_done
.Lc_undef_fn:
    lea rdi, [rip + msg_undef_fn]
    mov rsi, r12
    mov rdx, r13
    call rt_error2
.Lc_argc:
    lea rdi, [rip + msg_argc]
    call rt_error
.Lc_type:
    lea rdi, [rip + msg_type]
    call rt_error
.Lc_done:
    add rsp, 184
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret

/* ---------------- exec_block: rdi=block -> rax=status -------------- */
.globl exec_block
exec_block:
    push rbx
    push r12
    mov r12, qword ptr [rdi + 8]
.Leb_loop:
    test r12, r12
    jz .Leb_done
    mov rdi, qword ptr [r12 + 8]
    call exec_stmt
    test rax, rax
    jnz .Leb_done
    mov r12, qword ptr [r12 + 16]
    jmp .Leb_loop
.Leb_done:
    pop r12
    pop rbx
    ret

/* ---------------- exec_stmt: rdi=stmt -> rax=status ---------------- */
.globl exec_stmt
exec_stmt:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    mov r12, rdi
    mov rax, qword ptr [r12]
    cmp rax, N_EXPR+0
    je .Ls_expr
    cmp rax, N_VARDECL+0
    je .Ls_decl
    cmp rax, N_ASSIGN+0
    je .Ls_assign
    cmp rax, N_SET+0
    je .Ls_set
    cmp rax, N_INC+0
    je .Ls_inc
    cmp rax, N_IF+0
    je .Ls_if
    cmp rax, N_FOR+0
    je .Ls_for
    cmp rax, N_RETURN+0
    je .Ls_ret
    cmp rax, N_BREAK+0
    je .Ls_break
    cmp rax, N_CONT+0
    je .Ls_cont
    cmp rax, N_BLOCK+0
    je .Ls_block
    cmp rax, N_EMPTY+0
    je .Ls_ok
    lea rdi, [rip + msg_badnode]
    call rt_error

.Ls_expr:
    mov rdi, qword ptr [r12 + 8]
    call eval_expr
    jmp .Ls_ok
.Ls_block:
    mov rdi, qword ptr [r12 + 8]
    call exec_block
    jmp .Ls_out
.Ls_break:
    mov eax, ST_BREAK+0
    jmp .Ls_out
.Ls_cont:
    mov eax, ST_CONT+0
    jmp .Ls_out
.Ls_ok:
    xor eax, eax
    jmp .Ls_out

.Ls_decl:
    mov r13, qword ptr [r12 + 8]
    mov r14, qword ptr [r12 + 16]
    mov rdi, qword ptr [r12 + 24]
    test rdi, rdi
    jz .Ls_decl_zero
    call eval_expr
    jmp .Ls_decl_store
.Ls_decl_zero:
    xor eax, eax
    xor edx, edx
.Ls_decl_store:
    mov rcx, rax
    mov r8, rdx
    mov r10, qword ptr [r12 + 32]
    mov rdi, qword ptr [rip + g_cur_frame]
    mov rsi, r13
    mov rdx, r14
    call frame_bind
    jmp .Ls_ok

.Ls_assign:
    mov r13, qword ptr [r12 + 8]
    mov r14, qword ptr [r12 + 16]
    mov rdi, qword ptr [r12 + 24]
    call eval_expr
    mov rbx, rax
    mov r15, rdx
    mov rdi, r13
    mov rsi, r14
    call frame_lookup
    test rax, rax
    jz .Ls_assign_declare
    cmp qword ptr [rax + 32], 0
    je .Ls_assign_ro
    mov qword ptr [rax + 16], rbx
    mov qword ptr [rax + 24], r15
    jmp .Ls_ok
.Ls_assign_ro:
    lea rdi, [rip + msg_immut]
    mov rsi, r13
    mov rdx, r14
    call rt_error2

/* x = e on an undefined name: declare it (v0.0.1 convenience) */
.Ls_assign_declare:
    mov rdi, qword ptr [rip + g_cur_frame]
    mov rsi, r13
    mov rdx, r14
    mov rcx, rbx
    mov r8, r15
    xor r10d, r10d
    call frame_bind
    jmp .Ls_ok

.Ls_set:
    mov rbx, qword ptr [r12 + 8]
    mov rax, qword ptr [rbx]
    cmp rax, N_VAR+0
    je .Ls_set_var
    cmp rax, N_FIELD+0
    je .Ls_set_field
    cmp rax, N_INDEX+0
    je .Ls_set_index
    lea rdi, [rip + msg_badnode]
    call rt_error
.Ls_set_var:
    mov r13, qword ptr [rbx + 8]
    mov r14, qword ptr [rbx + 16]
    mov rdi, qword ptr [r12 + 16]
    call eval_expr
    mov rbx, rax
    mov r15, rdx
    mov rdi, r13
    mov rsi, r14
    call frame_lookup
    test rax, rax
    jz .Ls_assign_declare
    cmp qword ptr [rax + 32], 0
    je .Ls_assign_ro
    mov qword ptr [rax + 16], rbx
    mov qword ptr [rax + 24], r15
    jmp .Ls_ok
.Ls_set_field:
    mov rdi, qword ptr [rbx + 8]
    call eval_expr
    cmp rax, VT_OBJ_BASE+0
    jb .Ls_type
    mov r13, rax
    mov r14, rdx
    sub r13, VT_OBJ_BASE+0
    mov rsi, qword ptr [rbx + 16]
    mov rdx, qword ptr [rbx + 24]
    mov rdi, r13
    call struct_field
    test rax, rax
    jz .Ls_type
    mov r15, rax
    mov rdi, qword ptr [r12 + 16]
    call eval_expr
    mov rcx, qword ptr [r15 + 24]
    mov rdi, qword ptr [r15 + 16]
    add rdi, r14
    cmp rcx, 0
    je .Ls_sf_int
    cmp rcx, 1
    je .Ls_sf_str
    cmp rcx, 2
    je .Ls_sf_bool
    mov qword ptr [rdi], rax
    mov qword ptr [rdi + 8], rdx
    jmp .Ls_ok
.Ls_sf_int:
    cmp rax, VT_INT+0
    jne .Ls_type
    mov qword ptr [rdi], rdx
    jmp .Ls_ok
.Ls_sf_str:
    cmp rax, VT_STR+0
    jne .Ls_type
    mov qword ptr [rdi], rdx
    jmp .Ls_ok
.Ls_sf_bool:
    cmp rax, VT_BOOL+0
    jne .Ls_type
    mov byte ptr [rdi], dl
    jmp .Ls_ok
.Ls_set_index:
    mov rdi, qword ptr [rbx + 8]
    call eval_expr
    cmp rax, VT_ARR+0
    jne .Ls_type
    mov r13, rdx
    mov rdi, qword ptr [rbx + 16]
    call eval_expr
    cmp rax, VT_INT+0
    jne .Ls_type
    mov r15, rdx
    mov rdi, qword ptr [r12 + 16]
    call eval_expr
    mov r8, rax
    mov rcx, rdx
    mov rdi, r13
    mov rsi, r15
    mov rdx, r8
    call rt_arr_set
    jmp .Ls_ok

.Ls_inc:
    mov r13, qword ptr [r12 + 8]
    mov r14, qword ptr [r12 + 16]
    mov r15, qword ptr [r12 + 24]
    mov rdi, r13
    mov rsi, r14
    call frame_lookup
    test rax, rax
    jz .Ls_undef
    cmp qword ptr [rax + 32], 0
    je .Ls_assign_ro
    cmp qword ptr [rax + 16], VT_INT+0
    jne .Ls_type
    mov rcx, qword ptr [rax + 24]
    add rcx, r15
    mov qword ptr [rax + 24], rcx
    jmp .Ls_ok

.Ls_if:
    mov rdi, qword ptr [r12 + 8]
    call eval_expr
    cmp rax, VT_BOOL+0
    jne .Ls_cond
    test rdx, rdx
    jz .Ls_if_else
    mov rdi, qword ptr [r12 + 16]
    call exec_block
    jmp .Ls_out
.Ls_if_else:
    mov rdi, qword ptr [r12 + 24]
    test rdi, rdi
    jz .Ls_ok
    call exec_block
    jmp .Ls_out

.Ls_for:
    mov rdi, qword ptr [r12 + 8]
    test rdi, rdi
    jz .Ls_for_cond
    call exec_stmt
.Ls_for_cond:
    mov rdi, qword ptr [r12 + 16]
    call eval_expr
    cmp rax, VT_BOOL+0
    jne .Ls_cond
    test rdx, rdx
    jz .Ls_ok
    mov rdi, qword ptr [r12 + 32]
    call exec_block
    cmp rax, ST_RET+0
    je .Ls_out
    cmp rax, ST_BREAK+0
    je .Ls_ok
    mov rdi, qword ptr [r12 + 24]
    test rdi, rdi
    jz .Ls_for_cond
    call exec_stmt
    jmp .Ls_for_cond

.Ls_ret:
    mov rdi, qword ptr [r12 + 8]
    test rdi, rdi
    jz .Ls_ret_zero
    call eval_expr
    jmp .Ls_ret_store
.Ls_ret_zero:
    xor eax, eax
    xor edx, edx
.Ls_ret_store:
    mov qword ptr [rip + g_ret_tag], rax
    mov qword ptr [rip + g_ret_data], rdx
    mov qword ptr [rip + g_have_ret], 1
    mov eax, ST_RET+0
    jmp .Ls_out

.Ls_undef:
    lea rdi, [rip + msg_undef_var]
    mov rsi, r13
    mov rdx, r14
    call rt_error2
.Ls_type:
    lea rdi, [rip + msg_type]
    call rt_error
.Ls_cond:
    lea rdi, [rip + msg_cond]
    call rt_error
.Ls_out:
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

.section .note.GNU-stack,"",@progbits
