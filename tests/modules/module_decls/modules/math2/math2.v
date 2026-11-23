module math2

pub enum Color {
	red
	green
}

pub type Count = int

pub const BASE = 10

pub struct Box {
	c Color
	n Count
}

pub fn total() int {
	return BASE + 1
}
