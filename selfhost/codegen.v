// selfhost/codegen.v -- the C code generator (vlib/compiler/vtcc.py `CGen`)
// rewritten in the V subset for the C-output differential (batch F3).
//
//   vlang <file.v> [-o out] [-c] [-k] [--cc name] [-v] [-h]
//
// 作为自举编译器，默认一步出可执行文件：生成 C、把裁剪后的运行时写到 C 旁边、
// 调 C 编译器；`-c` 只出 C。C 代码必须与 `vtcc.py --no-opt` 逐字节一致，所以
// 这里每个 emit() 都对应 vtcc.py 里的同一个 emit()：同顺序、同字符串、同缩进。
// 未覆盖的构造报 `codegen: unsupported ...` 并退出 4，避免悄悄生成坏 C。
module main

import os
import vlex
import vparse
import vmodules
import vtypes
import vdriver
import vtrim
import vsem
import vcache
import viropt

// Every tag stored as an integer payload (vtcc.py INT_TAGS plus the runtime
// zero tags this subset numbers the same way).
const t_anysum = -2
const msg_sum_as_head = 'cannot `as` cast `'
const msg_sum_as_mid = '` to `'
const msg_sum_as_tail = '`: value holds a different member'
const t_str = 1
const t_arr = 3
const t_map = 4
const t_fn = 20
const t_obj = 100
const t_enum_base = 200

struct G {
mut:
	out        []string
	indent     int
	uid        int
	seq_id     int
	no_hoist   int
	label_id   int
	includes   []string
	funcs      []vparse.FnDecl
	methods    []vparse.MethodDecl
	structs    []vparse.StructDecl
	enums      []vparse.EnumDecl
	sums       []string
	sums_t     []string
	alias_names []string
	alias_types []string
	ifaces     []vparse.IfaceDecl
	gfns       []vparse.MethodDecl
	gmethods   []vparse.MethodDecl
	gstructs   []vparse.GStruct
	consts_n   []string
	consts_v   []vparse.Node
	defers     []vparse.Node
	narrow_n   []string
	narrow_t   []string
	narrow_x   []string
	nres_n     string
	nres_t     string
	nres_x     string
	names      map[string]int
	var_types  map[string]string
	var_mut    map[string]bool
	labels     map[string]string
	loop_cont  []string
	current    string
	cur_fn     string
	src_path   string
	current_str_type string
    last_method int
	lambda_defs []string
	lambda_seq int
	lambda_proto_at int
	fn_methods map[string]int
}

// ---------------------------------------------------------------- utilities

// ------------------------------------------------------------------ lambdas

// Names read by a lambda body, in first-use order, skipping nested lambdas
// (they resolve their own captures).
fn ref_names(node vparse.Node) []string {
	mut out := []string{}
	if node.tag == 'lambda' {
		return out
	}
	if node.tag == 'var' {
		out << lit_text(node)
		return out
	}
	if node.tag == 'set' || node.tag == 'inc' {
		if node.kids.len > 0 && node.kids[0].tag == 'var' {
			out << lit_text(node.kids[0])
		}
		return out
	}
	for k in node.kids {
		for r in ref_names(k) {
			out << r
		}
	}
	return out
}

// Names declared inside a lambda body: locals shadow captures.
fn decl_names(node vparse.Node) []string {
	mut out := []string{}
	if node.tag == 'lambda' {
		return out
	}
	if node.tag == 'vardecl' {
		out << lit_text(node.kids[0])
		return out
	}
	if node.tag == 'forin' {
		for k in node.kids[0].kids {
			out << lit_text(k)
		}
		return out
	}
	if node.tag == 'for' {
		first := node.kids[0]
		if first.tag == 'vardecl' {
			out << lit_text(first.kids[0])
		}
	}
	for k in node.kids {
		for r in decl_names(k) {
			out << r
		}
	}
	return out
}

fn (mut g G) lambda_value(node vparse.Node) string {
	lam_id := g.lambda_seq
	g.lambda_seq = g.lambda_seq + 1
	mut params := []string{}
	for k in node.kids[0].kids {
		params << lit_text(k)
	}
	mut ptypes := []string{}
	for p in node.kids[1].kids {
		mut pt := ''
		if p.kids.len > 0 {
			pt = lit_text(p.kids[0])
		}
		ptypes << pt
	}
	ret := lit_text(node.kids[2])
	body := node.kids[3].kids
	mut explicit := []string{}
	if node.kids.len > 5 && node.kids[5].tag == 'list' {
		for c in node.kids[5].kids {
			explicit << lit_text(c)
		}
	}
	mut cap_names := []string{}
	mut cap_types := []string{}
	if explicit.len > 0 {
		for c in explicit {
			if vparse.name_in(cap_names, c) {
				continue
			}
			cap_names << c
			cap_types << g.norm(g.var_type(c))
		}
	} else {
		mut decls := []string{}
		for p in params {
			decls << p
		}
		for st in body {
			for d in decl_names(st) {
				decls << d
			}
		}
		for st in body {
			for r in ref_names(st) {
				if vparse.name_in(decls, r) || vparse.name_in(cap_names, r) {
					continue
				}
				if g.has_var(r) {
					cap_names << r
					cap_types << g.norm(g.var_type(r))
				}
			}
		}
	}
	saved_out := g.out
	saved_indent := g.indent
	saved_ret := g.current
	saved_fn := g.cur_fn
	saved_defers := g.defers
	saved_loops := g.loop_cont
	saved_types := copy_types(g.var_types)
	saved_mut := copy_mut(g.var_mut)
	g.out = []string{}
	g.indent = 1
	g.current = ret
	g.cur_fn = g.cur_fn + ':lambda'
	g.defers = []vparse.Node{}
	g.loop_cont = []string{}
	mut i := 0
	for i < cap_names.len {
		g.declare(cap_names[i], false, cap_types[i])
		i = i + 1
	}
	i = 0
	for i < params.len {
		mut pt := ''
		if i < ptypes.len {
			pt = g.norm(ptypes[i])
		}
		g.declare(params[i], false, pt)
		i = i + 1
	}
	for st in body {
		g.stmt(st)
	}
	g.emit_defers()
	g.emit('return v_void();')
	emitted := g.out
	g.indent = saved_indent
	g.out = saved_out
	g.current = saved_ret
	g.cur_fn = saved_fn
	g.defers = saved_defers
	g.loop_cont = saved_loops
	g.var_types = saved_types
	g.var_mut = saved_mut
	mut lines := []string{}
	lines << ('static Value v_lam_' + str(lam_id) + '(Value env, Value *args, long long argc) {')
	lines << '    (void)argc;'
	if cap_names.len > 0 {
		lines << '    Arr *cap = (Arr *)env.u.p;'
		i = 0
		for i < cap_names.len {
			lines << ('    Value ' + g.c_name(cap_names[i]) + ' = cap->data[' + str(i) + '];')
			i = i + 1
		}
	}
	i = 0
	for i < params.len {
		lines << ('    Value ' + g.c_name(params[i]) + ' = args[' + str(i) + '];')
		i = i + 1
	}
	for line in emitted {
		lines << line
	}
	lines << '}'
	g.lambda_defs << vparse.join_str(lines, '\n')
	if cap_names.len == 0 {
		return 'v_fn_new(v_lam_' + str(lam_id) + ', v_void())'
	}
	mut vals := []string{}
	for c in cap_names {
		vals << g.c_name(c)
	}
	n := str(cap_names.len)
	return 'v_fn_new(v_lam_' + str(lam_id) + ', v_clo_env((Value[' + n + ']){' + vparse.join_str(vals, ', ') + '}, ' + n + '))'
}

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

fn (mut g G) insert_lines(pos int, lines []string) {
	if lines.len == 0 {
		return
	}
	mut out := []string{}
	mut i := 0
	for i < g.out.len {
		if i == pos {
			for line in lines {
				out << line
			}
		}
		out << g.out[i]
		i = i + 1
	}
	if pos >= g.out.len {
		for line in lines {
			out << line
		}
	}
	g.out = out
}

fn (mut g G) label(prefix string) string {
	g.label_id = g.label_id + 1
	return prefix + '_' + str(g.label_id)
}

fn (g G) c_name(name string) string {
	return 'v_' + name.replace('.', '__')
}

fn (g G) c_field(name string) string {
	return 'f_' + name
}

fn (g G) c_func(name string) string {
	return 'fn_' + name.replace('.', '__')
}

fn (g G) c_fnv(name string) string {
	return 'v_fnv_' + name.replace('.', '__')
}

fn (mut g G) fail(what string) {
	eprintln('codegen: unsupported ' + what)
	exit(4)
}

// ---------------------------------------------------------------- symbols

fn copy_types(m map[string]string) map[string]string {
	mut out := map[string]string{}
	for k in m.keys() {
		out[k] = m[k]
	}
	return out
}

fn copy_mut(m map[string]bool) map[string]bool {
	mut out := map[string]bool{}
	for k in m.keys() {
		out[k] = m[k]
	}
	return out
}

fn (mut g G) declare(name string, mutable bool, stype string) {
	g.var_mut[name] = mutable
	if stype != '' {
		g.var_types[name] = stype
	}
}

fn (g G) var_type(name string) string {
	if name in g.var_types {
		return g.var_types[name]
	}
	return ''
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

// ---------------------------------------------------------------- type tables

fn (g G) struct_index(name string) int {
	mut i := 0
	for i < g.structs.len {
		if g.structs[i].name == name {
			return i
		}
		i = i + 1
	}
	return -1
}

fn (g G) struct_known(name string) bool {
	return g.struct_index(name) >= 0
}

fn (g G) struct_fields(name string) []vparse.Field {
	idx := g.struct_index(name)
	if idx < 0 {
		return []vparse.Field{}
	}
	return g.structs[idx].fields
}

fn (g G) field_index(parent string, field string) int {
	fields := g.struct_fields(parent)
	mut i := 0
	for i < fields.len {
		if fields[i].name == field {
			return i
		}
		i = i + 1
	}
	return -1
}

fn (g G) field_type_of(parent string, field string) string {
	fields := g.struct_fields(parent)
	mut i := 0
	for i < fields.len {
		if fields[i].name == field {
			return g.norm(fields[i].typ)
		}
		i = i + 1
	}
	return ''
}

fn (g G) enum_index(name string) int {
	mut i := 0
	for i < g.enums.len {
		if g.enums[i].name == name {
			return i
		}
		i = i + 1
	}
	return -1
}

fn (g G) enum_known(name string) bool {
	return g.enum_index(name) >= 0
}

fn (g G) sum_known(name string) bool {
	mut i := 0
	for i < g.sums.len {
		if g.sums[i] == name {
			return true
		}
		i = i + 1
	}
	return false
}

fn (g G) iface_index(name string) int {
	mut i := 0
	for i < g.ifaces.len {
		if g.ifaces[i].name == name {
			return i
		}
		i = i + 1
	}
	return -1
}

fn (g G) iface_known(name string) bool {
	return g.iface_index(name) >= 0
}

fn (g G) iface_method_index(iface string, name string) int {
	ii := g.iface_index(iface)
	if ii < 0 {
		return -1
	}
	methods := g.ifaces[ii].methods
	mut i := 0
	for i < methods.len {
		if methods[i].name == name {
			return i
		}
		i = i + 1
	}
	return -1
}

fn (g G) iface_c_name(iface string, name string) string {
	return 'fn_iface_' + iface.replace('.', '__') + '_' + name.replace('.', '__')
}

// True when every interface method has a matching value-receiver method.
fn (mut g G) implements_iface(sname string, iface string) bool {
	ii := g.iface_index(iface)
	if ii < 0 {
		return false
	}
	for want in g.ifaces[ii].methods {
		mi := g.method_index(sname, want.name)
		if mi < 0 {
			return false
		}
		m := g.methods[mi]
		if m.mutable || m.pointer {
			return false
		}
		if g.norm(want.ret) != g.norm(m.ret) {
			return false
		}
		if want.ptypes.len != m.ptypes.len {
			return false
		}
		mut k := 0
		for k < want.ptypes.len {
			if g.norm(want.ptypes[k]) != g.norm(m.ptypes[k]) {
				return false
			}
			k = k + 1
		}
	}
	return true
}

fn (g G) method_index(owner string, name string) int {
	ow := g.norm(owner)
	mut i := 0
	for i < g.methods.len {
		if g.methods[i].name == name && g.norm(g.methods[i].owner) == ow {
			return i
		}
		i = i + 1
	}
	return -1
}

fn (g G) method_known(owner string, name string) bool {
	return g.method_index(owner, name) >= 0
}

fn (g G) fn_index(name string) int {
	mut i := 0
	for i < g.funcs.len {
		if g.funcs[i].name == name {
			return i
		}
		i = i + 1
	}
	return -1
}

fn (g G) fn_known(name string) bool {
	return g.fn_index(name) >= 0
}

fn (g G) fn_ret(name string) string {
	idx := g.fn_index(name)
	if idx < 0 {
		return ''
	}
	return g.norm(g.funcs[idx].ret)
}

fn (g G) fn_ptypes(name string) []string {
	idx := g.fn_index(name)
	if idx < 0 {
		return []string{}
	}
	mut out := []string{}
	for t in g.funcs[idx].ptypes {
		out << g.norm(t)
	}
	return out
}

fn (g G) mret_parts(t string) []string {
	parts, ok := vparse.multi_return_types(t)
	if !ok {
		return []string{}
	}
	return parts
}

fn (g G) out_param_defs(ret string) []string {
	mut out := []string{}
	parts := g.mret_parts(g.norm(ret))
	mut i := 0
	for i < parts.len {
		out << ('Value *r' + str(i))
		i = i + 1
	}
	return out
}

fn (g G) out_param_types(ret string) []string {
	mut out := []string{}
	parts := g.mret_parts(g.norm(ret))
	mut i := 0
	for i < parts.len {
		out << 'Value *'
		i = i + 1
	}
	return out
}

fn (g G) norm(t string) string {
	return g.norm_depth(t, 0)
}

// norm_depth 递归展开 `type` 别名、`?!`/`[]T`/`[N]T`/`map[K]V` 与泛型实参，
// 与 vtcc.py 的 `struct_instances.resolve(resolve_type(...))` 等价。
fn (g G) norm_depth(t string, depth int) string {
	if t == '' || depth > 10 {
		return t
	}
	mut i := 0
	mut prefix := ''
	for i < t.len && (t[i] == '?' || t[i] == '!') {
		prefix = prefix + t[i]
		i = i + 1
	}
	rest := vparse.segfrom(t, i)
	if vparse.segstr(rest, 0, 2) == '[]' {
		return prefix + '[]' + g.norm_depth(vparse.segfrom(rest, 2), depth + 1)
	}
	if rest.len > 0 && rest[0] == '[' {
		mut k := 1
		mut digits := ''
		for k < rest.len && vtypes.is_digit(rest[k]) {
			digits = digits + rest[k]
			k = k + 1
		}
		if digits != '' && k < rest.len && rest[k] == ']' {
			return prefix + '[' + digits + ']' + g.norm_depth(vparse.segfrom(rest, k + 1), depth + 1)
		}
	}
	if vparse.segstr(rest, 0, 4) == 'map[' {
		key, val, ok := vparse.split_map_type(rest)
		if ok {
			return prefix + 'map[' + g.norm_depth(key, depth + 1) + ']' + g.norm_depth(val, depth + 1)
		}
	}
	mut alias := ''
	mut ai := 0
	for ai < g.alias_names.len {
		if rest == g.alias_names[ai] {
			alias = g.alias_types[ai]
		}
		ai = ai + 1
	}
	if alias != '' {
		return prefix + g.norm_depth(alias, depth + 1)
	}
	base, end := vtypes.name_at(rest, 0)
	if base == '' {
		return t
	}
	args, after, got := vparse.type_args_at(rest, end)
	if got {
		mut rargs := []string{}
		for a in args {
			rargs << g.norm_depth(a, depth + 1)
		}
		tail := g.norm_depth(vparse.segfrom(rest, after), depth + 1)
		if g.gstruct_known(base) {
			return prefix + vtypes.mangle_instance(base, rargs) + tail
		}
		return prefix + base + '[' + vparse.join_str(rargs, ',') + ']' + tail
	}
	return prefix + base + g.norm_depth(vparse.segfrom(rest, end), depth + 1)
}

fn (g G) sum_index(name string) int {
	mut i := 0
	for i < g.sums.len {
		if g.sums[i] == name {
			return i
		}
		i = i + 1
	}
	return -1
}

// ------------------------------------------------------------- generics (F3-5)

fn (g G) gfn_index(name string) int {
	mut i := 0
	for i < g.gfns.len {
		if g.gfns[i].name == name {
			return i
		}
		i = i + 1
	}
	return -1
}

fn (g G) gfn_known(name string) bool {
	return g.gfn_index(name) >= 0
}

fn (g G) gstruct_index(base string) int {
	mut i := 0
	for i < g.gstructs.len {
		if g.gstructs[i].name == base {
			return i
		}
		i = i + 1
	}
	return -1
}

fn (g G) gstruct_known(base string) bool {
	return g.gstruct_index(base) >= 0
}

// type_slot 返回需要替换类型参数的 kid 下标，与 front.py 的 TYPE_SLOTS 对应。
fn type_slot(tag string) int {
	if tag == 'zeroopt' || tag == 'typedarray' || tag == 'structlit' || tag == 'positionalstructlit' {
		return 0
	}
	if tag == 'zeroiface' || tag == 'maptyped' {
		return 0
	}
	if tag == 'fixedarray' {
		return 1
	}
	if tag == 'vardecl' {
		return 2
	}
	if tag == 'is' || tag == 'as' || tag == 'gcall' {
		return 1
	}
	return -1
}

// subst_slot 替换单个类型槽：lit 文本、list 里的逐个 lit，或继续递归。
fn subst_slot(n vparse.Node, b vtypes.Binds) vparse.Node {
	if n.tag == 'lit' || n.tag == 'int' {
		return vparse.Node{tag: n.tag, text: vtypes.subst(n.text, b), has: n.has, kids: n.kids, pos: n.pos}
	}
	if n.tag == 'list' {
		mut kids := []vparse.Node{}
		for k in n.kids {
			kids << subst_slot(k, b)
		}
		return vparse.Node{tag: 'list', text: n.text, has: n.has, kids: kids, pos: n.pos}
	}
	return subst_node(n, b)
}

// subst_node 深拷贝 AST 并替换类型参数（front.py 的 subst_node）。
fn subst_node(n vparse.Node, b vtypes.Binds) vparse.Node {
	if n.kids.len == 0 {
		return n
	}
	slot := type_slot(n.tag)
	mut kids := []vparse.Node{}
	mut i := 0
	for i < n.kids.len {
		if i == slot {
			kids << subst_slot(n.kids[i], b)
		} else {
			kids << subst_node(n.kids[i], b)
		}
		i = i + 1
	}
	return vparse.Node{tag: n.tag, text: n.text, has: n.has, kids: kids, pos: n.pos}
}

fn subst_body(body []vparse.Node, b vtypes.Binds) []vparse.Node {
	mut out := []vparse.Node{}
	for st in body {
		out << subst_node(st, b)
	}
	return out
}

// select_ctif 展开 `$if T is Type`：命中取 then，否则取 else（可嵌套）。
fn (mut g G) select_ctif(body []vparse.Node, b vtypes.Binds) []vparse.Node {
	mut out := []vparse.Node{}
	for st in body {
		if st.tag == 'ctif' && st.kids.len >= 3 {
			param := st.kids[0].text
			want := g.norm(vtypes.subst(st.kids[1].text, b))
			got := g.norm(b.get(param))
			mut chosen := []vparse.Node{}
			if g.ctif_hit(want, got) {
				for it in st.kids[2].kids {
					chosen << it
				}
			} else if st.kids.len > 3 {
				other := st.kids[3]
				if other.tag == 'ctif' {
					chosen << other
				} else {
					for it in other.kids {
						chosen << it
					}
				}
			}
			inner := g.select_ctif(chosen, b)
			for it in inner {
				out << it
			}
			continue
		}
		out << g.ctif_nested(st, b)
	}
	return out
}

// ctif_hit 判断 `$if T is want` 在 got 上是否命中（接口按实现关系匹配）。
fn (mut g G) ctif_hit(want string, got string) bool {
	if want == got {
		return true
	}
	if g.iface_known(want) && g.struct_known(got) {
		return g.implements_iface(got, want)
	}
	return false
}

// ctif_nested 处理语句内部的 ctif（block/if/for/forin/matchstmt）。
fn (mut g G) ctif_nested(st vparse.Node, b vtypes.Binds) vparse.Node {
	if st.kids.len == 0 {
		return st
	}
	mut kids := []vparse.Node{}
	mut i := 0
	for i < st.kids.len {
		k := st.kids[i]
		if st.tag == 'block' && i == 0 {
			kids << vparse.Node{tag: k.tag, text: k.text, has: k.has, kids: g.select_ctif(k.kids, b), pos: k.pos}
		} else if st.tag == 'if' && i == 1 {
			kids << vparse.Node{tag: k.tag, text: k.text, has: k.has, kids: g.select_ctif(k.kids, b), pos: k.pos}
		} else if st.tag == 'if' && i == 2 && k.tag != 'nil' {
			kids << g.ctif_nested(k, b)
		} else if st.tag == 'for' && i == 3 {
			kids << vparse.Node{tag: k.tag, text: k.text, has: k.has, kids: g.select_ctif(k.kids, b), pos: k.pos}
		} else if st.tag == 'forin' && i == 2 {
			kids << vparse.Node{tag: k.tag, text: k.text, has: k.has, kids: g.select_ctif(k.kids, b), pos: k.pos}
		} else {
			kids << g.ctif_nested(k, b)
		}
		i = i + 1
	}
	return vparse.Node{tag: st.tag, text: st.text, has: st.has, kids: kids, pos: st.pos}
}

// owner_base 取 `Name[T]` 的 `Name` 部分。
fn owner_base(owner string) string {
	mut i := 0
	for i < owner.len && owner[i] != '[' {
		i = i + 1
	}
	return vparse.segstr(owner, 0, i)
}

// inst_struct 把一个 `struct Name[T]` 实例化成普通 struct（字段递归解析）。
// want_label 为 true 时登记显示名（只对源码里写出来的实参登记，与 Python 的 display 一致）。
fn (mut g G) inst_struct(base string, args []string, want_label bool) string {
	name := vtypes.mangle_instance(base, args)
	if g.struct_known(name) {
		return name
	}
	gi := g.gstruct_index(base)
	if gi < 0 {
		return name
	}
	decl := g.gstructs[gi]
	if decl.tparams.len != args.len {
		g.fail('generics')
	}
	// 先登记空结构，避免自引用实例无限递归。
	own := g.structs.len
	g.structs << vparse.StructDecl{
		name: name
		public: false
		fields: []vparse.Field{}
	}
	mut rargs := []string{}
	for a in args {
		rargs << g.inst_type(a)
	}
	if want_label {
		g.labels[name] = base + '[' + vparse.join_str(rargs, ', ') + ']'
	}
	b := vtypes.new_binds(decl.tparams, rargs)
	mut fields := []vparse.Field{}
	for f in decl.fields {
		fields << vparse.Field{
			name: f.name
			typ: g.inst_type_quiet(vtypes.subst(f.typ, b))
			public: f.public
			mutable: f.mutable
			embed: f.embed
		}
	}
	g.structs[own] = vparse.StructDecl{
		name: name
		public: false
		fields: fields
	}
	g.expand_gmethods(base, name, decl, rargs)
	return name
}

// label_name 返回结构体的显示名（实例化结构体用 `Base[a, b]`）。
fn (g G) label_name(name string) string {
	if name in g.labels {
		return g.labels[name]
	}
	return name
}

// expand_gmethods 克隆 `fn (s Name[T]) ...` 方法到具体实例（front.py expand_methods）。
fn (mut g G) expand_gmethods(base string, mangled string, decl vparse.GStruct, args []string) {
	mut i := 0
	for i < g.gmethods.len {
		m := g.gmethods[i]
		head := owner_base(m.owner)
		if head == base {
			binds := vtypes.new_binds(m.tparams, args)
			mut ptypes := []string{}
			for t in m.ptypes {
				ptypes << g.norm(vtypes.subst(t, binds))
			}
			ret := g.norm(vtypes.subst(m.ret, binds))
			body := g.select_ctif(subst_body(m.body, binds), binds)
			g.methods << vparse.MethodDecl{
				owner: mangled
				name: m.name
				recv: m.recv
				mutable: m.mutable
				pointer: m.pointer
				params: m.params
				ptypes: ptypes
				ret: ret
				default_idx: m.default_idx
				default_val: m.default_val
				variadic: m.variadic
				body: body
				generic: false
				tparams: []string{}
			}
		}
		i = i + 1
	}
}

// inst_generic_fn 生成一个泛型函数的实例（subst + ctif 裁剪后追加到 funcs）。
fn (mut g G) inst_generic_fn(name string, targs []string) string {
	gi := g.gfn_index(name)
	if gi < 0 {
		return name
	}
	decl := g.gfns[gi]
	mut rargs := []string{}
	for a in targs {
		rargs << g.norm(a)
	}
	mangled := vtypes.mangle_instance(name, rargs)
	if g.fn_known(mangled) {
		return mangled
	}
	binds := vtypes.new_binds(decl.tparams, rargs)
	mut ptypes := []string{}
	for t in decl.ptypes {
		ptypes << g.inst_type(vtypes.subst(t, binds))
	}
	ret := g.inst_type(vtypes.subst(decl.ret, binds))
	body := g.select_ctif(subst_body(decl.body, binds), binds)
	g.funcs << vparse.FnDecl{
		name: mangled
		public: true
		params: decl.params
		ptypes: ptypes
		ret: ret
		default_idx: decl.default_idx
		default_val: decl.default_val
		variadic: decl.variadic
		body: body
	}
	return mangled
}

// generic_target 复刻 vtcc.py 的 generic_target：显式实参优先，否则按形参推导。
fn (mut g G) generic_target(name string, targs []string, args []vparse.Node) string {
	gi := g.gfn_index(name)
	if gi < 0 {
		return name
	}
	decl := g.gfns[gi]
	mut u := vtypes.new_unifier([]string{}, []string{})
	if targs.len > 0 {
		mut normed := []string{}
		for t in targs {
			normed << g.norm(t)
		}
		u.bind_all(decl.tparams, normed)
	} else if args.len == decl.ptypes.len {
		mut i := 0
		for i < args.len {
			u.run(g.norm(decl.ptypes[i]), g.norm(g.type_of(args[i])), decl.tparams)
			i = i + 1
		}
	}
	mut rargs := []string{}
	for tp in decl.tparams {
		rargs << u.get(tp)
	}
	return g.inst_generic_fn(name, rargs)
}

// inst_type 与 norm_depth 同构，但遇到泛型结构体实参会真正登记实例。
fn (mut g G) inst_type(t string) string {
	return g.inst_type_depth(t, 0, true)
}

// inst_type_quiet 与 inst_type 相同，但不登记显示名（字段替换路径）。
fn (mut g G) inst_type_quiet(t string) string {
	return g.inst_type_depth(t, 0, false)
}

fn (mut g G) inst_type_depth(t string, depth int, want_label bool) string {
	if t == '' || depth > 10 {
		return t
	}
	mut i := 0
	mut prefix := ''
	for i < t.len && (t[i] == '?' || t[i] == '!') {
		prefix = prefix + t[i]
		i = i + 1
	}
	rest := vparse.segfrom(t, i)
	if vparse.segstr(rest, 0, 2) == '[]' {
		return prefix + '[]' + g.inst_type_depth(vparse.segfrom(rest, 2), depth + 1, want_label)
	}
	if rest.len > 0 && rest[0] == '[' {
		mut k := 1
		mut digits := ''
		for k < rest.len && vtypes.is_digit(rest[k]) {
			digits = digits + rest[k]
			k = k + 1
		}
		if digits != '' && k < rest.len && rest[k] == ']' {
			return prefix + '[' + digits + ']' + g.inst_type_depth(vparse.segfrom(rest, k + 1), depth + 1, want_label)
		}
	}
	if vparse.segstr(rest, 0, 4) == 'map[' {
		key, val, ok := vparse.split_map_type(rest)
		if ok {
			return prefix + 'map[' + g.inst_type_depth(key, depth + 1, want_label) + ']' + g.inst_type_depth(val, depth + 1, want_label)
		}
	}
	mut alias := ''
	mut ai := 0
	for ai < g.alias_names.len {
		if rest == g.alias_names[ai] {
			alias = g.alias_types[ai]
		}
		ai = ai + 1
	}
	if alias != '' {
		return prefix + g.inst_type_depth(alias, depth + 1, want_label)
	}
	base, end := vtypes.name_at(rest, 0)
	if base == '' {
		return t
	}
	args, after, got := vparse.type_args_at(rest, end)
	if got {
		tail := g.inst_type_depth(vparse.segfrom(rest, after), depth + 1, want_label)
		if g.gstruct_known(base) {
			return prefix + g.inst_struct(base, args, want_label) + tail
		}
		mut rargs := []string{}
		for a in args {
			rargs << g.inst_type_depth(a, depth + 1, want_label)
		}
		return prefix + base + '[' + vparse.join_str(rargs, ',') + ']' + tail
	}
	return prefix + base + g.inst_type_depth(vparse.segfrom(rest, end), depth + 1, want_label)
}

// touch 递归跳过类型槽，把其中的类型文本交给 inst_type。
fn (mut g G) touch(n vparse.Node) {
	if n.tag == 'lit' || n.tag == 'int' {
		g.inst_type(n.text)
		return
	}
	if n.tag == 'list' {
		for k in n.kids {
			g.touch(k)
		}
		return
	}
	g.scan_node(n)
}

// scan_node 走一遍语句树：实例化泛型调用与类型标注（sem 的 worklist 等价物）。
fn (mut g G) scan_node(n vparse.Node) {
	if n.tag == 'vardecl' && n.kids.len >= 3 {
		name := n.kids[0].text
		mutable := n.kids[2].text == 'true'
		mut stype := g.type_of(n.kids[1])
		if n.kids.len > 3 && n.kids[3].text != '' {
			stype = n.kids[3].text
		}
		g.declare(name, mutable, stype)
	}
	if n.tag == 'gcall' && n.kids.len >= 3 {
		name := n.kids[0].text
		mut targs := []string{}
		for k in n.kids[1].kids {
			targs << k.text
		}
		if g.gfn_known(name) {
			g.inst_generic_fn(name, targs)
		}
	}
	if n.tag == 'call' && n.kids.len >= 2 && n.kids[0].tag == 'lit' {
		name := n.kids[0].text
		if g.gfn_known(name) {
			g.generic_target(name, []string{}, n.kids[1].kids)
		}
	}
	slot := type_slot(n.tag)
	if slot >= 0 && slot < n.kids.len {
		g.touch(n.kids[slot])
	}
	for k in n.kids {
		g.scan_node(k)
	}
}

fn (mut g G) scan_body(body []vparse.Node) {
	for st in body {
		g.scan_node(st)
	}
}

// collect_instances 在生成前把泛型实例补齐，顺序尽量贴近 sem 的检查顺序。
fn (mut g G) collect_instances() {
	mut si := 0
	for si < g.structs.len {
		for f in g.structs[si].fields {
			g.inst_type(f.typ)
		}
		si = si + 1
	}
	saved_types := g.var_types
	saved_mut := g.var_mut
	mut fi := 0
	for fi < g.funcs.len {
		decl := g.funcs[fi]
		g.var_types = map[string]string{}
		g.var_mut = map[string]bool{}
		mut pi := 0
		for pi < decl.params.len && pi < decl.ptypes.len {
			g.declare(decl.params[pi], false, decl.ptypes[pi])
			pi = pi + 1
		}
		g.scan_body(decl.body)
		fi = fi + 1
	}
	mut mi := 0
	for mi < g.methods.len {
		m := g.methods[mi]
		g.var_types = map[string]string{}
		g.var_mut = map[string]bool{}
		g.declare(m.recv, m.mutable, m.owner)
		mut pj := 0
		for pj < m.params.len && pj < m.ptypes.len {
			g.declare(m.params[pj], false, m.ptypes[pj])
			pj = pj + 1
		}
		g.scan_body(m.body)
		mi = mi + 1
	}
	g.var_types = saved_types
	g.var_mut = saved_mut
	for c in g.consts_v {
		g.scan_node(c)
	}
}

fn (g G) sum_variants(name string) []string {
	mut out := []string{}
	prefix := name + '|'
	for item in g.sums_t {
		if vparse.segstr(item, 0, prefix.len) == prefix {
			out << vparse.segfrom(item, prefix.len)
		}
	}
	return out
}

fn (mut g G) field_tag(ftype string) int {
	t := g.norm(ftype)
	if g.sum_known(t) {
		return t_anysum
	}
	if t == '' {
		return 0
	}
	if t[0] == '?' || t[0] == '!' {
		return 5
	}
	if t.len > 1 && t[0] == '[' && t[1] == ']' {
		return 3
	}
	if t.len > 1 && t[0] == '[' && t[1] != ']' {
		return 3
	}
	if t.len > 3 && t[0] == 'm' && t[1] == 'a' && t[2] == 'p' {
		return 4
	}
	_, _, fok := vparse.fn_type_parts(t)
	if fok {
		return t_fn
	}
	tag := type_tag(t)
	if tag != -3 {
		return tag
	}
	if g.enum_known(t) {
		return t_enum_base + g.enum_index(t)
	}
	idx := g.struct_index(t)
	if idx < 0 {
		g.fail('field type ' + t)
	}
	return t_obj + idx
}

fn (mut g G) zero_for(ftype string) string {
	t := g.norm(ftype)
	if g.sum_known(t) || g.iface_known(t) {
		return 'v_void()'
	}
	if t != '' && (t[0] == '?' || t[0] == '!') {
		return 'v_opt_err(v_str(""))'
	}
	if t.len > 2 && t[0] == '[' {
		length, elem, ok := vparse.fixed_array_parts(t)
		if ok {
			_, _, inner_ok := vparse.fixed_array_parts(elem)
			if inner_ok {
				inner := g.zero_for(elem)
				mut items := []string{}
				mut i := 0
				for i < length {
					items << inner
					i = i + 1
				}
				return 'v_arr_make(' + str(length) + ', ' + vparse.join_str(items, ', ') + ')'
			}
			return 'v_arr_fixed(' + str(length) + ', ' + str(g.field_tag(elem)) + ')'
		}
	}
	_, _, fok := vparse.fn_type_parts(t)
	if fok {
		return 'v_fn_zero()'
	}
	return 'v_zero(' + str(g.field_tag(t)) + ')'
}

// fixed_parts splits `[N]T` into (N, T, ok) packed as a 3-element array of
// strings: length text and element type. Empty means "not a fixed array".
fn fixed_parts(t string) []string {
	if t.len < 4 || t[0] != '[' {
		return []string{}
	}
	mut i := 1
	for i < t.len && t[i] != ']' {
		i = i + 1
	}
	if i >= t.len || i == 1 {
		return []string{}
	}
	digits := vparse.segstr(t, 1, i)
	num := vparse.str_int(digits)
	return [str(num), vparse.segfrom(t, i + 1)]
}

// ---------------------------------------------------------------- expressions

fn (mut g G) type_of(node vparse.Node) string {
	tag := node.tag
	if tag == 'str' || tag == 'istr' {
		return 'string'
	}
	if tag == 'int' {
		return 'int'
	}
	if tag == 'bool' {
		return 'bool'
	}
	if tag == 'float' {
		return 'f64'
	}
	if tag == 'zeroopt' {
		return '?' + lit_text(node.kids[0])
	}
	if tag == 'zeroiface' {
		return g.norm(lit_text(node.kids[0]))
	}
	if tag == 'none' {
		return 'none'
	}
	if tag == 'var' {
		name := lit_text(node)
		nt := g.narrowed_type(name)
		if nt != '' {
			return nt
		}
		ci := g.const_in(name)
		if ci >= 0 {
			return g.type_of(g.consts_v[ci])
		}
		own := g.var_type(name)
		if own != '' {
			return own
		}
		if g.fn_known(name) {
			return vparse.fn_type_text(g.fn_ptypes(name), g.fn_ret(name))
		}
		return ''
	}
	if tag == 'lambda' {
		mut ps := []string{}
		for p in node.kids[1].kids {
			mut pt := ''
			if p.kids.len > 0 {
				pt = lit_text(p.kids[0])
			}
			ps << pt
		}
		return vparse.fn_type_text(ps, lit_text(node.kids[2]))
	}
	if tag == 'enumval' {
		return g.norm(node.kids[0].text)
	}
	if tag == 'structlit' || tag == 'positionalstructlit' {
		return g.norm(node.kids[0].text)
	}
	if tag == 'typedarray' {
		return g.norm(node.kids[0].text)
	}
	if tag == 'fixedarray' {
		return '[' + node.kids[0].text + ']' + g.norm(node.kids[1].text)
	}
	if tag == 'is' {
		return 'bool'
	}
	if tag == 'as' {
		return g.norm(node.kids[1].text)
	}
	if tag == 'call' {
		callee := node.kids[0]
		if callee.tag != 'lit' {
			_, fr, ok := vparse.fn_type_parts(g.norm(g.type_of(callee)))
			if ok {
				return fr
			}
			return ''
		}
		name := lit_text(callee)
		nn := g.norm(name)
		if g.sum_known(nn) {
			return nn
		}
		if type_tag(nn) != -3 {
			// `int(x)`, `i64(p)`, `voidptr(n)`: the result is the named type.
			return nn
		}
		mut mi := -1
		if name in g.fn_methods {
			mi = g.fn_methods[name]
		}
		if mi >= 0 && mi < g.methods.len {
			return g.norm(g.methods[mi].ret)
		}
		_, fr2, ok2 := vparse.fn_type_parts(g.norm(g.var_type(name)))
		if ok2 {
			return fr2
		}
		if g.fn_known(name) {
			return g.fn_ret(name)
		}
		if g.gfn_known(name) {
			mangled := g.generic_target(name, []string{}, node.kids[1].kids)
			if mangled != name && g.fn_known(mangled) {
				return g.fn_ret(mangled)
			}
			return ''
		}
		if name == 'str' || name == 'string' {
			return 'string'
		}
		if name == 'int' || name == 'len' {
			return 'int'
		}
		if name == 'bool' {
			return 'bool'
		}
		if name == 'float' || name == 'f64' {
			return 'float'
		}
		if name == 'error' {
			return 'error'
		}
		return ''
	}
	if tag == 'array' {
		items := node.kids[0].kids
		if items.len == 0 {
			return '[]any'
		}
		elem := g.type_of(items[0])
		if elem == '' {
			return '[]any'
		}
		return '[]' + elem
	}
	if tag == 'map' {
		pairs := node.kids[0].kids
		if pairs.len == 0 {
			return 'map[any]any'
		}
		pair := pairs[0].kids
		mut k := g.type_of(pair[0])
		mut v := g.type_of(pair[1])
		if k == '' {
			k = 'any'
		}
		if v == '' {
			v = 'any'
		}
		return 'map[' + k + ']' + v
	}
	if tag == 'maptyped' {
		return g.norm(node.kids[0].text)
	}
	if tag == 'slice' {
		return g.type_of(node.kids[0])
	}
	if tag == 'field' {
		parent := g.norm(g.type_of(node.kids[0]))
		field := lit_text(node.kids[1])
		if g.struct_known(parent) {
			path := g.field_path(parent, field)
			if path.len > 0 {
				return g.norm(g.field_path_type(parent, path))
			}
		}
		return ''
	}
	if tag == 'methodcall' {
		name := lit_text(node.kids[1])
		if name == 'new' && node.kids[0].tag == 'var' {
			// `Type.new()`: zero value of the named struct.
			tn := g.norm(lit_text(node.kids[0]))
			if g.struct_known(tn) {
				if g.method_known(tn, 'new') {
					return g.norm(g.methods[g.method_index(tn, 'new')].ret)
				}
				return tn
			}
		}
		parent := g.norm(g.type_of(node.kids[0]))
		if g.iface_known(parent) {
			imi := g.iface_method_index(parent, name)
			if imi >= 0 {
				return g.norm(g.ifaces[g.iface_index(parent)].methods[imi].ret)
			}
			return ''
		}
		if g.method_known(parent, name) {
			return g.norm(g.methods[g.method_index(parent, name)].ret)
		}
		if parent == 'string' {
			return string_method_ret(name)
		}
		if g.array_elem(parent) != '' {
			if name == 'sorted' {
				return parent
			}
			return ''
		}
		if name == 'keys' {
			parts := split_map(parent)
			if parts.len == 2 {
				return '[]' + parts[0]
			}
		}
		if name == 'values' {
			parts := split_map(parent)
			if parts.len == 2 {
				return '[]' + parts[1]
			}
		}
		if parent == 'string' || parent == 'int' || parent == 'bool' {
			return ''
		}
		if g.struct_known(parent) {
			if name == 'str' || name == 'string' {
				return 'string'
			}
			if name == 'new' {
				return parent
			}
			ftype := g.field_type_of(parent, name)
			if ftype != '' {
				_, rt, fok := vparse.fn_type_parts(g.norm(ftype))
				if fok {
					return rt
				}
				return ''
			}
		}
		return ''
	}
	if tag == 'call' {
		callee := node.kids[0]
		if callee.tag != 'lit' {
			_, rt, ok := vparse.fn_type_parts(g.norm(g.type_of(callee)))
			if ok {
				return rt
			}
			return ''
		}
		name := callee.text
		if g.sum_known(g.norm(name)) {
			return g.norm(name)
		}
		if type_tag(name) != -3 || name == 'voidptr' {
			return g.norm(name)
		}
		_, vrt, vok := vparse.fn_type_parts(g.norm(g.var_type(name)))
		if vok {
			return vrt
		}
		if g.gfn_known(name) {
			mang := g.generic_target(name, []string{}, node.kids[1].kids)
			if mang != name && g.fn_known(mang) {
				return g.fn_ret(mang)
			}
			return g.norm(g.gfns[g.gfn_index(name)].ret)
		}
		if g.fn_known(name) {
			return g.fn_ret(name)
		}
		if name == 'str' || name == 'string' {
			return 'string'
		}
		if name == 'int' || name == 'len' {
			return 'int'
		}
		if name == 'bool' {
			return 'bool'
		}
		if name == 'float' {
			return 'float'
		}
		if name == 'error' {
			return 'error'
		}
		if name == 'read_file' {
			return 'string'
		}
		if name == 'argc' {
			return 'int'
		}
		if name == 'arg' {
			return 'string'
		}
		if name == 'chr' {
			return 'string'
		}
		if name == 'println' || name == 'print' || name == 'eprintln' {
			return ''
		}
		if name == 'panic' {
			return ''
		}
		return ''
	}
	if tag == 'gcall' {
		if node.kids.len >= 3 {
			name := node.kids[0].text
			mut targs := []string{}
			for k in node.kids[1].kids {
				targs << k.text
			}
			if g.gfn_known(name) {
				mang := g.inst_generic_fn(name, targs)
				if mang != name && g.fn_known(mang) {
					return g.fn_ret(mang)
				}
			}
		}
		return ''
	}
	if tag == 'bin' {
		op := lit_text(node.kids[0])
		left := g.type_of(node.kids[1])
		right := g.type_of(node.kids[2])
		if op == '+' && (left == 'string' || right == 'string') {
			return 'string'
		}
		return ''
	}
	if tag == 'index' {
		base := g.type_of(node.kids[0])
		elem := g.array_elem(base)
		if elem != '' {
			return elem
		}
		parts := split_map(base)
		if parts.len == 2 {
			return parts[1]
		}
		return ''
	}
	if tag == 'len' {
		return 'int'
	}
	if tag == 'propagate' || tag == 'orblock' || tag == 'orblockx' {
		inner := g.type_of(node.kids[0])
		if inner != '' && (inner[0] == '?' || inner[0] == '!') {
			return inner[1..]
		}
		return ''
	}
	if tag == 'voidzero' {
		return ''
	}
	if tag == 'unsafe' {
		return ''
	}
	if tag == 'match' {
		return ''
	}
	return ''
}

fn (g G) array_elem(t string) string {
	tt := g.norm(t)
	if tt.len > 1 && tt[0] == '[' && tt[1] == ']' {
		return vparse.segfrom(tt, 2)
	}
	_, elem, ok := vparse.fixed_array_parts(tt)
	if ok {
		return elem
	}
	return ''
}

fn split_map(t string) []string {
	key, value, ok := vparse.split_map_type(t)
	if ok {
		return [key, value]
	}
	return []string{}
}

fn string_method_arity(name string) int {
	if name == 'contains' || name == 'starts_with' || name == 'ends_with' {
		return 1
	}
	if name == 'to_upper' || name == 'to_lower' || name == 'trim_space' {
		return 0
	}
	if name == 'replace' || name == 'substr' {
		return 2
	}
	if name == 'repeat' || name == 'split' || name == 'index' {
		return 1
	}
	return -1
}

fn string_method_ret(name string) string {
	if name == 'contains' || name == 'starts_with' || name == 'ends_with' {
		return 'bool'
	}
	if name == 'index' {
		return 'int'
	}
	if name == 'split' {
		return '[]string'
	}
	if string_method_arity(name) >= 0 {
		return 'string'
	}
	return ''
}

// ------------------------------------------------------------ embed paths

// Field path from `parent` to `field`, walking embedded structs. An empty
// result means the field does not exist (or the path was ambiguous).
fn (mut g G) field_path_d(parent string, field string, seen []string) []string {
	fields := g.struct_fields(parent)
	mut i := 0
	for i < fields.len {
		if fields[i].name == field {
			return [field]
		}
		i = i + 1
	}
	if vparse.name_in(seen, parent) {
		return []string{}
	}
	mut seen2 := []string{}
	for s in seen {
		seen2 << s
	}
	seen2 << parent
	mut matches := [][]string{}
	i = 0
	for i < fields.len {
		f := fields[i]
		if f.embed {
			ft := g.norm(f.typ)
			if g.struct_known(ft) {
				sub := g.field_path_d(ft, field, seen2)
				if sub.len > 0 {
					mut p := []string{}
					p << f.name
					for s in sub {
						p << s
					}
					matches << p
				}
			}
		}
		i = i + 1
	}
	if matches.len > 1 {
		g.fail('ambiguous field ' + field + ' on ' + parent)
	}
	if matches.len == 1 {
		return matches[0]
	}
	return []string{}
}

fn (mut g G) field_path(parent string, field string) []string {
	return g.field_path_d(parent, field, []string{})
}

// Method index reachable through embedded fields, plus the field path to walk.
// The subset has no multi-return methods, so the index rides in `last_method`.
fn (mut g G) method_path_d(parent string, name string, seen []string) []string {
	g.last_method = g.method_index(parent, name)
	if g.last_method >= 0 {
		return []string{}
	}
	if vparse.name_in(seen, parent) {
		return []string{}
	}
	mut seen2 := []string{}
	for s in seen {
		seen2 << s
	}
	seen2 << parent
	fields := g.struct_fields(parent)
	mut matches := [][]string{}
	mut found := -1
	mut i := 0
	for i < fields.len {
		f := fields[i]
		if f.embed {
			ft := g.norm(f.typ)
			if g.struct_known(ft) {
				sub := g.method_path_d(ft, name, seen2)
				if g.last_method >= 0 {
					mut p := []string{}
					p << f.name
					for s in sub {
						p << s
					}
					matches << p
					found = g.last_method
				}
			}
		}
		i = i + 1
	}
	if matches.len > 1 {
		g.fail('ambiguous method ' + name + ' on ' + parent)
	}
	if matches.len == 1 {
		g.last_method = found
		return matches[0]
	}
	g.last_method = -1
	return []string{}
}

fn (mut g G) method_path(parent string, name string) []string {
	return g.method_path_d(parent, name, []string{})
}

// Declared type at the end of a field path.
fn (g G) field_path_type(parent string, path []string) string {
	mut cur := parent
	mut ftype := ''
	for fname in path {
		ftype = g.field_type_of(cur, fname)
		if ftype == '' {
			return ''
		}
		cur = ftype
	}
	return ftype
}

fn (mut g G) field_get_path(base string, parent string, path []string) string {
	mut cur := base
	mut cur_type := parent
	for fname in path {
		ftype := g.field_type_of(cur_type, fname)
		if ftype == '' {
			g.fail('unknown field ' + fname + ' on ' + cur_type)
		}
		sid := g.struct_index(cur_type)
		cur = 'v_cast(((S_' + str(sid) + ' *)(' + cur + ').u.p)->f_' + fname + ', ' + str(g.field_tag(ftype)) + ')'
		cur_type = ftype
	}
	return cur
}

fn (g G) field_lvalue_path(base string, parent string, path []string) string {
	mut cur_type := parent
	mut ptr := '((S_' + str(g.struct_index(parent)) + ' *)(' + base + ').u.p)'
	mut idx := 0
	for fname in path {
		ftype := g.field_type_of(cur_type, fname)
		if ftype == '' {
			return ptr
		}
		if idx == path.len - 1 {
			return ptr + '->f_' + fname
		}
		ptr = '((S_' + str(g.struct_index(ftype)) + ' *)(' + ptr + '->f_' + fname + ').u.p)'
		cur_type = ftype
		idx = idx + 1
	}
	return ptr
}

fn (mut g G) field_get(node vparse.Node) string {
	parent := g.norm(g.type_of(node.kids[0]))
	if !g.struct_known(parent) {
		g.fail('field ' + lit_text(node.kids[1]) + ' on unknown type ' + parent)
	}
	field := lit_text(node.kids[1])
	path := g.field_path(parent, field)
	if path.len > 0 {
		return g.field_get_path(g.expr(node.kids[0]), parent, path)
	}
	m := g.method_index(parent, field)
	if m >= 0 {
		meth := g.methods[m]
		if meth.mutable {
			g.fail('method value ' + field + ' on ' + parent)
		}
		mut recv := g.expr(node.kids[0])
		if !meth.pointer {
			recv = 'v_copy_' + str(g.struct_index(g.norm(meth.owner))) + '(' + recv + ')'
		}
		return 'v_fn_new(' + g.c_bind(meth) + ', ' + recv + ')'
	}
	g.fail('unknown field ' + field + ' on ' + parent)
	return ''
}

fn (mut g G) field_lvalue(base string, parent string, field string) string {
	path := g.field_path(parent, field)
	if path.len == 0 {
		return ''
	}
	return g.field_lvalue_path(base, parent, path)
}

fn (mut g G) struct_lit(node vparse.Node) string {
	name := g.norm(node.kids[0].text)
	if !g.struct_known(name) {
		g.fail('unknown struct ' + name)
	}
	fields := g.struct_fields(name)
	pairs := node.kids[1].kids
	sid := g.struct_index(name)
	mut args := []string{}
	mut i := 0
	for i < fields.len {
		fname := fields[i].name
		ftype := g.norm(fields[i].typ)
		mut found := false
		mut val := ''
		mut p := 0
		for p < pairs.len {
			if pairs[p].tag == fname {
				val = g.value_for(ftype, pairs[p].kids[0])
				found = true
			}
			p = p + 1
		}
		if found {
			args << val
		} else {
			args << g.zero_for(ftype)
		}
		i = i + 1
	}
	return 'v_make_' + str(sid) + '(' + vparse.join_str(args, ', ') + ')'
}

fn (mut g G) positional_struct_lit(node vparse.Node) string {
	name := g.norm(node.kids[0].text)
	if !g.struct_known(name) {
		g.fail('unknown struct ' + name)
	}
	fields := g.struct_fields(name)
	items := node.kids[1].kids
	if items.len != fields.len {
		g.fail('struct arity')
	}
	sid := g.struct_index(name)
	mut args := []string{}
	mut i := 0
	for i < fields.len {
		args << g.value_for(g.norm(fields[i].typ), items[i])
		i = i + 1
	}
	return 'v_make_' + str(sid) + '(' + vparse.join_str(args, ', ') + ')'
}

fn (mut g G) array_value(elem string, items []vparse.Node) string {
	if items.len == 0 {
		return 'v_arr_new()'
	}
	mut values := []string{}
	for item in items {
		values << g.value_for(elem, item)
	}
	return 'v_arr_make(' + str(values.len) + ', ' + vparse.join_str(values, ', ') + ')'
}

fn (mut g G) method_args(m vparse.MethodDecl, nodes []vparse.Node) []string {
	mut params := []string{}
	for t in m.ptypes {
		params << g.norm(t)
	}
	mut fixed := params.len
	if m.variadic && fixed > 0 {
		fixed = fixed - 1
	}
	mut args := []string{}
	mut i := 0
	for i < fixed {
		if i < nodes.len {
			args << g.hoist_expr(g.value_for(params[i], nodes[i]), nodes[i])
		} else {
			mut dv := -1
			mut k := 0
			for k < m.default_idx.len {
				if m.default_idx[k] == i {
					dv = k
				}
				k = k + 1
			}
			if dv >= 0 {
				args << g.value_for(params[i], m.default_val[dv])
			} else {
				args << g.zero_for(params[i])
			}
		}
		i = i + 1
	}
	if m.variadic && params.len > 0 {
		elem := g.array_elem(params[params.len - 1])
		mut elems := []string{}
		mut j := fixed
		for j < nodes.len {
			elems << g.hoist_expr(g.value_for(elem, nodes[j]), nodes[j])
			j = j + 1
		}
		if elems.len > 0 {
			args << ('v_arr_pack(' + str(elems.len) + ', (Value[' + str(elems.len) + ']){' + vparse.join_str(elems, ', ') + '})')
		} else {
			args << 'v_arr_pack(0, (Value *)0)'
		}
	}
	return args
}

fn (mut g G) method_call(node vparse.Node) string {
	receiver := node.kids[0]
	name := lit_text(node.kids[1])
	args_nodes := node.kids[2].kids
	if name == 'new' && receiver.tag == 'var' {
		type_name := g.norm(lit_text(receiver))
		if g.struct_known(type_name) {
			sid := g.struct_index(type_name)
			if g.method_known(type_name, name) {
				m := g.methods[g.method_index(type_name, name)]
				args := g.method_args(m, args_nodes)
				recv := 'v_new_' + str(sid) + '()'
				mut head := recv
				if !m.mutable && !m.pointer {
					head = 'v_copy_' + str(sid) + '(' + recv + ')'
				}
				return g.c_method(m) + '(' + vparse.join_str(prepend(head, args), ', ') + ')'
			}
			return 'v_new_' + str(sid) + '()'
		}
	}
	rtype := g.norm(g.type_of(receiver))
	if g.iface_known(rtype) {
		imi := g.iface_method_index(rtype, name)
		if imi < 0 {
			g.fail('interface method ' + name + ' on ' + rtype)
		}
		want := g.ifaces[g.iface_index(rtype)].methods[imi]
		mut vals := []string{}
		vals << g.expr(receiver)
		mut k := 0
		for k < args_nodes.len {
			mut wt := ''
			if k < want.ptypes.len {
				wt = want.ptypes[k]
			}
			vals << g.hoist_expr(g.value_for(wt, args_nodes[k]), args_nodes[k])
			k = k + 1
		}
		return g.iface_c_name(rtype, name) + '(' + vparse.join_str(vals, ', ') + ')'
	}
	mpath := g.method_path(rtype, name)
	if g.last_method >= 0 {
		m := g.methods[g.last_method]
		args := g.method_args(m, args_nodes)
		mut recv := g.expr(receiver)
		if mpath.len > 0 {
			recv = g.field_get_path(recv, rtype, mpath)
		}
		if !m.mutable && !m.pointer {
			sid := g.struct_index(g.norm(m.owner))
			recv = 'v_copy_' + str(sid) + '(' + recv + ')'
		}
		return g.c_method(m) + '(' + vparse.join_str(prepend(recv, args), ', ') + ')'
	}
	if rtype == 'string' {
		arity := string_method_arity(name)
		if arity < 0 {
			g.fail('string method ' + name)
		}
		if args_nodes.len != arity {
			g.fail('string method arity ' + name)
		}
		mut values := []string{}
		values << g.expr(receiver)
		for a in args_nodes {
			values << g.expr(a)
		}
		return 'v_str_' + name + '(' + vparse.join_str(values, ', ') + ')'
	}
	elem := g.array_elem(rtype)
	if elem != '' {
		if args_nodes.len != 0 {
			g.fail('array method arity ' + name)
		}
		if name == 'sort' {
			return 'v_arr_sort(' + g.expr(receiver) + ')'
		}
		if name == 'sorted' {
			return 'v_arr_sorted(' + g.expr(receiver) + ')'
		}
		g.fail('array method ' + name)
	}
	parts := split_map(rtype)
	if parts.len == 2 {
		if name == 'delete' {
			return 'v_map_delete(' + g.expr(receiver) + ', ' + g.value_for(parts[0], args_nodes[0]) + ')'
		}
		if name == 'keys' {
			return 'v_map_keys(' + g.expr(receiver) + ')'
		}
		if name == 'values' {
			return 'v_map_values(' + g.expr(receiver) + ')'
		}
		g.fail('map method ' + name)
	}
	if g.struct_known(rtype) {
		sid := g.struct_index(rtype)
		if name == 'str' || name == 'string' {
			return 'v_auto_str_' + str(sid) + '(' + g.expr(receiver) + ')'
		}
		if name == 'del' {
			return 'v_auto_del_' + str(sid) + '(' + g.expr(receiver) + ')'
		}
		if name == 'new' {
			return '(' + g.expr(receiver) + ', v_new_' + str(sid) + '())'
		}
		// `h.f(x)` with a function-typed field: call the stored handle.
		ftype := g.field_type_of(rtype, name)
		fparams, _, fok := vparse.fn_type_parts(g.norm(ftype))
		if fok {
			fn_value := 'v_cast(((S_' + str(sid) + ' *)(' + g.expr(receiver) + ').u.p)->f_' + name + ', ' + str(g.field_tag(ftype)) + ')'
			mut vals := []string{}
			mut k := 0
			for k < args_nodes.len {
				mut want := ''
				if k < fparams.len {
					want = fparams[k]
				}
				vals << g.hoist_expr(g.value_for(want, args_nodes[k]), args_nodes[k])
				k = k + 1
			}
			mut fptr := '(Value *)0'
			if vals.len > 0 {
				fptr = '(Value[' + str(vals.len) + ']){' + vparse.join_str(vals, ', ') + '}'
			}
			return 'v_fn_call(' + fn_value + ', ' + fptr + ', ' + str(vals.len) + ')'
		}
	}
	if g.enum_known(rtype) {
		if name == 'str' {
			return 'v_to_str(' + g.expr(receiver) + ')'
		}
	}
	g.fail('method ' + name + ' on ' + rtype)
	return 'v_void()'
}

fn prepend(head string, items []string) []string {
	mut out := []string{}
	out << head
	for item in items {
		out << item
	}
	return out
}

fn (g G) c_method(m vparse.MethodDecl) string {
	sid := g.struct_index(g.norm(m.owner))
	return 'fn_m_' + str(sid) + '_' + m.name
}

fn (g G) c_bind(m vparse.MethodDecl) string {
	sid := g.struct_index(g.norm(m.owner))
	return 'v_bind_' + str(sid) + '_' + m.name
}

fn (mut g G) value_for(ftype string, node vparse.Node) string {
	t := g.norm(ftype)
	if t.len == 0 {
		return g.expr(node)
	}
	if t[0] == '?' || t[0] == '!' {
		actual := g.type_of(node)
		if actual == 'error' {
			return 'v_opt_err(' + g.expr(node) + ')'
		}
		if actual == 'none' {
			return g.expr(node)
		}
		if actual != '' && (actual[0] == '?' || actual[0] == '!') {
			return g.expr(node)
		}
		if actual == t {
			return g.expr(node)
		}
		return 'v_opt_ok(' + g.value_for(vparse.segfrom(t, 1), node) + ')'
	}
	actual := g.type_of(node)
	if t == 'string' {
		if g.struct_known(actual) || g.sum_known(actual) {
			return g.field_repr(actual, g.expr(node))
		}
	}
	return g.expr(node)
}

// True when a subexpression cannot call anything, so where it lands inside a
// C expression makes no observable difference.
fn istr_pure(node vparse.Node) bool {
	tag := node.tag
	if tag == 'str' || tag == 'int' || tag == 'bool' || tag == 'float' {
		return true
	}
	if tag == 'var' || tag == 'enumval' || tag == 'zero' || tag == 'fnzero' {
		return true
	}
	if tag == 'none' || tag == 'voidzero' || tag == 'zeroopt' || tag == 'zeroiface' {
		return true
	}
	if tag == 'field' || tag == 'len' {
		return istr_pure(node.kids[0])
	}
	return false
}

// Pin an effectful operand into a statement of its own.
//
// C leaves the evaluation order of function arguments unspecified, so
// `v_add(f(), g())` may well call g() first (TinyCC goes left to right, GCC
// right to left).  Emitting `Value v_seq_1 = f();` before the enclosing
// statement fixes the source order, because the emitter appends lines where
// the expression is generated.
//
// The guard `no_hoist` covers the one position where an extra statement would
// change meaning: the right-hand side of `&&`/`||` is only evaluated when the
// left side allows it, so it stays inline.
fn (mut g G) hoist_expr(text string, node vparse.Node) string {
	if g.no_hoist > 0 || istr_pure(node) {
		return text
	}
	g.seq_id = g.seq_id + 1
	temp := 'v_seq_' + str(g.seq_id)
	g.emit('Value ' + temp + ' = ' + text + ';')
	return temp
}

fn (mut g G) istr_part(node vparse.Node) string {
	rendered := g.value_for('string', node)
	if rendered != g.expr(node) {
		return rendered
	}
	if g.norm(g.type_of(node)) != 'string' {
		return 'v_to_str(' + rendered + ')'
	}
	return rendered
}

fn (mut g G) field_repr(ftype string, expr string) string {
	t := g.norm(ftype)
	if g.sum_known(t) {
		return 'v_sum_str_' + str(g.sum_index(t)) + '(' + expr + ')'
	}
	if g.struct_known(t) {
		fsid := g.struct_index(t)
		m := g.method_index(t, 'str')
		if m >= 0 && t != g.current_str_type {
			mm := g.methods[m]
			if !mm.mutable && mm.params.len == 0 && g.norm(mm.ret) == 'string' {
				return 'fn_m_' + str(fsid) + '_str(' + expr + ')'
			}
		}
		return 'v_auto_str_' + str(fsid) + '(' + expr + ')'
	}
	fparams, fret, fok := vparse.fn_type_parts(t)
	if fok {
		// Function values print as their signature, like official V.
		return 'v_str(' + g.c_string(vparse.fn_type_pretty(fparams, fret)) + ')'
	}
	return 'v_to_str(' + expr + ')'
}

fn (g G) array_sortable(t string) bool {
	return g.array_elem(t) != ''
}

// ---------------------------------------------------------------- program

fn (mut g G) program() string {
	g.out = []string{}
	g.collect_instances()
	// 与 vtcc.py 逐字同步：严格 -std=c99 下 POSIX 符号要显式请求。
	g.out << '#if !defined(_WIN32) && !defined(_POSIX_C_SOURCE)'
	g.out << '#define _POSIX_C_SOURCE 200809L'
	g.out << '#endif'
	g.out << ''
	for inc in g.includes {
		g.out << ('#include ' + inc)
	}
	g.out << '#include "funcs.c"'
	g.out << ''
	g.out << 'static Value v_zero(long long tag);'
	mut si := 0
	for si < g.structs.len {
		g.out << ('static Value v_new_' + str(si) + '(void);')
		g.out << ('static Value v_make_' + str(si) + '(' + g.proto_values(g.structs[si].fields.len) + ');')
		si = si + 1
	}
	g.out << 'static Value v_cast(Value v, long long tag);'
	g.out << 'static Value v_to_str(Value v);'
	g.structs_code()
	g.zero_code()
	g.const_code()
	for f in g.funcs {
		g.emit('Value ' + g.c_func(f.name) + '(' + g.proto_sig(f) + ');')
	}
	for f in g.funcs {
		if f.name.starts_with('C.') {
			continue
		}
		if g.mret_parts(g.fn_ret(f.name)).len > 0 {
			continue
		}
		g.emit('static Value ' + g.c_fnv(f.name) + '(Value, Value *, long long);')
	}
	g.lambda_proto_at = g.out.len
	for m in g.methods {
		if !m.mutable {
			g.emit('static Value ' + g.c_bind(m) + '(Value, Value *, long long);')
		}
	}
	for f in g.funcs {
		if f.name.starts_with('C.') {
			g.ffi_function(f)
		} else {
			g.function(f)
		}
	}
	for m in g.methods {
		g.method_function(m)
	}
	g.bound_methods_code()
	// Lambda thunks only call already-declared functions, so their prototypes
	// are spliced in above the bound-method adapters and the bodies go after
	// every user body, exactly like the Python generator.
	mut lambda_protos := []string{}
	mut li := 0
	for li < g.lambda_seq {
		lambda_protos << ('static Value v_lam_' + str(li) + '(Value, Value *, long long);')
		li = li + 1
	}
	g.insert_lines(g.lambda_proto_at, lambda_protos)
	for d in g.lambda_defs {
		g.out << d
	}
	g.fn_wrappers_code()
	g.emit('int main(int argc, char **argv) {')
	g.indent = g.indent + 1
	g.emit('int i;')
	g.emit('g_argc = argc;')
	g.emit('g_argv = (char **)malloc(sizeof(char *) * (size_t)(g_argc + 1));')
	g.emit('if (!g_argv) return 2;')
	g.emit('g_argv[0] = argv[0];')
	g.emit('for (i = 1; i < argc; i++) g_argv[i] = argv[i];')
	g.emit('g_argv[g_argc] = 0;')
	g.emit('g_struct_str = v_struct_str_dispatch;')
	g.emit('g_enum_str = v_enum_str_dispatch;')
	if g.consts_n.len > 0 {
		g.emit('init_consts();')
	}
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
	for s in g.out_param_defs(decl.ret) {
		parts << s
	}
	if parts.len == 0 {
		return 'void'
	}
	return vparse.join_str(parts, ', ')
}

fn (g G) proto_sig(decl vparse.FnDecl) string {
	mut parts := []string{}
	mut i := 0
	for i < decl.params.len {
		parts << 'Value'
		i++
	}
	for s in g.out_param_types(decl.ret) {
		parts << s
	}
	if parts.len == 0 {
		return 'void'
	}
	return vparse.join_str(parts, ', ')
}

fn (mut g G) structs_code() {
	// C struct definitions
	mut i := 0
	for i < g.structs.len {
		s := g.structs[i]
		g.emit('typedef struct S_' + str(i) + ' {')
		g.indent = g.indent + 1
		if s.fields.len == 0 {
			g.emit('char _pad;')
		}
		for f in s.fields {
			g.emit('Value f_' + f.name + ';')
		}
		g.indent = g.indent - 1
		g.emit('} S_' + str(i) + ';')
		i = i + 1
	}
	// Method and generated-helper prototypes. They only use `Value`, so they
	// can precede the struct constructors.
	for m in g.methods {
		g.emit('Value ' + g.c_method(m) + '(' + g.n_values(m.params.len + 1) + ');')
	}
	i = 0
	for i < g.structs.len {
		g.emit('Value v_auto_str_' + str(i) + '(Value v);')
		i = i + 1
	}
	i = 0
	for i < g.structs.len {
		if !g.method_known(g.structs[i].name, 'del') {
			g.emit('Value v_auto_del_' + str(i) + '(Value v);')
		}
		i = i + 1
	}
	i = 0
	for i < g.sums.len {
		g.emit('Value v_sum_str_' + str(i) + '(Value v);')
		i = i + 1
	}
	// constructors
	i = 0
	for i < g.structs.len {
		s := g.structs[i]
		sid := i
		st := 'S_' + str(sid)
		g.emit('Value v_new_' + str(sid) + '(void) {')
		g.indent = g.indent + 1
		g.emit(st + ' *p = (' + st + ' *)calloc(1, sizeof(' + st + '));')
		g.emit('if (!p) v_die(VMSG_OOM);')
		for f in s.fields {
			g.emit('p->f_' + f.name + ' = ' + g.zero_for(f.typ) + ';')
		}
		g.emit('return v_obj(' + str(t_obj + sid) + ', p);')
		g.indent = g.indent - 1
		g.emit('}')
		g.emit('Value v_make_' + str(sid) + '(' + g.named_values(s.fields.len) + ') {')
		g.indent = g.indent + 1
		g.emit(st + ' *p = (' + st + ' *)calloc(1, sizeof(' + st + '));')
		g.emit('if (!p) v_die(VMSG_OOM);')
		mut j := 0
		for f in s.fields {
			g.emit('p->f_' + f.name + ' = v_cast(a' + str(j) + ', ' + str(g.field_tag(f.typ)) + ');')
			j = j + 1
		}
		g.emit('return v_obj(' + str(t_obj + sid) + ', p);')
		g.indent = g.indent - 1
		g.emit('}')
		if g.value_struct(s.name) {
			g.emit('Value v_copy_' + str(sid) + '(Value v) {')
			g.indent = g.indent + 1
			g.emit(st + ' *src = (' + st + ' *)v.u.p;')
			g.emit(st + ' *dst = (' + st + ' *)calloc(1, sizeof(' + st + '));')
			g.emit('if (!dst) v_die(VMSG_OOM);')
			g.emit('if (src) *dst = *src;')
			g.emit('return v_obj(' + str(t_obj + sid) + ', dst);')
			g.indent = g.indent - 1
			g.emit('}')
		}
		i = i + 1
	}
	g.interfaces_code()
	g.generated_methods_code()
	g.struct_str_dispatch_code()
	g.enum_str_dispatch_code()
	g.sum_str_code()
}

fn (mut g G) sum_str_code() {
	mut i := 0
	for i < g.sums.len {
		name := g.sums[i]
		g.emit('Value v_sum_str_' + str(i) + '(Value v) {')
		g.indent = g.indent + 1
		g.emit('Value out = v_str(' + g.c_string(name + '(') + ');')
		g.emit('switch (v.tag) {')
		g.indent = g.indent + 1
		for variant in g.sum_variants(name) {
			tag := g.field_tag(variant)
			g.emit('case ' + str(tag) + ': out = v_add(out, ' + g.field_repr(variant, 'v') + '); break;')
		}
		g.emit('default: out = v_add(out, v_to_str(v)); break;')
		g.indent = g.indent - 1
		g.emit('}')
		g.emit('return v_add(out, v_str(")"));')
		g.indent = g.indent - 1
		g.emit('}')
		i = i + 1
	}
}

fn (g G) n_values(n int) string {
	if n == 0 {
		return 'void'
	}
	mut parts := []string{}
	mut k := 0
	for k < n {
		parts << 'Value'
		k = k + 1
	}
	return vparse.join_str(parts, ', ')
}

fn (g G) named_values(n int) string {
	if n == 0 {
		return 'void'
	}
	mut parts := []string{}
	mut k := 0
	for k < n {
		parts << ('Value a' + str(k))
		k = k + 1
	}
	return vparse.join_str(parts, ', ')
}

// Prototype form: C89-style `()` for an empty parameter list, matching Python.
fn (g G) proto_values(n int) string {
	if n == 0 {
		return ''
	}
	return g.named_values(n)
}

fn (g G) value_struct(name string) bool {
	nn := g.norm(name)
	for m in g.methods {
		if g.norm(m.owner) == nn && !m.mutable {
			return true
		}
	}
	return false
}

fn (mut g G) generated_methods_code() {
	// Every struct gets an internal `.str()` helper.
	mut i := 0
	for i < g.structs.len {
		s := g.structs[i]
		sid := i
		st := 'S_' + str(sid)
		empty := g.label_name(s.name) + '{}'
		g.emit('Value v_auto_str_' + str(sid) + '(Value v) {')
		g.indent = g.indent + 1
		g.emit(st + ' *p = (' + st + ' *)v.u.p;')
		g.emit('if (!p) return v_str(' + g.c_string(empty) + ');')
		if s.fields.len > 0 {
			g.emit('Value out = v_str(' + g.c_string(g.label_name(s.name) + '{') + ');')
			mut j := 0
			for f in s.fields {
				if j > 0 {
					g.emit('out = v_add(out, v_str(", "));')
				}
				g.emit('out = v_add(out, v_str(' + g.c_string(f.name + ': ') + '));')
				g.emit('out = v_add(out, ' + g.field_repr(f.typ, 'p->f_' + f.name) + ');')
				j = j + 1
			}
			g.emit('return v_add(out, v_str("}"));')
		} else {
			g.emit('return v_str(' + g.c_string(empty) + ');')
		}
		g.indent = g.indent - 1
		g.emit('}')
		i = i + 1
	}
	// Default `.del()`: reset every field to its type's zero value.
	i = 0
	for i < g.structs.len {
		s := g.structs[i]
		sid := i
		if g.method_known(s.name, 'del') {
			i = i + 1
			continue
		}
		st := 'S_' + str(sid)
		g.emit('Value v_auto_del_' + str(sid) + '(Value v) {')
		g.indent = g.indent + 1
		g.emit(st + ' *p = (' + st + ' *)v.u.p;')
		g.emit('if (!p) return v_void();')
		for f in s.fields {
			g.emit('p->f_' + f.name + ' = ' + g.zero_for(f.typ) + ';')
		}
		g.emit('return v_void();')
		g.indent = g.indent - 1
		g.emit('}')
		i = i + 1
	}
}

fn (mut g G) struct_str_dispatch_code() {
	g.emit('static Value v_struct_str_dispatch(long long sid, Value v) {')
	g.indent = g.indent + 1
	g.emit('switch (sid) {')
	g.indent = g.indent + 1
	mut i := 0
	for i < g.structs.len {
		g.emit('case ' + str(i) + ': return ' + g.field_repr(g.structs[i].name, 'v') + ';')
		i = i + 1
	}
	g.emit('default: return v_str("<struct>");')
	g.indent = g.indent - 1
	g.emit('}')
	g.indent = g.indent - 1
	g.emit('}')
}

fn (mut g G) enum_str_dispatch_code() {
	g.emit('static Value v_enum_str_dispatch(long long eid, Value v) {')
	g.indent = g.indent + 1
	g.emit('switch (eid) {')
	g.indent = g.indent + 1
	mut i := 0
	for i < g.enums.len {
		e := g.enums[i]
		g.emit('case ' + str(i) + ':')
		g.indent = g.indent + 1
		g.emit('switch (v_to_i(v)) {')
		g.indent = g.indent + 1
		mut j := 0
		for j < e.members.len {
			g.emit('case ' + str(e.values[j]) + ': return v_str(' + g.c_string(e.members[j]) + ');')
			j = j + 1
		}
		g.emit('default: break;')
		g.indent = g.indent - 1
		g.emit('}')
		g.emit('break;')
		g.indent = g.indent - 1
		i = i + 1
	}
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
	mut i := 0
	for i < g.structs.len {
		g.emit('case ' + str(t_obj + i) + ': return v_new_' + str(i) + '();')
		i = i + 1
	}
	i = 0
	for i < g.enums.len {
		e := g.enums[i]
		mut first := 0
		if e.values.len > 0 {
			first = e.values[0]
		}
		g.emit('case ' + str(t_enum_base + i) + ': return v_enum(' + str(t_enum_base + i) + ', ' + str(first) + ');')
		i = i + 1
	}
	g.emit('default: return v_int(0);')
	g.indent = g.indent - 1
	g.emit('}')
	g.indent = g.indent - 1
	g.emit('}')
}

fn (g G) const_in(name string) int {
	mut i := 0
	for i < g.consts_n.len {
		if g.consts_n[i] == name {
			return i
		}
		i = i + 1
	}
	return -1
}

fn (g G) const_refs_of(node vparse.Node) []string {
	mut out := []string{}
	if node.tag == 'var' && node.kids.len > 0 {
		if g.const_in(node.kids[0].text) >= 0 {
			out << node.kids[0].text
		}
	}
	for k in node.kids {
		for r in g.const_refs_of(k) {
			out << r
		}
	}
	return out
}

fn (g G) deps_ready(deps []string, done []bool, idx int) bool {
	blob := ' ' + deps[idx] + ' '
	mut i := 0
	for i < g.consts_n.len {
		if !done[i] && i != idx {
			if blob.index(' ' + g.consts_n[i] + ' ') >= 0 {
				return false
			}
		}
		i = i + 1
	}
	return true
}

fn (g G) const_order() []string {
	mut deps := []string{}
	mut i := 0
	for i < g.consts_n.len {
		mut keep := []string{}
		for r in g.const_refs_of(g.consts_v[i]) {
			if g.const_in(r) >= 0 && r != g.consts_n[i] {
				keep << r
			}
		}
		deps << vparse.join_str(keep, ' ')
		i = i + 1
	}
	mut done := []bool{}
	i = 0
	for i < g.consts_n.len {
		done << false
		i = i + 1
	}
	mut order := []string{}
	mut progress := true
	for progress {
		progress = false
		mut best := -1
		mut b := 0
		for b < g.consts_n.len {
			if !done[b] && g.deps_ready(deps, done, b) {
				if best < 0 || g.consts_n[b] < g.consts_n[best] {
					best = b
				}
			}
			b = b + 1
		}
		if best >= 0 {
			done[best] = true
			order << g.consts_n[best]
			progress = true
		}
	}
	return order
}

fn (mut g G) const_code() {
	if g.consts_n.len == 0 {
		return
	}
	order := g.const_order()
	for name in order {
		g.emit('static Value ' + g.c_name(name) + ';')
	}
	g.emit('static void init_consts(void) {')
	g.indent = g.indent + 1
	for name in order {
		idx := g.const_in(name)
		g.emit(g.c_name(name) + ' = ' + g.expr(g.consts_v[idx]) + ';')
	}
	g.indent = g.indent - 1
	g.emit('}')
}

fn (mut g G) function(decl vparse.FnDecl) {
	g.defers = []vparse.Node{}
	prev_ret := g.current
	prev_fn := g.cur_fn
	saved_types := copy_types(g.var_types)
	saved_mut := copy_mut(g.var_mut)
	g.current = decl.ret
	g.cur_fn = decl.name
	mut i := 0
	for p in decl.params {
		mut pt := ''
		if i < decl.ptypes.len {
			pt = g.norm(decl.ptypes[i])
		}
		g.declare(p, false, pt)
		i = i + 1
	}
	g.emit('Value ' + g.c_func(decl.name) + '(' + g.func_sig(decl) + ') {')
	g.indent = g.indent + 1
	body := decl.body
	for st in body {
		g.stmt(st)
	}
	g.emit_defers()
	if decl.ret.len > 0 && (decl.ret[0] == '?' || decl.ret[0] == '!') {
		g.emit('return v_opt_err(v_error(v_str(VMSG_OPT_MISSING_RETURN)));')
	} else {
		g.emit('return v_void();')
	}
	g.indent = g.indent - 1
	g.emit('}')
	g.current = prev_ret
	g.var_types = saved_types
	g.var_mut = saved_mut
	g.cur_fn = prev_fn
}

// Tag-dispatched method tables: every interface call becomes a switch on the
// dynamic struct tag, exactly like the Python generator.
fn (mut g G) interfaces_code() {
	for iface in g.ifaces {
		for want in iface.methods {
			mut sig := []string{}
			sig << 'Value recv'
			mut k := 0
			for k < want.params.len {
				sig << ('Value a' + str(k))
				k = k + 1
			}
			fname := g.iface_c_name(iface.name, want.name)
			g.emit('static Value ' + fname + '(' + vparse.join_str(sig, ', ') + ') {')
			g.indent = g.indent + 1
			g.emit('switch (recv.tag) {')
			g.indent = g.indent + 1
			mut si := 0
			for si < g.structs.len {
				sname := g.structs[si].name
				if g.implements_iface(sname, iface.name) {
					mut cargs := []string{}
					mut j := 0
					for j < want.params.len {
						cargs << ('a' + str(j))
						j = j + 1
					}
					recv := 'v_copy_' + str(si) + '(recv)'
					cm := g.methods[g.method_index(sname, want.name)]
					call := g.c_method(cm) + '(' + vparse.join_str(prepend(recv, cargs), ', ') + ')'
					g.emit('case ' + str(t_obj + si) + ': return ' + call + ';')
				}
				si = si + 1
			}
			g.emit('default:')
			g.indent = g.indent + 1
			g.emit('v_die(VMSG_IFACE_DISPATCH);')
			g.emit('return v_void();')
			g.indent = g.indent - 1
			g.indent = g.indent - 1
			g.emit('}')
			g.indent = g.indent - 1
			g.emit('}')
		}
	}
}

fn (mut g G) method_function(m vparse.MethodDecl) {
	g.defers = []vparse.Node{}
	prev := g.current
	prev_fn := g.cur_fn
	saved_str := g.current_str_type
	saved_types := copy_types(g.var_types)
	saved_mut := copy_mut(g.var_mut)
	g.current = m.ret
	g.cur_fn = g.norm(m.owner) + '.' + m.name
	if m.name == 'str' {
		// A `.str()` body must not call itself; fall back to the auto formatter.
		g.current_str_type = g.norm(m.owner)
	}
	g.declare(m.recv, m.mutable, m.owner)
	mut i := 0
	for p in m.params {
		mut pt := ''
		if i < m.ptypes.len {
			pt = g.norm(m.ptypes[i])
		}
		if p != m.recv {
			g.declare(p, false, pt)
		}
		i = i + 1
	}
	mut decl := []string{}
	decl << ('Value ' + g.c_name(m.recv))
	for p in m.params {
		decl << ('Value ' + g.c_name(p))
	}
	g.emit('Value ' + g.c_method(m) + '(' + vparse.join_str(decl, ', ') + ') {')
	g.indent = g.indent + 1
	for st in m.body {
		g.stmt(st)
	}
	g.emit_defers()
	if m.ret.len > 0 && (m.ret[0] == '?' || m.ret[0] == '!') {
		g.emit('return v_opt_err(v_error(v_str(VMSG_OPT_MISSING_RETURN)));')
	} else {
		g.emit('return v_void();')
	}
	g.indent = g.indent - 1
	g.emit('}')
	g.current = prev
	g.current_str_type = saved_str
	g.var_types = saved_types
	g.var_mut = saved_mut
	g.cur_fn = prev_fn
}

fn (mut g G) bound_methods_code() {
	for m in g.methods {
		if m.mutable {
			continue
		}
		arity := m.params.len
		g.emit('static Value ' + g.c_bind(m) + '(Value recv, Value *args, long long argc) {')
		g.indent = g.indent + 1
		g.emit('if (argc != ' + str(arity) + ') return v_void();')
		if arity == 0 {
			g.emit('(void)args;')
		}
		mut values := []string{}
		values << 'recv'
		mut i := 0
		for i < arity {
			values << ('args[' + str(i) + ']')
			i = i + 1
		}
		g.emit('return ' + g.c_method(m) + '(' + vparse.join_str(values, ', ') + ');')
		g.indent = g.indent - 1
		g.emit('}')
	}
}

fn (mut g G) fn_wrappers_code() {
	for f in g.funcs {
		if f.name.starts_with('C.') {
			continue
		}
		if g.mret_parts(g.fn_ret(f.name)).len > 0 {
			continue
		}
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

fn (mut g G) ffi_ctype(t string) string {
	n := g.norm(t)
	if n == 'int' {
		return 'int'
	}
	if n == 'i8' {
		return 'signed char'
	}
	if n == 'i16' {
		return 'short'
	}
	if n == 'i32' {
		return 'int'
	}
	if n == 'i64' {
		return 'long long'
	}
	if n == 'u8' {
		return 'unsigned char'
	}
	if n == 'u16' {
		return 'unsigned short'
	}
	if n == 'u32' {
		return 'unsigned int'
	}
	if n == 'u64' {
		return 'unsigned long long'
	}
	if n == 'byte' {
		return 'unsigned char'
	}
	if n == 'rune' {
		return 'int'
	}
	if n == 'f32' {
		return 'float'
	}
	if n == 'f64' {
		return 'double'
	}
	if n == 'bool' {
		return 'int'
	}
	if n == 'string' {
		return 'const char*'
	}
	if n == 'voidptr' {
		return 'void*'
	}
	if n == 'void' || n == '' {
		return 'void'
	}
	g.fail('ffi type ' + n)
	return 'void'
}

fn (mut g G) ffi_arg(value string, t string) string {
	n := g.norm(t)
	ctype := g.ffi_ctype(n)
	if n == 'string' {
		return '(const char*)(' + value + ').u.p'
	}
	if n == 'voidptr' {
		return '(void*)(' + value + ').u.p'
	}
	if n == 'bool' {
		return '(int)v_truth(' + value + ')'
	}
	if n == 'f32' || n == 'f64' {
		return '(' + ctype + ')v_to_d(' + value + ')'
	}
	return '(' + ctype + ')v_to_i(' + value + ')'
}

fn (mut g G) ffi_function(f vparse.FnDecl) {
	cname := vparse.segfrom(f.name, 2)
	types := g.fn_ptypes(f.name)
	mut cparams := []string{}
	for t in types {
		cparams << g.ffi_ctype(t)
	}
	cret := g.ffi_ctype(g.fn_ret(f.name))
	mut ret := cret
	if g.fn_ret(f.name) == 'string' {
		ret = 'char*'
	}
	mut plist := vparse.join_str(cparams, ', ')
	if plist == '' {
		plist = 'void'
	}
	g.emit('extern ' + ret + ' ' + cname + '(' + plist + ');')
	mut fparams_sig := g.named_values(f.params.len)
	if fparams_sig == '' {
		fparams_sig = 'void'
	}
	g.emit('Value ' + g.c_func(f.name) + '(' + fparams_sig + ') {')
	g.indent = g.indent + 1
	mut args := []string{}
	mut i := 0
	for t in types {
		args << g.ffi_arg('a' + str(i), t)
		i = i + 1
	}
	call := cname + '(' + vparse.join_str(args, ', ') + ')'
	rtype := g.fn_ret(f.name)
	if cret == 'void' {
		g.emit(call + ';')
		g.emit('return v_void();')
	} else if rtype == 'string' {
		g.emit('const char* r = ' + call + ';')
		g.emit('return v_str(r ? (char*)r : (char*)"");')
	} else if rtype == 'voidptr' {
		g.emit('void* r = ' + call + ';')
		g.emit('return v_obj(22, r);')
	} else if rtype == 'bool' {
		g.emit('int r = ' + call + ';')
		g.emit('return v_bool(r);')
	} else if rtype == 'f32' || rtype == 'f64' {
		g.emit('double r = (double)' + call + ';')
		g.emit('return v_float(r);')
	} else {
		g.emit('long long r = (long long)' + call + ';')
		g.emit('return v_int(r);')
	}
	g.indent = g.indent - 1
	g.emit('}')
}

// ---------------------------------------------------------------- expr

fn (mut g G) expr(node vparse.Node) string {
	if node.tag == 'lambda' {
		return g.lambda_value(node)
	}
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
	if node.tag == 'fnzero' {
		return 'v_fn_zero()'
	}
	if node.tag == 'zeroiface' {
		return 'v_void()'
	}
	if node.tag == 'zero' {
		return 'v_zero(' + str(int_payload(node)) + ')'
	}
	if node.tag == 'var' {
		name := lit_text(node)
		nnx := g.narrowed_expr(name)
		if nnx != '' {
			return nnx
		}
		if g.const_in(name) >= 0 {
			return g.c_name(name)
		}
		if !g.has_var(name) && g.var_type(name) == '' && g.fn_known(name) {
			return 'v_fn_new(' + g.c_fnv(name) + ', v_void())'
		}
		return g.c_name(name)
	}
	if node.tag == 'is' {
		operand := g.expr(node.kids[0])
		tag := g.field_tag(g.norm(lit_text(node.kids[1])))
		return 'v_bool((' + operand + ').tag == ' + str(tag) + ')'
	}
	if node.tag == 'as' {
		operand := node.kids[0]
		stype := g.norm(g.type_of(operand))
		variant := g.norm(lit_text(node.kids[1]))
		text := msg_sum_as_head + stype + msg_sum_as_mid + variant + msg_sum_as_tail
		return 'v_sum_check(' + g.expr(operand) + ', ' + str(g.field_tag(variant)) + ', ' + g.c_string(text) + ')'
	}
	if node.tag == 'float' {
		ip := int_payload(node.kids[0])
		frac := int_payload(node.kids[1])
		digits := int_payload(node.kids[2])
		fs := str(frac)
		mut text := str(ip) + '.' + fs
		if digits > 0 {
			mut pad := ''
			mut k := fs.len
			for k < digits {
				pad = pad + '0'
				k = k + 1
			}
			text = str(ip) + '.' + pad + fs
		}
		return 'v_float(' + text + ')'
	}
	if node.tag == 'zeroopt' {
		return 'v_opt_err(v_str(""))'
	}
	if node.tag == 'none' {
		return 'v_opt_err(v_str(""))'
	}
	if node.tag == 'is' {
		return 'v_bool((' + g.expr(node.kids[0]) + ').tag == ' + str(g.field_tag(lit_text(node.kids[1]))) + ')'
	}
	if node.tag == 'enumval' {
		en := g.norm(lit_text(node.kids[0]))
		ei := g.enum_index(en)
		if ei < 0 {
			g.fail('unknown enum ' + en)
		}
		member := lit_text(node.kids[1])
		mut val := 0
		mut j := 0
		e := g.enums[ei]
		for j < e.members.len {
			if e.members[j] == member {
				val = e.values[j]
			}
			j = j + 1
		}
		return 'v_enum(' + str(t_enum_base + ei) + ', ' + str(val) + ')'
	}
	if node.tag == 'array' {
		return g.array_value(g.array_elem(g.type_of(node)), node.kids[0].kids)
	}
	if node.tag == 'typedarray' {
		elem := g.array_elem(g.norm(lit_text(node.kids[0])))
		return g.array_value(elem, node.kids[1].kids)
	}
	if node.tag == 'fixedarray' {
		count := int_payload(node.kids[0])
		elem := g.norm(lit_text(node.kids[1]))
		if node.kids[2].kids.len == 0 {
			return g.zero_for('[' + str(count) + ']' + elem)
		}
		return g.array_value(elem, node.kids[2].kids)
	}
	if node.tag == 'map' {
		pairs := node.kids[0].kids
		if pairs.len == 0 {
			return 'v_map_make(0)'
		}
		mut items := []string{}
		for pair in pairs {
			items << g.expr(pair.kids[0])
			items << g.expr(pair.kids[1])
		}
		return 'v_map_make(' + str(pairs.len) + ', ' + vparse.join_str(items, ', ') + ')'
	}
	if node.tag == 'maptyped' {
		ptype := g.norm(lit_text(node.kids[0]))
		pairs := node.kids[1].kids
		kt, vt, _ := vparse.split_map_type(ptype)
		if pairs.len == 0 {
			// 空 map 无插入，默认零值标签只能在此显式给出。
			return 'v_map_new_t(' + str(g.field_tag(vt)) + ')'
		}
		mut items := []string{}
		for pair in pairs {
			items << g.value_for(kt, pair.kids[0])
			items << g.value_for(vt, pair.kids[1])
		}
		return 'v_map_make(' + str(pairs.len) + ', ' + vparse.join_str(items, ', ') + ')'
	}
	if node.tag == 'slice' {
		return 'v_slice(' + g.expr(node.kids[0]) + ', ' + g.expr(node.kids[1]) + ', ' + g.expr(node.kids[2]) + ')'
	}
	if node.tag == 'in' {
		ct := g.norm(g.type_of(node.kids[1]))
		parts := split_map(ct)
		if parts.len == 2 {
			return 'v_in(' + g.value_for(parts[0], node.kids[0]) + ', ' + g.expr(node.kids[1]) + ')'
		}
		return 'v_in(' + g.expr(node.kids[0]) + ', ' + g.expr(node.kids[1]) + ')'
	}
	if node.tag == 'index' {
		bt := g.norm(g.type_of(node.kids[0]))
		parts := split_map(bt)
		if parts.len == 2 {
			return 'v_index(' + g.expr(node.kids[0]) + ', ' + g.value_for(parts[0], node.kids[1]) + ')'
		}
		return 'v_index(' + g.expr(node.kids[0]) + ', ' + g.expr(node.kids[1]) + ')'
	}
	if node.tag == 'field' {
		return g.field_get(node)
	}
	if node.tag == 'push' {
		bt := g.norm(g.type_of(node.kids[0]))
		if g.struct_known(bt) && g.method_known(bt, 'push') {
			m := g.methods[g.method_index(bt, 'push')]
			sid := g.struct_index(bt)
			mut recv := g.expr(node.kids[0])
			if !m.mutable && !m.pointer {
				recv = 'v_copy_' + str(sid) + '(' + recv + ')'
			}
			mut want := ''
			if m.ptypes.len > 0 {
				want = g.norm(m.ptypes[0])
			}
			pval := g.hoist_expr(g.value_for(want, node.kids[1]), node.kids[1])
			return g.c_method(m) + '(' + recv + ', ' + pval + ')'
		}
		elem := g.array_elem(bt)
		return 'v_arr_pushv(' + g.expr(node.kids[0]) + ', ' + g.value_for(elem, node.kids[1]) + ')'
	}
	if node.tag == 'methodcall' {
		return g.method_call(node)
	}
	if node.tag == 'propagate' {
		opt := g.expr(node.kids[0])
		temp := g.label('opt_val')
		g.emit('Value ' + temp + ' = ' + opt + ';')
		g.emit('if (!((Opt *)(' + temp + ').u.p)->ok) return ' + temp + ';')
		value := g.label('opt_item')
		g.emit('Value ' + value + ' = ((Opt *)(' + temp + ').u.p)->val;')
		return value
	}
	if node.tag == 'orblock' {
		opt := g.expr(node.kids[0])
		temp := g.label('opt_val')
		value := g.label('opt_item')
		g.emit('Value ' + temp + ' = ' + opt + ';')
		g.emit('Value ' + value + ' = v_void();')
		g.emit('if (((Opt *)(' + temp + ').u.p)->ok) {')
		g.indent = g.indent + 1
		g.emit(value + ' = ((Opt *)(' + temp + ').u.p)->val;')
		g.indent = g.indent - 1
		g.emit('} else {')
		g.indent = g.indent + 1
		g.emit(value + ' = ' + g.expr(node.kids[1]) + ';')
		g.indent = g.indent - 1
		g.emit('}')
		return value
	}
	if node.tag == 'orblockx' {
		opt := g.expr(node.kids[0])
		temp := g.label('opt_val')
		value := g.label('opt_item')
		g.emit('Value ' + temp + ' = ' + opt + ';')
		g.emit('Value ' + value + ' = v_void();')
		g.emit('if (((Opt *)(' + temp + ').u.p)->ok) {')
		g.indent = g.indent + 1
		g.emit(value + ' = ((Opt *)(' + temp + ').u.p)->val;')
		g.indent = g.indent - 1
		g.emit('} else {')
		g.indent = g.indent + 1
		g.push_scope()
		g.declare('err', false, 'string')
		g.emit('Value ' + g.c_name('err') + ' = v_str((char *)((Opt *)(' + temp + ').u.p)->err);')
		stmts := node.kids[1].kids
		mut i := 0
		for i + 1 < stmts.len {
			g.stmt(stmts[i])
			i = i + 1
		}
		if stmts.len > 0 {
			last := stmts[stmts.len - 1]
			if last.tag == 'expr' {
				g.emit(value + ' = ' + g.expr(last.kids[0]) + ';')
			} else {
				g.stmt(last)
			}
		}
		g.pop_scope()
		g.indent = g.indent - 1
		g.emit('}')
		return value
	}
	if node.tag == 'match' {
		return g.match_expr(node)
	}
	if node.tag == 'structlit' {
		return g.struct_lit(node)
	}
	if node.tag == 'positionalstructlit' {
		return g.positional_struct_lit(node)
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
	if node.tag == 'unsafe' {
		g.uid = g.uid + 1
		tmp := 'v_unsafe_' + str(g.uid)
		g.emit('Value ' + tmp + ' = v_void();')
		g.emit('{')
		g.indent = g.indent + 1
		g.push_scope()
		body := node.kids[0].kids
		mut i := 0
		for i < body.len {
			item := body[i]
			if i == body.len - 1 && item.tag == 'expr' {
				g.emit(tmp + ' = ' + g.expr(item.kids[0]) + ';')
			} else {
				g.stmt(item)
			}
			i = i + 1
		}
		g.pop_scope()
		g.indent = g.indent - 1
		g.emit('}')
		return tmp
	}
	if node.tag == 'len' {
		return 'v_len(' + g.expr(node.kids[0]) + ')'
	}
	if node.tag == 'istr' {
		parts := node.kids[0].kids
		if parts.len == 0 {
			return 'v_str("")'
		}
		mut rendered := []string{}
		mut i := 0
		for i < parts.len {
			mut text := g.istr_part(parts[i])
			if parts.len > 1 {
				text = g.hoist_expr(text, parts[i])
			}
			rendered << text
			i = i + 1
		}
		mut out := rendered[0]
		mut j := 1
		for j < rendered.len {
			out = 'v_add(' + out + ', ' + rendered[j] + ')'
			j = j + 1
		}
		return out
	}
	if node.tag == 'gcall' {
		name := node.kids[0].text
		mut targs := []string{}
		for k in node.kids[1].kids {
			targs << k.text
		}
		mang := g.generic_target(name, targs, node.kids[2].kids)
		if g.fn_known(mang) {
			decl := g.funcs[g.fn_index(mang)]
			return g.c_func(mang) + '(' + vparse.join_str(g.call_args(decl, node.kids[2].kids), ', ') + ')'
		}
		g.fail('generics')
		return 'v_void()'
	}
	if node.tag == 'call' {
		return g.call_expr(node)
	}
	g.fail('expression ' + node.tag)
	return 'v_void()'
}

fn (mut g G) bin_expr(node vparse.Node) string {
	op := lit_text(node.kids[0])
	if op == '==' || op == '!=' {
		if node.kids[1].tag == 'none' || node.kids[2].tag == 'none' {
			mut other := node.kids[1]
			if node.kids[1].tag == 'none' {
				other = node.kids[2]
			}
			mut checker := 'v_opt_is_none'
			if op == '!=' {
				checker = 'v_opt_is_some'
			}
			return checker + '(' + g.expr(other) + ')'
		}
	}
	left := g.hoist_expr(g.expr(node.kids[1]), node.kids[1])
	if op == '<<' {
		// The pushed value goes through value_for, so pinning it here as well
		// would evaluate it twice.
		elem := g.array_elem(g.type_of(node.kids[1]))
		if elem != '' {
			return 'v_arr_pushv(' + left + ', ' + g.value_for(elem, node.kids[2]) + ')'
		}
	}
	guarded := op == '&&' || op == '||'
	if guarded {
		g.no_hoist = g.no_hoist + 1
	}
	right := g.hoist_expr(g.expr(node.kids[2]), node.kids[2])
	if guarded {
		g.no_hoist = g.no_hoist - 1
	}
	if op == '<<' {
		return 'v_shl(' + left + ', ' + right + ')'
	}
	if op == '>>' {
		return 'v_shr(' + left + ', ' + right + ')'
	}
	if op == '+' {
		ltype := g.norm(g.type_of(node.kids[1]))
		rtype := g.norm(g.type_of(node.kids[2]))
		mut lv := left
		mut rv := right
		if ltype == 'string' && g.struct_known(rtype) {
			rv = g.field_repr(rtype, right)
		} else if rtype == 'string' && g.struct_known(ltype) {
			lv = g.field_repr(ltype, left)
		}
		return 'v_add(' + lv + ', ' + rv + ')'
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
		cexpr := g.expr(callee)
		mut vals := []string{}
		for a in args_node.kids {
			vals << g.expr(a)
		}
		mut ptr := '(Value *)0'
		if vals.len > 0 {
			ptr = '(Value[' + str(vals.len) + ']){' + vparse.join_str(vals, ', ') + '}'
		}
		return 'v_fn_call(' + cexpr + ', ' + ptr + ', ' + str(vals.len) + ')'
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
	if g.sum_known(g.norm(name)) {
		return g.expr(args_node.kids[0])
	}
	if !g.fn_known(name) && g.has_var(name) {
		mut vals := []string{}
		for a in args_node.kids {
			vals << g.expr(a)
		}
		mut fptr := '(Value *)0'
		if vals.len > 0 {
			fptr = '(Value[' + str(vals.len) + ']){' + vparse.join_str(vals, ', ') + '}'
		}
		return 'v_fn_call(' + g.c_name(name) + ', ' + fptr + ', ' + str(vals.len) + ')'
	}
	if name == 'error' {
		return 'v_error(' + g.value_for('string', args_node.kids[0]) + ')'
	}
	if name == 'int' {
		return 'v_int(v_to_i(' + g.expr(args_node.kids[0]) + '))'
	}
	if name == 'bool' {
		return 'v_bool(v_truth(' + g.expr(args_node.kids[0]) + '))'
	}
	if name == 'str' || name == 'string' {
		return g.string_arg(args_node.kids[0])
	}
	if name == 'exit' {
		return 'v_exit(' + g.expr(args_node.kids[0]) + ')'
	}
	if name == 'panic' {
		mut where := g.cur_fn
		if where == '' {
			where = 'unknown'
		}
		return '(v_panic(' + g.value_for('string', args_node.kids[0]) + ', "' + where + '"), v_void())'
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
		return 'v_read_file(' + g.value_for('string', args_node.kids[0]) + ')'
	}
	if name == 'write_file' {
		return 'v_write_file(' + g.value_for('string', args_node.kids[0]) + ', ' + g.value_for('string', args_node.kids[1]) + ', 0)'
	}
	if name == 'append_file' {
		return 'v_write_file(' + g.value_for('string', args_node.kids[0]) + ', ' + g.value_for('string', args_node.kids[1]) + ', 1)'
	}
	if g.gfn_known(name) {
		mang := g.generic_target(name, []string{}, args_node.kids)
		if mang != name && g.fn_known(mang) {
			decl := g.funcs[g.fn_index(mang)]
			return g.c_func(mang) + '(' + vparse.join_str(g.call_args(decl, args_node.kids), ', ') + ')'
		}
	}
	if g.fn_known(name) {
		decl := g.funcs[g.fn_index(name)]
		return g.c_func(name) + '(' + vparse.join_str(g.call_args(decl, args_node.kids), ', ') + ')'
	}
	mut args := []string{}
	for a in args_node.kids {
		args << g.expr(a)
	}
	return g.c_func(name) + '(' + vparse.join_str(args, ', ') + ')'
}

fn (mut g G) call_args(decl vparse.FnDecl, nodes []vparse.Node) []string {
	params := g.fn_ptypes(decl.name)
	mut fixed := params.len
	if decl.variadic && fixed > 0 {
		fixed = fixed - 1
	}
	mut items := nodes
	mut spread := -1
	if items.len > 0 && items[items.len - 1].tag == 'spread' {
		spread = items.len - 1
		items = items[..items.len - 1]
	}
	mut args := []string{}
	mut i := 0
	for i < fixed {
		if i < items.len {
			args << g.hoist_expr(g.value_for(params[i], items[i]), items[i])
		} else {
			mut dv := -1
			mut k := 0
			for k < decl.default_idx.len {
				if decl.default_idx[k] == i {
					dv = k
				}
				k = k + 1
			}
			if dv >= 0 {
				args << g.value_for(params[i], decl.default_val[dv])
			} else {
				args << g.zero_for(params[i])
			}
		}
		i = i + 1
	}
	if decl.variadic && params.len > 0 {
		ptype := params[params.len - 1]
		elem := g.array_elem(ptype)
		if spread >= 0 {
			args << g.expr(nodes[spread].kids[0])
		} else {
			mut elems := []string{}
			mut j := fixed
			for j < items.len {
				elems << g.hoist_expr(g.value_for(elem, items[j]), items[j])
				j = j + 1
			}
			if elems.len > 0 {
				args << ('v_arr_pack(' + str(elems.len) + ', (Value[' + str(elems.len) + ']){' + vparse.join_str(elems, ', ') + '})')
			} else {
				args << 'v_arr_pack(0, (Value *)0)'
			}
		}
	}
	return args
}

fn (mut g G) mret_call(node vparse.Node, outs []string) string {
	name := lit_text(node.kids[0])
	mut args := []string{}
	if g.fn_known(name) {
		decl := g.funcs[g.fn_index(name)]
		args = g.call_args(decl, node.kids[1].kids)
	} else {
		for a in node.kids[1].kids {
			args << g.expr(a)
		}
	}
	for s in outs {
		args << ('&' + s)
	}
	return g.c_func(name) + '(' + vparse.join_str(args, ', ') + ')'
}

fn (mut g G) print_arg(node vparse.Node) string {
	ftype := g.type_of(node)
	if g.struct_known(ftype) || g.sum_known(g.norm(ftype)) {
		return g.field_repr(ftype, g.expr(node))
	}
	ps, rt, ok := vparse.fn_type_parts(g.norm(ftype))
	if ok {
		// Function values print as their signature, like official V.
		return 'v_str(' + g.c_string(vparse.fn_type_pretty(ps, rt)) + ')'
	}
	return g.expr(node)
}

// `str(x)` / implicit string conversion: structs and sum values go through the
// same explicit-or-auto `.str()` selection as printing.
fn (mut g G) string_arg(node vparse.Node) string {
	ftype := g.type_of(node)
	expr := g.expr(node)
	if g.struct_known(ftype) || g.sum_known(g.norm(ftype)) {
		return g.field_repr(ftype, expr)
	}
	ps, rt, ok := vparse.fn_type_parts(g.norm(ftype))
	if ok {
		return 'v_str(' + g.c_string(vparse.fn_type_pretty(ps, rt)) + ')'
	}
	return 'v_to_str(' + expr + ')'
}

// ---------------------------------------------------------------- stmts

fn (mut g G) return_value(node vparse.Node) string {
	ret := g.current
	mut prefix := ''
	if ret.len > 0 {
		if ret[0] == '?' || ret[0] == '!' {
			prefix = ret[0]
		}
	}
	if prefix == '' {
		return g.value_for(ret, node)
	}
	t := g.type_of(node)
	if t == 'none' {
		return 'v_opt_err(v_str(""))'
	}
	if t == 'error' {
		return 'v_opt_err(' + g.expr(node) + ')'
	}
	return 'v_opt_ok(' + g.value_for(vparse.segfrom(ret, 1), node) + ')'
}

fn (mut g G) mret_stmt(node vparse.Node) {
	call := node.kids[1]
	mut parts := []string{}
	if call.tag == 'call' && call.kids[0].tag == 'lit' {
		parts = g.mret_parts(g.fn_ret(call.kids[0].text))
	}
	if parts.len == 0 {
		g.fail('statement ' + node.tag)
	}
	mut names := []string{}
	for k in node.kids[0].kids {
		names << lit_text(k)
	}
	if names.len != parts.len {
		g.fail('statement ' + node.tag)
	}
	mut outs := []string{}
	mut i := 0
	for i < parts.len {
		g.uid = g.uid + 1
		tmp := 'v_mr_' + str(g.uid)
		g.emit('Value ' + tmp + ' = v_void();')
		outs << tmp
		i = i + 1
	}
	g.emit(g.mret_call(call, outs) + ';')
	i = 0
	for i < names.len {
		if names[i] != '_' {
			if node.tag == 'mvardecl' {
				g.declare(names[i], false, parts[i])
				g.emit('Value ' + g.c_name(names[i]) + ' = ' + outs[i] + ';')
			} else {
				g.emit(g.c_name(names[i]) + ' = ' + outs[i] + ';')
			}
		}
		i = i + 1
	}
}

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
	if node.tag == 'mvardecl' || node.tag == 'massign' {
		g.mret_stmt(node)
		return
	}
	if node.tag == 'vardecl' {
		name := lit_text(node.kids[0])
		mutable := lit_text(node.kids[2]) == 'true'
		mut stype := g.type_of(node.kids[1])
		if node.kids.len > 3 {
			ptext := lit_text(node.kids[3])
			if ptext != '' {
				stype = ptext
			}
		}
		g.declare(name, mutable, stype)
		// `sum := p.sum` keeps the method signature around so `sum()` can be
		// typed exactly like the Python generator does.
		val := node.kids[1]
		if val.tag == 'field' {
			owner := g.norm(g.type_of(val.kids[0]))
			fname := lit_text(val.kids[1])
			if g.struct_known(owner) && g.method_known(owner, fname) {
				g.fn_methods[name] = g.method_index(owner, fname)
			}
		}
		g.emit('Value ' + g.c_name(name) + ' = ' + g.value_for(stype, node.kids[1]) + ';')
		return
	}
	if node.tag == 'return' {
		if node.kids.len == 0 {
			g.emit('return v_void();')
			return
		}
		parts := g.mret_parts(g.norm(g.current))
		if parts.len > 0 {
			g.emit_mret_return(node.kids[0], parts)
			return
		}
		if node.kids[0].tag == 'mtuple' {
			g.fail('expression mtuple')
		}
		if node.kids[0].tag == 'nil' {
			if g.defers.len > 0 {
				g.emit_defers()
			}
			g.emit('return v_void();')
			return
		}
		if g.defers.len > 0 {
			g.uid = g.uid + 1
			ret := 'v_ret_' + str(g.uid)
			g.emit('Value ' + ret + ' = ' + g.return_value(node.kids[0]) + ';')
			g.emit_defers()
			g.emit('return ' + ret + ';')
			return
		}
		g.emit('return ' + g.return_value(node.kids[0]) + ';')
		return
	}
	if node.tag == 'if' {
		nn, nt, is_ne, is_eq, usable := optional_narrowing(g, node.kids[0])
		mut tn_name := ''
		mut tn_type := ''
		mut tn_x := ''
		if usable && is_ne {
			tn_name = nn
			tn_type = nt
		}
		mut fn_name := ''
		mut fn_type := ''
		mut fn_x := ''
		if usable && is_eq {
			fn_name = nn
			fn_type = nt
		}
		if !usable {
			g.is_narrowing(node.kids[0])
			tn_name = g.nres_n
			tn_type = g.nres_t
			tn_x = g.nres_x
		}
		g.emit('if (v_truth(' + g.expr(node.kids[0]) + ')) {')
		g.indent = g.indent + 1
		g.block_narrow(node.kids[1].kids, tn_name, tn_type, tn_x)
		g.indent = g.indent - 1
		g.emit('}')
		if node.kids.len > 2 && node.kids[2].tag != 'nil' {
			g.emit('else {')
			g.indent = g.indent + 1
			tail := node.kids[2]
			if tail.tag == 'block' {
				g.block_narrow(tail.kids[0].kids, fn_name, fn_type, fn_x)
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
	if node.tag == 'forin' {
		g.for_in_stmt(node)
		return
	}
	if node.tag == 'defer' {
		g.defers << node.kids[0]
		return
	}
	if node.tag == 'matchstmt' {
		g.match_stmt(node)
		return
	}
	if node.tag == 'assert' {
		cond := g.expr(node.kids[0])
		mut amsg := 'v_str("")'
		if node.kids[1].tag != 'nil' {
			amsg = g.value_for('string', node.kids[1])
		}
		g.emit('if (!v_truth(' + cond + ')) v_assert_fail((const char *)(' + amsg + ').u.p);')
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
	if node.tag == 'unsafe' {
		g.emit('{')
		g.indent = g.indent + 1
		g.block(node.kids[0].kids)
		g.indent = g.indent - 1
		g.emit('}')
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
			g.emit(g.c_name(name) + ' = ' + g.value_for(g.var_type(name), value) + ';')
			return
		}
		g.declare(name, false, '')
		g.emit('Value ' + g.c_name(name) + ' = ' + g.expr(value) + ';')
		return
	}
	if target.tag == 'field' {
		parent := g.norm(g.type_of(target.kids[0]))
		field := lit_text(target.kids[1])
		path := g.field_path(parent, field)
		ftype := g.field_path_type(parent, path)
		if ftype == '' {
			g.fail('assign unknown field ' + field)
		}
		tag := g.field_tag(ftype)
		val := g.value_for(ftype, value)
		lv := g.field_lvalue_path(g.expr(target.kids[0]), parent, path)
		g.emit(lv + ' = v_cast(' + val + ', ' + str(tag) + ');')
		return
	}
	if target.tag == 'index' {
		bt := g.norm(g.type_of(target.kids[0]))
		base := g.expr(target.kids[0])
		mut ttype := ''
		mut idx := ''
		if bt.starts_with('[]') {
			ttype = vparse.segfrom(bt, 2)
			idx = g.expr(target.kids[1])
		} else {
			kt, vt, _ := vparse.split_map_type(bt)
			ttype = vt
			idx = g.value_for(kt, target.kids[1])
		}
		val := g.value_for(ttype, value)
		g.emit('v_set_index(' + base + ', ' + idx + ', ' + val + ');')
		return
	}
	g.fail('assignment target ' + target.tag)
}

fn (g G) narrowed_type(name string) string {
	mut i := g.narrow_n.len
	for i > 0 {
		i = i - 1
		if g.narrow_n[i] == name {
			return g.narrow_t[i]
		}
	}
	return ''
}

fn (g G) narrowed_expr(name string) string {
	mut i := g.narrow_n.len
	for i > 0 {
		i = i - 1
		if g.narrow_n[i] == name {
			if g.narrow_x[i] != '' {
				return g.narrow_x[i]
			}
			return '((Opt *)(' + g.c_name(name) + ').u.p)->val'
		}
	}
	return ''
}

fn (mut g G) push_narrow(nn string, nt string, nx string) {
	if nn == '' {
		return
	}
	g.narrow_n << nn
	g.narrow_t << nt
	g.narrow_x << nx
}

fn (mut g G) pop_narrow(nn string) {
	if nn == '' {
		return
	}
	g.narrow_n = g.narrow_n[..g.narrow_n.len - 1]
	g.narrow_t = g.narrow_t[..g.narrow_t.len - 1]
	g.narrow_x = g.narrow_x[..g.narrow_x.len - 1]
}

fn (mut g G) is_narrowing(cond vparse.Node) {
	g.nres_n = ''
	g.nres_t = ''
	g.nres_x = ''
	if cond.tag != 'is' {
		return
	}
	target := cond.kids[0]
	if target.tag != 'var' {
		return
	}
	name := lit_text(target)
	stype := g.norm(g.var_type(name))
	variant := g.norm(lit_text(cond.kids[1]))
	if !g.sum_known(stype) {
		return
	}
	if !g.sum_member(stype, variant) {
		return
	}
	g.nres_n = name
	g.nres_t = variant
	g.nres_x = g.c_name(name)
}

fn (mut g G) block_narrow(stmts []vparse.Node, nn string, nt string, nx string) {
	g.push_narrow(nn, nt, nx)
	g.push_scope()
	for st in stmts {
		g.stmt(st)
	}
	g.pop_scope()
	g.pop_narrow(nn)
}

fn optional_narrowing(g G, cond vparse.Node) (string, string, bool, bool, bool) {
	if cond.tag != 'bin' {
		return '', '', false, false, false
	}
	op := lit_text(cond.kids[0])
	if op != '==' && op != '!=' {
		return '', '', false, false, false
	}
	mut target := cond.kids[1]
	if cond.kids[2].tag == 'none' {
		target = cond.kids[1]
	} else if cond.kids[1].tag == 'none' {
		target = cond.kids[2]
	} else {
		return '', '', false, false, false
	}
	if target.tag != 'var' {
		return '', '', false, false, false
	}
	name := lit_text(target)
	stype := g.norm(g.var_type(name))
	if stype.len == 0 || stype[0] != '?' {
		return '', '', false, false, false
	}
	return name, vparse.segfrom(stype, 1), op == '!=', op == '==', true
}

fn (mut g G) block(stmts []vparse.Node) {
	g.push_scope()
	for st in stmts {
		g.stmt(st)
	}
	g.pop_scope()
}

fn (g G) has_dot(s string) bool {
	mut i := 0
	for i < s.len {
		if s[i] == '.' {
			return true
		}
		i = i + 1
	}
	return false
}

fn (g G) dot_index(s string) int {
	mut i := 0
	for i < s.len {
		if s[i] == '.' {
			return i
		}
		i = i + 1
	}
	return -1
}

fn (g G) sum_member(stype string, variant string) bool {
	for v in g.sum_variants(stype) {
		if v == variant {
			return true
		}
	}
	return false
}

fn (g G) qualify_variant(stype string, name string) string {
	n := g.norm(name)
	if n == '' {
		return n
	}
	if g.has_dot(n) {
		return n
	}
	if type_tag(n) != -3 {
		return n
	}
	pos := g.dot_index(stype)
	if pos >= 0 {
		return vparse.segstr(stype, 0, pos) + '.' + n
	}
	return n
}

fn (g G) pattern_variant(stype string, pattern vparse.Node) string {
	if pattern.tag == 'var' {
		return g.qualify_variant(stype, lit_text(pattern))
	}
	if pattern.tag == 'field' && pattern.kids[0].tag == 'var' {
		return g.norm(lit_text(pattern.kids[0]) + '.' + lit_text(pattern.kids[1]))
	}
	return ''
}

fn (mut g G) match_pattern_cond(value string, pattern vparse.Node, stype string) string {
	if pattern.tag == 'range' {
		low := g.expr(pattern.kids[0])
		high := g.expr(pattern.kids[1])
		return 'v_bool(v_truth(v_ge(' + value + ', ' + low + ')) && v_truth(v_le(' + value + ', ' + high + ')))'
	}
	if g.sum_known(stype) && (pattern.tag == 'var' || pattern.tag == 'field') {
		variant := g.pattern_variant(stype, pattern)
		return 'v_bool((' + value + ').tag == ' + str(g.field_tag(variant)) + ')'
	}
	return 'v_eq(' + value + ', ' + g.expr(pattern) + ')'
}

fn (mut g G) match_condition(value string, patterns []vparse.Node, stype string) string {
	mut parts := []string{}
	for p in patterns {
		parts << g.match_pattern_cond(value, p, stype)
	}
	mut out := parts[0]
	mut i := 1
	for i < parts.len {
		out = 'v_bool(v_truth(' + out + ') || v_truth(' + parts[i] + '))'
		i = i + 1
	}
	return out
}

fn (mut g G) match_stmt(node vparse.Node) {
	value := g.label('match_subj')
	stype := g.norm(g.type_of(node.kids[0]))
	g.push_scope()
	g.emit('Value ' + value + ' = ' + g.expr(node.kids[0]) + ';')
	mut first := true
	for branch in node.kids[1].kids {
		patterns := branch.kids[0]
		if patterns.tag == 'nil' {
			g.emit('else {')
		} else {
			cond := g.match_condition(value, patterns.kids, stype)
			mut kw := 'if'
			if !first {
				kw = 'else if'
			}
			g.emit(kw + ' (v_truth(' + cond + ')) {')
			first = false
		}
		g.indent = g.indent + 1
		g.sum_narrowing(node, patterns, value)
		nn := g.nres_n
		g.push_narrow(nn, g.nres_t, g.nres_x)
		g.block(branch.kids[1].kids)
		g.pop_narrow(nn)
		g.indent = g.indent - 1
		g.emit('}')
	}
	g.pop_scope()
}

fn (mut g G) sum_narrowing(node vparse.Node, patterns vparse.Node, value string) {
	g.nres_n = ''
	g.nres_t = ''
	g.nres_x = ''
	stype := g.norm(g.type_of(node.kids[0]))
	if !g.sum_known(stype) {
		return
	}
	if node.kids[0].tag != 'var' {
		return
	}
	if patterns.tag != 'list' || patterns.kids.len != 1 {
		return
	}
	variant := g.pattern_variant(stype, patterns.kids[0])
	if !g.sum_member(stype, variant) {
		return
	}
	g.nres_n = lit_text(node.kids[0])
	g.nres_t = variant
	g.nres_x = value
}

fn (mut g G) match_expr(node vparse.Node) string {
	subject_expr := g.expr(node.kids[0])
	stype := g.norm(g.type_of(node.kids[0]))
	temp := g.label('match_val')
	g.emit('Value ' + temp + ' = v_void();')
	mut first := true
	for branch in node.kids[1].kids {
		patterns := branch.kids[0]
		if patterns.tag == 'nil' {
			g.emit('else {')
		} else {
			cond := g.match_condition(subject_expr, patterns.kids, stype)
			mut kw := 'if'
			if !first {
				kw = 'else if'
			}
			g.emit(kw + ' (v_truth(' + cond + ')) {')
			first = false
		}
		g.indent = g.indent + 1
		g.sum_narrowing(node, patterns, subject_expr)
		nn := g.nres_n
		g.push_narrow(nn, g.nres_t, g.nres_x)
		g.push_scope()
		body := branch.kids[1].kids
		if body.len > 0 {
			g.emit(temp + ' = ' + g.expr(body[0].kids[0]) + ';')
		}
		g.pop_scope()
		g.pop_narrow(nn)
		g.indent = g.indent - 1
		g.emit('}')
	}
	return temp
}

fn (mut g G) emit_mret_return(value vparse.Node, parts []string) {
	mut items := []vparse.Node{}
	if value.tag == 'mtuple' && value.kids.len > 0 {
		items = value.kids[0].kids
	}
	if items.len != parts.len {
		g.fail('expression mtuple')
	}
	mut outs := []string{}
	mut i := 0
	for i < parts.len {
		g.uid = g.uid + 1
		tmp := 'v_rv_' + str(g.uid)
		g.emit('Value ' + tmp + ' = ' + g.value_for(parts[i], items[i]) + ';')
		outs << tmp
		i = i + 1
	}
	g.emit_defers()
	i = 0
	for i < outs.len {
		g.emit('*r' + str(i) + ' = ' + outs[i] + ';')
		i = i + 1
	}
	g.emit('return v_void();')
}

fn (mut g G) emit_defers() {
	mut i := g.defers.len
	for i > 0 {
		i = i - 1
		g.emit('{')
		g.indent = g.indent + 1
		g.block(g.defers[i].kids)
		g.indent = g.indent - 1
		g.emit('}')
	}
}

fn (mut g G) for_in_stmt(node vparse.Node) {
	names := node.kids[0].kids
	iterable := node.kids[1]
	body := node.kids[2].kids
	iter_type := g.type_of(iterable)
	elem_type := g.array_elem(iter_type)
	g.emit('{')
	g.indent = g.indent + 1
	g.push_scope()
	g.uid = g.uid + 1
	uid := g.uid
	it := 'v_it_' + str(uid)
	raw := 'v_i_' + str(uid)
	arr := 'v_a_' + str(uid)
	mp := 'v_m_' + str(uid)
	mi := 'v_mi_' + str(uid)
	mn := 'v_mn_' + str(uid)
	g.emit('Value ' + it + ' = ' + g.expr(iterable) + ';')
	g.emit('MapKeyItem *' + mi + ' = NULL;')
	g.emit('long long ' + mn + ' = 0;')
	g.emit('if (' + it + '.tag == ' + str(t_arr) + ' && ' + it + '.u.p) {')
	g.indent = g.indent + 1
	g.emit('Arr *' + arr + ' = (Arr *)' + it + '.u.p;')
	g.push_scope()
	if names.len == 1 {
		g.declare(lit_text(names[0]), false, elem_type)
	} else {
		g.declare(lit_text(names[0]), false, 'int')
		g.declare(lit_text(names[1]), false, elem_type)
	}
	cont1 := g.label('forin_arr_cont')
	g.loop_cont << cont1
	g.emit('for (long long ' + raw + ' = 0; ' + raw + ' < ' + arr + '->len; ' + raw + '++) {')
	g.indent = g.indent + 1
	if names.len == 1 {
		g.emit('Value ' + g.c_name(lit_text(names[0])) + ' = ' + arr + '->data[' + raw + '];')
	} else {
		g.emit('Value ' + g.c_name(lit_text(names[0])) + ' = v_int(' + raw + ');')
		g.emit('Value ' + g.c_name(lit_text(names[1])) + ' = ' + arr + '->data[' + raw + '];')
	}
	for st in body {
		g.stmt(st)
	}
	g.emit(cont1 + ': ;')
	g.indent = g.indent - 1
	g.emit('}')
	g.loop_cont = g.loop_cont[..g.loop_cont.len - 1]
	g.pop_scope()
	g.indent = g.indent - 1
	g.emit('} else if (' + it + '.tag == ' + str(t_map) + ' && ' + it + '.u.p) {')
	g.indent = g.indent + 1
	g.emit('Map *' + mp + ' = (Map *)' + it + '.u.p;')
	g.emit(mi + ' = v_map_order(' + mp + ', &' + mn + ');')
	g.push_scope()
	for nm in names {
		g.declare(lit_text(nm), false, '')
	}
	cont2 := g.label('forin_map_cont')
	g.loop_cont << cont2
	g.emit('for (long long ' + raw + ' = 0; ' + raw + ' < ' + mn + '; ' + raw + '++) {')
	g.indent = g.indent + 1
	g.emit('Value ' + g.c_name(lit_text(names[0])) + ' = ' + mi + '[' + raw + '].entry->key;')
	if names.len > 1 {
		g.emit('Value ' + g.c_name(lit_text(names[1])) + ' = ' + mi + '[' + raw + '].entry->val;')
	}
	for st in body {
		g.stmt(st)
	}
	g.emit(cont2 + ': ;')
	g.indent = g.indent - 1
	g.emit('}')
	g.loop_cont = g.loop_cont[..g.loop_cont.len - 1]
	g.pop_scope()
	g.indent = g.indent - 1
	g.emit('} else if (' + it + '.tag == ' + str(t_str) + ' && ' + it + '.u.p) {')
	g.indent = g.indent + 1
	g.emit('const char *v_s_' + str(g.uid) + ' = (const char *)' + it + '.u.p;')
	g.push_scope()
	for nm in names {
		g.declare(lit_text(nm), false, '')
	}
	cont3 := g.label('forin_str_cont')
	g.loop_cont << cont3
	g.emit('for (long long ' + raw + ' = 0; v_s_' + str(g.uid) + '[' + raw + ']; ' + raw + '++) {')
	g.indent = g.indent + 1
	if names.len == 1 {
		g.emit('Value ' + g.c_name(lit_text(names[0])) + ' = v_str(v_strdup_len(v_s_' + str(g.uid) + ' + ' + raw + ', 1));')
	} else {
		g.emit('Value ' + g.c_name(lit_text(names[0])) + ' = v_int(' + raw + ');')
		g.emit('Value ' + g.c_name(lit_text(names[1])) + ' = v_str(v_strdup_len(v_s_' + str(g.uid) + ' + ' + raw + ', 1));')
	}
	for st in body {
		g.stmt(st)
	}
	g.emit(cont3 + ': ;')
	g.indent = g.indent - 1
	g.emit('}')
	g.loop_cont = g.loop_cont[..g.loop_cont.len - 1]
	g.pop_scope()
	g.indent = g.indent - 1
	g.emit('} else {')
	g.indent = g.indent + 1
	g.emit('v_die(VMSG_FORIN_UNSUPPORTED);')
	g.indent = g.indent - 1
	g.emit('}')
	g.emit('if (' + mi + ') free(' + mi + ');')
	g.pop_scope()
	g.indent = g.indent - 1
	g.emit('}')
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

// compile_to_c 把 src_path 生成到 out_path；返回退出码，0 表示成功。
// 这是原来的 main 主体，参数解析与 C 编译器调用交给 vdriver。
fn compile_to_c(src_path string, out_path string, opt bool) (int, []string) {
	mut deps := []string{}
	src := os.read_file(src_path)
	toks := vlex.tokenize(src)
	mut p := vparse.new_parser(toks)
	p.parse_program()
	if p.bad {
		eprintln('codegen: parse error: ' + p.errtxt)
		return 3, deps
	}
	deps << src_path
	// 语义检查（自举第二步）：口径与 Python 侧 `sem.py` 一致；检查器覆盖不到的
	// 构造返回 unsupported，此时按“不检查”继续生成，绝不因为缺口拒掉合法程序。
	tree := vparse.dump_program(p)
	diag, unsup, dpos := vsem.check(tree, src_path)
	if unsup == '' && diag != '' {
		eprintln(vsem.diag_line(src, src_path, diag, dpos))
		return 2, deps
	}
	mut g := G{
		includes: p.includes
		funcs: p.funcs
		methods: p.methods
		structs: p.structs
		enums: p.enums
		sums: p.sums_n
		sums_t: p.sums_v
		alias_names: p.aliases_n
		alias_types: p.aliases_t
		ifaces: p.ifaces
		gfns: p.gfns
		gmethods: p.gmethods
		gstructs: p.gstructs
		consts_n: p.consts_n
		consts_v: p.consts_v
		labels: map[string]string{}
		fn_methods: map[string]int{}
		src_path: src_path
	}
	vmod := os.join_path(os.dir(src_path), 'v.mod')
	if os.exists(vmod) {
		deps << vmod
	}
	if p.imports.len > 0 || os.exists(vmod) {
		prog := vmodules.load(src_path)
		if prog.bad {
			eprintln('codegen: ' + prog.err)
			return 3, deps
		}
		for f in prog.files {
			deps << f
		}
		g = G{
			includes: prog.includes
			funcs: prog.funcs
			methods: prog.methods
			structs: prog.structs
			enums: prog.enums
			sums: prog.sums_n
			sums_t: prog.sums_v
			alias_names: prog.alias_n
			alias_types: prog.alias_t
			ifaces: prog.ifaces
			gfns: prog.gfns
			gmethods: prog.gmethods
			gstructs: prog.gstructs
			consts_n: prog.consts_n
			consts_v: prog.consts_v
			labels: map[string]string{}
			fn_methods: map[string]int{}
			src_path: src_path
		}
	}
	// 中端常量折叠（自举第三步）：只在 `-O` 下走。默认路径必须与种子逐字节一致，
	// 否则 F5 不动点立刻断。折叠放在语义检查之后，错误优先级与 Python 侧一致。
	if opt {
		fs, ms := viropt.program(g.funcs, g.methods)
		g.funcs = fs
		g.methods = ms
	}
	text := g.program()
	os.write_file(out_path, text)
	return 0, deps
}

// write_runtime 把裁剪后的 funcs.c 与 messages.h 写到生成的 C 旁边：
// 生成的 C 第一行是 `#include "funcs.c"`，没有这两个文件就编不过。
fn write_runtime(root_path string, c_path string) int {
	rt_src := os.read_file(os.join_path(root_path, 'vlib/compiler/crt/funcs.c'))
	msg_src := os.read_file(os.join_path(root_path, 'vlib/compiler/crt/messages.h'))
	prog := os.read_file(c_path)
	trimmed, _kept := vtrim.trim(rt_src, prog)
	dir_path := os.dir(c_path)
	os.write_file(os.join_path(dir_path, 'funcs.c'), trimmed)
	os.write_file(os.join_path(dir_path, 'messages.h'), msg_src)
	return 0
}

fn drop_runtime(c_path string) {
	dir_path := os.dir(c_path)
	os.rm(c_path)
	os.rm(os.join_path(dir_path, 'funcs.c'))
	os.rm(os.join_path(dir_path, 'messages.h'))
}

fn main() {
	opts, err := vdriver.parse_args(os.args())
	if err != '' {
		eprintln('vlang: ' + err)
		eprintln(vdriver.usage_text())
		exit(2)
	}
	if opts.help {
		println(vdriver.usage_text())
		return
	}
	root := vdriver.find_repo_root()
	if opts.version {
		if root != '' {
			println('vlang ' + vdriver.version_of(root))
		} else {
			println('vlang')
		}
		return
	}
	if root == '' {
		eprintln('vlang: ' + vdriver.msg_no_crt)
		exit(5)
	}
	cache_root := vcache.cache_root(root, opts.cache_dir)
	if opts.cache_stats {
		n, bytes := vcache.stats(cache_root)
		line := vcache.fill2(vcache.msg_stats, 'root', cache_root, 'count', str(n))
		println(vcache.fill(line, 'bytes', str(bytes)))
		return
	}
	if opts.cache_clear {
		n, bytes := vcache.clear(cache_root)
		line := vcache.fill2(vcache.msg_cleared, 'root', cache_root, 'count', str(n))
		println(vcache.fill(line, 'bytes', str(bytes)))
		return
	}
	mut out_path := opts.out
	if out_path == '' {
		out_path = vdriver.default_out(opts.src, opts.emit_c, vdriver.looks_windows())
	}
	mut c_path := out_path
	if !opts.emit_c {
		c_path = vdriver.c_path_of(out_path)
	}
	// 缓存只覆盖“一步出 exe”：`-c`/`-k` 要留中间件，产物形态不同，走缓存会把
	// 它们吞掉。
	use_cache := vcache.enabled() && !opts.no_cache && !opts.emit_c && !opts.keep_c
	mut cc_name := opts.cc
	mut cc_opt := opts.cc_opt
	if opts.release {
		// --release 只补默认值：显式给的 --cc / --cc-opt 优先。
		if !opts.cc_set {
			cc_name = 'gcc'
		}
		if cc_opt == '' {
			cc_opt = '-O2'
		}
	}
	cc := vdriver.find_cc(root, cc_name)
	mut key := ''
	if use_cache {
		mut opt_flag := '0'
		if opts.opt {
			opt_flag = '1'
		}
		spec := vcache.Spec{
			kind: vcache.kind_exe
			version: vdriver.version_of(root)
			compiler: vcache.compiler_digest(root)
			src: opts.src
			src_abs: vcache.abs_path(opts.src)
			cwd: os.getwd()
			flags: 'cc=' + cc + ';opt=' + opt_flag + ';ccopt=' + cc_opt
		}
		key = vcache.build_key(spec)
		entry := vcache.lookup(cache_root, vcache.kind_exe, key)
		if entry != '' && vcache.restore(entry, out_path) {
			println(vdriver.fill(vdriver.msg_cached, 'path', out_path))
			return
		}
	}
	rc, deps := compile_to_c(opts.src, c_path, opts.opt)
	if rc != 0 {
		exit(rc)
	}
	write_runtime(root, c_path)
	if opts.emit_c {
		println(vdriver.fill(vdriver.msg_written, 'path', c_path))
		return
	}
	code := vdriver.system_cmd(vdriver.build_cmd(cc, cc_opt, c_path, out_path))
	if code != 0 {
		eprintln('vlang: ' + vdriver.fill(vdriver.msg_cc_failed, 'code', str(code)))
		exit(6)
	}
	if !opts.keep_c {
		drop_runtime(c_path)
	}
	if use_cache && key != '' {
		vcache.store(cache_root, vcache.kind_exe, key, out_path, deps)
	}
	println(vdriver.fill(vdriver.msg_built, 'path', out_path))
}
