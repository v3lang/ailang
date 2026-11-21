/* =====================================================================
 * V 0.0.1 (assembly edition) -- global state
 * ===================================================================== */
.intel_syntax noprefix
.include "v001.inc"

.bss
/* ---- source text ---- */
.globl g_src
g_src:      .zero 8
.globl g_src_len
g_src_len:  .zero 8

/* ---- tokens ---- */
.globl g_tok_ptr
g_tok_ptr:  .zero 8
.globl g_tok_count
g_tok_count: .zero 8
.globl g_tok_pos
g_tok_pos:  .zero 8
.globl tok_buf
tok_buf:    .zero TOKBYTES+0

/* ---- AST arena ---- */
.globl g_node_cur
g_node_cur: .zero 8
.globl g_node_end
g_node_end: .zero 8
.globl node_buf
node_buf:   .zero NODEBYTES+0

/* ---- function table ---- */
.globl g_fn_count
g_fn_count: .zero 8
.globl fn_buf
fn_buf:     .zero FNBYTES+0

/* ---- interpreter state ---- */
.globl g_cur_frame
g_cur_frame: .zero 8
.globl g_ret_tag
g_ret_tag:  .zero 8
.globl g_ret_data
g_ret_data: .zero 8
.globl g_have_ret
g_have_ret: .zero 8

/* ---- heap ---- */
.globl g_heap_cur
g_heap_cur: .zero 8
.globl g_heap_end
g_heap_end: .zero 8
.globl heap_buf
heap_buf:   .zero HEAPSZ+0

/* ---- cli ---- */
.globl g_argc
g_argc:     .zero 8
.globl g_argv
g_argv:     .zero 8
.globl g_argv_synth
g_argv_synth: .zero 512
.globl g_dbg_tokens
g_dbg_tokens: .zero 8
.globl g_dbg_ast
g_dbg_ast: .zero 8
.globl g_main_fn
g_main_fn:  .zero 8
.globl g_loop_depth
g_loop_depth: .zero 8
.globl g_struct_count
g_struct_count: .zero 8
.globl struct_buf
struct_buf: .zero 36864

.section .note.GNU-stack,"",@progbits
