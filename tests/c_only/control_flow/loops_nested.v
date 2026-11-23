fn main() {
	mut sum := 0
	for i in [0, 1, 2, 3] {
		for j in [0, 1, 2] {
			if j == 1 {
				continue
			}
			if i == 3 {
				break
			}
			sum = sum + 1
		}
	}
	println(sum)
	mut k := 0
	for k < 3 {
		k = k + 1
	}
	println(k)
}
