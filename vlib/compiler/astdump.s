/* =====================================================================
 * AST dump: postfix (children before parent) trace, one node per line.
 * Used as the oracle for milestone 3 (V-written parser).
 * ===================================================================== */
.intel_syntax noprefix
.include "v001.inc"

.section .rodata
s_ast:      .ascii "ast "
s_nl:       .ascii "\n"
s_sp:       .ascii " "
w_int:      .ascii "int"
w_str:      .ascii "str"
w_bool:     .ascii "bool"
w_var:      .ascii "var"
w_bin:      .ascii "bin"
w_un:       .ascii "un"
w_call:     .ascii "call"
w_len:      .ascii "len"
w_index:    .ascii "index"
w_assign:   .ascii "assign"
w_expr:     .ascii "expr"
w_vardecl:  .ascii "vardecl"
w_if:       .ascii "if"
w_block:    .ascii "block"
w_for:      .ascii "for"
w_return:   .ascii "return"
w_break:    .ascii "break"
w_cont:     .ascii "cont"
w_list:     .ascii "list"
w_nil:      .ascii "nil"
w_inc:      .ascii "inc"
w_fn:       .ascii "fn"
w_param:    .ascii "param"
hexdig:     .ascii "0123456789abcdef"

.text
/* w(ptr,len) */
.wd:
    mov rsi, rdx
    mov rdx, rsi
    mov rsi, rdx
    ret

/* print_dec: rdi=value */
.pdec:
    push rbx
    call rt_itoa
    mov rdi, rax
    call rt_strlen
    mov rsi, rax
    call rt_write
    pop rbx
    ret

/* print_hex: rdi=ptr rsi=len */
.phex:
    push rbx
    push r12
    push r13
    push r14
    sub rsp, 8
    mov r12, rdi
    mov r13, rsi
    xor r14d, r14d
.Lph_loop:
    cmp r14, r13
    jae .Lph_done
    movzx eax, byte ptr [r12 + r14]
    mov ecx, eax
    shr eax, 4
    and ecx, 15
    lea rbx, [rip + hexdig]
    mov al, byte ptr [rbx + rax]
    mov byte ptr [rsp], al
    mov al, byte ptr [rbx + rcx]
    mov byte ptr [rsp + 1], al
    mov rdi, rsp
    mov esi, 2
    call rt_write
    inc r14
    jmp .Lph_loop
.Lph_done:
    add rsp, 8
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

/* begin_line: "ast " */
.bl:
    lea rdi, [rip + s_ast]
    mov esi, 4
    call rt_write
    ret

/* word: rdi=ptr rsi=len */
.word:
    mov rdx, rsi
    mov rsi, rdi
    mov rdi, rsi
    ret

/* emit word then space: rsi=ptr rdx=len (already set for rt_write) */
.emitw:
    call rt_write
    lea rdi, [rip + s_sp]
    mov esi, 1
    call rt_write
    ret

.nl:
    lea rdi, [rip + s_nl]
    mov esi, 1
    call rt_write
    ret

/* postfix walk: rdi=node */
.globl dump_tree
dump_tree:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    test rbx, rbx
    jz .Lnil
    mov rax, qword ptr [rbx]
    cmp rax, N_INT+0
    je .Lint
    cmp rax, N_STR+0
    je .Lstr
    cmp rax, N_BOOL+0
    je .Lbool
    cmp rax, N_VAR+0
    je .Lvar
    cmp rax, N_BIN+0
    je .Lbin
    cmp rax, N_UN+0
    je .Lun
    cmp rax, N_CALL+0
    je .Lcall
    cmp rax, N_LEN+0
    je .Llen
    cmp rax, N_INDEX+0
    je .Lindex
    cmp rax, N_ASSIGN+0
    je .Lassign
    cmp rax, N_EXPR+0
    je .Lexpr
    cmp rax, N_VARDECL+0
    je .Lvardecl
    cmp rax, N_IF+0
    je .Lif
    cmp rax, N_BLOCK+0
    je .Lblock
    cmp rax, N_FOR+0
    je .Lfor
    cmp rax, N_RETURN+0
    je .Lreturn
    cmp rax, N_BREAK+0
    je .Lbreak
    cmp rax, N_CONT+0
    je .Lcont
    cmp rax, N_INC+0
    je .Linc
    cmp rax, N_LIST+0
    je .Llist
    jmp .Lnil

.Lint:
    call .bl
    lea rdi, [rip + w_int]
    mov esi, 3
    call .emitw
    mov rdi, qword ptr [rbx + 8]
    call .pdec
    call .nl
    jmp .Ldone

.Lstr:
    call .bl
    lea rdi, [rip + w_str]
    mov esi, 3
    call .emitw
    mov rdi, qword ptr [rbx + 16]
    call .pdec
    lea rdi, [rip + s_sp]
    mov esi, 1
    call rt_write
    mov rdi, qword ptr [rbx + 8]
    mov rsi, qword ptr [rbx + 16]
    call .phex
    call .nl
    jmp .Ldone

.Lbool:
    call .bl
    lea rdi, [rip + w_bool]
    mov esi, 4
    call .emitw
    mov rdi, qword ptr [rbx + 8]
    call .pdec
    call .nl
    jmp .Ldone

.Lvar:
    call .bl
    lea rdi, [rip + w_var]
    mov esi, 3
    call .emitw
    mov rdi, qword ptr [rbx + 8]
    mov rsi, qword ptr [rbx + 16]
    call .phex
    call .nl
    jmp .Ldone

.Lbin:
    mov rdi, qword ptr [rbx + 16]
    call dump_tree
    mov rdi, qword ptr [rbx + 24]
    call dump_tree
    call .bl
    lea rdi, [rip + w_bin]
    mov esi, 3
    call .emitw
    mov rdi, qword ptr [rbx + 8]
    call .pdec
    call .nl
    jmp .Ldone

.Lun:
    mov rdi, qword ptr [rbx + 16]
    call dump_tree
    call .bl
    lea rdi, [rip + w_un]
    mov esi, 2
    call .emitw
    mov rdi, qword ptr [rbx + 8]
    call .pdec
    call .nl
    jmp .Ldone

.Lcall:
    mov rdi, qword ptr [rbx + 24]
    test rdi, rdi
    jz .Lcall_hdr
    call dump_tree
.Lcall_hdr:
    call .bl
    lea rdi, [rip + w_call]
    mov esi, 4
    call .emitw
    mov rdi, qword ptr [rbx + 8]
    mov rsi, qword ptr [rbx + 16]
    call .phex
    lea rdi, [rip + s_sp]
    mov esi, 1
    call rt_write
    mov rdi, qword ptr [rbx + 32]
    call .pdec
    call .nl
    jmp .Ldone

.Llen:
    mov rdi, qword ptr [rbx + 8]
    call dump_tree
    call .bl
    lea rdi, [rip + w_len]
    mov esi, 3
    mov rdx, 3
    call rt_write
    call .nl
    jmp .Ldone

.Lindex:
    mov rdi, qword ptr [rbx + 8]
    call dump_tree
    mov rdi, qword ptr [rbx + 16]
    call dump_tree
    call .bl
    lea rdi, [rip + w_index]
    mov esi, 5
    mov rdx, 5
    call rt_write
    call .nl
    jmp .Ldone

.Lassign:
    mov rdi, qword ptr [rbx + 24]
    call dump_tree
    call .bl
    lea rdi, [rip + w_assign]
    mov esi, 6
    call .emitw
    mov rdi, qword ptr [rbx + 8]
    mov rsi, qword ptr [rbx + 16]
    call .phex
    call .nl
    jmp .Ldone

.Lexpr:
    mov rdi, qword ptr [rbx + 8]
    call dump_tree
    call .bl
    lea rdi, [rip + w_expr]
    mov esi, 4
    mov rdx, 4
    call rt_write
    call .nl
    jmp .Ldone

.Lvardecl:
    mov rdi, qword ptr [rbx + 24]
    call dump_tree
    call .bl
    lea rdi, [rip + w_vardecl]
    mov esi, 7
    call .emitw
    mov rdi, qword ptr [rbx + 8]
    mov rsi, qword ptr [rbx + 16]
    call .phex
    lea rdi, [rip + s_sp]
    mov esi, 1
    call rt_write
    mov rdi, qword ptr [rbx + 32]
    call .pdec
    call .nl
    jmp .Ldone

.Lif:
    mov rdi, qword ptr [rbx + 8]
    call dump_tree
    mov rdi, qword ptr [rbx + 16]
    call dump_tree
    mov rdi, qword ptr [rbx + 24]
    call dump_tree
    call .bl
    lea rdi, [rip + w_if]
    mov esi, 2
    mov rdx, 2
    call rt_write
    call .nl
    jmp .Ldone

.Lblock:
    mov rdi, qword ptr [rbx + 8]
    test rdi, rdi
    jz .Lblock_hdr
    call dump_tree
.Lblock_hdr:
    call .bl
    lea rdi, [rip + w_block]
    mov esi, 5
    mov rdx, 5
    call rt_write
    call .nl
    jmp .Ldone

.Lfor:
    mov rdi, qword ptr [rbx + 8]
    call dump_tree
    mov rdi, qword ptr [rbx + 16]
    call dump_tree
    mov rdi, qword ptr [rbx + 24]
    call dump_tree
    mov rdi, qword ptr [rbx + 32]
    call dump_tree
    call .bl
    lea rdi, [rip + w_for]
    mov esi, 3
    mov rdx, 3
    call rt_write
    call .nl
    jmp .Ldone

.Lreturn:
    mov rdi, qword ptr [rbx + 8]
    call dump_tree
    call .bl
    lea rdi, [rip + w_return]
    mov esi, 6
    mov rdx, 6
    call rt_write
    call .nl
    jmp .Ldone

.Lbreak:
    call .bl
    lea rdi, [rip + w_break]
    mov esi, 5
    mov rdx, 5
    call rt_write
    call .nl
    jmp .Ldone

.Lcont:
    call .bl
    lea rdi, [rip + w_cont]
    mov esi, 4
    mov rdx, 4
    call rt_write
    call .nl
    jmp .Ldone

.Llist:
    mov rdi, qword ptr [rbx + 8]
    call dump_tree
    call .bl
    lea rdi, [rip + w_list]
    mov esi, 4
    mov rdx, 4
    call rt_write
    call .nl
    mov rdi, qword ptr [rbx + 16]
    test rdi, rdi
    jz .Ldone
    call dump_tree
    jmp .Ldone

.Linc:
    call .bl
    lea rdi, [rip + w_inc]
    mov esi, 3
    call .emitw
    mov rdi, qword ptr [rbx + 24]
    call .pdec
    call .nl
    jmp .Ldone

.Lnil:
    call .bl
    lea rdi, [rip + w_nil]
    mov esi, 3
    mov rdx, 3
    call rt_write
    call .nl
.Ldone:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

/* dump_program_ast: fn headers + bodies */
.globl dump_program_ast
dump_program_ast:
    push rbx
    push r12
    push r13
    push r14
    push r15
    xor r12d, r12d
.Lpa_fn:
    cmp r12, qword ptr [rip + g_fn_count]
    jae .Lpa_done
    mov rax, r12
    imul rax, rax, FNSZ+0
    lea rbx, [rip + fn_buf]
    add rbx, rax
    xor r13d, r13d
.Lpa_param:
    cmp r13, qword ptr [rbx + 16]
    jae .Lpa_hdr
    mov rax, r13
    shl rax, 4
    lea r14, [rbx + 32 + rax]
    call .bl
    lea rdi, [rip + w_param]
    mov esi, 5
    call .emitw
    mov rdi, qword ptr [r14]
    mov rsi, qword ptr [r14 + 8]
    call .phex
    call .nl
    inc r13
    jmp .Lpa_param
.Lpa_hdr:
    call .bl
    lea rdi, [rip + w_fn]
    mov esi, 2
    call .emitw
    mov rdi, qword ptr [rbx]
    mov rsi, qword ptr [rbx + 8]
    call .phex
    lea rdi, [rip + s_sp]
    mov esi, 1
    call rt_write
    mov rdi, qword ptr [rbx + 16]
    call .pdec
    call .nl
.Lpa_body:
    mov rdi, qword ptr [rbx + 24]
    call dump_tree
    inc r12
    jmp .Lpa_fn
.Lpa_done:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

.section .note.GNU-stack,"",@progbits
