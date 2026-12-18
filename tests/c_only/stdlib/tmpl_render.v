// tmpl：解析一次、渲染多次；全部脱网，数据是 json.Value。
import json
import tmpl

fn data() json.Value {
	text := '{"name":"<b>Ada</b>","role":"admin","items":[{"t":"one","n":1},{"t":"two","n":2}],"empty":[],"user":{"city":"Xi\\u0027an","vip":true}}'
	v, _e := json.parse(text)
	return v
}

fn show(label string, out string, err string) {
	if err != '' {
		println(label + ' ERR ' + err)
		return
	}
	println(label + ' [' + out + ']')
}

fn main() {
	d := data()

	// 文本 + 转义
	t1, e1 := tmpl.parse('t1', '<p>@name</p>')
	r1, er1 := tmpl.render(t1, d)
	show('escape', r1, er1)
	show('parse1', e1, '')

	// @{} 花括号写法、raw、@@ 字面量
	t2, _e2 := tmpl.parse('t2', '@{user.city}|@raw name|@@hi')
	r2, _r2e := tmpl.render(t2, d)
	println('raw [' + r2 + ']')

	// if / else if / else
	t3, _e3 := tmpl.parse('t3', '@if role == "admin" {A}@else if role == "user" {U}@else {N}')
	r3, _r3e := tmpl.render(t3, d)
	println('ifchain [' + r3 + ']')

	// 取反与真假（空数组为假）
	t4, _e4 := tmpl.parse('t4', '@if !empty {none}@if empty {empty}@if user.vip {vip}')
	r4, _r4e := tmpl.render(t4, d)
	println('bool [' + r4 + ']')

	// `}` 与 `@else` 之间可以有空白（空格、换行都行）
	t4b, _e4b := tmpl.parse('t4b', '@if role == "guest" {G} @else {not-guest}')
	r4b, _r4be := tmpl.render(t4b, d)
	println('else_space [' + r4b + ']')
	// 后面不是 `@else` 时，`}` 之后那段空白必须原样留在正文里
	t4c, _e4c := tmpl.parse('t4c', '@if user.vip {V}  tail')
	r4c, _r4ce := tmpl.render(t4c, d)
	println('space_kept [' + r4c + ']')

	// 循环 + 内层字段 + 循环变量遮蔽
	t5, _e5 := tmpl.parse('t5', '@for it in items {<li>@it.t=@it.n</li>}')
	r5, _r5e := tmpl.render(t5, d)
	println('for [' + r5 + ']')

	// 数组下标
	t6, _e6 := tmpl.parse('t6', '@items.0.t/@items.1.n/@items.9.t')
	r6, _r6e := tmpl.render(t6, d)
	println('index [' + r6 + ']')

	// include + layout(@content)
	mut set := tmpl.new_set()
	ie := set.add('row', '<li>@it.t</li>')
	println('add_row error=[' + ie + ']')
	println('names=' + '${set.names().len}' + ':' + set.names()[0])
	le := set.add('list', '<ul>@for it in items {@include "row"}</ul>')
	println('add_list error=[' + le + ']')
	body, be := tmpl.render_named(set, 'list', d)
	show('include', body, be)

	pe := set.add('page', '<html><body>@content</body></html>')
	println('add_page error=[' + pe + ']')
	page, perr := tmpl.render_layout(set, 'page', 'list', d)
	show('layout', page, perr)

	// 错误路径
	_bad, bad_err := tmpl.parse('bad', '@if role {x')
	println('unclosed [' + bad_err + ']')
	// 顶层 `}` 当普通文本（模板里有内联 CSS/JS 时需要这种宽容）
	stray, stray_err := tmpl.parse('stray', 'x}y')
	sr, _sre := tmpl.render(stray, d)
	println('stray [' + stray_err + '][' + sr + ']')
	_else, else_err := tmpl.parse('else', '@else {x}')
	println('else [' + else_err + ']')
	_for, for_err := tmpl.parse('for', '@for in items {x}')
	println('badfor [' + for_err + ']')
	_inc, inc_err := tmpl.parse('inc', '@include nope {x}')
	println('badinclude [' + inc_err + ']')
	_, missing_err := tmpl.render_named(set, 'nope', d)
	println('missing [' + missing_err + ']')
	t9, _e9 := tmpl.parse('t9', '@include "ghost"')
	_, ghost_err := tmpl.render_with(t9, set, d)
	println('ghost [' + ghost_err + ']')

	// 缺键渲染成空串，不报错
	t10, _e10 := tmpl.parse('t10', '[@nope.deeper]')
	r10, _r10e := tmpl.render(t10, d)
	println('missing_key [' + r10 + ']')

	// 大模板：500 行循环，验证解析一次渲染多次
	big, _be2 := tmpl.parse('big', '@for it in items {<tr><td>@it.t</td><td>@it.n</td></tr>}')
	mut acc := ''
	mut k := 0
	for k < 20 {
		one, _oe := tmpl.render(big, d)
		acc = acc + one
		k = k + 1
	}
	println('big len=' + '${acc.len}')
}
