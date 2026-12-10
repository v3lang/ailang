module shapes

pub struct Rect {
	pub w int
	pub h int
}

pub fn (r Rect) area() int {
	return r.w * r.h
}