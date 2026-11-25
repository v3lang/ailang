module point

pub struct Point {
pub mut:
	x int
	y int
}

pub fn (p Point) sum() int {
	return p.x + p.y
}