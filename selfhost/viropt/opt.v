// selfhost/viropt -- 自举编译器的中端常量折叠。
//
// 口径对齐 `vlib/compiler/viropt.py`，但规则更保守，只做**确定安全**的那一档：
//
//   1. 整数字面量之间的 `+ - * / %` 与六个比较；两侧都必须在 32 位范围内，
//      结果也必须在 32 位范围内，否则不折（避免溢出语义和 Python 侧不一致）。
//      除零、`INT_MIN / -1`、`INT_MIN % -1` 一律不折。
//   2. 布尔字面量之间的 `&& || == !=`，以及一元的 `!`。
//   3. 一元 `-` 作用于整数字面量。
//   4. 语句级常量传播：`x := 5` / `x = 5` 之后，用 `x` 的地方直接换成字面量；
//      `x++`/`if`/循环/`set` 之类会让环境失效，绝不做跨控制流推断。
//      另外，**函数体内只要出现过对 `x` 的重新赋值（`=`、`++`、`x.f = ...`），
//      就完全不传播 `x`**：`mut i := 1` + `for i < n` 这种写法里，把 `i` 换成
//      `1` 会把循环条件焊成常量，产物直接死循环越界（S3 踩过这个坑）。
//   5. `if` 的条件折成字面量后剪掉不可达分支，`return/break/continue` 之后的
//      同层语句直接删除。
//
// 字符串拼接、`len("abc")` 这些 Python 侧会折的规则这里**故意不做**：字符串
// 折叠要先反解转义再重新转义，风险高、收益低。
module viropt

import vparse

// 折叠的整数边界：只处理 32 位安全范围，结果也在范围内才折。
const i32_max = 2147483647
const i32_min = -2147483647 - 1

// Stats 是本次折叠的计数，`-O` 打开时打到 stderr，便于和 Python 侧对表。
pub struct Stats {
pub mut:
	folded      int
	propagated  int
	pruned      int
	unreachable int
}

struct Opt {
mut:
	// env 记录“名字 -> 字面量文本”，编码成 `i123` / `btrue`：子集里
	// `map[string]vparse.Node` 这种限定类型进 map 会踩到模块名解析的坑。
	env         map[string]string
	// frozen 是“函数体内被重新赋值过”的名字集合，这些名字永不传播。
	frozen      map[string]bool
	folded      int
	propagated  int
	pruned      int
	unreachable int
}

fn new_opt() Opt {
	return Opt{
		env: map[string]string{}
		frozen: map[string]bool{}
	}
}

// collect_assigned 扫一遍函数体，记下所有被再次赋值的名字：`x = ...`、
// `x++`/`x--`、以及字段赋值 `x.f = ...` 的基名。返回集合（子集里没有 mut 形参，
// 所以按返回值合并）。
fn collect_assigned(list []vparse.Node) map[string]bool {
	mut names := map[string]bool{}
	for s in list {
		tag := s.tag
		if tag == 'assign' || tag == 'inc' {
			// 解析器把目标写成 `lit` 叶子（vardecl 的 `:=` 也是），表达式位置才是 `var`。
			if s.kids.len > 0 && (s.kids[0].tag == 'var' || s.kids[0].tag == 'lit') {
				names[lit_text(s.kids[0])] = true
			}
		} else if tag == 'set' {
			// 普通赋值 `x = ...` 和字段赋值 `x.f = ...` 都是 `set` 节点。
			if s.kids.len > 0 {
				target := s.kids[0]
				if target.tag == 'var' || target.tag == 'lit' {
					names[lit_text(target)] = true
				} else if target.tag == 'field' && target.kids.len > 0 {
					base := target.kids[0]
					if base.tag == 'var' || base.tag == 'lit' {
						names[lit_text(base)] = true
					}
				}
			}
		}
		for k in s.kids {
			if k.tag == 'list' || k.tag == 'block' {
				sub := collect_assigned(k.kids)
				for key, val in sub {
					names[key] = val
				}
			}
		}
	}
	return names
}

// new_opt_for 给一个函数体建折叠器：先算出不可传播的名字集合。
fn new_opt_for(body []vparse.Node) Opt {
	return Opt{
		env: map[string]string{}
		frozen: collect_assigned(body)
	}
}

fn lit_text(n vparse.Node) string {
	if n.kids.len == 0 {
		return n.text
	}
	return n.kids[0].text
}

fn is_int(n vparse.Node) bool {
	return n.tag == 'int'
}

fn is_bool(n vparse.Node) bool {
	return n.tag == 'bool'
}

fn bool_val(n vparse.Node) bool {
	return lit_text(n) == 'true'
}

fn int_val(n vparse.Node) int {
	return vparse.str_int(lit_text(n))
}

fn mk_int(v int) vparse.Node {
	return vparse.n1('int', vparse.nl('int', str(v)))
}

fn mk_bool(b bool) vparse.Node {
	if b {
		return vparse.n1('bool', vparse.nl('bool', 'true'))
	}
	return vparse.n1('bool', vparse.nl('bool', 'false'))
}

// enc / dec 是常量环境的编码：`i` 前缀整数，`b` 前缀布尔。
fn enc(n vparse.Node) string {
	if is_int(n) {
		return 'i' + lit_text(n)
	}
	return 'b' + lit_text(n)
}

fn dec(v string) vparse.Node {
	if v.starts_with('i') {
		return mk_int(vparse.str_int(v[1..v.len]))
	}
	return mk_bool(v[1..v.len] == 'true')
}

fn small(v int) bool {
	return v >= i32_min && v <= i32_max
}

// forget 重建去掉某个名字的常量环境：子集里没有 map.delete。
fn forget(env map[string]string, name string) map[string]string {
	mut out := map[string]string{}
	for k, v in env {
		if k != name {
			out[k] = v
		}
	}
	return out
}

fn (mut o Opt) clear_env() {
	o.env = map[string]string{}
}

// ---------------------------------------------------------------- 表达式

fn (mut o Opt) expr(n vparse.Node) vparse.Node {
	tag := n.tag
	if tag == 'var' {
		name := lit_text(n)
		if name in o.env && !(name in o.frozen) {
			o.propagated = o.propagated + 1
			return dec(o.env[name])
		}
		return n
	}
	if tag == 'bin' {
		return o.bin(n)
	}
	if tag == 'un' {
		return o.un(n)
	}
	rebuildable := tag == 'call' || tag == 'methodcall' || tag == 'index' || tag == 'slice' || tag == 'field' || tag == 'len' || tag == 'array' || tag == 'map' || tag == 'maptyped' || tag == 'structlit' || tag == 'mtuple'
	if rebuildable {
		return o.rebuild(n)
	}
	return n
}

// rebuild 只重写“表达式位置”的子节点：`lit` 叶子（名字、操作符）原样保留，
// `list` 逐项处理，其余按表达式递归。
fn (mut o Opt) rebuild(n vparse.Node) vparse.Node {
	mut kids := []vparse.Node{}
	mut changed := false
	for k in n.kids {
		if k.tag == 'lit' {
			kids << k
			continue
		}
		if k.tag == 'list' {
			mut items := []vparse.Node{}
			for it in k.kids {
				items << o.expr(it)
			}
			kids << vparse.nk('list', items)
			continue
		}
		e := o.expr(k)
		kids << e
		if e.tag != k.tag || e.text != k.text {
			changed = true
		}
	}
	if !changed {
		return n
	}
	return vparse.Node{tag: n.tag, text: n.text, has: n.has, kids: kids, pos: n.pos}
}

fn (mut o Opt) bin(n vparse.Node) vparse.Node {
	if n.kids.len < 3 {
		return n
	}
	op := lit_text(n.kids[0])
	left := o.expr(n.kids[1])
	right := o.expr(n.kids[2])
	node := vparse.n3('bin', n.kids[0], left, right)
	if is_int(left) && is_int(right) {
		a := int_val(left)
		b := int_val(right)
		if !small(a) || !small(b) {
			return node
		}
		if op == '+' {
			r := a + b
			if small(r) {
				o.folded = o.folded + 1
				return mk_int(r)
			}
			return node
		}
		if op == '-' {
			r := a - b
			if small(r) {
				o.folded = o.folded + 1
				return mk_int(r)
			}
			return node
		}
		if op == '*' {
			r := a * b
			if small(r) {
				o.folded = o.folded + 1
				return mk_int(r)
			}
			return node
		}
		if op == '/' {
			if b == 0 || (a == i32_min && b == -1) {
				return node
			}
			o.folded = o.folded + 1
			return mk_int(a / b)
		}
		if op == '%' {
			if b == 0 || (a == i32_min && b == -1) {
				return node
			}
			o.folded = o.folded + 1
			return mk_int(a % b)
		}
		if op == '==' || op == '!=' || op == '<' || op == '<=' || op == '>' || op == '>=' {
			o.folded = o.folded + 1
			return mk_bool(compare(a, b, op))
		}
		return node
	}
	if is_bool(left) && is_bool(right) {
		a := bool_val(left)
		b := bool_val(right)
		if op == '&&' {
			o.folded = o.folded + 1
			return mk_bool(a && b)
		}
		if op == '||' {
			o.folded = o.folded + 1
			return mk_bool(a || b)
		}
		if op == '==' {
			o.folded = o.folded + 1
			return mk_bool(a == b)
		}
		if op == '!=' {
			o.folded = o.folded + 1
			return mk_bool(a != b)
		}
	}
	return node
}

fn compare(a int, b int, op string) bool {
	if op == '==' {
		return a == b
	}
	if op == '!=' {
		return a != b
	}
	if op == '<' {
		return a < b
	}
	if op == '<=' {
		return a <= b
	}
	if op == '>' {
		return a > b
	}
	return a >= b
}

fn (mut o Opt) un(n vparse.Node) vparse.Node {
	if n.kids.len < 2 {
		return n
	}
	op := lit_text(n.kids[0])
	operand := o.expr(n.kids[1])
	if op == '-' && is_int(operand) {
		v := int_val(operand)
		if v != i32_min && small(0 - v) {
			o.folded = o.folded + 1
			return mk_int(0 - v)
		}
	}
	if op == '!' && is_bool(operand) {
		o.folded = o.folded + 1
		return mk_bool(!bool_val(operand))
	}
	return vparse.n2('un', n.kids[0], operand)
}

// ---------------------------------------------------------------- 语句

fn (o Opt) is_literal(n vparse.Node) bool {
	return is_int(n) || is_bool(n)
}

// scoped 在子作用域里折叠：进入前清空常量环境，出来后恢复调用者的。
fn (mut o Opt) scoped(list []vparse.Node) []vparse.Node {
	saved := o.env
	o.clear_env()
	body := o.stmts(list)
	o.env = saved
	return body
}

// branch 取 if 的某个分支语句表：`block` 包一层 `list`，缺失分支是 `nil`，
// `else if` 则是直接挂一个嵌套 `if` 节点（解析器不套 block）。
fn branch(node vparse.Node) []vparse.Node {
	if node.tag == 'nil' {
		return []vparse.Node{}
	}
	if node.tag == 'block' && node.kids.len > 0 {
		return node.kids[0].kids
	}
	if node.tag == 'list' {
		return node.kids
	}
	if node.tag == 'if' {
		return [node]
	}
	return []vparse.Node{}
}

fn (mut o Opt) stmts(list []vparse.Node) []vparse.Node {
	mut out := []vparse.Node{}
	mut stop := false
	mut i := 0
	for i < list.len {
		s := list[i]
		if stop {
			o.unreachable = o.unreachable + 1
			i = i + 1
			continue
		}
		group := o.stmt(s)
		for g in group {
			out << g
		}
		if s.tag == 'return' || s.tag == 'break' || s.tag == 'cont' {
			stop = true
		}
		i = i + 1
	}
	return out
}

fn (mut o Opt) stmt(s vparse.Node) []vparse.Node {
	mut out := []vparse.Node{}
	tag := s.tag
	if tag == 'vardecl' || tag == 'assign' {
		name := lit_text(s.kids[0])
		value := o.expr(s.kids[1])
		if tag == 'vardecl' {
			if s.kids.len == 4 {
				out << vparse.n4('vardecl', s.kids[0], value, s.kids[2], s.kids[3])
			} else {
				out << vparse.n3('vardecl', s.kids[0], value, s.kids[2])
			}
		} else {
			out << vparse.n2('assign', s.kids[0], value)
		}
		if o.is_literal(value) && !(name in o.frozen) {
			o.env[name] = enc(value)
		} else {
			o.env = forget(o.env, name)
		}
		return out
	}
	if tag == 'inc' {
		// 被 `++`/`--` 改过的名字在 collect_assigned 里已经冻结，这里只需把它
		// 从环境里摘掉（保险起见，冻结集合之外的名字也不会走到这）。
		o.env = forget(o.env, lit_text(s.kids[0]))
		out << s
		return out
	}
	if tag == 'set' {
		out << vparse.n2('set', o.expr(s.kids[0]), o.expr(s.kids[1]))
		o.clear_env()
		return out
	}
	if tag == 'expr' {
		out << vparse.n1('expr', o.expr(s.kids[0]))
		return out
	}
	if tag == 'return' {
		if s.kids.len == 0 {
			out << s
			return out
		}
		out << vparse.n1('return', o.expr(s.kids[0]))
		return out
	}
	if tag == 'if' {
		cond := o.expr(s.kids[0])
		then_body := o.scoped(branch(s.kids[1]))
		else_body := o.scoped(branch(s.kids[2]))
		if is_bool(cond) {
			o.pruned = o.pruned + 1
			if bool_val(cond) {
				return then_body
			}
			return else_body
		}
		mut other := vparse.n0('nil')
		if else_body.len > 0 {
			other = vparse.n1('block', vparse.nk('list', else_body))
		}
		out << vparse.n3('if', cond, vparse.nk('list', then_body), other)
		o.clear_env()
		return out
	}
	if tag == 'block' {
		mut inner := []vparse.Node{}
		if s.kids.len > 0 {
			inner = s.kids[0].kids
		}
		out << vparse.n1('block', vparse.nk('list', o.scoped(inner)))
		o.clear_env()
		return out
	}
	if tag == 'for' {
		cond := o.expr(s.kids[1])
		body := o.scoped(s.kids[3].kids)
		out << vparse.n4('for', s.kids[0], cond, s.kids[2], vparse.nk('list', body))
		o.clear_env()
		return out
	}
	if tag == 'assert' {
		out << vparse.n2('assert', o.expr(s.kids[0]), o.expr(s.kids[1]))
		return out
	}
	out << s
	if tag == 'forin' || tag == 'matchstmt' || tag == 'defer' {
		o.clear_env()
	}
	return out
}

// function_body 折叠一个函数（或方法）体的顶层语句表。
pub fn function_body(body []vparse.Node) ([]vparse.Node, Stats) {
	mut o := new_opt_for(body)
	out := o.stmts(body)
	st := Stats{
		folded:      o.folded
		propagated:  o.propagated
		pruned:      o.pruned
		unreachable: o.unreachable
	}
	return out, st
}

// program 逐个折叠函数与方法体，返回新切片（不改原数组，免得上游还持有别名）。
pub fn program(funcs []vparse.FnDecl, methods []vparse.MethodDecl) ([]vparse.FnDecl, []vparse.MethodDecl) {
	mut fs := []vparse.FnDecl{}
	for f in funcs {
		mut o := new_opt_for(f.body)
		mut nf := f
		nf.body = o.stmts(f.body)
		fs << nf
	}
	mut ms_out := []vparse.MethodDecl{}
	for m in methods {
		mut o := new_opt_for(m.body)
		mut nm := m
		nm.body = o.stmts(m.body)
		ms_out << nm
	}
	return fs, ms_out
}
