module pkg

const sep_default = ', '

pub fn tag(name string, sep string = sep_default) string {
	return '[' + name + ']' + sep
}

pub fn total(base int, xs ...int) int {
	mut sum := base
	for x in xs {
		sum = sum + x
	}
	return sum
}

pub struct Shelf {
pub mut:
	count int
}

pub fn (mut s Shelf) stock(n int = 1) {
	s.count = s.count + n
}