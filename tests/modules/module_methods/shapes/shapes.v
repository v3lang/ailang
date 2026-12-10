module shapes

pub struct Square {
pub:
	side int
}

pub fn (s Square) area() int {
	return s.side * s.side
}

pub fn (s Square) scaled(k int) Square {
	return Square{ side: s.side * k }
}