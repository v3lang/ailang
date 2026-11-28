fn main() {
	// shared front: comments, literals, precedence, raw and interpolated strings
	a := 0x10 + 2 * 3
	b := (1 + 2) * 3
	c := 10 / 3
	d := 10 % 3
	s := "tab:\t slash:\\ quote:\""
	r := r"raw\npath"
	name := "V"
	println(a)
	println(b)
	println(c)
	println(d)
	println(s)
	println(r)
	println("hi ${name}")
}
