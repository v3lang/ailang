// vtypes 提供泛型单态化需要的纯文本工具：名字 mangle、类型参数绑定、
// 类型标注替换。与 vlib/compiler/front.py 的 mangle_type / mangle_instance /
// unify_type / subst_type 一一对应，差分测试逐字节校验。
module vtypes

import vparse

// Binds 是按类型参数名顺序保存的绑定表；不用 map 参数以避开 mut 形参限制。
pub struct Binds {
mut:
	names []string
	vals  []string
}

pub fn new_binds(names []string, vals []string) Binds {
	return Binds{
		names: names
		vals: vals
	}
}

pub fn empty_binds() Binds {
	return Binds{
		names: []string{}
		vals:  []string{}
	}
}

// get 返回绑定值，未绑定时返回空串。
pub fn (b Binds) get(name string) string {
	mut i := 0
	for i < b.names.len {
		if b.names[i] == name {
			return b.vals[i]
		}
		i = i + 1
	}
	return ''
}

pub fn (b Binds) has(name string) bool {
	mut i := 0
	for i < b.names.len {
		if b.names[i] == name {
			return true
		}
		i = i + 1
	}
	return false
}

pub fn (mut b Binds) set(name string, value string) {
	mut i := 0
	for i < b.names.len {
		if b.names[i] == name {
			b.vals[i] = value
			return
		}
		i = i + 1
	}
	b.names << name
	b.vals << value
}

pub fn is_digit(ch string) bool {
	return ch >= '0' && ch <= '9'
}

pub fn is_word(ch string) bool {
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

pub fn is_name_start(ch string) bool {
	if ch >= 'a' && ch <= 'z' {
		return true
	}
	if ch >= 'A' && ch <= 'Z' {
		return true
	}
	return ch == '_'
}

// mangle_type 把类型文本压成 C 标识符片段（`[]int` → `arr_int`）。
pub fn mangle_type(t string) string {
	mut raw := ''
	mut i := 0
	for i < t.len {
		ch := t[i]
		if ch == '[' {
			if i + 1 < t.len && t[i + 1] == ']' {
				raw = raw + 'arr_'
				i = i + 2
				continue
			}
			mut j := i + 1
			mut digits := ''
			for j < t.len && is_digit(t[j]) {
				digits = digits + t[j]
				j = j + 1
			}
			if digits != '' && j < t.len && t[j] == ']' {
				raw = raw + 'fix' + digits + '_'
				i = j + 1
				continue
			}
			raw = raw + '_'
			i = i + 1
			continue
		}
		if ch == ']' {
			raw = raw + '_'
			i = i + 1
			continue
		}
		if ch == '?' {
			raw = raw + 'opt_'
			i = i + 1
			continue
		}
		if ch == '!' {
			raw = raw + 'res_'
			i = i + 1
			continue
		}
		raw = raw + ch
		i = i + 1
	}
	mut out := ''
	mut prev_us := false
	mut k := 0
	for k < raw.len {
		c := raw[k]
		if c != '_' && is_word(c) {
			out = out + c
			prev_us = false
		} else {
			if !prev_us {
				out = out + '_'
				prev_us = true
			}
		}
		k = k + 1
	}
	// 去掉首尾下划线
	mut start := 0
	for start < out.len && out[start] == '_' {
		start = start + 1
	}
	mut stop := out.len
	for stop > start && out[stop - 1] == '_' {
		stop = stop - 1
	}
	trimmed := vparse.segstr(out, start, stop)
	if trimmed == '' {
		return 'v'
	}
	return trimmed
}

// mangle_instance 生成一个实例的符号名：`Pair__int`。
pub fn mangle_instance(name string, targs []string) string {
	mut out := name
	mut parts := []string{}
	for a in targs {
		parts << mangle_type(a)
	}
	if parts.len > 0 {
		out = out + '__' + vparse.join_str(parts, '__')
	}
	return out
}

// subst 替换类型标注里的类型参数标识符。
pub fn subst(t string, b Binds) string {
	if t == '' || b.names.len == 0 {
		return t
	}
	mut out := ''
	mut i := 0
	for i < t.len {
		ch := t[i]
		if is_name_start(ch) {
			mut j := i
			for j < t.len && is_word(t[j]) {
				j = j + 1
			}
			word := vparse.segstr(t, i, j)
			if b.has(word) {
				out = out + b.get(word)
			} else {
				out = out + word
			}
			i = j
			continue
		}
		out = out + ch
		i = i + 1
	}
	return out
}

// rewrite 把文本里所有类型参数名替换成绑定值。
pub fn rewrite(t string, b Binds) string {
	return subst(t, b)
}

// Unifier 保存一次推导的绑定表；方法内递归以避开 mut 形参限制。
pub struct Unifier {
mut:
	binds Binds
}

pub fn new_unifier(names []string, vals []string) Unifier {
	return Unifier{
		binds: new_binds(names, vals)
	}
}

pub fn (u Unifier) get(name string) string {
	return u.binds.get(name)
}

pub fn (mut u Unifier) bind_all(tparams []string, targs []string) {
	mut i := 0
	for i < tparams.len && i < targs.len {
		u.binds.set(tparams[i], targs[i])
		i = i + 1
	}
}

// run 让 pattern 与 actual 对齐并写回绑定；无法对齐时返回 false。
// 空类型、`any`/`unknown` 一律放行且不绑定，与 Python 侧一致。
pub fn (mut u Unifier) run(pattern string, actual string, tparams []string) bool {
	if pattern == '' {
		return true
	}
	mut is_tparam := false
	for p in tparams {
		if p == pattern {
			is_tparam = true
		}
	}
	if is_tparam {
		if actual == '' {
			return true
		}
		if !u.binds.has(pattern) {
			u.binds.set(pattern, actual)
			return true
		}
		return u.binds.get(pattern) == actual
	}
	if actual == '' || actual == 'any' || actual == 'unknown' {
		return true
	}
	pc := pattern[0]
	if pc == '?' || pc == '!' {
		if actual[0] != pc {
			return false
		}
		return u.run(vparse.segfrom(pattern, 1), vparse.segfrom(actual, 1), tparams)
	}
	if actual[0] == '?' || actual[0] == '!' {
		return false
	}
	if vparse.segstr(pattern, 0, 2) == '[]' {
		if vparse.segstr(actual, 0, 2) != '[]' {
			return false
		}
		return u.run(vparse.segfrom(pattern, 2), vparse.segfrom(actual, 2), tparams)
	}
	psize, ptype, pok := vparse.fixed_array_parts(pattern)
	if pok {
		asize, atype, aok := vparse.fixed_array_parts(actual)
		if !aok || asize != psize {
			return false
		}
		return u.run(ptype, atype, tparams)
	}
	pkey, pval, pmap := vparse.split_map_type(pattern)
	if pmap {
		akey, aval, amap := vparse.split_map_type(actual)
		if !amap {
			return false
		}
		if !u.run(pkey, akey, tparams) {
			return false
		}
		return u.run(pval, aval, tparams)
	}
	return pattern == actual
}

// name_at 读取 `A.B.C` 形式的类型名，返回名字与结束下标。
pub fn name_at(t string, from int) (string, int) {
	mut i := from
	mut out := ''
	mut done := false
	for !done {
		if i >= t.len || !is_name_start(t[i]) {
			done = true
			continue
		}
		mut j := i
		for j < t.len && is_word(t[j]) {
			j = j + 1
		}
		if out != '' {
			out = out + '.'
		}
		out = out + vparse.segstr(t, i, j)
		i = j
		if i < t.len && t[i] == '.' {
			i = i + 1
		} else {
			done = true
		}
	}
	return out, i
}