// 三段式 for：初始化变量在循环内可变；break/continue 与嵌套循环。
fn find(n int) int {
	for i := 0; i < n; i++ {
		if i == 3 {
			return i
		}
	}
	return 99
}

fn main() {
	mut sum := 0
	for i := 0; i < 6; i++ {
		if i == 2 {
			continue
		}
		if i == 5 {
			break
		}
		sum = sum + i
	}
	println(sum)
	println(find(5))

	for j := 0; j < 2; j++ {
		for k := 0; k < 3; k++ {
			if k == 1 {
				continue
			}
			println(j * 10 + k)
		}
	}
}
