/* =====================================================================
 * V 0.0.1 (assembly edition) -- lexer
 *   source bytes -> flat token array (g_tok_ptr / g_tok_count)
 *   token = {kind, value, len}
 * ===================================================================== */
.intel_syntax noprefix
.include "v001.inc"

.section .rodata
kw_fn:      .ascii "fn"
kw_if:      .ascii "if"
kw_else:    .ascii "else"
kw_for:     .ascii "for"
kw_return:  .ascii "return"
kw_mut:     .ascii "mut"
kw_true:    .ascii "true"
kw_false:   .ascii "false"
kw_break:   .ascii "break"
kw_continue: .ascii "continue"
kw_struct:  .ascii "struct"

.align 8
kw_tab:
    .quad kw_fn
    .quad 2
    .quad KWFN+0
    .quad kw_if
    .quad 2
    .quad KWIF+0
    .quad kw_else
    .quad 4
    .quad KWELSE+0
    .quad kw_for
    .quad 3
    .quad KWFOR+0
    .quad kw_return
    .quad 6
    .quad KWRET+0
    .quad kw_mut
    .quad 3
    .quad KWMUT+0
    .quad kw_true
    .quad 4
    .quad KWTRUE+0
    .quad kw_false
    .quad 5
    .quad KWFALSE+0
    .quad kw_break
    .quad 5
    .quad KWBREAK+0
    .quad kw_continue
    .quad 8
    .quad KWCONT+0
    .quad kw_struct
    .quad 6
    .quad KWS_STRUCT+0

msg_badstr: .ascii "unterminated string literal"
msg_bignum: .ascii "integer literal too large"

.text
/* ---------------- internal: emit token rdi=kind rsi=val rdx=len ----- */
.Le_tok:
    mov rax, qword ptr [rip + g_tok_ptr]
    mov qword ptr [rax], rdi
    mov qword ptr [rax + 8], rsi
    mov qword ptr [rax + 16], rdx
    add rax, TOKSZ+0
    mov qword ptr [rip + g_tok_ptr], rax
    inc qword ptr [rip + g_tok_count]
    ret

/* ---------------- lex_all ------------------------------------------ */
.globl lex_all
lex_all:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    mov r12, qword ptr [rip + g_src]
    mov r14, qword ptr [rip + g_src_len]
    xor r13d, r13d
    lea rax, [rip + tok_buf]
    mov qword ptr [rip + g_tok_ptr], rax
    mov qword ptr [rip + g_tok_count], 0

.Lloop:
    cmp r13, r14
    jae .Leof
    movzx eax, byte ptr [r12 + r13]
    cmp al, 32
    ja .Ltok
    inc r13
    jmp .Lloop

.Ltok:
    /* comment: // to end of line */
    cmp al, 47
    jne .Lnotcom
    lea rcx, [r13 + 1]
    cmp rcx, r14
    jae .Lnotcom
    cmp byte ptr [r12 + r13 + 1], 47
    jne .Lnotcom
.Lskipcom:
    inc r13
    cmp r13, r14
    jae .Lloop
    cmp byte ptr [r12 + r13], 10
    jne .Lskipcom
    jmp .Lloop

.Lnotcom:
    mov ecx, eax
    cmp cl, 95                 /* '_' */
    je .Lident
    cmp cl, 65                 /* 'A' */
    jb .Ldigit_test
    cmp cl, 90                 /* 'Z' */
    jbe .Lident
    cmp cl, 97                 /* 'a' */
    jb .Ldigit_test
    cmp cl, 122                /* 'z' */
    jbe .Lident
.Ldigit_test:
    cmp cl, 48
    jb .Lquote_test
    cmp cl, 57
    jbe .Lnumber
.Lquote_test:
    cmp cl, 39                 /* '\'' */
    je .Lstring
    cmp cl, 34                 /* '"' */
    je .Lstring
    jmp .Lpunct

/* ---- identifier / keyword ---- */
.Lident:
    mov rbx, r13
    inc r13
.Lident_loop:
    cmp r13, r14
    jae .Lident_end
    movzx eax, byte ptr [r12 + r13]
    cmp al, 95
    je .Lident_step
    cmp al, 48
    jb .Lident_end
    cmp al, 57
    jbe .Lident_step
    cmp al, 65
    jb .Lident_end
    cmp al, 90
    jbe .Lident_step
    cmp al, 97
    jb .Lident_end
    cmp al, 122
    ja .Lident_end
.Lident_step:
    inc r13
    jmp .Lident_loop
.Lident_end:
    /* rbx = start, rdx = length */
    mov rdx, r13
    sub rdx, rbx
    lea r8, [rip + kw_tab]
    mov r9d, KW_COUNT+0
.Lkw_loop:
    test r9d, r9d
    jz .Lident_emit
    mov rax, qword ptr [r8 + 8]
    cmp rax, rdx
    jne .Lkw_next
    mov rdi, qword ptr [r8]
    lea rsi, [r12 + rbx]
    call rt_str_eq_len
    test rax, rax
    jnz .Lkw_hit
.Lkw_next:
    add r8, 24
    dec r9d
    jmp .Lkw_loop
.Lkw_hit:
    mov rsi, qword ptr [r8 + 16]
    mov edi, TK_KW+0
    xor edx, edx
    call .Le_tok
    jmp .Lloop
.Lident_emit:
    lea rsi, [r12 + rbx]
    mov edi, TK_ID+0
    call .Le_tok
    jmp .Lloop

/* ---- integer literal ---- */
.Lnumber:
    mov rbx, r13
    xor esi, esi
    /* hex? 0x */
    cmp byte ptr [r12 + r13], 48
    jne .Ldec_loop
    lea rax, [r13 + 1]
    cmp rax, r14
    jae .Ldec_loop
    mov al, byte ptr [r12 + r13 + 1]
    cmp al, 120                /* 'x' */
    je .Lhex_start
    cmp al, 88                 /* 'X' */
    jne .Ldec_loop
.Lhex_start:
    add r13, 2
.Lhex_loop:
    cmp r13, r14
    jae .Lnum_done
    movzx eax, byte ptr [r12 + r13]
    cmp al, 48
    jb .Lnum_done
    cmp al, 57
    jbe .Lhex_small
    cmp al, 97
    jb .Lhex_up
    cmp al, 102
    ja .Lnum_done
    sub eax, 87                /* a-f */
    jmp .Lhex_add
.Lhex_small:
    sub eax, 48
    jmp .Lhex_add
.Lhex_up:
    cmp al, 65
    jb .Lnum_done
    cmp al, 70
    ja .Lnum_done
    sub eax, 55                /* A-F */
.Lhex_add:
    shl rsi, 4
    add rsi, rax
    inc r13
    jmp .Lhex_loop
.Ldec_loop:
    cmp r13, r14
    jae .Lnum_done
    movzx eax, byte ptr [r12 + r13]
    cmp al, 48
    jb .Lnum_done
    cmp al, 57
    ja .Lnum_done
    imul rsi, rsi, 10
    sub eax, 48
    add rsi, rax
    inc r13
    jmp .Ldec_loop
.Lnum_done:
    mov edi, TK_INT+0
    call .Le_tok
    jmp .Lloop

/* ---- string literal ---- */
.Lstring:
    movzx r15d, byte ptr [r12 + r13]   /* quote char */
    mov rbx, r13
    inc r13
    mov rdi, r14
    sub rdi, rbx
    add rdi, 2
    call rt_alloc
    mov r8, rax                        /* base */
    mov r9, rax                        /* cursor */
.Lstr_loop:
    cmp r13, r14
    jae .Lstr_bad
    movzx eax, byte ptr [r12 + r13]
    cmp eax, r15d
    je .Lstr_end
    cmp al, 92                         /* '\\' */
    jne .Lstr_plain
    inc r13
    cmp r13, r14
    jae .Lstr_bad
    movzx eax, byte ptr [r12 + r13]
    cmp al, 110                        /* n */
    jne .Lesc_t
    mov al, 10
    jmp .Lstr_put
.Lesc_t:
    cmp al, 116                        /* t */
    jne .Lesc_r
    mov al, 9
    jmp .Lstr_put
.Lesc_r:
    cmp al, 114                        /* r */
    jne .Lesc_zero
    mov al, 13
    jmp .Lstr_put
.Lesc_zero:
    cmp al, 48                         /* 0 */
    jne .Lesc_bs
    xor eax, eax
    jmp .Lstr_put
.Lesc_bs:
    cmp al, 92                         /* backslash */
    je .Lstr_put
    cmp al, 34                         /* double quote */
    je .Lstr_put
    cmp al, 39                         /* single quote */
    je .Lstr_put
    mov byte ptr [r9], 92
    inc r9
    jmp .Lstr_put
.Lstr_put:
    mov byte ptr [r9], al
    inc r9
    inc r13
    jmp .Lstr_loop
.Lstr_plain:
    mov byte ptr [r9], al
    inc r9
    inc r13
    jmp .Lstr_loop
.Lstr_end:
    inc r13
    mov byte ptr [r9], 0
    mov rsi, r8
    mov rdx, r9
    sub rdx, r8
    mov edi, TK_STR+0
    call .Le_tok
    jmp .Lloop
.Lstr_bad:
    lea rdi, [rip + msg_badstr]
    call rt_error

/* ---- punctuation ---- */
.Lpunct:
    movzx eax, byte ptr [r12 + r13]
    lea rcx, [r13 + 1]
    cmp rcx, r14
    jae .Lpunct_one
    movzx edx, byte ptr [r12 + r13 + 1]
    mov esi, eax
    /* ':=' */
    cmp al, 58
    jne .Lp_eq
    cmp dl, 61
    jne .Lpunct_one
    mov esi, P_DECL+0
    jmp .Lpunct_two
.Lp_eq:
    cmp al, 61
    jne .Lp_ne
    cmp dl, 61
    jne .Lpunct_one
    mov esi, P_EQ+0
    jmp .Lpunct_two
.Lp_ne:
    cmp al, 33
    jne .Lp_le
    cmp dl, 61
    jne .Lpunct_one
    mov esi, P_NE+0
    jmp .Lpunct_two
.Lp_le:
    cmp al, 60
    jne .Lp_ge
    cmp dl, 61
    jne .Lpunct_one
    mov esi, P_LE+0
    jmp .Lpunct_two
.Lp_ge:
    cmp al, 62
    jne .Lp_and
    cmp dl, 61
    jne .Lpunct_one
    mov esi, P_GE+0
    jmp .Lpunct_two
.Lp_and:
    cmp al, 38
    jne .Lp_or
    cmp dl, 38
    jne .Lpunct_one
    mov esi, P_AND+0
    jmp .Lpunct_two
.Lp_or:
    cmp al, 124
    jne .Lp_inc
    cmp dl, 124
    jne .Lpunct_one
    mov esi, P_OR+0
    jmp .Lpunct_two
.Lp_inc:
    cmp al, 43
    jne .Lp_dec
    cmp dl, 43
    jne .Lpunct_one
    mov esi, P_INC+0
    jmp .Lpunct_two
.Lp_dec:
    cmp al, 45
    jne .Lpunct_one
    cmp dl, 45
    jne .Lpunct_one
    mov esi, P_DEC+0
.Lpunct_two:
    add r13, 2
    mov edi, TK_PUNCT+0
    movzx esi, si
    xor edx, edx
    call .Le_tok
    jmp .Lloop
.Lpunct_one:
    inc r13
    mov esi, eax
    mov edi, TK_PUNCT+0
    xor edx, edx
    call .Le_tok
    jmp .Lloop

.Leof:
    mov edi, TK_EOF+0
    xor esi, esi
    xor edx, edx
    call .Le_tok
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

/* ---------------- dump tokens (debug) ------------------------------ */
.globl dump_tokens
dump_tokens:
    push rbx
    push r12
    push r13
    push r14
    lea r12, [rip + tok_buf]
    xor r13, r13
.Ld_loop:
    mov rax, qword ptr [rip + g_tok_count]
    cmp r13, rax
    jae .Ld_done
    mov r14, r13
    imul r14, r14, TOKSZ+0
    add r14, r12
    lea rdi, [rip + dt_open]
    mov esi, 4
    call rt_write
    mov rdi, r13
    call rt_print_int
    lea rdi, [rip + dt_kind]
    mov esi, 6
    call rt_write
    mov rdi, qword ptr [r14]
    call rt_print_int
    lea rdi, [rip + dt_sep]
    mov esi, 5
    call rt_write
    mov rbx, qword ptr [r14 + 8]
    mov rax, qword ptr [r14]
    cmp rax, TK_STR+0
    je .Ld_str
    cmp rax, TK_ID+0
    je .Ld_id
    mov rdi, rbx
    call rt_print_int
    jmp .Ld_close
.Ld_str:
    mov rdi, rbx
    test rdi, rdi
    jz .Ld_close
    call rt_strlen
    mov rsi, rax
    mov rdi, rbx
    call rt_write
    jmp .Ld_close
.Ld_id:
    mov rdi, rbx
    mov rsi, qword ptr [r14 + 16]
    call rt_write
.Ld_close:
    lea rdi, [rip + dt_close]
    mov esi, 1
    call rt_write
    inc r13
    jmp .Ld_loop
.Ld_done:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

.section .rodata
dt_open:  .asciz "tok "
.equ dt_open_len, . - dt_open - 1
dt_kind:  .asciz " kind="
.equ dt_kind_len, . - dt_kind - 1
dt_sep:   .asciz " val="
.equ dt_sep_len, . - dt_sep - 1
dt_close: .asciz "\n"
.equ dt_close_len, . - dt_close - 1

.section .note.GNU-stack,"",@progbits
