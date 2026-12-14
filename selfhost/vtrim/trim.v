// selfhost/vtrim/trim.v -- `vlib/compiler/rt_trim.py` 的 V 重写。
//
// 生成的 C 第一行是 `#include "funcs.c"`，而 TCC 没有函数级 DCE，整份运行时
// 都会进二进制：`hello` 不裁是 45KB，裁完只留可达的 41/129 个 helper。Python
// 侧的做法是把运行时源码按顶层函数切块，用「非函数块 + 生成程序」里的标识符
// 做闭包求根，只写回可达的函数；这里按同一口径重写，输出必须与 Python 侧
// 逐字节相同（`tests/run_selfhost_compile_tests.py` 对拍）。
//
// 切块规则与 Python 的 DEF_RE 一致：一行以 `{` 结尾、`{` 前是 `)`，且 `(` 之前
// 有形如 `<返回类型> <名字>` 的前缀（前缀只允许标识符字符、空格和 `*`）。任何
// 不满足的行都属于「非函数块」，永远保留，且其中的标识符参与求根——静态表
// 指向某个 helper 时就会把它留住。
module vtrim

import strings

// 标识符字符集。用 contains 判字符，避免依赖字符比较运算符。
const id_chars = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_'

// Chunk 是一块源码：`name` 为空表示非函数块（总是保留）。
pub struct Chunk {
pub:
	name string
	text string
}

fn is_ident_char(c string) bool {
	return id_chars.contains(c)
}

fn rstrip(s string) string {
	mut n := s.len
	for n > 0 {
		c := s[n - 1]
		if c != ' ' && c != '\t' && c != '\r' && c != '\n' {
			break
		}
		n = n - 1
	}
	return s[0..n]
}

// split_lines 保留行尾的 `\n`，拼回去后与原文逐字节相同。
//
// 不用「扫描一遍按 `\n` 切片」的写法：运行时没有缓存字符串长度，`s[i]` 和
// `s[a..b]` 内部都要 `strlen(整串)`，在 MB 级文本上逐字符走一遍就是平方级
// （实测 437KB 需 15s，2.9MB 直接跑不完）。这里改用 C 层的 `split`，它只在
// 入口算一次长度，之后每行都是一份独立的小字符串，后续逐字符操作才便宜。
fn split_lines(s string) []string {
	parts := s.split('\n')
	mut out := []string{}
	mut i := 0
	for i < parts.len {
		if i == parts.len - 1 {
			if parts[i].len > 0 {
				out << parts[i]
			}
		} else {
			out << parts[i] + '\n'
		}
		i = i + 1
	}
	return out
}

fn ident_chars_ok(s string) bool {
	mut i := 0
	for i < s.len {
		c := s[i]
		if !(is_ident_char(c) || c == ' ' || c == '*') {
			return false
		}
		i = i + 1
	}
	return true
}

// def_name 返回该行定义的函数名；不是函数定义就返回空串。
pub fn def_name(line string) string {
	s := rstrip(line)
	if !s.ends_with('{') {
		return ''
	}
	head := rstrip(s[0..s.len - 1])
	if !head.ends_with(')') {
		return ''
	}
	mut depth := 0
	mut open := -1
	mut i := head.len - 1
	for i >= 0 {
		c := head[i]
		if c == ')' {
			depth = depth + 1
		} else if c == '(' {
			depth = depth - 1
			if depth == 0 {
				open = i
				break
			}
		} else if c == ';' || c == '{' || c == '}' {
			return ''
		}
		i = i - 1
	}
	if open <= 0 {
		return ''
	}
	before := rstrip(head[0..open])
	mut n := before.len
	for n > 0 && is_ident_char(before[n - 1]) {
		n = n - 1
	}
	if n == before.len || n == 0 {
		return ''
	}
	if !ident_chars_ok(before[0..n]) {
		return ''
	}
	return before[n..before.len]
}

fn brace_delta(line string) int {
	mut d := 0
	mut i := 0
	for i < line.len {
		c := line[i]
		if c == '{' {
			d = d + 1
		} else if c == '}' {
			d = d - 1
		}
		i = i + 1
	}
	return d
}

// split_definitions 把源码切成 (函数名, 文本) 块，非函数块的名字为空串。
pub fn split_definitions(source string) []Chunk {
	lines := split_lines(source)
	mut chunks := []Chunk{}
	mut pending := []string{}
	mut i := 0
	for i < lines.len {
		name := def_name(lines[i])
		if name == '' {
			pending << lines[i]
			i = i + 1
			continue
		}
		if pending.len > 0 {
			head := strings.join(pending, '')
			if rstrip(head) != '' {
				chunks << Chunk{
					name: ''
					text: head
				}
			}
			pending = []string{}
		}
		mut body := []string{}
		body << lines[i]
		mut depth := brace_delta(lines[i])
		i = i + 1
		for i < lines.len && depth > 0 {
			body << lines[i]
			depth = depth + brace_delta(lines[i])
			i = i + 1
		}
		chunks << Chunk{
			name: name
			text: strings.join(body, '')
		}
	}
	if pending.len > 0 {
		tail := strings.join(pending, '')
		if rstrip(tail) != '' {
			chunks << Chunk{
				name: ''
				text: tail
			}
		}
	}
	return chunks
}

// idents 按出现顺序返回文本里的标识符（含关键字，关键字不会命中 bodies）。
fn idents(text string) []string {
	mut out := []string{}
	mut i := 0
	for i < text.len {
		if is_ident_char(text[i]) {
			mut j := i
			for j < text.len && is_ident_char(text[j]) {
				j = j + 1
			}
			out << text[i..j]
			i = j
		} else {
			i = i + 1
		}
	}
	return out
}

// trim 返回只含 `program` 可达 helper 的运行时源码，以及保留的函数块个数。
//
// 闭包用「下标游标」而不是「取尾元素再切片弹出」：本项目运行时的数组切片是
// 深拷贝（`v_slice` 逐元素复制），`queue = queue[..queue.len - 1]` 在 7 万项的
// 队列上就是平方级分配（实测 23 GB 峰值直接被 OOM 打死，见 roadmap 的自举
// 内存条目）。下标游标只往前走，队列只增长不复制。
pub fn trim(source string, program string) (string, int) {
	chunks := split_definitions(source)
	mut bodies := map[string]string{}
	mut queue := []string{}
	mut roots := []string{}
	for ch in chunks {
		if ch.name == '' {
			// 非函数块先只收集候选名：此时后面的函数可能还没进 bodies。
			for id in idents(ch.text) {
				roots << id
			}
		} else {
			bodies[ch.name] = ch.text
		}
	}
	// 入队即去重：同一标识符在 program/非函数块里出现几万次，重复入队只会让
	// 队列和被裁掉的判断都白白变长。
	mut queued := map[string]bool{}
	for r in roots {
		if r in bodies {
			if !(r in queued) {
				queued[r] = true
				queue << r
			}
		}
	}
	// 根集合按行扫描：整段 program 一次 idents 会退化成平方级（见 split_lines
	// 注释），逐行扫只在小字符串上做逐字符操作。
	for line in split_lines(program) {
		for id in idents(line) {
			if id in bodies {
				if !(id in queued) {
					queued[id] = true
					queue << id
				}
			}
		}
	}
	mut kept := map[string]bool{}
	mut ci := 0
	for ci < queue.len {
		name := queue[ci]
		ci = ci + 1
		if !(name in kept) {
			kept[name] = true
			for id in idents(bodies[name]) {
				if id in bodies {
					if !(id in kept) {
						if !(id in queued) {
							queued[id] = true
							queue << id
						}
					}
				}
			}
		}
	}
	mut parts := []string{}
	mut kept_chunks := 0
	for ch in chunks {
		if ch.name == '' {
			parts << ch.text
		} else if ch.name in kept {
			parts << ch.text
			kept_chunks = kept_chunks + 1
		}
	}
	return strings.join(parts, ''), kept_chunks
}
