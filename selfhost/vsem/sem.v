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
	if t == 'int' || t == 'i64' || t == 'f64' || t == 'f32' || t == 'i8' || t == 'i16' {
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

fn (mut c Checker) fail_fe(msg string) {
	if c.err == '' {
		c.err = msg
	}
}

fn (mut c Checker) fail_sem(msg string) {
	if c.err == '' {
		c.err = sem_prefix + msg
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

fn (mut c Checker) collect(tree vparse.Node) {
	// 有没有 import：决定“未知的小写名字”是模块名还是拼写错误。
	c.has_import = child(tree, 'imports').kids.len > 0
	// 和类型与泛型函数：两者都不是普通函数，按“未知签名”放行。
	for blk in kids_tagged(tree, 'sums') {
		for sd in blk.kids {
			if sd.tag == 'sum' {
				c.has_sum[sd.text] = true
			}
		}
	}
	for blk in kids_tagged(tree, 'gfns') {
		for gd in blk.kids {
			if gd.tag == 'gfn' {
				c.has_gfn[gd.text] = true
			}
		}
	}
	// 常量
	for blk in kids_tagged(tree, 'consts') {
		for cd in blk.kids {
			if cd.tag != 'const' {
				continue
			}
			name := cd.text
			if c.has_const[name] {
				c.fail_fe(fill1(msg_dup_const, 'name', name))
				return
			}
			mut t := ''
			if cd.kids.len > 0 && cd.kids[0].tag != 'none' {
				t = cd.kids[0].tag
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
				c.fields[name + '.' + fname] = type_text(child(f, 'type'))
				c.fmut[name + '.' + fname] = strings.contains(child(f, 'meta').text, 'mut=1')
				c.has_field[name + '.' + fname] = true
			}
			c.sfield[name] = strings.join(names, ',')
			c.has_sfield[name] = true
			c.nf[name] = names.len
		}
	}
	// 方法：只记返回类型与方法名，用来判“已知方法”与接收者类型不对。
	for blk in kids_tagged(tree, 'ifaces') {
		for idf in blk.kids {
			if idf.tag == 'iface' {
				c.has_iface[idf.text] = true
			}
		}
	}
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
		}
	}
	// 类型别名
	for blk in kids_tagged(tree, 'aliases') {
		for ad in blk.kids {
			if ad.tag != 'alias' {
				continue
			}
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
			c.fn_params[name] = strings.join(pnames, ',')
			c.fn_np[name] = pnames.len
			c.fn_ndef[name] = child(fd, 'defaults').kids.len
			c.fn_types[name] = strings.join(ptypes, ',')
			c.fn_ret[name] = type_text(child(fd, 'ret'))
			c.fn_var[name] = child(fd, 'variadic').text == '1'
			c.has_fn[name] = true
		}
	}
}

// 表达式类型。返回 '' 表示“推断不出来”，调用方必须放行。
fn (mut c Checker) expr_type(n vparse.Node) string {
	if n.tag == 'int' {
		return 'int'
	}
	if n.tag == 'float' {
		return 'f64'
	}
	if n.tag == 'str' || n.tag == 'istr' {
		return 'string'
	}
	if n.tag == 'bool' {
		return 'bool'
	}
	if n.tag == 'char' {
		return 'rune'
	}
	if n.tag == 'len' || n.tag == 'sizeof' {
		for k in n.kids {
			c.expr_type(k)
		}
		return 'int'
	}
	if n.tag == 'var' {
		if n.kids.len == 0 {
			return ''
		}
		name := n.kids[0].text
		if !c.known_var(name) {
			// 有 import 的文件里，小写名字可能来自模块（模块名大写开头是硬规则，
			// 但本子集没有模块表，宁可放过也不误报）。
			if c.has_import && name.len > 0 && strings.index_of('abcdefghijklmnopqrstuvwxyz', name[0]) >= 0 {
				return ''
			}
			c.fail_sem(fill1(msg_unknown_var, 'name', name))
			return ''
		}
		return c.lookup(name)
	}
	if n.tag == 'enumval' {
		if n.kids.len < 2 {
			return ''
		}
		en := n.kids[0].text
		mn := n.kids[1].text
		if !c.has_enum[en] {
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
	if n.tag == 'call' {
		return c.call_type(n)
	}
	if n.tag == 'bin' {
		if n.kids.len < 3 {
			return ''
		}
		lt := c.expr_type(n.kids[1])
		rt := c.expr_type(n.kids[2])
		op := n.kids[0].text
		if op == '&&' || op == '||' {
			return 'bool'
		}
		if op == '==' || op == '!=' || op == '<' || op == '>' || op == '<=' || op == '>=' {
			return 'bool'
		}
		if lt != '' && rt != '' && numeric(lt) && numeric(rt) {
			if lt == rt {
				return lt
			}
			return ''
		}
		if op == '+' && (lt == 'string' || rt == 'string') {
			return 'string'
		}
		return ''
	}
	if n.tag == 'index' {
		if n.kids.len < 2 {
			return ''
		}
		bt := c.expr_type(n.kids[0])
		c.expr_type(n.kids[1])
		if bt.starts_with('[]') {
			return vparse.segfrom(bt, 2)
		}
		pos := last_index_of(bt, ']')
		if pos > 0 && pos + 1 < bt.len {
			return vparse.segfrom(bt, pos + 1)
		}
		return ''
	}
	if n.tag == 'field' {
		if n.kids.len < 2 {
			return ''
		}
		bt := c.expr_type(n.kids[0])
		fname := n.kids[1].text
		key := bt + '.' + fname
		if c.has_field[key] {
			return c.fields[key]
		}
		return ''
	}
	if n.tag == 'methodcall' {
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
		// 自动构造器 `Struct.new(...)`：接收者位置写的是类型名而不是变量。
		if recv.tag == 'var' && recv.kids.len > 0 && c.has_sfield[recv.kids[0].text] {
			sname := recv.kids[0].text
			if mname == 'new' {
				// 本子集的自动构造器不收参数（`Struct.new()`），与参照实现一致。
				if args.len != 0 {
					c.fail_sem(fill4(msg_method_arity, 'struct', sname, 'name', 'new', 'arity', '0', 'actual', str(args.len)))
				}
				for a in args {
					c.expr_type(a)
				}
				return sname
			}
		}
		rt := c.expr_type(recv)
		for a in args {
			c.expr_type(a)
		}
		if rt == '' {
			return ''
		}
		key := rt + '.' + mname
		if c.has_method[key] {
			return c.mret[key]
		}
		// 方法名在别的结构体上有：说明这是接收者类型不对，照参照实现的说法报。
		if c.has_mthname[mname] && !c.has_sfield[rt] && !c.has_iface[rt] {
			c.fail_sem(fill2(msg_bad_receiver, 'name', mname, 'type', rt))
		}
		return ''
	}
	if n.tag == 'structlit' {
		if n.kids.len > 1 {
			for k in n.kids[1].kids {
				c.expr_type(k)
			}
		}
		if n.kids.len < 1 {
			return ''
		}
		return n.kids[0].text
	}
	if n.tag == 'lambda' {
		nested := true
		if nested {
			// 闭包体按放行处理：捕获列表与参数绑定不在 S1 判定范围内。
			return 'fn'
		}
	}
	if n.tag == 'fnzero' || n.tag == 'fntype' {
		return 'fn'
	}
	if n.tag == 'typedarray' || n.tag == 'fixedarray' || n.tag == 'array' || n.tag == 'maptyped' || n.tag == 'map' || n.tag == 'mapinit' {
		for k in n.kids {
			if k.tag != 'list' {
				c.expr_type(k)
			}
		}
		return ''
	}
	if n.tag == 'lit' || n.tag == 'none' || n.tag == 'nil' {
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

fn (mut c Checker) call_type(n vparse.Node) string {
	if n.kids.len < 1 {
		return ''
	}
	name := n.kids[0].text
	mut args := []vparse.Node{}
	if n.kids.len >= 2 {
		for a in n.kids[1].kids {
			args << a
		}
	}
	// 模块限定名（`m.f()`）由模块解析负责；空名字是直接调用函数值，S1 只走进实参。
	if name == '' || name.contains('.') {
		for a in args {
			c.expr_type(a)
		}
		return ''
	}
	arity := builtin_arity(name)
	if arity != -2 {
		if arity >= 0 && args.len != arity {
			c.fail_sem(fill3(msg_arity, 'name', name, 'arity', str(arity), 'actual', str(args.len)))
		}
		mut i := 0
		for a in args {
			at := c.expr_type(a)
			if name == 'error' && i == 0 && at != '' && scalar(at) && at != 'string' {
				c.fail_sem(fill3(msg_arg_type, 'name', 'error', 'expected', 'string', 'actual', at))
			}
			i = i + 1
		}
		return builtin_ret(name)
	}
	if name == 'voidptr' {
		for a in args {
			c.expr_type(a)
		}
		return 'voidptr'
	}
	if !c.has_fn[name] {
		if c.has_sfield[name] || c.has_enum[name] || c.has_sum[name] || c.has_gfn[name] {
			for a in args {
				c.expr_type(a)
			}
			if c.has_sfield[name] {
				return name
			}
			return ''
		}
		if c.has_var[name] {
			for a in args {
				c.expr_type(a)
			}
			return ''
		}
		// 有 import 的文件：函数可能来自同模块的其它文件或被导入模块，S1 不解析模块，放行。
		if c.has_import {
			for a in args {
				c.expr_type(a)
			}
			return ''
		}
		c.fail_sem(fill1(msg_unknown_fn, 'name', name))
		return ''
	}
	mut pnames := []string{}
	if c.fn_np[name] > 0 {
		pnames = strings.split(c.fn_params[name], ',')
	}
	mut ptypes := []string{}
	if c.fn_types[name] != '' {
		ptypes = strings.split(c.fn_types[name], ',')
	}
	mut has_spread := false
	for a in args {
		if a.tag == 'spread' {
			has_spread = true
		}
	}
	if !has_spread {
		if c.fn_var[name] {
			min := pnames.len - 1
			if args.len < min {
				c.fail_sem(fill3(msg_arity_min, 'name', name, 'arity', str(min), 'actual', str(args.len)))
			}
		} else {
			mut min := pnames.len - c.fn_ndef[name]
			if min < 0 {
				min = 0
			}
			if args.len < min {
				// 精确 arity 的被调用者沿用“expects N”的说法，只有默认值才说 at least。
				if min == pnames.len {
					c.fail_sem(fill3(msg_arity, 'name', name, 'arity', str(min), 'actual', str(args.len)))
				} else {
					c.fail_sem(fill3(msg_arity_min, 'name', name, 'arity', str(min), 'actual', str(args.len)))
				}
			} else if args.len > pnames.len {
				c.fail_sem(fill3(msg_arity, 'name', name, 'arity', str(pnames.len), 'actual', str(args.len)))
			}
		}
	}
	mut i := 0
	for a in args {
		at := c.expr_type(a)
		if i < ptypes.len {
			want := ptypes[i]
			if want != '' && at != '' && scalar(want) && scalar(at) && want != at {
				c.fail_sem(fill3(msg_arg_type, 'name', pnames[i], 'expected', want, 'actual', at))
			}
		}
		i = i + 1
	}
	return c.fn_ret[name]
}

fn (mut c Checker) stmts(body vparse.Node) {
	if body.kids.len == 0 {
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

fn (mut c Checker) stmt(st vparse.Node) {
	if c.err != '' {
		return
	}
	if st.tag == 'expr' {
		if st.kids.len > 0 {
			c.expr_type(st.kids[0])
		}
		return
	}
	if st.tag == 'vardecl' || st.tag == 'mvardecl' {
		if st.kids.len < 2 {
			return
		}
		t := c.expr_type(st.kids[1])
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
		for name in names {
			if name == '_' {
				continue
			}
			if c.has_var[name] && c.depth_of[name] == c.depth {
				c.fail_sem(fill1(msg_dup_var, 'name', name))
				return
			}
			if decl_type != '' {
				if t != '' && scalar(decl_type) && scalar(t) && decl_type != t {
					c.fail_sem(fill3(msg_assign_type, 'actual', t, 'name', name, 'expected', decl_type))
					return
				}
				c.declare(name, decl_type, is_mut)
			} else {
				c.declare(name, t, is_mut)
			}
		}
		return
	}
	if st.tag == 'set' || st.tag == 'massign' {
		if st.kids.len < 2 {
			return
		}
		target := st.kids[0]
		t := c.expr_type(st.kids[1])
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
		if c.err != '' {
			return
		}
		if st.kids.len >= 2 {
			c.stmts(st.kids[1])
		}
		if c.err != '' {
			return
		}
		if st.kids.len >= 3 && st.kids[2].tag != 'nil' {
			if st.kids[2].tag == 'list' {
				c.stmts(st.kids[2])
			} else {
				c.stmt(st.kids[2])
			}
		}
		return
	}
	if st.tag == 'for' {
		c.push_scope()
		c.loops = c.loops + 1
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
		c.loops = c.loops - 1
		c.pop_scope()
		return
	}
	if st.tag == 'forin' {
		c.push_scope()
		c.loops = c.loops + 1
		if st.kids.len >= 3 {
			if st.kids[0].kids.len == 0 || st.kids[0].kids.len > 2 {
				c.fail_sem(msg_forin_vars)
			}
			c.expr_type(st.kids[1])
			for l in st.kids[0].kids {
				c.declare(l.text, '', false)
			}
			if c.err == '' && st.kids[2].tag == 'list' {
				for k in st.kids[2].kids {
					c.stmt(k)
				}
			}
		}
		c.loops = c.loops - 1
		c.pop_scope()
		return
	}
	if st.tag == 'block' {
		c.stmts(st)
		return
	}
	if st.tag == 'return' {
		c.has_ret = true
		if c.ret == '' {
			return
		}
		if st.kids.len == 0 || st.kids[0].tag == 'nil' {
			c.fail_sem(fill1(msg_return_missing, 'type', c.ret))
			return
		}
		t := c.expr_type(st.kids[0])
		if t != '' && scalar(c.ret) && scalar(t) && c.ret != t {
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
		c.unsupported('defer')
		return
	}
	if st.tag == 'unsafe' {
		c.unsupported('unsafe')
		return
	}
	if st.tag == 'match' || st.tag == 'matchstmt' || st.tag == 'orblock' {
		c.unsupported(st.tag)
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
		pnames = strings.split(c.fn_params[name], ',')
	}
	mut ptypes := []string{}
	if c.fn_types[name] != '' {
		ptypes = strings.split(c.fn_types[name], ',')
	}
	c.push_scope()
	for i := 0; i < pnames.len; i++ {
		mut t := ''
		if i < ptypes.len {
			t = ptypes[i]
		}
		if c.fn_var[name] && i == pnames.len - 1 {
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

// check 返回 (诊断, 未覆盖的构造)。诊断已带/不带 `sem: ` 前缀，与参照实现同形。
pub fn check(tree vparse.Node) (string, string) {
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
	}
	c.collect(tree)
	if c.err != '' {
		return c.err, ''
	}
	for blk in kids_tagged(tree, 'fns') {
		for fd in blk.kids {
			if fd.tag != 'fn' {
				continue
			}
			c.fn_body(fd)
			if c.err != '' {
				return c.err, ''
			}
		}
	}
	return '', c.unsup
}
