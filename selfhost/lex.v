// selfhost/lex.v -- the shared lexer (vlib/compiler/front.py) rewritten in the
// V subset, so the two can be diffed token by token (batch F1).
//
//   lex.exe <file.v>
//
// Prints one line per token, byte-identical with tests/dump_tokens.py:
//   tok <n> kind=<kind> line=<line> pos=<byte> digits=<n> val=<escaped>
//
// `pos` is a byte offset, `line` counts the newlines before the token, and
// `istr` renders its parts as `lit:...` / `expr:...` joined by `;`.
import os

struct Token {
mut:
	kind   string
	val    string
	pos    int
	digits int
	line   int
}

struct Lexer {
mut:
	src  string
	n    int
	i    int
	toks []Token
}

// ---------------------------------------------------------------- char classes

fn is_ws(c string) bool {
	if c == ' ' {
		return true
	}
	if c == chr(9) {
		return true
	}
	if c == chr(10) {
		return true
	}
	if c == chr(13) {
		return true
	}
	if c == chr(11) {
		return true
	}
	return c == chr(12)
}

fn is_digit(c string) bool {
	return c >= '0' && c <= '9'
}

fn is_lower(c string) bool {
	return c >= 'a' && c <= 'z'
}

fn is_upper(c string) bool {
	return c >= 'A' && c <= 'Z'
}

fn is_hex(c string) bool {
	if is_digit(c) {
		return true
	}
	if is_lower(c) {
		return c <= 'f'
	}
	if is_upper(c) {
		return c <= 'F'
	}
	return false
}

fn is_id0(c string) bool {
	if is_lower(c) {
		return true
	}
	if is_upper(c) {
		return true
	}
	return c == '_'
}

fn is_id(c string) bool {
	if is_id0(c) {
		return true
	}
	return is_digit(c)
}

fn digit_val(c string) int {
	mut k := 0
	for k < 10 {
		if c == '0123456789'[k] {
			return k
		}
		k++
	}
	return 0
}

fn hex_val(c string) int {
	if is_digit(c) {
		return digit_val(c)
	}
	mut k := 0
	for k < 6 {
		if c == 'abcdef'[k] {
			return 10 + k
		}
		if c == 'ABCDEF'[k] {
			return 10 + k
		}
		k++
	}
	return 0
}

fn is_keyword(w string) bool {
	if w == 'fn' {
		return true
	}
	if w == 'if' {
		return true
	}
	if w == 'else' {
		return true
	}
	if w == 'for' {
		return true
	}
	if w == 'return' {
		return true
	}
	if w == 'mut' {
		return true
	}
	if w == 'true' {
		return true
	}
	if w == 'false' {
		return true
	}
	if w == 'break' {
		return true
	}
	if w == 'continue' {
		return true
	}
	if w == 'struct' {
		return true
	}
	if w == 'interface' {
		return true
	}
	if w == 'in' {
		return true
	}
	if w == 'module' {
		return true
	}
	if w == 'import' {
		return true
	}
	if w == 'pub' {
		return true
	}
	if w == 'as' {
		return true
	}
	if w == 'is' {
		return true
	}
	if w == 'const' {
		return true
	}
	if w == 'enum' {
		return true
	}
	if w == 'type' {
		return true
	}
	if w == 'match' {
		return true
	}
	if w == 'defer' {
		return true
	}
	if w == 'assert' {
		return true
	}
	if w == 'or' {
		return true
	}
	if w == 'none' {
		return true
	}
	return w == 'unsafe'
}

// ---------------------------------------------------------------- text helpers

fn seg(s string, a int, b int) string {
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

fn esc(s string) string {
	mut out := ''
	mut k := 0
	for k < s.len {
		c := s[k]
		if c == '\\' {
			out = out + '\\\\'
		} else if c == chr(10) {
			out = out + '\\n'
		} else if c == chr(13) {
			out = out + '\\r'
		} else if c == chr(9) {
			out = out + '\\t'
		} else if c == chr(0) {
			out = out + '\\0'
		} else if c == ';' {
			out = out + '\\;'
		} else {
			out = out + c
		}
		k++
	}
	return out
}

fn trim_space(s string) string {
	mut a := 0
	mut b := s.len
	for a < b {
		if !is_ws(s[a]) {
			break
		}
		a++
	}
	for b > a {
		if !is_ws(s[b - 1]) {
			break
		}
		b--
	}
	return seg(s, a, b)
}

fn unescape(c string) string {
	if c == 'n' {
		return chr(10)
	}
	if c == 't' {
		return chr(9)
	}
	if c == 'r' {
		return chr(13)
	}
	if c == '0' {
		return chr(0)
	}
	return c
}

fn join_parts(kinds []string, texts []string) string {
	mut out := ''
	mut k := 0
	for k < kinds.len {
		if k > 0 {
			out = out + ';'
		}
		out = out + kinds[k] + ':' + esc(texts[k])
		k++
	}
	return out
}

// ---------------------------------------------------------------- lexer

fn (mut l Lexer) emit(kind string, val string, pos int, digits int) {
	t := Token{kind: kind, val: val, pos: pos, digits: digits, line: 0}
	l.toks << t
}

fn (l Lexer) peek(k int) string {
	j := l.i + k
	if j < 0 {
		return ''
	}
	if j >= l.n {
		return ''
	}
	return l.src[j]
}

fn (l Lexer) starts(op string) bool {
	if l.i + op.len > l.n {
		return false
	}
	mut k := 0
	for k < op.len {
		if l.src[l.i + k] != op[k] {
			return false
		}
		k++
	}
	return true
}

fn (l Lexer) name_chain(start int) int {
	mut j := start
	for j < l.n {
		if !is_id(l.src[j]) {
			break
		}
		j++
	}
	for j + 1 < l.n {
		if l.src[j] != '.' {
			break
		}
		if !is_id0(l.src[j + 1]) {
			break
		}
		j++
		for j < l.n {
			if !is_id(l.src[j]) {
				break
			}
			j++
		}
	}
	return j
}

fn read_interp(src string, n int, start int) (string, int) {
	mut depth := 1
	mut j := start + 1
	for j < n {
		c := src[j]
		if c == '\'' || c == '"' {
			q := c
			j++
			for j < n {
				if src[j] == q {
					break
				}
				if src[j] == '\\' {
					j = j + 2
				} else {
					j++
				}
			}
			j++
			continue
		}
		if c == '{' {
			depth++
		}
		if c == '}' {
			depth--
			if depth == 0 {
				return seg(src, start + 1, j), j + 1
			}
		}
		j++
	}
	return '', start
}

fn (mut l Lexer) lex_raw(quote string) {
	start := l.i
	mut j := l.i + 2
	for j < l.n {
		if l.src[j] == quote {
			break
		}
		j++
	}
	if j >= l.n {
		eprintln('lex: unterminated raw string')
		exit(1)
	}
	l.emit('str', seg(l.src, start + 2, j), start, 0)
	l.i = j + 1
}

fn (mut l Lexer) lex_string(quote string) {
	start := l.i
	l.i = l.i + 1
	mut buf := ''
	mut kinds := []string{}
	mut texts := []string{}
	mut has_expr := false
	mut bad := false
	for l.i < l.n {
		c := l.src[l.i]
		if c == quote {
			break
		}
		if c == '\\' && l.i + 1 < l.n {
			buf = buf + unescape(l.src[l.i + 1])
			l.i = l.i + 2
			continue
		}
		if c == '$' {
			if l.peek(1) == '{' {
				raw, end := read_interp(l.src, l.n, l.i + 1)
				text := trim_space(raw)
				if text.len == 0 {
					bad = true
					break
				}
				if buf.len > 0 {
					kinds << 'lit'
					texts << buf
					buf = ''
				}
				kinds << 'expr'
				texts << text
				has_expr = true
				l.i = end
				continue
			}
			if is_id0(l.peek(1)) {
				j := l.name_chain(l.i + 1)
				if buf.len > 0 {
					kinds << 'lit'
					texts << buf
					buf = ''
				}
				kinds << 'expr'
				texts << seg(l.src, l.i + 1, j)
				has_expr = true
				l.i = j
				continue
			}
		}
		buf = buf + c
		l.i = l.i + 1
	}
	if bad || l.i >= l.n {
		eprintln('lex: unterminated string literal')
		exit(1)
	}
	l.i = l.i + 1
	if buf.len > 0 {
		kinds << 'lit'
		texts << buf
	}
	if has_expr {
		l.emit('istr', 'istr(' + join_parts(kinds, texts) + ')', start, 0)
		return
	}
	mut text := ''
	mut k := 0
	for k < kinds.len {
		text = text + texts[k]
		k++
	}
	l.emit('str', text, start, 0)
}

fn (mut l Lexer) lex_number() {
	start := l.i
	hexed := l.src[l.i] == '0' && (l.peek(1) == 'x' || l.peek(1) == 'X')
	mut value := 0
	if hexed {
		l.i = l.i + 2
		for l.i < l.n {
			if !is_hex(l.src[l.i]) {
				break
			}
			value = value * 16 + hex_val(l.src[l.i])
			l.i = l.i + 1
		}
		l.emit('int', str(value), start, 0)
		return
	}
	for l.i < l.n {
		if !is_digit(l.src[l.i]) {
			break
		}
		value = value * 10 + digit_val(l.src[l.i])
		l.i = l.i + 1
	}
	l.emit('int', str(value), start, l.i - start)
}

fn (mut l Lexer) lex_word() {
	start := l.i
	for l.i < l.n {
		if !is_id(l.src[l.i]) {
			break
		}
		l.i = l.i + 1
	}
	word := seg(l.src, start, l.i)
	if is_keyword(word) {
		l.emit('kw', word, start, 0)
		return
	}
	l.emit('id', word, start, 0)
}

fn (mut l Lexer) lex_op() {
	ops := ['...', ':=', '==', '!=', '<=', '>=', '&&', '||', '++', '--', '..', '<<', '>>']
	mut k := 0
	for k < ops.len {
		if l.starts(ops[k]) {
			l.emit('p', ops[k], l.i, 0)
			l.i = l.i + ops[k].len
			return
		}
		k++
	}
	l.emit('p', l.src[l.i], l.i, 0)
	l.i = l.i + 1
}

fn (mut l Lexer) assign_lines() {
	mut nls := []int{}
	mut k := 0
	for k < l.n {
		if l.src[k] == chr(10) {
			nls << k
		}
		k++
	}
	mut cursor := 0
	mut t := 0
	for t < l.toks.len {
		p := l.toks[t].pos
		for cursor < nls.len {
			if nls[cursor] >= p {
				break
			}
			cursor++
		}
		l.toks[t].line = cursor + 1
		t++
	}
}

fn (mut l Lexer) run() {
	for l.i < l.n {
		c := l.src[l.i]
		if is_ws(c) {
			l.i = l.i + 1
			continue
		}
		if c == '/' && l.peek(1) == '/' {
			for l.i < l.n {
				if l.src[l.i] == chr(10) {
					break
				}
				l.i = l.i + 1
			}
			continue
		}
		if c == '\'' || c == '"' {
			l.lex_string(c)
			continue
		}
		if c == 'r' && (l.peek(1) == '\'' || l.peek(1) == '"') {
			l.lex_raw(l.peek(1))
			continue
		}
		if is_digit(c) {
			l.lex_number()
			continue
		}
		if is_id0(c) {
			l.lex_word()
			continue
		}
		l.lex_op()
	}
	l.emit('eof', '', l.n, 0)
	l.assign_lines()
}

fn main() {
	// The C backend injects the program's own source path as args[1], so the
	// file to lex is the first real argument.
	args := os.args()
	if args.len < 3 {
		eprintln('usage: lex.exe <file.v>')
		exit(2)
	}
	src := os.read_file(args[2])
	mut l := Lexer{src: src, n: src.len, i: 0, toks: []Token{}}
	l.run()
	mut idx := 0
	for idx < l.toks.len {
		t := l.toks[idx]
		// `istr` carries its rendered parts; everything else is escaped here so
		// punctuation and string bodies follow the same rule as the Python side.
		mut val := t.val
		if t.kind != 'istr' {
			val = esc(t.val)
		}
		println('tok ' + str(idx) + ' kind=' + t.kind + ' line=' + str(t.line) +
			' pos=' + str(t.pos) + ' digits=' + str(t.digits) + ' val=' + val)
		idx++
	}
}