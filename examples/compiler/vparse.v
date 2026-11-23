// vparse.v -- V-written parser (milestone 3 of the bootstrap)
// Emits the same postfix AST trace as `v001 <file> --ast`.
// No arrays/structs: the lexer is re-entered on demand and the token is
// packed into a small string: kind|next|plen|payload.

fn is_ws(c int) bool { return c <= 32 }
fn is_id0(c int) bool {
	if c == 95 { return true }
	if c >= 65 && c <= 90 { return true }
	if c >= 97 && c <= 122 { return true }
	return false
}
fn is_id(c int) bool {
	if is_id0(c) { return true }
	if c >= 48 && c <= 57 { return true }
	return false
}
fn is_digit(c int) bool { return c >= 48 && c <= 57 }
fn hexv(c int) int {
	if c >= 48 && c <= 57 { return c - 48 }
	if c >= 97 && c <= 102 { return c - 87 }
	if c >= 65 && c <= 70 { return c - 55 }
	return 0
}
fn seg(src string, a int, b int) string {
	mut s := ''
	mut k := a
	for k < b {
		s = s + chr(src[k])
		k++
	}
	return s
}
fn kw(s string) int {
	if s == 'fn' { return 1 }
	if s == 'if' { return 2 }
	if s == 'else' { return 3 }
	if s == 'for' { return 4 }
	if s == 'return' { return 5 }
	if s == 'mut' { return 6 }
	if s == 'true' { return 7 }
	if s == 'false' { return 8 }
	if s == 'break' { return 9 }
	if s == 'continue' { return 10 }
	return 0
}

// ---------------- token packing --------------------------------
fn tk(src string, p int) string {
	mut i := p
	mut n := src.len
	for i < n {
		mut c := src[i]
		if is_ws(c) {
			i++
			continue
		}
		if c == 47 && i + 1 < n && src[i + 1] == 47 {
			i = i + 2
			for i < n {
				if src[i] == 10 { break }
				i++
			}
			continue
		}
		break
	}
	if i >= n { return '0|' + str(i) + '|0|' }
	mut c := src[i]
	if is_id0(c) {
		mut j := i + 1
		for j < n {
			mut d := src[j]
			if !is_id(d) { break }
			j++
		}
		mut text := seg(src, i, j)
		mut k := kw(text)
		if k > 0 { return '5|' + str(j) + '|' + str(str(k).len) + '|' + str(k) }
		return '1|' + str(j) + '|' + str(j - i) + '|' + text
	}
	if is_digit(c) {
		mut j := i
		mut v := 0
		if src[i] == 48 && i + 1 < n && (src[i + 1] == 120 || src[i + 1] == 88) {
			j = i + 2
			for j < n {
				mut d := src[j]
				if hexv(d) < 0 { break }
				if !((d >= 48 && d <= 57) || (d >= 97 && d <= 102) || (d >= 65 && d <= 70)) { break }
				v = v * 16 + hexv(d)
				j++
			}
		} else {
			for j < n {
				mut d := src[j]
				if !is_digit(d) { break }
				v = v * 10 + (d - 48)
				j++
			}
		}
		mut sv := str(v)
		return '2|' + str(j) + '|' + str(sv.len) + '|' + sv
	}
	if c == 39 || c == 34 {
		mut quote := c
		mut j := i + 1
		mut text := ''
		for j < n {
			mut d := src[j]
			if d == quote { break }
			if d == 92 && j + 1 < n {
				j++
				mut e := src[j]
				if e == 110 { e = 10 } else if e == 116 { e = 9 } else if e == 114 { e = 13 } else if e == 48 { e = 0 }
				text = text + chr(e)
				j++
			} else {
				text = text + chr(d)
				j++
			}
		}
		if j < n { j++ }
		return '3|' + str(j) + '|' + str(text.len) + '|' + text
	}
	mut code := c
	mut j := i + 1
	if i + 1 < n {
		mut d := src[i + 1]
		if c == 58 && d == 61 { code = 300 } else if c == 61 && d == 61 { code = 301 } else if c == 33 && d == 61 { code = 302 } else if c == 60 && d == 61 { code = 303 } else if c == 62 && d == 61 { code = 304 } else if c == 38 && d == 38 { code = 305 } else if c == 124 && d == 124 { code = 306 } else if c == 43 && d == 43 { code = 307 } else if c == 45 && d == 45 { code = 308 }
		if code >= 300 { j = i + 2 }
	}
	mut sc := str(code)
	return '4|' + str(j) + '|' + str(sc.len) + '|' + sc
}

fn tok_kind(t string) int { return t[0] - 48 }
fn dec_after(t string, start int) int {
	mut i := start
	mut v := 0
	for i < t.len {
		mut c := t[i]
		if c == 124 { return v }
		v = v * 10 + (c - 48)
		i++
	}
	return v
}
fn after_dec(t string, start int) int {
	mut i := start
	for i < t.len {
		if t[i] == 124 { return i + 1 }
		i++
	}
	return i
}
fn tok_next(t string) int { return dec_after(t, 2) }
fn tok_plen(t string) int {
	mut a := after_dec(t, 2)
	return dec_after(t, a)
}
fn tok_poff(t string) int {
	mut a := after_dec(t, 2)
	return after_dec(t, a)
}
fn tok_ival(t string) int {
	mut o := tok_poff(t)
	mut i := o
	mut v := 0
	for i < t.len {
		mut c := t[i]
		if !is_digit(c) { return v }
		v = v * 10 + (c - 48)
		i++
	}
	return v
}
fn tok_text(t string) string {
	mut o := tok_poff(t)
	return seg(t, o, o + tok_plen(t))
}

// ---------------- AST printing helpers -------------------------
fn hdigit(v int) string {
	mut d := '0123456789abcdef'
	return chr(d[v])
}
fn hpair(b int) string { return hdigit(b / 16) + hdigit(b % 16) }
fn phex(s string, a int, b int) {
	mut k := a
	for k < b {
		print(hpair(s[k]))
		k++
	}
}
fn phex_tok(t string) { phex(t, tok_poff(t), tok_poff(t) + tok_plen(t)) }
fn tag(name string) { print('ast ' + name + ' ') }
fn finish() { println('') }
fn p_nil() { println('ast nil') }
fn p_bool(v int) { println('ast bool ' + str(v)) }
fn p_int(v int) { println('ast int ' + str(v)) }
fn p_un(op int) { println('ast un ' + str(op)) }
fn p_bin(op int) { println('ast bin ' + str(op)) }
fn p_inc(v int) { println('ast inc ' + str(v)) }
fn p_list() { println('ast list') }
fn p_block() { println('ast block') }
fn p_expr() { println('ast expr') }
fn p_if() { println('ast if') }
fn p_for() { println('ast for') }
fn p_ret() { println('ast return') }
fn p_break() { println('ast break') }
fn p_cont() { println('ast cont') }
fn p_len() { println('ast len') }
fn p_index() { println('ast index') }

// ---------------- token predicates -----------------------------
fn is_punct(src string, p int, code int) bool {
	mut t := tk(src, p)
	return tok_kind(t) == 4 && tok_ival(t) == code
}
fn is_kw(src string, p int, k int) bool {
	mut t := tk(src, p)
	return tok_kind(t) == 5 && tok_ival(t) == k
}
fn is_idtok(src string, p int) bool { return tok_kind(tk(src, p)) == 1 }
fn nextp(src string, p int) int { return tok_next(tk(src, p)) }

// ---------------- expressions ----------------------------------
fn parse_or(src string, p int) int {
	mut q := parse_and(src, p)
	for is_punct(src, q, 306) {
		q = nextp(src, q)
		q = parse_and(src, q)
		p_bin(306)
	}
	return q
}
fn parse_and(src string, p int) int {
	mut q := parse_cmp(src, p)
	for is_punct(src, q, 305) {
		q = nextp(src, q)
		q = parse_cmp(src, q)
		p_bin(305)
	}
	return q
}
fn cmp_code(src string, p int) int {
	mut t := tk(src, p)
	mut k := tok_kind(t)
	if k != 4 { return 0 }
	mut v := tok_ival(t)
	if v == 301 || v == 302 || v == 303 || v == 304 { return v }
	if v == 60 || v == 62 { return v }
	return 0
}
fn parse_cmp(src string, p int) int {
	mut q := parse_add(src, p)
	mut op := cmp_code(src, q)
	for op != 0 {
		q = nextp(src, q)
		q = parse_add(src, q)
		p_bin(op)
		op = cmp_code(src, q)
	}
	return q
}
fn parse_add(src string, p int) int {
	mut q := parse_mul(src, p)
	for is_punct(src, q, 43) || is_punct(src, q, 45) {
		mut op := 43
		if is_punct(src, q, 45) { op = 45 }
		q = nextp(src, q)
		q = parse_mul(src, q)
		p_bin(op)
	}
	return q
}
fn parse_mul(src string, p int) int {
	mut q := parse_unary(src, p)
	for is_punct(src, q, 42) || is_punct(src, q, 47) || is_punct(src, q, 37) {
		mut op := 42
		if is_punct(src, q, 47) { op = 47 }
		if is_punct(src, q, 37) { op = 37 }
		q = nextp(src, q)
		q = parse_unary(src, q)
		p_bin(op)
	}
	return q
}
fn parse_unary(src string, p int) int {
	if is_punct(src, p, 45) || is_punct(src, p, 33) {
		mut op := 45
		if is_punct(src, p, 33) { op = 33 }
		mut q := nextp(src, p)
		q = parse_unary(src, q)
		p_un(op)
		return q
	}
	return parse_postfix(src, p)
}
fn parse_postfix(src string, p int) int {
	mut q := parse_primary(src, p)
	mut again := 1
	for again > 0 {
		if is_punct(src, q, 46) {
			q = nextp(src, q)
			q = nextp(src, q)
			p_len()
		} else if is_punct(src, q, 91) {
			q = nextp(src, q)
			q = parse_expr(src, q)
			if is_punct(src, q, 93) { q = nextp(src, q) }
			p_index()
		} else {
			return q
		}
	}
	return q
}
fn parse_primary(src string, p int) int {
	mut t := tk(src, p)
	mut k := tok_kind(t)
	if k == 2 {
		p_int(tok_ival(t))
		return tok_next(t)
	}
	if k == 3 {
		print('ast str ' + str(tok_plen(t)) + ' ')
		phex_tok(t)
		finish()
		return tok_next(t)
	}
	if k == 5 {
		mut v := tok_ival(t)
		if v == 7 { p_bool(1) } else if v == 8 { p_bool(0) } else { p_bool(0) }
		return tok_next(t)
	}
	if k == 1 {
		mut q := tok_next(t)
		if is_punct(src, q, 40) {
			mut name := t
			q = nextp(src, q)
			mut argc := 0
			for !is_punct(src, q, 41) {
				q = parse_expr(src, q)
				p_list()
				argc++
				if is_punct(src, q, 44) { q = nextp(src, q) }
			}
			q = nextp(src, q)
			print('ast call ')
			phex_tok(name)
			print(' ')
			println(str(argc))
			return q
		}
		print('ast var ')
		phex_tok(t)
		finish()
		return q
	}
	if k == 4 && is_punct(src, p, 40) {
		mut q := nextp(src, p)
		q = parse_expr(src, q)
		if is_punct(src, q, 41) { q = nextp(src, q) }
		return q
	}
	return nextp(src, p)
}
fn parse_expr(src string, p int) int { return parse_or(src, p) }

// ---------------- statements -----------------------------------
fn parse_branch(src string, p int) int {
	if is_punct(src, p, 123) { return parse_block(src, p) }
	mut q := parse_stmt(src, p)
	p_list()
	p_block()
	return q
}
fn parse_block(src string, p int) int {
	mut q := p
	if is_punct(src, q, 123) { q = nextp(src, q) }
	for !is_punct(src, q, 125) && tok_kind(tk(src, q)) != 0 {
		q = parse_stmt(src, q)
		p_list()
	}
	if is_punct(src, q, 125) { q = nextp(src, q) }
	p_block()
	return q
}
fn parse_var_decl(src string, p int, is_mut int) int {
	mut t := tk(src, p)
	mut name := t
	mut q := tok_next(t)
	if is_punct(src, q, 61) { q = nextp(src, q) }
	if is_punct(src, q, 300) { q = nextp(src, q) }
	q = parse_expr(src, q)
	print('ast vardecl ')
	phex_tok(name)
	print(' ')
	println(str(is_mut))
	return q
}
fn parse_assign(src string, p int) int {
	mut t := tk(src, p)
	mut q := nextp(src, p)
	q = nextp(src, q)
	q = parse_expr(src, q)
	print('ast assign ')
	phex_tok(t)
	finish()
	return q
}
fn parse_if(src string, p int) int {
	mut q := nextp(src, p)
	if is_punct(src, q, 40) {
		q = nextp(src, q)
		q = parse_expr(src, q)
		if is_punct(src, q, 41) { q = nextp(src, q) }
	} else {
		q = parse_expr(src, q)
	}
	q = parse_branch(src, q)
	if is_kw(src, q, 3) {
		q = nextp(src, q)
		q = parse_branch(src, q)
	} else {
		p_nil()
	}
	p_if()
	return q
}
fn has_semi(src string, p int) bool {
	mut q := p
	for tok_kind(tk(src, q)) != 0 {
		if is_punct(src, q, 123) { return false }
		if is_punct(src, q, 59) { return true }
		q = nextp(src, q)
	}
	return false
}
fn parse_for(src string, p int) int {
	mut q := nextp(src, p)
	if is_punct(src, q, 123) {
		p_nil()
		p_bool(1)
		p_nil()
		q = parse_block(src, q)
		p_for()
		return q
	}
	if has_semi(src, q) {
		q = parse_stmt(src, q)
		if is_punct(src, q, 59) { q = nextp(src, q) }
		if is_punct(src, q, 59) {
			p_bool(1)
		} else {
			q = parse_expr(src, q)
		}
		if is_punct(src, q, 59) { q = nextp(src, q) }
		q = parse_simple(src, q)
		q = parse_block(src, q)
		p_for()
		return q
	}
	p_nil()
	q = parse_expr(src, q)
	p_nil()
	q = parse_block(src, q)
	p_for()
	return q
}
fn parse_return(src string, p int) int {
	mut q := nextp(src, p)
	if tok_kind(tk(src, q)) == 0 || is_punct(src, q, 125) {
		p_nil()
	} else {
		q = parse_expr(src, q)
	}
	p_ret()
	return q
}
fn parse_stmt(src string, p int) int {
	if is_kw(src, p, 2) { return parse_if(src, p) }
	if is_kw(src, p, 4) { return parse_for(src, p) }
	if is_kw(src, p, 5) { return parse_return(src, p) }
	if is_kw(src, p, 9) {
		p_break()
		return nextp(src, p)
	}
	if is_kw(src, p, 10) {
		p_cont()
		return nextp(src, p)
	}
	if is_kw(src, p, 6) {
		mut q := nextp(src, p)
		return parse_var_decl(src, q, 1)
	}
	if is_punct(src, p, 123) { return parse_block(src, p) }
	if is_idtok(src, p) {
		mut q := tok_next(tk(src, p))
		if is_punct(src, q, 300) { return parse_var_decl(src, p, 0) }
		if is_punct(src, q, 61) { return parse_assign(src, p) }
		if is_punct(src, q, 307) || is_punct(src, q, 308) {
			mut v := 1
			if is_punct(src, q, 308) { v = -1 }
			p_inc(v)
			return nextp(src, q)
		}
	}
	mut q := parse_expr(src, p)
	p_expr()
	return q
}
fn parse_simple(src string, p int) int {
	if is_idtok(src, p) {
		mut q := tok_next(tk(src, p))
		if is_punct(src, q, 61) {
			mut t := tk(src, p)
			q = nextp(src, q)
			q = parse_expr(src, q)
			print('ast assign ')
			phex_tok(t)
			finish()
			return q
		}
	}
	mut q := parse_expr(src, p)
	p_expr()
	return q
}

// ---------------- program / functions -------------------------
fn skip_type(src string, p int) int {
	mut q := p
	mut again := 1
	for again > 0 {
		mut t := tk(src, q)
		mut k := tok_kind(t)
		if k == 1 {
			q = tok_next(t)
			continue
		}
		if k == 4 {
			mut v := tok_ival(t)
			if v == 91 || v == 93 || v == 38 || v == 33 || v == 63 {
				q = tok_next(t)
				continue
			}
		}
		return q
	}
	return q
}
fn parse_fn(src string, p int) int {
	mut q := nextp(src, p)
	mut name := tk(src, q)
	q = tok_next(name)
	if is_punct(src, q, 40) { q = nextp(src, q) }
	mut np := 0
	for !is_punct(src, q, 41) {
		mut pt := tk(src, q)
		if tok_kind(pt) != 1 {
			q = nextp(src, q)
			continue
		}
		print('ast param ')
		phex_tok(pt)
		finish()
		np++
		q = tok_next(pt)
		q = skip_type(src, q)
		if is_punct(src, q, 44) { q = nextp(src, q) } else { break }
	}
	if is_punct(src, q, 41) { q = nextp(src, q) }
	// skip return type until '{'
	for !is_punct(src, q, 123) && tok_kind(tk(src, q)) != 0 {
		q = nextp(src, q)
	}
	print('ast fn ')
	phex_tok(name)
	print(' ')
	println(str(np))
	q = parse_block(src, q)
	return q
}
fn main() {
	mut k := 1
	if argc() > 2 { k = 2 }
	mut src := read_file(arg(k))
	mut q := 0
	for tok_kind(tk(src, q)) != 0 {
		q = parse_fn(src, q)
	}
}
