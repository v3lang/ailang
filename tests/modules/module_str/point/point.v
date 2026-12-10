module point

pub struct Point {
pub:
	x int
	y int
}

pub fn (p Point) str() string {
	return "Point(${p.x}, ${p.y})"
}