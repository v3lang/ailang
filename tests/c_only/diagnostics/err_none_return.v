fn f() !int {
	return none
}

fn main() {
	println(f() or { 0 })
}
