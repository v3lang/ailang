module json

import math
import strings

// P4 首批：JSON 值树（`Value`）+ 解析 + 编码。
//
// 这里刻意不做「结构体字段映射」：本子集没有运行期反射，字段名到键的对应
// 要么走代码生成（`json2` 那条路，需要同步 selfhost），要么显式写出来。
// 所以先给出一棵可以自由读写、能安全打印的值树，结构体互转留到后续批次。
//
// 对象用「键数组 + 值数组」而不是 `map[string]Value`：本子集的模块解析器会把
// 递归类型里的 `Value` 限定成 `json.Value`，而 map 的值类型仍写成裸 `Value`，
// 两者被判成不同类型；同时并列数组天然保持插入顺序，往返更忠实。
//
// 能力边界：
//   - 数字区分 int / float 两类：源码里没有小数点或指数就是 i64，否则 f64；
//   - 字符串按 UTF-8 透传，解析时会解开 `\uXXXX`（含代理对），非法标量变 U+FFFD；
//   - 编码按插入顺序输出键，所以同样的树总是得到同样的文本；
//   - 解析失败返回 `(null, 错误文本)`，错误文本全部来自 messages.v；
//   - 嵌套深度上限 64 层，防止恶意输入把栈打穿。

pub const kind_null = 0
pub const kind_bool = 1
pub const kind_number = 2
pub const kind_string = 3
pub const kind_array = 4
pub const kind_object = 5

const max_depth = 64
const i64_max = 9223372036854775807

// Value is one JSON node. `is_int` tells an integer from a float inside
// `kind_number`; the unused fields of the other kinds stay zero.
pub struct Value {
pub mut:
	kind   int
	is_int bool
	b      bool
	i      i64
	f      f64
	s      string
	arr    []Value
	keys   []string
	vals   []Value
}

// nullv returns the JSON null node.
pub fn nullv() Value {
	return Value{
		kind: kind_null
	}
}

pub fn of_bool(b bool) Value {
	return Value{
		kind: kind_bool
		b:    b
	}
}

pub fn of_int(n i64) Value {
	return Value{
		kind:   kind_number
		is_int: true
		i:      n
	}
}

pub fn of_float(f f64) Value {
	return Value{
		kind: kind_number
		f:    f
	}
}

pub fn of_string(s string) Value {
	return Value{
		kind: kind_string
		s:    s
	}
}

// array_of wraps a slice as a JSON array (the slice is not copied).
pub fn array_of(items []Value) Value {
	return Value{
		kind: kind_array
		arr:  items
	}
}

// empty_array returns a new, empty array node ready for `push`.
pub fn empty_array() Value {
	return Value{
		kind: kind_array
	}
}

// empty_object returns a new, empty object node ready for `set`.
pub fn empty_object() Value {
	return Value{
		kind: kind_object
	}
}

// push appends one element; it only acts on an array node.
pub fn (mut v Value) push(child Value) {
	if v.kind == kind_array {
		v.arr << child
	}
}

// set writes one member, keeping the insertion order of existing keys; it only
// acts on an object node.
pub fn (mut v Value) set(key string, child Value) {
	if v.kind != kind_object {
		return
	}
	for i := 0; i < v.keys.len; i++ {
		if v.keys[i] == key {
			v.vals[i] = child
			return
		}
	}
	v.keys << key
	v.vals << child
}

pub fn (v Value) kind_name() string {
	if v.kind == kind_null {
		return 'null'
	} else if v.kind == kind_bool {
		return 'bool'
	} else if v.kind == kind_number {
		return 'number'
	} else if v.kind == kind_string {
		return 'string'
	} else if v.kind == kind_array {
		return 'array'
	}
	return 'object'
}

pub fn (v Value) is_null() bool {
	return v.kind == kind_null
}

pub fn (v Value) as_bool() bool {
	return v.b
}

pub fn (v Value) as_int() i64 {
	if v.is_int {
		return v.i
	}
	return i64(v.f)
}

pub fn (v Value) as_float() f64 {
	if v.is_int {
		return f64(v.i)
	}
	return v.f
}

pub fn (v Value) as_string() string {
	if v.kind == kind_string {
		return v.s
	}
	return v.str()
}

// len is the element count of an array or object, 0 for scalars.
pub fn (v Value) len() int {
	if v.kind == kind_array {
		return v.arr.len
	}
	if v.kind == kind_object {
		return v.keys.len
	}
	return 0
}

// at reads one array element; a wrong kind or index returns null.
pub fn (v Value) at(i int) Value {
	if v.kind == kind_array && i >= 0 && i < v.arr.len {
		return v.arr[i]
	}
	return nullv()
}

// get reads one object member; a missing key returns null.
pub fn (v Value) get(key string) Value {
	if v.kind == kind_object {
		for i := 0; i < v.keys.len; i++ {
			if v.keys[i] == key {
				return v.vals[i]
			}
		}
	}
	return nullv()
}

pub fn (v Value) has(key string) bool {
	if v.kind == kind_object {
		for i := 0; i < v.keys.len; i++ {
			if v.keys[i] == key {
				return true
			}
		}
	}
	return false
}

// keys lists object members in insertion order.
pub fn (v Value) keys() []string {
	if v.kind == kind_object {
		return v.keys
	}
	return []string{}
}

// str renders the node as JSON text.
pub fn (v Value) str() string {
	mut e := Encoder{}
	e.put(v)
	return e.out.str()
}

// encode is the free-function form of `str()`, for call sites that read better
// that way.
pub fn encode(v Value) string {
	return v.str()
}

// Encoder owns the output builder. The subset has no `mut` parameters, so the
// recursion threads through a mutable receiver instead.
struct Encoder {
mut:
	out strings.Builder
}

fn (mut e Encoder) put(v Value) {
	if v.kind == kind_null {
		e.out.write_string('null')
	} else if v.kind == kind_bool {
		if v.b {
			e.out.write_string('true')
		} else {
			e.out.write_string('false')
		}
	} else if v.kind == kind_number {
		if v.is_int {
			e.out.write_string('${v.i}')
		} else {
			e.out.write_string(float_text(v.f))
		}
	} else if v.kind == kind_string {
		e.put_string(v.s)
	} else if v.kind == kind_array {
		e.out.write_string('[')
		for i := 0; i < v.arr.len; i++ {
			if i > 0 {
				e.out.write_string(',')
			}
			e.put(v.arr[i])
		}
		e.out.write_string(']')
	} else {
		e.out.write_string('{')
		for i := 0; i < v.keys.len; i++ {
			if i > 0 {
				e.out.write_string(',')
			}
			e.put_string(v.keys[i])
			e.out.write_string(':')
			e.put(v.vals[i])
		}
		e.out.write_string('}')
	}
}

// float_text keeps a float-looking token valid JSON: the runtime prints 2.0 as
// "2" on some toolchains, so a missing fraction gets ".0" appended.
fn float_text(f f64) string {
	s := '${f}'
	if s.index('.') >= 0 || s.index('e') >= 0 || s.index('E') >= 0 {
		return s
	}
	return s + '.0'
}

fn (mut e Encoder) put_string(s string) {
	e.out.write_string('"')
	for i := 0; i < s.len; i++ {
		c := strings.byte_at(s, i)
		if c == 34 {
			e.out.write_string('\\"')
		} else if c == 92 {
			e.out.write_string('\\\\')
		} else if c == 10 {
			e.out.write_string('\\n')
		} else if c == 13 {
			e.out.write_string('\\r')
		} else if c == 9 {
			e.out.write_string('\\t')
		} else if c < 32 {
			e.out.write_string('\\u00')
			e.out.write_string(hex_digit(c / 16))
			e.out.write_string(hex_digit(c % 16))
		} else {
			e.out.write_string(s.substr(i, 1))
		}
	}
	e.out.write_string('"')
}

fn hex_digit(n int) string {
	return '0123456789abcdef'.substr(n, 1)
}

// Parser walks the source once; the first failure sticks in `bad`.
struct Parser {
mut:
	src   string
	pos   int
	bad   string
	depth int
}

fn (mut p Parser) fail(msg string) Value {
	if p.bad == '' {
		p.bad = msg
	}
	return nullv()
}

fn (mut p Parser) skip_ws() {
	for p.pos < p.src.len {
		c := strings.byte_at(p.src, p.pos)
		if c == 32 || c == 9 || c == 10 || c == 13 {
			p.pos = p.pos + 1
		} else {
			break
		}
	}
}

// parse reads one document. The second result is "" on success, else the
// catalog text of the first error.
pub fn parse(text string) (Value, string) {
	mut p := Parser{
		src: text
	}
	v := p.parse_value()
	if p.bad != '' {
		return nullv(), p.bad
	}
	p.skip_ws()
	if p.pos < p.src.len {
		return nullv(), fill2(msg_trailing, 'char', char_at(p.src, p.pos), 'pos', '${p.pos}')
	}
	return v, ''
}

fn char_at(s string, i int) string {
	if i < 0 || i >= s.len {
		return ''
	}
	return s.substr(i, 1)
}

fn (mut p Parser) parse_value() Value {
	p.skip_ws()
	if p.pos >= p.src.len {
		return p.fail(fill2(msg_expected, 'want', 'value', 'pos', '${p.pos}'))
	}
	c := strings.byte_at(p.src, p.pos)
	if c == 123 {
		return p.parse_object()
	}
	if c == 91 {
		return p.parse_array()
	}
	if c == 34 {
		s := p.parse_string()
		if p.bad != '' {
			return nullv()
		}
		return of_string(s)
	}
	if c == 116 {
		return p.parse_literal('true', of_bool(true))
	}
	if c == 102 {
		return p.parse_literal('false', of_bool(false))
	}
	if c == 110 {
		return p.parse_literal('null', nullv())
	}
	if c == 45 || (c >= 48 && c <= 57) {
		return p.parse_number()
	}
	return p.fail(fill2(msg_unexpected, 'char', char_at(p.src, p.pos), 'pos', '${p.pos}'))
}

fn (mut p Parser) parse_literal(word string, v Value) Value {
	start := p.pos
	for i := 0; i < word.len; i++ {
		if p.pos >= p.src.len || strings.byte_at(p.src, p.pos) != strings.byte_at(word, i) {
			return p.fail(fill2(msg_expected, 'want', word, 'pos', '${start}'))
		}
		p.pos = p.pos + 1
	}
	return v
}

fn (mut p Parser) parse_array() Value {
	if p.depth >= max_depth {
		return p.fail(fill2(msg_deep, 'max', '${max_depth}', 'pos', '${p.pos}'))
	}
	p.depth = p.depth + 1
	p.pos = p.pos + 1 // '['
	mut items := []Value{}
	p.skip_ws()
	if p.pos < p.src.len && strings.byte_at(p.src, p.pos) == 93 {
		p.pos = p.pos + 1
		p.depth = p.depth - 1
		return array_of(items)
	}
	for {
		item := p.parse_value()
		if p.bad != '' {
			return nullv()
		}
		items << item
		p.skip_ws()
		if p.pos >= p.src.len {
			return p.fail(fill2(msg_expected, 'want', ']', 'pos', '${p.pos}'))
		}
		c := strings.byte_at(p.src, p.pos)
		if c == 44 {
			p.pos = p.pos + 1
		} else if c == 93 {
			p.pos = p.pos + 1
			p.depth = p.depth - 1
			return array_of(items)
		} else {
			return p.fail(fill2(msg_unexpected, 'char', char_at(p.src, p.pos), 'pos', '${p.pos}'))
		}
	}
	return nullv()
}

fn (mut p Parser) parse_object() Value {
	if p.depth >= max_depth {
		return p.fail(fill2(msg_deep, 'max', '${max_depth}', 'pos', '${p.pos}'))
	}
	p.depth = p.depth + 1
	p.pos = p.pos + 1 // '{'
	mut obj := empty_object()
	p.skip_ws()
	if p.pos < p.src.len && strings.byte_at(p.src, p.pos) == 125 {
		p.pos = p.pos + 1
		p.depth = p.depth - 1
		return obj
	}
	for {
		p.skip_ws()
		if p.pos >= p.src.len || strings.byte_at(p.src, p.pos) != 34 {
			return p.fail(fill2(msg_expected, 'want', 'a string key', 'pos', '${p.pos}'))
		}
		key := p.parse_string()
		if p.bad != '' {
			return nullv()
		}
		p.skip_ws()
		if p.pos >= p.src.len || strings.byte_at(p.src, p.pos) != 58 {
			return p.fail(fill2(msg_expected, 'want', 'a colon', 'pos', '${p.pos}'))
		}
		p.pos = p.pos + 1
		val := p.parse_value()
		if p.bad != '' {
			return nullv()
		}
		obj.set(key, val)
		p.skip_ws()
		if p.pos >= p.src.len {
			return p.fail(fill2(msg_expected, 'want', 'a closing brace', 'pos', '${p.pos}'))
		}
		c := strings.byte_at(p.src, p.pos)
		if c == 44 {
			p.pos = p.pos + 1
		} else if c == 125 {
			p.pos = p.pos + 1
			p.depth = p.depth - 1
			return obj
		} else {
			return p.fail(fill2(msg_unexpected, 'char', char_at(p.src, p.pos), 'pos', '${p.pos}'))
		}
	}
	return nullv()
}

fn (mut p Parser) parse_string() string {
	start := p.pos
	p.pos = p.pos + 1 // opening quote
	mut b := strings.new_builder(16)
	for p.pos < p.src.len {
		c := strings.byte_at(p.src, p.pos)
		if c == 34 {
			p.pos = p.pos + 1
			return b.str()
		}
		if c == 92 {
			p.pos = p.pos + 1
			if p.pos >= p.src.len {
				break
			}
			e := strings.byte_at(p.src, p.pos)
			p.pos = p.pos + 1
			if e == 34 {
				b.write_string('"')
			} else if e == 92 {
				b.write_string('\\')
			} else if e == 47 {
				b.write_string('/')
			} else if e == 98 {
				b.write_string(strings.from_codepoint(8))
			} else if e == 102 {
				b.write_string(strings.from_codepoint(12))
			} else if e == 110 {
				b.write_string(strings.from_codepoint(10))
			} else if e == 114 {
				b.write_string(strings.from_codepoint(13))
			} else if e == 116 {
				b.write_string(strings.from_codepoint(9))
			} else if e == 117 {
				cp := p.parse_hex4()
				if p.bad != '' {
					return ''
				}
				b.write_string(strings.from_codepoint(p.pair(cp)))
				if p.bad != '' {
					return ''
				}
			} else {
				p.fail(fill2(msg_bad_escape, 'char', char_at(p.src, p.pos - 1), 'pos', '${p.pos - 1}'))
				return ''
			}
		} else {
			b.write_string(p.src.substr(p.pos, 1))
			p.pos = p.pos + 1
		}
	}
	p.fail(fill2(msg_unterminated, 'start', '${start}', 'pos', '${p.pos}'))
	return ''
}

fn (mut p Parser) parse_hex4() int {
	mut n := 0
	for i := 0; i < 4; i++ {
		if p.pos >= p.src.len {
			p.fail(fill2(msg_bad_unicode, 'pos', '${p.pos}', 'digit', '${i}'))
			return 0
		}
		c := strings.byte_at(p.src, p.pos)
		d := hex_value(c)
		if d < 0 {
			p.fail(fill2(msg_bad_unicode, 'pos', '${p.pos}', 'digit', '${i}'))
			return 0
		}
		n = n * 16 + d
		p.pos = p.pos + 1
	}
	return n
}

// pair joins a high surrogate with the low surrogate that must follow it;
// a lone surrogate becomes U+FFFD (from_codepoint does that too).
fn (mut p Parser) pair(cp int) int {
	if cp < 55296 || cp > 56319 {
		return cp
	}
	if p.pos + 5 >= p.src.len {
		return 65533
	}
	if strings.byte_at(p.src, p.pos) != 92 || strings.byte_at(p.src, p.pos + 1) != 117 {
		return 65533
	}
	p.pos = p.pos + 2
	lo := p.parse_hex4()
	if p.bad != '' {
		return 65533
	}
	if lo < 56320 || lo > 57343 {
		return 65533
	}
	return 65536 + (cp - 55296) * 1024 + (lo - 56320)
}

fn hex_value(c int) int {
	if c >= 48 && c <= 57 {
		return c - 48
	}
	if c >= 65 && c <= 70 {
		return c - 55
	}
	if c >= 97 && c <= 102 {
		return c - 87
	}
	return -1
}

fn (mut p Parser) parse_number() Value {
	start := p.pos
	mut sgn := false
	if strings.byte_at(p.src, p.pos) == 45 {
		sgn = true
		p.pos = p.pos + 1
	}
	mut digits := 0
	mut ival := i64(0)
	mut overflow := false
	for p.pos < p.src.len {
		c := strings.byte_at(p.src, p.pos)
		if c < 48 || c > 57 {
			break
		}
		d := i64(c - 48)
		if ival > (i64_max - d) / 10 {
			overflow = true
		}
		ival = ival * 10 + d
		digits = digits + 1
		p.pos = p.pos + 1
	}
	if digits == 0 {
		return p.fail(fill2(msg_bad_number, 'start', '${start}', 'pos', '${p.pos}'))
	}
	mut is_float := false
	mut frac := 0.0
	mut fscale := 1.0
	if p.pos < p.src.len && strings.byte_at(p.src, p.pos) == 46 {
		is_float = true
		p.pos = p.pos + 1
		mut fdigits := 0
		for p.pos < p.src.len {
			c := strings.byte_at(p.src, p.pos)
			if c < 48 || c > 57 {
				break
			}
			fscale = fscale * 10.0
			frac = frac * 10.0 + f64(c - 48)
			fdigits = fdigits + 1
			p.pos = p.pos + 1
		}
		if fdigits == 0 {
			return p.fail(fill2(msg_bad_number, 'start', '${start}', 'pos', '${p.pos}'))
		}
	}
	mut expv := 0
	if p.pos < p.src.len {
		c := strings.byte_at(p.src, p.pos)
		if c == 101 || c == 69 {
			is_float = true
			p.pos = p.pos + 1
			mut esign := 1
			if p.pos < p.src.len {
				c2 := strings.byte_at(p.src, p.pos)
				if c2 == 43 {
					p.pos = p.pos + 1
				} else if c2 == 45 {
					esign = -1
					p.pos = p.pos + 1
				}
			}
			mut edigits := 0
			mut ev := 0
			for p.pos < p.src.len {
				c3 := strings.byte_at(p.src, p.pos)
				if c3 < 48 || c3 > 57 {
					break
				}
				ev = ev * 10 + (c3 - 48)
				edigits = edigits + 1
				p.pos = p.pos + 1
			}
			if edigits == 0 {
				return p.fail(fill2(msg_bad_number, 'start', '${start}', 'pos', '${p.pos}'))
			}
			expv = esign * ev
		}
	}
	if !is_float && !overflow {
		mut n := ival
		if sgn {
			n = -n
		}
		return of_int(n)
	}
	mut f := f64(ival) + frac / fscale
	if sgn {
		f = -f
	}
	if expv != 0 {
		f = f * math.pow(10.0, f64(expv))
	}
	return of_float(f)
}
