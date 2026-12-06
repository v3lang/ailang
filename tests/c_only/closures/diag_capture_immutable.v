module main

fn main() {
	count := 1
	f := fn [count] () int {
		count = 2
		return count
	}
	println(f())
}