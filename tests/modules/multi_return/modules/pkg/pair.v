module pkg

pub struct Pair {
pub:
	left  int
	right int
}

pub fn split(total int) (Pair, int) {
	return Pair{ left: total / 2, right: total - total / 2 }, total % 2
}

pub fn label() (string, bool) {
	return "pkg", true
}