module main

fn divmod(a int, b int) (int, int) {
	return a / b, a % b
}

fn stats(nums []int) (int, int) {
	mut total := 0
	mut count := 0
	for n in nums {
		total = total + n
		count = count + 1
	}
	return total, count
}

fn named() (string, bool) {
	return "vlang", true
}

fn main() {
	q, r := divmod(17, 5)
	println("$q $r")

	_, only := divmod(9, 4)
	println(only)

	total, count := stats([1, 2, 3, 4])
	println("$total $count")

	name, ok := named()
	println("$name $ok")

	mut x := 0
	mut y := 0
	x, y = divmod(8, 3)
	println("$x $y")

	for i := 1; i <= 3; i++ {
		a, b := divmod(i * 10, 7)
		println("$a $b")
	}
}