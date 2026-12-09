fn main() {
	p := unsafe { voidptr('x') }
	unsafe {
		println(i64(p))
	}
}