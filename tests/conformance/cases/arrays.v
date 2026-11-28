module main

fn main() {
	mut a := [3, 1, 2]
	a << 4
	println(a.len)
	println(a[0])
	a.sort()
	println(a)
	println(a.sorted())
	println(a[1..3])
}