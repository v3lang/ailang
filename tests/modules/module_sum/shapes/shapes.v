module shapes

pub struct Circle {
pub:
	r int
}

pub struct Square {
pub:
	side int
}

pub type Shape = Circle | Square

pub fn area(s Shape) int {
	return match s {
		Circle { 3 * s.r * s.r }
		Square { s.side * s.side }
	}
}

pub fn name(s Shape) string {
	if s is Circle {
		return 'circle'
	}
	return 'square'
}
