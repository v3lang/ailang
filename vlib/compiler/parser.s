/* =====================================================================
 * V 0.0.1 (assembly edition) -- parser
 *   recursive descent; tokens -> AST arena (node = 5 qwords)
 *   node: [kind][a][b][c][d]
 * ===================================================================== */
.intel_syntax noprefix
.include "v001.inc"

.section .rodata
name_len:     .asciz "len"
name_push:    .asciz "push"
ty_int:       .asciz "int"
ty_bool:      .asciz "bool"
ty_string:    .asciz "string"
ty_f64:       .asciz "f64"

.text
/* ---------------- token helpers ------------------------------------ */
/* rax = pointer to current token */
.p_cur:
    mov rax, qword ptr [rip + g_tok_pos]
    lea rax, [rax + rax*2]
    shl rax, 3
    lea rcx, [rip + tok_buf]
    add rax, rcx
    ret

.p_kind:
    call .p_cur
    mov rax, qword ptr [rax]
    ret

.p_val:
    call .p_cur
    mov rax, qword ptr [rax + 8]
    ret

.p_next:
    inc qword ptr [rip + g_tok_pos]
    ret

/* rdi = punct code -> rax = 1/0 */
.p_is_punct:
    call .p_cur
    cmp qword ptr [rax], TK_PUNCT+0
    jne .Lpp_no
    mov rax, qword ptr [rax + 8]
    cmp rax, rdi
    jne .Lpp_no
    mov eax, 1
    ret
.Lpp_no:
    xor eax, eax
    ret

/* rdi = keyword id */
.p_expect_kw:
    call .p_cur
    cmp qword ptr [rax], TK_KW+0
    jne .Lperr
    mov rax, qword ptr [rax + 8]
    cmp rax, rdi
    jne .Lperr
    call .p_next
    ret

/* rdi = punct code */
.p_expect_punct:
    call .p_is_punct
    test rax, rax
    jz .Lperr
    call .p_next
    ret

.Lperr:
    lea rdi, [rip + msg_syntax]
    mov rsi, qword ptr [rip + g_tok_pos]
    call rt_error3

/* ---------------- node allocator: rdi=kind -> rax ------------------ */
.globl new_node
new_node:
    mov rax, qword ptr [rip + g_node_cur]
    lea rcx, [rax + NODESZ+0]
    cmp rcx, qword ptr [rip + g_node_end]
    jae .Lnn_oom
    mov qword ptr [rip + g_node_cur], rcx
    mov qword ptr [rax], rdi
    mov qword ptr [rax + 8], 0
    mov qword ptr [rax + 16], 0
    mov qword ptr [rax + 24], 0
    mov qword ptr [rax + 32], 0
    ret
.Lnn_oom:
    lea rdi, [rip + msg_nodeoom]
    call rt_error

/* mk_bin: rdi=op rsi=lhs rdx=rhs -> rax node */
.mk_bin:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov rdi, N_BIN+0
    call new_node
    mov qword ptr [rax + 8], rbx
    mov qword ptr [rax + 16], r12
    mov qword ptr [rax + 24], r13
    pop r13
    pop r12
    pop rbx
    ret

/* wrap: rdi=kind rsi=payload -> rax node */
.mk_one:
    push rbx
    mov rbx, rsi
    call new_node
    mov qword ptr [rax + 8], rbx
    pop rbx
    ret

/* ---------------- program ------------------------------------------ */
.globl parse_program
parse_program:
    push rbx
    mov qword ptr [rip + g_tok_pos], 0
.Lpg_loop:
    call .p_cur
    mov rax, qword ptr [rax]
    cmp rax, TK_EOF+0
    je .Lpg_done
    call .p_cur
    cmp qword ptr [rax], TK_KW+0
    jne .Lpg_fn
    cmp qword ptr [rax + 8], KWS_STRUCT+0
    jne .Lpg_fn
    call parse_struct
    jmp .Lpg_loop
.Lpg_fn:
    mov rdi, KWFN+0
    call .p_expect_kw
    call parse_fn
    jmp .Lpg_loop
.Lpg_done:
    pop rbx
    ret

/* ---------------- fn declaration ----------------------------------- */
.globl parse_fn
parse_fn:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    call .p_cur
    cmp qword ptr [rax], TK_ID+0
    jne .Lperr
    mov r12, qword ptr [rax + 8]
    mov r13, qword ptr [rax + 16]
    call .p_next
    mov rax, qword ptr [rip + g_fn_count]
    cmp rax, FUNCMAX+0
    jae .Lperr
    imul rax, rax, FNSZ+0
    lea rcx, [rip + fn_buf]
    add rax, rcx
    mov r14, rax
    mov qword ptr [r14], r12
    mov qword ptr [r14 + 8], r13
    mov qword ptr [r14 + 16], 0
    mov qword ptr [r14 + 24], 0
    mov edi, 40
    call .p_expect_punct
.Lfn_param:
    call .p_cur
    cmp qword ptr [rax], TK_PUNCT+0
    jne .Lfn_pname
    cmp qword ptr [rax + 8], 41
    je .Lfn_params_end
.Lfn_pname:
    cmp qword ptr [rax], TK_ID+0
    jne .Lperr
    mov rbx, qword ptr [rax + 8]
    mov rdx, qword ptr [rax + 16]
    call .p_next
.Lfn_type:
    call .p_cur
    mov rcx, qword ptr [rax]
    cmp rcx, TK_ID+0
    je .Lfn_type_step
    cmp rcx, TK_PUNCT+0
    jne .Lfn_type_done
    mov rcx, qword ptr [rax + 8]
    cmp rcx, 91
    je .Lfn_type_step
    cmp rcx, 93
    je .Lfn_type_step
    cmp rcx, 38
    je .Lfn_type_step
    cmp rcx, 33
    je .Lfn_type_step
    cmp rcx, 63
    je .Lfn_type_step
    jmp .Lfn_type_done
.Lfn_type_step:
    call .p_next
    jmp .Lfn_type
.Lfn_type_done:
    mov rax, qword ptr [r14 + 16]
    cmp rax, 8
    jae .Lfn_pmax
    mov rcx, rax
    shl rcx, 4
    lea rcx, [r14 + 32 + rcx]
    mov qword ptr [rcx], rbx
    mov qword ptr [rcx + 8], rdx
    inc qword ptr [r14 + 16]
    call .p_cur
    cmp qword ptr [rax], TK_PUNCT+0
    jne .Lfn_param
    cmp qword ptr [rax + 8], 44
    jne .Lfn_param
    call .p_next
    jmp .Lfn_param
.Lfn_pmax:
    lea rdi, [rip + msg_parambig]
    call rt_error
.Lfn_params_end:
    call .p_next
.Lfn_ret:
    call .p_cur
    mov rcx, qword ptr [rax]
    cmp rcx, TK_EOF+0
    je .Lperr
    cmp rcx, TK_PUNCT+0
    jne .Lfn_ret_step
    cmp qword ptr [rax + 8], 123
    je .Lfn_body
.Lfn_ret_step:
    call .p_next
    jmp .Lfn_ret
.Lfn_body:
    call parse_block
    mov qword ptr [r14 + 24], rax
    inc qword ptr [rip + g_fn_count]
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

/* ---------------- struct declaration ------------------------------- */
parse_struct:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    sub rsp, 16
    mov qword ptr [rsp], 0
    call .p_next
    call .p_cur
    cmp qword ptr [rax], TK_ID+0
    jne .Lperr
    mov r12, qword ptr [rax + 8]
    mov r13, qword ptr [rax + 16]
    call .p_next
    mov rax, qword ptr [rip + g_struct_count]
    cmp rax, STRUCTMAX+0
    jae .Lperr
    imul rax, rax, STRUCTSZ+0
    lea rcx, [rip + struct_buf]
    add rax, rcx
    mov r14, rax
    mov qword ptr [r14], r12
    mov qword ptr [r14 + 8], r13
    mov qword ptr [r14 + 16], 0
    mov qword ptr [r14 + 24], 1
    mov qword ptr [r14 + 32], 0
    mov edi, 123
    call .p_expect_punct
.Lps_loop:
    call .p_cur
    cmp qword ptr [rax], TK_PUNCT+0
    jne .Lps_field
    cmp qword ptr [rax + 8], 125
    je .Lps_end
.Lps_field:
    cmp qword ptr [rax], TK_ID+0
    jne .Lperr
    mov r13, qword ptr [rax + 8]
    mov r15, qword ptr [rax + 16]
    call .p_next
    call .p_cur
    cmp qword ptr [rax], TK_PUNCT+0
    jne .Lps_plain_type
    cmp qword ptr [rax + 8], 91
    jne .Lps_plain_type
    call .p_next
    call .p_cur
    cmp qword ptr [rax], TK_PUNCT+0
    jne .Lperr
    cmp qword ptr [rax + 8], 93
    jne .Lperr
    call .p_next
    call .p_cur
    cmp qword ptr [rax], TK_ID+0
    jne .Lperr
    call .p_next
    mov r9, VT_ARR+0
    mov qword ptr [rsp], r9
    mov r10d, 8
    mov r11d, 8
    jmp .Lps_typed
.Lps_plain_type:
    cmp qword ptr [rax], TK_ID+0
    jne .Lperr
    mov rbx, qword ptr [rax + 8]
    mov rbp, qword ptr [rax + 16]
    call .p_next
    cmp rbp, 3
    jne .Lps_try_tag
    mov rdi, rbx
    lea rsi, [rip + ty_f64]
    mov edx, 3
    call rt_str_eq_len
    test rax, rax
    jnz .Lps_f64
.Lps_try_tag:
    mov rdi, rbx
    mov rsi, rbp
    call rt_type_tag
    cmp rax, -1
    je .Lps_nested
    mov r9, rax
    mov qword ptr [rsp], rax
    mov rdi, rax
    call rt_type_size_align
    mov r10, rax
    mov r11, rdx
    jmp .Lps_typed
.Lps_f64:
    mov r9d, VT_F64+0
    mov qword ptr [rsp], r9
    mov r10d, 8
    mov r11d, 8
    jmp .Lps_typed
.Lps_nested:
    mov rdi, rbx
    mov rsi, rbp
    call struct_find
    test rax, rax
    jz .Lperr
    lea rcx, [rip + struct_buf]
    sub rax, rcx
    mov rcx, STRUCTSZ+0
    xor edx, edx
    div rcx
    add rax, VT_OBJ_BASE+0
    mov r9, rax
    mov qword ptr [rsp], rax
    lea rcx, [rip + struct_buf]
    mov rax, r9
    sub rax, VT_OBJ_BASE+0
    imul rax, rax, STRUCTSZ+0
    add rcx, rax
    mov r10, qword ptr [rcx + 16]
    mov r11, qword ptr [rcx + 24]
.Lps_typed:
    mov rax, qword ptr [r14 + 16]
    lea rdx, [rax + r11 - 1]
    mov rcx, r11
    neg rcx
    and rdx, rcx
    mov rax, rdx
.Lps_off_ready:
    mov r8, rax
    mov rax, qword ptr [r14 + 32]
    imul rax, rax, FIELDSZ+0
    lea rcx, [r14 + 40 + rax]
    mov qword ptr [rcx], r13
    mov qword ptr [rcx + 8], r15
    mov qword ptr [rcx + 16], r8
    mov r9, qword ptr [rsp]
    mov qword ptr [rcx + 24], r9
    inc qword ptr [r14 + 32]
    add r8, r10
    mov qword ptr [r14 + 16], r8
    cmp r11, qword ptr [r14 + 24]
    jbe .Lps_align_done
    mov qword ptr [r14 + 24], r11
.Lps_align_done:
    jmp .Lps_loop
.Lps_end:
    call .p_next
    mov rax, qword ptr [r14 + 16]
    mov rcx, qword ptr [r14 + 24]
    lea rdx, [rax + rcx - 1]
    neg rcx
    and rdx, rcx
    mov qword ptr [r14 + 16], rdx
    inc qword ptr [rip + g_struct_count]
    add rsp, 16
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

/* ---------------- block: '{' stmt* '}' -> N_BLOCK ------------------ */
.globl parse_block
parse_block:
    push rbx
    push r12
    push r13
    mov edi, 123
    call .p_expect_punct
    xor r12d, r12d
    xor r13d, r13d
.Lbl_loop:
    call .p_cur
    mov rcx, qword ptr [rax]
    cmp rcx, TK_EOF+0
    je .Lperr
    cmp rcx, TK_PUNCT+0
    jne .Lbl_stmt
    cmp qword ptr [rax + 8], 125
    je .Lbl_end
.Lbl_stmt:
    call parse_stmt
    mov rbx, rax
    mov rdi, N_LIST+0
    call new_node
    mov qword ptr [rax + 8], rbx
    test r12, r12
    jnz .Lbl_append
    mov r12, rax
    mov r13, rax
    jmp .Lbl_loop
.Lbl_append:
    mov qword ptr [r13 + 16], rax
    mov r13, rax
    jmp .Lbl_loop
.Lbl_end:
    call .p_next
    mov rdi, N_BLOCK+0
    call new_node
    mov qword ptr [rax + 8], r12
    pop r13
    pop r12
    pop rbx
    ret

/* ---------------- one branch: block or single statement ----------- */
.globl parse_branch
parse_branch:
    push rbx
    call .p_cur
    mov rcx, qword ptr [rax]
    cmp rcx, TK_PUNCT+0
    jne .Lbr_single
    cmp qword ptr [rax + 8], 123
    je .Lbr_block
.Lbr_single:
    call parse_stmt
    mov rbx, rax
    mov rdi, N_LIST+0
    call new_node
    mov qword ptr [rax + 8], rbx
    mov rbx, rax
    mov rdi, N_BLOCK+0
    call new_node
    mov qword ptr [rax + 8], rbx
    pop rbx
    ret
.Lbr_block:
    call parse_block
    pop rbx
    ret

/* ---------------- statement --------------------------------------- */
.globl parse_stmt
parse_stmt:
    push rbx
    push r12
    push r13
    push r14
    sub rsp, 8
    call .p_cur
    mov rbx, rax
    mov rax, qword ptr [rbx]
    cmp rax, TK_KW+0
    je .Lst_kw
    cmp rax, TK_PUNCT+0
    jne .Lst_ident
    cmp qword ptr [rbx + 8], 123
    je .Lst_block
.Lst_ident:
    cmp qword ptr [rbx], TK_ID+0
    jne .Lst_expr
    mov rax, qword ptr [rip + g_tok_pos]
    inc rax
    cmp rax, qword ptr [rip + g_tok_count]
    jae .Lst_expr
    lea rax, [rax + rax*2]
    shl rax, 3
    lea rcx, [rip + tok_buf]
    add rax, rcx
    cmp qword ptr [rax], TK_ID+0
    je .Lst_vardecl_imm_zero
    cmp qword ptr [rax], TK_PUNCT+0
    jne .Lst_expr
    mov rax, qword ptr [rax + 8]
    cmp rax, P_DECL+0
    je .Lst_vardecl
    cmp rax, 61
    je .Lst_assign
    cmp rax, P_INC+0
    je .Lst_inc
    cmp rax, P_DEC+0
    je .Lst_dec
    jmp .Lst_expr
.Lst_kw:
    mov rax, qword ptr [rbx + 8]
    cmp rax, KWIF+0
    je .Lst_if
    cmp rax, KWFOR+0
    je .Lst_for
    cmp rax, KWRET+0
    je .Lst_return
    cmp rax, KWBREAK+0
    je .Lst_break
    cmp rax, KWCONT+0
    je .Lst_cont
    cmp rax, KWMUT+0
    je .Lst_vardecl_mut
    jmp .Lst_expr
.Lst_break:
    cmp qword ptr [rip + g_loop_depth], 0
    jne .Lst_br_ok
    lea rdi, [rip + msg_break_outside]
    call rt_error
.Lst_br_ok:
    call .p_next
    mov rdi, N_BREAK+0
    call new_node
    jmp .Lst_done
.Lst_cont:
    cmp qword ptr [rip + g_loop_depth], 0
    jne .Lst_ct_ok
    lea rdi, [rip + msg_cont_outside]
    call rt_error
.Lst_ct_ok:
    call .p_next
    mov rdi, N_CONT+0
    call new_node
    jmp .Lst_done
.Lst_block:
    call parse_block
    jmp .Lst_done
.Lst_vardecl_mut:
    call .p_next
    mov r12d, 1
    jmp .Lst_decl_body
.Lst_vardecl:
    xor r12d, r12d
    jmp .Lst_decl_body
.Lst_vardecl_imm_zero:
    xor r12d, r12d
.Lst_decl_body:
    call .p_cur
    cmp qword ptr [rax], TK_ID+0
    jne .Lperr
    mov r13, qword ptr [rax + 8]
    mov r14, qword ptr [rax + 16]
    call .p_next
    call .p_cur
    cmp qword ptr [rax], TK_ID+0
    je .Ldecl_type_zero
    cmp qword ptr [rax], TK_PUNCT+0
    jne .Lperr
    cmp qword ptr [rax + 8], 61
    je .Ldecl_eq
    mov edi, P_DECL+0
    call .p_expect_punct
    jmp .Ldecl_expr
.Ldecl_eq:
    call .p_next
.Ldecl_expr:
    call parse_expr
    mov rbx, rax
    jmp .Ldecl_wrap
.Ldecl_type_zero:
    mov rdi, qword ptr [rax + 8]
    mov rsi, qword ptr [rax + 16]
    call rt_type_tag
    test rax, rax
    js .Lperr
    mov qword ptr [rsp], rax
    call .p_next
    mov edi, N_ZERO+0
    call new_node
    mov rcx, qword ptr [rsp]
    mov qword ptr [rax + 8], rcx
    mov rbx, rax
.Ldecl_wrap:
    mov rdi, N_VARDECL+0
    call new_node
    mov qword ptr [rax + 8], r13
    mov qword ptr [rax + 16], r14
    mov qword ptr [rax + 24], rbx
    mov qword ptr [rax + 32], r12
    jmp .Lst_done
.Lst_assign:
    call .p_cur
    mov r13, qword ptr [rax + 8]
    mov r14, qword ptr [rax + 16]
    call .p_next
    call .p_next
    call parse_expr
    mov rbx, rax
    mov rdi, N_ASSIGN+0
    call new_node
    mov qword ptr [rax + 8], r13
    mov qword ptr [rax + 16], r14
    mov qword ptr [rax + 24], rbx
    jmp .Lst_done
.Lst_inc:
    call .p_cur
    mov r13, qword ptr [rax + 8]
    mov r14, qword ptr [rax + 16]
    call .p_next
    call .p_next
    mov rdi, N_INC+0
    call new_node
    mov qword ptr [rax + 8], r13
    mov qword ptr [rax + 16], r14
    mov qword ptr [rax + 24], 1
    jmp .Lst_done
.Lst_dec:
    call .p_cur
    mov r13, qword ptr [rax + 8]
    mov r14, qword ptr [rax + 16]
    call .p_next
    call .p_next
    mov rdi, N_INC+0
    call new_node
    mov qword ptr [rax + 8], r13
    mov qword ptr [rax + 16], r14
    mov qword ptr [rax + 24], -1
    jmp .Lst_done
.Lst_if:
    call .p_next
    mov edi, 40
    call .p_is_punct
    test rax, rax
    jz .Lst_if_noparen
    call .p_next
    call parse_expr
    mov r12, rax
    mov edi, 41
    call .p_is_punct
    test rax, rax
    jz .Lst_if_cond_done
    call .p_next
    jmp .Lst_if_cond_done
.Lst_if_noparen:
    call parse_expr
    mov r12, rax
.Lst_if_cond_done:
    call parse_branch
    mov r13, rax
    xor r14d, r14d
    call .p_cur
    cmp qword ptr [rax], TK_KW+0
    jne .Lst_if_end
    cmp qword ptr [rax + 8], KWELSE+0
    jne .Lst_if_end
    call .p_next
    call parse_branch
    mov r14, rax
.Lst_if_end:
    mov rdi, N_IF+0
    call new_node
    mov qword ptr [rax + 8], r12
    mov qword ptr [rax + 16], r13
    mov qword ptr [rax + 24], r14
    jmp .Lst_done
.Lst_for:
    call .p_next
    mov edi, 123
    call .p_is_punct
    test rax, rax
    jnz .Lst_for_inf
    call parse_stmt
    mov r12, rax
    cmp qword ptr [r12], N_VARDECL+0
    jne .Lst_for_init_done
    mov qword ptr [r12 + 32], 1
.Lst_for_init_done:
    mov edi, 59
    call .p_is_punct
    test rax, rax
    jz .Lst_for_while
    call .p_next
    call .p_cur
    cmp qword ptr [rax], TK_PUNCT+0
    jne .Lst_for_cond
    cmp qword ptr [rax + 8], 59
    je .Lst_for_cond_true
.Lst_for_cond:
    call parse_expr
    mov r13, rax
    jmp .Lst_for_cond_done
.Lst_for_cond_true:
    mov rdi, N_BOOL+0
    call new_node
    mov qword ptr [rax + 8], 1
    mov r13, rax
.Lst_for_cond_done:
    mov edi, 59
    call .p_expect_punct
    call parse_simple_stmt
    mov r14, rax
    jmp .Lst_for_body
.Lst_for_while:
    cmp qword ptr [r12], N_EXPR+0
    jne .Lst_for_bad
    mov r13, qword ptr [r12 + 8]
    xor r12d, r12d
    xor r14d, r14d
    jmp .Lst_for_body
.Lst_for_inf:
    xor r12d, r12d
    mov rdi, N_BOOL+0
    call new_node
    mov qword ptr [rax + 8], 1
    mov r13, rax
    xor r14d, r14d
.Lst_for_body:
    inc qword ptr [rip + g_loop_depth]
    call parse_block
    dec qword ptr [rip + g_loop_depth]
    mov rbx, rax
    mov rdi, N_FOR+0
    call new_node
    mov qword ptr [rax + 8], r12
    mov qword ptr [rax + 16], r13
    mov qword ptr [rax + 24], r14
    mov qword ptr [rax + 32], rbx
    jmp .Lst_done
.Lst_for_bad:
    lea rdi, [rip + msg_forform]
    call rt_error
.Lst_return:
    call .p_next
    xor r12d, r12d
    call .p_cur
    mov rcx, qword ptr [rax]
    cmp rcx, TK_EOF+0
    je .Lst_ret_node
    cmp rcx, TK_PUNCT+0
    jne .Lst_ret_expr
    cmp qword ptr [rax + 8], 125
    je .Lst_ret_node
.Lst_ret_expr:
    call parse_expr
    mov r12, rax
.Lst_ret_node:
    mov rdi, N_RETURN+0
    call new_node
    mov qword ptr [rax + 8], r12
    jmp .Lst_done
.Lst_expr:
    call parse_expr
    mov rbx, rax
    mov edi, 61
    call .p_is_punct
    test rax, rax
    jz .Lst_plain_expr
    call .p_next
    call parse_expr
    mov rdx, rax
    mov rdi, N_SET+0
    call new_node
    mov qword ptr [rax + 8], rbx
    mov qword ptr [rax + 16], rdx
    jmp .Lst_done
.Lst_plain_expr:
    mov rdi, N_EXPR+0
    call new_node
    mov qword ptr [rax + 8], rbx
.Lst_done:
    add rsp, 8
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

/* ---------------- simple statement (for post, etc) ---------------- */
.globl parse_simple_stmt
parse_simple_stmt:
    push r12
    push r13
    push r14
    call .p_cur
    mov rax, qword ptr [rax]
    cmp rax, TK_ID+0
    jne .Lss_expr
    mov rax, qword ptr [rip + g_tok_pos]
    inc rax
    cmp rax, qword ptr [rip + g_tok_count]
    jae .Lss_expr
    lea rax, [rax + rax*2]
    shl rax, 3
    lea rcx, [rip + tok_buf]
    add rax, rcx
    cmp qword ptr [rax], TK_PUNCT+0
    jne .Lss_expr
    cmp qword ptr [rax + 8], 61
    je .Lss_assign
    cmp qword ptr [rax + 8], P_INC+0
    je .Lss_postinc
    cmp qword ptr [rax + 8], P_DEC+0
    je .Lss_postdec
    jmp .Lss_expr
.Lss_assign:
    call .p_cur
    mov r12, qword ptr [rax + 8]
    mov r13, qword ptr [rax + 16]
    call .p_next
    call .p_next
    call parse_expr
    mov r14, rax
    mov rdi, N_ASSIGN+0
    call new_node
    mov qword ptr [rax + 8], r12
    mov qword ptr [rax + 16], r13
    mov qword ptr [rax + 24], r14
    pop r14
    pop r13
    pop r12
    ret
.Lss_postinc:
    mov r12d, 43
    jmp .Lss_post
.Lss_postdec:
    mov r12d, 45
.Lss_post:
    /* i++ / i-- in a for-post: rewrite to i = i + 1 / i = i - 1 */
    call .p_cur
    mov r13, qword ptr [rax + 8]
    mov r14, qword ptr [rax + 16]
    mov rdi, N_VAR+0
    call new_node
    mov qword ptr [rax + 8], r13
    mov qword ptr [rax + 16], r14
    push rax
    mov rdi, N_INT+0
    call new_node
    mov qword ptr [rax + 8], 1
    mov rdx, rax
    pop rsi
    mov rdi, r12
    call .mk_bin
    mov rbx, rax
    mov rdi, N_ASSIGN+0
    call new_node
    mov qword ptr [rax + 8], r13
    mov qword ptr [rax + 16], r14
    mov qword ptr [rax + 24], rbx
    call .p_next
    call .p_next
    pop r14
    pop r13
    pop r12
    ret
.Lss_expr:
    call parse_expr
    mov r12, rax
    mov rdi, N_EXPR+0
    call new_node
    mov qword ptr [rax + 8], r12
    pop r14
    pop r13
    pop r12
    ret

/* ---------------- expressions: precedence ladder ------------------ */
.globl parse_expr
parse_expr:
    jmp parse_or

parse_or:
    push r12
    call parse_and
    mov r12, rax
.Lor_loop:
    mov edi, P_OR+0
    call .p_is_punct
    test rax, rax
    jz .Lor_done
    call .p_next
    call parse_and
    mov rdx, rax
    mov rdi, P_OR+0
    mov rsi, r12
    call .mk_bin
    mov r12, rax
    jmp .Lor_loop
.Lor_done:
    mov rax, r12
    pop r12
    ret

parse_and:
    push r12
    call parse_cmp
    mov r12, rax
.Lan_loop:
    mov edi, P_AND+0
    call .p_is_punct
    test rax, rax
    jz .Lan_done
    call .p_next
    call parse_cmp
    mov rdx, rax
    mov rdi, P_AND+0
    mov rsi, r12
    call .mk_bin
    mov r12, rax
    jmp .Lan_loop
.Lan_done:
    mov rax, r12
    pop r12
    ret

parse_cmp:
    push r12
    push r13
    call parse_add
    mov r12, rax
.Lcp_loop:
    xor r13d, r13d
    mov edi, P_EQ+0
    call .p_is_punct
    test rax, rax
    jnz .Lcp_hit
    mov edi, P_NE+0
    call .p_is_punct
    test rax, rax
    jnz .Lcp_hit
    mov edi, 60
    call .p_is_punct
    test rax, rax
    jnz .Lcp_hit
    mov edi, 62
    call .p_is_punct
    test rax, rax
    jnz .Lcp_hit
    mov edi, P_LE+0
    call .p_is_punct
    test rax, rax
    jnz .Lcp_hit
    mov edi, P_GE+0
    call .p_is_punct
    test rax, rax
    jz .Lcp_done
.Lcp_hit:
    call .p_val
    mov r13, rax
    call .p_next
    call parse_add
    mov rdx, rax
    mov rdi, r13
    mov rsi, r12
    call .mk_bin
    mov r12, rax
    jmp .Lcp_loop
.Lcp_done:
    mov rax, r12
    pop r13
    pop r12
    ret

parse_add:
    push rbx
    push r12
    call parse_mul
    mov r12, rax
.Lad_loop:
    mov edi, 43
    call .p_is_punct
    test rax, rax
    jnz .Lad_hit
    mov edi, 45
    call .p_is_punct
    test rax, rax
    jz .Lad_done
.Lad_hit:
    call .p_val
    mov rbx, rax
    call .p_next
    call parse_mul
    mov rdx, rax
    mov rdi, rbx
    mov rsi, r12
    call .mk_bin
    mov r12, rax
    jmp .Lad_loop
.Lad_done:
    mov rax, r12
    pop r12
    pop rbx
    ret

parse_mul:
    push rbx
    push r12
    call parse_unary
    mov r12, rax
.Lml_loop:
    mov edi, 42
    call .p_is_punct
    test rax, rax
    jnz .Lml_hit
    mov edi, 47
    call .p_is_punct
    test rax, rax
    jnz .Lml_hit
    mov edi, 37
    call .p_is_punct
    test rax, rax
    jz .Lml_done
.Lml_hit:
    call .p_val
    mov rbx, rax
    call .p_next
    call parse_unary
    mov rdx, rax
    mov rdi, rbx
    mov rsi, r12
    call .mk_bin
    mov r12, rax
    jmp .Lml_loop
.Lml_done:
    mov rax, r12
    pop r12
    pop rbx
    ret

parse_unary:
    push rbx
    push r12
    mov edi, 45
    call .p_is_punct
    test rax, rax
    jnz .Lun_neg
    mov edi, 33
    call .p_is_punct
    test rax, rax
    jnz .Lun_not
    call parse_postfix
    pop r12
    pop rbx
    ret
.Lun_neg:
    mov ebx, 45
    jmp .Lun_build
.Lun_not:
    mov ebx, 33
.Lun_build:
    call .p_next
    call parse_unary
    mov r12, rax
    mov rdi, N_UN+0
    call new_node
    mov qword ptr [rax + 8], rbx
    mov qword ptr [rax + 16], r12
    pop r12
    pop rbx
    ret

parse_postfix:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    call parse_primary
    mov r12, rax
.Lpf_loop:
    mov edi, 46
    call .p_is_punct
    test rax, rax
    jnz .Lpf_dot
    mov edi, 91
    call .p_is_punct
    test rax, rax
    jnz .Lpf_index
    jmp .Lpf_done
.Lpf_dot:
    call .p_next
    call .p_cur
    cmp qword ptr [rax], TK_ID+0
    jne .Lperr
    mov r13, qword ptr [rax + 8]
    mov r14, qword ptr [rax + 16]
    call .p_next
    cmp r14, 3
    jne .Lpf_not_len
    mov rdi, r13
    lea rsi, [rip + name_len]
    mov edx, 3
    call rt_str_eq_len
    test rax, rax
    jz .Lpf_not_len
    mov rdi, N_LEN+0
    call new_node
    mov qword ptr [rax + 8], r12
    mov r12, rax
    jmp .Lpf_loop
.Lpf_not_len:
    cmp r14, 4
    jne .Lpf_field
    mov rdi, r13
    lea rsi, [rip + name_push]
    mov edx, 4
    call rt_str_eq_len
    test rax, rax
    jz .Lpf_field
    mov edi, 40
    call .p_expect_punct
    call parse_expr
    mov rbx, rax
    mov edi, 41
    call .p_expect_punct
    mov rdi, N_PUSH+0
    call new_node
    mov qword ptr [rax + 8], r12
    mov qword ptr [rax + 16], rbx
    mov r12, rax
    jmp .Lpf_loop
.Lpf_field:
    mov rdi, N_FIELD+0
    call new_node
    mov qword ptr [rax + 8], r12
    mov qword ptr [rax + 16], r13
    mov qword ptr [rax + 24], r14
    mov r12, rax
    jmp .Lpf_loop
.Lpf_index:
    call .p_next
    call parse_expr
    mov rbx, rax
    mov edi, 93
    call .p_expect_punct
    mov rdi, N_INDEX+0
    call new_node
    mov qword ptr [rax + 8], r12
    mov qword ptr [rax + 16], rbx
    mov r12, rax
    jmp .Lpf_loop
.Lpf_done:
    mov rax, r12
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

parse_primary:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 24
    call .p_cur
    mov rbx, rax
    mov rax, qword ptr [rbx]
    cmp rax, TK_INT+0
    je .Lpr_int
    cmp rax, TK_STR+0
    je .Lpr_str
    cmp rax, TK_KW+0
    je .Lpr_bool
    cmp rax, TK_ID+0
    je .Lpr_id
    cmp rax, TK_PUNCT+0
    jne .Lperr
    cmp qword ptr [rbx + 8], 40
    jne .Lpr_array_chk
    call .p_next
    call parse_expr
    mov r12, rax
    mov edi, 41
    call .p_expect_punct
    mov rax, r12
    jmp .Lpr_done
.Lpr_array_chk:
    cmp qword ptr [rbx + 8], 91
    jne .Lperr
.Lpr_array:
    call .p_next
    xor ebx, ebx
    xor r14d, r14d
.Lpr_el_loop:
    call .p_cur
    cmp qword ptr [rax], TK_PUNCT+0
    jne .Lpr_el_expr
    cmp qword ptr [rax + 8], 93
    je .Lpr_arr_end
.Lpr_el_expr:
    call parse_expr
    mov rdx, rax
    mov rdi, N_LIST+0
    call new_node
    mov qword ptr [rax + 8], rdx
    test rbx, rbx
    jnz .Lpr_el_append
    mov rbx, rax
    mov r14, rax
    jmp .Lpr_el_next
.Lpr_el_append:
    mov qword ptr [r14 + 16], rax
    mov r14, rax
.Lpr_el_next:
    mov edi, 44
    call .p_is_punct
    test rax, rax
    jz .Lpr_el_loop
    call .p_next
    jmp .Lpr_el_loop
.Lpr_arr_end:
    call .p_next
    mov rdi, N_ARRAY+0
    call new_node
    mov qword ptr [rax + 8], rbx
    jmp .Lpr_done
.Lpr_int:
    mov r12, qword ptr [rbx + 8]
    call .p_next
    call .p_cur
    cmp qword ptr [rax], TK_PUNCT+0
    jne .Lpr_int_node
    cmp qword ptr [rax + 8], 46
    jne .Lpr_int_node
    mov r15, qword ptr [rip + g_tok_pos]
    call .p_next
    call .p_cur
    cmp qword ptr [rax], TK_INT+0
    jne .Lpr_int_restore
    mov r13, qword ptr [rax + 8]
    mov r14, qword ptr [rax + 16]
    call .p_next
    mov rdi, N_FLOAT+0
    call new_node
    mov qword ptr [rax + 8], r12
    mov qword ptr [rax + 16], r13
    mov qword ptr [rax + 24], r14
    jmp .Lpr_done
.Lpr_int_restore:
    mov qword ptr [rip + g_tok_pos], r15
.Lpr_int_node:
    mov rdi, N_INT+0
    call new_node
    mov qword ptr [rax + 8], r12
    jmp .Lpr_done
.Lpr_str:
    mov r12, qword ptr [rbx + 8]
    mov r13, qword ptr [rbx + 16]
    call .p_next
    mov rdi, N_STR+0
    call new_node
    mov qword ptr [rax + 8], r12
    mov qword ptr [rax + 16], r13
    jmp .Lpr_done
.Lpr_bool:
    mov r12, qword ptr [rbx + 8]
    cmp r12, KWTRUE+0
    je .Lpr_true
    cmp r12, KWFALSE+0
    jne .Lperr
    xor r12d, r12d
    jmp .Lpr_bool_node
.Lpr_true:
    mov r12d, 1
.Lpr_bool_node:
    call .p_next
    mov rdi, N_BOOL+0
    call new_node
    mov qword ptr [rax + 8], r12
    jmp .Lpr_done
.Lpr_id:
    mov r12, qword ptr [rbx + 8]
    mov r13, qword ptr [rbx + 16]
    call .p_next
    mov edi, 123
    call .p_is_punct
    test rax, rax
    jz .Lpr_not_struct
    mov rdi, r12
    mov rsi, r13
    call struct_find
    test rax, rax
    jnz .Lpr_structlit
.Lpr_not_struct:
    mov edi, 40
    call .p_is_punct
    test rax, rax
    jz .Lpr_var
    call .p_next
    xor ebx, ebx
    xor r14d, r14d
    xor r15d, r15d
.Lpr_arg_loop:
    call .p_cur
    cmp qword ptr [rax], TK_PUNCT+0
    jne .Lpr_arg_expr
    cmp qword ptr [rax + 8], 41
    je .Lpr_args_end
.Lpr_arg_expr:
    call parse_expr
    mov rdx, rax
    mov rdi, N_LIST+0
    call new_node
    mov qword ptr [rax + 8], rdx
    test rbx, rbx
    jnz .Lpr_arg_append
    mov rbx, rax
    mov r14, rax
    jmp .Lpr_arg_next
.Lpr_arg_append:
    mov qword ptr [r14 + 16], rax
    mov r14, rax
.Lpr_arg_next:
    inc r15
    cmp r15, 8
    jae .Lpr_arg_max
    mov edi, 44
    call .p_is_punct
    test rax, rax
    jz .Lpr_arg_loop
    call .p_next
    jmp .Lpr_arg_loop
.Lpr_arg_max:
    lea rdi, [rip + msg_parambig]
    call rt_error
.Lpr_args_end:
    call .p_next
    mov rdi, N_CALL+0
    call new_node
    mov qword ptr [rax + 8], r12
    mov qword ptr [rax + 16], r13
    mov qword ptr [rax + 24], rbx
    mov qword ptr [rax + 32], r15
    jmp .Lpr_done
.Lpr_structlit:
    call .p_next
    xor ebx, ebx
    xor r14d, r14d
.Lpr_si_loop:
    call .p_cur
    cmp qword ptr [rax], TK_PUNCT+0
    jne .Lpr_si_field
    cmp qword ptr [rax + 8], 125
    je .Lpr_si_end
.Lpr_si_field:
    cmp qword ptr [rax], TK_ID+0
    jne .Lperr
    mov r15, qword ptr [rax + 8]
    mov rcx, qword ptr [rax + 16]
    mov qword ptr [rsp], rcx
    call .p_next
    mov edi, 58
    call .p_expect_punct
    call parse_expr
    mov rdx, rax
    mov rdi, N_FINIT+0
    call new_node
    mov qword ptr [rax + 8], r15
    mov rcx, qword ptr [rsp]
    mov qword ptr [rax + 16], rcx
    mov qword ptr [rax + 24], rdx
    test rbx, rbx
    jnz .Lpr_si_append
    mov rbx, rax
    mov r14, rax
    jmp .Lpr_si_next
.Lpr_si_append:
    mov qword ptr [r14 + 32], rax
    mov r14, rax
.Lpr_si_next:
    mov edi, 44
    call .p_is_punct
    test rax, rax
    jz .Lpr_si_loop
    call .p_next
    jmp .Lpr_si_loop
.Lpr_si_end:
    call .p_next
    mov rdi, N_STRUCT+0
    call new_node
    mov qword ptr [rax + 8], r12
    mov qword ptr [rax + 16], r13
    mov qword ptr [rax + 24], rbx
    jmp .Lpr_done

.Lpr_var:
    mov rdi, N_VAR+0
    call new_node
    mov qword ptr [rax + 8], r12
    mov qword ptr [rax + 16], r13
    jmp .Lpr_done
.Lpr_done:
    add rsp, 24
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

.section .note.GNU-stack,"",@progbits
