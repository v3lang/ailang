fn classify(a int, b int) int {
	if a > 0 {
		if b > 0 {
			return 1
		} else {
			return 2
		}
	} else {
		if b > 0 {
			return 3
		} else {
			return 4
		}
	}
}

fn main() {
	println(classify(1, 1))
	println(classify(1, -1))
	println(classify(-1, 1))
	println(classify(-1, -1))
}
