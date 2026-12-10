/* =====================================================================
 * V 0.0.1 -- user-facing compiler diagnostic catalog (English source)
 *
 * This file contains the compiler/runtime diagnostics used by rt.s, the
 * interpreter, AOT, vgen and the C backend's compile-time checks.  The C
 * backend's v_die() strings live in crt/messages.h instead.
 * Keep the symbol names stable: modules reference them by name.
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
.globl vc_warning
vc_warning:        .asciz "vc: warning: "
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
.globl msg_module_dup_alias
msg_module_dup_alias: .asciz "duplicate module alias `{name}`"
.globl msg_module_entry_main
msg_module_entry_main: .asciz "entry file must declare `module main`"
.globl msg_module_missing
msg_module_missing: .asciz "module `{name}` not found under search roots"
.globl msg_module_empty
msg_module_empty: .asciz "module `{name}` has no .v files"
.globl msg_module_mixed
msg_module_mixed: .asciz "module `{name}`: file `{file}` declares module `{actual}`"
.globl msg_module_cycle
msg_module_cycle: .asciz "cyclic module import: {chain}"
.globl msg_module_private_fn
msg_module_private_fn: .asciz "module `{module}`: function `{name}` is not pub"
.globl msg_module_private_struct
msg_module_private_struct: .asciz "module `{module}`: struct `{name}` is not pub"
.globl msg_module_not_imported
msg_module_not_imported: .asciz "module `{name}` is not imported"
.globl msg_module_dup_decl
msg_module_dup_decl: .asciz "duplicate declaration `{name}` in module `{module}`"
.globl msg_module_vmod
msg_module_vmod: .asciz "v.mod: missing `Module { name: '...' }`"
.globl msg_module_vmod_name
msg_module_vmod_name: .asciz "v.mod: module name is empty"
.globl msg_module_private_const
msg_module_private_const: .asciz "module `{module}`: constant `{name}` is not pub"
.globl msg_module_private_type
msg_module_private_type: .asciz "module `{module}`: type `{name}` is not pub"
.globl msg_module_private_enum
msg_module_private_enum: .asciz "module `{module}`: enum `{name}` is not pub"
.globl msg_const_dup
msg_const_dup:      .asciz "duplicate constant `{name}`"
.globl msg_const_empty
msg_const_empty:    .asciz "const block is empty"
.globl msg_const_type
msg_const_type:     .asciz "constant `{name}` has unsupported type `{type}`"
.globl msg_const_call
msg_const_call:     .asciz "constant `{name}` cannot call `{fn}`"
.globl msg_const_var
msg_const_var:      .asciz "constant `{name}` cannot reference variable `{var}`"
.globl msg_const_cycle
msg_const_cycle:    .asciz "cyclic constant definition: {chain}"
.globl msg_type_dup
msg_type_dup:       .asciz "duplicate type declaration `{name}`"
.globl msg_type_needs_eq
msg_type_needs_eq:  .asciz "type alias `{name}` requires `=`"
.globl msg_type_cycle
msg_type_cycle:     .asciz "cyclic type alias `{name}`"
.globl msg_type_unknown
msg_type_unknown:   .asciz "unknown type `{name}` in alias `{alias}`"
.globl msg_type_sum_variant
msg_type_sum_variant: .asciz "sum type `{type}` member `{variant}` must be a plain type name"
.globl msg_type_sum_dup
msg_type_sum_dup:   .asciz "duplicate member `{variant}` in sum type `{type}`"
.globl msg_sum_not_sum
msg_sum_not_sum:    .asciz "`{type}` is not a sum type; `is`/`as` are only valid on sum types"
.globl msg_sum_not_variant
msg_sum_not_variant: .asciz "`{variant}` is not a member of sum type `{type}`"
.globl msg_sum_ctor
msg_sum_ctor:       .asciz "`{type}(x)` expects a member of `{type}`, got `{variant}`"
.globl msg_sum_arity
msg_sum_arity:      .asciz "sum type `{type}` constructor takes exactly one value"
.globl msg_sum_as
msg_sum_as:         .asciz "cannot `as` cast `{type}` to `{variant}`: value holds a different member"
.globl msg_match_sum_pattern
msg_match_sum_pattern: .asciz "match on sum type `{type}` requires a member name, got `{pattern}`"
.globl msg_match_sum_missing
msg_match_sum_missing: .asciz "match: sum type `{type}` is not exhaustive; missing `{variant}`"
.globl msg_enum_dup
msg_enum_dup:       .asciz "duplicate enum `{name}`"
.globl msg_enum_empty
msg_enum_empty:     .asciz "enum `{name}` has no members"
.globl msg_enum_member_dup
msg_enum_member_dup: .asciz "duplicate enum member `{enum}.{name}`"
.globl msg_enum_no_member
msg_enum_no_member: .asciz "enum `{enum}` has no member `{name}`"
.globl msg_enum_value
msg_enum_value:     .asciz "enum value `{enum}.{name}` must be an integer"
.globl msg_sem_struct_arity
msg_sem_struct_arity: .asciz "struct `{struct}` literal expects {expected} field(s), got {actual}"
.globl msg_sem_missing_return
msg_sem_missing_return: .asciz "missing return in function returning {type}"
.globl msg_sem_enum_method
msg_sem_enum_method: .asciz "enum {enum} has no method `{name}`"
.globl msg_sem_private_method
msg_sem_private_method: .asciz "method `{name}` of {struct} is private to module {module}"
.globl msg_sem_method_value_mut
msg_sem_method_value_mut: .asciz "cannot take a method value from mutable receiver method `{name}`"
.globl msg_sem_method_value_ptr
msg_sem_method_value_ptr: .asciz "cannot take a method value from pointer receiver method `{name}` on an immutable receiver"
.globl msg_sem_enum_op
msg_sem_enum_op:    .asciz "operator `{op}` is not supported for enum {enum}"
.globl msg_match_empty
msg_match_empty:    .asciz "match has no branches"
.globl msg_match_pattern
msg_match_pattern:  .asciz "match: pattern `{pattern}` is not valid for `{type}`"
.globl msg_match_dup
msg_match_dup:      .asciz "match: duplicate pattern `{pattern}`"
.globl msg_match_enum_missing
msg_match_enum_missing: .asciz "match: enum `{enum}` is not exhaustive; missing `{member}`"
.globl msg_match_else
msg_match_else:     .asciz "match expression requires `else` for `{type}`"
.globl msg_match_else_pos
msg_match_else_pos: .asciz "match: `else` must be the last branch"
.globl msg_match_branch_type
msg_match_branch_type: .asciz "match: branch type `{actual}` is not compatible with `{expected}`"
.globl msg_match_expr_body
msg_match_expr_body: .asciz "match expression branch must contain a single expression"
.globl msg_match_expr_subject
msg_match_expr_subject: .asciz "match expression subject must be a variable, field, index, literal or enum value"
.globl msg_defer_scope
msg_defer_scope:    .asciz "defer is only allowed directly in a function body"
.globl msg_defer_control
msg_defer_control:  .asciz "`{kind}` is not allowed inside defer"
.globl msg_assert_cond
msg_assert_cond:    .asciz "assert condition must be bool, got {type}"
.globl msg_assert_msg
msg_assert_msg:     .asciz "assert message must be string, got {type}"
.globl msg_opt_param
msg_opt_param:      .asciz "optional parameters are not supported"
.globl msg_opt_field
msg_opt_field:      .asciz "optional struct fields are not supported"
.globl msg_opt_propagate
msg_opt_propagate:  .asciz "`{kind}` can only be used inside a `{kind}T` function"
.globl msg_opt_not_optional
msg_opt_not_optional: .asciz "`{kind}` requires an optional expression, got {type}"
.globl msg_opt_kind
msg_opt_kind:       .asciz "cannot propagate `{actual}` from a `{expected}` function"
.globl msg_opt_or_type
msg_opt_or_type:    .asciz "`or` fallback must be {expected}, got {actual}"
.globl msg_opt_error
msg_opt_error:      .asciz "cannot return error from {expected} function"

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
.globl msg_cli_version_extra
msg_cli_version_extra: .asciz "vlang: error: -v/--version takes no extra arguments"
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
.globl msg_aot_multi_return
msg_aot_multi_return: .asciz "multi-return is not supported by the assembly backend"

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

/* ---- C-only typed layer and C generator (compile-time) -------------- */
/* `sem.py` and `vtcc.py` reference these keys; {name} is a Python format
 * placeholder.  Shared by the Python compiler only, not by rt.s. */
.globl sem_prefix
sem_prefix:        .asciz "sem: "
.globl msg_sem_numeric
msg_sem_numeric:   .asciz "numeric operands required, got {left} and {right}"
.globl msg_sem_redecl
msg_sem_redecl:    .asciz "redeclaration of `{name}` in the same scope"
.globl msg_sem_unknown_var
msg_sem_unknown_var: .asciz "unknown variable `{name}`"
.globl msg_sem_immutable_assign
msg_sem_immutable_assign: .asciz "cannot assign to immutable `{name}`"
.globl msg_sem_assign_type
msg_sem_assign_type: .asciz "cannot assign {actual} to `{name}` of type {expected}"
.globl msg_sem_immutable_mutate
msg_sem_immutable_mutate: .asciz "cannot mutate immutable `{name}`"
.globl msg_sem_not_numeric
msg_sem_not_numeric: .asciz "`{name}` is not numeric"
.globl msg_sem_if_cond
msg_sem_if_cond:   .asciz "if condition must be bool, got {type}"
.globl msg_sem_for_cond
msg_sem_for_cond:  .asciz "for condition must be bool, got {type}"
.globl msg_sem_forin_vars
msg_sem_forin_vars: .asciz "for-in accepts one or two variables"
.globl msg_sem_forin_type
msg_sem_forin_type: .asciz "cannot iterate over {type}"
.globl msg_sem_return_missing
msg_sem_return_missing: .asciz "function must return {type}"
.globl msg_sem_void_return
msg_sem_void_return: .asciz "void function cannot return a value"
.globl msg_sem_return_type
msg_sem_return_type: .asciz "cannot return {actual} from {expected} function"
.globl msg_mret_decl
msg_mret_decl: .asciz "multi-return needs at least two types"
.globl msg_mret_generic
msg_mret_generic: .asciz "multi-return is not supported in generic functions"
.globl msg_mret_method
msg_mret_method: .asciz "multi-return is not supported in methods"
.globl msg_mret_main
msg_mret_main: .asciz "`main` cannot return multiple values"
.globl msg_mret_context
msg_mret_context: .asciz "multi-return call must be assigned to multiple variables"
.globl msg_mret_arity
msg_mret_arity: .asciz "call returns {count} values, {names} names given"
.globl msg_mret_return
msg_mret_return: .asciz "return needs {count} values for `{type}`"
.globl msg_mret_type
msg_mret_type: .asciz "multi-return value {index} is {actual}, expected {expected}"
.globl msg_mret_value
msg_mret_value: .asciz "multi-return function `{name}` is not a first-class value"
.globl msg_sem_loop_control
msg_sem_loop_control: .asciz "`{kind}` outside a loop"
.globl msg_sem_no_field
msg_sem_no_field:  .asciz "struct {parent} has no field `{field}`"
.globl msg_sem_private_field
msg_sem_private_field: .asciz "field `{field}` of {struct} is private to module {module}"
.globl msg_sem_immutable_field
msg_sem_immutable_field: .asciz "cannot assign to immutable field {struct}.{field}"
.globl msg_sem_ambiguous_field
msg_sem_ambiguous_field: .asciz "ambiguous field `{field}` in {struct}"
.globl msg_sem_ambiguous_method
msg_sem_ambiguous_method: .asciz "ambiguous method `{name}` in {struct}"
.globl msg_sem_embed_cycle
msg_sem_embed_cycle: .asciz "embedded struct cycle: {path}"
.globl msg_sem_embed_type
msg_sem_embed_type: .asciz "embedded field `{field}` of {struct} is not a struct"
.globl msg_sem_dup_field_init
msg_sem_dup_field_init: .asciz "duplicate field `{field}` in struct literal {struct}"
.globl msg_sem_struct_cmp
msg_sem_struct_cmp: .asciz "struct {type} does not support `{op}` comparison"
.globl msg_sem_field_assign
msg_sem_field_assign: .asciz "cannot assign {actual} to field {parent}.{field} of type {expected}"
.globl msg_sem_array_index
msg_sem_array_index: .asciz "array index must be an integer"
.globl msg_sem_array_elem_assign
msg_sem_array_elem_assign: .asciz "cannot assign {actual} to {base} element"
.globl msg_sem_map_key
msg_sem_map_key:   .asciz "map key must be {expected}, got {actual}"
.globl msg_sem_map_value_assign
msg_sem_map_value_assign: .asciz "cannot assign {actual} to map value {expected}"
.globl msg_sem_string_index_assign
msg_sem_string_index_assign: .asciz "cannot assign into a string index"
.globl msg_sem_index_assign
msg_sem_index_assign: .asciz "indexed assignment requires an array or map, got {type}"
.globl msg_sem_bad_target
msg_sem_bad_target: .asciz "unsupported assignment target `{kind}`"
.globl msg_sem_unknown_struct
msg_sem_unknown_struct: .asciz "unknown struct `{name}`"
.globl msg_sem_unknown_enum
msg_sem_unknown_enum: .asciz "unknown enum `{name}`"
.globl msg_sem_field_type
msg_sem_field_type: .asciz "field {struct}.{field} expects {expected}, got {actual}"
.globl msg_sem_bool_operands
msg_sem_bool_operands: .asciz "`{op}` requires bool operands, got {type}"
.globl msg_sem_not_bool
msg_sem_not_bool:  .asciz "`!` requires bool, got {type}"
.globl msg_sem_unary_numeric
msg_sem_unary_numeric: .asciz "unary `-` requires a number, got {type}"
.globl msg_sem_len_type
msg_sem_len_type:  .asciz ".len is not defined for {type}"
.globl msg_sem_string_index
msg_sem_string_index: .asciz "string index must be an integer"
.globl msg_sem_bad_index
msg_sem_bad_index: .asciz "cannot index {type}"
.globl msg_sem_slice_bounds
msg_sem_slice_bounds: .asciz "slice bounds must be integers"
.globl msg_sem_bad_slice
msg_sem_bad_slice: .asciz "cannot slice {type}"
.globl msg_sem_in_elem
msg_sem_in_elem:   .asciz "`in` element type mismatch"
.globl msg_sem_in_key
msg_sem_in_key:    .asciz "`in` map key type mismatch"
.globl msg_sem_in_string
msg_sem_in_string: .asciz "`in` on a string requires a string needle"
.globl msg_sem_in_type
msg_sem_in_type:   .asciz "`in` requires an array, map or string, got {type}"
.globl msg_sem_push_type
msg_sem_push_type: .asciz ".push requires an array, got {type}"
.globl msg_sem_push_elem
msg_sem_push_elem: .asciz ".push value type mismatch"
.globl msg_sem_arity
msg_sem_arity:     .asciz "`{name}` expects {arity} argument(s), got {actual}"
.globl msg_sem_unknown_fn
msg_sem_unknown_fn: .asciz "unknown function `{name}`"
.globl msg_sem_arg_type
msg_sem_arg_type:  .asciz "argument `{name}` expects {expected}, got {actual}"
.globl msg_generic_tparams
msg_generic_tparams: .asciz "generic declaration expects type parameters `<T>`"
.globl msg_generic_tparam_dup
msg_generic_tparam_dup: .asciz "duplicate type parameter `{name}`"
.globl msg_generic_arity
msg_generic_arity: .asciz "`{name}` expects {arity} type argument(s), got {actual}"
.globl msg_generic_infer
msg_generic_infer: .asciz "cannot infer type parameter `{name}` of `{fn}`"
.globl msg_generic_not_fn
msg_generic_not_fn: .asciz "`{name}` is not a generic function"
.globl msg_generic_zero
msg_generic_zero: .asciz "generic type parameter `{type}` cannot be zero-initialised here"
.globl msg_generic_struct_arity
msg_generic_struct_arity: .asciz "struct `{name}` expects {want} type argument(s), got {got}"
.globl msg_generic_struct_unknown
msg_generic_struct_unknown: .asciz "unknown generic struct `{name}`"
.globl msg_sem_fn_needs_targs
msg_sem_fn_needs_targs: .asciz "generic function `{name}` needs explicit type arguments to be used as a value"
.globl msg_sem_lambda_param
msg_sem_lambda_param: .asciz "lambda parameter `{name}` needs a type annotation"
.globl msg_sem_fn_arity
msg_sem_fn_arity:  .asciz "`{name}` expects {arity} argument(s), got {actual}"
.globl msg_sem_fn_arg
msg_sem_fn_arg:    .asciz "argument {index} of `{name}` expects {expected}, got {actual}"
.globl msg_sem_fn_generic_value
msg_sem_fn_generic_value: .asciz "generic function `{name}` is not a first-class value"
.globl msg_sem_not_callable
msg_sem_not_callable: .asciz "`{type}` is not callable"
.globl msg_sem_capture_unknown
msg_sem_capture_unknown: .asciz "closure captures unknown variable `{name}`"
.globl msg_sem_capture_missing
msg_sem_capture_missing: .asciz "`{name}` must be explicitly listed as inherited variable to be used inside a closure"
.globl msg_sem_ctif_context
msg_sem_ctif_context: .asciz "unexpected generic variable `{name}` in non-generic function `{fn}`"
.globl msg_sem_ctif_param
msg_sem_ctif_param: .asciz "`$if` compares unknown type parameter `{name}` of `{fn}`"
.globl msg_c_dup_var
msg_c_dup_var:     .asciz "duplicate variable `{name}`"
.globl msg_c_unknown_var
msg_c_unknown_var: .asciz "undefined variable: {name}"
.globl msg_c_unsupported_op
msg_c_unsupported_op: .asciz "unsupported operator: {op}"
.globl msg_c_unsupported_unop
msg_c_unsupported_unop: .asciz "unsupported unary operator: {op}"
.globl msg_c_unsupported_expr
msg_c_unsupported_expr: .asciz "unsupported expression node: {kind}"
.globl msg_c_unknown_struct
msg_c_unknown_struct: .asciz "unknown struct: {name}"
.globl msg_c_unknown_enum
msg_c_unknown_enum: .asciz "unknown enum: {name}"
.globl msg_c_unknown_enum_member
msg_c_unknown_enum_member: .asciz "unknown enum member: {enum}.{name}"
.globl msg_c_str_arg
msg_c_str_arg:     .asciz "str/string expects one argument"
.globl msg_c_unsupported_stmt
msg_c_unsupported_stmt: .asciz "unsupported statement node: {kind}"
.globl msg_c_bad_assign
msg_c_bad_assign:  .asciz "unsupported assignment target"
.globl msg_c_dup_method
msg_c_dup_method:  .asciz "duplicate method `{struct}.{name}`"
.globl msg_c_dup_struct
msg_c_dup_struct:  .asciz "duplicate struct `{name}`"
.globl msg_c_dup_field
msg_c_dup_field:   .asciz "duplicate field `{struct}.{name}`"
.globl msg_c_embed_pointer
msg_c_embed_pointer: .asciz "embedding `&{struct}` is not supported; use a named field"
.globl msg_sem_unknown_method
msg_sem_unknown_method: .asciz "struct {struct} has no method `{name}`"
.globl msg_sem_mut_receiver
msg_sem_mut_receiver: .asciz "mut method `{struct}.{name}` requires a mutable receiver"
.globl msg_sem_bad_receiver
msg_sem_bad_receiver: .asciz "cannot call method `{name}` on {type}"
.globl msg_sem_method_arg
msg_sem_method_arg: .asciz "method `{struct}.{name}` argument `{param}` expects {expected}, got {actual}"
.globl msg_sem_method_arity
msg_sem_method_arity: .asciz "method `{struct}.{name}` expects {arity} argument(s), got {actual}"
/* ---- default and variadic parameters -------------------------------- */
.globl msg_sem_arity_min
msg_sem_arity_min: .asciz "`{name}` expects at least {arity} argument(s), got {actual}"
.globl msg_sem_method_arity_min
msg_sem_method_arity_min: .asciz "method `{struct}.{name}` expects at least {arity} argument(s), got {actual}"
.globl msg_default_order
msg_default_order: .asciz "parameters with default values must come last"
.globl msg_default_type
msg_default_type: .asciz "default value of `{param}` has type {actual}, expected {expected}"
.globl msg_default_param
msg_default_param: .asciz "default value of `{param}` may not reference parameter `{other}`"
.globl msg_default_generic
msg_default_generic: .asciz "generic functions do not support default parameters"
.globl msg_default_ffi
msg_default_ffi: .asciz "C functions do not support default parameters"
.globl msg_default_lambda
msg_default_lambda: .asciz "function literals do not support default parameters"
.globl msg_variadic_last
msg_variadic_last: .asciz "the variadic parameter must be last"
.globl msg_variadic_default
msg_variadic_default: .asciz "the variadic parameter cannot have a default value"
.globl msg_variadic_type
msg_variadic_type: .asciz "the variadic parameter `{param}` needs an element type"
.globl msg_variadic_generic
msg_variadic_generic: .asciz "generic functions do not support variadic parameters"
.globl msg_variadic_ffi
msg_variadic_ffi: .asciz "C functions do not support variadic parameters"
.globl msg_variadic_lambda
msg_variadic_lambda: .asciz "function literals do not support variadic parameters"
.globl msg_spread_nonvariadic
msg_spread_nonvariadic: .asciz "`...` is only allowed in calls to variadic functions"
.globl msg_spread_not_array
msg_spread_not_array: .asciz "`...` needs an array argument, got {actual}"
.globl msg_spread_type
msg_spread_type: .asciz "spread argument has type {actual}, expected {expected}"
.globl msg_spread_position
msg_spread_position: .asciz "`...` is only allowed on the last argument"
.globl msg_default_value
msg_default_value: .asciz "`{name}` has default or variadic parameters; it cannot be used as a function value"
.globl msg_aot_defaults
msg_aot_defaults: .asciz "the AOT backend does not support default or variadic parameters yet"
.globl msg_unsafe_ptr
msg_unsafe_ptr: .asciz "`{name}`: pointer conversions are only allowed inside an unsafe block"
.globl msg_unsafe_operand
msg_unsafe_operand: .asciz "`{name}` expects an integer or a pointer, got `{type}`"
.globl msg_aot_unsafe
msg_aot_unsafe: .asciz "the AOT backend does not support unsafe blocks yet"
.globl msg_c_interface_mut
msg_c_interface_mut: .asciz "interface `{name}` methods use value receivers only"
.globl msg_c_interface_params
msg_c_interface_params: .asciz "interface `{name}` methods cannot have default or variadic parameters"
.globl msg_sem_unknown_interface
msg_sem_unknown_interface: .asciz "unknown interface: {name}"
.globl msg_sem_interface_method
msg_sem_interface_method: .asciz "interface {interface} has no method `{name}`"
.globl msg_sem_iface_impl
msg_sem_iface_impl: .asciz "struct {struct} does not implement interface {interface}"
.globl msg_sem_iface_zero
msg_sem_iface_zero: .asciz "interface {interface} has no zero value; declare it with an initializer"
.globl msg_sem_var_type
msg_sem_var_type: .asciz "cannot initialize `{name}` of type {expected} with {actual}"
.globl msg_module_private_interface
msg_module_private_interface: .asciz "interface `{name}` in module {module} is private"
.globl msg_sem_map_method
msg_sem_map_method: .asciz "map has no method `{name}`"
.globl msg_sem_map_arity
msg_sem_map_arity: .asciz "map method `{name}` expects {arity} argument(s), got {actual}"
.globl msg_sem_map_delete_mut
msg_sem_map_delete_mut: .asciz "map.delete requires a mutable map"
.globl msg_sem_array_append_mut
msg_sem_array_append_mut: .asciz "array append requires a mutable array"
.globl msg_sem_array_append_elem
msg_sem_array_append_elem: .asciz "array append value type mismatch"
.globl msg_sem_fixed_append
msg_sem_fixed_append: .asciz "cannot append to fixed array {type}"
.globl msg_sem_fixed_len
msg_sem_fixed_len: .asciz "fixed array [{length}]{elem} expects {length} element(s), got {actual}"
.globl msg_sem_typed_array_elem
msg_sem_typed_array_elem: .asciz "typed array element expects {expected}, got {actual}"
.globl msg_sem_shift_type
msg_sem_shift_type: .asciz "shift requires integer operands, got {left} and {right}"
.globl msg_sem_array_method
msg_sem_array_method: .asciz "array has no method `{name}`"
.globl msg_sem_string_method
msg_sem_string_method: .asciz "string has no method `{name}`"
.globl msg_sem_string_arity
msg_sem_string_arity: .asciz "string.{name} expects {arity} argument(s), got {actual}"
.globl msg_sem_string_arg
msg_sem_string_arg: .asciz "string.{name} argument expects {expected}, got {actual}"
.globl msg_sem_sort_type
msg_sem_sort_type: .asciz "cannot sort values of type {type}"
.globl msg_sem_sort_mut
msg_sem_sort_mut: .asciz "array.sort requires a mutable array"
.globl msg_aot_fixed_len
msg_aot_fixed_len: .asciz "fixed array length must be positive"
.globl msg_sem_not_lvalue
msg_sem_not_lvalue: .asciz "assignment target is not a variable, field or index"
.globl msg_aot_method_c_only
msg_aot_method_c_only: .asciz "struct methods are C-only; use the C backend"

/* ---- C FFI ----------------------------------------------------------- */
.globl msg_ffi_hash
msg_ffi_hash: .asciz "unsupported directive after `#`; only `#include` is allowed"
.globl msg_ffi_include
msg_ffi_include: .asciz "FFI include must be written as \"header\" or <header>"
.globl msg_ffi_variadic
msg_ffi_variadic: .asciz "C FFI variadic declarations are not supported"
.globl msg_ffi_type
msg_ffi_type: .asciz "unsupported C FFI type `{type}`"

.globl msg_opt_none_cmp
msg_opt_none_cmp: .asciz "`none` can only be compared with an `?T` value"
.globl msg_opt_none_return
msg_opt_none_return: .asciz "`none` can only be returned from an `?T` function; use `error(...)` for `!T`"

.globl msg_warn_unused_var
msg_warn_unused_var: .asciz "unused variable `{name}`"
.globl msg_warn_unused_import
msg_warn_unused_import: .asciz "unused import `{name}`"

/* ---- build cache (vcache.py) ----------------------------------------- */
.globl msg_cache_hit
msg_cache_hit:     .asciz "cache: hit {key}"
.globl msg_cache_write
msg_cache_write:   .asciz "vcache: error: cannot write cache entry: "
.globl msg_cache_stats
msg_cache_stats:   .asciz "cache: {entries} entries, {bytes} bytes in {path}"
.globl msg_cache_clear
msg_cache_clear:   .asciz "cache: removed {entries} entries ({bytes} bytes) from {path}"

/* ---- command-line usage (program name differs on Windows) ------------ */
.globl msg_usage_unix
msg_usage_unix:    .asciz "usage: v001 <file.v> [--tokens] [--ast]"
.globl msg_usage_win
msg_usage_win:     .asciz "usage: v001.exe <file.v> [--tokens] [--ast]"
