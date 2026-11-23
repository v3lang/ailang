module shapes

pub struct Rect {
	w int
	h int
}

pub fn (r Rect) area() int {
	return r.w * r.h
}