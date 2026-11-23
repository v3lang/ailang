module point

pub struct Point {
	x int
	y int
}

pub fn (p Point) sum() int {
	return p.x + p.y
}