/* =====================================================================
 * V 0.0.1 -- user-facing diagnostic message catalog (English source)
 *
 * This is the ONLY file that should contain compiler/runtime error text.
 * Keep the symbol names stable: compiler modules reference them by name.
 * To localize, copy this file and translate the .asciz bodies, then link the
 * translated catalog instead. Formatting fragments (err_prefix, colon,
 * msg_at_tok, sp_text, nl) are here too so word order can be changed.
 *
 * Included by rt.s, so the strings live in rt.o and are visible to every
 * other module (interpreter, AOT and vgen) without extra link objects.
 * ===================================================================== */
.section .rodata

/* ---- diagnostic framing -------------------------------------------- */
.globl err_prefix
err_prefix:        .asciz "v0.0.1: error: "
.equ err_prefix_len, . - err_prefix - 1
.globl nl
nl:                .asciz "\n"
.equ nl_len, . - nl - 1
.globl sp_text
sp_text:           .asciz " "
.globl colon
colon:             .asciz ": "
.equ colon_len, . - colon - 1
.globl msg_at_tok
msg_at_tok:        .asciz " at token "
.equ msg_at_tok_len, . - msg_at_tok - 1

/* ---- lexer / parser (compile-time) ---------------------------------- */
.globl msg_badstr
msg_badstr:        .asciz "unterminated string literal"
.globl msg_bignum
msg_bignum:        .asciz "integer literal too large"
.globl msg_syntax
msg_syntax:        .asciz "syntax error"
.globl msg_nodeoom
msg_nodeoom:       .asciz "AST arena exhausted"
.globl msg_parambig
msg_parambig:      .asciz "too many parameters"
.globl msg_forform
msg_forform:       .asciz "bad for loop"
.globl msg_break_outside
msg_break_outside: .asciz "break outside loop"
.globl msg_cont_outside
msg_cont_outside:  .asciz "continue outside loop"
.globl msg_nomain
msg_nomain:        .asciz "no fn main() found"

/* ---- evaluator / runtime -------------------------------------------- */
.globl msg_undef_var
msg_undef_var:     .asciz "undefined variable"
.globl msg_type
msg_type:          .asciz "type mismatch"
.globl msg_div0
msg_div0:          .asciz "division by zero"
.globl msg_overflow
msg_overflow:      .asciz "integer overflow"
.globl msg_undef_fn
msg_undef_fn:      .asciz "undefined function"
.globl msg_argc
msg_argc:          .asciz "wrong number of arguments"
.globl msg_cond
msg_cond:          .asciz "condition must be bool"
.globl msg_badnode
msg_badnode:       .asciz "internal: bad AST node"
.globl msg_strlen
msg_strlen:        .asciz "value has no length"
.globl msg_arrbnd
msg_arrbnd:        .asciz "array index out of range"
.globl msg_oom
msg_oom:           .asciz "out of memory"
.globl msg_immut
msg_immut:         .asciz "cannot assign to immutable variable"
.globl msg_no_file
msg_no_file:       .asciz "cannot read file"
.globl msg_open_file
msg_open_file:     .asciz "cannot open file"
.globl msg_argidx
msg_argidx:        .asciz "argument index out of range"
.globl msg_toomanyargs
msg_toomanyargs:   .asciz "too many command line arguments"

/* ---- AOT frontend (vc.py compile-time diagnostics) ------------------ */
/* These are also parsed by vc.py; {name} is a Python .format placeholder. */
.globl vc_prefix
vc_prefix:         .asciz "vc: error: "
.globl msg_usage_vc
msg_usage_vc:      .asciz "usage: vc.py <file.v>   (assembly goes to stdout)"
.globl msg_aot_expected
msg_aot_expected:  .asciz "expected {expected}, got {got}"
.globl msg_aot_eof
msg_aot_eof:       .asciz "unexpected EOF in block"
.globl msg_aot_forcond
msg_aot_forcond:   .asciz "for-condition must be an expression"
.globl msg_aot_push
msg_aot_push:      .asciz "only .push() is supported"
.globl msg_aot_unexpected
msg_aot_unexpected: .asciz "unexpected token {token}"
.globl msg_aot_fieldtype
msg_aot_fieldtype: .asciz "unknown struct field type: {type}"
.globl msg_aot_unknown_field
msg_aot_unknown_field: .asciz "unknown field {field} in struct {parent}"
.globl msg_aot_locals
msg_aot_locals:    .asciz "AOT: too many local variables"
.globl msg_aot_unsupported_expr
msg_aot_unsupported_expr: .asciz "unsupported expression: {kind}"
.globl msg_aot_infer_struct
msg_aot_infer_struct: .asciz "cannot infer struct type of .{field}"
.globl msg_aot_unknown_struct
msg_aot_unknown_struct: .asciz "unknown struct: {name}"
.globl msg_aot_arg_eprintln
msg_aot_arg_eprintln: .asciz "eprintln() takes exactly one argument"
.globl msg_aot_arg_str
msg_aot_arg_str:   .asciz "str() takes exactly one argument"
.globl msg_aot_arg_exit
msg_aot_arg_exit:  .asciz "exit() takes exactly one argument"
.globl msg_aot_arg_argc
msg_aot_arg_argc:  .asciz "argc() takes no arguments"
.globl msg_aot_arg_chr
msg_aot_arg_chr:   .asciz "chr() takes exactly one argument"
.globl msg_aot_arg_two
msg_aot_arg_two:   .asciz "{name}() takes exactly two arguments"
.globl msg_aot_arg_one
msg_aot_arg_one:   .asciz "{name}() takes exactly one argument"
.globl msg_aot_wrong_argc
msg_aot_wrong_argc: .asciz "wrong number of arguments for {name}"
.globl msg_aot_params
msg_aot_params:    .asciz "AOT backend supports at most 3 parameters"
.globl msg_aot_assign_target
msg_aot_assign_target: .asciz "invalid assignment target"
.globl msg_aot_unsupported_stmt
msg_aot_unsupported_stmt: .asciz "unsupported statement: {kind}"

/* ---- vgen bootstrap generator (runtime diagnostics) ----------------- */
/* vgen.v loads these at startup; keys stay stable, bodies are translatable. */
.globl msg_vgen_prefix
msg_vgen_prefix:   .asciz "vgen: error: "
.globl msg_vgen_locals
msg_vgen_locals:   .asciz "too many local variables in one function"
.globl msg_vgen_strings
msg_vgen_strings:  .asciz "too many string literals"
.globl msg_vgen_loops
msg_vgen_loops:    .asciz "too many nested loops"
.globl msg_vgen_rettypes
msg_vgen_rettypes: .asciz "too many function return types"
.globl msg_vgen_structs
msg_vgen_structs:  .asciz "too many struct definitions"
.globl msg_vgen_fields
msg_vgen_fields:   .asciz "too many struct fields"
.globl msg_vgen_syntax
msg_vgen_syntax:   .asciz "syntax error near token at "
.globl msg_vgen_infer_struct
msg_vgen_infer_struct: .asciz "cannot infer struct type of ."
.globl msg_vgen_q
msg_vgen_q:        .asciz " q="
.globl msg_vgen_unknown_field
msg_vgen_unknown_field: .asciz "unknown field "
.globl msg_vgen_in
msg_vgen_in:       .asciz " in struct "
.globl msg_vgen_field_type
msg_vgen_field_type: .asciz "unknown field type "
.globl msg_vgen_argc
msg_vgen_argc:     .asciz "more than 3 arguments to "
.globl msg_vgen_params
msg_vgen_params:   .asciz "functions support at most 3 parameters"

/* ---- command-line usage (program name differs on Windows) ------------ */
.globl msg_usage_unix
msg_usage_unix:    .asciz "usage: v001 <file.v> [--tokens] [--ast]"
.globl msg_usage_win
msg_usage_win:     .asciz "usage: v001.exe <file.v> [--tokens] [--ast]"
