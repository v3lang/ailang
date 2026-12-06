module main

fn main() {
	base := 1
	f := fn [] (x int) int {
		return base + x
	}
	println(f(1))
}