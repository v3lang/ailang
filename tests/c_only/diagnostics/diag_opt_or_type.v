fn value() ?int {
	return 1
}

fn main() {
	println(value() or { 'bad' })
}
