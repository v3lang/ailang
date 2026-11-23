// vgen.v -- V-written code generator (bootstrap milestone 6)
// Reads a V 0.0.1 source file and writes GAS Intel assembly to stdout.
// Output links against vlib/compiler/rt.s + data.s exactly like vc.py:
//   bin/vgen file.v > file.s
//   as --64 -I vlib/compiler file.s -o file.o
//   ld -o file file.o bin/obj/rt.o bin/obj/rt_linux.o bin/obj/data.o
//
// The parser is a single-pass recursive descent parser (same token rules as
// vlex/vparse). Codegen state lives in a flat []string so that every helper
// can take one mutable state array plus the output line array.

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
	if s == 'struct' { return 11 }
	return 0
}

// ---------------- token packing (same as vparse.v) --------------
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
fn t_is_punct(src string, p int, code int) bool {
	mut t := tk(src, p)
	return tok_kind(t) == 4 && tok_ival(t) == code
}
fn t_is_kw(src string, p int, k int) bool {
	mut t := tk(src, p)
	return tok_kind(t) == 5 && tok_ival(t) == k
}
fn t_is_id(src string, p int) bool { return tok_kind(tk(src, p)) == 1 }
fn t_next(src string, p int) int { return tok_next(tk(src, p)) }

// ---------------- codegen state ---------------------------------
// g indices
// 0 label counter, 1 string count, 2 var count, 3 struct count,
// 4 field count, 5 loop depth, 6 current fn, 7 last type
// vars at 64 + i*3 (name,type,mut)
// structs at 256 + i*5 (name,size,align,field_start,field_count)
// fields at 336 + i*4 (name,offset,type,struct_name)
// strings at 1024 + i*2 (label,text)
// loops at 3072 + i*3 (start,continue,end)
// messages at 700 (count at 700, key/value pairs from 702)
fn num(s string) int {
	mut v := 0
	mut i := 0
	for i < s.len {
		mut c := s[i]
		if c < 48 || c > 57 { return v }
		v = v * 10 + (c - 48)
		i++
	}
	return v
}
fn fillg(g, n int) {
	for g.len < n { g.push('') }
}
fn emit(g, s string) {
	mut out := g[9]
	out.push(s)
}
fn newlab(g) string {
	mut n := num(g[0]) + 1
	g[0] = str(n)
	return '.Lg' + str(n)
}
fn find_sub(s string, from int, pat string) int {
	mut i := from
	mut n := s.len
	mut m := pat.len
	for i + m <= n {
		mut j := 0
		mut ok := true
		for j < m {
			if s[i + j] != pat[j] {
				ok = false
				break
			}
			j++
		}
		if ok { return i }
		i++
	}
	return -1
}
fn load_msgs(g, path string) {
	mut src := read_file(path)
	mut i := 0
	mut n := src.len
	mut count := 0
	for i < n {
		mut line_end := i
		for line_end < n && src[line_end] != 10 { line_end++ }
		mut a := i
		for a < line_end && (src[a] == 32 || src[a] == 9) { a++ }
		mut c := a
		for c < line_end && src[c] != 58 { c++ }
		if c < line_end {
			mut key := seg(src, a, c)
			mut q := find_sub(src, c, '.asciz "')
			if q >= 0 && q < line_end {
				mut vs := q + 8
				mut ve := vs
				mut closed := -1
				for ve < line_end {
					if src[ve] == 34 && (ve == vs || src[ve - 1] != 92) {
						closed = ve
						break
					}
					ve++
				}
				if closed >= 0 {
					g[702 + count * 2] = key
					g[703 + count * 2] = seg(src, vs, closed)
					count++
				}
			}
		}
		i = line_end + 1
	}
	g[700] = str(count)
}
fn msg_get(g, key string) string {
	mut i := 0
	mut n := num(g[700])
	for i < n {
		if g[702 + i * 2] == key { return g[703 + i * 2] }
		i++
	}
	return key
}
fn die(g, key string) {
	eprintln(msg_get(g, 'msg_vgen_prefix') + msg_get(g, key))
	exit(1)
}
fn die_val(g, key string, val string) {
	eprintln(msg_get(g, 'msg_vgen_prefix') + msg_get(g, key) + msg_get(g, 'colon') + val)
	exit(1)
}
fn die_suffix(g, key string, val string) {
	eprintln(msg_get(g, 'msg_vgen_prefix') + msg_get(g, key) + val)
	exit(1)
}
fn die_field(g, field string, parent string) {
	eprintln(msg_get(g, 'msg_vgen_prefix') + msg_get(g, 'msg_vgen_unknown_field') + field +
		msg_get(g, 'msg_vgen_in') + parent)
	exit(1)
}
fn die_infer(g, field string, q int) {
	eprintln(msg_get(g, 'msg_vgen_prefix') + msg_get(g, 'msg_vgen_infer_struct') + field +
		msg_get(g, 'msg_vgen_q') + str(q))
	exit(1)
}
fn var_slot(g, name string) int {
	mut i := 0
	mut n := num(g[2])
	for i < n {
		if g[64 + i * 3] == name { return i }
		i++
	}
	return -1
}
fn var_type(g, name string) string {
	mut i := var_slot(g, name)
	if i < 0 { return '' }
	return g[64 + i * 3 + 1]
}
fn var_mut(g, name string) int {
	mut i := var_slot(g, name)
	if i < 0 { return 0 }
	return num(g[64 + i * 3 + 2])
}
fn declare(g, name string, typ string) int {
	mut m := num(g[12])
	mut i := var_slot(g, name)
	if i >= 0 {
		g[64 + i * 3 + 1] = typ
		g[64 + i * 3 + 2] = str(m)
		return i
	}
	i = num(g[2])
	if i >= 64 { die(g, 'msg_vgen_locals') }
	g[2] = str(i + 1)
	g[64 + i * 3] = name
	g[64 + i * 3 + 1] = typ
	g[64 + i * 3 + 2] = str(m)
	return i
}
fn var_mark_mut(g, name string) {
	mut i := var_slot(g, name)
	if i >= 0 { g[64 + i * 3 + 2] = '1' }
}
fn var_off(i int) int { return 16 * (i + 1) }
fn st_find(g, name string) int {
	mut i := 0
	mut n := num(g[3])
	for i < n {
		if g[256 + i * 5] == name { return i }
		i++
	}
	return -1
}
fn st_size(g, sid int) int { return num(g[256 + sid * 5 + 1]) }
fn st_align(g, sid int) int { return num(g[256 + sid * 5 + 2]) }
fn st_fstart(g, sid int) int { return num(g[256 + sid * 5 + 3]) }
fn st_fcount(g, sid int) int { return num(g[256 + sid * 5 + 4]) }
fn fld_find(g, sid int, name string) int {
	mut a := st_fstart(g, sid)
	mut n := st_fcount(g, sid)
	mut i := 0
	for i < n {
		if g[336 + (a + i) * 4] == name { return a + i }
		i++
	}
	return -1
}
fn fld_name(g, fi int) string { return g[336 + fi * 4] }
fn fld_off(g, fi int) int { return num(g[336 + fi * 4 + 1]) }
fn fld_type(g, fi int) string { return g[336 + fi * 4 + 2] }
fn is_array_type(t string) int {
	if t.len >= 2 {
		if t[0] == 91 && t[1] == 93 { return 1 }
	}
	return 0
}
fn type_size(g, t string) int {
	if is_array_type(t) > 0 { return 8 }
	if t == 'int' || t == 'i64' || t == 'u64' || t == 'f64' || t == 'string' { return 8 }
	if t == 'i32' || t == 'u32' || t == 'f32' || t == 'rune' { return 4 }
	if t == 'i16' || t == 'u16' { return 2 }
	if t == 'i8' || t == 'u8' || t == 'byte' || t == 'bool' { return 1 }
	mut sid := st_find(g, t)
	if sid >= 0 { return st_size(g, sid) }
	return 8
}
fn type_align(g, t string) int {
	if is_array_type(t) > 0 { return 8 }
	if t == 'int' || t == 'i64' || t == 'u64' || t == 'f64' || t == 'string' { return 8 }
	if t == 'i32' || t == 'u32' || t == 'f32' || t == 'rune' { return 4 }
	if t == 'i16' || t == 'u16' { return 2 }
	if t == 'i8' || t == 'u8' || t == 'byte' || t == 'bool' { return 1 }
	mut sid := st_find(g, t)
	if sid >= 0 { return st_align(g, sid) }
	return 8
}
fn align_up(n int, a int) int {
	if a <= 1 { return n }
	return ((n + a - 1) / a) * a
}
fn type_id(g, t string) int {
	mut sid := st_find(g, t)
	if sid >= 0 { return 100 + sid }
	return -1
}
fn scalar_tag(t string) int {
	if is_array_type(t) > 0 { return 3 }
	if t == 'int' { return 0 }
	if t == 'string' { return 1 }
	if t == 'bool' { return 2 }
	if t == 'i8' { return 10 }
	if t == 'i16' { return 11 }
	if t == 'i32' || t == 'rune' { return 12 }
	if t == 'i64' { return 13 }
	if t == 'u8' || t == 'byte' { return 14 }
	if t == 'u16' { return 15 }
	if t == 'u32' { return 16 }
	if t == 'u64' { return 17 }
	if t == 'f32' { return 18 }
	if t == 'f64' { return 19 }
	return -1
}
fn int_width(t string) int {
	if t == 'i8' || t == 'u8' { return 1 }
	if t == 'i16' || t == 'u16' { return 2 }
	if t == 'i32' || t == 'u32' { return 4 }
	return 8
}
fn is_unsigned(t string) int {
	if t == 'u8' || t == 'u16' || t == 'u32' || t == 'u64' { return 1 }
	return 0
}
fn int_type(w int, uns int) string {
	if w == 1 { if uns > 0 { return 'u8' } return 'i8' }
	if w == 2 { if uns > 0 { return 'u16' } return 'i16' }
	if w == 4 { if uns > 0 { return 'u32' } return 'i32' }
	if uns > 0 { return 'u64' }
	return 'i64'
}
fn num_type(l string, r string) string {
	if l == 'f32' || l == 'f64' || r == 'f32' || r == 'f64' { return 'f64' }
	if l == 'string' || r == 'string' { return 'string' }
	if l == r { return l }
	if l == 'int' { return r }
	if r == 'int' { return l }
	if l == '' { return r }
	if r == '' { return l }
	mut lw := int_width(l)
	mut rw := int_width(r)
	mut lu := is_unsigned(l)
	mut ru := is_unsigned(r)
	if lw != rw {
		if lw > rw { return int_type(lw, lu) }
		return int_type(rw, ru)
	}
	if lu == ru { return int_type(lw, lu) }
	if lw < 8 { return int_type(lw * 2, 0) }
	return 'i64'
}
fn strlit(g, text string) string {
	mut n := num(g[1])
	if n >= 1024 { die(g, 'msg_vgen_strings') }
	g[1] = str(n + 1)
	mut lab := '.Lgstr' + str(n)
	g[1024 + n * 2] = lab
	g[1024 + n * 2 + 1] = text
	return lab
}
fn loop_push(g, start string, cont string) {
	mut end := g[13]
	mut d := num(g[5])
	if d >= 170 { die(g, 'msg_vgen_loops') }
	g[3072 + d * 3] = start
	g[3072 + d * 3 + 1] = cont
	g[3072 + d * 3 + 2] = end
	g[5] = str(d + 1)
}
fn loop_pop(g) {
	mut d := num(g[5])
	if d > 0 { g[5] = str(d - 1) }
}
fn loop_start(g) string {
	mut d := num(g[5])
	if d <= 0 { return '' }
	return g[3072 + (d - 1) * 3]
}
fn loop_cont(g) string {
	mut d := num(g[5])
	if d <= 0 { return '' }
	return g[3072 + (d - 1) * 3 + 1]
}
fn loop_end(g) string {
	mut d := num(g[5])
	if d <= 0 { return '' }
	return g[3072 + (d - 1) * 3 + 2]
}

// ---------------- struct declarations ---------------------------
fn fn_ret(g, name string) string {
	mut i := 0
	for i < 256 {
		if g[3584 + i * 2] == name { return g[3584 + i * 2 + 1] }
		i++
	}
	return ''
}

fn fn_setret(g, name string, ty string) {
	mut i := 0
	for i < 256 {
		if g[3584 + i * 2] == name {
			g[3584 + i * 2 + 1] = ty
			return
		}
		i++
	}
	i = 0
	for i < 256 {
		if g[3584 + i * 2] == '' {
			g[3584 + i * 2] = name
			g[3584 + i * 2 + 1] = ty
			return
		}
		i++
	}
	die(g, 'msg_vgen_rettypes')
}

fn parse_struct(src string, p int, g) int {
	mut q := t_next(src, p)
	mut name := tok_text(tk(src, q))
	q = t_next(src, q)
	if t_is_punct(src, q, 123) { q = t_next(src, q) }
	mut sid := st_find(g, name)
	if sid < 0 {
		sid = num(g[3])
		if sid >= 16 { die(g, 'msg_vgen_structs') }
		g[3] = str(sid + 1)
		g[256 + sid * 5] = name
		g[256 + sid * 5 + 1] = '0'
		g[256 + sid * 5 + 2] = '1'
		g[256 + sid * 5 + 3] = str(num(g[4]))
		g[256 + sid * 5 + 4] = '0'
	}
	mut off := 0
	mut al := 1
	mut nf := 0
	for !t_is_punct(src, q, 125) && tok_kind(tk(src, q)) != 0 {
		mut fnm := tok_text(tk(src, q))
		q = t_next(src, q)
		mut ft := ''
		if t_is_punct(src, q, 91) {
			q = t_next(src, q)
			if t_is_punct(src, q, 93) { q = t_next(src, q) }
			ft = '[]' + tok_text(tk(src, q))
		} else {
			ft = tok_text(tk(src, q))
		}
		q = t_next(src, q)
		mut sz := type_size(g, ft)
		mut fa := type_align(g, ft)
		off = align_up(off, fa)
		mut fi := num(g[4])
		if fi >= 64 { die(g, 'msg_vgen_fields') }
		g[4] = str(fi + 1)
		g[336 + fi * 4] = fnm
		g[336 + fi * 4 + 1] = str(off)
		g[336 + fi * 4 + 2] = ft
		off = off + sz
		if fa > al { al = fa }
		nf++
		if t_is_punct(src, q, 44) { q = t_next(src, q) }
	}
	if t_is_punct(src, q, 125) { q = t_next(src, q) }
	g[256 + sid * 5 + 1] = str(align_up(off, al))
	g[256 + sid * 5 + 2] = str(al)
	g[256 + sid * 5 + 4] = str(nf)
	return q
}

// ---------------- expression codegen ---------------------------
// A function can only return one value, so every parse_* returns its V type
// as a string and stores the next source position in g[8].
fn parse_primary(src string, p int, g) string {
	mut t := tk(src, p)
	mut k := tok_kind(t)
	if k == 2 && t_is_punct(src, tok_next(t), 46) {
		mut fp := t_next(src, tok_next(t))
		mut ft := tk(src, fp)
		if tok_kind(ft) == 2 {
			mut frac := tok_ival(ft)
			mut digits := tok_plen(ft)
			emit(g, 'mov rdi, ' + str(tok_ival(t)))
			emit(g, 'mov rsi, ' + str(frac))
			emit(g, 'mov rdx, ' + str(digits))
			emit(g, 'call rt_f64_make')
			emit(g, 'mov rdx, rax')
			emit(g, 'mov eax, 19')
			g[8] = str(tok_next(ft))
			return 'f64'
		}
	}
	if k == 2 {
		emit(g, 'mov edx, ' + str(tok_ival(t)))
		emit(g, 'mov eax, 0')
		g[8] = str(tok_next(t))
		return 'int'
	}
	if k == 3 {
		mut lab := strlit(g, tok_text(t))
		emit(g, 'lea rdx, [rip + ' + lab + ']')
		emit(g, 'mov eax, 1')
		g[8] = str(tok_next(t))
		return 'string'
	}
	if k == 5 {
		mut v := tok_ival(t)
		if v == 7 {
			emit(g, 'mov edx, 1')
			emit(g, 'mov eax, 2')
			g[8] = str(tok_next(t))
			return 'bool'
		}
		if v == 8 {
			emit(g, 'mov edx, 0')
			emit(g, 'mov eax, 2')
			g[8] = str(tok_next(t))
			return 'bool'
		}
	}
	if k == 1 {
		mut name := tok_text(t)
		mut q := tok_next(t)
		if t_is_punct(src, q, 40) {
			g[10] = name
			return parse_call(src, q, g)
		}
		if t_is_punct(src, q, 123) {
			mut sid := st_find(g, name)
			if sid >= 0 {
				g[10] = name
				g[11] = str(sid)
				return parse_struct_lit(src, q, g)
			}
		}
		mut i := var_slot(g, name)
		if i < 0 { die_val(g, 'msg_undef_var', name) }
		emit(g, 'mov rax, qword ptr [rbp - ' + str(var_off(i)) + ']')
		emit(g, 'mov rdx, qword ptr [rbp - ' + str(var_off(i) - 8) + ']')
		g[8] = str(q)
		return var_type(g, name)
	}
	if k == 4 && t_is_punct(src, p, 40) {
		mut q := t_next(src, p)
		mut ty := parse_expr_impl(src, q, g)
		q = num(g[8])
		if t_is_punct(src, q, 41) { q = t_next(src, q) }
		g[8] = str(q)
		return ty
	}
	if k == 4 && t_is_punct(src, p, 91) {
		return parse_array_lit(src, p, g)
	}
	die_val(g, 'msg_vgen_syntax', str(p))
	return ''
}

fn parse_postfix(src string, p int, g) string {
	mut ty := parse_primary(src, p, g)
	mut q := num(g[8])
	mut again := 1
	for again > 0 {
		if t_is_punct(src, q, 46) {
			mut dot := t_next(src, q)
			mut nm := tok_text(tk(src, dot))
			q = t_next(src, dot)
			if nm == 'len' {
				if ty == 'string' {
					emit(g, 'mov rdi, rdx')
					emit(g, 'call rt_strlen')
					emit(g, 'mov rdx, rax')
					emit(g, 'mov eax, 0')
				} else if ty == '' {
					mut lstr := newlab(g)
					mut larr := newlab(g)
					mut ldone := newlab(g)
					emit(g, 'cmp rax, 1')
					emit(g, 'je ' + lstr)
					emit(g, 'cmp rax, 3')
					emit(g, 'je ' + larr)
					emit(g, 'jmp .Ltyperr')
					emit(g, lstr + ':')
					emit(g, 'mov rdi, rdx')
					emit(g, 'call rt_strlen')
					emit(g, 'mov rdx, rax')
					emit(g, 'mov eax, 0')
					emit(g, 'jmp ' + ldone)
					emit(g, larr + ':')
					emit(g, 'mov rdx, qword ptr [rdx]')
					emit(g, 'mov eax, 0')
					emit(g, ldone + ':')
				} else {
					emit(g, 'mov rdx, qword ptr [rdx]')
					emit(g, 'mov eax, 0')
				}
				ty = 'int'
			} else if nm == 'push' {
				if t_is_punct(src, q, 40) { q = t_next(src, q) }
				emit(g, 'push rdx')
				mut aty := parse_expr_impl(src, q, g)
				q = num(g[8])
				if t_is_punct(src, q, 41) { q = t_next(src, q) }
				emit(g, 'mov rsi, rax')
				emit(g, 'pop rdi')
				emit(g, 'push rdi')
				emit(g, 'call rt_arr_push')
				emit(g, 'pop rdx')
				emit(g, 'mov eax, 3')
				ty = 'arr'
			} else {
				mut sid := st_find(g, ty)
				if sid < 0 { die_infer(g, nm, q) }
				mut fi := fld_find(g, sid, nm)
				if fi < 0 { die_field(g, nm, ty) }
				mut ft := fld_type(g, fi)
				emit(g, 'add rdx, ' + str(fld_off(g, fi)))
				mut ftag := scalar_tag(ft)
				if ftag >= 0 {
					emit(g, 'mov rdi, rdx')
					emit(g, 'mov rsi, ' + str(ftag))
					emit(g, 'call rt_load_scalar_field')
				} else {
					mut ftid := type_id(g, ft)
					if ftid < 0 { die_val(g, 'msg_vgen_field_type', ft) }
					emit(g, 'mov eax, ' + str(ftid))
				}
				ty = ft
			}
		} else if t_is_punct(src, q, 91) {
			q = t_next(src, q)
			if ty == 'string' {
				emit(g, 'push rdx')
				mut ity := parse_expr_impl(src, q, g)
				q = num(g[8])
				if t_is_punct(src, q, 93) { q = t_next(src, q) }
				emit(g, 'cmp rax, 0')
				emit(g, 'jne .Ltyperr')
				emit(g, 'test rdx, rdx')
				emit(g, 'js .Ltyperr')
				emit(g, 'mov rcx, rdx')
				emit(g, 'pop rdi')
				emit(g, 'xor rax, rax')
				mut lp := newlab(g)
				mut dn := newlab(g)
				emit(g, lp + ':')
				emit(g, 'cmp byte ptr [rdi + rax], 0')
				emit(g, 'je ' + dn)
				emit(g, 'inc rax')
				emit(g, 'jmp ' + lp)
				emit(g, dn + ':')
				emit(g, 'cmp rcx, rax')
				emit(g, 'jae .Ltyperr')
				emit(g, 'movzx edx, byte ptr [rdi + rcx]')
				emit(g, 'mov eax, 0')
				ty = 'int'
			} else if ty == '' {
				emit(g, 'push rax')
				emit(g, 'push rdx')
				mut ity := parse_expr_impl(src, q, g)
				q = num(g[8])
				if t_is_punct(src, q, 93) { q = t_next(src, q) }
				emit(g, 'cmp rax, 0')
				emit(g, 'jne .Ltyperr')
				emit(g, 'mov rcx, rdx')
				emit(g, 'pop rdi')
				emit(g, 'pop rax')
				mut istr := newlab(g)
				mut iarr := newlab(g)
				mut idn := newlab(g)
				emit(g, 'cmp rax, 1')
				emit(g, 'je ' + istr)
				emit(g, 'cmp rax, 3')
				emit(g, 'je ' + iarr)
				emit(g, 'jmp .Ltyperr')
				emit(g, istr + ':')
				emit(g, 'xor rax, rax')
				mut lp2 := newlab(g)
				mut dn2 := newlab(g)
				emit(g, lp2 + ':')
				emit(g, 'cmp byte ptr [rdi + rax], 0')
				emit(g, 'je ' + dn2)
				emit(g, 'inc rax')
				emit(g, 'jmp ' + lp2)
				emit(g, dn2 + ':')
				emit(g, 'cmp rcx, rax')
				emit(g, 'jae .Ltyperr')
				emit(g, 'movzx edx, byte ptr [rdi + rcx]')
				emit(g, 'mov eax, 0')
				emit(g, 'jmp ' + idn)
				emit(g, iarr + ':')
				emit(g, 'mov rsi, rcx')
				emit(g, 'push rdi')
				emit(g, 'call rt_arr_get')
				emit(g, 'pop rdi')
				emit(g, idn + ':')
				ty = ''
			} else {
				emit(g, 'push rdx')
				mut ity := parse_expr_impl(src, q, g)
				q = num(g[8])
				if t_is_punct(src, q, 93) { q = t_next(src, q) }
				emit(g, 'cmp rax, 0')
				emit(g, 'jne .Ltyperr')
				emit(g, 'mov rsi, rdx')
				emit(g, 'pop rdi')
				emit(g, 'call rt_arr_get')
				ty = ''
			}
		} else {
			again = 0
		}
	}
	g[8] = str(q)
	return ty
}

fn parse_unary(src string, p int, g) string {
	if t_is_punct(src, p, 45) {
		mut q := t_next(src, p)
		mut ty := parse_unary(src, q, g)
		emit(g, 'mov rdi, rax')
		emit(g, 'mov rsi, rdx')
		emit(g, 'call rt_num_neg')
		return ty
	}
	if t_is_punct(src, p, 33) {
		mut q := t_next(src, p)
		mut ty := parse_unary(src, q, g)
		emit(g, 'cmp rax, 2')
		emit(g, 'jne .Ltyperr')
		emit(g, 'xor rdx, 1')
		emit(g, 'mov eax, 2')
		return 'bool'
	}
	return parse_postfix(src, p, g)
}

fn parse_mul(src string, p int, g) string {
	mut ty := parse_unary(src, p, g)
	mut q := num(g[8])
	for t_is_punct(src, q, 42) || t_is_punct(src, q, 47) || t_is_punct(src, q, 37) {
		mut op := 42
		if t_is_punct(src, q, 47) { op = 47 }
		if t_is_punct(src, q, 37) { op = 37 }
		emit(g, 'push rax')
		emit(g, 'push rdx')
		q = t_next(src, q)
		mut rt := parse_unary(src, q, g)
		q = num(g[8])
		emit(g, 'pop rcx')
		emit(g, 'pop rbx')
		emit(g, 'mov r8, rdx')
		emit(g, 'mov edi, ' + str(op))
		emit(g, 'mov rsi, rbx')
		emit(g, 'mov rdx, rcx')
		emit(g, 'mov rcx, rax')
		emit(g, 'call rt_bin_op')
		ty = num_type(ty, rt)
	}
	g[8] = str(q)
	return ty
}
fn parse_add(src string, p int, g) string {
	mut ty := parse_mul(src, p, g)
	mut q := num(g[8])
	for t_is_punct(src, q, 43) || t_is_punct(src, q, 45) {
		mut op := 43
		if t_is_punct(src, q, 45) { op = 45 }
		emit(g, 'push rax')
		emit(g, 'push rdx')
		q = t_next(src, q)
		mut rt := parse_mul(src, q, g)
		q = num(g[8])
		emit(g, 'pop rcx')
		emit(g, 'pop rbx')
		emit(g, 'mov r8, rdx')
		emit(g, 'mov edi, ' + str(op))
		emit(g, 'mov rsi, rbx')
		emit(g, 'mov rdx, rcx')
		emit(g, 'mov rcx, rax')
		emit(g, 'call rt_bin_op')
		ty = num_type(ty, rt)
	}
	g[8] = str(q)
	return ty
}
fn parse_cmp(src string, p int, g) string {
	mut ty := parse_add(src, p, g)
	mut q := num(g[8])
	mut op := 0
	mut t := tk(src, q)
	if tok_kind(t) == 4 {
		mut v := tok_ival(t)
		if v == 301 || v == 302 || v == 303 || v == 304 || v == 60 || v == 62 { op = v }
	}
	for op != 0 {
		emit(g, 'push rax')
		emit(g, 'push rdx')
		q = t_next(src, q)
		mut rt := parse_add(src, q, g)
		q = num(g[8])
		emit(g, 'pop rcx')
		emit(g, 'pop rbx')
		emit(g, 'mov r8, rdx')
		emit(g, 'mov edi, ' + str(op))
		emit(g, 'mov rsi, rbx')
		emit(g, 'mov rdx, rcx')
		emit(g, 'mov rcx, rax')
		emit(g, 'call rt_bin_op')
		ty = 'bool'
		op = 0
		t = tk(src, q)
		if tok_kind(t) == 4 {
			mut v := tok_ival(t)
			if v == 301 || v == 302 || v == 303 || v == 304 || v == 60 || v == 62 { op = v }
		}
	}
	g[8] = str(q)
	return ty
}
fn parse_and(src string, p int, g) string {
	mut ty := parse_cmp(src, p, g)
	mut q := num(g[8])
	for t_is_punct(src, q, 305) {
		mut f := newlab(g)
		mut e := newlab(g)
		emit(g, 'cmp rax, 2')
		emit(g, 'jne .Ltyperr')
		emit(g, 'test rdx, rdx')
		emit(g, 'jz ' + f)
		q = t_next(src, q)
		mut rt := parse_cmp(src, q, g)
		q = num(g[8])
		emit(g, 'cmp rax, 2')
		emit(g, 'jne .Ltyperr')
		emit(g, 'test rdx, rdx')
		emit(g, 'jz ' + f)
		emit(g, 'mov eax, 2')
		emit(g, 'mov edx, 1')
		emit(g, 'jmp ' + e)
		emit(g, f + ':')
		emit(g, 'mov eax, 2')
		emit(g, 'xor edx, edx')
		emit(g, e + ':')
		ty = 'bool'
	}
	g[8] = str(q)
	return ty
}

fn parse_or_impl(src string, p int, g) string {
	mut ty := parse_and(src, p, g)
	mut q := num(g[8])
	for t_is_punct(src, q, 306) {
		mut tlab := newlab(g)
		mut e := newlab(g)
		emit(g, 'cmp rax, 2')
		emit(g, 'jne .Ltyperr')
		emit(g, 'test rdx, rdx')
		emit(g, 'jnz ' + tlab)
		q = t_next(src, q)
		mut rt := parse_and(src, q, g)
		q = num(g[8])
		emit(g, 'cmp rax, 2')
		emit(g, 'jne .Ltyperr')
		emit(g, 'test rdx, rdx')
		emit(g, 'jnz ' + tlab)
		emit(g, 'mov eax, 2')
		emit(g, 'xor edx, edx')
		emit(g, 'jmp ' + e)
		emit(g, tlab + ':')
		emit(g, 'mov eax, 2')
		emit(g, 'mov edx, 1')
		emit(g, e + ':')
		ty = 'bool'
	}
	g[8] = str(q)
	return ty
}

fn parse_expr_impl(src string, p int, g) string {
	return parse_or_impl(src, p, g)
}

// ---------------- arrays / structs ------------------------------
fn parse_array_lit(src string, p int, g) string {
	mut q := t_next(src, p)
	emit(g, 'call rt_arr_new')
	emit(g, 'push rax')
	for !t_is_punct(src, q, 93) && tok_kind(tk(src, q)) != 0 {
		mut ty := parse_expr_impl(src, q, g)
		q = num(g[8])
		emit(g, 'mov rdi, qword ptr [rsp]')
		emit(g, 'mov rsi, rax')
		emit(g, 'call rt_arr_push')
		if t_is_punct(src, q, 44) { q = t_next(src, q) }
	}
	if t_is_punct(src, q, 93) { q = t_next(src, q) }
	emit(g, 'pop rdx')
	emit(g, 'mov eax, 3')
	g[8] = str(q)
	return 'arr'
}

fn emit_zero_struct_fields(g, sid int, base int) {
	mut a := st_fstart(g, sid)
	mut n := st_fcount(g, sid)
	mut i := 0
	for i < n {
		mut fi := a + i
		mut ft := fld_type(g, fi)
		mut off := fld_off(g, fi) + base
		if ft == 'string' {
			mut sk := newlab(g)
			emit(g, 'mov rdi, qword ptr [rsp]')
			emit(g, 'add rdi, ' + str(off))
			emit(g, 'cmp qword ptr [rdi], 0')
			emit(g, 'jne ' + sk)
			emit(g, 'mov edi, 1')
			emit(g, 'call rt_value_zero')
			emit(g, 'mov rdi, qword ptr [rsp]')
			emit(g, 'add rdi, ' + str(off))
			emit(g, 'mov qword ptr [rdi], rdx')
			emit(g, sk + ':')
		} else {
			if is_array_type(ft) > 0 {
				mut za := newlab(g)
				emit(g, 'mov rdi, qword ptr [rsp]')
				emit(g, 'add rdi, ' + str(off))
				emit(g, 'cmp qword ptr [rdi], 0')
				emit(g, 'jne ' + za)
				emit(g, 'xor edi, edi')
				emit(g, 'call rt_arr_new')
				emit(g, 'mov rdi, qword ptr [rsp]')
				emit(g, 'add rdi, ' + str(off))
				emit(g, 'mov qword ptr [rdi], rax')
				emit(g, za + ':')
			} else {
				mut csid := st_find(g, ft)
				if csid >= 0 { emit_zero_struct_fields(g, csid, off) }
			}
		}
		i++
	}
}

fn parse_struct_lit(src string, p int, g) string {
	mut name := g[10]
	mut sid := num(g[11])
	mut q := t_next(src, p)
	mut size := st_size(g, sid)
	emit(g, 'mov rdi, ' + str(size))
	emit(g, 'call rt_alloc')
	emit(g, 'push rax')
	emit(g, 'mov rdi, rax')
	emit(g, 'xor eax, eax')
	emit(g, 'mov rcx, ' + str(size))
	emit(g, 'rep stosb')
	for !t_is_punct(src, q, 125) && tok_kind(tk(src, q)) != 0 {
		mut fnm := tok_text(tk(src, q))
		q = t_next(src, q)
		if t_is_punct(src, q, 58) { q = t_next(src, q) }
		mut fi := fld_find(g, sid, fnm)
		if fi < 0 { die_field(g, fnm, name) }
		mut ft := fld_type(g, fi)
		mut ty := parse_expr_impl(src, q, g)
		q = num(g[8])
		emit(g, 'mov rdi, qword ptr [rsp]')
		emit(g, 'add rdi, ' + str(fld_off(g, fi)))
		mut ftag := scalar_tag(ft)
		if ftag >= 0 {
			emit(g, 'mov rsi, ' + str(ftag))
			emit(g, 'call rt_store_scalar_field')
		} else {
			emit(g, 'mov rsi, rdx')
			emit(g, 'mov rcx, ' + str(type_size(g, ft)))
			emit(g, 'rep movsb')
		}
		if t_is_punct(src, q, 44) { q = t_next(src, q) }
	}
	if t_is_punct(src, q, 125) { q = t_next(src, q) }
	emit_zero_struct_fields(g, sid, 0)
	emit(g, 'pop rdx')
	mut tid := type_id(g, name)
	emit(g, 'mov eax, ' + str(tid))
	g[8] = str(q)
	return name
}

// ---------------- calls -----------------------------------------
fn parse_call(src string, p int, g) string {
	mut name := g[10]
	mut q := p
	if t_is_punct(src, q, 40) { q = t_next(src, q) }
	mut ctag := scalar_tag(name)
	if ctag >= 0 {
		parse_expr_impl(src, q, g)
		q = num(g[8])
		if t_is_punct(src, q, 41) { q = t_next(src, q) }
		emit(g, 'mov rdi, ' + str(ctag))
		emit(g, 'mov rsi, rax')
		emit(g, 'mov rdx, rdx')
		emit(g, 'call rt_cast')
		emit(g, 'mov rdx, rax')
		emit(g, 'mov eax, ' + str(ctag))
		g[8] = str(q)
		return name
	}
	if name == 'println' || name == 'print' {
		for !t_is_punct(src, q, 41) && tok_kind(tk(src, q)) != 0 {
			parse_expr_impl(src, q, g)
			q = num(g[8])
			emit(g, 'mov rdi, rax')
			emit(g, 'mov rsi, rdx')
			emit(g, 'call rt_print_val')
			if t_is_punct(src, q, 44) { q = t_next(src, q) }
		}
		if t_is_punct(src, q, 41) { q = t_next(src, q) }
		if name == 'println' {
			emit(g, 'lea rdi, [rip + .Lgnl]')
			emit(g, 'mov esi, 1')
			emit(g, 'call rt_write')
		}
		emit(g, 'xor eax, eax')
		emit(g, 'xor edx, edx')
		g[8] = str(q)
		return ''
	}
	if name == 'eprintln' {
		if t_is_punct(src, q, 41) { q = t_next(src, q) }
		parse_expr_impl(src, q, g)
		q = num(g[8])
		if t_is_punct(src, q, 41) { q = t_next(src, q) }
		emit(g, 'cmp rax, 1')
		emit(g, 'jne .Ltyperr')
		emit(g, 'mov rdi, rdx')
		emit(g, 'call rt_eprintln')
		emit(g, 'xor eax, eax')
		emit(g, 'xor edx, edx')
		g[8] = str(q)
		return ''
	}
	if name == 'str' {
		parse_expr_impl(src, q, g)
		q = num(g[8])
		if t_is_punct(src, q, 41) { q = t_next(src, q) }
		emit(g, 'mov rdi, rax')
		emit(g, 'mov rsi, rdx')
		emit(g, 'call rt_value_str')
		emit(g, 'mov rdx, rax')
		emit(g, 'mov eax, 1')
		g[8] = str(q)
		return 'string'
	}
	if name == 'exit' {
		parse_expr_impl(src, q, g)
		q = num(g[8])
		if t_is_punct(src, q, 41) { q = t_next(src, q) }
		emit(g, 'mov rdi, rdx')
		emit(g, 'call rt_exit')
		g[8] = str(q)
		return ''
	}
	if name == 'argc' {
		if t_is_punct(src, q, 41) { q = t_next(src, q) }
		emit(g, 'mov rdx, qword ptr [rip + g_argc]')
		emit(g, 'mov eax, 0')
		g[8] = str(q)
		return 'int'
	}
	if name == 'chr' {
		parse_expr_impl(src, q, g)
		q = num(g[8])
		if t_is_punct(src, q, 41) { q = t_next(src, q) }
		emit(g, 'cmp rax, 0')
		emit(g, 'jne .Ltyperr')
		emit(g, 'mov rdi, rdx')
		emit(g, 'call rt_chr')
		emit(g, 'mov rdx, rax')
		emit(g, 'mov eax, 1')
		g[8] = str(q)
		return 'string'
	}
	if name == 'arg' || name == 'read_file' {
		mut ty := parse_expr_impl(src, q, g)
		q = num(g[8])
		if t_is_punct(src, q, 41) { q = t_next(src, q) }
		if name == 'arg' {
			emit(g, 'cmp rax, 0')
			emit(g, 'jne .Ltyperr')
			emit(g, 'mov rdi, rdx')
			emit(g, 'call rt_arg')
		} else {
			emit(g, 'cmp rax, 1')
			emit(g, 'jne .Ltyperr')
			emit(g, 'mov rdi, rdx')
			emit(g, 'call rt_read_file')
		}
		emit(g, 'mov rdx, rax')
		emit(g, 'mov eax, 1')
		g[8] = str(q)
		return 'string'
	}
	if name == 'write_file' || name == 'append_file' {
		parse_expr_impl(src, q, g)
		q = num(g[8])
		emit(g, 'push rdx')
		if t_is_punct(src, q, 44) { q = t_next(src, q) }
		parse_expr_impl(src, q, g)
		q = num(g[8])
		if t_is_punct(src, q, 41) { q = t_next(src, q) }
		emit(g, 'mov rsi, rdx')
		emit(g, 'pop rdi')
		if name == 'append_file' { emit(g, 'mov edx, 1') } else { emit(g, 'xor edx, edx') }
		emit(g, 'call rt_write_file')
		emit(g, 'mov edx, 1')
		emit(g, 'mov eax, 2')
		g[8] = str(q)
		return 'bool'
	}
	// user function: evaluate args, then pop into the ABI registers
	mut argc := 0
	for !t_is_punct(src, q, 41) && tok_kind(tk(src, q)) != 0 {
		parse_expr_impl(src, q, g)
		q = num(g[8])
		emit(g, 'push rax')
		emit(g, 'push rdx')
		argc++
		if t_is_punct(src, q, 44) { q = t_next(src, q) }
	}
	if t_is_punct(src, q, 41) { q = t_next(src, q) }
	if argc > 3 { die_val(g, 'msg_vgen_argc', name) }
	if argc == 3 {
		emit(g, 'pop r9')
		emit(g, 'pop r8')
	}
	if argc >= 2 {
		emit(g, 'pop rcx')
		emit(g, 'pop rdx')
	}
	if argc >= 1 {
		emit(g, 'pop rsi')
		emit(g, 'pop rdi')
	}
	emit(g, 'call fn_' + name)
	g[8] = str(q)
	return fn_ret(g, name)
}

// ---------------- statements -----------------------------------
fn parse_block(src string, p int, g) int {
	mut q := p
	if t_is_punct(src, q, 123) { q = t_next(src, q) }
	for !t_is_punct(src, q, 125) && tok_kind(tk(src, q)) != 0 {
		q = parse_stmt(src, q, g)
	}
	if t_is_punct(src, q, 125) { q = t_next(src, q) }
	return q
}
fn parse_branch(src string, p int, g) int {
	if t_is_punct(src, p, 123) { return parse_block(src, p, g) }
	mut q := parse_stmt(src, p, g)
	return q
}

fn parse_decl(src string, p int, g) int {
	mut is_mut := num(g[12])
	mut t := tk(src, p)
	mut name := tok_text(t)
	mut q := tok_next(t)
	if t_is_punct(src, q, 61) { q = t_next(src, q) }
	if t_is_punct(src, q, 300) { q = t_next(src, q) }
	mut ty := parse_expr_impl(src, q, g)
	q = num(g[8])
	mut i := declare(g, name, ty)
	emit(g, 'mov qword ptr [rbp - ' + str(var_off(i)) + '], rax')
	emit(g, 'mov qword ptr [rbp - ' + str(var_off(i) - 8) + '], rdx')
	return q
}

fn parse_zero_decl(src string, p int, g) int {
	mut name := tok_text(tk(src, p))
	mut q := t_next(src, p)
	mut ty := tok_text(tk(src, q))
	mut tag := scalar_tag(ty)
	if tag < 0 { die(g, 'msg_type') }
	mut i := declare(g, name, ty)
	emit(g, 'mov edi, ' + str(tag))
	emit(g, 'call rt_value_zero')
	emit(g, 'mov qword ptr [rbp - ' + str(var_off(i)) + '], rax')
	emit(g, 'mov qword ptr [rbp - ' + str(var_off(i) - 8) + '], rdx')
	return t_next(src, q)
}

fn parse_assign_var(src string, p int, g) int {
	mut name := g[10]
	mut q := t_next(src, p)
	if t_is_punct(src, q, 61) { q = t_next(src, q) }
	if t_is_punct(src, q, 300) { q = t_next(src, q) }
	parse_expr_impl(src, q, g)
	q = num(g[8])
	mut i := var_slot(g, name)
	if i < 0 {
		g[12] = '0'
		i = declare(g, name, '')
	} else if var_mut(g, name) == 0 {
		die_val(g, 'msg_immut', name)
	}
	emit(g, 'mov qword ptr [rbp - ' + str(var_off(i)) + '], rax')
	emit(g, 'mov qword ptr [rbp - ' + str(var_off(i) - 8) + '], rdx')
	return q
}

fn parse_field_assign(src string, p int, g) int {
	mut name := g[10]
	mut i := var_slot(g, name)
	if i < 0 { die_val(g, 'msg_undef_var', name) }
	if var_mut(g, name) == 0 { die_val(g, 'msg_immut', name) }
	emit(g, 'mov rbx, qword ptr [rbp - ' + str(var_off(i) - 8) + ']')
	mut ty := var_type(g, name)
	mut q := t_next(src, p)
	mut ft := ''
	mut off := 0
	for t_is_punct(src, q, 46) {
		q = t_next(src, q)
		mut fnm := tok_text(tk(src, q))
		q = t_next(src, q)
		mut sid := st_find(g, ty)
		if sid < 0 { die_suffix(g, 'msg_vgen_infer_struct', fnm) }
		mut fi := fld_find(g, sid, fnm)
		if fi < 0 { die_field(g, fnm, ty) }
		off = off + fld_off(g, fi)
		ft = fld_type(g, fi)
		if !t_is_punct(src, q, 46) { break }
		emit(g, 'add rbx, ' + str(off))
		off = 0
		ty = ft
	}
	emit(g, 'add rbx, ' + str(off))
	if t_is_punct(src, q, 46) { q = t_next(src, q) }
	if t_is_punct(src, q, 61) { q = t_next(src, q) }
	emit(g, 'push rbx')
	parse_expr_impl(src, q, g)
	q = num(g[8])
	emit(g, 'pop rbx')
	mut ftag := scalar_tag(ft)
	if ftag >= 0 {
		emit(g, 'mov rdi, rbx')
		emit(g, 'mov rsi, ' + str(ftag))
		emit(g, 'call rt_store_scalar_field')
	} else {
		emit(g, 'mov qword ptr [rbx], rdx')
	}
	return q
}

fn parse_index_assign(src string, p int, g) int {
	mut name := g[10]
	mut i := var_slot(g, name)
	if i < 0 { die_val(g, 'msg_undef_var', name) }
	mut off := var_off(i)
	emit(g, 'cmp qword ptr [rbp - ' + str(off) + '], 3')
	emit(g, 'jne .Ltyperr')
	emit(g, 'mov rdi, qword ptr [rbp - ' + str(off - 8) + ']')
	emit(g, 'push rdi')
	mut q := p
	q = t_next(src, q)
	mut more := true
	for more {
		if t_is_punct(src, q, 91) { q = t_next(src, q) }
		parse_expr_impl(src, q, g)
		q = num(g[8])
		emit(g, 'cmp rax, 0')
		emit(g, 'jne .Ltyperr')
		emit(g, 'push rdx')
		if t_is_punct(src, q, 93) { q = t_next(src, q) }
		if t_is_punct(src, q, 91) {
			emit(g, 'pop rsi')
			emit(g, 'pop rdi')
			emit(g, 'call rt_arr_get')
			emit(g, 'cmp rax, 3')
			emit(g, 'jne .Ltyperr')
			emit(g, 'push rdx')
		} else {
			more = false
		}
	}
	if t_is_punct(src, q, 61) { q = t_next(src, q) }
	parse_expr_impl(src, q, g)
	q = num(g[8])
	emit(g, 'mov rcx, rdx')
	emit(g, 'mov rdx, rax')
	emit(g, 'pop rsi')
	emit(g, 'pop rdi')
	emit(g, 'call rt_arr_set')
	return q
}

fn parse_if(src string, p int, g) int {
	mut q := t_next(src, p)
	parse_expr_impl(src, q, g)
	q = num(g[8])
	mut els := newlab(g)
	mut fin := newlab(g)
	emit(g, 'cmp rax, 2')
	emit(g, 'jne .Ltyperr')
	emit(g, 'test rdx, rdx')
	emit(g, 'jz ' + els)
	q = parse_branch(src, q, g)
	emit(g, 'jmp ' + fin)
	emit(g, els + ':')
	if t_is_kw(src, q, 3) {
		q = t_next(src, q)
		q = parse_branch(src, q, g)
	}
	emit(g, fin + ':')
	return q
}

fn find_semi(src string, p int) bool {
	mut q := p
	for tok_kind(tk(src, q)) != 0 {
		if t_is_punct(src, q, 123) { return false }
		if t_is_punct(src, q, 59) { return true }
		q = t_next(src, q)
	}
	return false
}

fn parse_for(src string, p int, g) int {
	mut q := t_next(src, p)
	mut start := newlab(g)
	mut cont := newlab(g)
	mut fin := newlab(g)
	if t_is_punct(src, q, 123) {
		emit(g, start + ':')
		g[13] = fin
			loop_push(g, start, start)
		q = parse_block(src, q, g)
		loop_pop(g)
		emit(g, 'jmp ' + start)
		emit(g, fin + ':')
		return q
	}
	if find_semi(src, q) {
		mut iv := ''
		if t_is_id(src, q) {
			mut t := tk(src, q)
			mut nm := tok_text(t)
			mut nq := tok_next(t)
			if t_is_punct(src, nq, 300) { iv = nm }
		}
		q = parse_stmt(src, q, g)
		if iv != '' { var_mark_mut(g, iv) }
		if t_is_punct(src, q, 59) { q = t_next(src, q) }
		emit(g, start + ':')
		if t_is_punct(src, q, 59) {
			emit(g, 'mov eax, 2')
			emit(g, 'mov edx, 1')
		} else {
			parse_expr_impl(src, q, g)
			q = num(g[8])
		}
		if t_is_punct(src, q, 59) { q = t_next(src, q) }
		emit(g, 'cmp rax, 2')
		emit(g, 'jne .Ltyperr')
		emit(g, 'test rdx, rdx')
		emit(g, 'jz ' + fin)
		g[13] = fin
			loop_push(g, start, cont)
		mut post_out := []
		mut real_out := g[9]
		g[9] = post_out
		q = parse_stmt(src, q, g)
		post_out = g[9]
		g[9] = real_out
		q = parse_block(src, q, g)
		loop_pop(g)
		emit(g, cont + ':')
		mut pi := 0
		for pi < post_out.len {
			emit(g, post_out[pi])
			pi++
		}
		emit(g, 'jmp ' + start)
		emit(g, fin + ':')
		return q
	}
	emit(g, start + ':')
	parse_expr_impl(src, q, g)
	q = num(g[8])
	emit(g, 'cmp rax, 2')
	emit(g, 'jne .Ltyperr')
	emit(g, 'test rdx, rdx')
	emit(g, 'jz ' + fin)
	g[13] = fin
			loop_push(g, start, start)
	q = parse_block(src, q, g)
	loop_pop(g)
	emit(g, 'jmp ' + start)
	emit(g, fin + ':')
	return q
}

fn looks_field_assign(src string, p int) bool {
	mut q := p
	for t_is_punct(src, q, 46) {
		q = t_next(src, q)
		q = t_next(src, q)
	}
	return t_is_punct(src, q, 61)
}
fn looks_index_assign(src string, p int) bool {
	mut q := p
	for t_is_punct(src, q, 91) {
		q = t_next(src, q)
		mut depth := 1
		for depth > 0 && tok_kind(tk(src, q)) != 0 {
			if t_is_punct(src, q, 91) { depth++ }
			if t_is_punct(src, q, 93) { depth-- }
			q = t_next(src, q)
		}
	}
	return t_is_punct(src, q, 61)
}

fn parse_stmt(src string, p int, g) int {
	if t_is_kw(src, p, 2) { return parse_if(src, p, g) }
	if t_is_kw(src, p, 4) { return parse_for(src, p, g) }
	if t_is_kw(src, p, 5) {
		mut q := t_next(src, p)
		if tok_kind(tk(src, q)) == 0 || t_is_punct(src, q, 125) {
			emit(g, 'xor eax, eax')
			emit(g, 'xor edx, edx')
		} else {
			parse_expr_impl(src, q, g)
			q = num(g[8])
		}
		emit(g, 'jmp .Lretg_' + g[6])
		return q
	}
	if t_is_kw(src, p, 9) {
		mut e := loop_end(g)
		if e == '' { die(g, 'msg_break_outside') }
		emit(g, 'jmp ' + e)
		return t_next(src, p)
	}
	if t_is_kw(src, p, 10) {
		mut c := loop_cont(g)
		if c == '' { die(g, 'msg_cont_outside') }
		emit(g, 'jmp ' + c)
		return t_next(src, p)
	}
	if t_is_kw(src, p, 6) {
		g[12] = '1'
		mut np := t_next(src, p)
		mut q := t_next(src, np)
		if t_is_id(src, q) && scalar_tag(tok_text(tk(src, q))) >= 0 {
			return parse_zero_decl(src, np, g)
		}
		return parse_decl(src, np, g)
	}
	if t_is_punct(src, p, 123) { return parse_block(src, p, g) }
	if t_is_id(src, p) {
		mut t := tk(src, p)
		mut name := tok_text(t)
		mut q := tok_next(t)
		g[10] = name
		if t_is_id(src, q) && scalar_tag(tok_text(tk(src, q))) >= 0 {
			g[12] = '0'
			return parse_zero_decl(src, p, g)
		}
		if t_is_punct(src, q, 300) {
			g[12] = '0'
			return parse_decl(src, p, g)
		}
		if t_is_punct(src, q, 61) {
			if var_slot(g, name) >= 0 { return parse_assign_var(src, p, g) }
			g[12] = '0'
			return parse_decl(src, p, g)
		}
		if t_is_punct(src, q, 46) && looks_field_assign(src, q) { return parse_field_assign(src, p, g) }
		if t_is_punct(src, q, 91) && looks_index_assign(src, q) { return parse_index_assign(src, p, g) }
		if t_is_punct(src, q, 307) || t_is_punct(src, q, 308) {
			mut i := var_slot(g, name)
			if i < 0 { die_val(g, 'msg_undef_var', name) }
			if var_mut(g, name) == 0 { die_val(g, 'msg_immut', name) }
			emit(g, 'mov rax, qword ptr [rbp - ' + str(var_off(i)) + ']')
			emit(g, 'mov rdx, qword ptr [rbp - ' + str(var_off(i) - 8) + ']')
			if t_is_punct(src, q, 307) { emit(g, 'add rdx, 1') } else { emit(g, 'sub rdx, 1') }
			emit(g, 'mov eax, 0')
			emit(g, 'mov qword ptr [rbp - ' + str(var_off(i)) + '], rax')
			emit(g, 'mov qword ptr [rbp - ' + str(var_off(i) - 8) + '], rdx')
			return t_next(src, q)
		}
	}
	parse_expr_impl(src, p, g)
	return num(g[8])
}

// ---------------- functions / program ---------------------------
fn parse_fn(src string, p int, g) int {
	mut q := t_next(src, p)
	mut name := tok_text(tk(src, q))
	if name == 'main' { g[15] = '1' }
	q = t_next(src, q)
	g[2] = '0'
	g[5] = '0'
	g[6] = name
	emit(g, 'fn_' + name + ':')
	emit(g, 'push rbp')
	emit(g, 'mov rbp, rsp')
	emit(g, 'sub rsp, 2048')
	if t_is_punct(src, q, 40) { q = t_next(src, q) }
	mut regs := [0, 0, 0]
	mut np := 0
	for !t_is_punct(src, q, 41) && tok_kind(tk(src, q)) != 0 {
		if np >= 3 { die(g, 'msg_vgen_params') }
		mut pn := tok_text(tk(src, q))
		q = t_next(src, q)
		mut pt := ''
		if t_is_id(src, q) {
			pt = tok_text(tk(src, q))
			q = t_next(src, q)
		}
		g[12] = '0'
		declare(g, pn, pt)
		if np < 3 {
			mut off := var_off(np)
			if np == 0 {
				emit(g, 'mov qword ptr [rbp - ' + str(off) + '], rdi')
				emit(g, 'mov qword ptr [rbp - ' + str(off - 8) + '], rsi')
			} else if np == 1 {
				emit(g, 'mov qword ptr [rbp - ' + str(off) + '], rdx')
				emit(g, 'mov qword ptr [rbp - ' + str(off - 8) + '], rcx')
			} else {
				emit(g, 'mov qword ptr [rbp - ' + str(off) + '], r8')
				emit(g, 'mov qword ptr [rbp - ' + str(off - 8) + '], r9')
			}
		}
		np++
		if t_is_punct(src, q, 44) { q = t_next(src, q) }
	}
	if t_is_punct(src, q, 41) { q = t_next(src, q) }
	mut rt := ''
	if t_is_id(src, q) {
		rt = tok_text(tk(src, q))
		q = t_next(src, q)
	}
	fn_setret(g, name, rt)
	// skip return type until '{'
	for !t_is_punct(src, q, 123) && tok_kind(tk(src, q)) != 0 { q = t_next(src, q) }
	q = parse_block(src, q, g)
	emit(g, 'xor eax, eax')
	emit(g, 'xor edx, edx')
	emit(g, '.Lretg_' + name + ':')
	emit(g, 'leave')
	emit(g, 'ret')
	return q
}

fn parse_program(src string, g) {
	emit(g, '.intel_syntax noprefix')
	emit(g, '.section .text')
	emit(g, '.globl _start')
	emit(g, '_start:')
	emit(g, 'mov rax, qword ptr [rsp]')
	emit(g, 'mov qword ptr [rip + g_argc], rax')
	emit(g, 'lea rax, [rsp + 8]')
	emit(g, 'mov qword ptr [rip + g_argv], rax')
	emit(g, 'call rt_init')
	mut srclab := strlit(g, g[14])
	emit(g, 'lea rdi, [rip + ' + srclab + ']')
	emit(g, 'call rt_argv_prepare')
	emit(g, 'call fn_main')
	emit(g, 'xor edi, edi')
	emit(g, 'call rt_exit')
	mut q := 0
	for tok_kind(tk(src, q)) != 0 {
		if t_is_kw(src, q, 11) {
			q = parse_struct(src, q, g)
		} else if t_is_kw(src, q, 1) {
			q = parse_fn(src, q, g)
		} else {
			q = t_next(src, q)
		}
	}
	if num(g[15]) == 0 { die(g, 'msg_nomain') }
	emit(g, '.Ltyperr:')
	emit(g, 'lea rdi, [rip + .Lgmsg_type]')
	emit(g, 'call rt_error')
	emit(g, '.section .rodata')
	emit(g, '.Lgnl: .asciz "\\n"')
	emit(g, '.Lgtrue: .asciz "true"')
	emit(g, '.Lgfalse: .asciz "false"')
	emit(g, '.Lgmsg_type: .asciz "' + msg_get(g, 'msg_type') + '"')
	mut i := 0
	mut n := num(g[1])
	for i < n {
		emit(g, g[1024 + i * 2] + ':')
		mut txt := g[1024 + i * 2 + 1]
		if txt.len == 0 {
			emit(g, '.byte 0')
		} else {
			mut line := ''
			mut j := 0
			for j < txt.len {
				if j > 0 { line = line + ',' }
				line = line + str(txt[j])
				j++
			}
			emit(g, '.byte ' + line + ',0')
		}
		i++
	}
	emit(g, '.section .note.GNU-stack,"",@progbits')
}

fn main() {
	mut path := arg(2)
	mut mpath := 'vlib/compiler/messages.inc'
	if path == '--messages' {
		mpath = arg(3)
		path = arg(4)
	}
	mut src := read_file(path)
	mut g := []
	fillg(g, 4096)
	load_msgs(g, mpath)
	g[14] = path
	mut out := []
	g[9] = out
	parse_program(src, g)
	mut o := g[9]
	mut i := 0
	for i < o.len {
		println(o[i])
		i++
	}
}
