fn bucket(n int) int {
	match n {
		0...9 {
			return 1
		}
		10...99 {
			return 2
		}
		else {
			return 3
		}
	}
}

fn main() {
	println(bucket(3))
	println(bucket(42))
	println(bucket(300))
}
