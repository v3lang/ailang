// `tmpl`：极小的 HTML 模板引擎（P5 第二项）。
//
// 模板**解析一次**得到节点树，之后每次渲染只走树；数据是一棵 `json.Value`
// （`json.parse` 直接喂进来），所以不需要反射，也不需要给每个页面写结构体。
//
// 语法（`@` 开头，`@@` 输出一个字面量 `@`）：
//   - `@name` / `@{a.b.0}`   取值并按 HTML 转义输出
//   - `@raw name`            取值原样输出（可信内容才用）
//   - `@if 条件 { ... } @else if 条件 { ... } @else { ... }`
//       条件：`path`、`!path`、`path == "字面量"`、`path != "字面量"`
//       （真假按 JSON 语义：false/0/空串/空数组/空对象/null 为假）
//   - `@for item in items { ... }`   数组逐项，循环体内 `item` 覆盖外层同名变量
//   - `@include "name"`      插入另一个模板（渲染期解析，深度上限 16 层）
//   - `@content`             布局占位，由 `render_layout` 填充
//
// 不做：函数调用、算术、属性过滤、模板继承链（布局只有一层 `@content`）。
//
// 实现约定：本子集的**方法不支持多返回值**，所以解析器的错误放在 `Parser.err`
// 字段里，调用方每次调用后检查；渲染入口因此是自由函数（`render` 等）。
module tmpl

import json
import os
import strings

// 节点种类。
pub const n_text = 0
pub const n_expr = 1
pub const n_raw = 2
pub const n_if = 3
pub const n_for = 4
pub const n_include = 5
pub const n_content = 6

// 条件里的比较方式。
pub const cmp_none = 0
pub const cmp_eq = 1
pub const cmp_ne = 2

const max_include_depth = 16

// 一个模板节点。`kind` 决定其余字段的含义：
// text → `text`；expr/raw → `text`（路径）；if → `text`/`neg`/`cmp`/`rhs` + `kids`/`els`；
// for → `name`（循环变量）+ `text`（路径）+ `kids`；include → `text`（模板名）。
pub struct Node {
pub mut:
	kind int
	text string
	name string
	neg  bool
	cmp  int
	rhs  string
	kids []Node
	els  []Node
}

// 解析好的模板。
pub struct Template {
pub mut:
	name  string
	nodes []Node
}

// 名字 → 模板的注册表，`@include` 与布局都在这里查。
pub struct Named {
pub mut:
	name string
	t    Template
}

pub struct Set {
pub mut:
	items []Named
}

// ---- 入口 ----

pub fn new_set() Set {
	return Set{}
}

// parse 解析模板源码。第二个返回值是空串表示成功。
pub fn parse(name string, src string) (Template, string) {
	mut p := Parser{
		src: src
		i:   0
	}
	nodes := p.block(false)
	if p.err != '' {
		return Template{}, p.err
	}
	if p.i < p.src.len {
		return Template{}, fill(msg_extra_brace, 'pos', '${p.i}')
	}
	return Template{
		name:  name
		nodes: nodes
	}, ''
}

// parse_file 读文件再解析；读不到就报 `msg_no_file`。
pub fn parse_file(name string, path string) (Template, string) {
	if !os.exists(path) {
		return Template{}, fill(msg_no_file, 'path', path)
	}
	t, err := parse(name, os.read_file(path))
	return t, err
}

// add 往注册表里加模板；同名覆盖。
pub fn (mut s Set) add(name string, src string) string {
	t, err := parse(name, src)
	if err != '' {
		return err
	}
	s.put(name, t)
	return ''
}

pub fn (mut s Set) add_file(name string, path string) string {
	t, err := parse_file(name, path)
	if err != '' {
		return err
	}
	s.put(name, t)
	return ''
}

fn (mut s Set) put(name string, t Template) {
	mut items := []Named{}
	mut done := false
	for it in s.items {
		if it.name == name {
			items << Named{
				name: name
				t:    t
			}
			done = true
		} else {
			items << it
		}
	}
	if !done {
		items << Named{
			name: name
			t:    t
		}
	}
	s.items = items
}

// ---- 渲染 ----
//
// 全是自由函数而不是方法：方法不支持多返回值，而渲染要同时给出结果与错误。

// render 用一棵 JSON 数据渲染模板（没有 `@include` 时够用）。
pub fn render(t Template, data json.Value) (string, string) {
	out, err := render_with(t, new_set(), data)
	return out, err
}

pub fn render_with(t Template, set Set, data json.Value) (string, string) {
	binds := []Binding{}
	out, err := render_nodes(t.nodes, binds, data, set, 0, '')
	return out, err
}

// render_named 按名字渲染注册表里的模板。
pub fn render_named(s Set, name string, data json.Value) (string, string) {
	t, found := find(s, name)
	if !found {
		return '', fill(msg_unknown_template, 'name', name)
	}
	binds := []Binding{}
	out, err := render_nodes(t.nodes, binds, data, s, 0, '')
	return out, err
}

// render_layout 先渲染正文，再把它填进布局里的 `@content`。
pub fn render_layout(s Set, layout string, name string, data json.Value) (string, string) {
	body, err := render_named(s, name, data)
	if err != '' {
		return '', err
	}
	t, found := find(s, layout)
	if !found {
		return '', fill(msg_unknown_template, 'name', layout)
	}
	binds := []Binding{}
	out, err2 := render_nodes(t.nodes, binds, data, s, 0, body)
	return out, err2
}

pub fn find(s Set, name string) (Template, bool) {
	mut i := 0
	for i < s.items.len {
		if s.items[i].name == name {
			return s.items[i].t, true
		}
		i = i + 1
	}
	return Template{}, false
}

pub fn (s Set) names() []string {
	mut out := []string{}
	for it in s.items {
		out << it.name
	}
	return out
}

// ---- 转义 ----

// escape_html 转义 `& < > " '`，够挡住最常见的一类注入。
pub fn escape_html(s string) string {
	mut out := s
	out = strings.replace(out, '&', '&amp;')
	out = strings.replace(out, '<', '&lt;')
	out = strings.replace(out, '>', '&gt;')
	out = strings.replace(out, '"', '&quot;')
	out = strings.replace(out, "'", '&#39;')
	return out
}

// ---- 解析器 ----

struct Parser {
mut:
	src string
	i   int
	err string
}

fn (mut p Parser) fail(text string) {
	if p.err == '' {
		p.err = text
	}
}

// rest 是 `src[i..]` 的替身（切片不支持省略右端）。
fn (p Parser) rest() string {
	if p.i >= p.src.len {
		return ''
	}
	return p.src[p.i..p.src.len]
}

fn (p Parser) peek() string {
	if p.i >= p.src.len {
		return ''
	}
	return p.src[p.i..p.i + 1]
}

fn (mut p Parser) block(in_block bool) []Node {
	mut out := []Node{}
	for p.i < p.src.len {
		if p.err != '' {
			return out
		}
		ch := p.peek()
		if ch == '@' {
			if p.rest().starts_with('@@') {
				out << Node{
					kind: n_text
					text: '@'
				}
				p.i = p.i + 2
				continue
			}
			if p.rest().starts_with('@if ') {
				p.i = p.i + 3
				node := p.if_body()
				if p.err == '' {
					out << node
				}
				continue
			}
			if p.rest().starts_with('@for ') {
				p.i = p.i + 4
				node := p.for_body()
				if p.err == '' {
					out << node
				}
				continue
			}
			if p.rest().starts_with('@include ') {
				p.i = p.i + 8
				node := p.include_body()
				if p.err == '' {
					out << node
				}
				continue
			}
			if p.rest().starts_with('@raw ') {
				p.i = p.i + 4
				p.skip_spaces()
				path := p.read_path()
				if path == '' {
					p.fail(msg_unknown_directive)
					return out
				}
				out << Node{
					kind: n_raw
					text: path
				}
				continue
			}
			if p.rest().starts_with('@raw{') {
				p.i = p.i + 4
				inner := p.brace_body()
				if p.err == '' {
					out << Node{
						kind: n_raw
						text: inner
					}
				}
				continue
			}
			if p.rest().starts_with('@content') {
				p.i = p.i + 8
				out << Node{
					kind: n_content
				}
				continue
			}
			if p.rest().starts_with('@else') {
				if in_block {
					return out
				}
				p.fail(msg_unexpected_else)
				return out
			}
			if p.i + 1 < p.src.len && p.src[p.i + 1..p.i + 2] == '{' {
				p.i = p.i + 1
				inner := p.brace_body()
				if p.err == '' {
					out << Node{
						kind: n_expr
						text: inner
					}
				}
				continue
			}
			p.i = p.i + 1
			path := p.read_path()
			if path == '' {
				p.fail(fill(msg_unknown_directive, 'name', '@'))
				return out
			}
			out << Node{
				kind: n_expr
				text: path
			}
			continue
		}
		if ch == '}' && in_block {
			p.i = p.i + 1
			return out
		}
		next := next_special(p.src, p.i, in_block)
		out << Node{
			kind: n_text
			text: p.src[p.i..next]
		}
		p.i = next
	}
	if in_block {
		p.fail(fill(msg_unclosed_brace, 'pos', '${p.i}'))
	}
	return out
}

// 当前位置在 `if` 之后、条件之前。
fn (mut p Parser) if_body() Node {
	raw := p.until_brace()
	if p.err != '' {
		return Node{}
	}
	mut node := parse_cond(raw)
	if p.err != '' {
		return Node{}
	}
	if p.i >= p.src.len {
		p.fail(msg_bad_if)
		return Node{}
	}
	p.i = p.i + 1
	body := p.block(true)
	if p.err != '' {
		return Node{}
	}
	node.kind = n_if
	node.kids = body
	// `}` 与 `@else` 之间允许空白：模板里写成 `} @else {`、或换行后再写 `@else` 都很自然。
	// 不是 `@else` 就把位置还原，让那段空白照旧作为正文输出。
	mark := p.i
	p.skip_spaces()
	if p.rest().starts_with('@else') {
		p.i = p.i + 5
		p.skip_spaces()
		if p.rest().starts_with('if ') {
			p.i = p.i + 3
			inner := p.if_body()
			if p.err != '' {
				return Node{}
			}
			node.els = [inner]
			return node
		}
		if p.peek() != '{' {
			p.fail(msg_bad_if)
			return Node{}
		}
		p.i = p.i + 1
		alt := p.block(true)
		if p.err != '' {
			return Node{}
		}
		node.els = alt
	} else {
		p.i = mark
	}
	return node
}

fn (mut p Parser) for_body() Node {
	p.skip_spaces()
	name := p.read_ident()
	if name == '' {
		p.fail(msg_bad_for)
		return Node{}
	}
	p.skip_spaces()
	if !p.rest().starts_with('in ') {
		p.fail(msg_bad_for)
		return Node{}
	}
	p.i = p.i + 3
	p.skip_spaces()
	path := p.read_path()
	if path == '' {
		p.fail(msg_bad_for)
		return Node{}
	}
	p.skip_spaces()
	if p.peek() != '{' {
		p.fail(msg_bad_for)
		return Node{}
	}
	p.i = p.i + 1
	body := p.block(true)
	if p.err != '' {
		return Node{}
	}
	return Node{
		kind: n_for
		text: path
		name: name
		kids: body
	}
}

fn (mut p Parser) include_body() Node {
	p.skip_spaces()
	if p.peek() != '"' {
		p.fail(msg_bad_include)
		return Node{}
	}
	p.i = p.i + 1
	start := p.i
	mut name := ''
	for p.i < p.src.len {
		if p.peek() == '"' {
			name = p.src[start..p.i]
			p.i = p.i + 1
			break
		}
		p.i = p.i + 1
	}
	if name == '' {
		p.fail(msg_bad_include)
		return Node{}
	}
	return Node{
		kind: n_include
		text: name
	}
}

// 读到 `{` 为止（跳过成对引号内的内容），返回条件原文并把 `i` 停在 `{`。
fn (mut p Parser) until_brace() string {
	start := p.i
	mut quote := ''
	for p.i < p.src.len {
		ch := p.peek()
		if quote != '' {
			if ch == quote {
				quote = ''
			}
			p.i = p.i + 1
			continue
		}
		if ch == '"' || ch == "'" {
			quote = ch
			p.i = p.i + 1
			continue
		}
		if ch == '{' {
			return strings.trim_space(p.src[start..p.i])
		}
		p.i = p.i + 1
	}
	p.fail(fill(msg_unclosed_brace, 'pos', '${start}'))
	return ''
}

// 读 `{` 与配对的 `}` 之间的内容（`@{...}` 与 `@raw{...}` 用）。
fn (mut p Parser) brace_body() string {
	if p.peek() != '{' {
		p.fail(fill(msg_unclosed_brace, 'pos', '${p.i}'))
		return ''
	}
	p.i = p.i + 1
	start := p.i
	for p.i < p.src.len {
		if p.peek() == '}' {
			text := strings.trim_space(p.src[start..p.i])
			p.i = p.i + 1
			return text
		}
		p.i = p.i + 1
	}
	p.fail(fill(msg_unclosed_brace, 'pos', '${start}'))
	return ''
}

fn (mut p Parser) read_path() string {
	start := p.i
	for p.i < p.src.len {
		if is_path_byte(p.peek()) {
			p.i = p.i + 1
		} else {
			break
		}
	}
	return p.src[start..p.i]
}

fn (mut p Parser) read_ident() string {
	start := p.i
	for p.i < p.src.len {
		if is_ident_byte(p.peek()) {
			p.i = p.i + 1
		} else {
			break
		}
	}
	return p.src[start..p.i]
}

fn (mut p Parser) skip_spaces() {
	for p.i < p.src.len {
		ch := p.peek()
		if ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r' {
			p.i = p.i + 1
		} else {
			break
		}
	}
}

fn is_ident_byte(ch string) bool {
	if ch >= 'a' && ch <= 'z' {
		return true
	}
	if ch >= 'A' && ch <= 'Z' {
		return true
	}
	if ch >= '0' && ch <= '9' {
		return true
	}
	return ch == '_'
}

fn is_path_byte(ch string) bool {
	return is_ident_byte(ch) || ch == '.' || ch == '$'
}

// 从 `from` 往后找下一个 `@`（或 `}`，进入块内时）。
fn next_special(src string, from int, stop_brace bool) int {
	mut i := from
	for i < src.len {
		ch := src[i..i + 1]
		if ch == '@' {
			return i
		}
		if stop_brace && ch == '}' {
			return i
		}
		i = i + 1
	}
	return src.len
}

// 条件：`path`、`!path`、`path == 字面量`、`path != 字面量`。
// 错误也走 `p.err`（这里传的是解析器本身，失败时返回零值节点）。
fn parse_cond(raw string) Node {
	mut text := strings.trim_space(raw)
	mut neg := false
	if text.starts_with('!') {
		neg = true
		text = strings.trim_space(text[1..text.len])
	}
	mut node := Node{
		kind: n_if
		neg:  neg
	}
	eq := strings.index_of(text, ' == ')
	ne := strings.index_of(text, ' != ')
	if eq >= 0 {
		node.cmp = cmp_eq
		node.text = strings.trim_space(text[0..eq])
		node.rhs = literal_text(strings.trim_space(text[eq + 4..text.len]))
	} else if ne >= 0 {
		node.cmp = cmp_ne
		node.text = strings.trim_space(text[0..ne])
		node.rhs = literal_text(strings.trim_space(text[ne + 4..text.len]))
	} else {
		node.text = text
	}
	return node
}

// `"abc"` / `'abc'` 去掉引号；裸值按字面量原样用。
fn literal_text(raw string) string {
	if raw.len >= 2 {
		first := raw[0..1]
		if (first == '"' || first == "'") && raw[raw.len - 1..raw.len] == first {
			return raw[1..raw.len - 1]
		}
	}
	return raw
}

// ---- 渲染 ----

struct Binding {
	name string
	val  json.Value
}

fn render_nodes(nodes []Node, binds []Binding, data json.Value, set Set, depth int, content string) (string, string) {
	mut out := strings.new_builder(256)
	for n in nodes {
		if n.kind == n_text {
			out.write_string(n.text)
		} else if n.kind == n_expr {
			v := resolve(n.text, binds, data)
			out.write_string(escape_html(value_text(v)))
		} else if n.kind == n_raw {
			v := resolve(n.text, binds, data)
			out.write_string(value_text(v))
		} else if n.kind == n_if {
			if cond_true(n, binds, data) {
				body, err := render_nodes(n.kids, binds, data, set, depth, content)
				if err != '' {
					return '', err
				}
				out.write_string(body)
			} else if n.els.len > 0 {
				body, err := render_nodes(n.els, binds, data, set, depth, content)
				if err != '' {
					return '', err
				}
				out.write_string(body)
			}
		} else if n.kind == n_for {
			v := resolve(n.text, binds, data)
			if v.kind == json.kind_array {
				mut i := 0
				for i < v.len() {
					mut inner := binds
					inner << Binding{
						name: n.name
						val:  v.at(i)
					}
					body, err := render_nodes(n.kids, inner, data, set, depth, content)
					if err != '' {
						return '', err
					}
					out.write_string(body)
					i = i + 1
				}
			}
		} else if n.kind == n_include {
			if depth + 1 > max_include_depth {
				return '', fill(msg_include_too_deep, 'depth', '${max_include_depth}')
			}
			t, found := find(set, n.text)
			if !found {
				return '', fill(msg_unknown_template, 'name', n.text)
			}
			body, err := render_nodes(t.nodes, binds, data, set, depth + 1, content)
			if err != '' {
				return '', err
			}
			out.write_string(body)
		} else if n.kind == n_content {
			out.write_string(content)
		}
	}
	return out.str(), ''
}

fn cond_true(n Node, binds []Binding, data json.Value) bool {
	v := resolve(n.text, binds, data)
	mut ok := truthy(v)
	if n.cmp == cmp_eq {
		ok = value_text(v) == n.rhs
	} else if n.cmp == cmp_ne {
		ok = value_text(v) != n.rhs
	}
	if n.neg {
		return !ok
	}
	return ok
}

// JSON 语义的真假：false / 0 / 空串 / 空数组 / 空对象 / null 为假。
fn truthy(v json.Value) bool {
	if v.kind == json.kind_null {
		return false
	}
	if v.kind == json.kind_bool {
		return v.as_bool()
	}
	if v.kind == json.kind_number {
		if v.is_int {
			return v.as_int() != 0
		}
		return v.as_float() != 0.0
	}
	if v.kind == json.kind_string {
		return v.as_string().len > 0
	}
	if v.kind == json.kind_array || v.kind == json.kind_object {
		return v.len() > 0
	}
	return false
}

// 渲染用的文本：字符串去引号，null 空串，数组/对象走 JSON 文本。
pub fn value_text(v json.Value) string {
	if v.kind == json.kind_null {
		return ''
	}
	if v.kind == json.kind_string {
		return v.as_string()
	}
	if v.kind == json.kind_bool {
		if v.as_bool() {
			return 'true'
		}
		return 'false'
	}
	return v.str()
}

// 路径解析：先看循环变量（内层覆盖外层），再落到数据根；缺键给 null。
fn resolve(path string, binds []Binding, data json.Value) json.Value {
	p := strings.trim_space(path)
	if p == '' {
		return json.nullv()
	}
	segs := strings.split(p, '.')
	mut start := 0
	mut cur := json.nullv()
	mut i := binds.len - 1
	for i >= 0 {
		if binds[i].name == segs[0] {
			cur = binds[i].val
			start = 1
			break
		}
		i = i - 1
	}
	return walk(cur, segs, start, data)
}

fn walk(cur json.Value, segs []string, from int, data json.Value) json.Value {
	mut v := cur
	mut i := from
	if i == 0 {
		v = data
	}
	for i < segs.len {
		seg := segs[i]
		if v.kind == json.kind_object {
			v = v.get(seg)
		} else if v.kind == json.kind_array {
			idx, ok := to_index(seg)
			if !ok || idx < 0 || idx >= v.len() {
				return json.nullv()
			}
			v = v.at(idx)
		} else {
			return json.nullv()
		}
		i = i + 1
	}
	return v
}

fn to_index(s string) (int, bool) {
	if s.len == 0 {
		return 0, false
	}
	mut n := 0
	mut i := 0
	for i < s.len {
		cb := strings.byte_at(s, i)
		if cb < 48 || cb > 57 {
			return 0, false
		}
		n = n * 10 + (cb - 48)
		i = i + 1
	}
	return n, true
}
