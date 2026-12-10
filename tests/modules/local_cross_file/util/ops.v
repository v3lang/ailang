module util

pub fn (c Counter) bump() Counter {
	return Counter{ n: c.n + 1 }
}

pub fn (c Counter) value() int {
	return c.n
}