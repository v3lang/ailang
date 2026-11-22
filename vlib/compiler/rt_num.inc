/* =====================================================================
 * V 0.0.1 -- numeric tags, casts, promotion, f64 helpers
 *   included by rt.s; shared by interpreter, AOT and vgen output.
 * ===================================================================== */
.section .rodata
.n_f_one:       .double 1.0
.n_f_half:      .double 0.5
.n_f_million:   .double 1000000.0
.n_f_p10:
    .double 1.0, 10.0, 100.0, 1000.0, 10000.0, 100000.0
    .double 1000000.0, 10000000.0, 100000000.0, 1000000000.0
    .double 10000000000.0, 100000000000.0, 1000000000000.0
    .double 10000000000000.0, 100000000000000.0, 1000000000000000.0
    .double 10000000000000000.0, 100000000000000000.0
.n_nan:         .asciz "nan"
.n_inf:         .asciz "inf"
.n_ninf:        .asciz "-inf"
.n_zero:        .asciz "0"
.n_t_int:       .asciz "int"
.n_t_i8:        .asciz "i8"
.n_t_i16:       .asciz "i16"
.n_t_i32:       .asciz "i32"
.n_t_i64:       .asciz "i64"
.n_t_u8:        .asciz "u8"
.n_t_u16:       .asciz "u16"
.n_t_u32:       .asciz "u32"
.n_t_u64:       .asciz "u64"
.n_t_f32:       .asciz "f32"
.n_t_f64:       .asciz "f64"
.n_t_byte:      .asciz "byte"
.n_t_rune:      .asciz "rune"
.n_t_bool:      .asciz "bool"
.n_t_string:    .asciz "string"
.n_type_tab:
    .quad .n_t_int, .n_t_i8, .n_t_i16, .n_t_i32, .n_t_i64
    .quad .n_t_u8, .n_t_u16, .n_t_u32, .n_t_u64
    .quad .n_t_f32, .n_t_f64, .n_t_byte, .n_t_rune
    .quad .n_t_bool, .n_t_string
.n_type_tags:
    .byte 0, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 14, 12, 2, 1
.n_type_lens:
    .byte 3, 2, 3, 3, 3, 2, 3, 3, 3, 3, 3, 4, 4, 4, 6
.equ .n_type_count, 15
/* width by tag (0..19) */
.n_width:
    .byte 0,0,0,0,0,0,0,0,0,0
    .byte 1,2,4,8
    .byte 1,2,4,8
    .byte 8,8

.text

/* rdi=tag -> rax=1 numeric */
.globl rt_is_num
rt_is_num:
    xor eax, eax
    test rdi, rdi
    jz .Ln_isnum_yes
    cmp rdi, VT_I8+0
    jb .Ln_isnum_ret
    cmp rdi, VT_NUM_END+0
    jae .Ln_isnum_ret
.Ln_isnum_yes:
    mov eax, 1
.Ln_isnum_ret:
    ret

/* rdi=tag -> rax=1 float */
.globl rt_is_float
rt_is_float:
    xor eax, eax
    cmp rdi, VT_F32+0
    je .Ln_isf_yes
    cmp rdi, VT_F64+0
    jne .Ln_isf_ret
.Ln_isf_yes:
    mov eax, 1
.Ln_isf_ret:
    ret

/* rdi=tag -> rax=1 unsigned */
.globl rt_is_unsigned
rt_is_unsigned:
    xor eax, eax
    cmp rdi, VT_U8+0
    jb .Ln_isu_ret
    cmp rdi, VT_U64+0
    ja .Ln_isu_ret
    mov eax, 1
.Ln_isu_ret:
    ret


/* rdi=name ptr rsi=len -> rax=type tag, -1 if not a type name */
.globl rt_type_tag
rt_type_tag:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13, rsi
    lea rbx, [rip + .n_type_tab]
    lea r14, [rip + .n_type_tags]
    lea r10, [rip + .n_type_lens]
    mov r15d, 15
.Ln_tt_loop:
    mov rdi, r12
    mov rsi, qword ptr [rbx]
    mov rdx, r13
    cmp dl, byte ptr [r10]
    jne .Ln_tt_next
    call rt_str_eq_len
    test rax, rax
    jnz .Ln_tt_hit
.Ln_tt_next:
    add rbx, 8
    inc r14
    inc r10
    dec r15d
    jnz .Ln_tt_loop
    mov rax, -1
    jmp .Ln_tt_ret
.Ln_tt_hit:
    movzx eax, byte ptr [r14]
.Ln_tt_ret:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

/* rdi=tag rsi=value -> rax=value; errors on range violation */
.globl rt_int_check
rt_int_check:
    cmp rdi, VT_I8+0
    je .Ln_ic_i8
    cmp rdi, VT_I16+0
    je .Ln_ic_i16
    cmp rdi, VT_I32+0
    je .Ln_ic_i32
    cmp rdi, VT_U8+0
    je .Ln_ic_u8
    cmp rdi, VT_U16+0
    je .Ln_ic_u16
    cmp rdi, VT_U32+0
    je .Ln_ic_u32
    mov rax, rsi
    ret
.Ln_ic_i8:
    cmp rsi, 127
    jg .Ln_ic_bad
    cmp rsi, -128
    jl .Ln_ic_bad
    mov rax, rsi
    ret
.Ln_ic_i16:
    cmp rsi, 32767
    jg .Ln_ic_bad
    cmp rsi, -32768
    jl .Ln_ic_bad
    mov rax, rsi
    ret
.Ln_ic_i32:
    mov rcx, 2147483647
    cmp rsi, rcx
    jg .Ln_ic_bad
    mov rcx, -2147483648
    cmp rsi, rcx
    jl .Ln_ic_bad
    mov rax, rsi
    ret
.Ln_ic_u8:
    test rsi, rsi
    js .Ln_ic_bad
    cmp rsi, 255
    ja .Ln_ic_bad
    mov rax, rsi
    ret
.Ln_ic_u16:
    test rsi, rsi
    js .Ln_ic_bad
    mov rcx, 65535
    cmp rsi, rcx
    ja .Ln_ic_bad
    mov rax, rsi
    ret
.Ln_ic_u32:
    test rsi, rsi
    js .Ln_ic_bad
    mov rcx, 4294967295
    cmp rsi, rcx
    ja .Ln_ic_bad
    mov rax, rsi
    ret
.Ln_ic_bad:
    lea rdi, [rip + msg_overflow]
    call rt_error

/* rdi=ltag rsi=rtag -> rax=promoted integer/float tag */
.globl rt_num_promote
rt_num_promote:
    cmp rdi, VT_F32+0
    jae .Ln_np_f
    cmp rsi, VT_F32+0
    jae .Ln_np_f
    lea rcx, [rip + .n_width]
    movzx r8d, byte ptr [rcx + rdi]
    movzx r9d, byte ptr [rcx + rsi]
    test rdi, rdi
    jz .Ln_np_lzero
    test rsi, rsi
    jz .Ln_np_rzero
    cmp r8d, r9d
    jae .Ln_np_wl
    mov r8d, r9d
    jmp .Ln_np_w
.Ln_np_wl:
    mov r9d, r8d
.Ln_np_w:
    /* signedness: 0 or 10..13 = signed, 14..17 = unsigned */
    xor r10d, r10d
    cmp rdi, VT_I64+0
    jbe .Ln_np_ls
    mov r10d, 1
.Ln_np_ls:
    xor r11d, r11d
    cmp rsi, VT_I64+0
    jbe .Ln_np_rs
    mov r11d, 1
.Ln_np_rs:
    cmp r10d, r11d
    jne .Ln_np_mixed
    test r10d, r10d
    jz .Ln_np_signed
    /* unsigned same sign */
    cmp r8d, 1
    je .Ln_np_u1
    cmp r8d, 2
    je .Ln_np_u2
    cmp r8d, 4
    je .Ln_np_u4
    mov eax, VT_U64+0
    ret
.Ln_np_u1:
    mov eax, VT_U8+0
    ret
.Ln_np_u2:
    mov eax, VT_U16+0
    ret
.Ln_np_u4:
    mov eax, VT_U32+0
    ret
.Ln_np_signed:
    cmp r8d, 1
    je .Ln_np_i1
    cmp r8d, 2
    je .Ln_np_i2
    cmp r8d, 4
    je .Ln_np_i4
    mov eax, VT_I64+0
    ret
.Ln_np_i1:
    mov eax, VT_I8+0
    ret
.Ln_np_i2:
    mov eax, VT_I16+0
    ret
.Ln_np_i4:
    mov eax, VT_I32+0
    ret
.Ln_np_mixed:
    cmp r8d, 1
    je .Ln_np_m1
    cmp r8d, 2
    je .Ln_np_m2
    cmp r8d, 4
    je .Ln_np_m4
    mov eax, VT_I64+0
    ret
.Ln_np_m1:
    mov eax, VT_I16+0
    ret
.Ln_np_m2:
    mov eax, VT_I32+0
    ret
.Ln_np_m4:
    mov eax, VT_I64+0
    ret
.Ln_np_lzero:
    test rsi, rsi
    jz .Ln_np_zero
    cmp rsi, VT_U64+0
    je .Ln_np_u64only
    xor eax, eax
    ret
.Ln_np_rzero:
    cmp rdi, VT_U64+0
    je .Ln_np_u64only
    xor eax, eax
    ret
.Ln_np_zero:
    xor eax, eax
    ret
.Ln_np_u64only:
    mov eax, VT_U64+0
    ret
.Ln_np_f:
    mov eax, VT_F64+0
    ret

/* rdi=int tag rsi=value -> xmm0(double) */
.globl rt_int_to_f64
rt_int_to_f64:
    cmp rdi, VT_U8+0
    jb .Ln_i2f_signed
    cmp rdi, VT_U64+0
    ja .Ln_i2f_signed
    test rsi, rsi
    jns .Ln_i2f_signed
    mov rax, rsi
    shr rax, 1
    cvtsi2sd xmm0, rax
    addsd xmm0, xmm0
    test rsi, 1
    jz .Ln_i2f_ret
    addsd xmm0, qword ptr [rip + .n_f_one]
.Ln_i2f_ret:
    ret
.Ln_i2f_signed:
    cvtsi2sd xmm0, rsi
    ret

/* rsi=double bits -> rax=truncated int */
.globl rt_f64_to_int
rt_f64_to_int:
    movq xmm0, rsi
    cvttsd2si rax, xmm0
    ret

/* rdi=new tag rsi=old tag rdx=data -> rax=new data */
.globl rt_cast
rt_cast:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    cmp rbx, r12
    je .Ln_cast_same
    cmp rbx, VT_BOOL+0
    je .Ln_cast_bool
    cmp rbx, VT_STR+0
    je .Ln_cast_str
    cmp rbx, VT_F32+0
    je .Ln_cast_float
    cmp rbx, VT_F64+0
    je .Ln_cast_float
    cmp rbx, VT_NUM_END+0
    jae .Ln_cast_bad
    cmp r12, VT_NUM_END+0
    jae .Ln_cast_bad
    cmp r12, VT_F32+0
    jae .Ln_cast_from_float
    mov rax, r13
    jmp .Ln_cast_check
.Ln_cast_from_float:
    mov rsi, r13
    call rt_f64_to_int
    jmp .Ln_cast_check
.Ln_cast_check:
    mov rdi, rbx
    mov rsi, rax
    call rt_int_check
    jmp .Ln_cast_ret
.Ln_cast_float:
    cmp r12, VT_F32+0
    jae .Ln_cast_f2f
    mov rdi, r12
    mov rsi, r13
    call rt_int_to_f64
    jmp .Ln_cast_finish
.Ln_cast_f2f:
    movq xmm0, r13
.Ln_cast_finish:
    cmp rbx, VT_F32+0
    jne .Ln_cast_f64out
    cvtsd2ss xmm1, xmm0
    cvtss2sd xmm0, xmm1
.Ln_cast_f64out:
    movq rax, xmm0
    jmp .Ln_cast_ret
.Ln_cast_bool:
    cmp r12, VT_INT+0
    je .Ln_cast_bool_int
    cmp r12, VT_BOOL+0
    je .Ln_cast_same
    jmp .Ln_cast_bad
.Ln_cast_bool_int:
    cmp r13, 0
    je .Ln_cast_same
    cmp r13, 1
    jne .Ln_cast_bad
    jmp .Ln_cast_same
.Ln_cast_str:
    mov rdi, r12
    mov rsi, r13
    call rt_value_str
    jmp .Ln_cast_ret
.Ln_cast_same:
    mov rax, r13
    jmp .Ln_cast_ret
.Ln_cast_bad:
    lea rdi, [rip + msg_type]
    call rt_error
.Ln_cast_ret:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

/* rdi=tag rsi=data -> rax=tag rdx=data; unary - */
.globl rt_num_neg
rt_num_neg:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    cmp rbx, VT_F32+0
    jb .Ln_neg_int
    mov rax, r12
    mov rcx, 0x8000000000000000
    xor rax, rcx
    mov rdx, rax
    mov rax, rbx
    jmp .Ln_neg_ret
.Ln_neg_int:
    mov rdi, rbx
    call rt_is_unsigned
    test rax, rax
    jz .Ln_neg_signed
    test r12, r12
    jz .Ln_neg_zero
    lea rdi, [rip + msg_overflow]
    call rt_error
.Ln_neg_zero:
    xor edx, edx
    mov rax, rbx
    jmp .Ln_neg_ret
.Ln_neg_signed:
    mov rax, r12
    neg rax
    mov rdi, rbx
    mov rsi, rax
    call rt_int_check
    mov rdx, rax
    mov rax, rbx
.Ln_neg_ret:
    pop r13
    pop r12
    pop rbx
    ret

/* rdi=intpart rsi=frac rdx=digits -> rax=double bits */
.globl rt_f64_make
rt_f64_make:
    cvtsi2sd xmm0, rdi
    test rdx, rdx
    jz .Ln_fmk_ret
    cmp rdx, 18
    ja .Ln_fmk_bad
    cvtsi2sd xmm1, rsi
    lea rcx, [rip + .n_f_p10]
    movsd xmm2, qword ptr [rcx + rdx*8]
    divsd xmm1, xmm2
    addsd xmm0, xmm1
.Ln_fmk_ret:
    movq rax, xmm0
    ret
.Ln_fmk_bad:
    lea rdi, [rip + msg_overflow]
    call rt_error

/* rdi=double bits -> rax=string */
.globl rt_f64_str
rt_f64_str:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    sub rsp, 8
    mov r12, rdi
    xor r13d, r13d
    test r12, r12
    jns .Ln_fs_abs
    mov r13d, 1
    mov rax, 0x8000000000000000
    xor r12, rax
.Ln_fs_abs:
    mov rax, r12
    shr rax, 52
    and eax, 0x7ff
    cmp eax, 0x7ff
    je .Ln_fs_special
    movq xmm0, r12
    cvttsd2si rax, xmm0
    mov rcx, 0x8000000000000000
    cmp rax, rcx
    je .Ln_fs_huge
    mov r14, rax
    cvtsi2sd xmm1, rax
    subsd xmm0, xmm1
    mulsd xmm0, qword ptr [rip + .n_f_million]
    cvtsd2si rcx, xmm0
    cmp rcx, 1000000
    jl .Ln_fs_fracok
    xor ecx, ecx
    inc r14
.Ln_fs_fracok:
    mov r10, rcx
    mov rdi, r14
    call rt_itoa
    mov r15, rax
    mov rdi, rax
    call rt_strlen
    mov rbp, rax
    lea rdi, [rbp + 8]
    test r13, r13
    jz .Ln_fs_alloc
    inc rdi
.Ln_fs_alloc:
    call rt_alloc
    mov rbx, rax
    mov rdi, rbx
    test r13, r13
    jz .Ln_fs_copy
    mov byte ptr [rdi], 45
    inc rdi
.Ln_fs_copy:
    mov rsi, r15
    mov rcx, rbp
    rep movsb
    mov byte ptr [rdi], 46
    inc rdi
    mov r8d, 100000
    mov r9d, 6
.Ln_fs_digit:
    mov eax, r10d
    xor edx, edx
    div r8d
    add al, 48
    mov byte ptr [rdi], al
    inc rdi
    mov r10d, edx
    mov eax, r8d
    xor edx, edx
    mov ecx, 10
    div ecx
    mov r8d, eax
    dec r9d
    jnz .Ln_fs_digit
    mov rax, rdi
    dec rax
    mov ecx, 6
.Ln_fs_trim:
    cmp byte ptr [rax], 48
    jne .Ln_fs_trim_done
    cmp ecx, 1
    je .Ln_fs_trim_done
    dec rax
    dec ecx
    jmp .Ln_fs_trim
.Ln_fs_trim_done:
    inc rax
    mov byte ptr [rax], 0
    mov rax, rbx
    jmp .Ln_fs_ret
.Ln_fs_special:
    test r12, r12
    jz .Ln_fs_zero
    lea rax, [rip + .n_nan]
    test r13, r13
    jz .Ln_fs_ret
    lea rax, [rip + .n_ninf]
    jmp .Ln_fs_ret
.Ln_fs_zero:
    lea rax, [rip + .n_zero]
    jmp .Ln_fs_ret
.Ln_fs_huge:
    test r13, r13
    jz .Ln_fs_inf
    lea rax, [rip + .n_ninf]
    jmp .Ln_fs_ret
.Ln_fs_inf:
    lea rax, [rip + .n_inf]
.Ln_fs_ret:
    add rsp, 8
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

/* rdi=tag -> rax=tag rdx=data; zero value for a scalar type */
.globl rt_value_zero
rt_value_zero:
    cmp rdi, VT_STR+0
    je .Ln_zero_str
    cmp rdi, VT_INT+0
    je .Ln_zero_scalar
    cmp rdi, VT_BOOL+0
    je .Ln_zero_scalar
    cmp rdi, VT_I8+0
    jb .Ln_zero_bad
    cmp rdi, VT_F64+0
    ja .Ln_zero_bad
.Ln_zero_scalar:
    mov rax, rdi
    xor edx, edx
    ret
.Ln_zero_str:
    mov rdi, 1
    call rt_alloc
    mov byte ptr [rax], 0
    mov rdx, rax
    mov eax, VT_STR+0
    ret
.Ln_zero_bad:
    lea rdi, [rip + msg_type]
    call rt_error

/* rdi=dest rsi=schema_ptr: init string fields of an already-zeroed struct.
 * Nested struct fields are handled recursively. */
.globl rt_zero_struct
rt_zero_struct:
    push rbx
    push r12
    push r13
    push r14
    mov rbx, rdi
    mov r12, rsi
    mov r13, qword ptr [r12 + 32]
    lea r14, [r12 + 40]
.Ln_zs_loop:
    test r13, r13
    jz .Ln_zs_done
    mov rcx, qword ptr [r14 + 24]
    cmp rcx, VT_ARR+0
    je .Ln_zs_arr
    cmp rcx, VT_STR+0
    je .Ln_zs_str
    cmp rcx, VT_OBJ_BASE+0
    jb .Ln_zs_next
    mov rdi, rbx
    add rdi, qword ptr [r14 + 16]
    mov rax, rcx
    sub rax, VT_OBJ_BASE+0
    imul rax, STRUCTSZ+0
    lea rsi, [rip + struct_buf]
    add rsi, rax
    call rt_zero_struct
    jmp .Ln_zs_next
.Ln_zs_arr:
    mov rdx, rbx
    add rdx, qword ptr [r14 + 16]
    cmp qword ptr [rdx], 0
    jne .Ln_zs_next
    xor edi, edi
    call rt_arr_new
    mov rdx, rbx
    add rdx, qword ptr [r14 + 16]
    mov qword ptr [rdx], rax
    jmp .Ln_zs_next
.Ln_zs_str:
    mov rdx, rbx
    add rdx, qword ptr [r14 + 16]
    cmp qword ptr [rdx], 0
    jne .Ln_zs_next
    mov rdi, 1
    call rt_alloc
    mov byte ptr [rax], 0
    mov rdx, rbx
    add rdx, qword ptr [r14 + 16]
    mov qword ptr [rdx], rax
.Ln_zs_next:
    add r14, FIELDSZ+0
    dec r13
    jmp .Ln_zs_loop
.Ln_zs_done:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

/* rdi=tag rsi=data -> rax=string */
.globl rt_value_str
rt_value_str:
    push rbx
    mov rbx, rdi
    cmp rbx, VT_STR+0
    je .Ln_vs_str
    cmp rbx, VT_BOOL+0
    je .Ln_vs_bool
    cmp rbx, VT_F32+0
    jae .Ln_vs_float
    cmp rbx, VT_U64+0
    je .Ln_vs_u64
    test rbx, rbx
    jz .Ln_vs_int
    cmp rbx, VT_I8+0
    jb .Ln_vs_bad
    cmp rbx, VT_U64+0
    ja .Ln_vs_bad
.Ln_vs_int:
    mov rdi, rsi
    call rt_itoa
    pop rbx
    ret
.Ln_vs_u64:
    mov rdi, rsi
    call rt_uitoa
    pop rbx
    ret
.Ln_vs_float:
    mov rdi, rsi
    call rt_f64_str
    pop rbx
    ret
.Ln_vs_bool:
    test rsi, rsi
    jz .Ln_vs_false
    lea rax, [rip + true_s]
    pop rbx
    ret
.Ln_vs_false:
    lea rax, [rip + false_s]
    pop rbx
    ret
.Ln_vs_str:
    mov rax, rsi
    pop rbx
    ret
.Ln_vs_bad:
    lea rdi, [rip + msg_type]
    call rt_error

/* rdi=op rsi=ltag rdx=ldata rcx=rtag r8=rdata -> rax=tag rdx=data */
.globl rt_bin_op
rt_bin_op:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    sub rsp, 8
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    mov r15, r8

    cmp rbx, 43
    je .Ln_bo_add
    cmp rbx, P_EQ+0
    je .Ln_bo_eq
    cmp rbx, P_NE+0
    je .Ln_bo_ne
    cmp rbx, 60
    je .Ln_bo_lt
    cmp rbx, 62
    je .Ln_bo_gt
    cmp rbx, P_LE+0
    je .Ln_bo_le
    cmp rbx, P_GE+0
    je .Ln_bo_ge
    cmp rbx, 45
    je .Ln_bo_arith
    cmp rbx, 42
    je .Ln_bo_arith
    cmp rbx, 47
    je .Ln_bo_arith
    cmp rbx, 37
    je .Ln_bo_arith
    jmp .Ln_bo_type

.Ln_bo_add:
    cmp r12, VT_STR+0
    je .Ln_bo_add_str
    cmp r14, VT_STR+0
    je .Ln_bo_add_str
    jmp .Ln_bo_arith
.Ln_bo_add_str:
    cmp r12, VT_STR+0
    jne .Ln_bo_type
    cmp r14, VT_STR+0
    jne .Ln_bo_type
    mov rdi, r13
    mov rsi, r15
    call rt_str_concat
    mov rdx, rax
    mov eax, VT_STR+0
    jmp .Ln_bo_ret

.Ln_bo_eq:
    cmp r12, VT_STR+0
    je .Ln_bo_eq_str
    cmp r14, VT_STR+0
    je .Ln_bo_false
    jmp .Ln_bo_cmp_entry
.Ln_bo_ne:
    cmp r12, VT_STR+0
    je .Ln_bo_ne_str
    cmp r14, VT_STR+0
    je .Ln_bo_true
    jmp .Ln_bo_cmp_entry
.Ln_bo_eq_str:
    cmp r14, VT_STR+0
    jne .Ln_bo_false
    mov rdi, r13
    mov rsi, r15
    call rt_str_eq
    mov edx, eax
    mov eax, VT_BOOL+0
    jmp .Ln_bo_ret
.Ln_bo_ne_str:
    cmp r14, VT_STR+0
    jne .Ln_bo_true
    mov rdi, r13
    mov rsi, r15
    call rt_str_eq
    xor eax, 1
    mov edx, eax
    mov eax, VT_BOOL+0
    jmp .Ln_bo_ret

.Ln_bo_cmp_entry:
    cmp r12, VT_BOOL+0
    je .Ln_bo_cmp_bool
    cmp r14, VT_BOOL+0
    je .Ln_bo_bool_mismatch
    jmp .Ln_bo_cmp_num
.Ln_bo_cmp_bool:
    cmp r14, VT_BOOL+0
    jne .Ln_bo_bool_mismatch
    cmp r13, r15
    sete dl
    movzx edx, dl
    cmp rbx, P_NE+0
    jne .Ln_bo_bool_out
    xor edx, 1
.Ln_bo_bool_out:
    mov eax, VT_BOOL+0
    jmp .Ln_bo_ret
.Ln_bo_bool_mismatch:
    cmp rbx, P_NE+0
    je .Ln_bo_true
    jmp .Ln_bo_false
.Ln_bo_false:
    mov eax, VT_BOOL+0
    xor edx, edx
    jmp .Ln_bo_ret
.Ln_bo_true:
    mov eax, VT_BOOL+0
    mov edx, 1
    jmp .Ln_bo_ret

.Ln_bo_lt:
    cmp r12, VT_BOOL+0
    je .Ln_bo_type
    cmp r14, VT_BOOL+0
    je .Ln_bo_type
    jmp .Ln_bo_cmp_num_true
.Ln_bo_gt:
    cmp r12, VT_BOOL+0
    je .Ln_bo_type
    cmp r14, VT_BOOL+0
    je .Ln_bo_type
    jmp .Ln_bo_cmp_num_true
.Ln_bo_le:
    cmp r12, VT_BOOL+0
    je .Ln_bo_type
    cmp r14, VT_BOOL+0
    je .Ln_bo_type
    jmp .Ln_bo_cmp_num_true
.Ln_bo_ge:
    cmp r12, VT_BOOL+0
    je .Ln_bo_type
    cmp r14, VT_BOOL+0
    je .Ln_bo_type
    jmp .Ln_bo_cmp_num_true

.Ln_bo_cmp_num:
    /* equality/inequality on two numeric values */
    mov rdi, r12
    call rt_is_num
    test rax, rax
    jz .Ln_bo_bool_mismatch
    mov rdi, r14
    call rt_is_num
    test rax, rax
    jz .Ln_bo_bool_mismatch
    jmp .Ln_bo_cmp_num_go
.Ln_bo_cmp_num_true:
    mov rdi, r12
    call rt_is_num
    test rax, rax
    jz .Ln_bo_type
    mov rdi, r14
    call rt_is_num
    test rax, rax
    jz .Ln_bo_type
.Ln_bo_cmp_num_go:
    cmp r12, VT_F32+0
    jae .Ln_bo_cmp_float
    cmp r14, VT_F32+0
    jae .Ln_bo_cmp_float
    /* integer compare; sign from the wider operand */
    mov rdi, r12
    mov rsi, r14
    call rt_num_promote
    mov r8, rax
    mov rdi, r8
    call rt_is_unsigned
    test rax, rax
    jnz .Ln_bo_cmp_unsigned
    cmp rbx, P_EQ+0
    je .Ln_bo_ic_eq
    cmp rbx, P_NE+0
    je .Ln_bo_ic_ne
    cmp rbx, 60
    je .Ln_bo_ic_lt
    cmp rbx, 62
    je .Ln_bo_ic_gt
    cmp rbx, P_LE+0
    je .Ln_bo_ic_le
    jmp .Ln_bo_ic_ge
.Ln_bo_cmp_unsigned:
    cmp rbx, P_EQ+0
    je .Ln_bo_ic_eq
    cmp rbx, P_NE+0
    je .Ln_bo_ic_ne
    cmp rbx, 60
    je .Ln_bo_ic_ltu
    cmp rbx, 62
    je .Ln_bo_ic_gtu
    cmp rbx, P_LE+0
    je .Ln_bo_ic_leu
    jmp .Ln_bo_ic_geu
.Ln_bo_ic_eq:
    cmp r13, r15
    sete dl
    jmp .Ln_bo_ic_out
.Ln_bo_ic_ne:
    cmp r13, r15
    setne dl
    jmp .Ln_bo_ic_out
.Ln_bo_ic_lt:
    cmp r13, r15
    setl dl
    jmp .Ln_bo_ic_out
.Ln_bo_ic_gt:
    cmp r13, r15
    setg dl
    jmp .Ln_bo_ic_out
.Ln_bo_ic_le:
    cmp r13, r15
    setle dl
    jmp .Ln_bo_ic_out
.Ln_bo_ic_ge:
    cmp r13, r15
    setge dl
    jmp .Ln_bo_ic_out
.Ln_bo_ic_ltu:
    cmp r13, r15
    setb dl
    jmp .Ln_bo_ic_out
.Ln_bo_ic_gtu:
    cmp r13, r15
    seta dl
    jmp .Ln_bo_ic_out
.Ln_bo_ic_leu:
    cmp r13, r15
    setbe dl
    jmp .Ln_bo_ic_out
.Ln_bo_ic_geu:
    cmp r13, r15
    setae dl
.Ln_bo_ic_out:
    movzx edx, dl
    mov eax, VT_BOOL+0
    jmp .Ln_bo_ret

.Ln_bo_cmp_float:
    cmp r12, VT_F32+0
    jae .Ln_bo_cf_l
    mov rdi, r12
    mov rsi, r13
    call rt_int_to_f64
    jmp .Ln_bo_cf_lok
.Ln_bo_cf_l:
    movq xmm0, r13
.Ln_bo_cf_lok:
    movapd xmm3, xmm0
    cmp r14, VT_F32+0
    jae .Ln_bo_cf_r
    mov rdi, r14
    mov rsi, r15
    call rt_int_to_f64
    movapd xmm1, xmm0
    jmp .Ln_bo_cf_rok
.Ln_bo_cf_r:
    movq xmm1, r15
.Ln_bo_cf_rok:
    movapd xmm0, xmm3
    ucomisd xmm0, xmm1
    cmp rbx, P_EQ+0
    je .Ln_bo_fc_eq
    cmp rbx, P_NE+0
    je .Ln_bo_fc_ne
    cmp rbx, 60
    je .Ln_bo_fc_lt
    cmp rbx, 62
    je .Ln_bo_fc_gt
    cmp rbx, P_LE+0
    je .Ln_bo_fc_le
    /* >= */
    setae al
    jmp .Ln_bo_fc_out
.Ln_bo_fc_eq:
    sete al
    setnp dl
    and al, dl
    jmp .Ln_bo_fc_out
.Ln_bo_fc_ne:
    setne al
    setp dl
    or al, dl
    jmp .Ln_bo_fc_out
.Ln_bo_fc_lt:
    setb al
    setnp dl
    and al, dl
    jmp .Ln_bo_fc_out
.Ln_bo_fc_gt:
    seta al
    jmp .Ln_bo_fc_out
.Ln_bo_fc_le:
    setbe al
    setnp dl
    and al, dl
.Ln_bo_fc_out:
    movzx edx, al
    mov eax, VT_BOOL+0
    jmp .Ln_bo_ret

.Ln_bo_arith:
    mov rdi, r12
    call rt_is_num
    test rax, rax
    jz .Ln_bo_type
    mov rdi, r14
    call rt_is_num
    test rax, rax
    jz .Ln_bo_type
    cmp rbx, 37
    jne .Ln_bo_arith_go
    cmp r12, VT_F32+0
    jae .Ln_bo_type
    cmp r14, VT_F32+0
    jae .Ln_bo_type
.Ln_bo_arith_go:
    mov rdi, r12
    mov rsi, r14
    call rt_num_promote
    mov r8, rax
    cmp r8, VT_F32+0
    jae .Ln_bo_float

    /* integer arithmetic */
    mov rdi, r8
    call rt_is_unsigned
    mov r9, rax
    cmp rbx, 45
    je .Ln_bo_isub
    cmp rbx, 42
    je .Ln_bo_imul
    cmp rbx, 47
    je .Ln_bo_idiv
    cmp rbx, 37
    je .Ln_bo_imod
    /* add */
    mov rax, r13
    add rax, r15
    test r9, r9
    jz .Ln_bo_iadd_s
    cmp r8, VT_U64+0
    jne .Ln_bo_icheck
    jc .Ln_bo_ovf
    jmp .Ln_bo_icheck
.Ln_bo_iadd_s:
    cmp r8, VT_I64+0
    je .Ln_bo_iadd_64
    cmp r8, VT_INT+0
    jne .Ln_bo_icheck
.Ln_bo_iadd_64:
    jo .Ln_bo_ovf
    jmp .Ln_bo_icheck

.Ln_bo_isub:
    mov rax, r13
    sub rax, r15
    test r9, r9
    jz .Ln_bo_isub_s
    cmp r8, VT_U64+0
    jne .Ln_bo_icheck
    jc .Ln_bo_ovf
    jmp .Ln_bo_icheck
.Ln_bo_isub_s:
    cmp r8, VT_I64+0
    je .Ln_bo_isub_64
    cmp r8, VT_INT+0
    jne .Ln_bo_icheck
.Ln_bo_isub_64:
    jo .Ln_bo_ovf
    jmp .Ln_bo_icheck

.Ln_bo_imul:
    mov rax, r13
    test r9, r9
    jz .Ln_bo_imul_s
    cmp r8, VT_U64+0
    jne .Ln_bo_imul_n
    mul r15
    test rdx, rdx
    jnz .Ln_bo_ovf
    jmp .Ln_bo_icheck
.Ln_bo_imul_n:
    imul rax, r15
    jmp .Ln_bo_icheck
.Ln_bo_imul_s:
    imul rax, r15
    cmp r8, VT_I64+0
    je .Ln_bo_imul_s64
    cmp r8, VT_INT+0
    jne .Ln_bo_icheck
.Ln_bo_imul_s64:
    jo .Ln_bo_ovf
    jmp .Ln_bo_icheck

.Ln_bo_idiv:
    test r15, r15
    jz .Ln_bo_div0
    test r9, r9
    jnz .Ln_bo_idiv_u
    mov rax, r13
    mov rcx, -1
    cmp r15, rcx
    jne .Ln_bo_idiv_s_go
    mov rcx, 0x8000000000000000
    cmp rax, rcx
    je .Ln_bo_ovf
.Ln_bo_idiv_s_go:
    cqo
    idiv r15
    jmp .Ln_bo_icheck
.Ln_bo_idiv_u:
    xor edx, edx
    mov rax, r13
    div r15
    jmp .Ln_bo_icheck

.Ln_bo_imod:
    test r15, r15
    jz .Ln_bo_div0
    test r9, r9
    jnz .Ln_bo_imod_u
    mov rax, r13
    cqo
    idiv r15
    mov rax, rdx
    jmp .Ln_bo_icheck
.Ln_bo_imod_u:
    xor edx, edx
    mov rax, r13
    div r15
    mov rax, rdx
    jmp .Ln_bo_icheck

.Ln_bo_icheck:
    mov rdi, r8
    mov rsi, rax
    call rt_int_check
    mov rdx, rax
    mov rax, r8
    jmp .Ln_bo_ret

.Ln_bo_float:
    cmp r12, VT_F32+0
    jae .Ln_bo_fl
    mov rdi, r12
    mov rsi, r13
    call rt_int_to_f64
    jmp .Ln_bo_flok
.Ln_bo_fl:
    movq xmm0, r13
.Ln_bo_flok:
    movapd xmm3, xmm0
    cmp r14, VT_F32+0
    jae .Ln_bo_fr
    mov rdi, r14
    mov rsi, r15
    call rt_int_to_f64
    movapd xmm1, xmm0
    jmp .Ln_bo_frok
.Ln_bo_fr:
    movq xmm1, r15
.Ln_bo_frok:
    movapd xmm0, xmm3
    cmp rbx, 43
    je .Ln_bo_fadd
    cmp rbx, 45
    je .Ln_bo_fsub
    cmp rbx, 42
    je .Ln_bo_fmul
    cmp rbx, 47
    je .Ln_bo_fdiv
    jmp .Ln_bo_type
.Ln_bo_fadd:
    addsd xmm0, xmm1
    jmp .Ln_bo_fout
.Ln_bo_fsub:
    subsd xmm0, xmm1
    jmp .Ln_bo_fout
.Ln_bo_fmul:
    mulsd xmm0, xmm1
    jmp .Ln_bo_fout
.Ln_bo_fdiv:
    xorpd xmm2, xmm2
    ucomisd xmm1, xmm2
    je .Ln_bo_div0
    divsd xmm0, xmm1
.Ln_bo_fout:
    movq rdx, xmm0
    mov eax, VT_F64+0
    jmp .Ln_bo_ret

.Ln_bo_div0:
    lea rdi, [rip + msg_div0]
    call rt_error
.Ln_bo_ovf:
    lea rdi, [rip + msg_overflow]
    call rt_error
.Ln_bo_type:
    lea rdi, [rip + msg_type]
    call rt_error
.Ln_bo_ret:
    add rsp, 8
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

/* rt_type_size_align: rdi=tag -> rax=size, rdx=align */
.globl rt_type_size_align
rt_type_size_align:
    cmp rdi, VT_I8+0
    je .Ltsa_1
    cmp rdi, VT_U8+0
    je .Ltsa_1
    cmp rdi, VT_BOOL+0
    je .Ltsa_1
    cmp rdi, VT_I16+0
    je .Ltsa_2
    cmp rdi, VT_U16+0
    je .Ltsa_2
    cmp rdi, VT_I32+0
    je .Ltsa_4
    cmp rdi, VT_U32+0
    je .Ltsa_4
    cmp rdi, VT_F32+0
    je .Ltsa_4
    mov eax, 8
    mov edx, 8
    ret
.Ltsa_1:
    mov eax, 1
    mov edx, 1
    ret
.Ltsa_2:
    mov eax, 2
    mov edx, 2
    ret
.Ltsa_4:
    mov eax, 4
    mov edx, 4
    ret

/* rt_load_scalar_field: rdi=addr rsi=tag -> rax=tag, rdx=data */
.globl rt_load_scalar_field
rt_load_scalar_field:
    mov rax, rsi
    cmp rsi, VT_I8+0
    je .Llsf_s8
    cmp rsi, VT_U8+0
    je .Llsf_u8
    cmp rsi, VT_BOOL+0
    je .Llsf_u8
    cmp rsi, VT_I16+0
    je .Llsf_s16
    cmp rsi, VT_U16+0
    je .Llsf_u16
    cmp rsi, VT_I32+0
    je .Llsf_s32
    cmp rsi, VT_U32+0
    je .Llsf_u32
    cmp rsi, VT_F32+0
    je .Llsf_f32
    mov rdx, qword ptr [rdi]
    ret
.Llsf_s8:
    movsx rdx, byte ptr [rdi]
    ret
.Llsf_u8:
    movzx edx, byte ptr [rdi]
    ret
.Llsf_s16:
    movsx rdx, word ptr [rdi]
    ret
.Llsf_u16:
    movzx edx, word ptr [rdi]
    ret
.Llsf_s32:
    movsxd rdx, dword ptr [rdi]
    ret
.Llsf_u32:
    mov edx, dword ptr [rdi]
    ret
.Llsf_f32:
    movss xmm0, dword ptr [rdi]
    cvtss2sd xmm0, xmm0
    movq rdx, xmm0
    ret

/* rt_store_scalar_field: rdi=addr rsi=tag rdx=data */
.globl rt_store_scalar_field
rt_store_scalar_field:
    cmp rsi, VT_I8+0
    je .Lssf_1
    cmp rsi, VT_U8+0
    je .Lssf_1
    cmp rsi, VT_BOOL+0
    je .Lssf_1
    cmp rsi, VT_I16+0
    je .Lssf_2
    cmp rsi, VT_U16+0
    je .Lssf_2
    cmp rsi, VT_I32+0
    je .Lssf_4
    cmp rsi, VT_U32+0
    je .Lssf_4
    cmp rsi, VT_F32+0
    je .Lssf_f32
    mov qword ptr [rdi], rdx
    ret
.Lssf_1:
    mov byte ptr [rdi], dl
    ret
.Lssf_2:
    mov word ptr [rdi], dx
    ret
.Lssf_4:
    mov dword ptr [rdi], edx
    ret
.Lssf_f32:
    movq xmm0, rdx
    cvtsd2ss xmm0, xmm0
    movss dword ptr [rdi], xmm0
    ret
