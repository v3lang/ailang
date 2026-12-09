fn main() {
	p := unsafe { voidptr(0) }
	n := i64(p)
	println(n)
}