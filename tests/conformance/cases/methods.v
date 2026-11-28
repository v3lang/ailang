struct Counter {
mut:
	n int
}

fn (c Counter) value() int {
	return c.n
}

fn (mut c Counter) inc() {
	c.n = c.n + 1
}

fn main() {
	mut c := Counter{}
	c.inc()
	c.inc()
	println(c.value())
}