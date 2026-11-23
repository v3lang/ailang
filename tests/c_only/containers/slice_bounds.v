fn main() {
	mut a := [10, 20, 30, 40, 50]
	s := a[2..5]
	println(s.len)
	println(s[1])
	full := a[0..a.len]
	println(full.len)
	empty := a[2..2]
	println(empty.len)
}
