struct Counter {
mut:
	n int
}

fn (c &Counter) value() int {
	return c.n
}

fn (c &Counter) bump() {
	c.n = c.n + 1
}

fn main() {
	mut c := Counter{n: 1}
	println(c.value())
	c.bump()
	println(c.value())
	println(c.n)
}
