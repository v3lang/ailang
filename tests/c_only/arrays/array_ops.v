fn main() {
	mut a := [3, 1, 2]
	println(a.len)
	a.sort()
	println(a[0])
	println(a[1])
	println(a[2])
	a << 4
	println(a.len)
	println(a[3])
	s := a[1..3]
	println(s.len)
	println(s[0])
	b := a.sorted()
	println(b[0])
}
