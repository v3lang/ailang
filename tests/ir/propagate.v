fn main() {
	mut x := 4
	if x < 5 {
		println("lt")
	} else {
		println("ge")
	}
	x = 9
	if x < 3 {
		println("small")
	} else {
		println("big")
	}
}
