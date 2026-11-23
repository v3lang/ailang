struct Counter {
	n int
}

fn (mut c Counter) bump() {
	c.n = c.n + 1
}

fn main() {
	mut c := Counter{n: 1}
	f := c.bump
	f()
}
