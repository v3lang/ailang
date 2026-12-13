module flag

import os
import strings

// P4 基础库：命令行 flag 解析。
//
// 用法（与 Go 的 flag 包同一套路，去掉反射/泛型）：
//
//     mut fs := flag.new_flagset('demo')
//     fs.bool_flag('v', false, 'verbose output')
//     fs.int_flag('port', 8080, 'listen port')
//     fs.string_flag('name', 'vlang', 'service name')
//     if !fs.parse(flag.args_without_program()) {
//         eprintln(fs.error())
//         return
//     }
//     println(fs.get_int('port'))
//
// 语法：
//   - `-x` / `--x` / `-x=1` / `--x=1`；`-x 1` 这种空格分隔也接受（只在 flag 需要值时）；
//   - bool flag 不出值时视为真，`-v=false` / `-v=0` 显式关掉；
//   - 第一个非 flag 参数之后的全部内容进 `args`，`--` 之后的也全部进 `args`；
//   - `-h` / `--help` 只置 `help` 为真，由调用方决定打印 `usage_text()`。
//
// 本子集没有 `mut` 形参，所以定义/解析都是 `mut FlagSet` 的接收者方法；
// 读取用 `get_bool/get_int/get_string`，它们按名字查表（名字写错返回零值）。

pub const kind_bool = 0
pub const kind_int = 1
pub const kind_string = 2

// Flag is one declared option. Fields stay private; read values through the
// FlagSet accessors.
pub struct Flag {
pub mut:
	name  string
	kind  int
	usage string
	b     bool
	i     int
	s     string
	set   bool
}

// FlagSet holds the declared flags, the positional arguments and the last error.
pub struct FlagSet {
pub mut:
	name  string
	flags []Flag
	args  []string
	err   string
	help  bool
}

pub fn new_flagset(name string) FlagSet {
	return FlagSet{
		name: name
	}
}

fn (f FlagSet) index(name string) int {
	for i := 0; i < f.flags.len; i++ {
		if f.flags[i].name == name {
			return i
		}
	}
	return -1
}

fn (mut f FlagSet) add(flag Flag) {
	if flag.name == '' {
		if f.err == '' {
			f.err = msg_empty_name
		}
		return
	}
	if f.index(flag.name) >= 0 {
		if f.err == '' {
			f.err = fill(msg_dup, 'name', flag.name)
		}
		return
	}
	f.flags << flag
}

pub fn (mut f FlagSet) bool_flag(name string, def bool, usage string) {
	f.add(Flag{
		name:  name
		kind:  kind_bool
		usage: usage
		b:     def
	})
}

pub fn (mut f FlagSet) int_flag(name string, def int, usage string) {
	f.add(Flag{
		name:  name
		kind:  kind_int
		usage: usage
		i:     def
	})
}

pub fn (mut f FlagSet) string_flag(name string, def string, usage string) {
	f.add(Flag{
		name:  name
		kind:  kind_string
		usage: usage
		s:     def
	})
}

// error returns the last parse/definition failure, "" when everything is fine.
pub fn (f FlagSet) error() string {
	return f.err
}

// args returns the positional arguments seen by the last `parse`.
pub fn (f FlagSet) args() []string {
	return f.args
}

// help_requested reports whether `-h`/`--help` was seen.
pub fn (f FlagSet) help_requested() bool {
	return f.help
}

// is_set reports whether the user gave the flag explicitly.
pub fn (f FlagSet) is_set(name string) bool {
	idx := f.index(name)
	if idx < 0 {
		return false
	}
	return f.flags[idx].set
}

pub fn (f FlagSet) get_bool(name string) bool {
	idx := f.index(name)
	if idx < 0 {
		return false
	}
	return f.flags[idx].b
}

pub fn (f FlagSet) get_int(name string) int {
	idx := f.index(name)
	if idx < 0 {
		return 0
	}
	return f.flags[idx].i
}

pub fn (f FlagSet) get_string(name string) string {
	idx := f.index(name)
	if idx < 0 {
		return ''
	}
	return f.flags[idx].s
}

// parse_int reads a signed decimal integer. The second result is false when the
// text has no digits, a stray sign or a non-digit anywhere.
pub fn parse_int(text string) (int, bool) {
	body := strings.trim_space(text)
	if body == '' {
		return 0, false
	}
	mut start := 0
	mut sgn := 1
	c0 := strings.byte_at(body, 0)
	if c0 == 45 {
		sgn = -1
		start = 1
	} else if c0 == 43 {
		start = 1
	}
	if start >= body.len {
		return 0, false
	}
	mut acc := i64(0)
	for i := start; i < body.len; i++ {
		c := strings.byte_at(body, i)
		if c < 48 || c > 57 {
			return 0, false
		}
		acc = acc * 10 + i64(c - 48)
		if acc > 2147483648 {
			return 0, false
		}
	}
	mut out := int(acc)
	if sgn < 0 {
		out = -out
	}
	return out, true
}

// parse_bool accepts true/false/1/0 (case-insensitive for the words).
pub fn parse_bool(text string) (bool, bool) {
	t := strings.to_lower(strings.trim_space(text))
	if t == 'true' || t == '1' {
		return true, true
	}
	if t == 'false' || t == '0' {
		return false, true
	}
	return false, false
}

fn (mut f FlagSet) fail(text string) bool {
	if f.err == '' {
		f.err = text
	}
	return false
}

// parse consumes `argv` (without the program name). It returns false and sets
// `error()` on the first problem; on success the flags hold their values and
// `args()` holds the positional leftovers.
pub fn (mut f FlagSet) parse(argv []string) bool {
	f.err = ''
	f.help = false
	mut rest := []string{}
	mut i := 0
	for i < argv.len {
		a := argv[i]
		if a == '--' {
			i = i + 1
			for i < argv.len {
				rest << argv[i]
				i = i + 1
			}
			break
		}
		if a.len == 0 || a.substr(0, 1) != '-' {
			rest << a
			i = i + 1
			continue
		}
		mut body := a.substr(1, a.len)
		if body.len == 0 {
			return f.fail(fill(msg_bad_syntax, 'arg', a))
		}
		if body.substr(0, 1) == '-' {
			body = body.substr(1, body.len)
			if body.len == 0 {
				return f.fail(fill(msg_bad_syntax, 'arg', a))
			}
		}
		mut name := body
		mut value := ''
		mut has_value := false
		eqpos := strings.index_of(body, '=')
		if eqpos > 0 {
			name = body.substr(0, eqpos)
			value = body.substr(eqpos + 1, body.len)
			has_value = true
		}
		if name == 'h' || name == 'help' {
			f.help = true
			i = i + 1
			continue
		}
		idx := f.index(name)
		if idx < 0 {
			return f.fail(fill(msg_unknown, 'name', name))
		}
		if f.flags[idx].kind == kind_bool {
			if has_value {
				parsed, ok := parse_bool(value)
				if !ok {
					return f.fail(fill2(msg_bad_bool, 'value', value, 'name', name))
				}
				f.flags[idx].b = parsed
			} else {
				f.flags[idx].b = true
			}
			f.flags[idx].set = true
			i = i + 1
			continue
		}
		if !has_value {
			if i + 1 >= argv.len {
				return f.fail(fill(msg_missing_value, 'name', name))
			}
			value = argv[i + 1]
			i = i + 1
		}
		if f.flags[idx].kind == kind_int {
			parsed, ok := parse_int(value)
			if !ok {
				return f.fail(fill2(msg_bad_int, 'value', value, 'name', name))
			}
			f.flags[idx].i = parsed
		} else {
			f.flags[idx].s = value
		}
		f.flags[idx].set = true
		i = i + 1
	}
	f.args = rest
	return true
}

// parse_os_args is `parse(os.args()[1..])`: the first element is the program.
pub fn (mut f FlagSet) parse_os_args() bool {
	all := os.args()
	if all.len == 0 {
		return f.parse([]string{})
	}
	return f.parse(all[1..])
}

// pad_right pads `s` with spaces up to `width` (no truncation).
fn pad_right(s string, width int) string {
	mut out := s
	for out.len < width {
		out = out + ' '
	}
	return out
}

// usage_text renders the flag list, one line per flag, with defaults.
pub fn (f FlagSet) usage_text() string {
	mut b := strings.new_builder(256)
	b.write_string('usage: ')
	b.write_string(f.name)
	b.write_string(' [flags]')
	for i := 0; i < f.flags.len; i++ {
		mut left := '  -' + f.flags[i].name
		if f.flags[i].kind == kind_int {
			left = left + ' int'
		} else if f.flags[i].kind == kind_string {
			left = left + ' string'
		}
		b.write_string('\n')
		b.write_string(pad_right(left, 18))
		b.write_string(f.flags[i].usage)
		if f.flags[i].kind == kind_bool {
			if f.flags[i].b {
				b.write_string(' (default true)')
			}
		} else if f.flags[i].kind == kind_int {
			b.write_string(' (default ')
			b.write_string('${f.flags[i].i}')
			b.write_string(')')
		} else if f.flags[i].s != '' {
			b.write_string(' (default "')
			b.write_string(f.flags[i].s)
			b.write_string('")')
		}
	}
	b.write_string('\n')
	b.write_string(pad_right('  -h', 18))
	b.write_string(msg_help)
	return b.str()
}
