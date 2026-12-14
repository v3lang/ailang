// vlex.v -- V 0.0.1 lexer written in V (milestone 2 of the bootstrap)
// Prints the same token stream as `v001 --tokens`: tok N kind=K val=V
fn is_ws(c int) bool {
	return c <= 32
}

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

fn is_digit(c int) bool {
	return c >= 48 && c <= 57
}

fn hexv(c int) int {
	if c >= 48 && c <= 57 { return c - 48 }
	if c >= 97 && c <= 102 { return c - 87 }
	if c >= 65 && c <= 70 { return c - 55 }
	return 0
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

fn seg(src string, a int, b int) string {
	mut s := ''
	mut k := a
	for k < b {
		s = s + chr(src[k])
		k++
	}
	return s
}

fn t_num(n int, k int, v int) {
	println('tok ' + str(n) + ' kind=' + str(k) + ' val=' + str(v))
}

fn t_txt(n int, k int, v string) {
	println('tok ' + str(n) + ' kind=' + str(k) + ' val=' + v)
}

fn main() {
	mut k := 1
	if argc() > 2 { k = 2 }
	mut path := arg(k)
	mut src := read_file(path)
	mut n := src.len
	mut i := 0
	mut cnt := 0

	for i < n {
		mut c := src[i]
		if is_ws(c) {
			i++
		} else if c == 47 && i + 1 < n && src[i + 1] == 47 {
			i++
			for i < n {
				if src[i] == 10 { break }
				i++
			}
		} else if is_id0(c) {
			mut j := i + 1
			for j < n {
				if !is_id(src[j]) { break }
				j++
			}
			mut text := seg(src, i, j)
			mut k := kw(text)
			if k > 0 {
				t_num(cnt, 5, k)
			} else {
				t_txt(cnt, 1, text)
			}
			cnt++
			i = j
		} else if is_digit(c) {
			mut j := i
			mut v := 0
			if src[i] == 48 && i + 1 < n && (src[i + 1] == 120 || src[i + 1] == 88) {
				j = i + 2
				for j < n {
					if hexv(src[j]) < 0 { break }
					if !((src[j] >= 48 && src[j] <= 57) || (src[j] >= 97 && src[j] <= 102) || (src[j] >= 65 && src[j] <= 70)) { break }
					v = v * 16 + hexv(src[j])
					j++
				}
			} else {
				for j < n {
					if !is_digit(src[j]) { break }
					v = v * 10 + (src[j] - 48)
					j++
				}
			}
			t_num(cnt, 2, v)
			cnt++
			i = j
		} else if c == 39 || c == 34 {
			mut quote := c
			mut j := i + 1
			mut text := ''
			for j < n {
				if src[j] == quote { break }
				if src[j] == 92 && j + 1 < n {
					j++
					mut e := src[j]
					if e == 110 { e = 10 } else if e == 116 { e = 9 } else if e == 114 { e = 13 } else if e == 48 { e = 0 }
					text = text + chr(e)
					j++
				} else {
					text = text + chr(src[j])
					j++
				}
			}
			if j < n { j++ }
			t_txt(cnt, 3, text)
			cnt++
			i = j
		} else {
			mut code := c
			mut step := 1
			if i + 1 < n {
				mut d := src[i + 1]
				if c == 58 && d == 61 { code = 300 } else if c == 61 && d == 61 { code = 301 } else if c == 33 && d == 61 { code = 302 } else if c == 60 && d == 61 { code = 303 } else if c == 62 && d == 61 { code = 304 } else if c == 38 && d == 38 { code = 305 } else if c == 124 && d == 124 { code = 306 } else if c == 43 && d == 43 { code = 307 } else if c == 45 && d == 45 { code = 308 }
				if code >= 300 { step = 2 }
			}
			t_num(cnt, 4, code)
			cnt++
			i = i + step
		}
	}
	t_num(cnt, 0, 0)
}
