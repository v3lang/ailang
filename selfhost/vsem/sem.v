// module vsem -- selfhost/vsem
//
// `vlib/compiler/sem.py` 的 V 重写切片 S1：只做“确定不会误判”的那一层检查——
// 声明层（重复结构体/字段/枚举/成员/常量、别名 `=` 与循环、枚举空/取值）
// 加上函数体的作用域、可变性、赋值类型、条件、返回与直接函数调用的实参检查。
//
// 判据与 F1/F2/F3 相同：消息文本与 Python 侧逐字一致（位置待 vparse 有 span 之后
// 再进差分）；覆盖不到、或需要更强推理才能下判断的构造一律返回 `unsupported`，
// 由驱动以退出码 4 显形，绝不猜。
//
// 两条口径（都是照着实测的参照行为写的，见 .scratch/probe_sem*.py）：
// 1. 声明层与枚举成员的诊断**不带** `sem: ` 前缀（参照实现在前端阶段就报出），
//    只有语义阶段的诊断才带；两类各走一个 `fail_*` 入口。
// 2. map 没有 `contains`，所以“键存在”另存 bool 表；块作用域用 `saved` 栈
//    保存被遮蔽的旧绑定，退出块时还原——子集没有切片语法，不能用截断。
module vsem

import os
import vlex
import strings
import vparse

fn scalar(t string) bool {
	if t == 'int' || t == 'i8' || t == 'i16' || t == 'i64' {
		return true
	}
	if t == 'u8' || t == 'u16' || t == 'u32' || t == 'u64' {
		return true
	}
	if t == 'f32' || t == 'f64' || t == 'bool' || t == 'string' || t == 'rune' || t == 'voidptr' {
		return true
	}
	if t == 'i32' || t == 'byte' {
		return true
	}
	return false
}

fn numeric(t string) bool {
	if t == 'int' || t == 'i64' || t == 'f64' || t == 'f32' || t == 'i8' || t == 'i16' || t == 'i32' || t == 'byte' {
		return true
	}
	if t == 'u8' || t == 'u16' || t == 'u32' || t == 'u64' {
		return true
	}
	return false
}

// 内建函数表（照抄 sem.py 的 builtins，含参数个数与返回类型；-1 表示不定长）。
// 判定顺序也是参照的顺序：内建先于用户函数。
fn builtin_arity(name string) int {
	if name == 'println' || name == 'print' || name == 'eprintln' {
		return -1
	}
	if name == 'str' || name == 'string' || name == 'error' || name == 'chr' || name == 'read_file' || name == 'sdump' || name == 'panic' || name == 'exit' || name == 'arg' {
		return 1
	}
	if name == 'argc' {
		return 0
	}
	if name == 'write_file' || name == 'append_file' {
		return 2
	}
	if name == 'byte' || name == 'rune' {
		// 参照实现的 builtins 表里没有 byte/rune，写成调用按“未知函数”处理。
		return -2
	}
	if scalar(name) {
		return 1
	}
	return -2
}

fn builtin_ret(name string) string {
	if name == 'println' || name == 'print' || name == 'eprintln' || name == 'exit' || name == 'panic' || name == 'write_file' || name == 'append_file' || name == 'sdump' {
		return 'void'
	}
	if name == 'str' || name == 'string' || name == 'chr' || name == 'read_file' || name == 'arg' {
		return 'string'
	}
	if name == 'argc' {
		return 'int'
	}
	if name == 'error' {
		return 'error'
	}
	return name
}

struct Saved {
mut:
	name      string
	prev_type string
	prev_has  bool
	prev_mut  bool
	prev_dep  int
}

pub struct Checker {
mut:
	// 声明表（签名用逗号分隔字符串编码；键是否存在另存 bool 表）。
	fn_params  map[string]string
	fn_np      map[string]int
	fn_ndef    map[string]int
	fn_types   map[string]string
	fn_ret     map[string]string
	fn_var     map[string]bool
	has_fn     map[string]bool
	fields     map[string]string
	has_field  map[string]bool
	sfield     map[string]string
	has_sfield map[string]bool
	enums      map[string]string
	has_enum   map[string]bool
	consts     map[string]string
	has_const  map[string]bool
	aliases    map[string]string
	has_alias  map[string]bool
	has_sum    map[string]bool
	has_gfn    map[string]bool
	nf         map[string]int
	mret       map[string]string
	has_method map[string]bool
	has_mthname map[string]bool
	has_iface  map[string]bool
	fmut       map[string]bool
	has_import bool
	// 字段修饰、方法签名、接口、和类型、泛型结构体（S2）
	fpub   map[string]bool
	fembed map[string]bool
	smod   map[string]string
	mmut   map[string]bool
	mptr   map[string]bool
	mparams map[string]string
	mndef  map[string]int
	mvar   map[string]bool
	ifsig  map[string]string
	sumv   map[string]string
	gtparam map[string]string
	gfield map[string]string
	gfn_tparams map[string]string
	gfn_params  map[string]string
	gfn_pnames  map[string]string
	gfn_ret     map[string]string
	gfn_ndef    map[string]int
	gfn_var     map[string]bool
	// 当前函数上下文
	cur_fn string
	cur_mod string
	mod_fn map[string]bool
	mpub map[string]bool
	in_const string
	in_defer bool
	body_depth int

	cur_tparams string
	unsafe_depth int
	blocks int
	// 作用域
	scope   map[string]string
	has_var map[string]bool
	mut_var map[string]bool
	depth_of map[string]int
	saved   []Saved
	saved_n int
	marks   []int
	marks_n int
	depth   int
	loops   int
	ret     string
	has_ret bool
	err     string
	unsup   string
	// pos 是最近访问的节点起点（字节偏移），err_pos 是报错瞬间的快照；-1 表示未知。
	pos     int
	err_pos int
	// 结构体名 -> 声明起点，供嵌入检查之类“按名字找声明”的诊断用。
	sdpos   map[string]int
}

// at_node 把一个节点的起点记为当前位置（pos < 0 时保持原值）。
fn (mut c Checker) at_node(n vparse.Node) {
	if n.pos >= 0 {
		c.pos = n.pos
	}
}

fn child(n vparse.Node, tag string) vparse.Node {
	for k in n.kids {
		if k.tag == tag {
			return k
		}
	}
	return vparse.n0('none')
}

fn kids_tagged(n vparse.Node, tag string) []vparse.Node {
	mut out := []vparse.Node{}
	for k in n.kids {
		if k.tag == tag {
			out << k
		}
	}
	return out
}

fn type_text(n vparse.Node) string {
	if n.tag == 'none' {
		return ''
	}
	return n.text
}

fn last_index_of(s string, needle string) int {
	mut i := s.len - 1
	for i >= 0 {
		if vparse.segfrom(s, i).starts_with(needle) {
			return i
		}
		i = i - 1
	}
	return -1
}

// ---- 类型写法的小工具（都按参照 sem.py 的口径） ----
// 已知类型：非空且不是 `any`。

// 未知类型：模块限定（`net.TcpConn`）或泛型实例（`Stack[T]`）。
fn imported_type(t string) bool {
	if t.starts_with('[') || t.starts_with('map[') || t.starts_with('?') || t.starts_with('!') {
		return false
	}
	if t.starts_with('(') || t.starts_with('fn') || t == '' || t == 'any' {
		return false
	}
	return t.contains('.') || t.contains('[')
}

// `type Nums = []int` 这类别名逐层展开；到不动点就返回。
fn (mut c Checker) unalias(t string) string {
	mut cur := t
	mut n := 0
	for n < 8 {
		if !c.has_alias[cur] {
			return cur
		}
		nxt := c.aliases[cur]
		if nxt == '' || nxt == cur {
			return cur
		}
		cur = nxt
		n = n + 1
	}
	return cur
}

// 与 Python 的 Checker.norm 对应：递归展开别名，函数类型与容器内部也展开，
// 这样 `fn(Handler)Handler` 与裸 `fn(fn(Ctx)Resp)fn(Ctx)Resp` 才能判等。
fn (mut c Checker) norm(t string) string {
	if t == '' {
		return t
	}
	first := vparse.segstr(t, 0, 1)
	if first == '?' || first == '!' {
		return first + c.norm(vparse.segfrom(t, 1))
	}
	if t.starts_with('[]') {
		return '[]' + c.norm(vparse.segfrom(t, 2))
	}
	n, inner, fixed := vparse.fixed_array_parts(t)
	if fixed {
		return '[' + str(n) + ']' + c.norm(inner)
	}
	k, v, mapped := vparse.split_map_type(t)
	if mapped {
		return 'map[' + c.norm(k) + ']' + c.norm(v)
	}
	fparams, fret, isfn := vparse.fn_type_parts(t)
	if isfn {
		mut out := []string{}
		for p in fparams {
			out << c.norm(p)
		}
		return vparse.fn_type_text(out, c.norm(fret))
	}
	return c.unalias(t)
}

fn known(t string) bool {
	return t != '' && t != 'any'
}
// `?T` / `!T` 拆成 (前缀, 基类型)；其它情况前缀为空。
fn opt_split(t string) (string, string) {
	if t.len > 0 && (vparse.segstr(t, 0, 1) == '?' || vparse.segstr(t, 0, 1) == '!') {
		return vparse.segstr(t, 0, 1), vparse.segfrom(t, 1)
	}
	return '', t
}

// 数组元素类型：`[]T` → T，`[N]T` → T，其它为空。
fn array_elem(t string) string {
	if t.len >= 2 && vparse.segstr(t, 0, 2) == '[]' {
		return vparse.segfrom(t, 2)
	}
	if t.len >= 3 && vparse.segstr(t, 0, 1) == '['{
		pos := strings.index_of(t, ']')
		if pos > 1 {
			return vparse.segfrom(t, pos + 1)
		}
	}
	return ''
}

// 定长数组长度：`[N]T` → N，其它 -1。
fn fixed_len(t string) int {
	if t.len < 3 || vparse.segstr(t, 0, 1) != '[' || vparse.segstr(t, 0, 2) == '[]' {
		return -1
	}
	pos := strings.index_of(t, ']')
	if pos <= 1 {
		return -1
	}
	mut n := 0
	for i := 1; i < pos; i++ {
		c := vparse.segstr(t, i, i + 1)
		d := vparse.digit_val(c)
		if d < 0 {
			return -1
		}
		n = n * 10 + d
	}
	return n
}

// `map[K]V` → (K, V)；非 map 返回两个空串。嵌套括号按深度配平。
fn map_parts(t string) (string, string) {
	if t.len < 5 || vparse.segstr(t, 0, 4) != 'map[' {
		return '', ''
	}
	mut depth := 1
	for i := 4; i < t.len; i++ {
		c := vparse.segstr(t, i, i + 1)
		if c == '[' {
			depth = depth + 1
		} else if c == ']' {
			depth = depth - 1
			if depth == 0 {
				return vparse.segstr(t, 4, i), vparse.segfrom(t, i + 1)
			}
		}
	}
	return '', ''
}

// `fn(int,string)bool` → (参数类型表, 返回类型)；不是函数类型返回空表。
fn fn_parts(text string) ([]string, string) {
	mut t := text
	if t.starts_with('fn (') {
		t = 'fn(' + vparse.segfrom(t, 4)
	}
	if !t.starts_with('fn(') {
		return []string{}, ''
	}
	mut depth := 0
	mut close := -1
	for i := 2; i < t.len; i++ {
		c := vparse.segstr(t, i, i + 1)
		if c == '(' {
			depth = depth + 1
		} else if c == ')' {
			depth = depth - 1
			if depth == 0 {
				close = i
				break
			}
		}
	}
	if close < 0 {
		return []string{}, ''
	}
	inner := vparse.segstr(t, 3, close)
	mut params := []string{}
	if inner.trim_space() != '' {
		for raw in strings.split(inner, ',') {
			params << raw.trim_space()
		}
	}
	return params, vparse.segfrom(t, close + 1).trim_space()
}

fn is_fn_type(t string) bool {
	return t.starts_with('fn(')
}

fn ends_with_at(t string, needle string) bool {
	return t.len >= needle.len && vparse.segfrom(t, t.len - needle.len) == needle
}


fn (mut c Checker) fail_fe(msg string) {
	if c.err == '' {
		c.err = msg
		c.err_pos = c.pos
	}
}

fn (mut c Checker) fail_sem(msg string) {
	if c.err == '' {
		c.err = sem_prefix + msg
		c.err_pos = c.pos
	}
}

fn (mut c Checker) unsupported(what string) {
	if c.unsup == '' {
		c.unsup = what
	}
}

fn (mut c Checker) push_scope() {
	if c.marks.len <= c.marks_n {
		c.marks << 0
	}
	c.marks[c.marks_n] = c.saved_n
	c.marks_n = c.marks_n + 1
	c.depth = c.depth + 1
}

fn (mut c Checker) pop_scope() {
	if c.marks_n == 0 {
		return
	}
	c.marks_n = c.marks_n - 1
	mark := c.marks[c.marks_n]
	mut i := c.saved_n - 1
	for i >= mark {
		s := c.saved[i]
		if s.prev_has {
			c.scope[s.name] = s.prev_type
			c.has_var[s.name] = true
			c.mut_var[s.name] = s.prev_mut
			c.depth_of[s.name] = s.prev_dep
		} else {
			c.has_var[s.name] = false
			c.mut_var[s.name] = false
		}
		i = i - 1
	}
	c.saved_n = mark
	c.depth = c.depth - 1
}

fn (mut c Checker) declare(name string, t string, is_mut bool) {
	mut s := Saved{name: name}
	s.prev_has = c.has_var[name]
	if s.prev_has {
		s.prev_type = c.scope[name]
		s.prev_mut = c.mut_var[name]
		s.prev_dep = c.depth_of[name]
	}
	if c.saved.len <= c.saved_n {
		c.saved << s
	} else {
		c.saved[c.saved_n] = s
	}
	c.saved_n = c.saved_n + 1
	c.scope[name] = t
	c.has_var[name] = true
	c.mut_var[name] = is_mut
	c.depth_of[name] = c.depth
}

fn (mut c Checker) lookup(name string) string {
	if c.has_var[name] {
		return c.scope[name]
	}
	if c.has_const[name] {
		return c.consts[name]
	}
	if c.has_alias[name] {
		return c.aliases[name]
	}
	if c.has_fn[name] {
		return 'fn'
	}
	return ''
}

fn (mut c Checker) known_var(name string) bool {
	if c.has_var[name] {
		return true
	}
	if c.has_const[name] {
		return true
	}
	return c.has_fn[name]
}

// 类型写法识别：基础类型、已声明的结构体/枚举/别名，以及容器、函数、可选、
// 联合、指针、模块限定等结构性写法（`[]int`、`map[string]int`、`fn()int`、
// `?int`、`Fn|int`、`&Pt`、`os.File`）。
fn (mut c Checker) type_ok(t string) bool {
	if t == '' {
		return false
	}
	if scalar(t) || c.has_sfield[t] || c.has_enum[t] || c.has_alias[t] {
		return true
	}
	if t.contains('[') || t.contains('(') || t.contains('?') || t.contains('.') {
		return true
	}
	if t.contains('|') || t.contains('&') || t.contains(' ') {
		return true
	}
	return false
}

fn mutflag(n vparse.Node) bool {
	if n.kids.len < 3 {
		return false
	}
	return n.kids[2].text == 'true'
}

struct PathRes {
	ok        bool
	ambiguous bool
	path      string
}

struct TypePair {
	a string
	b string
}

struct ParamSpec {
	types []string
	names []string
}

struct UnifyRes {
	ok    bool
	binds map[string]string
}

struct StrMethod {
	arity int
	ret   string
	wants []string
}

// 泛型结构体实例的字段类型：`Pair[int].b` → 把 `T` 换成 `int`。
fn (mut c Checker) instance_field(t string, fname string) string {
	pos := strings.index_of(t, '[')
	if pos <= 0 {
		return ''
	}
	base := vparse.segstr(t, 0, pos)
	if c.gfield[base] == '' {
		return ''
	}
	if !c.gfield[base].contains('|') {
		return ''
	}
	spec := c.gfield[base]
	bar := strings.index_of(spec, '|')
	names := strings.split(vparse.segstr(spec, 0, bar), ',')
	types := strings.split(vparse.segfrom(spec, bar + 1), ',')
	mut arg := vparse.segstr(t, pos + 1, t.len - 1)
	mut tparam := c.gtparam[base]
	mut found := ''
	for i := 0; i < names.len; i++ {
		if names[i] == fname && i < types.len {
			found = types[i]
		}
	}
	if found == '' {
		return ''
	}
	if tparam != '' {
		found = strings.replace(found, tparam, arg)
	}
	return found
}

// 字段类型：直接字段、泛型实例字段、嵌入字段的推进（只做一层，够本子集用）。
fn (mut c Checker) field_type_of(t string, fname string) string {
	key := t + '.' + fname
	if c.has_field[key] {
		return c.fields[key]
	}
	if t.contains('[') {
		ft := c.instance_field(t, fname)
		if ft != '' {
			return ft
		}
	}
	return ''
}

// 按路径找字段：返回 (found, ambiguous, path)。
fn (mut c Checker) find_field(parent string, fname string, seen string) PathRes {
	if c.field_type_of(parent, fname) != '' {
		return PathRes{ok: true, path: fname}
	}
	if seen.contains(',' + parent + ',') {
		return PathRes{}
	}
	mut names := []string{}
	if c.sfield[parent] != '' {
		names = strings.split(c.sfield[parent], ',')
	}
	mut matches := []string{}
	for f in names {
		key := parent + '.' + f
		if !c.fembed[key] {
			continue
		}
		sub := c.field_type_of(parent, f)
		if !c.has_sfield[sub] {
			continue
		}
		r := c.find_field(sub, fname, seen + parent + ',')
		if r.ok {
			matches << f + '.' + r.path
		}
	}
	if matches.len > 1 {
		return PathRes{ambiguous: true}
	}
	if matches.len == 1 {
		return PathRes{ok: true, path: matches[0]}
	}
	return PathRes{}
}

// 实现接口 = 每个接口方法都有精确的值接收者实现。
fn (mut c Checker) implements(stru string, iface string) bool {
	if c.ifsig[iface] == '' {
		return false
	}
	for spec in strings.split(c.ifsig[iface], ';') {
		parts := strings.split(spec, '|')
		if parts.len < 4 {
			continue
		}
		mname := parts[0]
		ret := parts[1]
		mut ptypes := []string{}
		if parts[2] != '' {
			ptypes = strings.split(parts[2], ',')
		}
		if parts[3] == '1' {
			return false
		}
		key := stru + '.' + mname
		if !c.has_method[key] {
			return false
		}
		if c.mmut[key] || c.mptr[key] {
			return false
		}
		if c.mret[key] != ret {
			return false
		}
		mut mine := []string{}
		spec2 := c.mparams[key]
		if spec2 != '' {
			mut head := spec2
			if head.contains('|') {
				head = vparse.segstr(head, 0, strings.index_of(head, '|'))
			}
			if head != '' {
				mine = strings.split(head, ';')
			}
		}
		if mine.len != ptypes.len {
			return false
		}
		for i := 0; i < ptypes.len; i++ {
			if mine[i] != ptypes[i] {
				return false
			}
		}
	}
	return true
}

// 嵌入字段里提升出来的方法：返回声明该方法的接收者类型，没有返回空。
fn (mut c Checker) embedded_method(rt string, mname string, depth int) string {
	if depth > 8 || c.sfield[rt] == '' {
		return ''
	}
	for f in strings.split(c.sfield[rt], ',') {
		if f == '' {
			continue
		}
		if !c.fembed[rt + '.' + f] {
			continue
		}
		ft := c.field_type_of(rt, f)
		if c.has_method[ft + '.' + mname] {
			return ft
		}
		sub := c.embedded_method(ft, mname, depth + 1)
		if sub != '' {
			return sub
		}
	}
	return ''
}

fn (mut c Checker) iface_has(iface string, mname string) bool {
	if c.ifsig[iface] == '' {
		return false
	}
	for spec in strings.split(c.ifsig[iface], ';') {
		parts := strings.split(spec, '|')
		if parts.len >= 4 && parts[0] == mname {
			return true
		}
	}
	return false
}

fn (mut c Checker) iface_method(iface string, mname string) []string {
	if c.ifsig[iface] == '' {
		return []string{}
	}
	for spec in strings.split(c.ifsig[iface], ';') {
		parts := strings.split(spec, '|')
		if parts.len >= 4 && parts[0] == mname {
			return parts
		}
	}
	return []string{}
}

// 类型兼容（expr_type 未知一律放行）。
fn (mut c Checker) compatible(expected string, actual string) bool {
	e := c.norm(expected)
	a := c.norm(actual)
	if !known(e) || !known(a) {
		return true
	}
	if imported_type(e) || imported_type(a) {
		return true
	}
	if a == 'none' {
		ep, _ := opt_split(e)
		return ep == '?'
	}
	if e == 'none' {
		return a == 'none'
	}
	ep, eb := opt_split(e)
	ap, ab := opt_split(a)
	if ep != '' {
		if a == 'error' {
			return true
		}
		if ap != '' {
			return ep == ap && c.compatible(eb, ab)
		}
		return c.compatible(eb, a)
	}
	if ap != '' {
		return false
	}
	if c.sumv[e] != '' {
		if a == e {
			return true
		}
		for v in strings.split(c.sumv[e], ',') {
			if v == a {
				return true
			}
		}
		return false
	}
	if c.sumv[a] != '' {
		return e == a
	}
	if e == 'string' && c.has_sfield[a] {
		return true
	}
	if c.has_iface[e] {
		if a == e {
			return true
		}
		if c.has_sfield[a] {
			return c.implements(a, e)
		}
		return false
	}
	if numeric(e) && numeric(a) {
		return true
	}
	if e.starts_with('[]') && a == '[]any' {
		return true
	}
	fl := fixed_len(e)
	if fl >= 0 {
		if fixed_len(a) != fl {
			return false
		}
		return c.compatible(array_elem(e), array_elem(a))
	}
	if e.starts_with('map[') && a == 'map[any]any' {
		return true
	}
	if a == 'fn' && is_fn_type(e) {
		return true
	}
	if a == 'fn()' && is_fn_type(e) {
		return true
	}
	return e == a
}


fn (mut c Checker) collect(tree vparse.Node) {
	// 有没有 import：决定“未知的小写名字”是模块名还是拼写错误。
	c.has_import = child(tree, 'imports').kids.len > 0
	// 和类型与泛型函数：两者都不是普通函数，按“未知签名”放行。
	for blk in kids_tagged(tree, 'sums') {
		for sd in blk.kids {
			if sd.tag == 'sum' {
				c.has_sum[sd.text] = true
				mut vs := []string{}
				for v in sd.kids {
					if v.tag == 'variant' {
						vs << v.text
					}
				}
				c.sumv[sd.text] = strings.join(vs, ',')
			}
		}
	}
	for blk in kids_tagged(tree, 'gfns') {
		for gd in blk.kids {
			if gd.tag == 'gfn' {
				c.has_gfn[gd.text] = true
				mut tps := []string{}
				for tp in gd.kids {
					if tp.tag == 'tparam' {
						tps << tp.text
					}
				}
				c.gfn_tparams[gd.text] = strings.join(tps, ',')
				c.gfn_ret[gd.text] = type_text(child(gd, 'ret'))
				mut pnames := []string{}
				mut ptypes := []string{}
				for p in child(gd, 'pairs').kids {
					if p.tag == 'pair' && p.kids.len >= 2 {
						pnames << p.kids[0].text
						ptypes << p.kids[1].text
					}
				}
				c.gfn_pnames[gd.text] = strings.join(pnames, ';')
				c.gfn_params[gd.text] = strings.join(ptypes, ';')
				c.gfn_ndef[gd.text] = child(gd, 'defaults').kids.len
				c.gfn_var[gd.text] = child(gd, 'variadic').text == '1'
			}
		}
	}
	// 常量
	for blk in kids_tagged(tree, 'consts') {
		for cd in blk.kids {
			if cd.tag != 'const' {
				continue
			}
			c.at_node(cd)
			name := cd.text
			if c.has_const[name] {
				c.fail_fe(fill1(msg_dup_const, 'name', name))
				return
			}
			mut t := ''
			if cd.kids.len > 0 && cd.kids[0].tag != 'none' {
				// 字面量先规范化；表达式初值（`a + b`）留 '' 交由调用方放行。
				t = lit_type(cd.kids[0].tag)
			}
			c.consts[name] = t
			c.has_const[name] = true
		}
	}
	// 枚举
	for blk in kids_tagged(tree, 'enums') {
		for ed in blk.kids {
			if ed.tag != 'enum' {
				continue
			}
			name := ed.text
			if c.has_enum[name] {
				c.fail_fe(fill1(msg_duplicate_enum, 'name', name))
				return
			}
			mut members := []string{}
			mut seen := map[string]bool{}
			for m in ed.kids {
				if m.tag != 'member' {
					continue
				}
				mn := m.text
				if seen[mn] {
					c.fail_fe(fill2(msg_duplicate_member, 'enum', name, 'name', mn))
					return
				}
				seen[mn] = true
				members << mn
				val := child(m, 'value')
				if val.kids.len > 0 && val.kids[0].tag != 'int' {
					c.fail_fe(fill2(msg_enum_value, 'enum', name, 'name', mn))
					return
				}
			}
			if members.len == 0 {
				c.fail_fe(fill1(msg_enum_empty, 'name', name))
				return
			}
			c.enums[name] = strings.join(members, ',')
			c.has_enum[name] = true
		}
	}
	// 结构体
	for blk in kids_tagged(tree, 'structs') {
		for sd in blk.kids {
			if sd.tag != 'struct' {
				continue
			}
			c.at_node(sd)
			name := sd.text
			if c.has_sfield[name] {
				c.fail_fe(fill1(msg_dup_struct, 'name', name))
				return
			}
			mut names := []string{}
			mut seen := map[string]bool{}
			for f in sd.kids {
				if f.tag != 'field' {
					continue
				}
				fname := f.text
				if seen[fname] {
					c.fail_fe(fill2(msg_duplicate_field, 'struct', name, 'name', fname))
					return
				}
				seen[fname] = true
				names << fname
				meta := child(f, 'meta').text
				c.fields[name + '.' + fname] = type_text(child(f, 'type'))
				c.fmut[name + '.' + fname] = strings.contains(meta, 'mut=1')
				c.fpub[name + '.' + fname] = strings.contains(meta, 'pub=1')
				c.fembed[name + '.' + fname] = strings.contains(meta, 'embed=1')
				c.has_field[name + '.' + fname] = true
			}
			c.sfield[name] = strings.join(names, ',')
			c.has_sfield[name] = true
			c.nf[name] = names.len
			c.smod[name] = '<main>'
			c.sdpos[name] = sd.pos
		}
	}
	// 方法：只记返回类型与方法名，用来判“已知方法”与接收者类型不对。
	// 泛型结构体：记类型参数与字段类型（字段里的 T 在实例化时替换）。
	for blk in kids_tagged(tree, 'gstructs') {
		for gd in blk.kids {
			if gd.tag != 'gstruct' {
				continue
			}
			mut tps := []string{}
			mut names := []string{}
			mut types := []string{}
			for k in gd.kids {
				if k.tag == 'tparam' {
						tps << k.text
					}
				if k.tag == 'field' {
					names << k.text
					types << type_text(child(k, 'type'))
				}
			}
				c.gtparam[gd.text] = strings.join(tps, ',')
			c.gfield[gd.text] = strings.join(names, ',') + '|' + strings.join(types, ',')
		}
	}
	// 接口：记每个方法的返回与参数类型，用来判“实现了没”“有没有这个方法”。
	for blk in kids_tagged(tree, 'ifaces') {
		for idf in blk.kids {
			if idf.tag == 'iface' {
				c.has_iface[idf.text] = true
				mut sigs := []string{}
				for m in idf.kids {
					if m.tag != 'method' {
						continue
					}
					mut ptypes := []string{}
					for p in m.kids {
						if p.tag == 'param' {
							ptypes << type_text(child(p, 'type'))
						}
					}
					mut mm := '0'
					for k2 in m.kids {
						if k2.tag == 'mut' {
							mm = k2.text
						}
					}
					sigs << m.text + '|' + type_text(child(m, 'ret')) + '|' + strings.join(ptypes, ',') + '|' + mm
				}
				c.ifsig[idf.text] = strings.join(sigs, ';')
			}
		}
	}
	// 方法：返回类型之外，还要可变/指针接收者与参数表（判 mut 接收者和实参类型）。
	for blk in kids_tagged(tree, 'methods') {
		for md in blk.kids {
			if md.tag != 'method' {
				continue
			}
			owner := child(md, 'owner').text
			key := owner + '.' + md.text
			c.mret[key] = type_text(child(md, 'ret'))
			c.has_method[key] = true
			c.has_mthname[md.text] = true
			c.mmut[key] = child(md, 'mut').text == '1'
			c.mptr[key] = child(md, 'ptr').text == '1'
			c.mvar[key] = child(md, 'variadic').text == '1'
			c.mndef[key] = child(md, 'defaults').kids.len
			mut ptypes := []string{}
			mut pnames := []string{}
			for p in child(md, 'pairs').kids {
				if p.tag == 'pair' && p.kids.len >= 2 {
					pnames << p.kids[0].text
					ptypes << p.kids[1].text
				}
			}
			c.mparams[key] = strings.join(ptypes, ';')
			if pnames.len > 0 {
				// 参数名另存一份，报错文案里用的是参数名。
				c.mparams[key] = strings.join(ptypes, ';') + '|' + strings.join(pnames, ';')
			}
		}
	}
	// 类型别名
	for blk in kids_tagged(tree, 'aliases') {
		for ad in blk.kids {
			if ad.tag != 'alias' {
				continue
			}
			c.at_node(ad)
			name := ad.text
			t := child(ad, 'type')
			if t.tag == 'none' || t.text == '' {
				c.fail_fe(fill1(msg_alias_needs_eq, 'name', name))
				return
			}
			c.aliases[name] = t.text
			c.has_alias[name] = true
		}
	}
	for name in c.aliases.keys() {
		mut seen := map[string]bool{}
		mut cur := name
		for i := 0; i < 64; i++ {
			if !c.has_alias[cur] {
				break
			}
			if seen[cur] {
				c.fail_fe(fill1(msg_alias_cycle, 'name', name))
				return
			}
			seen[cur] = true
			cur = c.aliases[cur]
		}
	}
	for name, target in c.aliases {
		if !c.type_ok(target) {
			c.fail_sem(fill2(msg_alias_unknown, 'name', target, 'alias', name))
			return
		}
	}
	// 函数签名
	for blk in kids_tagged(tree, 'fns') {
		for fd in blk.kids {
			if fd.tag != 'fn' {
				continue
			}
			c.at_node(fd)
			name := fd.text
			mut pnames := []string{}
			for p in fd.kids {
				if p.tag == 'param' {
					pnames << p.text
				}
			}
			mut ptypes := []string{}
			pt := child(fd, 'ptypes')
			for i := 0; i < pnames.len; i++ {
				mut t := ''
				for pk in pt.kids {
					if pk.tag == 'ptype' && pk.text == pnames[i] {
						t = type_text(child(pk, 'type'))
					}
				}
				ptypes << t
			}
			c.fn_params[name] = strings.join(pnames, ';')
			c.fn_np[name] = pnames.len
			c.fn_ndef[name] = child(fd, 'defaults').kids.len
			c.fn_types[name] = strings.join(ptypes, ';')
			c.fn_ret[name] = type_text(child(fd, 'ret'))
			c.fn_var[name] = child(fd, 'variadic').text == '1'
			if name == 'main' && c.fn_ret[name].starts_with('(') {
				c.fail_sem(msg_mret_main)
				return
			}
			defs := child(fd, 'defaults')
			if defs.kids.len > 0 {
				for di := 0; di < defs.kids.len; di++ {
					mut refs := []string{}
					mut decls := []string{}
					refs, decls = walk_names(defs.kids[di], refs, decls)
					for rf in refs {
						if in_list(pnames, rf) {
							pi := pnames.len - defs.kids.len + di
							c.fail_sem(fill2(msg_default_param, 'param', pnames[pi], 'other', rf))
							return
						}
					}
				}
			}
			c.has_fn[name] = true
		}
	}
	// 嵌入检查：嵌入字段必须是结构体，且不能成环（路径按参照写法展示）。
	for name in c.sfield.keys() {
		mut seen := []string{}
		c.check_embed(name, name, seen)
	}
	// 常量：不能引用变量、不能调用函数、不能互相成环。
	c.check_consts(tree)
}

fn (mut c Checker) check_embed(root string, parent string, stack []string) {
	for s in stack {
		if s == parent {
			mut path := []string{}
			for x in stack {
				path << x
			}
			path << parent
			spawn := c.sdpos[parent]
			if spawn >= 0 {
				c.pos = spawn
			}
			c.fail_sem(fill1(msg_sem_embed_cycle, 'path', strings.join(path, ' -> ')))
			return
		}
	}
	if c.sfield[parent] == '' {
		return
	}
	mut next := []string{}
	for x in stack {
		next << x
	}
	next << parent
	for f in strings.split(c.sfield[parent], ',') {
		key := parent + '.' + f
		if !c.fembed[key] {
			continue
		}
		ft := c.field_type_of(parent, f)
		if !c.has_sfield[ft] {
			pp := c.sdpos[parent]
			if pp >= 0 {
				c.pos = pp
			}
			c.fail_sem(fill2(msg_sem_embed_type, 'struct', parent, 'field', f))
			return
		}
		c.check_embed(root, ft, next)
		if c.err != '' {
			return
		}
	}
}

fn (mut c Checker) const_vars(n vparse.Node, out []string) []string {
	mut acc := out
	if n.tag == 'var' && n.kids.len > 0 {
		name := n.kids[0].text
		if !c.has_const[name] {
			acc << name
		}
	}
	for k in n.kids {
		acc = c.const_vars(k, acc)
	}
	return acc
}

fn (mut c Checker) const_refs(n vparse.Node, out []string) []string {
	mut acc := out
	if n.tag == 'var' && n.kids.len > 0 {
		name := n.kids[0].text
		if c.has_const[name] {
			acc << name
		}
	}
	for k in n.kids {
		acc = c.const_refs(k, acc)
	}
	return acc
}

fn in_list(list []string, x string) bool {
	for item in list {
		if item == x {
			return true
		}
	}
	return false
}

fn (mut c Checker) deps_resolved(name string, deps map[string]string, pending []string) bool {
	ds := deps[name]
	if ds == '' {
		return true
	}
	for d in strings.split(ds, ',') {
		if in_list(pending, d) {
			return false
		}
	}
	return true
}

fn (mut c Checker) check_consts(tree vparse.Node) {
	for blk in kids_tagged(tree, 'consts') {
		for cd in blk.kids {
			if cd.tag != 'const' {
				continue
			}
			c.at_node(cd)
			name := cd.text
			if cd.kids.len < 1 {
				continue
			}
			expr := cd.kids[0]
			vars := c.const_vars(expr, []string{})
			if vars.len > 0 {
				c.fail_sem(fill2(msg_const_var, 'name', name, 'var', vars[0]))
				return
			}
			// 常量里出现已知用户函数调用：参照实现直接拒绝。
			c.const_calls(expr, name)
			if c.err != '' {
				return
			}
		}
	}
	// 成环检测：反复剥掉无依赖的常量，剥不动就是环。
	mut pending := []string{}
	for name in c.consts.keys() {
		pending << name
	}
	mut deps := map[string]string{}
	for blk in kids_tagged(tree, 'consts') {
		for cd in blk.kids {
			if cd.tag != 'const' || cd.kids.len < 1 {
				continue
			}
			mut ds := []string{}
			for r in c.const_refs(cd.kids[0], []string{}) {
				mut dup := false
				for d in ds {
					if d == r {
						dup = true
					}
				}
				if !dup {
					ds << r
				}
			}
			deps[cd.text] = strings.join(ds, ',')
		}
	}
	mut guard := 0
	for pending.len > 0 && guard < 128 {
		guard = guard + 1
		mut ready := []string{}
		mut rest := []string{}
		for name in pending {
			if c.deps_resolved(name, deps, pending) {
				ready << name
			} else {
				rest << name
			}
		}
		if ready.len == 0 {
			mut chain := []string{}
			for name in pending {
				chain << name
			}
			chain.sort()
			// 位置取文件里最后一条常量声明（Python 侧报的是“最后访问到的那条”）。
			for b2 in kids_tagged(tree, 'consts') {
				for c2 in b2.kids {
					if c2.tag == 'const' && c2.pos > c.pos {
						c.pos = c2.pos
					}
				}
			}
			c.fail_sem(fill1(msg_const_cycle, 'chain', strings.join(chain, ' -> ')))
			return
		}
		pending = rest
	}
}

fn (mut c Checker) const_calls(n vparse.Node, cname string) {
	if c.err != '' {
		return
	}
	if n.tag == 'call' && n.kids.len > 0 {
		fname := n.kids[0].text
		if c.has_fn[fname] {
			c.fail_sem(fill2(msg_const_call, 'name', cname, 'fn', fname))
			return
		}
	}
	if n.tag == 'methodcall' {
		if n.kids.len >= 2 {
			c.fail_sem(fill2(msg_const_call, 'name', cname, 'fn', n.kids[1].text))
			return
		}
	}
	for k in n.kids {
		c.const_calls(k, cname)
		if c.err != '' {
			return
		}
	}
}

fn fn_type_text(params []string, ret string) string {
	return 'fn(' + strings.join(params, ',') + ')' + ret
}

// 闭包体里引用到的名字与被声明的名字（不进入嵌套闭包）。
fn walk_names(n vparse.Node, refs []string, decls []string) ([]string, []string) {
	mut r := refs
	mut d := decls
	if n.tag == 'lambda' {
		return r, d
	}
	if n.tag == 'vardecl' || n.tag == 'mvardecl' {
		if n.kids.len > 0 {
			if n.kids[0].tag == 'lit' {
				d << n.kids[0].text
			}
			if n.kids[0].tag == 'list' {
				for k in n.kids[0].kids {
					d << k.text
				}
			}
		}
	}
	if n.tag == 'forin' && n.kids.len > 0 {
		for k in n.kids[0].kids {
			d << k.text
		}
	}
	if n.tag == 'var' && n.kids.len > 0 {
		r << n.kids[0].text
		return r, d
	}
	for k in n.kids {
		r, d = walk_names(k, r, d)
	}
	return r, d
}

fn (mut c Checker) free_names(body vparse.Node, params []string) []string {
	refs, decls := walk_names(body, []string{}, []string{})
	mut out := []string{}
	for name in refs {
		if in_list(params, name) || in_list(decls, name) || in_list(out, name) {
			continue
		}
		if c.lookup(name) != '' || c.has_var[name] {
			out << name
		}
	}
	return out
}

// `x is T` / `x as T`：返回 (和类型, 成员类型)，不合法时置错误并返回空串。
fn (mut c Checker) sum_cast(operand vparse.Node, target string) TypePair {
	st := c.expr_type(operand)
	variant := target
	if st == '' || imported_type(st) {
		return TypePair{a: st, b: variant}
	}
	if c.sumv[st] == '' {
		c.fail_sem(fill1(msg_sum_not_sum, 'type', st))
		return TypePair{}
	}
	mut found := false
	for v in strings.split(c.sumv[st], ',') {
		if v == variant {
			found = true
		}
	}
	if !found {
		c.fail_sem(fill2(msg_sum_not_variant, 'type', st, 'variant', variant))
		return TypePair{a: st}
	}
	return TypePair{a: st, b: variant}
}

fn (mut c Checker) pattern_text(n vparse.Node) string {
	if n.tag == 'enumval' && n.kids.len >= 2 {
		return n.kids[0].text + '.' + n.kids[1].text
	}
	if n.tag == 'field' && n.kids.len >= 2 {
		return c.pattern_text(n.kids[0]) + '.' + n.kids[1].text
	}
	if n.tag == 'range' && n.kids.len >= 2 {
		return c.pattern_text(n.kids[0]) + '...' + c.pattern_text(n.kids[1])
	}
	if n.tag == 'type' {
		return n.text
	}
	if n.tag == 'str' && n.kids.len > 0 {
		return '\'' + n.kids[0].text + '\''
	}
	if n.tag == 'bool' {
		return n.text
	}
	if n.tag == 'int' && n.kids.len > 0 {
		return n.kids[0].text
	}
	if n.tag == 'float' {
		return n.kids[0].text + '.' + n.kids[1].text
	}
	if n.tag == 'var' && n.kids.len > 0 {
		return n.kids[0].text
	}
	return n.text
}

fn (mut c Checker) pattern_literal(n vparse.Node) bool {
	if n.tag == 'int' || n.tag == 'float' || n.tag == 'str' || n.tag == 'bool' || n.tag == 'enumval' {
		return true
	}
	if n.tag == 'un' && n.kids.len >= 2 && n.kids[0].text == '-' {
		return c.pattern_literal(n.kids[1])
	}
	return false
}

// match pattern 与主体的类型检查（枚举、sum、整数/浮点/字符串/布尔字面量）。
fn (mut c Checker) check_pattern(p vparse.Node, stype string) {
	if !known(stype) || imported_type(stype) {
		return
	}
	if c.sumv[stype] != '' {
		mut variant := ''
		if p.tag == 'var' && p.kids.len > 0 {
			variant = p.kids[0].text
		}
		if p.tag == 'field' && p.kids.len >= 2 {
			variant = c.pattern_text(p)
		}
		if variant == '' {
			c.fail_sem(fill2(msg_match_sum_pattern, 'type', stype, 'pattern', c.pattern_text(p)))
			return
		}
		mut found := false
		for v in strings.split(c.sumv[stype], ',') {
			if v == variant {
				found = true
			}
		}
		if !found {
			c.fail_sem(fill2(msg_match_sum_pattern, 'type', stype, 'pattern', variant))
		}
		return
	}
	if p.tag == 'enumval' && p.kids.len >= 2 {
		en := p.kids[0].text
		if !c.has_enum[en] {
			c.fail_sem(fill1(msg_sem_unknown_enum, 'name', en))
			return
		}
		if known(stype) && stype != en {
			c.fail_sem(fill2(msg_match_pattern, 'pattern', c.pattern_text(p), 'type', stype))
		}
		return
	}
	if !known(stype) {
		return
	}
	if p.tag == 'range' {
		if !numeric(stype) {
			c.fail_sem(fill2(msg_match_pattern, 'pattern', c.pattern_text(p), 'type', stype))
		}
		return
	}
	pt := c.expr_type(p)
	if c.has_enum[stype] {
		c.fail_sem(fill2(msg_match_pattern, 'pattern', c.pattern_text(p), 'type', stype))
		return
	}
	if stype == 'string' && pt != 'string' {
		c.fail_sem(fill2(msg_match_pattern, 'pattern', c.pattern_text(p), 'type', stype))
		return
	}
	if stype == 'bool' && pt != 'bool' {
		c.fail_sem(fill2(msg_match_pattern, 'pattern', c.pattern_text(p), 'type', stype))
		return
	}
	if numeric(stype) && !numeric(pt) {
		c.fail_sem(fill2(msg_match_pattern, 'pattern', c.pattern_text(p), 'type', stype))
		return
	}
	if !numeric(stype) && stype != 'string' && stype != 'bool' {
		c.fail_sem(fill2(msg_match_pattern, 'pattern', c.pattern_text(p), 'type', stype))
		return
	}
	if !c.pattern_literal(p) {
		c.fail_sem(fill2(msg_match_pattern, 'pattern', c.pattern_text(p), 'type', stype))
	}
}

fn has_call_node(n vparse.Node) bool {
	if n.tag == 'call' || n.tag == 'methodcall' {
		return true
	}
	for k in n.kids {
		if has_call_node(k) {
			return true
		}
	}
	return false
}

// 表达式 match：分支体必须恰好一条表达式，各分支类型兼容，无 else 时报错。
fn (mut c Checker) check_match_expr(subject vparse.Node, branches vparse.Node) string {
	if has_call_node(subject) {
		c.fail_sem(msg_match_expr_subject)
		return ''
	}
	stype := c.expr_type(subject)
	mut branches_list := branches.kids
	if branches_list.len == 0 {
		c.fail_sem(msg_match_empty)
		return ''
	}
	mut seen := map[string]bool{}
	mut result := ''
	mut has_else := false
	mut br_i := 0
	for br in branches_list {
		if br.tag != 'branch' {
			br_i = br_i + 1
			continue
		}
		patterns := br.kids[0]
		body := br.kids[1]
		if patterns.tag == 'nil' {
			if br_i != branches_list.len - 1 {
				c.fail_sem(msg_match_else_pos)
				return ''
			}
			has_else = true
		} else {
			if has_else {
				c.fail_sem(msg_match_else_pos)
				return ''
			}
			for p in patterns.kids {
				pt := c.pattern_text(p)
				if pt != '' && seen[pt] {
					c.fail_sem(fill1(msg_match_dup, 'pattern', pt))
					return ''
				}
				seen[pt] = true
				c.check_pattern(p, stype)
				if c.err != '' {
					return ''
				}
			}
		}
		c.push_scope()
		if body.kids.len != 1 || body.kids[0].tag != 'expr' {
			c.fail_sem(msg_match_expr_body)
			c.pop_scope()
			return ''
		}
		bt := c.expr_type(body.kids[0].kids[0])
		c.pop_scope()
		if c.err != '' {
			return ''
		}
		if result == '' {
			result = bt
		} else if !c.compatible(result, bt) {
			c.fail_sem(fill2(msg_match_branch_type, 'actual', bt, 'expected', result))
			return ''
		}
		br_i = br_i + 1
	}
	if !has_else && c.sumv[stype] == '' && c.has_enum[stype] == false && stype != '' && !imported_type(stype) {
		c.fail_sem(fill1(msg_match_else, 'type', stype))
		return ''
	}
	if !has_else && c.check_exhaustive(stype, seen) {
		return ''
	}
	return result
}

// match 语句：分支体按语句块检查；只做 pattern 与 else 位置检查。
fn (mut c Checker) check_match_stmt(subject vparse.Node, branches vparse.Node) {
	stype := c.expr_type(subject)
	if branches.kids.len == 0 {
		c.fail_sem(msg_match_empty)
		return
	}
	mut seen := map[string]bool{}
	mut has_else := false
	mut br_i := 0
	for br in branches.kids {
		if br.tag != 'branch' {
			br_i = br_i + 1
			continue
		}
		patterns := br.kids[0]
		body := br.kids[1]
		if patterns.tag == 'nil' {
			if br_i != branches.kids.len - 1 {
				c.fail_sem(msg_match_else_pos)
				return
			}
			has_else = true
		} else {
			for p in patterns.kids {
				pt := c.pattern_text(p)
				if pt != '' && seen[pt] {
					c.fail_sem(fill1(msg_match_dup, 'pattern', pt))
					return
				}
				seen[pt] = true
				c.check_pattern(p, stype)
				if c.err != '' {
					return
				}
			}
		}
		c.push_scope()
		if body.tag == 'list' {
			for st in body.kids {
				c.stmt(st)
			}
		}
		c.pop_scope()
		if c.err != '' {
			return
		}
		br_i = br_i + 1
	}
	if !has_else && c.check_exhaustive(stype, seen) {
		return
	}
}

// 枚举/和类型 match 的穷尽检查：有缺失返回 true（已置错）。
fn (mut c Checker) check_exhaustive(stype string, seen map[string]bool) bool {
	if c.has_enum[stype] {
		for m in strings.split(c.enums[stype], ',') {
			if !seen[stype + '.' + m] && !seen[m] {
				c.fail_sem(fill2(msg_match_enum_missing, 'enum', stype, 'member', m))
				return true
			}
		}
		return false
	}
	if c.sumv[stype] != '' {
		for v in strings.split(c.sumv[stype], ',') {
			if !seen[v] {
				c.fail_sem(fill2(msg_match_sum_missing, 'type', stype, 'variant', v))
				return true
			}
		}
	}
	return false
}

// lit_type 把字面量的 AST 标签规范成类型名；不是字面量就返回 ''。
// 常量初值的类型登记也走这里：直接拿标签会把 `const p = 'x'` 记成 `str`，
// 之后 `p.len` 就会被当成“对 str 取长度”而误拒。
fn lit_type(tag string) string {
	if tag == 'int' {
		return 'int'
	}
	if tag == 'float' {
		return 'f64'
	}
	if tag == 'str' || tag == 'istr' {
		return 'string'
	}
	if tag == 'bool' {
		return 'bool'
	}
	if tag == 'char' {
		return 'rune'
	}
	if tag == 'none' {
		return 'none'
	}
	return ''
}

// 表达式类型。返回 '' 表示“推断不出来”，调用方必须放行。
fn (mut c Checker) expr_type(n vparse.Node) string {
	lty := lit_type(n.tag)
	if lty != '' {
		return lty
	}
	if n.tag == 'unsafe' && n.kids.len > 0 && n.kids[0].tag == 'list' {
		lk := n.kids[0]
		if lk.kids.len == 1 && lk.kids[0].tag == 'expr' && lk.kids[0].kids.len > 0 {
			c.unsafe_depth = c.unsafe_depth + 1
			rt := c.expr_type(lk.kids[0].kids[0])
			c.unsafe_depth = c.unsafe_depth - 1
			return rt
		}
	}
	if n.tag == 'len' || n.tag == 'sizeof' {
		if n.kids.len > 0 {
			t := c.unalias(c.expr_type(n.kids[0]))
			if known(t) && !imported_type(t) {
				k, _v := map_parts(t)
				if t != 'string' && t != 'array' && array_elem(t) == '' && k == '' {
					c.fail_sem(fill1(msg_sem_len_type, 'type', t))
				}
			}
		}
		return 'int'
	}
	if n.tag == 'un' {
		if n.kids.len < 2 {
			return ''
		}
		op := n.kids[0].text
		t := c.expr_type(n.kids[1])
		if op == '!' {
			if known(t) && t != 'bool' {
				c.fail_sem(fill1(msg_sem_not_bool, 'type', t))
			}
			return 'bool'
		}
		if known(t) && !numeric(t) {
			c.fail_sem(fill1(msg_sem_unary_numeric, 'type', t))
		}
		if t == '' {
			return 'int'
		}
		return t
	}
	if n.tag == 'is' || n.tag == 'as' {
		if n.kids.len < 2 {
			return ''
		}
		stp := c.sum_cast(n.kids[0], n.kids[1].text)
		variant := stp.b
		if n.tag == 'is' {
			return 'bool'
		}
		return variant
	}
	if n.tag == 'var' {
		if n.kids.len == 0 {
			return ''
		}
		name := n.kids[0].text
		if c.has_var[name] {
			return c.scope[name]
		}
		if c.has_const[name] {
			return c.consts[name]
		}
		if c.has_gfn[name] {
			c.fail_sem(fill1(msg_sem_fn_needs_targs, 'name', name))
			return ''
		}
		if c.has_fn[name] {
			ret := c.fn_ret[name]
			if ret.contains(',') {
				c.fail_sem(fill1(msg_mret_value, 'name', name))
				return ''
			}
			if c.fn_ndef[name] > 0 || c.fn_var[name] {
				c.fail_sem(fill1(msg_default_value, 'name', name))
				return ''
			}
			mut ps := []string{}
			if c.fn_types[name] != '' {
				ps = strings.split(c.fn_types[name], ';')
			}
			return fn_type_text(ps, ret)
		}
		if c.has_alias[name] {
			return name
		}
		if c.has_import && name.len > 0 && strings.index_of('abcdefghijklmnopqrstuvwxyz', vparse.segstr(name, 0, 1)) >= 0 {
			return ''
		}
		c.fail_sem(fill1(msg_unknown_var, 'name', name))
		return ''
	}
	if n.tag == 'enumval' {
		if n.kids.len < 2 {
			return ''
		}
		en := n.kids[0].text
		mn := n.kids[1].text
		if !c.has_enum[en] {
			c.fail_sem(fill1(msg_sem_unknown_enum, 'name', en))
			return ''
		}
		mut found := false
		for m in strings.split(c.enums[en], ',') {
			if m == mn {
				found = true
			}
		}
		if !found {
			c.fail_fe(fill2(msg_enum_member, 'enum', en, 'name', mn))
			return ''
		}
		return en
	}
	if n.tag == 'array' {
		if n.kids.len == 0 {
			return '[]any'
		}
		mut items := []string{}
		for k in n.kids[0].kids {
			items << c.expr_type(k)
		}
		if items.len == 0 {
			return '[]any'
		}
		first := items[0]
		mut same := true
		for i := 1; i < items.len; i++ {
			if !c.compatible(first, items[i]) {
				same = false
			}
		}
		if !same || first == '' {
			return '[]any'
		}
		return '[]' + first
	}
	if n.tag == 'typedarray' {
		if n.kids.len < 2 {
			return ''
		}
		ptype := n.kids[0].text
		elem := array_elem(ptype)
		for item in n.kids[1].kids {
			at := c.expr_type(item)
			if !c.compatible(elem, at) {
				c.fail_sem(fill2(msg_sem_typed_array_elem, 'expected', elem, 'actual', at))
				return ptype
			}
		}
		return ptype
	}
	if n.tag == 'fixedarray' {
		if n.kids.len < 3 {
			return ''
		}
		length := n.kids[0].text
		elem := n.kids[1].text
		items := n.kids[2].kids
		mut nlen := 0
		for i := 0; i < length.len; i++ {
			d := vparse.digit_val(vparse.segstr(length, i, i + 1))
			if d < 0 {
				return ''
			}
			nlen = nlen * 10 + d
		}
		if items.len > 0 && items.len != nlen {
			c.fail_sem(fill3(msg_sem_fixed_len, 'length', length, 'elem', elem, 'actual', str(items.len)))
			return '[' + length + ']' + elem
		}
		for item in items {
			at := c.expr_type(item)
			if !c.compatible(elem, at) {
				c.fail_sem(fill2(msg_sem_typed_array_elem, 'expected', elem, 'actual', at))
				return '[' + length + ']' + elem
			}
		}
		return '[' + length + ']' + elem
	}
	if n.tag == 'map' {
		if n.kids.len == 0 || n.kids[0].kids.len == 0 {
			return 'map[any]any'
		}
		mut kt := ''
		mut vt := ''
		mut first := true
		for pair in n.kids[0].kids {
			if pair.kids.len < 2 {
				continue
			}
			key := c.expr_type(pair.kids[0])
			val := c.expr_type(pair.kids[1])
			if first {
				kt = key
				vt = val
				first = false
			} else {
				if !c.compatible(kt, key) {
					kt = 'any'
				}
				if !c.compatible(vt, val) {
					vt = 'any'
				}
			}
		}
		if kt == '' {
			kt = 'any'
		}
		if vt == '' {
			vt = 'any'
		}
		return 'map[' + kt + ']' + vt
	}
	if n.tag == 'maptyped' {
		if n.kids.len < 2 {
			return ''
		}
		ptype := n.kids[0].text
		ktype, vtype := map_parts(ptype)
		for pair in n.kids[1].kids {
			if pair.kids.len < 2 {
				continue
			}
			at := c.expr_type(pair.kids[0])
			if !c.compatible(ktype, at) {
				c.fail_sem(fill2(msg_sem_map_key, 'expected', ktype, 'actual', at))
				return ptype
			}
			av := c.expr_type(pair.kids[1])
			if !c.compatible(vtype, av) {
				c.fail_sem(fill2(msg_sem_map_value_assign, 'actual', av, 'expected', vtype))
				return ptype
			}
		}
		return ptype
	}
	if n.tag == 'structlit' {
		if n.kids.len < 1 {
			return ''
		}
		sid := n.kids[0].text
		mut gbase := sid
		mut binds := map[string]string{}
		if sid.contains('[') && sid.ends_with(']') {
			gbase = generic_base(sid)
			if c.gfield[gbase] != '' {
				targs := generic_args(sid)
				tps := strings.split(c.gtparam[gbase], ',')
				for i, tp in tps {
					if i < targs.len {
						binds[tp.trim_space()] = targs[i].trim_space()
					}
				}
			}
		}
		if !c.has_sfield[sid] && c.gfield[sid] == '' && c.gfield[gbase] == '' {
			return ''
		}
		mut seen := []string{}
		if n.kids.len > 1 {
			for pair in n.kids[1].kids {
				fname := pair.tag
				if in_list(seen, fname) {
					c.fail_sem(fill2(msg_sem_dup_field_init, 'struct', sid, 'field', fname))
					return sid
				}
				seen << fname
				mut ftype := c.field_type_of(sid, fname)
				if ftype == '' && gbase != sid {
					ftype = c.field_type_of(gbase, fname)
					if ftype != '' {
						ftype = subst_type(ftype, binds)
					}
				}
				if pair.kids.len > 0 {
					vt := c.expr_type(pair.kids[0])
					if ftype != '' && !c.compatible(ftype, vt) {
						if gbase != sid {
							c.fail_sem(fill4(msg_sem_field_type, 'struct', sid, 'field', fname, 'expected', ftype, 'actual', vt))
						}
						c.fail_sem(fill4(msg_sem_field_assign, 'actual', vt, 'parent', sid, 'field', fname, 'expected', ftype))
					}
				}
			}
		}
		return sid
	}
	if n.tag == 'positionalstructlit' {
		if n.kids.len < 2 {
			return ''
		}
		sid := n.kids[0].text
		if !c.has_sfield[sid] {
			return ''
		}
		items := n.kids[1].kids
		mut names := []string{}
		if c.sfield[sid] != '' {
			names = strings.split(c.sfield[sid], ',')
		}
		if items.len != names.len {
			c.fail_sem(fill3(msg_sem_struct_arity, 'struct', sid, 'expected', str(names.len), 'actual', str(items.len)))
			return sid
		}
		for i := 0; i < items.len; i++ {
			if i >= names.len {
				break
			}
			ftype := c.field_type_of(sid, names[i])
			vt := c.expr_type(items[i])
			if ftype != '' && !c.compatible(ftype, vt) {
				c.fail_sem(fill4(msg_sem_field_assign, 'actual', vt, 'parent', sid, 'field', names[i], 'expected', ftype))
				return sid
			}
		}
		return sid
	}
	if n.tag == 'zeroiface' {
		if n.kids.len == 0 {
			return ''
		}
		name := n.kids[0].text
		return name
	}
	if n.tag == 'fnzero' || n.tag == 'fntype' {
		return 'fn()'
	}
	if n.tag == 'lambda' {
		return c.lambda_type(n)
	}
	if n.tag == 'bin' {
		return c.bin_type(n)
	}
	if n.tag == 'index' {
		return c.index_type(n)
	}
	if n.tag == 'field' {
		return c.field_read(n)
	}
	if n.tag == 'methodcall' {
		return c.method_type(n)
	}
	if n.tag == 'push' {
		return c.push_type(n)
	}
	if n.tag == 'call' {
		if n.kids.len < 1 {
			return ''
		}
		if n.kids[0].tag != 'lit' {
			return c.call_value_type(n.kids[0], n.kids[1])
		}
		return c.call_type(n.kids[0].text, n.kids[1])
	}
	if n.tag == 'gcall' {
		if n.kids.len < 3 {
			return ''
		}
		mut targs := []string{}
		for k in n.kids[1].kids {
			targs << k.text
		}
		return c.call_generic(n.kids[0].text, targs, n.kids[2])
	}
	if n.tag == 'propagate' {
		actual_kind := n.kids[1].text
		inner := c.expr_type(n.kids[0])
		prefix, base := opt_split(inner)
		if prefix == '' {
			c.fail_sem(fill2(msg_opt_not_optional, 'kind', actual_kind, 'type', inner))
			return ''
		}
		if c.ret == '' {
			c.fail_sem(fill1(msg_opt_propagate, 'kind', actual_kind))
			return ''
		}
		current, _cb := opt_split(c.ret)
		if current != prefix {
			mut expect := current
			if expect == '' {
				expect = 'plain'
			}
			c.fail_sem(fill2(msg_opt_kind, 'actual', prefix, 'expected', expect))
			return ''
		}
		return base
	}
	if n.tag == 'orblock' {
		if n.kids.len < 2 {
			return ''
		}
		inner := c.expr_type(n.kids[0])
		prefix, base := opt_split(inner)
		if prefix == '' {
			c.fail_sem(fill2(msg_opt_not_optional, 'kind', 'or', 'type', inner))
			return ''
		}
		fallback := c.expr_type(n.kids[1])
		if base.len > 0 && base.len <= 2 && base == base.to_upper() {
			return base
		}
		if !c.compatible(base, fallback) {
			c.fail_sem(fill2(msg_opt_or_type, 'expected', base, 'actual', fallback))
			return ''
		}
		return base
	}
	if n.tag == 'match' {
		if n.kids.len < 2 {
			return ''
		}
		return c.check_match_expr(n.kids[0], n.kids[1])
	}
	if n.tag == 'lit' || n.tag == 'none' || n.tag == 'nil' || n.tag == 'voidzero' {
		return ''
	}
	// 其它表达式：只递归子节点（unknown variable 之类的诊断仍会命中），不判类型。
	for k in n.kids {
		if k.tag != 'list' {
			c.expr_type(k)
		}
	}
	return ''
}

fn (mut c Checker) lambda_type(n vparse.Node) string {
	if n.kids.len < 4 {
		return ''
	}
	params := n.kids[0].kids
	ptype_pairs := n.kids[1].kids
	rettype := n.kids[2].text
	body := n.kids[3]
	mut pnames := []string{}
	for p in params {
		pnames << p.text
	}
	mut ptypes := []string{}
	for pair in ptype_pairs {
		mut pt := ''
		if pair.kids.len > 0 {
			pt = pair.kids[0].text
		}
		if pt == '' {
			c.fail_sem(fill1(msg_sem_lambda_param, 'name', pair.tag))
			return ''
		}
		ptypes << pt
	}
	explicit := n.kids[5]
	has_explicit := explicit.tag != 'nil'
	mut caps := []string{}
	c.push_scope()
	if has_explicit {
		for k in explicit.kids {
			cname := k.text
			if in_list(caps, cname) {
				continue
			}
			if !c.has_var[cname] && !c.has_const[cname] {
				c.fail_sem(fill1(msg_sem_capture_unknown, 'name', cname))
				c.pop_scope()
				return ''
			}
			caps << cname
		}
	} else {
		caps = c.free_names(body, pnames)
	}
	for cname in caps {
		c.declare(cname, c.lookup(cname), false)
	}
	for i := 0; i < pnames.len; i++ {
		mut pt := ''
		if i < ptypes.len {
			pt = ptypes[i]
		}
		c.declare(pnames[i], pt, false)
	}
	if has_explicit {
		free := c.free_names(body, pnames)
		for fname in free {
			if !in_list(explicit_names(explicit), fname) {
				c.fail_sem(fill1(msg_sem_capture_missing, 'name', fname))
				c.pop_scope()
				return ''
			}
		}
	}
	previous := c.ret
	c.ret = rettype
	for st in body.kids {
		c.stmt(st)
	}
	if c.err == '' && rettype != '' && rettype != 'void' && !c.list_terminates(body) {
		c.fail_sem(fill1(msg_missing_return_body, 'type', rettype))
	}
	c.ret = previous
	c.pop_scope()
	return fn_type_text(ptypes, rettype)
}

fn explicit_names(n vparse.Node) []string {
	mut out := []string{}
	for k in n.kids {
		out << k.text
	}
	return out
}

fn (mut c Checker) bin_type(n vparse.Node) string {
	if n.kids.len < 3 {
		return ''
	}
	op := n.kids[0].text
	left := c.unalias(c.expr_type(n.kids[1]))
	right := c.unalias(c.expr_type(n.kids[2]))
	if imported_type(left) || imported_type(right) {
		if op == '==' || op == '!=' || op == '<' || op == '<=' || op == '>' || op == '>=' || op == '&&' || op == '||' {
			return 'bool'
		}
		return ''
	}
	if left == 'none' || right == 'none' {
		if op != '==' && op != '!=' {
			c.fail_sem(msg_opt_none_cmp)
			return ''
		}
		mut other := left
		if left == 'none' {
			other = right
		}
		prefix, _b := opt_split(other)
		if prefix != '?' {
			c.fail_sem(msg_opt_none_cmp)
		}
		return 'bool'
	}
	if c.has_sum[left] || c.has_sum[right] {
		if op == '==' || op == '!=' || op == '<' || op == '<=' || op == '>' || op == '>=' {
			return 'bool'
		}
		return ''
	}
	if c.has_enum[left] || c.has_enum[right] {
		if left == '' || right == '' {
			return 'bool'
		}
		if left != right {
			mut en := left
			if left == '' {
				en = right
			}
			c.fail_sem(fill2(msg_sem_enum_op, 'op', op, 'enum', en))
			return ''
		}
		if op == '==' || op == '!=' || op == '<' || op == '<=' || op == '>' || op == '>=' {
			return 'bool'
		}
		c.fail_sem(fill2(msg_sem_enum_op, 'op', op, 'enum', left))
		return ''
	}
	if (c.has_sfield[left] || c.has_sfield[right]) && (op == '==' || op == '!=' || op == '<' || op == '<=' || op == '>' || op == '>=') {
		mut st := left
		if !c.has_sfield[left] {
			st = right
		}
		c.fail_sem(fill2(msg_sem_struct_cmp, 'op', op, 'type', st))
		return ''
	}
	if op == '&&' || op == '||' {
		if known(left) && left != 'bool' {
			c.fail_sem(fill2(msg_sem_bool_operands, 'op', op, 'type', left))
			return 'bool'
		}
		if known(right) && right != 'bool' {
			c.fail_sem(fill2(msg_sem_bool_operands, 'op', op, 'type', right))
			return 'bool'
		}
		return 'bool'
	}
	if op == '==' || op == '!=' || op == '<' || op == '<=' || op == '>' || op == '>=' {
		return 'bool'
	}
	if op == '<<' && array_elem(left) != '' {
		if fixed_len(left) >= 0 {
			c.fail_sem(fill1(msg_sem_fixed_append, 'type', left))
			return ''
		}
		root := c.root_name(n.kids[1])
		mut ok := false
		if root != '' && c.has_var[root] && c.mut_var[root] {
			ok = true
		}
		if !ok {
			c.fail_sem(msg_sem_array_append_mut)
			return ''
		}
		if !c.compatible(array_elem(left), right) {
			c.fail_sem(msg_sem_array_append_elem)
		}
		return ''
	}
	if op == '<<' || op == '>>' {
		if known(left) && known(right) {
			if !numeric(left) || !numeric(right) || left == 'f32' || left == 'f64' || right == 'f32' || right == 'f64' {
				c.fail_sem(fill2(msg_sem_shift_type, 'left', left, 'right', right))
			}
		}
		return 'int'
	}
	if op == '+' && (left == 'string' || right == 'string') {
		return 'string'
	}
	if known(left) && known(right) {
		if !numeric(left) || !numeric(right) {
			c.fail_sem(fill2(msg_sem_numeric, 'left', left, 'right', right))
			return ''
		}
		if left == 'f64' || right == 'f64' {
			return 'f64'
		}
		if left == 'f32' || right == 'f32' {
			return 'f32'
		}
		return 'int'
	}
	return ''
}

fn (mut c Checker) root_name(n vparse.Node) string {
	if n.tag == 'var' && n.kids.len > 0 {
		return n.kids[0].text
	}
	if (n.tag == 'field' || n.tag == 'index') && n.kids.len > 0 {
		return c.root_name(n.kids[0])
	}
	return ''
}

fn (mut c Checker) index_type(n vparse.Node) string {
	if n.kids.len < 2 {
		return ''
	}
	base := c.expr_type(n.kids[0])
	key := c.expr_type(n.kids[1])
	if array_elem(base) != '' {
		if known(key) && !numeric(key) {
			c.fail_sem(msg_sem_array_index)
			return ''
		}
		return array_elem(base)
	}
	ktype, vtype := map_parts(base)
	if ktype != '' {
		if !c.compatible(ktype, key) {
			c.fail_sem(fill2(msg_sem_map_key, 'expected', ktype, 'actual', key))
			return ''
		}
		return vtype
	}
	if base == 'string' {
		return 'string'
	}
	return ''
}

fn (mut c Checker) field_read(n vparse.Node) string {
	if n.kids.len < 2 {
		return ''
	}
	parent := c.expr_type(n.kids[0])
	fname := n.kids[1].text
	if !known(parent) {
		return ''
	}
	path := c.find_field(parent, fname, ',')
	if path.ambiguous {
		c.fail_sem(fill2(msg_sem_ambiguous_field, 'struct', parent, 'field', fname))
		return ''
	}
	if path.ok {
		mut cur := parent
		for seg in strings.split(path.path, '.') {
			cur = c.field_type_of(cur, seg)
		}
		segs := strings.split(path.path, '.')
		mut owner := parent
		for i := 0; i < segs.len - 1; i++ {
			owner = c.field_type_of(owner, segs[i])
		}
		mut leaf := fname
		if segs.len > 0 {
			leaf = segs[segs.len - 1]
		}
		pm := module_of(owner)
		if pm != '' && pm != c.cur_mod && !c.fpub[owner + '.' + leaf] {
			c.fail_sem(fill3(msg_sem_private_field, 'field', leaf, 'struct', owner, 'module', pm))
		}
		return cur
	}
	// 方法值：`c.bump`
	key := parent + '.' + fname
	if c.has_method[key] {
		sig := c.method_params(key)
		ftype := fn_type_text(sig.types, c.mret[key])
		if c.mmut[key] {
			c.fail_sem(fill1(msg_sem_method_value_mut, 'name', fname))
			return ftype
		}
		if c.mptr[key] {
			root := c.root_name(n.kids[0])
			mut ok := false
			if root != '' && c.has_var[root] && c.mut_var[root] {
				ok = true
			}
			if !ok {
				c.fail_sem(fill1(msg_sem_method_value_ptr, 'name', fname))
			}
		}
		return ftype
	}
	return ''
}

fn (mut c Checker) push_type(n vparse.Node) string {
	if n.kids.len < 2 {
		return ''
	}
	base := c.expr_type(n.kids[0])
	value := c.expr_type(n.kids[1])
	if c.has_sfield[base] && c.has_method[base + '.push'] {
		return c.mret[base + '.push']
	}
	if fixed_len(base) >= 0 {
		c.fail_sem(fill1(msg_sem_fixed_append, 'type', base))
		return ''
	}
	if array_elem(base) == '' {
		if known(base) && !imported_type(base) {
			c.fail_sem(fill1(msg_sem_push_type, 'type', base))
		}
		return ''
	}
	if !c.compatible(array_elem(base), value) {
		c.fail_sem(msg_sem_array_append_elem)
	}
	return ''
}

fn (mut c Checker) method_params(key string) ParamSpec {
	spec := c.mparams[key]
	if spec == '' {
		return ParamSpec{}
	}
	bar := strings.index_of(spec, '|')
	if bar < 0 {
		return ParamSpec{types: strings.split(spec, ';')}
	}
	types := strings.split(vparse.segstr(spec, 0, bar), ';')
	names := strings.split(vparse.segfrom(spec, bar + 1), ';')
	return ParamSpec{types: types, names: names}
}

// 方法调用的 arity/实参检查（含默认值与变参）。
fn (mut c Checker) check_method_args(rt string, name string, args []vparse.Node) {
	key := rt + '.' + name
	mp := c.method_params(key)
	types := mp.types
	names := mp.names
	ndef := c.mndef[key]
	is_var := c.mvar[key]
	mut fixed := types.len
	if is_var {
		fixed = fixed - 1
	}
	required := fixed - ndef
	if args.len < required {
		if required == fixed && !is_var {
			c.fail_sem(fill4(msg_method_arity, 'struct', rt, 'name', name, 'arity', str(required), 'actual', str(args.len)))
		} else {
			c.fail_sem(fill4(msg_method_arity_min, 'struct', rt, 'name', name, 'arity', str(required), 'actual', str(args.len)))
		}
		return
	}
	if !is_var && args.len > types.len {
		c.fail_sem(fill4(msg_method_arity, 'struct', rt, 'name', name, 'arity', str(types.len), 'actual', str(args.len)))
		return
	}
	mut i := 0
	for a in args {
		at := c.expr_type(a)
		mut want := ''
		if is_var && i >= fixed {
			want = array_elem(types[types.len - 1])
			if want == '' {
				want = types[types.len - 1]
			}
		} else if i < types.len {
			want = types[i]
		}
		if want != '' && !c.compatible(want, at) {
			mut pname := name
			if i < names.len {
				pname = names[i]
			}
			c.fail_sem(fill5(msg_sem_method_arg, 'struct', rt, 'name', name, 'param', pname, 'expected', want, 'actual', at))
		}
		i = i + 1
	}
}

fn (mut c Checker) require_mut_receiver_kind(receiver vparse.Node, msg string) {
	root := c.root_name(receiver)
	mut ok := false
	if root != '' && c.has_var[root] && c.mut_var[root] {
		ok = true
	}
	if !ok {
		c.fail_sem(msg)
	}
}

fn (mut c Checker) require_mut_receiver(receiver vparse.Node, rt string, name string) {
	root := c.root_name(receiver)
	mut ok := false
	if root != '' && c.has_var[root] && c.mut_var[root] {
		ok = true
	}
	if !ok {
		c.fail_sem(fill2(msg_sem_mut_receiver, 'struct', rt, 'name', name))
	}
}

fn (mut c Checker) method_type(n vparse.Node) string {
	if n.kids.len < 2 {
		return ''
	}
	recv := n.kids[0]
	mname := n.kids[1].text
	mut args := []vparse.Node{}
	if n.kids.len >= 3 {
		for a in n.kids[2].kids {
			args << a
		}
	}
	// 自动构造器 `Struct.new(...)`
	if recv.tag == 'var' && recv.kids.len > 0 && (c.has_sfield[recv.kids[0].text] || c.gfield[recv.kids[0].text] != '') {
		sname := recv.kids[0].text
		if mname == 'new' {
			if c.has_method[sname + '.new'] {
				c.check_method_args(sname, 'new', args)
				return c.mret[sname + '.new']
			}
			if args.len != 0 {
				c.fail_sem(fill4(msg_method_arity, 'struct', sname, 'name', 'new', 'arity', '0', 'actual', str(args.len)))
			}
			return sname
		}
	}
	rt := c.unalias(c.expr_type(recv))
	if !known(rt) || (imported_type(rt) && !c.has_sfield[rt] && !c.has_method[rt + '.' + mname]) {
		for a in args {
			c.expr_type(a)
		}
		return ''
	}
	om := module_of(rt)
	if om != '' && om != c.cur_mod && c.has_method[rt + '.' + mname] && !c.mpub[rt + '.' + mname] {
		c.fail_sem(fill3(msg_sem_private_method, 'name', mname, 'struct', rt, 'module', om))
		return ''
	}
	// 接口方法
	if c.has_iface[rt] {
		spec := c.iface_method(rt, mname)
		if spec.len < 4 {
			c.fail_sem(fill2(msg_sem_interface_method, 'interface', rt, 'name', mname))
			return ''
		}
		mut want := []string{}
		if spec[2] != '' {
			want = strings.split(spec[2], ',')
		}
		if args.len != want.len {
			c.fail_sem(fill4(msg_method_arity, 'struct', rt, 'name', mname, 'arity', str(want.len), 'actual', str(args.len)))
			return spec[1]
		}
		for i := 0; i < args.len; i++ {
			at := c.expr_type(args[i])
			if !c.compatible(want[i], at) {
				c.fail_sem(fill5(msg_sem_method_arg, 'struct', rt, 'name', mname, 'param', str(i + 1), 'expected', want[i], 'actual', at))
			}
		}
		return spec[1]
	}
	// 枚举：只有 str
	if c.has_enum[rt] {
		if mname != 'str' {
			c.fail_sem(fill2(msg_sem_enum_method, 'enum', rt, 'name', mname))
			return ''
		}
		if args.len != 0 {
			c.fail_sem(fill4(msg_method_arity, 'struct', rt, 'name', mname, 'arity', '0', 'actual', str(args.len)))
		}
		return 'string'
	}
	// 字符串方法
	if rt == 'string' {
		sm := c.string_method(mname)
		arity := sm.arity
		ret := sm.ret
		want := sm.wants
		if arity < 0 {
			c.fail_sem(fill1(msg_sem_string_method, 'name', mname))
			return ''
		}
		if args.len != arity {
			c.fail_sem(fill3(msg_sem_string_arity, 'name', mname, 'arity', str(arity), 'actual', str(args.len)))
			return ret
		}
		for i := 0; i < args.len; i++ {
			at := c.expr_type(args[i])
			if i < want.len && !c.compatible(want[i], at) {
				c.fail_sem(fill3(msg_sem_string_arg, 'name', mname, 'expected', want[i], 'actual', at))
				return ret
			}
		}
		return ret
	}
	// 数组方法
	elem := array_elem(rt)
	if elem != '' {
		if mname == 'sort' || mname == 'sorted' {
			if args.len != 0 {
				c.fail_sem(fill4(msg_method_arity, 'struct', rt, 'name', mname, 'arity', '0', 'actual', str(args.len)))
				return ''
			}
			if !known(elem) || (!numeric(elem) && elem != 'string' && elem != 'bool') {
				c.fail_sem(fill1(msg_sem_sort_type, 'type', elem))
				return ''
			}
			if mname == 'sort' {
				c.require_mut_receiver_kind(recv, msg_sem_sort_mut)
				return ''
			}
			return '[]' + elem
		}
		c.fail_sem(fill1(msg_sem_array_method, 'name', mname))
		return ''
	}
	// map 方法
	ktype, vtype := map_parts(rt)
	if ktype != '' {
		if mname == 'delete' {
			if args.len != 1 {
				c.fail_sem(fill3(msg_sem_map_arity, 'name', mname, 'arity', '1', 'actual', str(args.len)))
				return ''
			}
			c.require_mut_receiver_kind(recv, msg_sem_map_delete_mut)
			return ''
		}
		if mname == 'keys' || mname == 'values' {
			if args.len != 0 {
				c.fail_sem(fill3(msg_sem_map_arity, 'name', mname, 'arity', '0', 'actual', str(args.len)))
				return ''
			}
			if mname == 'keys' {
				return '[]' + ktype
			}
			return '[]' + vtype
		}
		c.fail_sem(fill1(msg_sem_map_method, 'name', mname))
		return ''
	}
	if !c.has_sfield[rt] {
		c.fail_sem(fill2(msg_bad_receiver, 'name', mname, 'type', rt))
		return ''
	}
	// 结构体方法（含嵌入提升）
	boost := c.embedded_method(rt, mname, 0)
	mut key := rt + '.' + mname
	if boost != '' {
		key = boost + '.' + mname
	}
	if c.has_method[key] {
		if c.mmut[key] || c.mptr[key] {
			c.require_mut_receiver(recv, rt, mname)
		}
		c.check_method_args(boost_or(rt, boost), mname, args)
		return c.mret[key]
	}
	// 自动方法 str/new/del
	if mname == 'str' || mname == 'new' || mname == 'del' {
		if mname == 'del' {
			c.require_mut_receiver(recv, rt, mname)
		}
		if args.len != 0 {
			c.fail_sem(fill4(msg_method_arity, 'struct', rt, 'name', mname, 'arity', '0', 'actual', str(args.len)))
			return ''
		}
		if mname == 'str' {
			return 'string'
		}
		if mname == 'new' {
			return rt
		}
		return ''
	}
	// 结构体字段是函数类型：`h.f(x)`
	fpath := c.find_field(rt, mname, ',')
	if fpath.ok {
		ftype := c.unalias(c.field_type_of(rt, mname))
		params, fret := fn_parts(ftype)
		if is_fn_type(ftype) {
			if args.len != params.len {
				c.fail_sem(fill3(msg_arity, 'name', mname, 'arity', str(params.len), 'actual', str(args.len)))
				return fret
			}
			for i := 0; i < args.len; i++ {
				at := c.expr_type(args[i])
				if !c.compatible(params[i], at) {
					c.fail_sem(fill5(msg_sem_method_arg, 'struct', rt, 'name', mname, 'param', str(i + 1), 'expected', params[i], 'actual', at))
				}
			}
			return fret
		}
	}
	c.fail_sem(fill2(msg_sem_struct_no_method, 'struct', rt, 'name', mname))
	return ''
}

fn (mut c Checker) string_method(name string) StrMethod {
	if name == 'contains' {
		return StrMethod{arity: 1, ret: 'bool', wants: ['string']}
	}
	if name == 'starts_with' || name == 'ends_with' {
		return StrMethod{arity: 1, ret: 'bool', wants: ['string']}
	}
	if name == 'to_upper' || name == 'to_lower' || name == 'trim_space' {
		return StrMethod{ret: 'string'}
	}
	if name == 'replace' {
		return StrMethod{arity: 2, ret: 'string', wants: ['string', 'string']}
	}
	if name == 'repeat' {
		return StrMethod{arity: 1, ret: 'string', wants: ['int']}
	}
	if name == 'split' {
		return StrMethod{arity: 1, ret: '[]string', wants: ['string']}
	}
	if name == 'substr' {
		return StrMethod{arity: 2, ret: 'string', wants: ['int', 'int']}
	}
	if name == 'index' {
		return StrMethod{arity: 1, ret: 'int', wants: ['string']}
	}
	return StrMethod{arity: -1}
}

fn (mut c Checker) call_value_type(callee vparse.Node, args vparse.Node) string {
	ctype := c.unalias(c.expr_type(callee))
	params, ret := fn_parts(ctype)
	if !is_fn_type(ctype) {
		if !known(ctype) || ctype == 'any' || imported_type(ctype) {
			for a in args.kids {
				c.expr_type(a)
			}
			return ''
		}
		c.fail_sem(fill1(msg_sem_not_callable, 'type', ctype))
		return ''
	}
	mut nodes := args.kids
	if nodes.len != params.len {
		c.fail_sem(fill3(msg_arity, 'name', '<value>', 'arity', str(params.len), 'actual', str(nodes.len)))
		return ret
	}
	for i := 0; i < nodes.len; i++ {
		at := c.expr_type(nodes[i])
		if !c.compatible(params[i], at) {
			c.fail_sem(fill4(msg_sem_fn_arg, 'index', str(i + 1), 'name', '<value>', 'expected', params[i], 'actual', at))
		}
	}
	return ret
}

fn (mut c Checker) call_type(name string, arglist vparse.Node) string {
	mut args := []vparse.Node{}
	if arglist.tag == 'list' {
		for a in arglist.kids {
			args << a
		}
	}
	// 模块限定名（`m.f()`）交给模块解析；空名字是函数值。
	if name.contains('.') {
	}
	if name == '' || (name.contains('.') && !c.mod_fn[name]) {
		for a in args {
			c.expr_type(a)
		}
		return ''
	}
	if name == 'voidptr' {
		if args.len != 1 {
			c.fail_sem(fill3(msg_arity, 'name', name, 'arity', '1', 'actual', str(args.len)))
			return 'voidptr'
		}
		actual := c.expr_type(args[0])
		if c.unsafe_depth == 0 {
			c.fail_sem(fill1(msg_unsafe_ptr, 'name', name))
		}
		if known(actual) && actual != 'voidptr' && !numeric(actual) {
			c.fail_sem(fill2(msg_unsafe_operand, 'name', name, 'type', actual))
		}
		return 'voidptr'
	}
	arity := builtin_arity(name)
	if arity != -2 {
		if arity >= 0 && args.len != arity {
			c.fail_sem(fill3(msg_arity, 'name', name, 'arity', str(arity), 'actual', str(args.len)))
		}
		mut i := 0
		for a in args {
			at := c.expr_type(a)
			if name == 'error' && !c.compatible('string', at) {
				c.fail_sem(fill3(msg_arg_type, 'name', 'error', 'expected', 'string', 'actual', at))
			}
			if at == 'voidptr' && numeric(name) && c.unsafe_depth == 0 {
				c.fail_sem(fill1(msg_unsafe_ptr, 'name', name))
			}
			i = i + 1
		}
		return builtin_ret(name)
	}
	if name == 'voidptr' {
		if args.len != 1 {
			c.fail_sem(fill3(msg_arity, 'name', name, 'arity', '1', 'actual', str(args.len)))
			return 'voidptr'
		}
		actual := c.expr_type(args[0])
		if c.unsafe_depth == 0 {
			c.fail_sem(fill1(msg_unsafe_ptr, 'name', name))
		}
		if known(actual) && actual != 'voidptr' && !numeric(actual) {
			c.fail_sem(fill2(msg_unsafe_operand, 'name', name, 'type', actual))
		}
		return 'voidptr'
	}
	// sum 类型构造器
	if c.sumv[name] != '' {
		if args.len != 1 {
			c.fail_sem(fill1(msg_sum_arity, 'type', name))
			return name
		}
		actual := c.expr_type(args[0])
		mut found := false
		for v in strings.split(c.sumv[name], ',') {
			if v == actual {
				found = true
			}
		}
		if !found {
			c.fail_sem(fill2(msg_sum_ctor, 'type', name, 'variant', actual))
		}
		return name
	}
	// 作用域里的函数值 / 方法值
	if c.has_var[name] {
		st := c.unalias(c.scope[name])
		if st == 'any' {
			for a in args {
				c.expr_type(a)
			}
			return ''
		}
		if is_fn_type(st) {
			params, ret := fn_parts(st)
			if args.len != params.len {
				c.fail_sem(fill3(msg_arity, 'name', name, 'arity', str(params.len), 'actual', str(args.len)))
				return ret
			}
			for i := 0; i < args.len; i++ {
				at := c.expr_type(args[i])
				if !c.compatible(params[i], at) {
					c.fail_sem(fill4(msg_sem_fn_arg, 'index', str(i + 1), 'name', name, 'expected', params[i], 'actual', at))
				}
			}
			return ret
		}
		if st == '' {
			for a in args {
				c.expr_type(a)
			}
			return ''
		}
		// 存在但不是可调用类型
		c.fail_sem(fill1(msg_sem_not_callable, 'type', st))
		return ''
	}
	if c.has_gfn[name] {
		return c.call_generic(name, []string{}, arglist)
	}
	if !c.has_fn[name] && !c.mod_fn[name] {
		if c.has_sfield[name] || c.has_enum[name] || c.has_sum[name] {
			for a in args {
				c.expr_type(a)
			}
			if c.has_sfield[name] {
				return name
			}
			return ''
		}
		if c.has_import {
			for a in args {
				c.expr_type(a)
			}
			return ''
		}
		c.fail_sem(fill1(msg_unknown_fn, 'name', name))
		return ''
	}
	ret := c.fn_ret[name]
	mut pnames := []string{}
	if c.fn_np[name] > 0 {
		pnames = strings.split(c.fn_params[name], ';')
	}
	mut ptypes := []string{}
	if c.fn_types[name] != '' {
		ptypes = strings.split(c.fn_types[name], ';')
	}
	// 展开实参 `xs...`
	mut spread := false
	for a in args {
		if a.tag == 'spread' {
			spread = true
		}
	}
	if spread && !c.fn_var[name] {
		c.fail_sem(msg_spread_nonvariadic)
		return ret
	}
	mut fixed := pnames.len
	if c.fn_var[name] {
		fixed = fixed - 1
	}
	required := fixed - c.fn_ndef[name]
	mut actual_len := args.len
	if spread {
		actual_len = args.len
	}
	if !spread {
		if actual_len < required {
			if required == fixed && !c.fn_var[name] {
				c.fail_sem(fill3(msg_arity, 'name', name, 'arity', str(required), 'actual', str(actual_len)))
			} else {
				c.fail_sem(fill3(msg_arity_min, 'name', name, 'arity', str(required), 'actual', str(actual_len)))
			}
			return ret
		}
		if !c.fn_var[name] && actual_len > pnames.len {
			c.fail_sem(fill3(msg_arity, 'name', name, 'arity', str(pnames.len), 'actual', str(actual_len)))
			return ret
		}
	}
	mut i := 0
	for a in args {
		if a.tag == 'spread' {
			inner := a.kids[0]
			at := c.expr_type(inner)
			if !at.starts_with('[') {
				c.fail_sem(fill1(msg_spread_not_array, 'actual', at))
				return ret
			}
			continue
		}
		at := c.expr_type(a)
		mut want := ''
		if c.fn_var[name] && i >= fixed {
			want = array_elem(ptypes[ptypes.len - 1])
			if want == '' {
				want = ptypes[ptypes.len - 1]
			}
		} else if i < ptypes.len {
			want = ptypes[i]
		}
		if want != '' && !c.compatible(want, at) {
			mut pname := name
			if i < pnames.len {
				pname = pnames[i]
			}
			c.fail_sem(fill3(msg_arg_type, 'name', pname, 'expected', want, 'actual', at))
			return ret
		}
		i = i + 1
	}
	return ret
}

fn (mut c Checker) call_generic(name string, targs []string, arglist vparse.Node) string {
	if name.contains('.') && !c.has_gfn[name] {
		if arglist.tag == 'list' {
			for a in arglist.kids {
				c.expr_type(a)
			}
		}
		return ''
	}
	if c.gfn_params[name] == '' && c.has_gfn[name] == false {
		c.fail_sem(fill1(msg_generic_not_fn, 'name', name))
		return ''
	}
	if c.has_gfn[name] == false {
		c.fail_sem(fill1(msg_generic_not_fn, 'name', name))
		return ''
	}
	mut args := []vparse.Node{}
	if arglist.tag == 'list' {
		for a in arglist.kids {
			args << a
		}
	}
	mut tparams := []string{}
	if c.gfn_tparams[name] != '' {
		tparams = strings.split(c.gfn_tparams[name], ',')
	}
	mut ptypes := []string{}
	if c.gfn_params[name] != '' {
		ptypes = strings.split(c.gfn_params[name], ';')
	}
	mut pnames := []string{}
	if c.gfn_pnames[name] != '' {
		pnames = strings.split(c.gfn_pnames[name], ';')
	}
	if args.len != ptypes.len {
		c.fail_sem(fill3(msg_arity, 'name', name, 'arity', str(ptypes.len), 'actual', str(args.len)))
		return ''
	}
	mut binds := map[string]string{}
	if targs.len > 0 {
		if targs.len != tparams.len {
			c.fail_sem(fill3(msg_generic_arity, 'name', name, 'arity', str(tparams.len), 'actual', str(targs.len)))
			return ''
		}
		for i := 0; i < tparams.len; i++ {
			binds[tparams[i]] = targs[i]
		}
	}
	mut ats := []string{}
	for i := 0; i < args.len; i++ {
		at := c.expr_type(args[i])
		ats << at
		pattern := ptypes[i]
		if targs.len > 0 {
			want := subst_type(pattern, binds)
			if !c.compatible(want, at) {
				mut pname := name
				if i < pnames.len {
					pname = pnames[i]
				}
				c.fail_sem(fill3(msg_arg_type, 'name', pname, 'expected', want, 'actual', at))
				return ''
			}
			continue
		}
		ur := c.unify(pattern, at, tparams, binds)
		binds = ur.binds
		if !ur.ok {
			mut pname := name
			if i < pnames.len {
				pname = pnames[i]
			}
			c.fail_sem(fill3(msg_arg_type, 'name', pname, 'expected', subst_type(pattern, binds), 'actual', at))
			return ''
		}
	}
	for tp in tparams {
		if binds[tp] == '' {
			c.fail_sem(fill2(msg_generic_infer, 'name', tp, 'fn', name))
			return ''
		}
	}
	for i := 0; i < args.len; i++ {
		if targs.len > 0 {
			continue
		}
		want := subst_type(ptypes[i], binds)
		if want != '' && !c.compatible(want, ats[i]) {
			mut pname := name
			if i < pnames.len {
				pname = pnames[i]
			}
			c.fail_sem(fill3(msg_arg_type, 'name', pname, 'expected', want, 'actual', ats[i]))
			return ''
		}
	}
	ret := subst_type(c.gfn_ret[name], binds)
	return ret
}

fn (mut c Checker) unify(pattern string, actual string, tparams []string, binds map[string]string) UnifyRes {
	mut out := binds
	if !known(actual) {
		return UnifyRes{ok: true, binds: out}
	}
	if in_list(tparams, pattern) {
		if out[pattern] != '' {
			return UnifyRes{ok: c.compatible(out[pattern], actual), binds: out}
		}
		out[pattern] = actual
		return UnifyRes{ok: true, binds: out}
	}
	// `[]T` / `?T` / `!T` 这类一层容器
	if pattern.len > 2 && vparse.segstr(pattern, 0, 2) == '[]' {
		inner := vparse.segfrom(pattern, 2)
		if in_list(tparams, inner) && array_elem(actual) != '' {
			out[inner] = array_elem(actual)
			return UnifyRes{ok: true, binds: out}
		}
	}
	if pattern.contains('map[') && actual.contains('map[') {
		pk, pv := map_parts(pattern)
		ak, av := map_parts(actual)
		if !c.compatible(pk, ak) {
			return UnifyRes{ok: false, binds: out}
		}
		return c.unify(pv, av, tparams, out)
	}
	p1, b1 := opt_split(pattern)
	if p1 != '' && in_list(tparams, b1) {
		pa, ba := opt_split(actual)
		if pa == p1 {
			out[b1] = ba
		}
		return UnifyRes{ok: true, binds: out}
	}
	return UnifyRes{ok: c.compatible(pattern, actual), binds: out}
}
fn generic_base(name string) string {
	lb := strings.index_of(name, '[')
	if lb < 0 {
		return name
	}
	return vparse.segstr(name, 0, lb).trim_space()
}

fn generic_args(name string) []string {
	lb := strings.index_of(name, '[')
	if lb < 0 {
		return []string{}
	}
	mut inner := vparse.segstr(name, lb + 1, name.len)
	if inner.ends_with(']') {
		inner = vparse.segstr(inner, 0, inner.len - 1)
	}
	mut out := []string{}
	for part in strings.split(inner, ',') {
		out << part.trim_space()
	}
	return out
}

fn subst_type(pattern string, binds map[string]string) string {
	if binds[pattern] != '' {
		return binds[pattern]
	}
	if pattern.starts_with('map[') {
		k, v := map_parts(pattern)
		if k != '' {
			return 'map[' + subst_type(k, binds) + ']' + subst_type(v, binds)
		}
	}
	if pattern.len > 2 && vparse.segstr(pattern, 0, 2) == '[]' {
		inner := vparse.segfrom(pattern, 2)
		if binds[inner] != '' {
			return '[]' + binds[inner]
		}
	}
	return pattern
}

fn (mut c Checker) stmts(body vparse.Node) {
	if body.kids.len == 0 {
		return
	}
	if body.tag == 'list' {
		c.stmt_list(body)
		return
	}
	c.stmt_list(body.kids[0])
}

fn (mut c Checker) stmt_list(list vparse.Node) {
	c.push_scope()
	for st in list.kids {
		c.stmt(st)
	}
	c.pop_scope()
}

// 函数体顶层与参数同属一个作用域，所以不能再包一层（否则遮挡检查失效）。
fn (mut c Checker) stmt_list_flat(list vparse.Node) {
	for st in list.kids {
		c.stmt(st)
	}
}

fn (mut c Checker) check_cond(n vparse.Node, msg string) {
	t := c.expr_type(n)
	if t != '' && scalar(t) && t != 'bool' {
		c.fail_sem(fill1(msg, 'type', t))
	}
}

fn split_types(t string) []string {
	mut s := t
	if s.len >= 2 && vparse.segstr(s, 0, 1) == '(' && ends_with_at(s, ')') {
		s = vparse.segstr(s, 1, s.len - 1)
	}
	mut out := []string{}
	mut depth := 0
	mut cur := ''
	for i := 0; i < s.len; i++ {
		c := vparse.segstr(s, i, i + 1)
		if c == '[' || c == '(' {
			depth = depth + 1
		}
		if c == ']' || c == ')' {
			depth = depth - 1
		}
		if c == ',' && depth == 0 {
			out << cur.trim_space()
			cur = ''
		} else {
			cur = cur + c
		}
	}
	if cur.trim_space() != '' {
		out << cur.trim_space()
	}
	return out
}

fn (mut c Checker) stmt(st vparse.Node) {
	if c.err != '' {
		return
	}
	if st.pos >= 0 {
		c.pos = st.pos
	}
	if st.tag == 'expr' {
		if st.kids.len > 0 {
			t := c.expr_type(st.kids[0])
			if t.starts_with('(') && t.contains(',') {
				c.fail_sem(msg_mret_context)
			}
		}
		return
	}
	if st.tag == 'vardecl' || st.tag == 'mvardecl' {
		if st.kids.len < 2 {
			return
		}
		mut t := ''
		if st.kids[1].tag == 'unsafe' {
			c.unsafe_depth = c.unsafe_depth + 1
			t = c.expr_type(st.kids[1])
			c.unsafe_depth = c.unsafe_depth - 1
		} else {
			t = c.expr_type(st.kids[1])
		}
		// kids[3] 是显式写出的类型（`x int = 'abc'`）；写了就以它为准，并与初值对类型。
		mut decl_type := ''
		if st.kids.len >= 4 && st.kids[3].tag == 'lit' {
			decl_type = st.kids[3].text
		}
		is_mut := mutflag(st)
		// kids[0] 可能是单个名字，也可能是多返回值声明时的名字列表。
		mut names := []string{}
		if st.kids[0].tag == 'list' {
			for k in st.kids[0].kids {
				names << k.text
			}
		} else if st.kids[0].tag == 'lit' {
			names << st.kids[0].text
		}
		// 多返回值调用：名字个数必须与返回类型个数一致。
		mut parts := []string{}
		if t.starts_with('(') && ends_with_at(t, ')') {
			parts = split_types(t)
		}
		if names.len > 1 || parts.len > 1 {
			if parts.len <= 1 {
				if t != '' {
					c.fail_sem(msg_mret_context)
					return
				}
				for nm in names {
					if nm != '_' {
						c.declare(nm, '', is_mut)
					}
				}
				return
			}
			if names.len != parts.len {
				if names.len <= 1 {
					c.fail_sem(msg_mret_context)
					return
				}
				c.fail_sem(fill2(msg_mret_arity, 'count', str(parts.len), 'names', str(names.len)))
				return
			}
		}
		for i := 0; i < names.len; i++ {
			name := names[i]
			if name == '_' {
				continue
			}
			if c.has_var[name] && c.depth_of[name] == c.depth {
				c.fail_sem(fill1(msg_dup_var, 'name', name))
				return
			}
			mut want := decl_type
			if parts.len > 1 && i < parts.len {
				want = parts[i]
			}
			mut tv := t
			if parts.len > 1 && i < parts.len {
				tv = parts[i]
			}
			if want != '' && c.has_iface[want] && st.kids[1].tag == 'zeroiface' {
				c.fail_sem(fill1(msg_sem_iface_zero, 'interface', want))
				return
			}
			if want != '' && !c.compatible(want, tv) {
				if c.has_iface[want] && c.has_sfield[tv] {
					c.fail_sem(fill2(msg_sem_iface_impl, 'struct', tv, 'interface', want))
					return
				}
				c.fail_sem(fill3(msg_assign_type, 'actual', tv, 'name', name, 'expected', want))
				return
			}
			if want == '' {
				want = tv
			}
			c.declare(name, want, is_mut)
		}
		return
	}
	if st.tag == 'set' || st.tag == 'massign' {
		if st.kids.len < 2 {
			return
		}
		target := st.kids[0]
		t := c.expr_type(st.kids[1])
		if target.tag != 'list' && t.starts_with('(') && t.contains(',') {
			c.fail_sem(msg_mret_context)
			return
		}
		if target.tag == 'list' {
			mut names := []string{}
			for k in target.kids {
				names << k.text
			}
			parts := split_types(t)
			if parts.len <= 1 {
				if t != '' {
					c.fail_sem(msg_mret_context)
					return
				}
				for nm in names {
					if c.has_var[nm] && !c.mut_var[nm] {
						c.fail_sem(fill1(msg_immutable_assign, 'name', nm))
						return
					}
				}
				return
			}
			if names.len != parts.len {
				c.fail_sem(fill2(msg_mret_arity, 'count', str(parts.len), 'names', str(names.len)))
				return
			}
			for i := 0; i < names.len; i++ {
				name := names[i]
				if c.has_var[name] {
					if !c.mut_var[name] {
						c.fail_sem(fill1(msg_immutable_assign, 'name', name))
						return
					}
				} else {
					c.declare(name, parts[i], false)
				}
			}
			return
		}
		if target.tag == 'var' && target.kids.len > 0 {
			name := target.kids[0].text
			if c.has_var[name] {
				if !c.mut_var[name] {
					c.fail_sem(fill1(msg_immutable_assign, 'name', name))
					return
				}
				old := c.scope[name]
				if old != '' && t != '' && scalar(old) && scalar(t) && old != t {
					c.fail_sem(fill3(msg_assign_type, 'actual', t, 'name', name, 'expected', old))
				}
				return
			}
			if c.has_const[name] || c.has_fn[name] {
				c.fail_sem(fill1(msg_immutable_assign, 'name', name))
				return
			}
			// 参照实现把“给未声明名字赋初值”当成不可变声明（`x = 3` 合法）。
			c.declare(name, t, false)
			return
		}
		if target.tag == 'field' && target.kids.len >= 2 {
			recv := target.kids[0]
			fname := target.kids[1].text
			// 临时值（方法调用/结构体字面量的结果）没有地址，不能当赋值目标。
			if recv.tag == 'methodcall' || recv.tag == 'call' || recv.tag == 'structlit' {
				c.fail_sem(msg_assign_target)
				return
			}
			rt := c.expr_type(recv)
			key := rt + '.' + fname
			if c.has_field[key] && !c.fmut[key] {
				c.fail_sem(fill2(msg_immutable_field, 'struct', rt, 'field', fname))
				return
			}
			return
		}
		if target.tag == 'index' && target.kids.len >= 2 {
			base := c.expr_type(target.kids[0])
			key := c.expr_type(target.kids[1])
			ktype, vtype := map_parts(base)
			if ktype != '' {
				if !c.compatible(ktype, key) {
					c.fail_sem(fill2(msg_sem_map_key, 'expected', ktype, 'actual', key))
					return
				}
				if !c.compatible(vtype, t) {
					c.fail_sem(fill2(msg_sem_map_value_assign, 'actual', t, 'expected', vtype))
				}
				return
			}
			elem := array_elem(base)
			if elem != '' {
				if known(key) && !numeric(key) {
					c.fail_sem(msg_sem_array_index)
					return
				}
				if !c.compatible(elem, t) {
					c.fail_sem(fill3(msg_assign_type, 'actual', t, 'name', 'index', 'expected', elem))
				}
				return
			}
		}
		c.expr_type(target)
		return
	}
	if st.tag == 'inc' {
		if st.kids.len < 1 {
			return
		}
		name := st.kids[0].text
		if c.has_var[name] {
			if !c.mut_var[name] {
				c.fail_sem(fill1(msg_immutable_mutate, 'name', name))
			}
			return
		}
		if c.has_const[name] || c.has_fn[name] {
			c.fail_sem(fill1(msg_immutable_mutate, 'name', name))
			return
		}
		c.fail_sem(fill1(msg_unknown_var, 'name', name))
		return
	}
	if st.tag == 'if' {
		if st.kids.len < 1 {
			return
		}
		c.check_cond(st.kids[0], msg_if_cond)
		c.blocks = c.blocks + 1
		if c.err != '' {
			return
		}
		if st.kids.len >= 2 {
			narrowed := c.narrowed_vars(st.kids[0])
			c.push_scope()
			for i := 0; i < narrowed.len; i = i + 2 {
				c.declare(narrowed[i], narrowed[i + 1], true)
			}
			c.stmts(st.kids[1])
			c.pop_scope()
		}
		if c.err != '' {
			return
		}
		if st.kids.len >= 3 && st.kids[2].tag != 'nil' {
			alt := c.narrowed_else(st.kids[0])
			c.push_scope()
			for i := 0; i < alt.len; i = i + 2 {
				c.declare(alt[i], alt[i + 1], true)
			}
			if st.kids[2].tag == 'list' {
				c.stmts(st.kids[2])
			} else {
				c.stmt(st.kids[2])
			}
			c.pop_scope()
		}
		c.blocks = c.blocks - 1
		return
	}
	if st.tag == 'for' {
		c.push_scope()
		c.loops = c.loops + 1
		c.blocks = c.blocks + 1
		if st.kids.len >= 4 {
			if st.kids[0].tag != 'nil' {
				c.stmt(st.kids[0])
			}
			if c.err == '' && st.kids[1].tag != 'nil' {
				c.check_cond(st.kids[1], msg_for_cond)
			}
			if c.err == '' && st.kids[3].tag == 'list' {
				for k in st.kids[3].kids {
					c.stmt(k)
				}
			}
			if c.err == '' && st.kids[2].tag != 'nil' {
				c.stmt(st.kids[2])
			}
		}
		c.blocks = c.blocks - 1
		c.loops = c.loops - 1
		c.pop_scope()
		return
	}
	if st.tag == 'forin' {
		c.push_scope()
		c.loops = c.loops + 1
		c.blocks = c.blocks + 1
		if st.kids.len >= 3 {
			if st.kids[0].kids.len == 0 || st.kids[0].kids.len > 2 {
				c.fail_sem(msg_forin_vars)
			}
			it := c.expr_type(st.kids[1])
			ktype, vtype := map_parts(it)
			elem := array_elem(it)
			mut key_type := ''
			mut val_type := elem
			if ktype != '' {
				key_type = ktype
				val_type = vtype
			}
			if known(it) && it != 'string' && elem == '' && ktype == '' && !c.has_sfield[it] && !c.has_sum[it] {
				c.fail_sem(fill1(msg_sem_forin_type, 'type', it))
			}
			mut vars := []string{}
			for l in st.kids[0].kids {
				vars << l.text
			}
			for i := 0; i < vars.len; i++ {
				mut vt := val_type
				if vars.len == 2 && i == 0 {
					vt = key_type
					if it == 'string' {
						vt = 'int'
					}
				}
				c.declare(vars[i], vt, false)
			}
			if c.err == '' && st.kids[2].tag == 'list' {
				for k in st.kids[2].kids {
					c.stmt(k)
				}
			}
		}
		c.blocks = c.blocks - 1
		c.loops = c.loops - 1
		c.pop_scope()
		return
	}
	if st.tag == 'block' {
		c.blocks = c.blocks + 1
		c.stmts(st)
		c.blocks = c.blocks - 1
		return
	}
	if st.tag == 'return' {
		if c.in_defer {
			c.fail_sem(fill1(msg_defer_control, 'kind', 'return'))
			return
		}
		c.has_ret = true
		has_value := st.kids.len > 0 && st.kids[0].tag != 'nil'
		if c.ret == '' {
			if has_value {
				c.fail_sem(msg_sem_void_return)
			}
			return
		}
		parts := split_types(c.ret)
		if parts.len > 1 {
			if !has_value {
				c.fail_sem(fill2(msg_mret_return, 'count', str(parts.len), 'type', c.ret))
				return
			}
			mut items := []vparse.Node{}
			if st.kids[0].tag == 'mtuple' && st.kids[0].kids.len > 0 {
				for k in st.kids[0].kids[0].kids {
					items << k
				}
			} else {
				items << st.kids[0]
			}
			if items.len != parts.len {
				c.fail_sem(fill2(msg_mret_return, 'count', str(parts.len), 'type', c.ret))
				return
			}
			for i := 0; i < items.len; i++ {
				it := c.expr_type(items[i])
				if !c.compatible(parts[i], it) {
					c.fail_sem(fill3(msg_mret_type, 'index', str(i + 1), 'actual', it, 'expected', parts[i]))
					return
				}
			}
			return
		}
		if !has_value {
			c.fail_sem(fill1(msg_return_missing, 'type', c.ret))
			return
		}
		t := c.expr_type(st.kids[0])
		prefix, base := opt_split(c.ret)
		if prefix != '' {
			if t == 'none' {
				if prefix != '?' {
					c.fail_sem(msg_opt_none_return)
				}
				return
			}
			if t == 'error' {
				return
			}
			if !c.compatible(base, t) {
				c.fail_sem(fill2(msg_return_type, 'actual', t, 'expected', base))
			}
			return
		}
		if t == 'none' {
			c.fail_sem(msg_opt_none_return)
			return
		}
		if t == 'error' {
			c.fail_sem(fill1(msg_opt_error, 'expected', c.ret))
			return
		}
		if !c.compatible(c.ret, t) {
			c.fail_sem(fill2(msg_return_type, 'actual', t, 'expected', c.ret))
		}
		return
	}
	if st.tag == 'break' || st.tag == 'continue' {
		if c.loops == 0 {
			c.fail_sem(fill1(msg_loop_control, 'kind', st.tag))
		}
		return
	}
	if st.tag == 'assert' {
		if st.kids.len > 0 {
			ct := c.expr_type(st.kids[0])
			if ct != '' && scalar(ct) && ct != 'bool' {
				c.fail_sem(fill1(msg_assert_cond, 'type', ct))
				return
			}
		}
		if st.kids.len >= 2 && st.kids[1].tag != 'nil' {
			mt := c.expr_type(st.kids[1])
			if mt != '' && scalar(mt) && mt != 'string' {
				c.fail_sem(fill1(msg_assert_msg, 'type', mt))
			}
		}
		return
	}
	if st.tag == 'defer' {
		if c.in_defer || c.depth > c.body_depth {
			c.fail_sem(msg_defer_scope)
			return
		}
		c.in_defer = true
		if st.kids.len > 0 && st.kids[0].tag == 'list' {
			for k in st.kids[0].kids {
				c.stmt(k)
			}
		}
		c.in_defer = false
		return
	}
	if st.tag == 'ctif' {
		if st.kids.len >= 2 {
			gname := st.kids[0].text
			mut known_tp := false
			if c.cur_tparams != '' {
				for tp in strings.split(c.cur_tparams, ',') {
					if tp == gname {
						known_tp = true
					}
				}
			}
			if gname.len <= 2 && gname == gname.to_upper() && !known_tp {
				c.fail_sem(fill2(msg_sem_ctif_context, 'name', gname, 'fn', c.cur_fn))
				return
			}
		}
		if st.kids.len >= 3 && st.kids[2].tag == 'list' {
			for k in st.kids[2].kids {
				c.stmt(k)
			}
		}
		if st.kids.len >= 4 && st.kids[3].tag != 'nil' {
			if st.kids[3].tag == 'ctif' {
				c.stmt(st.kids[3])
			} else if st.kids[3].tag == 'list' {
				for k in st.kids[3].kids {
					c.stmt(k)
				}
			}
		}
		return
	}
	if st.tag == 'ctifexpr' {
		return
	}
	if st.tag == 'unsafe' {
		c.unsafe_depth = c.unsafe_depth + 1
		if st.kids.len > 0 && st.kids[0].tag == 'list' {
			for k in st.kids[0].kids {
				c.stmt(k)
			}
		}
		c.unsafe_depth = c.unsafe_depth - 1
		return
	}
	if st.tag == 'match' || st.tag == 'matchstmt' {
		if st.kids.len >= 2 {
			c.check_match_stmt(st.kids[0], st.kids[1])
		}
		return
	}
	if st.tag == 'orblock' {
		if st.kids.len > 0 {
			c.expr_type(st.kids[0])
		}
		return
	}
	if st.tag == 'assignop' || st.tag == 'setop' || st.tag == 'opassign' {
		c.unsupported(st.tag)
		return
	}
	// 其它（表达式残片、lit/none 等空节点）不在这里下结论。
}

// 语句是否“必然结束控制流”——用于 missing return 判定，规则与参照实现相当：
// return 算；if/else 两支都算才算；block 看最后一条；match 保守地算作结束
// （S1 不展开 match，宁可放过也不误报）。
fn last_kid(list vparse.Node) vparse.Node {
	if list.kids.len == 0 {
		return vparse.n0('none')
	}
	n := list.kids.len - 1
	return list.kids[n]
}

// 条件里的收窄：`x != none` → x 变成 `?T` 的 T；`x is Foo` → x 变成 Foo。
fn (mut c Checker) narrowed_else(cond vparse.Node) []string {
	mut out := []string{}
	if cond.tag == 'bin' && cond.kids.len >= 3 {
		if cond.kids[0].text != '==' || cond.kids[2].tag != 'none' {
			return out
		}
		if cond.kids[1].tag != 'var' || cond.kids[1].kids.len == 0 {
			return out
		}
		name := cond.kids[1].kids[0].text
		if !c.has_var[name] {
			return out
		}
		prefix, base := opt_split(c.scope[name])
		if prefix == '?' && base != '' {
			out << name
			out << base
		}
	}
	return out
}

fn (mut c Checker) narrowed_vars(cond vparse.Node) []string {
	mut out := []string{}
	if cond.tag == 'bin' && cond.kids.len >= 3 {
		op := cond.kids[0].text
		if op != '!=' && op != '==' {
			return out
		}
		mut other := cond.kids[1]
		if other.tag == 'none' {
			other = cond.kids[2]
		} else if cond.kids[2].tag != 'none' {
			return out
		}
		if other.tag != 'var' || other.kids.len == 0 {
			return out
		}
		name := other.kids[0].text
		if !c.has_var[name] {
			return out
		}
		prefix, base := opt_split(c.scope[name])
		if prefix == '?' && base != '' {
			out << name
			out << base
		}
		return out
	}
	if cond.tag == 'is' && cond.kids.len >= 2 {
		if cond.kids[0].tag == 'var' && cond.kids[0].kids.len > 0 {
			name := cond.kids[0].kids[0].text
			if c.has_var[name] && cond.kids[1].text != '' {
				out << name
				out << cond.kids[1].text
			}
		}
	}
	return out
}

fn boost_or(rt string, boost string) string {
	if boost != '' {
		return boost
	}
	return rt
}

fn (mut c Checker) list_terminates(list vparse.Node) bool {
	if list.kids.len == 0 {
		return false
	}
	return c.terminates(last_kid(list))
}

fn (mut c Checker) body_terminates(body vparse.Node) bool {
	if body.tag == 'none' || body.kids.len == 0 {
		return false
	}
	return c.list_terminates(body.kids[0])
}

fn (mut c Checker) terminates(st vparse.Node) bool {
	if st.tag == 'return' {
		return true
	}
	if st.tag == 'block' {
		if st.kids.len > 0 {
			return c.list_terminates(st.kids[0])
		}
		return false
	}
	if st.tag == 'if' {
		if st.kids.len < 3 || st.kids[2].tag == 'nil' {
			return false
		}
		if st.kids[1].tag != 'list' || !c.list_terminates(st.kids[1]) {
			return false
		}
		if st.kids[2].tag == 'list' {
			return c.list_terminates(st.kids[2])
		}
		return c.terminates(st.kids[2])
	}
	if st.tag == 'match' || st.tag == 'matchstmt' {
		return true
	}
	return false
}

fn (mut c Checker) fn_body(fd vparse.Node) {
	name := fd.text
	// 外部（C）声明：只有签名，没有函数体，不参与返回检查。
	if name.starts_with('C.') {
		return
	}
	// 函数级位置：语句之外的诊断（缺 return、参数重名等）报在函数头上，
	// 与 Python 侧 `func_spans` 的口径一致。
	if fd.pos >= 0 {
		c.pos = fd.pos
	}
	c.ret = c.fn_ret[name]
	c.scope = map[string]string{}
	c.has_var = map[string]bool{}
	c.mut_var = map[string]bool{}
	c.depth_of = map[string]int{}
	c.saved_n = 0
	c.marks_n = 0
	c.depth = 0
	c.loops = 0
	c.has_ret = false
	mut pnames := []string{}
	if c.fn_np[name] > 0 {
		pnames = strings.split(c.fn_params[name], ';')
	}
	mut ptypes := []string{}
	if c.fn_types[name] != '' {
		ptypes = strings.split(c.fn_types[name], ';')
	}
	c.push_scope()
	c.body_depth = c.depth
	c.cur_fn = name
	c.cur_tparams = c.gfn_tparams[name]
	for i := 0; i < pnames.len; i++ {
		mut t := ''
		if i < ptypes.len {
			t = ptypes[i]
		}
		if c.fn_var[name] && i == pnames.len - 1 && !t.starts_with('[]') {
			t = '[]' + t
		}
		c.declare(pnames[i], t, false)
	}
	body := child(fd, 'body')
	if body.tag == 'none' || body.kids.len == 0 {
		c.pop_scope()
		return
	}
	c.stmt_list_flat(body.kids[0])
	term := c.body_terminates(body)
	c.pop_scope()
	if c.err == '' && c.ret != '' && !term {
		c.fail_sem(fill1(msg_missing_return_body, 'type', c.ret))
	}
}

fn path_dir(p string) string {
	mut cut := -1
	for i := 0; i < p.len; i++ {
		ch := vparse.segstr(p, i, i + 1)
		if ch == '/' || ch == '\\' {
			cut = i
		}
	}
	if cut < 0 {
		return ''
	}
	return vparse.segstr(p, 0, cut)
}

fn module_of(t string) string {
	dot := strings.index_of(t, '.')
	if dot < 0 {
		return ''
	}
	return vparse.segstr(t, 0, dot)
}

fn qualify_type(t string, mod string, known []string) string {
	if t == '' {
		return t
	}
	if in_list(known, t) {
		return mod + '.' + t
	}
	if t.starts_with('[]') {
		return '[]' + qualify_type(vparse.segfrom(t, 2), mod, known)
	}
	if t.starts_with('?') {
		return '?' + qualify_type(vparse.segfrom(t, 1), mod, known)
	}
	if t.starts_with('!') {
		return '!' + qualify_type(vparse.segfrom(t, 1), mod, known)
	}
	k, v := map_parts(t)
	if k != '' {
		return 'map[' + qualify_type(k, mod, known) + ']' + qualify_type(v, mod, known)
	}
	return t
}

// 方法是否 pub：AST 里没有方法可见性，按源码行判（`pub fn (` 为公开）。
fn private_methods(src string) []string {
	mut out := []string{}
	for line in strings.split(src, '\n') {
		t := line.trim_space()
		if !t.starts_with('fn (') {
			continue
		}
		cp := strings.index_of(t, ')')
		if cp < 0 {
			continue
		}
		mut recv := vparse.segstr(t, 4, cp).trim_space()
		if recv.starts_with('mut ') {
			recv = vparse.segfrom(recv, 4).trim_space()
		}
		mut owner := ''
		for w in strings.split(recv, ' ') {
			if w != '' {
				owner = w
			}
		}
		rest := vparse.segfrom(t, cp + 1).trim_space()
		op := strings.index_of(rest, '(')
		if op <= 0 {
			continue
		}
		out << owner + '.' + vparse.segstr(rest, 0, op).trim_space()
	}
	return out
}

// collect_mod 把导入模块的声明按 `<mod>.<Name>` 登记，供跨模块检查用。
fn mod_type_names(mt vparse.Node, known []string) []string {
	mut out := known
	for blk in kids_tagged(mt, 'structs') {
		for sd in blk.kids {
			if sd.tag == 'struct' && !in_list(out, sd.text) {
				out << sd.text
			}
		}
	}
	for blk in kids_tagged(mt, 'enums') {
		for ed in blk.kids {
			if ed.tag == 'enum' && !in_list(out, ed.text) {
				out << ed.text
			}
		}
	}
	for blk in kids_tagged(mt, 'aliases') {
		for ad in blk.kids {
			if ad.tag == 'alias' && !in_list(out, ad.text) {
				out << ad.text
			}
		}
	}
	for blk in kids_tagged(mt, 'sums') {
		for sd in blk.kids {
			if sd.tag == 'sum' && !in_list(out, sd.text) {
				out << sd.text
			}
		}
	}
	return out
}

fn (mut c Checker) collect_mod(mt vparse.Node, mod string, src string, known0 []string) {
	mut known := known0
	for blk in kids_tagged(mt, 'structs') {
		for sd in blk.kids {
			if sd.tag != 'struct' {
				continue
			}
			name := mod + '.' + sd.text
			mut names := []string{}
			for f in sd.kids {
				if f.tag != 'field' {
					continue
				}
				fname := f.text
				names << fname
				meta := child(f, 'meta').text
				c.fields[name + '.' + fname] = qualify_type(type_text(child(f, 'type')), mod, known)
				c.fmut[name + '.' + fname] = strings.contains(meta, 'mut=1')
				c.fpub[name + '.' + fname] = strings.contains(meta, 'pub=1')
				c.fembed[name + '.' + fname] = strings.contains(meta, 'embed=1')
				c.has_field[name + '.' + fname] = true
			}
			c.sfield[name] = strings.join(names, ',')
			c.has_sfield[name] = true
			c.nf[name] = names.len
			c.smod[name] = mod
		}
	}
	for blk in kids_tagged(mt, 'fns') {
		for fd in blk.kids {
			if fd.tag != 'fn' {
				continue
			}
			name := mod + '.' + fd.text
			mut pnames := []string{}
			for p in fd.kids {
				if p.tag == 'param' {
					pnames << p.text
				}
			}
			pt := child(fd, 'ptypes')
			mut ptypes := []string{}
			for pk in pt.kids {
				if pk.tag == 'ptype' {
					ptypes << qualify_type(type_text(child(pk, 'type')), mod, known)
				}
			}
			c.mod_fn[name] = true
			c.fn_params[name] = strings.join(pnames, ';')
			c.fn_np[name] = pnames.len
			c.fn_ndef[name] = child(fd, 'defaults').kids.len
			c.fn_types[name] = strings.join(ptypes, ';')
			c.fn_ret[name] = qualify_type(type_text(child(fd, 'ret')), mod, known)
			c.fn_var[name] = child(fd, 'variadic').text == '1'
		}
	}
	priv := private_methods(src)
	for blk in kids_tagged(mt, 'methods') {
		for md in blk.kids {
			if md.tag != 'method' {
				continue
			}
			owner := mod + '.' + child(md, 'owner').text
			key := owner + '.' + md.text
			c.mret[key] = qualify_type(type_text(child(md, 'ret')), mod, known)
			c.has_method[key] = true
			c.has_mthname[md.text] = true
			c.mmut[key] = child(md, 'mut').text == '1'
			c.mptr[key] = child(md, 'ptr').text == '1'
			c.mvar[key] = child(md, 'variadic').text == '1'
			c.mndef[key] = child(md, 'defaults').kids.len
			mut ptypes := []string{}
			mut pn := []string{}
			for p in child(md, 'pairs').kids {
				if p.tag == 'pair' && p.kids.len >= 2 {
					pn << p.kids[0].text
					ptypes << qualify_type(p.kids[1].text, mod, known)
				}
			}
			c.mparams[key] = strings.join(ptypes, ';')
			if pn.len > 0 {
				c.mparams[key] = strings.join(ptypes, ';') + '|' + strings.join(pn, ';')
			}
			c.mpub[key] = !in_list(priv, child(md, 'owner').text + '.' + md.text)
		}
	}
}

// collect_imports 读入 `import x` 对应的 x/x.v，登记其声明。
fn (mut c Checker) collect_imports(tree vparse.Node, src_path string) {
	if src_path == '' {
		return
	}
	mut base := path_dir(src_path)
	if base == '' && !src_path.contains('/') && !src_path.contains('\\') {
		base = '.'
	}
	mut sep := '/'
	if src_path.contains('\\') {
		sep = '\\'
	}
	mut done := []string{}
	for blk in kids_tagged(tree, 'imports') {
		for im in blk.kids {
			if im.tag != 'import' {
				continue
			}
			name := im.text
			if name == '' || in_list(done, name) {
				continue
			}
			done << name
			mdir := base + sep + name
			mut files := []string{}
			if os.is_dir(mdir) {
				for f in os.ls(mdir) {
					if f.ends_with('.v') {
						files << f
					}
				}
			}
			if files.len == 0 {
				files << name + '.v'
			}
			mut trees := []vparse.Node{}
			mut srcs := []string{}
			for f in files {
				src := os.read_file(mdir + sep + f)
				if src == '' {
					continue
				}
				toks := vlex.tokenize(src)
				mut mp := vparse.new_parser(toks)
				mp.parse_program()
				if mp.bad {
					continue
				}
				trees << vparse.dump_program(mp)
				srcs << src
			}
			mut known := []string{}
			for mt in trees {
				known = mod_type_names(mt, known)
			}
			for i := 0; i < trees.len; i++ {
				c.collect_mod(trees[i], name, srcs[i], known)
			}
		}
	}
}

fn ffi_ok(t string) bool {
	if numeric(t) {
		return true
	}
	if t == 'bool' || t == 'string' || t == 'voidptr' || t == 'void' {
		return true
	}
	return false
}

// check_ffi 校验 C 声明里允许出现的类型（与 sem.py 的 FFI_TYPES 一致）。
fn (mut c Checker) check_ffi(tree vparse.Node) {
	for blk in kids_tagged(tree, 'fns') {
		for fd in blk.kids {
			if fd.tag != 'fn' || !fd.text.starts_with('C.') {
				continue
			}
			c.at_node(fd)
			pt := child(fd, 'ptypes')
			for pk in pt.kids {
				if pk.tag != 'ptype' {
					continue
				}
				tt := type_text(child(pk, 'type'))
				if !ffi_ok(tt) {
					c.fail_sem(fill1(msg_ffi_type, 'type', tt))
					return
				}
			}
			rt := type_text(child(fd, 'ret'))
			if rt != '' && !ffi_ok(rt) {
				c.fail_sem(fill1(msg_ffi_type, 'type', rt))
				return
			}
		}
	}
}

// check 返回 (诊断, 未覆盖的构造)。诊断已带/不带 `sem: ` 前缀，与参照实现同形。
// diag_line 把诊断拼成 `<file>:<line>:<col>: vc: error: ...`；
// 位置未知（pos < 0）时退回不带位置的旧格式。
pub fn diag_line(src string, src_path string, diag string, pos int) string {
	if pos < 0 || pos > src.len {
		return src_path + ': vc: error: ' + diag
	}
	line, col := vparse.line_col(src, pos)
	return src_path + ':' + str(line) + ':' + str(col) + ': vc: error: ' + diag
}

pub fn check(tree vparse.Node, src_path string) (string, string, int) {
	mut c := Checker{
		fn_params:  map[string]string{}
		fn_np:      map[string]int{}
		fn_ndef:    map[string]int{}
		fn_types:   map[string]string{}
		fn_ret:     map[string]string{}
		fn_var:     map[string]bool{}
		has_fn:     map[string]bool{}
		fields:     map[string]string{}
		has_field:  map[string]bool{}
		sfield:     map[string]string{}
		has_sfield: map[string]bool{}
		enums:      map[string]string{}
		has_enum:   map[string]bool{}
		consts:     map[string]string{}
		has_const:  map[string]bool{}
		aliases:    map[string]string{}
		has_alias:  map[string]bool{}
		has_sum:    map[string]bool{}
		has_gfn:    map[string]bool{}
		nf:         map[string]int{}
		mret:       map[string]string{}
		has_method: map[string]bool{}
		has_mthname: map[string]bool{}
		has_iface:  map[string]bool{}
		fmut:       map[string]bool{}
		scope:      map[string]string{}
		has_var:    map[string]bool{}
		mut_var:    map[string]bool{}
		depth_of:   map[string]int{}
		fpub:       map[string]bool{}
		fembed:     map[string]bool{}
		smod:       map[string]string{}
		mmut:       map[string]bool{}
		mptr:       map[string]bool{}
		mparams:    map[string]string{}
		mvar:       map[string]bool{}
		mndef:      map[string]int{}
		ifsig:      map[string]string{}
		sumv:       map[string]string{}
		gtparam:    map[string]string{}
		gfield:     map[string]string{}
		gfn_tparams: map[string]string{}
		gfn_params: map[string]string{}
		gfn_pnames: map[string]string{}
		gfn_ret:    map[string]string{}
		gfn_ndef:   map[string]int{}
		gfn_var:    map[string]bool{}
		cur_mod:    'main'
		mod_fn:     map[string]bool{}
		mpub:       map[string]bool{}
		sdpos:      map[string]int{}
		pos:        -1
		err_pos:    -1
	}
	modname := child(tree, 'module').text
	if modname != '' {
		c.cur_mod = modname
	}
	c.collect(tree)
	if c.err != '' {
		return c.err, '', c.err_pos
	}
	c.check_ffi(tree)
	if c.err != '' {
		return c.err, '', c.err_pos
	}
	c.collect_imports(tree, src_path)
	if c.err != '' {
		return c.err, '', c.err_pos
	}
	for blk in kids_tagged(tree, 'fns') {
		for fd in blk.kids {
			if fd.tag != 'fn' {
				continue
			}
			c.fn_body(fd)
			if c.err != '' {
				return c.err, '', c.err_pos
			}
		}
	}
	return '', c.unsup, -1
}