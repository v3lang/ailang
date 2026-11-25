struct Box {
	n int
}

fn (b &Box) bump() {
	b.n = b.n + 1
}

fn main() {
	b := Box{n: 3}
	f := b.bump
	f()
	println(b.n)
}
