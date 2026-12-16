// selfhost/modules/vparse/parser.v -- the V subset parser, as a module.
//
// This is the body of batch F2's `selfhost/parse.v`, moved into `module vparse`
// so that the C generator (batch F3) can reuse the AST and the symbol tables
// instead of re-parsing.
//
// Error protocol: take() records the first failure in `bad` and later calls
// become no-ops, so the parser unwinds without needing exceptions.
module vparse

// selfhost/parse.v -- the V subset parser (vlib/compiler/front.py) rewritten in
// the V subset for the AST differential (batch F2).
//
//   parse.exe <file.v>
//
// The output is the canonical tree printed by tests/dump_ast.py.  Positions are
// not part of it: the Python front end keys spans by `id(node)`, which a
// from-scratch parser cannot reproduce, so F2 compares shape only.
//
// Error protocol: take() records the first failure in `bad` and later calls
// become no-ops, so the parser unwinds without needing exceptions.  Speculative
// parsing (generic struct literals, `map[K]V{...}`, `[]T{...}`, `a, b := f()`)
// saves `pos` and restores it after clearing `bad`.

import arrays
import vlex

const emsg_expected = 'expected '
const emsg_got = ', got '
const emsg_at = ' at byte '
const emsg_unsupported = 'unsupported construct '

// ---------------------------------------------------------------- dump nodes

pub struct Node {
pub mut:
	tag  string
	text string
	has  bool
	kids []Node
	// pos 是节点起点在源文件里的字节偏移，-1 表示未知。只有解析器用 stamp()
	// 打过点的节点才有值；dump 不输出它，所以 AST 差分契约不受影响。
	pos  int
}

pub fn n0(tag string) Node {
	return Node{tag: tag, text: '', has: false, kids: []Node{}, pos: -1}
}

pub fn nl(tag string, text string) Node {
	return Node{tag: tag, text: text, has: true, kids: []Node{}, pos: -1}
}

pub fn nk(tag string, kids []Node) Node {
	return Node{tag: tag, text: '', has: false, kids: kids, pos: -1}
}

pub fn n1(tag string, a Node) Node {
	return Node{tag: tag, text: '', has: false, kids: [a], pos: -1}
}

pub fn n2(tag string, a Node, b Node) Node {
	return Node{tag: tag, text: '', has: false, kids: [a, b], pos: -1}
}

pub fn n3(tag string, a Node, b Node, c Node) Node {
	return Node{tag: tag, text: '', has: false, kids: [a, b, c], pos: -1}
}

pub fn n4(tag string, a Node, b Node, c Node, d Node) Node {
	return Node{tag: tag, text: '', has: false, kids: [a, b, c, d], pos: -1}
}

pub fn nl1(tag string, text string, a Node) Node {
	return Node{tag: tag, text: text, has: true, kids: [a], pos: -1}
}

pub fn nl2(tag string, text string, a Node, b Node) Node {
	return Node{tag: tag, text: text, has: true, kids: [a, b], pos: -1}
}

// stamp 给节点打上起点字节偏移。解析器在语句/表达式入口调用它，
// 所以一个节点的 pos 指向它**第一个 token**，语义诊断据此报 line:col。
pub fn stamp(n Node, pos int) Node {
	mut m := n
	m.pos = pos
	return m
}

// line_col 把字节偏移换算成 1 起的行号与列号；越界偏移按文件末尾算。
// 只在真正报诊断时调用，所以逐字节扫描的代价可以接受。
pub fn line_col(src string, offset int) (int, int) {
	mut line := 1
	mut start := 0
	mut i := 0
	mut limit := offset
	if limit > src.len {
		limit = src.len
	}
	for i < limit {
		if segstr(src, i, i + 1) == chr(10) {
			line = line + 1
			start = i + 1
		}
		i = i + 1
	}
	return line, offset - start + 1
}

// ---------------------------------------------------------------- declarations

pub struct Field {
pub mut:
	name    string
	typ     string
	public  bool
	mutable bool
	embed   bool
}

pub struct StructDecl {
pub mut:
	name   string
	public bool
	fields []Field
}

pub struct GStruct {
pub mut:
	name    string
	tparams []string
	fields  []Field
}

pub struct EnumDecl {
pub mut:
	name    string
	members []string
	values  []int
}

pub struct IfaceMethod {
pub mut:
	name   string
	params []string
	ptypes []string
	ret    string
}

pub struct IfaceDecl {
pub mut:
	name    string
	methods []IfaceMethod
}

pub struct FnDecl {
pub mut:
	name        string
	public      bool
	params      []string
	ptypes      []string
	ret         string
	default_idx []int
	default_val []Node
	variadic    bool
	body        []Node
}

pub struct MethodDecl {
pub mut:
	owner       string
	name        string
	recv        string
	mutable     bool
	pointer     bool
	params      []string
	ptypes      []string
	ret         string
	default_idx []int
	default_val []Node
	variadic    bool
	body        []Node
	generic     bool
	tparams     []string
}

// ---------------------------------------------------------------- type text

// segstr is `s[a:b]`; the subset has no string slicing.
pub fn segstr(s string, a int, b int) string {
	mut out := ''
	mut k := a
	for k < b {
		if k >= 0 && k < s.len {
			out = out + s[k]
		}
		k++
	}
	return out
}

pub fn segfrom(s string, a int) string {
	return segstr(s, a, s.len)
}

pub fn digit_val(c string) int {
	mut k := 0
	for k < 10 {
		if c == '0123456789'[k] {
			return k
		}
		k++
	}
	return 0
}

pub fn fixed_array_parts(t string) (int, string, bool) {
	if !t.starts_with('[') {
		return 0, '', false
	}
	mut i := 1
	for i < t.len {
		if !(t[i] >= '0' && t[i] <= '9') {
			break
		}
		i = i + 1
	}
	if i == 1 || i >= t.len || t[i] != ']' {
		return 0, '', false
	}
	return str_int(segstr(t, 1, i)), segfrom(t, i + 1), true
}

pub fn str_int(s string) int {
	mut v := 0
	mut k := 0
	mut neg := false
	if s.len > 0 && s[0] == '-' {
		neg = true
		k = 1
	}
	for k < s.len {
		c := s[k]
		if c >= '0' && c <= '9' {
			v = v * 10 + digit_val(c)
		}
		k++
	}
	if neg {
		return 0 - v
	}
	return v
}

pub fn split_map_type(t string) (string, string, bool) {
	if !t.starts_with('map[') {
		return '', '', false
	}
	mut depth := 0
	mut i := 0
	for i < t.len {
		ch := t[i]
		if ch == '[' {
			depth = depth + 1
		} else if ch == ']' {
			depth = depth - 1
			if depth == 0 {
				if i + 1 >= t.len {
					return '', '', false
				}
				return segstr(t, 4, i), segfrom(t, i + 1), true
			}
		}
		i++
	}
	return '', '', false
}

pub fn fn_type_pretty(params []string, ret string) string {
	text := 'fn (' + join_str(params, ', ') + ')'
	if ret == '' {
		return text
	}
	return text + ' ' + ret
}

pub fn fn_type_text(params []string, ret string) string {
	return 'fn(' + join_str(params, ',') + ')' + ret
}

pub fn fn_type_parts(t string) ([]string, string, bool) {
	if t.len == 0 || !t.starts_with('fn(') {
		return []string{}, '', false
	}
	mut depth := 0
	mut end := -1
	mut i := 0
	for i < t.len {
		ch := t[i]
		if ch == '(' {
			depth = depth + 1
		} else if ch == ')' {
			depth = depth - 1
			if depth == 0 {
				end = i
				break
			}
		}
		i++
	}
	if end < 0 {
		return []string{}, '', false
	}
	inner := segstr(t, 3, end)
	mut params := []string{}
	if inner.len > 0 {
		mut d := 0
		mut cur := ''
		mut k := 0
		for k < inner.len {
			ch := inner[k]
			if ch == '(' || ch == '[' {
				d = d + 1
			} else if ch == ')' || ch == ']' {
				d = d - 1
			}
			if ch == ',' && d == 0 {
				params << cur
				cur = ''
				k++
				continue
			}
			cur = cur + ch
			k++
		}
		params << cur
	}
	return params, segfrom(t, end + 1), true
}

pub fn is_fn_type(t string) bool {
	_, _, ok := fn_type_parts(t)
	return ok
}

pub fn multi_return_types(t string) ([]string, bool) {
	if t.len < 3 {
		return []string{}, false
	}
	if t[0] != '(' || t[t.len - 1] != ')' {
		return []string{}, false
	}
	mut parts := []string{}
	mut depth := 0
	mut start := 1
	mut last := t.len - 1
	mut i := 1
	for i < last {
		ch := t[i]
		if ch == '[' || ch == '(' {
			depth = depth + 1
		} else if ch == ']' || ch == ')' {
			depth = depth - 1
		} else if ch == ',' && depth == 0 {
			parts << segstr(t, start, i).trim_space()
			start = i + 1
		}
		i++
	}
	parts << segstr(t, start, last).trim_space()
	if parts.len < 2 {
		return []string{}, false
	}
	for p in parts {
		if p == '' {
			return []string{}, false
		}
	}
	return parts, true
}

pub fn multi_return_text(parts []string) string {
	return '(' + join_str(parts, ', ') + ')'
}

pub fn join_str(items []string, sep string) string {
	if items.len == 0 {
		return ''
	}
	return join_range(items, sep, 0, items.len)
}

// Joining is split down the middle instead of appending in a loop: the
// runtime has no GC, so a line-at-a-time accumulation over tens of thousands
// of items allocates quadratically and runs out of memory on codegen.v.
fn join_range(items []string, sep string, lo int, hi int) string {
	if hi - lo == 1 {
		return items[lo]
	}
	mid := lo + (hi - lo) / 2
	return join_range(items, sep, lo, mid) + sep + join_range(items, sep, mid, hi)
}

pub fn is_type_name_char(c string) bool {
	if c >= 'a' && c <= 'z' {
		return true
	}
	if c >= 'A' && c <= 'Z' {
		return true
	}
	if c >= '0' && c <= '9' {
		return true
	}
	return c == '_'
}

pub fn is_type_name_start(c string) bool {
	if c >= 'a' && c <= 'z' {
		return true
	}
	if c >= 'A' && c <= 'Z' {
		return true
	}
	return c == '_'
}

// type_args_at parses `[A, B]` at offset i -> (args, next index, ok).
pub fn type_args_at(t string, i int) ([]string, int, bool) {
	if i >= t.len || t[i] != '[' {
		return []string{}, i, false
	}
	mut depth := 0
	mut end := -1
	mut k := i
	for k < t.len {
		ch := t[k]
		if ch == '[' {
			depth = depth + 1
		} else if ch == ']' {
			depth = depth - 1
			if depth == 0 {
				end = k
				break
			}
		}
		k++
	}
	if end < 0 {
		return []string{}, i, false
	}
	inner := segstr(t, i + 1, end)
	mut args := []string{}
	mut d := 0
	mut start := 0
	mut j := 0
	for j < inner.len {
		ch := inner[j]
		if ch == '[' {
			d = d + 1
		} else if ch == ']' {
			d = d - 1
		} else if ch == ',' && d == 0 {
			args << segstr(inner, start, j)
			start = j + 1
		}
		j++
	}
	args << segfrom(inner, start)
	mut trimmed := []string{}
	for a in args {
		s := a.trim_space()
		if s.len > 0 {
			trimmed << s
		}
	}
	return trimmed, end + 1, true
}

// generic_type_parts splits `Base[A, B]` into (base, args, ok).
pub fn generic_type_parts(t string) (string, []string, bool) {
	if t.len == 0 {
		return '', []string{}, false
	}
	mut i := 0
	for i < t.len {
		if t[i] != '?' && t[i] != '!' {
			break
		}
		i = i + 1
	}
	rest := segfrom(t, i)
	if rest.starts_with('[]') {
		b, a, ok_inner := generic_type_parts(segfrom(rest, 2))
		return b, a, ok_inner
	}
	if rest.starts_with('[') {
		n, inner, ok := fixed_array_parts(rest)
		if ok && n > 0 && inner.len > 0 {
			b, a, ok_inner := generic_type_parts(inner)
			return b, a, ok_inner
		}
	}
	if rest.starts_with('map[') {
		_, _, ok := split_map_type(rest)
		if ok {
			return '', []string{}, false
		}
	}
	if rest.len == 0 || !is_type_name_start(rest[0]) {
		return '', []string{}, false
	}
	mut j := 0
	for j < rest.len {
		if !is_type_name_char(rest[j]) {
			break
		}
		j++
	}
	mut base := segstr(rest, 0, j)
	for j < rest.len {
		if rest[j] != '.' {
			break
		}
		if j + 1 >= rest.len || !is_type_name_start(rest[j + 1]) {
			break
		}
		mut k := j + 1
		for k < rest.len {
			if !is_type_name_char(rest[k]) {
				break
			}
			k++
		}
		base = base + '.' + segstr(rest, j + 1, k)
		j = k
	}
	args, after, ok := type_args_at(rest, j)
	if !ok {
		return '', []string{}, false
	}
	if after != rest.len || args.len == 0 {
		return '', []string{}, false
	}
	return base, args, true
}

pub fn targ_ok(text string) bool {
	mut i := 0
	for i < text.len {
		c := text[i]
		if c != '[' && c != ']' && c != '?' && c != '!' {
			break
		}
		i = i + 1
	}
	if i >= text.len {
		return false
	}
	c := text[i]
	if c >= 'a' && c <= 'z' {
		return true
	}
	if c >= 'A' && c <= 'Z' {
		return true
	}
	return c == '_'
}
// ---------------------------------------------------------------- parser state

pub struct Parser {
pub mut:
	toks   []vlex.Token
	pos    int
	bad    bool
	errtxt string

	mod       string
	imports   []string // "module|alias"
	includes  []string
	aliases_n []string
	aliases_t []string
	sums_n    []string
	sums_v    []string // "name|variant"
	enums     []EnumDecl
	structs   []StructDecl
	gstructs  []GStruct
	ifaces    []IfaceDecl
	funcs     []FnDecl
	methods   []MethodDecl
	gmethods  []MethodDecl
	gfns      []MethodDecl
	consts_n  []string
	consts_v  []Node

	import_aliases []string // "alias|module"
	pub_funcs      []string
	pub_structs    []string
	pub_ifaces     []string
	pub_consts     []string
	pub_types      []string
	pub_enums      []string

	current_tparams []string
	pattern_depth   int
	uses_unsafe     bool

	// 声明起点：键形如 `struct:Foo`、`fn:main`、`method:Foo.bar`，值是
	// 起点字节偏移 + 1（0 表示“没记过”）。声明不是 `parse_stmt` 产出的
	// Node，所以位置单独记在这里，`dump_program` 造节点时再用它打点。
	dpos map[string]int
	// 当前声明的起点，由 `parse_program` 每一轮开头填好。
	decl_pos int

	// Scratch slots: the subset has no multi-return methods, so routines that
	// need to hand back several values park them here.
	sc_params   []string
	sc_types    []string
	sc_idx      []int
	sc_val      []Node
	sc_variadic bool
	sc_ok       bool
	sc_text     string
}

pub fn new_parser(toks []vlex.Token) Parser {
	return Parser{
		toks: toks
		pos: 0
		bad: false
		errtxt: ''
		mod: 'main'
		imports: []string{}
		includes: []string{}
		aliases_n: []string{}
		aliases_t: []string{}
		sums_n: []string{}
		sums_v: []string{}
		enums: []EnumDecl{}
		structs: []StructDecl{}
		gstructs: []GStruct{}
		ifaces: []IfaceDecl{}
		funcs: []FnDecl{}
		methods: []MethodDecl{}
		gmethods: []MethodDecl{}
		gfns: []MethodDecl{}
		consts_n: []string{}
		consts_v: []Node{}
		dpos: map[string]int{}
		decl_pos: -1
		import_aliases: []string{}
		pub_funcs: []string{}
		pub_structs: []string{}
		pub_ifaces: []string{}
		pub_consts: []string{}
		pub_types: []string{}
		pub_enums: []string{}
		current_tparams: []string{}
		pattern_depth: 0
		uses_unsafe: false
		sc_params: []string{}
		sc_types: []string{}
		sc_idx: []int{}
		sc_val: []Node{}
		sc_variadic: false
		sc_ok: false
		sc_text: ''
	}
}

pub fn (p Parser) tok_at(i int) vlex.Token {
	if i >= 0 && i < p.toks.len {
		return p.toks[i]
	}
	if p.toks.len == 0 {
		return vlex.Token{kind: 'eof', val: '', pos: 0, digits: 0, line: 1,
			pkinds: []string{}, ptexts: []string{}}
	}
	return p.toks[p.toks.len - 1]
}

pub fn (p Parser) cur() vlex.Token {
	return p.tok_at(p.pos)
}

// token_pos 是当前 token 的字节偏移，越界（文件末尾）返回 -1。
// stamp 用它给节点打点；节点 pos 为 -1 时诊断不带位置。
pub fn (p Parser) token_pos() int {
	if p.pos >= p.toks.len {
		return -1
	}
	return p.toks[p.pos].pos
}

pub fn (p Parser) at_kind(kind string) bool {
	return p.cur().kind == kind
}

pub fn (p Parser) at_id() bool {
	return p.cur().kind == 'id'
}

pub fn (p Parser) at_int() bool {
	return p.cur().kind == 'int'
}

pub fn (p Parser) at_str() bool {
	return p.cur().kind == 'str'
}

pub fn (p Parser) at_p(v string) bool {
	t := p.cur()
	return t.kind == 'p' && t.val == v
}

pub fn (p Parser) at_kw(v string) bool {
	t := p.cur()
	return t.kind == 'kw' && t.val == v
}

pub fn (p Parser) at_id_val(v string) bool {
	t := p.cur()
	return t.kind == 'id' && t.val == v
}

pub fn (mut p Parser) fail(what string) {
	if p.bad {
		return
	}
	p.bad = true
	p.errtxt = emsg_expected + what + emsg_got + p.cur().val + emsg_at + str(p.cur().pos)
}

pub fn (mut p Parser) fail_raw(text string) {
	if p.bad {
		return
	}
	p.bad = true
	p.errtxt = text + emsg_at + str(p.cur().pos)
}

pub fn (mut p Parser) advance(n int) {
	p.pos = p.pos + n
}

pub fn (mut p Parser) take_kind(kind string) vlex.Token {
	if p.cur().kind != kind {
		p.fail(kind)
		return p.toks[p.toks.len - 1]
	}
	t := p.toks[p.pos]
	p.pos = p.pos + 1
	return t
}

pub fn (mut p Parser) take_p(v string) {
	if !p.at_p(v) {
		p.fail(v)
		return
	}
	p.pos = p.pos + 1
}

pub fn (mut p Parser) take_kw(v string) {
	if !p.at_kw(v) {
		p.fail(v)
		return
	}
	p.pos = p.pos + 1
}

pub fn (mut p Parser) take_id() string {
	if !p.at_id() {
		p.fail('identifier')
		return ''
	}
	t := p.toks[p.pos]
	p.pos = p.pos + 1
	return t.val
}

pub fn (mut p Parser) take_int() int {
	if !p.at_int() {
		p.fail('integer')
		return 0
	}
	t := p.toks[p.pos]
	p.pos = p.pos + 1
	return str_int(t.val)
}

pub fn (mut p Parser) checkpoint() int {
	return p.pos
}

pub fn (mut p Parser) restore(save int) {
	p.pos = save
	p.bad = false
	p.errtxt = ''
}

// ---------------------------------------------------------------- lookups

pub fn name_in(list []string, name string) bool {
	for item in list {
		if item == name {
			return true
		}
	}
	return false
}

pub fn idx_of(list []string, name string) int {
	mut k := 0
	for k < list.len {
		if list[k] == name {
			return k
		}
		k++
	}
	return -1
}

pub fn (p Parser) alias_of(name string) string {
	i := idx_of(p.aliases_n, name)
	if i < 0 {
		return ''
	}
	return p.aliases_t[i]
}

pub fn (p Parser) struct_idx(name string) int {
	mut k := 0
	for k < p.structs.len {
		if p.structs[k].name == name {
			return k
		}
		k++
	}
	return -1
}

pub fn (p Parser) gstruct_idx(base string) int {
	mut k := 0
	for k < p.gstructs.len {
		if p.gstructs[k].name == base {
			return k
		}
		k++
	}
	return -1
}

pub fn (p Parser) enum_idx(name string) int {
	mut k := 0
	for k < p.enums.len {
		if p.enums[k].name == name {
			return k
		}
		k++
	}
	return -1
}

pub fn (p Parser) iface_idx(name string) int {
	mut k := 0
	for k < p.ifaces.len {
		if p.ifaces[k].name == name {
			return k
		}
		k++
	}
	return -1
}

pub fn (p Parser) enum_has_member(ename string, member string) bool {
	i := p.enum_idx(ename)
	if i < 0 {
		return false
	}
	return name_in(p.enums[i].members, member)
}

pub fn (p Parser) is_sum(name string) bool {
	return name_in(p.sums_n, name)
}

pub fn (p Parser) fn_idx(name string) int {
	mut k := 0
	for k < p.funcs.len {
		if p.funcs[k].name == name {
			return k
		}
		k++
	}
	return -1
}

pub fn (p Parser) method_idx(owner string, name string) int {
	mut k := 0
	for k < p.methods.len {
		if p.methods[k].owner == owner && p.methods[k].name == name {
			return k
		}
		k++
	}
	return -1
}

pub fn (p Parser) gmethod_idx(owner string, name string) int {
	mut k := 0
	for k < p.gmethods.len {
		if p.gmethods[k].owner == owner && p.gmethods[k].name == name {
			return k
		}
		k++
	}
	return -1
}

pub fn (p Parser) gfn_idx(name string) int {
	mut k := 0
	for k < p.gfns.len {
		if p.gfns[k].name == name {
			return k
		}
		k++
	}
	return -1
}

pub fn is_type_tag(name string) bool {
	if name == 'int' || name == 'string' || name == 'bool' {
		return true
	}
	if name == 'i8' || name == 'i16' || name == 'i32' || name == 'i64' {
		return true
	}
	if name == 'u8' || name == 'u16' || name == 'u32' || name == 'u64' {
		return true
	}
	if name == 'f32' || name == 'f64' || name == 'byte' || name == 'rune' {
		return true
	}
	return name == 'voidptr'
}

pub fn type_tag_of(name string) int {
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
	if name == 'i32' || name == 'rune' {
		return 12
	}
	if name == 'i64' {
		return 13
	}
	if name == 'u8' || name == 'byte' {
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
	if name == 'voidptr' {
		return 22
	}
	return -1
}

pub fn (p Parser) import_alias_module(alias string) string {
	mut k := 0
	for k < p.import_aliases.len {
		entry := p.import_aliases[k]
		bar := entry.index('|')
		if bar > 0 && segstr(entry, 0, bar) == alias {
			return segfrom(entry, bar + 1)
		}
		k++
	}
	return ''
}

pub fn (p Parser) is_import_alias(alias string) bool {
	return p.import_alias_module(alias) != ''
}

pub fn (p Parser) is_type_name(name string) bool {
	if is_type_tag(name) {
		return true
	}
	if p.struct_idx(name) >= 0 {
		return true
	}
	if p.alias_of(name) != '' {
		return true
	}
	if p.enum_idx(name) >= 0 {
		return true
	}
	return p.is_sum(name)
}

// ---------------------------------------------------------------- module header

pub fn (mut p Parser) parse_module_name() string {
	mut parts := []string{}
	parts << p.take_id()
	for !p.bad && p.at_p('.') {
		p.pos = p.pos + 1
		parts << p.take_id()
	}
	return join_str(parts, '.')
}

pub fn (mut p Parser) parse_module_header() {
	if p.at_kw('module') {
		p.pos = p.pos + 1
		p.mod = p.parse_module_name()
	}
	for !p.bad && p.at_kw('import') {
		p.pos = p.pos + 1
		modname := p.parse_module_name()
		alias := last_seg(modname, '.')
		mut name := alias
		if p.at_kw('as') {
			p.pos = p.pos + 1
			name = p.take_id()
		}
		if p.is_import_alias(name) {
			p.fail_raw('duplicate import alias ' + name)
			return
		}
		p.imports << modname + '|' + name
		p.import_aliases << name + '|' + modname
	}
}

pub fn last_seg(text string, sep string) string {
	mut at := -1
	mut k := 0
	for k < text.len {
		if text[k] == sep {
			at = k
		}
		k++
	}
	if at < 0 {
		return text
	}
	return segfrom(text, at + 1)
}

// ---------------------------------------------------------------- declarations

pub fn (mut p Parser) parse_include() {
	p.take_p('#')
	word := p.take_id()
	if word != 'include' {
		p.fail_raw(emsg_unsupported + word)
		return
	}
	if p.at_str() {
		p.includes << '"' + p.cur().val + '"'
		p.pos = p.pos + 1
		return
	}
	if p.at_p('<') {
		p.pos = p.pos + 1
		mut parts := []string{}
		for !p.bad && !p.at_p('>') {
			if p.at_kind('eof') {
				p.fail_raw('unterminated include')
				return
			}
			parts << p.cur().val
			p.pos = p.pos + 1
		}
		p.take_p('>')
		p.includes << '<' + join_str(parts, '') + '>'
		return
	}
	p.fail_raw('include needs a header')
}

pub fn (mut p Parser) add_const(name string, node Node) bool {
	if name_in(p.consts_n, name) {
		p.fail_raw('duplicate const ' + name)
		return false
	}
	p.consts_n << name
	p.consts_v << node
	return true
}

pub fn (mut p Parser) parse_const_item() {
	name := p.take_id()
	p.mark_decl('const:' + name)
	p.take_p('=')
	if p.bad {
		return
	}
	node := p.parse_expr()
	p.add_const(name, node)
}

pub fn (mut p Parser) parse_const_decl(public bool) {
	p.take_kw('const')
	before := p.consts_n.len
	if p.at_p('(') {
		p.pos = p.pos + 1
		if p.at_p(')') {
			p.fail_raw('empty const group')
			return
		}
		for !p.bad && !p.at_p(')') {
			p.parse_const_item()
			if p.at_p(',') || p.at_p(';') {
				p.pos = p.pos + 1
			}
		}
		p.take_p(')')
	} else {
		p.parse_const_item()
	}
	if public {
		mut k := before
		for k < p.consts_n.len {
			p.pub_consts << p.consts_n[k]
			k++
		}
	}
}

pub fn (mut p Parser) parse_type_item() {
	name := p.take_id()
	p.mark_decl('alias:' + name)
	if p.struct_idx(name) >= 0 || p.enum_idx(name) >= 0 || p.alias_of(name) != ''
		|| p.is_sum(name) {
		p.fail_raw('duplicate type ' + name)
		return
	}
	if !p.at_p('=') {
		p.fail('=')
		return
	}
	p.pos = p.pos + 1
	first := p.parse_type()
	if p.bad {
		return
	}
	if !p.at_p('|') {
		p.aliases_n << name
		p.aliases_t << first
		return
	}
	mut variants := []string{}
	variants << first
	for !p.bad && p.at_p('|') {
		p.pos = p.pos + 1
		variants << p.parse_type()
	}
	if p.bad {
		return
	}
	mut seen := []string{}
	for variant in variants {
		if variant.len == 0 {
			p.fail_raw('empty sum variant')
			return
		}
		if variant[0] == '?' || variant[0] == '!' || variant[0] == '&' || variant.contains('[') {
			p.fail_raw('sum variant must be a plain type')
			return
		}
		if name_in(seen, variant) {
			p.fail_raw('duplicate sum variant ' + variant)
			return
		}
		seen << variant
	}
	p.sums_n << name
	for variant in variants {
		p.sums_v << name + '|' + variant
	}
}

pub fn (mut p Parser) parse_type_decl(public bool) {
	p.take_kw('type')
	before := p.aliases_n.len + p.sums_n.len
	if p.at_p('(') {
		p.pos = p.pos + 1
		for !p.bad && !p.at_p(')') {
			p.parse_type_item()
			if p.at_p(',') || p.at_p(';') {
				p.pos = p.pos + 1
			}
		}
		p.take_p(')')
	} else {
		p.parse_type_item()
	}
	if public {
		mut k := 0
		for k < p.aliases_n.len {
			p.pub_types << p.aliases_n[k]
			k++
		}
		for k < p.sums_n.len {
			p.pub_types << p.sums_n[k]
			k++
		}
	}
	_ = before
}

pub fn (mut p Parser) parse_enum_decl(public bool) {
	p.take_kw('enum')
	name := p.take_id()
	p.mark_decl('enum:' + name)
	if p.enum_idx(name) >= 0 || p.struct_idx(name) >= 0 || p.alias_of(name) != ''
		|| p.is_sum(name) {
		p.fail_raw('duplicate enum ' + name)
		return
	}
	p.take_p('{')
	mut members := []string{}
	mut values := []int{}
	mut value := 0
	for !p.bad && !p.at_p('}') {
		mname := p.take_id()
		if name_in(members, mname) {
			p.fail_raw('duplicate enum member ' + mname)
			return
		}
		if p.at_p('=') {
			p.pos = p.pos + 1
			mut negative := false
			if p.at_p('-') {
				p.pos = p.pos + 1
				negative = true
			}
			if !p.at_int() {
				p.fail('enum value')
				return
			}
			value = p.take_int()
			if negative {
				value = -value
			}
		}
		members << mname
		values << value
		value = value + 1
		if p.at_p(',') || p.at_p(';') {
			p.pos = p.pos + 1
		}
	}
	p.take_p('}')
	if p.bad {
		return
	}
	if members.len == 0 {
		p.fail_raw('enum ' + name + ' has no members')
		return
	}
	p.enums << EnumDecl{name: name, members: members, values: values}
	if public {
		p.pub_enums << name
	}
}

pub fn (mut p Parser) parse_type_params() {
	mut close := '}'
	if p.at_p('<') {
		close = '>'
	} else if p.at_p('[') {
		close = ']'
	} else {
		p.fail('< or [')
		return
	}
	p.pos = p.pos + 1
	mut tparams := []string{}
	for !p.bad {
		if p.at_p(close) {
			break
		}
		if close == '>' && p.at_p('>>') {
			break
		}
		if p.at_kind('eof') {
			p.fail('type parameter')
			return
		}
		name := p.take_id()
		if name_in(tparams, name) {
			p.fail_raw('duplicate type parameter ' + name)
			return
		}
		tparams << name
		if p.at_p(',') {
			p.pos = p.pos + 1
		} else if !p.at_p(close) {
			if !(close == '>' && p.at_p('>>')) {
				p.fail(',')
				return
			}
		}
	}
	if close == ']' {
		p.take_p(']')
	} else {
		p.take_gt()
	}
	if p.bad {
		return
	}
	if tparams.len == 0 {
		p.fail_raw('empty type parameter list')
		return
	}
	p.sc_params = tparams
}

pub fn (mut p Parser) take_gt() {
	if p.at_p('>') {
		p.pos = p.pos + 1
		return
	}
	if p.at_p('>>') {
		tok := p.cur()
		p.toks[p.pos] = vlex.Token{kind: 'p', val: '>', pos: tok.pos + 1, digits: 0,
			line: tok.line, pkinds: []string{}, ptexts: []string{}}
		p.pos = p.pos + 1
		return
	}
	p.fail('>')
}

pub fn (mut p Parser) take_gt_wild() {
	if p.at_p('>') {
		p.pos = p.pos + 1
		return
	}
	if p.at_p('>>') {
		tok := p.cur()
		p.toks[p.pos] = vlex.Token{kind: 'p', val: '>', pos: tok.pos + 1, digits: 0,
			line: tok.line, pkinds: []string{}, ptexts: []string{}}
		p.pos = p.pos + 1
		return
	}
	p.fail('>')
}

pub fn (mut p Parser) parse_params() {
	p.take_p('(')
	mut params := []string{}
	mut ptypes := []string{}
	mut didx := []int{}
	mut dval := []Node{}
	mut variadic := false
	mut tail_default := false
	for !p.bad && !p.at_p(')') {
		pname := p.take_id()
		mut is_variadic := false
		if p.at_p('...') {
			p.pos = p.pos + 1
			is_variadic = true
		}
		mut ptype := ''
		if p.at_id() || p.at_p('[') || p.at_p('?') || p.at_p('!') || p.at_kw('fn') {
			ptype = p.parse_type()
		}
		if is_variadic {
			if ptype.len == 0 {
				p.fail_raw('variadic parameter needs a type')
				return
			}
			ptype = '[]' + ptype
		}
		if variadic {
			p.fail_raw('parameter after variadic')
			return
		}
		mut has_default := false
		mut default := n0('nil')
		if p.at_p('=') {
			p.pos = p.pos + 1
			default = p.parse_expr()
			has_default = true
		}
		if is_variadic {
			if has_default {
				p.fail_raw('variadic parameter cannot have a default')
				return
			}
			variadic = true
		} else if has_default {
			didx << params.len
			dval << default
			tail_default = true
		} else if tail_default {
			p.fail_raw('default parameter must come last')
			return
		}
		params << pname
		ptypes << ptype
		if p.at_p(',') {
			p.pos = p.pos + 1
		}
	}
	p.take_p(')')
	p.sc_params = params
	p.sc_types = ptypes
	p.sc_idx = didx
	p.sc_val = dval
	p.sc_variadic = variadic
}

pub fn (mut p Parser) parse_args() []Node {
	p.take_p('(')
	mut args := []Node{}
	for !p.bad && !p.at_p(')') {
		arg := p.parse_expr()
		if p.at_p('...') {
			p.pos = p.pos + 1
			args << n1('spread', arg)
			if p.at_p(',') {
				p.fail_raw('spread must be last')
				return args
			}
			break
		}
		args << arg
		if p.at_p(',') {
			p.pos = p.pos + 1
		}
	}
	p.take_p(')')
	return args
}

pub fn (mut p Parser) parse_multi_return() string {
	p.take_p('(')
	mut parts := []string{}
	for !p.bad && !p.at_p(')') {
		parts << p.parse_type()
		if p.at_p(',') {
			p.pos = p.pos + 1
		} else if !p.at_p(')') {
			p.fail(', or )')
		}
	}
	p.take_p(')')
	if p.bad {
		return ''
	}
	if parts.len < 2 {
		p.fail_raw('multi-return needs two members')
		return ''
	}
	return multi_return_text(parts)
}

pub fn (mut p Parser) parse_type() string {
	if p.at_kw('fn') {
		p.pos = p.pos + 1
		p.take_p('(')
		mut params := []string{}
		for !p.bad && !p.at_p(')') {
			params << p.parse_type()
			if p.at_p(',') {
				p.pos = p.pos + 1
			} else if !p.at_p(')') {
				p.fail(', or )')
			}
		}
		p.take_p(')')
		mut ret := ''
		if p.at_id() || p.at_p('[') || p.at_p('?') || p.at_p('!') || p.at_kw('fn') {
			ret = p.parse_type()
		}
		return fn_type_text(params, ret)
	}
	if p.at_p('?') || p.at_p('!') {
		prefix := p.cur().val
		p.pos = p.pos + 1
		return prefix + p.parse_type()
	}
	if p.at_p('[') {
		p.pos = p.pos + 1
		if p.at_int() {
			n := p.take_int()
			p.take_p(']')
			if p.bad {
				return ''
			}
			if n <= 0 {
				p.fail_raw('fixed array length must be positive')
				return ''
			}
			return '[' + str(n) + ']' + p.parse_type()
		}
		p.take_p(']')
		return '[]' + p.parse_type()
	}
	if p.at_id() {
		mut name := p.take_id()
		for !p.bad && p.at_p('.') {
			if !(p.tok_at(p.pos + 1).kind == 'id') {
				break
			}
			p.pos = p.pos + 1
			name = name + '.' + p.take_id()
		}
		if name == 'map' && p.at_p('[') {
			p.pos = p.pos + 1
			key := p.parse_type()
			p.take_p(']')
			val := p.parse_type()
			return 'map[' + key + ']' + val
		}
		if p.at_p('[') {
			p.pos = p.pos + 1
			mut args := []string{}
			for !p.bad && !p.at_p(']') {
				args << p.parse_type()
				if p.at_p(',') {
					p.pos = p.pos + 1
				} else if !p.at_p(']') {
					p.fail(', or ]')
				}
			}
			p.take_p(']')
			if p.bad {
				return name
			}
			if args.len == 0 {
				p.fail_raw('empty type argument list')
				return name
			}
			return name + '[' + join_str(args, ',') + ']'
		}
		return name
	}
	p.fail('type')
	return ''
}

pub fn (mut p Parser) resolve_type(t string, seen []string) string {
	if t.len == 0 {
		return t
	}
	if t[0] == '?' || t[0] == '!' {
		return t[0] + p.resolve_type(segfrom(t, 1), seen)
	}
	if t.starts_with('[]') {
		return '[]' + p.resolve_type(segfrom(t, 2), seen)
	}
	n, inner, fixed := fixed_array_parts(t)
	if fixed {
		return '[' + str(n) + ']' + p.resolve_type(inner, seen)
	}
	key, val, mapped := split_map_type(t)
	if mapped {
		return 'map[' + p.resolve_type(key, seen) + ']' + p.resolve_type(val, seen)
	}
	target := p.alias_of(t)
	if target == '' {
		return t
	}
	if name_in(seen, t) {
		p.fail_raw('type alias cycle at ' + t)
		return t
	}
	mut path := []string{}
	for s in seen {
		path << s
	}
	path << t
	return p.resolve_type(target, path)
}

pub fn (mut p Parser) zero_expr(ptype string) Node {
	resolved := p.resolve_type(ptype, [])
	if resolved != ptype {
		return p.zero_expr(resolved)
	}
	if is_fn_type(ptype) {
		return n0('fnzero')
	}
	if ptype.len > 0 && (ptype[0] == '?' || ptype[0] == '!') {
		return n1('zeroopt', nl('lit', segfrom(ptype, 1)))
	}
	if ptype.starts_with('[]') {
		return n2('typedarray', nl('lit', ptype), nk('list', []))
	}
	n, inner, fixed := fixed_array_parts(ptype)
	if fixed {
		return n3('fixedarray', nl('int', str(n)), nl('lit', inner), nk('list', []))
	}
	if ptype.starts_with('map[') {
		return n1('map', nk('list', []))
	}
	if is_type_tag(ptype) {
		return n1('zero', nl('int', str(type_tag_of(ptype))))
	}
	if p.enum_idx(ptype) >= 0 {
		decl := p.enums[p.enum_idx(ptype)]
		return n2('enumval', nl('lit', ptype), nl('lit', decl.members[0]))
	}
	base, _, gen := generic_type_parts(ptype)
	if gen && p.gstruct_idx(base) >= 0 {
		return n2('structlit', nl('lit', ptype), nk('list', []))
	}
	if p.struct_idx(ptype) >= 0 {
		return n2('structlit', nl('lit', ptype), nk('list', []))
	}
	if p.iface_idx(ptype) >= 0 {
		return n1('zeroiface', nl('lit', ptype))
	}
	if p.is_sum(ptype) {
		return n0('voidzero')
	}
	if name_in(p.current_tparams, ptype) {
		p.fail_raw('cannot build a zero value for type parameter ' + ptype)
		return n0('nil')
	}
	p.fail_raw('unknown type ' + ptype)
	return n0('nil')
}

pub fn (mut p Parser) parse_struct_decl(public bool) {
	p.take_kw('struct')
	name := p.take_id()
	if p.struct_idx(name) >= 0 || p.gstruct_idx(name) >= 0 {
		p.fail_raw('duplicate struct ' + name)
		return
	}
	if p.at_p('[') {
		p.mark_decl('gstruct:' + name)
	} else {
		p.mark_decl('struct:' + name)
	}
	mut tparams := []string{}
	if p.at_p('[') {
		p.parse_type_params()
		tparams = p.sc_params
		p.sc_params = []string{}
	}
	p.take_p('{')
	saved := p.current_tparams
	p.current_tparams = tparams
	mut fields := []Field{}
	mut seen := []string{}
	mut group_public := false
	mut group_mutable := false
	for !p.bad && !p.at_p('}') {
		mut mark_public := -1
		mut mark_mutable := -1
		for !p.bad {
			if p.at_kw('pub') {
				p.pos = p.pos + 1
				if p.at_kw('mut') {
					p.pos = p.pos + 1
					if p.at_p(':') {
						p.pos = p.pos + 1
						group_public = true
						group_mutable = true
						continue
					}
					mark_public = 1
					mark_mutable = 1
					break
				}
				if p.at_p(':') {
					p.pos = p.pos + 1
					group_public = true
					group_mutable = false
					continue
				}
				mark_public = 1
				break
			}
			if p.at_kw('mut') {
				p.pos = p.pos + 1
				if p.at_p(':') {
					p.pos = p.pos + 1
					group_public = false
					group_mutable = true
					continue
				}
				mark_mutable = 1
				break
			}
			break
		}
		if p.at_p('&') {
			p.pos = p.pos + 1
			etype := p.take_id()
			p.fail_raw('embedded pointer field ' + etype)
			return
		}
		first := p.tok_at(p.pos)
		fname := p.take_id()
		if p.bad {
			return
		}
		nxt := p.cur()
		embedded := nxt.line > first.line
			|| (nxt.kind == 'p' && (nxt.val == '}' || nxt.val == ','))
			|| (nxt.kind == 'kw' && (nxt.val == 'mut' || nxt.val == 'pub'))
		mut ftype := fname
		if !embedded {
			ftype = p.parse_type()
		}
		if p.bad {
			return
		}
		if name_in(seen, fname) {
			p.fail_raw('duplicate field ' + fname)
			return
		}
		seen << fname
		mut is_pub := group_public
		if mark_public >= 0 {
			is_pub = mark_public == 1
		}
		mut is_mut := group_mutable
		if mark_mutable >= 0 {
			is_mut = mark_mutable == 1
		}
		fields << Field{name: fname, typ: ftype, public: is_pub, mutable: is_mut,
			embed: embedded}
		if p.at_p(',') {
			p.pos = p.pos + 1
		}
	}
	p.take_p('}')
	p.current_tparams = saved
	if p.bad {
		return
	}
	if tparams.len > 0 {
		p.gstructs << GStruct{name: name, tparams: tparams, fields: fields}
	} else {
		p.structs << StructDecl{name: name, public: public, fields: fields}
	}
	if public {
		p.pub_structs << name
	}
}

pub fn (mut p Parser) parse_interface_decl(public bool) {
	p.take_kw('interface')
	name := p.take_id()
	p.mark_decl('iface:' + name)
	p.take_p('{')
	mut methods := []IfaceMethod{}
	mut seen := []string{}
	for !p.bad && !p.at_p('}') {
		if p.at_kw('mut') || p.at_p('&') {
			p.fail_raw('interface method cannot take a mutable receiver')
			return
		}
		mname := p.take_id()
		p.parse_params()
		if p.bad {
			return
		}
		ptypes := p.sc_types
		if p.sc_idx.len > 0 || p.sc_variadic {
			p.fail_raw('interface method cannot have defaults or a variadic tail')
			return
		}
		mut ret := ''
		if p.at_id() || p.at_p('[') || p.at_p('?') || p.at_p('!') || p.at_kw('fn') {
			ret = p.parse_type()
		}
		if name_in(seen, mname) {
			p.fail_raw('duplicate interface method ' + mname)
			return
		}
		seen << mname
		methods << IfaceMethod{name: mname, params: p.sc_params, ptypes: ptypes, ret: ret}
		if p.at_p(';') {
			p.pos = p.pos + 1
		}
	}
	p.take_p('}')
	if p.bad {
		return
	}
	p.ifaces << IfaceDecl{name: name, methods: methods}
	if public {
		p.pub_ifaces << name
	}
}
pub fn (mut p Parser) parse_fn_decl(name string, public bool) {
	p.mark_decl('fn:' + name)
	p.parse_params()
	if p.bad {
		return
	}
	params := p.sc_params
	ptypes := p.sc_types
	didx := p.sc_idx
	dval := p.sc_val
	variadic := p.sc_variadic
	mut ret := ''
	if p.at_p('(') {
		ret = p.parse_multi_return()
	} else if p.at_id() || p.at_p('[') || p.at_p('?') || p.at_p('!') || p.at_kw('fn') {
		ret = p.parse_type()
	}
	mut body := []Node{}
	if name.starts_with('C.') {
		if didx.len > 0 {
			p.fail_raw('FFI declaration cannot have defaults')
			return
		}
		if variadic {
			p.fail_raw('FFI declaration cannot be variadic')
			return
		}
		if p.at_p(';') {
			p.pos = p.pos + 1
		} else if p.at_p('{') {
			body = p.parse_block()
		}
	} else {
		body = p.parse_block()
	}
	if p.bad {
		return
	}
	if p.fn_idx(name) >= 0 {
		p.fail_raw('duplicate function ' + name)
		return
	}
	p.funcs << FnDecl{name: name, public: public, params: params, ptypes: ptypes,
		ret: ret, default_idx: didx, default_val: dval, variadic: variadic, body: body}
	if public {
		p.pub_funcs << name
	}
}

pub fn (mut p Parser) parse_generic_func(name string, public bool) {
	p.mark_decl('gfn:' + name)
	p.parse_type_params()
	if p.bad {
		return
	}
	tparams := p.sc_params
	p.sc_params = []string{}
	p.parse_params()
	if p.bad {
		return
	}
	if p.sc_idx.len > 0 {
		p.fail_raw('generic function cannot have defaults')
		return
	}
	if p.sc_variadic {
		p.fail_raw('generic function cannot be variadic')
		return
	}
	ptypes := p.sc_types
	gparams := p.sc_params
	mut ret := ''
	if p.at_p('(') {
		p.fail_raw('generic function cannot return multiple values')
		return
	}
	if p.at_id() || p.at_p('[') || p.at_p('?') || p.at_p('!') || p.at_kw('fn') {
		ret = p.parse_type()
	}
	saved := p.current_tparams
	p.current_tparams = tparams
	body := p.parse_block()
	p.current_tparams = saved
	if p.bad {
		return
	}
	if p.gfn_idx(name) >= 0 {
		p.fail_raw('duplicate generic function ' + name)
		return
	}
	p.gfns << MethodDecl{owner: '', name: name, recv: '', mutable: false,
		pointer: false, params: gparams, ptypes: ptypes, ret: ret,
		default_idx: []int{}, default_val: []Node{}, variadic: false,
		body: body, generic: true, tparams: tparams}
	if public {
		p.pub_funcs << name
	}
}

pub fn (mut p Parser) parse_method_decl(public bool) {
	p.take_p('(')
	mut mutable := false
	mut pointer := false
	if p.at_kw('mut') {
		p.pos = p.pos + 1
		mutable = true
	}
	if p.at_p('&') {
		p.pos = p.pos + 1
		pointer = true
	}
	recv := p.take_id()
	if p.at_p('&') {
		p.pos = p.pos + 1
		pointer = true
	}
	stype := p.parse_type()
	p.take_p(')')
	name := p.take_id()
	p.parse_params()
	if p.bad {
		return
	}
	ptypes := p.sc_types
	mparams := p.sc_params
	didx := p.sc_idx
	dval := p.sc_val
	variadic := p.sc_variadic
	if p.at_p('(') {
		p.fail_raw('method cannot return multiple values')
		return
	}
	mut ret := ''
	if p.at_id() || p.at_p('[') || p.at_p('?') || p.at_p('!') || p.at_kw('fn') {
		ret = p.parse_type()
	}
	body := p.parse_block()
	if p.bad {
		return
	}
	base, _, gen := generic_type_parts(stype)
	p.mark_decl('method:' + stype + '.' + name)
	if gen && p.gstruct_idx(base) >= 0 {
		if didx.len > 0 {
			p.fail_raw('generic method cannot have defaults')
			return
		}
		if variadic {
			p.fail_raw('generic method cannot be variadic')
			return
		}
		if p.gmethod_idx(stype, name) >= 0 {
			p.fail_raw('duplicate method ' + stype + '.' + name)
			return
		}
		mut tp := []string{}
		if p.gstruct_idx(base) >= 0 {
			tp = p.gstructs[p.gstruct_idx(base)].tparams
		}
		p.gmethods << MethodDecl{owner: stype, name: name, recv: recv,
			mutable: mutable, pointer: pointer, params: mparams, ptypes: ptypes,
			ret: ret, default_idx: didx, default_val: dval, variadic: variadic,
			body: body, generic: false, tparams: tp}
		return
	}
	if p.method_idx(stype, name) >= 0 {
		p.fail_raw('duplicate method ' + stype + '.' + name)
		return
	}
	p.methods << MethodDecl{owner: stype, name: name, recv: recv, mutable: mutable,
		pointer: pointer, params: mparams, ptypes: ptypes, ret: ret,
		default_idx: didx, default_val: dval, variadic: variadic, body: body,
		generic: false, tparams: []string{}}
}

// ---------------------------------------------------------------- program

// decl_start 取声明的起点偏移；没记过返回 -1。
fn (p Parser) decl_start(key string) int {
	return p.dpos[key] - 1
}

// mark_decl 记下一条声明的起点（`parse_program` 每轮开头填 decl_pos）。
fn (mut p Parser) mark_decl(key string) {
	if p.decl_pos >= 0 {
		p.dpos[key] = p.decl_pos + 1
	}
}

pub fn (mut p Parser) parse_program() {
	p.parse_module_header()
	for !p.bad && !p.at_kind('eof') {
		p.decl_pos = p.token_pos()
		if p.at_p('#') {
			p.parse_include()
			continue
		}
		mut public := false
		if p.at_kw('pub') {
			p.pos = p.pos + 1
			public = true
		}
		if p.at_kw('struct') {
			p.parse_struct_decl(public)
			continue
		}
		if p.at_kw('interface') {
			p.parse_interface_decl(public)
			continue
		}
		if p.at_kw('const') {
			p.parse_const_decl(public)
			continue
		}
		if p.at_kw('enum') {
			p.parse_enum_decl(public)
			continue
		}
		if p.at_kw('type') {
			p.parse_type_decl(public)
			continue
		}
		p.take_kw('fn')
		if p.at_p('(') {
			p.parse_method_decl(public)
			continue
		}
		mut name := p.take_id()
		if p.bad {
			return
		}
		if name == 'C' && p.at_p('.') {
			p.pos = p.pos + 1
			name = 'C.' + p.take_id()
		}
		if p.at_p('<') || p.at_p('[') {
			p.parse_generic_func(name, public)
			continue
		}
		p.parse_fn_decl(name, public)
	}
}

// ---------------------------------------------------------------- statements

pub fn (mut p Parser) parse_block() []Node {
	p.take_p('{')
	mut stmts := []Node{}
	for !p.bad && !p.at_p('}') {
		if p.at_kind('eof') {
			p.fail_raw('unexpected end of file in block')
			return stmts
		}
		stmts << p.parse_stmt()
	}
	p.take_p('}')
	return stmts
}

pub fn (mut p Parser) parse_comptime_if() Node {
	p.take_p('$')
	p.take_kw('if')
	param := p.take_id()
	p.take_kw('is')
	ttype := p.parse_type()
	then := p.parse_block()
	mut other := n0('nil')
	if p.at_p('$') {
		p.pos = p.pos + 1
		p.take_kw('else')
		if p.at_p('$') {
			other = p.parse_comptime_if()
		} else {
			other = nk('list', p.parse_block())
		}
	}
	return n4('ctif', nl('lit', param), nl('lit', ttype), nk('list', then), other)
}

pub fn (mut p Parser) parse_match(as_stmt bool) Node {
	p.pos = p.pos + 1
	subject := p.parse_expr()
	p.take_p('{')
	mut branches := []Node{}
	for !p.bad && !p.at_p('}') {
		if p.at_kw('else') {
			p.pos = p.pos + 1
			branches << n2('branch', n0('nil'), nk('list', p.parse_block()))
			continue
		}
		mut patterns := []Node{}
		patterns << p.parse_match_pattern()
		for !p.bad && p.at_p(',') {
			p.pos = p.pos + 1
			patterns << p.parse_match_pattern()
		}
		branches << n2('branch', nk('list', patterns), nk('list', p.parse_block()))
	}
	p.take_p('}')
	mut tag := 'match'
	if as_stmt {
		tag = 'matchstmt'
	}
	return n2(tag, subject, nk('list', branches))
}

pub fn (mut p Parser) parse_match_pattern() Node {
	p.pattern_depth = p.pattern_depth + 1
	low := p.parse_or()
	p.pattern_depth = p.pattern_depth - 1
	if p.at_p('...') || p.at_p('..') {
		p.pos = p.pos + 1
		high := p.parse_or()
		return n2('range', low, high)
	}
	return low
}

pub fn (mut p Parser) parse_stmt() Node {
	start := p.token_pos()
	return stamp(p.parse_stmt_inner(), start)
}

pub fn (mut p Parser) parse_stmt_inner() Node {
	if p.at_p('{') {
		return n1('block', nk('list', p.parse_block()))
	}
	if p.at_p('$') {
		return p.parse_comptime_if()
	}
	if p.at_kw('if') {
		p.pos = p.pos + 1
		cond := p.parse_expr()
		then := p.parse_block()
		mut other := n0('nil')
		if p.at_kw('else') {
			p.pos = p.pos + 1
			if p.at_kw('if') {
				other = p.parse_stmt()
			} else {
				other = n1('block', nk('list', p.parse_block()))
			}
		}
		return n3('if', cond, nk('list', then), other)
	}
	if p.at_kw('match') {
		return p.parse_match(true)
	}
	if p.at_kw('defer') {
		p.pos = p.pos + 1
		if p.at_p('{') {
			return n1('defer', nk('list', p.parse_block()))
		}
		mut one := []Node{}
		one << p.parse_stmt()
		return n1('defer', nk('list', one))
	}
	if p.at_kw('assert') {
		p.pos = p.pos + 1
		cond := p.parse_expr()
		mut message := n0('nil')
		if p.at_p(',') {
			p.pos = p.pos + 1
			message = p.parse_expr()
		}
		return n2('assert', cond, message)
	}
	if p.at_kw('unsafe') {
		p.pos = p.pos + 1
		p.uses_unsafe = true
		return n1('unsafe', nk('list', p.parse_block()))
	}
	if p.at_kw('for') {
		return p.parse_for()
	}
	if p.at_kw('return') {
		p.pos = p.pos + 1
		if p.at_p('}') || p.at_p(';') {
			return n1('return', n0('nil'))
		}
		first := p.parse_expr()
		if !p.at_p(',') {
			return n1('return', first)
		}
		mut items := []Node{}
		items << first
		for !p.bad && p.at_p(',') {
			p.pos = p.pos + 1
			items << p.parse_expr()
		}
		return n1('return', n1('mtuple', nk('list', items)))
	}
	if p.at_kw('break') {
		p.pos = p.pos + 1
		return n0('break')
	}
	if p.at_kw('continue') {
		p.pos = p.pos + 1
		return n0('cont')
	}
	if p.at_kw('mut') {
		p.pos = p.pos + 1
		name := p.take_id()
		if p.is_type_start(0) {
			ptype := p.parse_type()
			if p.at_p(':=') || p.at_p('=') {
				p.pos = p.pos + 1
				return n4('vardecl', nl('lit', name), p.parse_expr(),
					nl('bool', 'true'), nl('lit', ptype))
			}
			return n4('vardecl', nl('lit', name), p.zero_expr(ptype),
				nl('bool', 'true'), nl('lit', ptype))
		}
		if p.at_p(':=') || p.at_p('=') {
			p.pos = p.pos + 1
		} else {
			p.fail(':=')
		}
		return n3('vardecl', nl('lit', name), p.parse_expr(), nl('bool', 'true'))
	}
	return p.parse_simple()
}

pub fn (mut p Parser) parse_for() Node {
	p.pos = p.pos + 1
	if p.at_id() {
		save := p.pos
		mut names := []string{}
		names << p.take_id()
		if p.at_p(',') {
			p.pos = p.pos + 1
			if p.at_id() {
				names << p.take_id()
			} else {
				names = []string{}
			}
		}
		if names.len > 0 && p.at_kw('in') {
			p.pos = p.pos + 1
			iterable := p.parse_expr()
			body := p.parse_block()
			mut kids := []Node{}
			for n in names {
				kids << nl('lit', n)
			}
			return n3('forin', nk('list', kids), iterable, nk('list', body))
		}
		p.pos = save
	}
	if p.at_p('{') {
		return n4('for', n0('nil'), n1('bool', nl('bool', 'true')), n0('nil'),
			nk('list', p.parse_block()))
	}
	mut first := p.parse_simple()
	if first.tag == 'vardecl' && first.kids.len >= 3 {
		mut fkids := []Node{}
		fkids << first.kids[0]
		fkids << first.kids[1]
		fkids << nl('bool', 'true')
		mut fk := 3
		for fk < first.kids.len {
			fkids << first.kids[fk]
			fk++
		}
		first = nk('vardecl', fkids)
	}
	if p.at_p(';') {
		p.pos = p.pos + 1
		mut cond := n0('nil')
		if p.at_p(';') {
			cond = n1('bool', nl('bool', 'true'))
		} else {
			cond = p.parse_expr()
		}
		p.take_p(';')
		post := p.parse_simple()
		return n4('for', first, cond, post, nk('list', p.parse_block()))
	}
	if first.tag != 'expr' {
		p.fail_raw('for condition must be an expression')
		return n0('nil')
	}
	return n4('for', n0('nil'), first.kids[0], n0('nil'), nk('list', p.parse_block()))
}

pub fn (mut p Parser) try_multi_assign() Node {
	save := p.pos
	mut names := []string{}
	names << p.take_id()
	for !p.bad && p.at_p(',') {
		p.pos = p.pos + 1
		if !p.at_id() {
			p.restore(save)
			p.sc_ok = false
			return n0('nil')
		}
		names << p.take_id()
	}
	if p.bad {
		p.restore(save)
		p.sc_ok = false
		return n0('nil')
	}
	if names.len < 2 || !(p.at_p(':=') || p.at_p('=')) {
		p.restore(save)
		p.sc_ok = false
		return n0('nil')
	}
	op := p.cur().val
	p.pos = p.pos + 1
	expr := p.parse_expr()
	mut kids := []Node{}
	for n in names {
		kids << nl('lit', n)
	}
	p.sc_ok = true
	mut tag := 'massign'
	if op == ':=' {
		tag = 'mvardecl'
	}
	return n2(tag, nk('list', kids), expr)
}

pub fn (mut p Parser) parse_simple() Node {
	if p.at_id() {
		node := p.try_multi_assign()
		if p.sc_ok {
			p.sc_ok = false
			return node
		}
	}
	if p.at_id() && p.is_type_start(1) {
		name := p.take_id()
		ptype := p.parse_type()
		if p.at_p(':=') || p.at_p('=') {
			p.pos = p.pos + 1
			return n4('vardecl', nl('lit', name), p.parse_expr(),
				nl('bool', 'false'), nl('lit', ptype))
		}
		return n4('vardecl', nl('lit', name), p.zero_expr(ptype),
			nl('bool', 'false'), nl('lit', ptype))
	}
	if p.at_id() {
		start := p.pos
		target := p.parse_postfix()
		if p.at_p('=') {
			p.pos = p.pos + 1
			return n2('set', target, p.parse_expr())
		}
		p.pos = start
		nxt := p.tok_at(p.pos + 1)
		if nxt.kind == 'id' && is_type_tag(nxt.val) {
			name := p.take_id()
			tag := type_tag_of(p.cur().val)
			p.pos = p.pos + 1
			return n4('vardecl', nl('lit', name), n1('zero', nl('int', str(tag))),
				nl('bool', 'false'), n0('nil'))
		}
		if nxt.kind == 'p' && (nxt.val == ':=' || nxt.val == '=') {
			name := p.take_id()
			decl := p.cur().val == ':='
			p.pos = p.pos + 1
			expr := p.parse_expr()
			if decl {
				return n3('vardecl', nl('lit', name), expr, nl('bool', 'false'))
			}
			return n2('assign', nl('lit', name), expr)
		}
		if nxt.kind == 'p' && (nxt.val == '++' || nxt.val == '--') {
			name := p.take_id()
			mut delta := 1
			if p.cur().val == '--' {
				delta = -1
			}
			p.pos = p.pos + 1
			return n2('inc', nl('lit', name), nl('int', str(delta)))
		}
	}
	return n1('expr', p.parse_expr())
}

pub fn (mut p Parser) is_type_start(offset int) bool {
	return p.type_at(p.pos + offset)
}

pub fn (p Parser) type_at(pos int) bool {
	if pos >= p.toks.len {
		return false
	}
	tok := p.toks[pos]
	if tok.kind == 'id' {
		name := tok.val
		if is_type_tag(name) || p.struct_idx(name) >= 0 || name == 'map' {
			return true
		}
		if p.iface_idx(name) >= 0 || p.alias_of(name) != '' || p.enum_idx(name) >= 0
			|| p.is_sum(name) {
			return true
		}
		if name.len > 0 && name[0] >= 'A' && name[0] <= 'Z' {
			return true
		}
		if p.is_import_alias(name) {
			mut j := pos + 1
			for j + 1 < p.toks.len && p.toks[j].kind == 'p' && p.toks[j].val == '.'
				&& p.toks[j + 1].kind == 'id' {
				j = j + 2
			}
			return j > pos + 1
		}
	}
	if tok.kind == 'kw' && tok.val == 'fn' {
		return true
	}
	if tok.kind == 'p' && (tok.val == '?' || tok.val == '!') {
		return p.type_at(pos + 1)
	}
	if tok.kind == 'p' && tok.val == '[' {
		if pos + 1 < p.toks.len && p.toks[pos + 1].kind == 'p' && p.toks[pos + 1].val == ']' {
			return p.type_at(pos + 2)
		}
		if pos + 2 < p.toks.len && p.toks[pos + 1].kind == 'int'
			&& p.toks[pos + 2].kind == 'p' && p.toks[pos + 2].val == ']' {
			return p.type_at(pos + 3)
		}
	}
	return false
}
// ---------------------------------------------------------------- expressions

pub fn (mut p Parser) parse_expr() Node {
	start := p.token_pos()
	return stamp(p.parse_or(), start)
}

pub fn (mut p Parser) parse_or() Node {
	mut node := p.parse_and()
	for !p.bad && p.at_p('||') {
		p.pos = p.pos + 1
		node = n3('bin', nl('lit', '||'), node, p.parse_and())
	}
	return node
}

pub fn (mut p Parser) parse_and() Node {
	mut node := p.parse_eq()
	for !p.bad && p.at_p('&&') {
		p.pos = p.pos + 1
		node = n3('bin', nl('lit', '&&'), node, p.parse_eq())
	}
	return node
}

pub fn (mut p Parser) parse_eq() Node {
	mut node := p.parse_cmp()
	for !p.bad && (p.at_p('==') || p.at_p('!=')) {
		op := p.cur().val
		p.pos = p.pos + 1
		node = n3('bin', nl('lit', op), node, p.parse_cmp())
	}
	return node
}

pub fn (mut p Parser) parse_cmp() Node {
	mut node := p.parse_shift()
	for !p.bad {
		if !(p.at_p('<') || p.at_p('<=') || p.at_p('>') || p.at_p('>=') || p.at_kw('in')) {
			break
		}
		if p.at_kw('in') {
			p.pos = p.pos + 1
			node = n2('in', node, p.parse_shift())
		} else {
			op := p.cur().val
			p.pos = p.pos + 1
			node = n3('bin', nl('lit', op), node, p.parse_shift())
		}
	}
	return node
}

pub fn (mut p Parser) parse_shift() Node {
	mut node := p.parse_sum()
	for !p.bad && (p.at_p('<<') || p.at_p('>>')) {
		op := p.cur().val
		p.pos = p.pos + 1
		node = n3('bin', nl('lit', op), node, p.parse_sum())
	}
	return node
}

pub fn (mut p Parser) parse_sum() Node {
	mut node := p.parse_mul()
	for !p.bad && (p.at_p('+') || p.at_p('-')) {
		op := p.cur().val
		p.pos = p.pos + 1
		node = n3('bin', nl('lit', op), node, p.parse_mul())
	}
	return node
}

pub fn (mut p Parser) parse_mul() Node {
	mut node := p.parse_unary()
	for !p.bad && (p.at_p('*') || p.at_p('/') || p.at_p('%')) {
		op := p.cur().val
		p.pos = p.pos + 1
		node = n3('bin', nl('lit', op), node, p.parse_unary())
	}
	return node
}

pub fn (mut p Parser) parse_unary() Node {
	if p.at_p('-') || p.at_p('!') {
		op := p.cur().val
		p.pos = p.pos + 1
		return n2('un', nl('lit', op), p.parse_unary())
	}
	return p.parse_postfix()
}

pub fn (mut p Parser) parse_type_expr() string {
	mut parts := []string{}
	parts << p.take_id()
	for !p.bad && p.at_p('.') {
		p.pos = p.pos + 1
		parts << p.take_id()
	}
	return join_str(parts, '.')
}

pub fn expr_type_name(node Node) string {
	if node.tag == 'var' && node.kids.len > 0 {
		return node.kids[0].text
	}
	if node.tag == 'field' && node.kids.len > 1 {
		base := expr_type_name(node.kids[0])
		if base.len > 0 {
			return base + '.' + node.kids[1].text
		}
	}
	return ''
}

pub fn upper_first(text string) bool {
	if text.len == 0 {
		return false
	}
	c := text[0]
	return c >= 'A' && c <= 'Z'
}

pub fn (mut p Parser) generic_struct_literal(base string) string {
	if base.len == 0 {
		return ''
	}
	if !upper_first(last_seg(base, '.')) {
		return ''
	}
	save := p.pos
	p.take_p('[')
	mut args := []string{}
	for !p.bad && !p.at_p(']') {
		args << p.parse_type()
		if p.at_p(',') {
			p.pos = p.pos + 1
		} else if !p.at_p(']') {
			p.fail(', or ]')
		}
	}
	if !p.bad {
		p.take_p(']')
	}
	if p.bad || args.len == 0 || !p.at_p('{') {
		p.restore(save)
		return ''
	}
	return base + '[' + join_str(args, ',') + ']'
}

pub fn (mut p Parser) parse_postfix() Node {
	mut node := p.parse_primary()
	for !p.bad {
		if p.at_kw('is') || p.at_kw('as') {
			op := p.cur().val
			p.pos = p.pos + 1
			node = n2(op, node, nl('lit', p.parse_type_expr()))
		} else if p.at_p('?') || p.at_p('!') {
			op := p.cur().val
			p.pos = p.pos + 1
			node = n2('propagate', node, nl('lit', op))
		} else if p.at_kw('or') {
			p.pos = p.pos + 1
			stmts := p.parse_block()
			if stmts.len == 1 && stmts[0].tag == 'expr' {
				node = n2('orblock', node, stmts[0].kids[0])
			} else {
				node = n2('orblockx', node, nk('list', stmts))
			}
		} else if p.at_p('.') {
			p.pos = p.pos + 1
			name := p.take_id()
			if p.at_p('(') {
				if name == 'push' {
					p.pos = p.pos + 1
					arg := p.parse_expr()
					p.take_p(')')
					node = n2('push', node, arg)
				} else {
					args := p.parse_args()
					node = n3('methodcall', node, nl('lit', name), nk('list', args))
				}
			} else if name == 'len' {
				node = n1('len', node)
			} else {
				node = n2('field', node, nl('lit', name))
			}
		} else if p.at_p('[') {
			generic := p.generic_struct_literal(expr_type_name(node))
			if generic.len > 0 {
				node = n1('var', nl('lit', generic))
				continue
			}
			p.pos = p.pos + 1
			if p.at_p('..') {
				p.pos = p.pos + 1
				start := n1('int', nl('int', '0'))
				mut end := n1('len', node)
				if !p.at_p(']') {
					end = p.parse_expr()
				}
				p.take_p(']')
				node = n3('slice', node, start, end)
			} else {
				first := p.parse_expr()
				if p.at_p('..') {
					p.pos = p.pos + 1
					mut end := n1('len', node)
					if !p.at_p(']') {
						end = p.parse_expr()
					}
					p.take_p(']')
					node = n3('slice', node, first, end)
				} else {
					p.take_p(']')
					node = n2('index', node, first)
				}
			}
		} else if p.at_p('(') {
			args := p.parse_args()
			node = n2('call', node, nk('list', args))
		} else if p.at_p('{') {
			if p.pattern_depth > 0 {
				return node
			}
			stype := expr_type_name(node)
			if !upper_first(last_seg(stype, '.')) {
				return node
			}
			p.pos = p.pos + 1
			mut inits := []Node{}
			mut positional := []Node{}
			nxt := p.tok_at(p.pos + 1)
			named := p.at_p('}') || (p.at_id() && nxt.kind == 'p' && nxt.val == ':')
			for !p.bad && !p.at_p('}') {
				if named {
					fname := p.take_id()
					p.take_p(':')
					inits << n1(fname, p.parse_expr())
				} else {
					positional << p.parse_expr()
				}
				if p.at_p(',') {
					p.pos = p.pos + 1
				}
			}
			p.take_p('}')
			if named {
				node = n2('structlit', nl('lit', stype), nk('list', inits))
			} else {
				node = n2('positionalstructlit', nl('lit', stype), nk('list', positional))
			}
		} else {
			return node
		}
	}
	return node
}

pub fn (mut p Parser) parse_primary() Node {
	tok := p.cur()
	if tok.kind == 'kw' && tok.val == 'match' {
		return p.parse_match(false)
	}
	if tok.kind == 'kw' && tok.val == 'fn' {
		return p.parse_lambda()
	}
	if tok.kind == 'kw' && tok.val == 'unsafe' {
		p.pos = p.pos + 1
		p.uses_unsafe = true
		return n1('unsafe', nk('list', p.parse_block()))
	}
	if tok.kind == 'id' && tok.val == 'map' {
		save := p.pos
		ptype := p.parse_type()
		if !p.bad && p.at_p('{') {
			p.pos = p.pos + 1
			mut pairs := []Node{}
			for !p.bad && !p.at_p('}') {
				key := p.parse_expr()
				p.take_p(':')
				pairs << n2('tuple', key, p.parse_expr())
				if p.at_p(',') {
					p.pos = p.pos + 1
				}
			}
			p.take_p('}')
			if !p.bad {
				return n2('maptyped', nl('lit', ptype), nk('list', pairs))
			}
		}
		p.restore(save)
	}
	if tok.kind == 'int' {
		p.pos = p.pos + 1
		nxt := p.tok_at(p.pos)
		nxt2 := p.tok_at(p.pos + 1)
		if nxt.kind == 'p' && nxt.val == '.' && nxt2.kind == 'int' {
			p.pos = p.pos + 2
			return n3('float', nl('int', tok.val), nl('int', nxt2.val),
				nl('int', str(nxt2.digits)))
		}
		return n1('int', nl('int', tok.val))
	}
	if tok.kind == 'str' {
		p.pos = p.pos + 1
		return n1('str', nl('lit', tok.val))
	}
	if tok.kind == 'istr' {
		p.pos = p.pos + 1
		mut nodes := []Node{}
		mut k := 0
		for k < tok.pkinds.len {
			text := tok.ptexts[k]
			if tok.pkinds[k] == 'lit' {
				nodes << n1('str', nl('lit', text))
			} else {
				mut sub := new_parser(vlex.tokenize(text))
				sub.structs = p.structs
				sub.gstructs = p.gstructs
				sub.ifaces = p.ifaces
				sub.enums = p.enums
				sub.aliases_n = p.aliases_n
				sub.aliases_t = p.aliases_t
				sub.sums_n = p.sums_n
				sub.sums_v = p.sums_v
				sub.consts_n = p.consts_n
				sub.consts_v = p.consts_v
				sub.funcs = p.funcs
				sub.methods = p.methods
				sub.mod = p.mod
				sub.import_aliases = p.import_aliases
				sub.current_tparams = p.current_tparams
				sub.pattern_depth = p.pattern_depth
				node := sub.parse_expr()
				if sub.bad {
					p.fail_raw('interpolation: ' + sub.errtxt)
					return n0('nil')
				}
				if !sub.at_kind('eof') {
					p.fail_raw('interpolation: expected end of expression')
					return n0('nil')
				}
				nodes << node
			}
			k++
		}
		return n1('istr', nk('list', nodes))
	}
	if tok.kind == 'kw' && (tok.val == 'true' || tok.val == 'false' || tok.val == 'none') {
		p.pos = p.pos + 1
		if tok.val == 'none' {
			return n0('none')
		}
		mut flag := 'false'
		if tok.val == 'true' {
			flag = 'true'
		}
		return n1('bool', nl('bool', flag))
	}
	if tok.kind == 'p' && tok.val == '{' {
		p.pos = p.pos + 1
		mut pairs := []Node{}
		for !p.bad && !p.at_p('}') {
			key := p.parse_expr()
			p.take_p(':')
			pairs << n2('tuple', key, p.parse_expr())
			if p.at_p(',') {
				p.pos = p.pos + 1
			}
		}
		p.take_p('}')
		return n1('map', nk('list', pairs))
	}
	if tok.kind == 'p' && tok.val == '[' {
		p.pos = p.pos + 1
		if p.at_p(']') {
			p.pos = p.pos + 1
			save := p.pos
			etype := p.parse_type()
			if !p.bad && p.at_p('{') {
				return n2('typedarray', nl('lit', '[]' + etype),
					nk('list', p.parse_array_items()))
			}
			p.restore(save)
			return n1('array', nk('list', []))
		}
		save := p.pos
		if p.at_int() {
			n := p.take_int()
			if p.at_p(']') {
				p.pos = p.pos + 1
				etype := p.parse_type()
				if !p.bad && p.at_p('{') {
					return n3('fixedarray', nl('int', str(n)), nl('lit', etype),
						nk('list', p.parse_array_items()))
				}
			}
			p.restore(save)
		}
		mut items := []Node{}
		for !p.bad && !p.at_p(']') {
			items << p.parse_expr()
			if p.at_p(',') {
				p.pos = p.pos + 1
			}
		}
		p.take_p(']')
		return n1('array', nk('list', items))
	}
	if tok.kind == 'id' {
		p.pos = p.pos + 1
		name := tok.val
		nxt := p.tok_at(p.pos)
		nxt2 := p.tok_at(p.pos + 1)
		if p.enum_idx(name) >= 0 && nxt.kind == 'p' && nxt.val == '.' && nxt2.kind == 'id' {
			member := nxt2.val
			if !p.enum_has_member(name, member) {
				p.fail_raw('enum ' + name + ' has no member ' + member)
				return n0('nil')
			}
			p.pos = p.pos + 2
			return n2('enumval', nl('lit', name), nl('lit', member))
		}
		if name == 'C' && nxt.kind == 'p' && nxt.val == '.' && nxt2.kind == 'id'
			&& p.tok_at(p.pos + 2).kind == 'p' && p.tok_at(p.pos + 2).val == '(' {
			member := nxt2.val
			p.pos = p.pos + 2
			args := p.parse_args()
			return n2('call', nl('lit', 'C.' + member), nk('list', args))
		}
		if p.is_import_alias(name) && nxt.kind == 'p' && nxt.val == '.' && nxt2.kind == 'id'
			&& p.tok_at(p.pos + 2).kind == 'p' && p.tok_at(p.pos + 2).val == '<' {
			save := p.pos
			member := nxt2.val
			p.pos = p.pos + 2
			node := p.generic_call(name + '.' + member)
			if p.sc_ok {
				p.sc_ok = false
				return node
			}
			p.pos = save
		}
		node := p.generic_call(name)
		if p.sc_ok {
			p.sc_ok = false
			return node
		}
		if p.is_import_alias(name) && nxt.kind == 'p' && nxt.val == '.' && nxt2.kind == 'id'
			&& p.tok_at(p.pos + 2).kind == 'p' && p.tok_at(p.pos + 2).val == '(' {
			member := nxt2.val
			p.pos = p.pos + 2
			args := p.parse_args()
			return n2('call', nl('lit', name + '.' + member), nk('list', args))
		}
		if p.at_p('(') {
			args := p.parse_args()
			return n2('call', nl('lit', name), nk('list', args))
		}
		return n1('var', nl('lit', name))
	}
	if tok.kind == 'p' && tok.val == '(' {
		p.pos = p.pos + 1
		node := p.parse_expr()
		p.take_p(')')
		return node
	}
	p.fail_raw(emsg_unsupported + tok.val)
	return n0('nil')
}

pub fn (mut p Parser) parse_lambda() Node {
	p.take_kw('fn')
	mut explicit := n0('nil')
	mut has_explicit := false
	if p.at_p('[') {
		has_explicit = true
		p.pos = p.pos + 1
		mut names := []Node{}
		for !p.bad && !p.at_p(']') {
			names << nl('lit', p.take_id())
			if p.at_p(',') {
				p.pos = p.pos + 1
			}
		}
		p.take_p(']')
		explicit = nk('list', names)
	}
	p.parse_params()
	if p.bad {
		return n0('nil')
	}
	if p.sc_idx.len > 0 {
		p.fail_raw('lambda cannot have default parameters')
		return n0('nil')
	}
	if p.sc_variadic {
		p.fail_raw('lambda cannot be variadic')
		return n0('nil')
	}
	params := p.sc_params
	ptypes := p.sc_types
	mut ret := ''
	if p.at_id() || p.at_p('[') || p.at_p('?') || p.at_p('!') || p.at_kw('fn') {
		ret = p.parse_type()
	}
	body := p.parse_block()
	mut names := []Node{}
	mut k := 0
	for k < params.len {
		names << nl('lit', params[k])
		k++
	}
	mut types := []Node{}
	k = 0
	for k < ptypes.len {
		types << n1(params[k], nl('lit', ptypes[k]))
		k++
	}
	if !has_explicit {
		explicit = n0('nil')
	}
	return nk('lambda', [nk('list', names), nk('list', types), nl('lit', ret),
		nk('list', body), nk('list', []), explicit])
}

pub fn (mut p Parser) generic_call(name string) Node {
	if !(p.at_p('<') || p.at_p('[')) {
		p.sc_ok = false
		return n0('nil')
	}
	mut close := ']'
	if p.at_p('<') {
		close = '>'
	}
	mut i := p.pos + 1
	mut targs := []string{}
	mut cur := ''
	mut depth := 0
	mut bdepth := 0
	for i < p.toks.len {
		tok := p.toks[i]
		if tok.kind == 'eof' {
			p.sc_ok = false
			return n0('nil')
		}
		if close == ']' && tok.kind == 'p' && tok.val == '[' {
			bdepth = bdepth + 1
			cur = cur + '['
		} else if tok.kind == 'p' && tok.val == '<' {
			depth = depth + 1
			cur = cur + '<'
		} else if close == '>' && tok.kind == 'p' && tok.val == '>' {
			if depth > 0 {
				depth = depth - 1
				cur = cur + '>'
			} else {
				text := cur.trim_space()
				if text.len > 0 {
					targs << text
				}
				if targs.len == 0 || depth != 0 {
					p.sc_ok = false
					return n0('nil')
				}
				nxt := p.tok_at(i + 1)
				if nxt.kind != 'p' || nxt.val != '(' || tok.pos + 1 != nxt.pos {
					p.sc_ok = false
					return n0('nil')
				}
				p.pos = i + 1
				return p.finish_generic_call(name, targs)
			}
		} else if close == ']' && tok.kind == 'p' && tok.val == ']' {
			if bdepth > 0 {
				bdepth = bdepth - 1
				cur = cur + ']'
				i++
				continue
			}
			text := cur.trim_space()
			if text.len > 0 {
				targs << text
			}
			if targs.len == 0 {
				p.sc_ok = false
				return n0('nil')
			}
			nxt := p.tok_at(i + 1)
			if nxt.kind != 'p' || nxt.val != '(' || tok.pos + 1 != nxt.pos {
				p.sc_ok = false
				return n0('nil')
			}
			mut all_ok := true
			for t in targs {
				if !targ_ok(t) {
					all_ok = false
				}
			}
			if !all_ok {
				p.sc_ok = false
				return n0('nil')
			}
			p.pos = i + 1
			return p.finish_generic_call(name, targs)
		} else if tok.kind == 'id' || tok.kind == 'int' {
			cur = cur + tok.val
		} else if tok.kind == 'p' && tok.val == ',' && depth == 0 {
			text := cur.trim_space()
			if text.len > 0 {
				targs << text
			}
			cur = ''
		} else if tok.kind == 'p' && (tok.val == '.' || tok.val == '[' || tok.val == ']') {
			cur = cur + tok.val
		} else {
			p.sc_ok = false
			return n0('nil')
		}
		i++
	}
	p.sc_ok = false
	return n0('nil')
}

pub fn (mut p Parser) finish_generic_call(name string, targs []string) Node {
	args := p.parse_args()
	mut lits := []Node{}
	for t in targs {
		lits << nl('lit', t)
	}
	p.sc_ok = true
	return n3('gcall', nl('lit', name), nk('list', lits), nk('list', args))
}

pub fn (mut p Parser) parse_array_items() []Node {
	p.take_p('{')
	mut items := []Node{}
	for !p.bad && !p.at_p('}') {
		items << p.parse_expr()
		if p.at_p(',') {
			p.pos = p.pos + 1
		}
	}
	p.take_p('}')
	return items
}
// ---------------------------------------------------------------- dump

pub fn pairs_node(names []string, types []string) Node {
	mut kids := []Node{}
	mut k := 0
	for k < names.len {
		mut types_k := ''
		if k < types.len {
			types_k = types[k]
		}
		kids << n2('pair', nl('lit', names[k]), nl('lit', types_k))
		k++
	}
	return nk('pairs', kids)
}

pub fn ptypes_node(names []string, types []string) Node {
	mut kids := []Node{}
	mut k := 0
	for k < names.len {
		mut types_k := ''
		if k < types.len {
			types_k = types[k]
		}
		mut ptype := nl('ptype', names[k])
		ptype.kids << nl('type', types_k)
		kids << ptype
		k++
	}
	return nk('ptypes', kids)
}

pub fn defaults_node(idx []int, vals []Node) Node {
	mut kids := []Node{}
	mut k := 0
	for k < idx.len {
		kids << nl1('default', str(idx[k]), vals[k])
		k++
	}
	return nk('defaults', kids)
}

pub fn flag_node(name string, on bool) Node {
	return nl(name, b2s(on))
}

pub fn b2s(flag bool) string {
	if flag {
		return '1'
	}
	return '0'
}

pub fn sorted_copy(items []string) []string {
	return arrays.sorted_strings(items)
}

pub fn dump_program(p Parser) Node {
	mut prog := n0('program')
	prog.kids << nl('module', p.mod)

	mut imports := n0('imports')
	for entry in p.imports {
		bar := entry.index('|')
		modname := segstr(entry, 0, bar)
		alias := segfrom(entry, bar + 1)
		imports.kids << nl1('import', modname, nl('alias', alias))
	}
	prog.kids << imports

	mut includes := n0('includes')
	for header in p.includes {
		includes.kids << nl('include', header)
	}
	prog.kids << includes

	mut consts := n0('consts')
	for name in sorted_copy(p.consts_n) {
		consts.kids << stamp(nl1('const', name, p.consts_v[idx_of(p.consts_n, name)]),
			p.decl_start('const:' + name))
	}
	prog.kids << consts

	mut aliases := n0('aliases')
	for name in sorted_copy(p.aliases_n) {
		aliases.kids << stamp(nl1('alias', name, nl('type', p.alias_of(name))),
			p.decl_start('alias:' + name))
	}
	prog.kids << aliases

	mut sums := n0('sums')
	for name in sorted_copy(p.sums_n) {
		mut node := nl('sum', name)
		for entry in p.sums_v {
			bar := entry.index('|')
			if segstr(entry, 0, bar) == name {
				node.kids << nl('variant', segfrom(entry, bar + 1))
			}
		}
		sums.kids << node
	}
	prog.kids << sums

	mut enums := n0('enums')
	mut enum_names := []string{}
	for decl in p.enums {
		enum_names << decl.name
	}
	for name in sorted_copy(enum_names) {
		decl := p.enums[p.enum_idx(name)]
		mut node := nl('enum', name)
		mut k := 0
		for k < decl.members.len {
			node.kids << nl1('member', decl.members[k], nl('value', str(decl.values[k])))
			k++
		}
		enums.kids << stamp(node, p.decl_start('enum:' + name))
	}
	prog.kids << enums

	mut structs := n0('structs')
	mut struct_names := []string{}
	for decl in p.structs {
		struct_names << decl.name
	}
	for name in sorted_copy(struct_names) {
		decl := p.structs[p.struct_idx(name)]
		mut node := nl('struct', name)
		node.kids << flag_node('pub', decl.public)
		for field in decl.fields {
			flags := 'pub=' + b2s(field.public) + ' mut=' + b2s(field.mutable) +
				' embed=' + b2s(field.embed)
			node.kids << nl2('field', field.name, nl('type', field.typ), nl('meta', flags))
		}
		structs.kids << stamp(node, p.decl_start('struct:' + name))
	}
	prog.kids << structs

	mut gstructs := n0('gstructs')
	mut gs_names := []string{}
	for decl in p.gstructs {
		gs_names << decl.name
	}
	for name in sorted_copy(gs_names) {
		decl := p.gstructs[p.gstruct_idx(name)]
		mut node := nl('gstruct', name)
		for tp in decl.tparams {
			node.kids << nl('tparam', tp)
		}
		for field in decl.fields {
			node.kids << nl1('field', field.name, nl('type', field.typ))
		}
		gstructs.kids << stamp(node, p.decl_start('gstruct:' + name))
	}
	prog.kids << gstructs

	mut ifaces := n0('ifaces')
	mut iface_names := []string{}
	for decl in p.ifaces {
		iface_names << decl.name
	}
	for name in sorted_copy(iface_names) {
		decl := p.ifaces[p.iface_idx(name)]
		mut node := nl('iface', name)
		for method in decl.methods {
			mut item := nl('method', method.name)
			mut k := 0
			for pname in method.params {
				mut ptype := ''
				if k < method.ptypes.len {
					ptype = method.ptypes[k]
				}
				mut pnode := nl('param', pname)
				pnode.kids << nl('type', ptype)
				item.kids << pnode
				k++
			}
			item.kids << nl('ret', method.ret)
			node.kids << item
		}
		ifaces.kids << stamp(node, p.decl_start('iface:' + name))
	}
	prog.kids << ifaces

	mut fns := n0('fns')
	mut fn_names := []string{}
	for decl in p.funcs {
		fn_names << decl.name
	}
	for name in sorted_copy(fn_names) {
		decl := p.funcs[p.fn_idx(name)]
		mut node := nl('fn', name)
		node.kids << flag_node('pub', decl.public)
		for pname in decl.params {
			node.kids << nl('param', pname)
		}
		node.kids << ptypes_node(decl.params, decl.ptypes)
		node.kids << nl('ret', decl.ret)
		node.kids << defaults_node(decl.default_idx, decl.default_val)
		node.kids << nl('variadic', b2s(decl.variadic))
		mut body := n0('body')
		body.kids << nk('list', decl.body)
		node.kids << body
		fns.kids << stamp(node, p.decl_start('fn:' + name))
	}
	prog.kids << fns

	mut methods := n0('methods')
	mut mkeys := []string{}
	for decl in p.methods {
		mkeys << decl.owner + '\t' + decl.name
	}
	for key in sorted_copy(mkeys) {
		bar := key.index('\t')
		owner := segstr(key, 0, bar)
		mname := segfrom(key, bar + 1)
		decl := p.methods[p.method_idx(owner, mname)]
		mut node := nl('method', decl.name)
		node.kids << nl('owner', decl.owner)
		node.kids << nl('recv', decl.recv)
		node.kids << flag_node('mut', decl.mutable)
		node.kids << flag_node('ptr', decl.pointer)
		node.kids << pairs_node(decl.params, decl.ptypes)
		node.kids << nl('ret', decl.ret)
		node.kids << defaults_node(decl.default_idx, decl.default_val)
		node.kids << nl('variadic', b2s(decl.variadic))
		mut body := n0('body')
		body.kids << nk('list', decl.body)
		node.kids << body
		methods.kids << stamp(node, p.decl_start('method:' + owner + '.' + mname))
	}
	prog.kids << methods

	mut gmethods := n0('gmethods')
	mut gkeys := []string{}
	for decl in p.gmethods {
		gkeys << decl.owner + '\t' + decl.name
	}
	for key in sorted_copy(gkeys) {
		bar := key.index('\t')
		owner := segstr(key, 0, bar)
		mname := segfrom(key, bar + 1)
		decl := p.gmethods[p.gmethod_idx(owner, mname)]
		mut node := nl('gmethod', decl.name)
		node.kids << nl('owner', decl.owner)
		node.kids << nl('recv', decl.recv)
		node.kids << flag_node('mut', decl.mutable)
		node.kids << flag_node('ptr', decl.pointer)
		node.kids << pairs_node(decl.params, decl.ptypes)
		node.kids << nl('ret', decl.ret)
		mut body := n0('body')
		body.kids << nk('list', decl.body)
		node.kids << body
		gmethods.kids << stamp(node, p.decl_start('method:' + owner + '.' + mname))
	}
	prog.kids << gmethods

	mut gfns := n0('gfns')
	mut gfn_names := []string{}
	for decl in p.gfns {
		gfn_names << decl.name
	}
	for name in sorted_copy(gfn_names) {
		decl := p.gfns[p.gfn_idx(name)]
		mut node := nl('gfn', name)
		for tp in decl.tparams {
			node.kids << nl('tparam', tp)
		}
		node.kids << pairs_node(decl.params, decl.ptypes)
		node.kids << nl('ret', decl.ret)
		mut body := n0('body')
		body.kids << nk('list', decl.body)
		node.kids << body
		gfns.kids << stamp(node, p.decl_start('gfn:' + name))
	}
	prog.kids << gfns

	return prog
}

// ---------------------------------------------------------------- printing

pub fn emit_node(node Node, depth int) string {
	mut prefix := ''
	mut k := 0
	for k < depth {
		prefix = prefix + '  '
		k++
	}
	mut out := ''
	if node.has {
		out = prefix + node.tag + ' ' + vlex.escape_text(node.text)
	} else {
		out = prefix + node.tag
	}
	for kid in node.kids {
		out = out + '\n' + emit_node(kid, depth + 1)
	}
	return out
}
