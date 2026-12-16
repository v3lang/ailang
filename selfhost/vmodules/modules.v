// 模块加载与名字解析：`vlib/compiler/modules.py` 的 V 重写。
// 职责与 Python 侧一致：发现模块目录、递归加载 import、把每个模块的声明改写成
// `module.name` 限定形式，再合并成一个扁平程序交给代码生成器。
module vmodules

import os
import vlex
import vparse

pub struct ModFile {
pub mut:
	path    string
	modname string
	p       vparse.Parser
}

pub struct ModUnit {
pub mut:
	name    string
	files   []ModFile
	funcs   []string
	structs []string
	enums   []string
	types   []string
	consts  []string
	ifaces  []string
	pf      []string
	ps      []string
	pe      []string
	pt      []string
	pc      []string
	pi      []string
}

pub struct Program {
pub mut:
	includes []string
	funcs    []vparse.FnDecl
	methods  []vparse.MethodDecl
	structs  []vparse.StructDecl
	enums    []vparse.EnumDecl
	sums_n   []string
	sums_v   []string
	alias_n  []string
	alias_t  []string
	ifaces   []vparse.IfaceDecl
	consts_n []string
	consts_v []vparse.Node
	gfns     []vparse.MethodDecl
	gstructs []vparse.GStruct
	gmethods []vparse.MethodDecl
	// files 是本次编译真正读过的源文件（入口 + v.mod 目录下的兄弟文件 +
	// 所有 import 到的模块文件）。构建缓存按它复核依赖是否变化。
	files []string
	bad   bool
	err   string
}

// ---------------------------------------------------------------- helpers

fn has(items []string, key string) bool {
	for it in items {
		if it == key {
			return true
		}
	}
	return false
}

fn add(items []string, key string) []string {
	mut out := items
	if !has(out, key) {
		out << key
	}
	return out
}

fn v_files(dir string) []string {
	mut out := []string{}
	for name in os.ls(dir) {
		if name.ends_with('.v') {
			out << os.join_path(dir, name)
		}
	}
	return out
}

fn mod_rel(name string) string {
	return name.replace('.', '/')
}

fn find_root(entry string) (string, bool) {
	mut d := os.dir(entry)
	for {
		if os.exists(os.join_path(d, 'v.mod')) {
			return d, true
		}
		parent := os.dir(d)
		if parent == d || parent == '' || parent == '.' {
			break
		}
		d = parent
	}
	return os.dir(entry), false
}

fn first_seg(t string) string {
	for i := 0; i < t.len; i++ {
		if t[i] == '.' {
			return vparse.segstr(t, 0, i)
		}
	}
	return t
}

// split_top 按顶层逗号切分 s[a:b]，跳过 []T / map[k]v / 嵌套括号里的逗号。
fn split_top(s string, a int, b int) []string {
	mut out := []string{}
	mut depth := 0
	mut start := a
	mut i := a
	for i < b {
		c := s[i]
		if c == '(' || c == '[' || c == '{' {
			depth = depth + 1
		} else if c == ')' || c == ']' || c == '}' {
			depth = depth - 1
		} else if c == ',' && depth == 0 {
			out << vparse.segstr(s, start, i).trim_space()
			start = i + 1
		}
		i = i + 1
	}
	out << vparse.segstr(s, start, b).trim_space()
	return out
}

// ---------------------------------------------------------------- loader

pub struct Loader {
mut:
	entry    string
	root     string
	has_vmod bool
	vmod_name string
	bases    []string
	mods     []ModUnit
	status   map[string]string
	stk      []string
	stk_n    int
	bad      bool
	err      string
}

fn new_loader(entry string) Loader {
	cwd := os.getwd()
	eparent := os.dir(entry)
	root, has := find_root(entry)
	mut bases := []string{}
	bases << os.join_path(cwd, 'vlib')
	bases << cwd
	bases << root
	bases << eparent
	// modules/ 子目录只作兼容回退，新代码不依赖它。
	bases << os.join_path(root, 'modules')
	bases << os.join_path(eparent, 'modules')
	bases << os.join_path(cwd, 'modules')
	return Loader{
		entry: entry
		root: root
		has_vmod: has
		bases: bases
		status: map[string]string{}
	}
}

fn (mut l Loader) fail(text string) {
	if !l.bad {
		l.bad = true
		l.err = text
	}
}

fn (l &Loader) chain(name string) string {
	mut out := ''
	for i := 0; i < l.stk_n; i++ {
		if i > 0 {
			out = out + ' -> '
		}
		out = out + l.stk[i]
	}
	if out != '' {
		out = out + ' -> '
	}
	return out + name
}

fn (mut l Loader) module_files(name string) []string {
	rel := mod_rel(name)
	mut found_dir := false
	mut seen := []string{}
	for b in l.bases {
		d := os.join_path(b, rel)
		if !os.is_dir(d) {
			continue
		}
		if has(seen, d) {
			continue
		}
		seen << d
		found_dir = true
		files := v_files(d)
		if files.len > 0 {
			return files
		}
	}
	for b in l.bases {
		single := os.join_path(b, rel + '.v')
		if os.is_file(single) {
			return [single]
		}
	}
	if found_dir {
		l.fail(fill(msg_empty, 'name', name))
	} else {
		l.fail(fill(msg_missing, 'name', name))
	}
	return []string{}
}

fn (mut l Loader) parse(path string) vparse.Parser {
	src := os.read_file(path)
	toks := vlex.tokenize(src)
	mut p := vparse.new_parser(toks)
	p.parse_program()
	return p
}

fn (mut l Loader) load_module(name string, files []string) {
	if l.status[name] == 'visiting' {
		l.fail(fill(msg_cycle, 'chain', l.chain(name)))
		return
	}
	if l.status[name] == 'loaded' {
		return
	}
	l.status[name] = 'visiting'
	if l.stk.len <= l.stk_n {
		l.stk << name
	} else {
		l.stk[l.stk_n] = name
	}
	l.stk_n = l.stk_n + 1
	idx := l.mods.len
	l.mods << ModUnit{name: name}
	for f in files {
		mut p := l.parse(f)
		if p.bad {
			l.fail(msg_parse + p.errtxt)
			return
		}
		if p.mod != name {
			l.fail(fill2(msg_mixed, 'name', name, 'file', f).replace('{actual}', p.mod))
			return
		}
		l.mods[idx].files << ModFile{
			path: f
			modname: p.mod
			p: p
		}
		for dep in p.imports {
			dep_name := vparse.segstr(dep, 0, dep.index('|'))
			if l.bad {
				return
			}
			l.load_module(dep_name, l.module_files(dep_name))
			if l.bad {
				return
			}
		}
	}
	l.stk_n = l.stk_n - 1
	l.status[name] = 'loaded'
}

fn (mut l Loader) collect() {
	for i := 0; i < l.mods.len; i++ {
		for f in l.mods[i].files {
			for n in f.p.pub_funcs {
				l.mods[i].pf = add(l.mods[i].pf, n)
			}
			for n in f.p.pub_structs {
				l.mods[i].ps = add(l.mods[i].ps, n)
			}
			for n in f.p.pub_enums {
				l.mods[i].pe = add(l.mods[i].pe, n)
			}
			for n in f.p.pub_types {
				l.mods[i].pt = add(l.mods[i].pt, n)
			}
			for n in f.p.pub_consts {
				l.mods[i].pc = add(l.mods[i].pc, n)
			}
			for n in f.p.pub_ifaces {
				l.mods[i].pi = add(l.mods[i].pi, n)
			}
			for d in f.p.funcs {
				l.mods[i].funcs = add(l.mods[i].funcs, d.name)
			}
			for d in f.p.structs {
				l.mods[i].structs = add(l.mods[i].structs, d.name)
			}
			for d in f.p.gstructs {
				l.mods[i].structs = add(l.mods[i].structs, d.name)
			}
			for d in f.p.enums {
				l.mods[i].enums = add(l.mods[i].enums, d.name)
			}
			for n in f.p.aliases_n {
				l.mods[i].types = add(l.mods[i].types, n)
			}
			for n in f.p.sums_n {
				l.mods[i].types = add(l.mods[i].types, n)
			}
			for n in f.p.consts_n {
				l.mods[i].consts = add(l.mods[i].consts, n)
			}
			for d in f.p.ifaces {
				l.mods[i].ifaces = add(l.mods[i].ifaces, d.name)
			}
		}
	}
}

fn scan_quote(s string, from int) int {
	mut j := from
	mut found := -1
	for j < s.len {
		if s[j] == "'" {
			found = j
		}
		j++
	}
	return found
}

fn (mut l Loader) check_vmod() {
	path := os.join_path(l.root, 'v.mod')
	if !os.is_file(path) {
		return
	}
	text := os.read_file(path)
	at := text.index('name')
	if at < 0 {
		l.fail(msg_vmod)
		return
	}
	q1 := text.index("'")
	if q1 < 0 {
		l.fail(msg_vmod_name)
		return
	}
	mut end := scan_quote(text, q1 + 1)
	if end < 0 {
		end = text.len
	}
	mut vname := vparse.segstr(text, q1 + 1, end)
	vname = vname.trim_space()
	if vname == '' {
		l.fail(msg_vmod_name)
		return
	}
	l.vmod_name = vname
}

// load 是入口：解析 entry、递归加载依赖、合并成扁平程序。
pub fn load(entry string) Program {
	mut l := new_loader(entry)
	if l.has_vmod {
		l.check_vmod()
	}
	if l.bad {
		return Program{bad: true, err: l.err}
	}
	p := l.parse(entry)
	if p.bad {
		return Program{bad: true, err: msg_parse + p.errtxt}
	}
	if p.mod != 'main' {
		return Program{bad: true, err: msg_entry_main}
	}
	mut main_files := []string{}
	main_files << entry
	if l.has_vmod {
		for f in v_files(os.dir(entry)) {
			if os.base(f) != os.base(entry) {
				main_files << f
			}
		}
	}
	l.load_module('main', main_files)
	if l.bad {
		return Program{bad: true, err: l.err}
	}
	mut has_main := false
	for m in l.mods {
		for f in m.files {
			for d in f.p.funcs {
				if d.name == 'main' {
					has_main = true
				}
			}
		}
	}
	if !has_main {
		return Program{bad: true, err: msg_nomain}
	}
	l.collect()
	if l.bad {
		return Program{bad: true, err: l.err}
	}
	return l.merge()
}

// ---------------------------------------------------------------- resolver

// Resolver 把一个模块内的名字改写成 `module.name` 限定形式。
// all/pub 是全局索引，键为 `模块|类别|名字`，类别：f 函数、s 结构体、e 枚举、
// t 类型（别名与 sum）、c 常量、i 接口。
pub struct Resolver {
mut:
	modname string
	aliases []string
	local_f []string
	local_s []string
	local_e []string
	local_t []string
	local_c []string
	local_i []string
	all     []string
	pubs    []string
	bad     bool
	err     string
}

fn new_resolver(unit ModUnit, p vparse.Parser, all []string, pubs []string) Resolver {
	mut aliases := []string{}
	for a in p.import_aliases {
		aliases << a
	}
	return Resolver{
		modname: unit.name
		aliases: aliases
		local_f: unit.funcs
		local_s: unit.structs
		local_e: unit.enums
		local_t: unit.types
		local_c: unit.consts
		local_i: unit.ifaces
		all: all
		pubs: pubs
	}
}

fn (mut r Resolver) fail(text string) {
	if !r.bad {
		r.bad = true
		r.err = text
	}
}

fn (r &Resolver) qual(name string) string {
	if name.starts_with('C.') {
		return name
	}
	if r.modname == 'main' {
		return name
	}
	return r.modname + '.' + name
}

fn alias_of(aliases []string, prefix string) (string, bool) {
	for a in aliases {
		bar := a.index('|')
		if bar < 0 {
			continue
		}
		if vparse.segstr(a, 0, bar) == prefix {
			return vparse.segfrom(a, bar + 1), true
		}
	}
	return '', false
}

fn (r &Resolver) declared(modname string, kind string, name string) bool {
	return has(r.all, modname + '|' + kind + '|' + name)
}

fn (r &Resolver) exported(modname string, kind string, name string) bool {
	return has(r.pubs, modname + '|' + kind + '|' + name)
}

// type_name 与 Python 的 Resolver.type_name 逐步对应。
fn (mut r Resolver) type_name(t string) string {
	if t == '' {
		return t
	}
	if t.len > 1 && t[0] == '(' && vparse.segstr(t, t.len - 1, t.len) == ')' {
		parts := split_top(t, 1, t.len - 1)
		mut out := []string{}
		for part in parts {
			out << r.type_name(part)
		}
		return vparse.multi_return_text(out)
	}
	// `fn(Ctx)http.Response`：函数类型递归到参数与返回值，否则带点的参数会被
	// 当成模块前缀（报 "module `fn(veb` is not imported"）。
	fn_params, fn_ret, isfn := vparse.fn_type_parts(t)
	if isfn {
		mut out := []string{}
		for p in fn_params {
			out << r.type_name(p)
		}
		return vparse.fn_type_text(out, r.type_name(fn_ret))
	}
	if t.starts_with('[]') {
		return '[]' + r.type_name(vparse.segfrom(t, 2))
	}
	n, inner, fixed := vparse.fixed_array_parts(t)
	if fixed {
		return '[' + str(n) + ']' + r.type_name(inner)
	}
	k, v, mapped := vparse.split_map_type(t)
	if mapped {
		return 'map[' + r.type_name(k) + ']' + r.type_name(v)
	}
	mut at := -1
	for i := 0; i < t.len; i++ {
		if t[i] == '[' {
			at = i
			break
		}
	}
	if at > 0 {
		args, after, ok := vparse.type_args_at(t, at)
		if ok && after == t.len && args.len > 0 {
			base := r.type_name(vparse.segstr(t, 0, at))
			mut txt := ''
			for i := 0; i < args.len; i++ {
				if i > 0 {
					txt = txt + ','
				}
				txt = txt + r.type_name(args[i])
			}
			return base + '[' + txt + ']'
		}
	}
	if t.contains('.') {
		if t.starts_with(r.modname + '.') {
			return r.qual(vparse.segfrom(t, r.modname.len + 1))
		}
		prefix := first_seg(t)
		actual, found := alias_of(r.aliases, prefix)
		if found {
			leaf := vparse.segfrom(t, prefix.len + 1)
			if r.exported(actual, 's', leaf) {
				return actual + '.' + leaf
			}
			if r.declared(actual, 's', leaf) {
				r.fail(fill2(msg_private_struct, 'module', actual, 'name', leaf))
				return actual + '.' + leaf
			}
			if r.exported(actual, 'e', leaf) {
				return actual + '.' + leaf
			}
			if r.declared(actual, 'e', leaf) {
				r.fail(fill2(msg_private_enum, 'module', actual, 'name', leaf))
				return actual + '.' + leaf
			}
			if r.exported(actual, 't', leaf) {
				return actual + '.' + leaf
			}
			if r.declared(actual, 't', leaf) {
				r.fail(fill2(msg_private_type, 'module', actual, 'name', leaf))
				return actual + '.' + leaf
			}
			if r.exported(actual, 'i', leaf) {
				return actual + '.' + leaf
			}
			if r.declared(actual, 'i', leaf) {
				r.fail(fill2(msg_private_interface, 'module', actual, 'name', leaf))
				return actual + '.' + leaf
			}
			r.fail(fill2(msg_private_type, 'module', actual, 'name', leaf))
			return actual + '.' + leaf
		}
		r.fail(fill(msg_not_imported, 'name', prefix))
		return t
	}
	if has(r.local_s, t) || has(r.local_e, t) || has(r.local_t, t) {
		return r.qual(t)
	}
	if has(r.local_i, t) {
		return r.qual(t)
	}
	return t
}

fn (mut r Resolver) call_name(name string) string {
	if name.starts_with('C.') {
		return name
	}
	if name.contains('.') {
		if name.starts_with(r.modname + '.') {
			return r.qual(vparse.segfrom(name, r.modname.len + 1))
		}
		prefix := first_seg(name)
		actual, found := alias_of(r.aliases, prefix)
		if found {
			member := vparse.segfrom(name, prefix.len + 1)
			if actual == r.modname {
				return r.qual(member)
			}
			if r.exported(actual, 't', member) {
				return actual + '.' + member
			}
			if r.declared(actual, 't', member) {
				r.fail(fill2(msg_private_type, 'module', actual, 'name', member))
				return actual + '.' + member
			}
			if !r.exported(actual, 'f', member) {
				r.fail(fill2(msg_private_fn, 'module', actual, 'name', member))
				return actual + '.' + member
			}
			return actual + '.' + member
		}
		r.fail(fill(msg_not_imported, 'name', prefix))
		return name
	}
	if has(r.local_f, name) {
		return r.qual(name)
	}
	if has(r.local_t, name) {
		return r.qual(name)
	}
	return name
}

fn (mut r Resolver) ex_list(node vparse.Node) vparse.Node {
	mut kids := []vparse.Node{}
	for k in node.kids {
		kids << r.ex(k)
	}
	return vparse.Node{
		tag: node.tag
		text: node.text
		has: node.has
		pos: node.pos
		kids: kids
	}
}

fn (mut r Resolver) ex_field(node vparse.Node) vparse.Node {
	base := node.kids[0]
	if base.tag == 'var' && base.kids.len > 0 {
		actual, found := alias_of(r.aliases, base.kids[0].text)
		if found {
			name := node.kids[1].text
			if r.exported(actual, 'c', name) {
				return vparse.n1('var', vparse.nl('lit', actual + '.' + name))
			}
			if r.declared(actual, 'c', name) {
				r.fail(fill2(msg_private_const, 'module', actual, 'name', name))
			}
			if r.exported(actual, 'f', name) {
				return vparse.n1('var', vparse.nl('lit', actual + '.' + name))
			}
			if r.declared(actual, 'f', name) {
				r.fail(fill2(msg_private_fn, 'module', actual, 'name', name))
			}
		}
	}
	if base.tag == 'field' && base.kids.len > 0 && base.kids[0].tag == 'var' && base.kids[0].kids.len > 0 {
		actual, found := alias_of(r.aliases, base.kids[0].kids[0].text)
		if found {
			ename := base.kids[1].text
			if r.exported(actual, 'e', ename) {
				return vparse.n2('enumval', vparse.nl('lit', actual + '.' + ename), node.kids[1])
			}
			if r.declared(actual, 'e', ename) {
				r.fail(fill2(msg_private_enum, 'module', actual, 'name', ename))
			}
		}
	}
	return vparse.n2('field', r.ex(base), node.kids[1])
}

fn (mut r Resolver) ex(node vparse.Node) vparse.Node {
	tag := node.tag
	if tag == 'var' {
		if node.kids.len > 0 {
			name := node.kids[0].text
			if has(r.local_c, name) {
				return vparse.n1('var', vparse.nl('lit', r.qual(name)))
			}
		}
		return node
	}
	if tag == 'enumval' {
		return vparse.n2('enumval', vparse.nl('lit', r.type_name(node.kids[0].text)), node.kids[1])
	}
	if tag == 'field' {
		return r.ex_field(node)
	}
	if tag == 'is' || tag == 'as' {
		return vparse.n2(tag, r.ex(node.kids[0]), vparse.nl('lit', r.type_name(node.kids[1].text)))
	}
	if tag == 'call' {
		callee := node.kids[0]
		if callee.tag == 'lit' {
			return vparse.n2('call', vparse.nl('lit', r.call_name(callee.text)), r.ex(node.kids[1]))
		}
		return vparse.n2('call', r.ex(callee), r.ex(node.kids[1]))
	}
	if tag == 'gcall' {
		mut types := []vparse.Node{}
		for k in node.kids[1].kids {
			types << vparse.nl('lit', r.type_name(k.text))
		}
		return vparse.n3('gcall', vparse.nl('lit', r.call_name(node.kids[0].text)),
			vparse.nk('list', types), r.ex(node.kids[2]))
	}
	if tag == 'methodcall' {
		recv := node.kids[0]
		mname := node.kids[1].text
		mut out_recv := r.ex(recv)
		if mname == 'new' && recv.tag == 'var' && recv.kids.len > 0 {
			raw := recv.kids[0].text
			if raw.contains('.') {
				prefix := first_seg(raw)
				leaf := vparse.segfrom(raw, prefix.len + 1)
				_, found := alias_of(r.aliases, prefix)
				if found && leaf.len > 0 && leaf[0] >= 'A' && leaf[0] <= 'Z' {
					out_recv = vparse.n1('var', vparse.nl('lit', r.type_name(raw)))
				}
			} else if has(r.local_s, raw) {
				out_recv = vparse.n1('var', vparse.nl('lit', r.qual(raw)))
			}
		}
		return vparse.n3('methodcall', out_recv, node.kids[1], r.ex(node.kids[2]))
	}
	if tag == 'structlit' {
		mut inits := []vparse.Node{}
		for item in node.kids[1].kids {
			inits << vparse.n1(item.tag, r.ex(item.kids[0]))
		}
		return vparse.n2('structlit', vparse.nl('lit', r.type_name(node.kids[0].text)),
			vparse.nk('list', inits))
	}
	if tag == 'zeroiface' {
		return vparse.n1('zeroiface', vparse.nl('lit', r.type_name(node.kids[0].text)))
	}
	if tag == 'ctif' {
		other := node.kids[3]
		mut out_other := other
		if other.tag != 'nil' {
			out_other = r.ex(other)
		}
		return vparse.n4('ctif', node.kids[0], vparse.nl('lit', r.type_name(node.kids[1].text)),
			r.ex(node.kids[2]), out_other)
	}
	if tag == 'vardecl' {
		if node.kids.len > 3 {
			return vparse.n4('vardecl', node.kids[0], r.ex(node.kids[1]), node.kids[2],
				vparse.nl('lit', r.type_name(node.kids[3].text)))
		}
		return vparse.n3('vardecl', node.kids[0], r.ex(node.kids[1]), node.kids[2])
	}
	if tag == 'mvardecl' || tag == 'massign' {
		return vparse.n2(tag, node.kids[0], r.ex(node.kids[1]))
	}
	if tag == 'mtuple' {
		mut items := []vparse.Node{}
		for k in node.kids[0].kids {
			items << r.ex(k)
		}
		return vparse.n1('mtuple', vparse.nk('list', items))
	}
	if tag == 'typedarray' {
		return vparse.n2('typedarray', vparse.nl('lit', r.type_name(node.kids[0].text)),
			r.ex(node.kids[1]))
	}
	if tag == 'fixedarray' {
		return vparse.n3('fixedarray', node.kids[0], vparse.nl('lit', r.type_name(node.kids[1].text)),
			r.ex(node.kids[2]))
	}
	// lambda 的形参类型与返回类型同样要限定：`fn () http.Response { ... }`
	// 里的 `http.Response` 若不加模块前缀，会被判成 "cannot return ..."。
	// 函数体也必须递归限定，否则体内的 `http.Response{}` 会停在裸名字上，
	// 到 codegen 报 `unknown struct http.Response`（结构体表里是 `net.http.Response`）。
	if tag == 'lambda' {
		mut ptypes := []vparse.Node{}
		for k in node.kids[1].kids {
			ptypes << vparse.n1(k.tag, vparse.nl('lit', r.type_name(k.kids[0].text)))
		}
		return vparse.nk('lambda', [node.kids[0], vparse.nk('list', ptypes),
			vparse.nl('lit', r.type_name(node.kids[2].text)), r.ex(node.kids[3]), node.kids[4], node.kids[5]])
	}
	return r.ex_list(node)
}

// ---------------------------------------------------------------- merge

fn collect_index(l Loader) ([]string, []string) {
	mut all := []string{}
	mut pubs := []string{}
	for m in l.mods {
		for n in m.funcs {
			all << m.name + '|f|' + n
		}
		for n in m.structs {
			all << m.name + '|s|' + n
		}
		for n in m.enums {
			all << m.name + '|e|' + n
		}
		for n in m.types {
			all << m.name + '|t|' + n
		}
		for n in m.consts {
			all << m.name + '|c|' + n
		}
		for n in m.ifaces {
			all << m.name + '|i|' + n
		}
		for n in m.pf {
			pubs << m.name + '|f|' + n
		}
		for n in m.ps {
			pubs << m.name + '|s|' + n
		}
		for n in m.pe {
			pubs << m.name + '|e|' + n
		}
		for n in m.pt {
			pubs << m.name + '|t|' + n
		}
		for n in m.pc {
			pubs << m.name + '|c|' + n
		}
		for n in m.pi {
			pubs << m.name + '|i|' + n
		}
	}
	return all, pubs
}

fn (mut l Loader) merge() Program {
	mut out := Program{}
	all, pubs := collect_index(l)
	mut seen := []string{}
	for unit in l.mods {
		for f in unit.files {
			out.files << f.path
			mut rv := new_resolver(unit, f.p, all, pubs)
			for i := 0; i < f.p.consts_n.len; i++ {
				q := rv.qual(f.p.consts_n[i])
				if has(seen, 'c|' + q) {
					rv.fail(fill2(msg_dup_decl, 'name', q, 'module', unit.name))
				}
				seen << 'c|' + q
				out.consts_n << q
				out.consts_v << rv.ex(f.p.consts_v[i])
			}
			for i := 0; i < f.p.aliases_n.len; i++ {
				q := rv.qual(f.p.aliases_n[i])
				if has(seen, 't|' + q) {
					rv.fail(fill2(msg_dup_decl, 'name', q, 'module', unit.name))
				}
				seen << 't|' + q
				out.alias_n << q
				out.alias_t << rv.type_name(f.p.aliases_t[i])
			}
			for i := 0; i < f.p.sums_n.len; i++ {
				q := rv.qual(f.p.sums_n[i])
				if has(seen, 't|' + q) {
					rv.fail(fill2(msg_dup_decl, 'name', q, 'module', unit.name))
				}
				seen << 't|' + q
				out.sums_n << q
			}
			for item in f.p.sums_v {
				bar := item.index('|')
				if bar < 0 {
					continue
				}
				name := vparse.segstr(item, 0, bar)
				variant := vparse.segfrom(item, bar + 1)
				out.sums_v << rv.qual(name) + '|' + rv.type_name(variant)
			}
			for d in f.p.enums {
				q := rv.qual(d.name)
				if has(seen, 'e|' + q) {
					rv.fail(fill2(msg_dup_decl, 'name', q, 'module', unit.name))
				}
				seen << 'e|' + q
				out.enums << vparse.EnumDecl{
					name: q
					members: d.members
					values: d.values
				}
			}
			for d in f.p.ifaces {
				q := rv.qual(d.name)
				mut methods := []vparse.IfaceMethod{}
				for m in d.methods {
					mut ptypes := []string{}
					for pt in m.ptypes {
						ptypes << rv.type_name(pt)
					}
					methods << vparse.IfaceMethod{
						name: m.name
						params: m.params
						ptypes: ptypes
						ret: rv.type_name(m.ret)
					}
				}
				out.ifaces << vparse.IfaceDecl{
					name: q
					methods: methods
				}
			}
			for d in f.p.funcs {
				q := rv.qual(d.name)
				if has(seen, 'f|' + q) {
					rv.fail(fill2(msg_dup_decl, 'name', q, 'module', unit.name))
				}
				seen << 'f|' + q
				mut ptypes := []string{}
				for pt in d.ptypes {
					ptypes << rv.type_name(pt)
				}
				mut vals := []vparse.Node{}
				for v in d.default_val {
					vals << rv.ex(v)
				}
				mut body := []vparse.Node{}
				for s in d.body {
					body << rv.ex(s)
				}
				out.funcs << vparse.FnDecl{
					name: q
					public: d.public
					params: d.params
					ptypes: ptypes
					ret: rv.type_name(d.ret)
					default_idx: d.default_idx
					default_val: vals
					variadic: d.variadic
					body: body
				}
			}
			for d in f.p.gfns {
				q := rv.qual(d.name)
				if has(seen, 'f|' + q) {
					rv.fail(fill2(msg_dup_decl, 'name', q, 'module', unit.name))
				}
				seen << 'f|' + q
				mut ptypes := []string{}
				for pt in d.ptypes {
					ptypes << rv.type_name(pt)
				}
				mut body := []vparse.Node{}
				for s in d.body {
					body << rv.ex(s)
				}
				out.gfns << vparse.MethodDecl{
					owner: ''
					name: q
					recv: d.recv
					mutable: d.mutable
					pointer: d.pointer
					params: d.params
					ptypes: ptypes
					ret: rv.type_name(d.ret)
					default_idx: d.default_idx
					default_val: d.default_val
					variadic: d.variadic
					body: body
					generic: d.generic
					tparams: d.tparams
				}
			}
			for d in f.p.structs {
				q := rv.qual(d.name)
				if has(seen, 's|' + q) {
					rv.fail(fill2(msg_dup_decl, 'name', q, 'module', unit.name))
				}
				seen << 's|' + q
				mut fields := []vparse.Field{}
				for fl in d.fields {
					fields << vparse.Field{
						name: fl.name
						typ: rv.type_name(fl.typ)
						public: fl.public
						mutable: fl.mutable
						embed: fl.embed
					}
				}
				out.structs << vparse.StructDecl{
					name: q
					public: d.public
					fields: fields
				}
			}
			for d in f.p.gstructs {
				q := rv.qual(d.name)
				if has(seen, 's|' + q) {
					rv.fail(fill2(msg_dup_decl, 'name', q, 'module', unit.name))
				}
				seen << 's|' + q
				mut fields := []vparse.Field{}
				for fl in d.fields {
					fields << vparse.Field{
						name: fl.name
						typ: rv.type_name(fl.typ)
						public: fl.public
						mutable: fl.mutable
						embed: fl.embed
					}
				}
				out.gstructs << vparse.GStruct{
					name: q
					tparams: d.tparams
					fields: fields
				}
			}
			for d in f.p.methods {
				mut ptypes := []string{}
				for pt in d.ptypes {
					ptypes << rv.type_name(pt)
				}
				mut body := []vparse.Node{}
				for s in d.body {
					body << rv.ex(s)
				}
				out.methods << vparse.MethodDecl{
					owner: rv.type_name(d.owner)
					name: d.name
					recv: d.recv
					mutable: d.mutable
					pointer: d.pointer
					params: d.params
					ptypes: ptypes
					ret: rv.type_name(d.ret)
					default_idx: d.default_idx
					default_val: d.default_val
					variadic: d.variadic
					body: body
					generic: d.generic
					tparams: d.tparams
				}
			}
			for d in f.p.gmethods {
				mut ptypes := []string{}
				for pt in d.ptypes {
					ptypes << rv.type_name(pt)
				}
				mut body := []vparse.Node{}
				for s in d.body {
					body << rv.ex(s)
				}
				out.gmethods << vparse.MethodDecl{
					owner: rv.type_name(d.owner)
					name: d.name
					recv: d.recv
					mutable: d.mutable
					pointer: d.pointer
					params: d.params
					ptypes: ptypes
					ret: rv.type_name(d.ret)
					default_idx: d.default_idx
					default_val: d.default_val
					variadic: d.variadic
					body: body
					generic: d.generic
					tparams: d.tparams
				}
			}
			for inc in f.p.includes {
				out.includes = add(out.includes, inc)
			}
			if rv.bad {
				return Program{
					bad: true
					err: rv.err
				}
			}
		}
	}
	return out
}