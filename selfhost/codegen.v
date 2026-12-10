// selfhost/codegen.v -- the C code generator (vlib/compiler/vtcc.py `CGen`)
// rewritten in the V subset for the C-output differential (batch F3).
//
//   codegen.exe <file.v> <out.c>
//
// The output must match `vtcc.py --no-opt` byte for byte, so every emit()
// here mirrors one emit() in vtcc.py: same order, same strings, same indent.
// Anything not covered yet reports a `codegen: unsupported ...` diagnostic and
// exits 4, which keeps the differential honest instead of emitting bad C.
module main

import os
import vlex
import vparse

// Every tag stored as an integer payload (vtcc.py INT_TAGS plus the runtime
// zero tags this subset numbers the same way).
const t_anysum = -2
const t_obj = 100
const t_enum_base = 200

struct G {
mut:
	out        []string
	indent     int
	uid        int
	label_id   int
	includes   []string
	funcs      []vparse.FnDecl
	methods    []vparse.MethodDecl
	structs    []vparse.StructDecl
	enums      []vparse.EnumDecl
	names      map[string]int
	var_types  map[string]string
	var_mut    map[string]bool
	loop_cont  []string
	current    string
	src_path   string
}

// ---------------------------------------------------------------- utilities

fn indent_text(level int) string {
	mut text := ''
	mut i := 0
	for i < level {
		text = text + '    '
		i = i + 1
	}
	return text
}

fn (mut g G) emit(line string) {
	if line == '' {
		g.out << ''
		return
	}
	g.out << (indent_text(g.indent) + line)
}

fn (mut g G) label(prefix string) string {
	g.label_id = g.label_id + 1
	return prefix + '_' + str(g.label_id)
}

fn (g G) c_name(name string) string {
	return 'v_' + name
}

fn (g G) c_field(name string) string {
	return 'f_' + name
}

fn (g G) c_func(name string) string {
	return 'fn_' + name
}

fn (g G) c_fnv(name string) string {
	return 'v_fnv_' + name
}

fn (mut g G) fail(what string) {
	eprintln('codegen: unsupported ' + what)
	exit(4)
}

// ---------------------------------------------------------------- symbols

fn (mut g G) declare(name string, mutable bool, stype string) {
	g.var_mut[name] = mutable
	if stype != '' {
		g.var_types[name] = stype
	}
}

fn (g G) has_var(name string) bool {
	return name in g.var_mut
}

fn (mut g G) push_scope() {
}

fn (mut g G) pop_scope() {
}

// ---------------------------------------------------------------- literals

fn (g G) c_string(text string) string {
	mut out := '"'
	mut i := 0
	for i < text.len {
		ch := text[i]
		if ch == '\\' {
			out = out + '\\\\'
		} else if ch == '"' {
			out = out + '\\"'
		} else if ch == '\n' {
			out = out + '\\n'
		} else if ch == '\t' {
			out = out + '\\t'
		} else if ch == '\r' {
			out = out + '\\r'
		} else if ch == '\x00' {
			out = out + '\\0'
		} else {
			out = out + ch
		}
		i = i + 1
	}
	return out + '"'
}

fn (g G) zero_for(ftype string) string {
	if ftype == 'string' {
		return 'v_str("")'
	}
	if ftype == 'bool' {
		return 'v_bool(0)'
	}
	if ftype == 'void' {
		return 'v_void()'
	}
	if ftype == 'f32' {
		return 'v_float_tag(0.0, 18)'
	}
	if ftype == 'f64' {
		return 'v_float_tag(0.0, 19)'
	}
	if ftype == 'voidptr' {
		return 'v_ptr(NULL)'
	}
	return 'v_int(0)'
}

fn type_tag(name string) int {
	if name == 'int' {
		return 0
	}
	if name == 'string' {
		return 1
	}
	if name == 'bool' {
		return 2
	}
	if name == 'i8' {
		return 10
	}
	if name == 'i16' {
		return 11
	}
	if name == 'i32' {
		return 12
	}
	if name == 'i64' {
		return 13
	}
	if name == 'u8' {
		return 14
	}
	if name == 'u16' {
		return 15
	}
	if name == 'u32' {
		return 16
	}
	if name == 'u64' {
		return 17
	}
	if name == 'f32' {
		return 18
	}
	if name == 'f64' {
		return 19
	}
	if name == 'byte' {
		return 14
	}
	if name == 'rune' {
		return 12
	}
	if name == 'voidptr' {
		return 22
	}
	return -3
}

fn is_cast_type(name string) bool {
	tag := type_tag(name)
	return tag != -3 && name != 'voidptr'
}

fn int_payload(node vparse.Node) int {
	if node.kids.len == 0 {
		return vparse.str_int(node.text)
	}
	return vparse.str_int(node.kids[0].text)
}

fn lit_text(node vparse.Node) string {
	if node.kids.len == 0 {
		return node.text
	}
	return node.kids[0].text
}

// ---------------------------------------------------------------- program

fn (mut g G) program() string {
	g.out = []string{}
	for inc in g.includes {
		g.out << ('#include ' + inc)
	}
	g.out << '#include "funcs.c"'
	g.out << ''
	g.out << 'static Value v_zero(long long tag);'
	g.out << 'static Value v_cast(Value v, long long tag);'
	g.out << 'static Value v_to_str(Value v);'
	g.structs_code()
	g.zero_code()
	for f in g.funcs {
		g.emit('Value ' + g.c_func(f.name) + '(' + g.proto_sig(f) + ');')
	}
	for f in g.funcs {
		g.emit('static Value ' + g.c_fnv(f.name) + '(Value, Value *, long long);')
	}
	for name in g.funcs {
		g.function(name)
	}
	g.fn_wrappers_code()
	g.emit('int main(int argc, char **argv) {')
	g.indent = g.indent + 1
	g.emit('int i;')
	g.emit('g_argc = argc + 1;')
	g.emit('g_argv = (char **)malloc(sizeof(char *) * (size_t)(g_argc + 1));')
	g.emit('if (!g_argv) return 2;')
	g.emit('g_argv[0] = argv[0];')
	g.emit('g_argv[1] = (char *)' + g.c_string(g.src_path) + ';')
	g.emit('for (i = 1; i < argc; i++) g_argv[i + 1] = argv[i];')
	g.emit('g_argv[g_argc] = 0;')
	g.emit('g_struct_str = v_struct_str_dispatch;')
	g.emit('g_enum_str = v_enum_str_dispatch;')
	g.emit('Value r = fn_main();')
	g.emit('return (int)v_to_i(r);')
	g.indent = g.indent - 1
	g.emit('}')
	return vparse.join_str(g.out, '\n') + '\n'
}

fn (g G) func_sig(decl vparse.FnDecl) string {
	mut parts := []string{}
	for p in decl.params {
		parts << ('Value ' + g.c_name(p))
	}
	if parts.len == 0 {
		return 'void'
	}
	return vparse.join_str(parts, ', ')
}

fn (g G) proto_sig(decl vparse.FnDecl) string {
	mut parts := []string{}
	for p in decl.params {
		parts << 'Value'
	}
	if parts.len == 0 {
		return 'void'
	}
	return vparse.join_str(parts, ', ')
}

fn (mut g G) structs_code() {
	if g.structs.len > 0 {
		g.fail('struct definitions')
	}
	g.emit('static Value v_struct_str_dispatch(long long sid, Value v) {')
	g.indent = g.indent + 1
	g.emit('switch (sid) {')
	g.indent = g.indent + 1
	g.emit('default: return v_str("<struct>");')
	g.indent = g.indent - 1
	g.emit('}')
	g.indent = g.indent - 1
	g.emit('}')
	g.emit('static Value v_enum_str_dispatch(long long eid, Value v) {')
	g.indent = g.indent + 1
	g.emit('switch (eid) {')
	g.indent = g.indent + 1
	g.emit('default: return v_str("<enum>");')
	g.indent = g.indent - 1
	g.emit('}')
	g.emit('return v_str("<enum>");')
	g.indent = g.indent - 1
	g.emit('}')
}

fn (mut g G) zero_code() {
	g.emit('static Value v_zero(long long tag) {')
	g.indent = g.indent + 1
	g.emit('switch (tag) {')
	g.indent = g.indent + 1
	g.emit('case ' + str(t_anysum) + ': return v_void();')
	g.emit('case 0: return v_int(0);')
	g.emit('case 1: return v_str("");')
	g.emit('case 2: return v_bool(0);')
	g.emit('case 3: return v_arr_new();')
	g.emit('case 4: return v_map_new();')
	g.emit('case 5: return v_opt_err(v_str(""));')
	mut tag := 10
	for tag < 18 {
		g.emit('case ' + str(tag) + ': return v_int(0);')
		tag = tag + 1
	}
	g.emit('case 18: return v_float_tag(0.0, 18);')
	g.emit('case 19: return v_float_tag(0.0, 19);')
	g.emit('case 22: return v_ptr(NULL);')
	g.emit('default: return v_int(0);')
	g.indent = g.indent - 1
	g.emit('}')
	g.indent = g.indent - 1
	g.emit('}')
}

fn (mut g G) function(decl vparse.FnDecl) {
	g.current = decl.ret
	for p in decl.params {
		g.declare(p, false, '')
	}
	g.emit('Value ' + g.c_func(decl.name) + '(' + g.func_sig(decl) + ') {')
	g.indent = g.indent + 1
	body := decl.body
	for st in body {
		g.stmt(st)
	}
	if decl.ret == '' || decl.ret == 'void' {
		g.emit('return v_void();')
	} else {
		g.emit('return v_void();')
	}
	g.indent = g.indent - 1
	g.emit('}')
}

fn (mut g G) fn_wrappers_code() {
	for f in g.funcs {
		g.emit('static Value ' + g.c_fnv(f.name) + '(Value recv, Value *args, long long argc) {')
		g.indent = g.indent + 1
		g.emit('(void)recv;')
		g.emit('(void)argc;')
		mut args := []string{}
		mut i := 0
		for i < f.params.len {
			args << ('args[' + str(i) + ']')
			i = i + 1
		}
		g.emit('return ' + g.c_func(f.name) + '(' + vparse.join_str(args, ', ') + ');')
		g.indent = g.indent - 1
		g.emit('}')
	}
}

// ---------------------------------------------------------------- expr

fn (mut g G) expr(node vparse.Node) string {
	if node.tag == 'int' {
		return 'v_int(' + str(int_payload(node)) + ')'
	}
	if node.tag == 'bool' {
		text := lit_text(node)
		if text == 'true' {
			return 'v_bool(1)'
		}
		return 'v_bool(0)'
	}
	if node.tag == 'str' {
		return 'v_str(' + g.c_string(lit_text(node)) + ')'
	}
	if node.tag == 'voidzero' {
		return 'v_void()'
	}
	if node.tag == 'zero' {
		return 'v_zero(' + str(int_payload(node)) + ')'
	}
	if node.tag == 'var' {
		name := lit_text(node)
		if g.has_var(name) {
			return g.c_name(name)
		}
		return g.c_name(name)
	}
	if node.tag == 'bin' {
		return g.bin_expr(node)
	}
	if node.tag == 'un' {
		op := lit_text(node.kids[0])
		val := g.expr(node.kids[1])
		if op == '-' {
			return 'v_neg(' + val + ')'
		}
		if op == '!' {
			return 'v_not(' + val + ')'
		}
		g.fail('unary operator ' + op)
	}
	if node.tag == 'len' {
		return 'v_len(' + g.expr(node.kids[0]) + ')'
	}
	if node.tag == 'istr' {
		parts := node.kids[0].kids
		if parts.len == 0 {
			return 'v_str("")'
		}
		mut out := g.value_for('string', parts[0])
		mut i := 1
		for i < parts.len {
			out = 'v_add(' + out + ', ' + g.value_for('string', parts[i]) + ')'
			i = i + 1
		}
		return out
	}
	if node.tag == 'call' {
		return g.call_expr(node)
	}
	g.fail('expression ' + node.tag)
	return 'v_void()'
}

fn (mut g G) bin_expr(node vparse.Node) string {
	op := lit_text(node.kids[0])
	left := g.expr(node.kids[1])
	right := g.expr(node.kids[2])
	if op == '+' {
		return 'v_add(' + left + ', ' + right + ')'
	}
	if op == '-' {
		return 'v_sub(' + left + ', ' + right + ')'
	}
	if op == '*' {
		return 'v_mul(' + left + ', ' + right + ')'
	}
	if op == '/' {
		return 'v_div(' + left + ', ' + right + ')'
	}
	if op == '%' {
		return 'v_mod(' + left + ', ' + right + ')'
	}
	if op == '==' {
		return 'v_eq(' + left + ', ' + right + ')'
	}
	if op == '!=' {
		return 'v_ne(' + left + ', ' + right + ')'
	}
	if op == '<' {
		return 'v_lt(' + left + ', ' + right + ')'
	}
	if op == '<=' {
		return 'v_le(' + left + ', ' + right + ')'
	}
	if op == '>' {
		return 'v_gt(' + left + ', ' + right + ')'
	}
	if op == '>=' {
		return 'v_ge(' + left + ', ' + right + ')'
	}
	if op == '&&' {
		return 'v_bool(v_truth(' + left + ') && v_truth(' + right + '))'
	}
	if op == '||' {
		return 'v_bool(v_truth(' + left + ') || v_truth(' + right + '))'
	}
	g.fail('binary operator ' + op)
	return 'v_void()'
}

fn (mut g G) call_expr(node vparse.Node) string {
	callee := node.kids[0]
	args_node := node.kids[1]
	if callee.tag != 'lit' {
		g.fail('call on expression')
	}
	name := callee.text
	if name == 'println' || name == 'print' || name == 'eprintln' {
		mut fn_name := 'v_println_n'
		if name == 'print' {
			fn_name = 'v_print_n'
		}
		if name == 'eprintln' {
			fn_name = 'v_eprintln_n'
		}
		mut args := []string{}
		for a in args_node.kids {
			args << g.print_arg(a)
		}
		if args.len == 0 {
			return '(' + fn_name + '(0, (Value *)0), v_void())'
		}
		call := fn_name + '(' + str(args.len) + ', (Value[' + str(args.len) + ']){' + vparse.join_str(args, ', ') + '})'
		return '(' + call + ', v_void())'
	}
	if name == 'int' {
		return 'v_int(v_to_i(' + g.expr(args_node.kids[0]) + '))'
	}
	if name == 'bool' {
		return 'v_bool(v_truth(' + g.expr(args_node.kids[0]) + '))'
	}
	if name == 'str' || name == 'string' {
		return 'v_to_str(' + g.expr(args_node.kids[0]) + ')'
	}
	if name == 'exit' {
		return 'v_exit(' + g.expr(args_node.kids[0]) + ')'
	}
	if is_cast_type(name) {
		return 'v_cast(' + g.expr(args_node.kids[0]) + ', ' + str(type_tag(name)) + ')'
	}
	if name == 'voidptr' {
		return 'v_ptr((void *)(uintptr_t)v_to_i(' + g.expr(args_node.kids[0]) + '))'
	}
	if name == 'argc' {
		return 'v_argc()'
	}
	if name == 'arg' {
		return 'v_arg(' + g.expr(args_node.kids[0]) + ')'
	}
	if name == 'chr' {
		return 'v_chr(' + g.expr(args_node.kids[0]) + ')'
	}
	if name == 'read_file' {
		return 'v_read_file(' + g.expr(args_node.kids[0]) + ')'
	}
	if name == 'write_file' {
		return 'v_write_file(' + g.expr(args_node.kids[0]) + ', ' + g.expr(args_node.kids[1]) + ', 0)'
	}
	if name == 'append_file' {
		return 'v_write_file(' + g.expr(args_node.kids[0]) + ', ' + g.expr(args_node.kids[1]) + ', 1)'
	}
	mut args := []string{}
	for a in args_node.kids {
		args << g.expr(a)
	}
	return g.c_func(name) + '(' + vparse.join_str(args, ', ') + ')'
}

fn (mut g G) print_arg(node vparse.Node) string {
	return g.expr(node)
}

// ---------------------------------------------------------------- stmts

fn (mut g G) stmt(node vparse.Node) {
	if node.tag == 'set' {
		g.set_stmt(node.kids[0], node.kids[1])
		return
	}
	if node.tag == 'inc' {
		name := lit_text(node.kids[0])
		if !g.has_var(name) {
			g.fail('inc on unknown name ' + name)
		}
		g.emit(g.c_name(name) + ' = v_inc(' + g.c_name(name) + ', ' + str(int_payload(node.kids[1])) + ');')
		return
	}
	if node.tag == 'expr' {
		g.emit(g.expr(node.kids[0]) + ';')
		return
	}
	if node.tag == 'vardecl' {
		name := lit_text(node.kids[0])
		mutable := lit_text(node.kids[2]) == 'true'
		mut idx := 3
		for idx < node.kids.len {
			idx = idx + 1
		}
		value := g.expr(node.kids[1])
		g.declare(name, mutable, '')
		g.emit('Value ' + g.c_name(name) + ' = ' + value + ';')
		return
	}
	if node.tag == 'return' {
		if node.kids.len == 0 {
			g.emit('return v_void();')
			return
		}
		if node.kids[0].tag == 'nil' {
			g.emit('return v_void();')
			return
		}
		g.emit('return ' + g.expr(node.kids[0]) + ';')
		return
	}
	if node.tag == 'if' {
		g.emit('if (v_truth(' + g.expr(node.kids[0]) + ')) {')
		g.indent = g.indent + 1
		g.block(node.kids[1].kids)
		g.indent = g.indent - 1
		g.emit('}')
		if node.kids.len > 2 && node.kids[2].tag != 'nil' {
			g.emit('else {')
			g.indent = g.indent + 1
			tail := node.kids[2]
			if tail.tag == 'block' {
				g.block(tail.kids[0].kids)
			} else {
				g.stmt(tail)
			}
			g.indent = g.indent - 1
			g.emit('}')
		}
		return
	}
	if node.tag == 'for' {
		g.for_stmt(node)
		return
	}
	if node.tag == 'break' {
		g.emit('break;')
		return
	}
	if node.tag == 'cont' {
		if g.loop_cont.len == 0 {
			g.fail('continue outside loop')
		}
		g.emit('goto ' + g.loop_cont[g.loop_cont.len - 1] + ';')
		return
	}
	if node.tag == 'block' {
		g.emit('{')
		g.indent = g.indent + 1
		g.block(node.kids[0].kids)
		g.indent = g.indent - 1
		g.emit('}')
		return
	}
	g.fail('statement ' + node.tag)
}

fn (mut g G) set_stmt(target vparse.Node, value vparse.Node) {
	if target.tag == 'var' {
		name := lit_text(target)
		if g.has_var(name) {
			if !g.var_mut[name] {
				g.fail('assign to immutable ' + name)
			}
			g.emit(g.c_name(name) + ' = ' + g.value_for(g.var_types[name], value) + ';')
			return
		}
		g.declare(name, false, '')
		g.emit('Value ' + g.c_name(name) + ' = ' + g.expr(value) + ';')
		return
	}
	g.fail('assignment target ' + target.tag)
}

fn (mut g G) value_for(ftype string, node vparse.Node) string {
	return g.expr(node)
}

fn (mut g G) block(stmts []vparse.Node) {
	g.push_scope()
	for st in stmts {
		g.stmt(st)
	}
	g.pop_scope()
}

fn (mut g G) for_stmt(node vparse.Node) {
	init := node.kids[0]
	cond := node.kids[1]
	post := node.kids[2]
	body := node.kids[3]
	g.emit('{')
	g.indent = g.indent + 1
	g.push_scope()
	if init.tag != 'nil' {
		g.stmt(init)
	}
	cont_label := g.label('for_cont')
	g.loop_cont << cont_label
	g.emit('for (;;) {')
	g.indent = g.indent + 1
	g.emit('if (!v_truth(' + g.expr(cond) + ')) break;')
	g.block(body.kids)
	g.emit(cont_label + ': ;')
	if post.tag != 'nil' {
		g.stmt(post)
	}
	g.indent = g.indent - 1
	g.emit('}')
	g.loop_cont = g.loop_cont[..g.loop_cont.len - 1]
	g.pop_scope()
	g.indent = g.indent - 1
	g.emit('}')
}

// ---------------------------------------------------------------- entry

fn main() {
	args := os.args()
	if args.len < 4 {
		eprintln('usage: codegen.exe <file.v> <out.c>')
		exit(2)
	}
	src_path := args[2]
	out_path := args[3]
	src := os.read_file(src_path)
	toks := vlex.tokenize(src)
	mut p := vparse.new_parser(toks)
	p.parse_program()
	if p.bad {
		eprintln('codegen: parse error: ' + p.errtxt)
		exit(3)
	}
	mut g := G{
		includes: p.includes
		funcs: p.funcs
		methods: p.methods
		structs: p.structs
		enums: p.enums
		src_path: src_path
	}
	if p.imports.len > 0 {
		g.fail('imports')
	}
	vmod := os.join_path(os.dir(src_path), 'v.mod')
	if os.exists(vmod) {
		g.fail('v.mod module directory')
	}
	if p.consts_n.len > 0 {
		g.fail('constants')
	}
	if p.sums_n.len > 0 {
		g.fail('sum types')
	}
	if p.ifaces.len > 0 {
		g.fail('interfaces')
	}
	if p.gfns.len > 0 || p.gmethods.len > 0 || p.gstructs.len > 0 {
		g.fail('generics')
	}
	text := g.program()
	os.write_file(out_path, text)
}