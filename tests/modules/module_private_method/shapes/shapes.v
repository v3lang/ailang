module shapes

pub struct Square {
pub:
	side int
}

fn (s Square) secret() int {
	return s.side
}

pub fn (s Square) area() int {
	return s.side * s.side
}
