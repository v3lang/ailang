struct Box {
mut:
	n int
}

fn (b Box) peek() int {
	return b.n
}

fn (b &Box) bump() {
	b.n = b.n + 1
}

fn (mut b Box) doubled() int {
	b.n = b.n * 2
	return b.n
}

fn main() {
	mut b := Box{n: 3}
	println(b.peek())
	b.bump()
	println(b.peek())
	println(b.doubled())
	println(b.n)
}
