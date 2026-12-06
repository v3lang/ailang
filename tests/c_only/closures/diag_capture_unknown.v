module main

fn main() {
	f := fn [nope] (x int) int {
		return x
	}
	println(f(1))
}