fn grade(n int) string {
	if n >= 90 {
		return 'A'
	} else if n >= 60 {
		return 'B'
	} else {
		return 'C'
	}
}

fn kind(n int) string {
	match n {
		0 {
			return 'zero'
		}
		1...3 {
			return 'small'
		}
		else {
			return 'large'
		}
	}
}

fn main() {
	println(grade(95))
	println(grade(70))
	println(grade(10))
	println(kind(0))
	println(kind(2))
	println(kind(9))
}
