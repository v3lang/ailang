module main

fn main() {
	println('start')
	defer {
		println('later')
	}
	println('end')
}