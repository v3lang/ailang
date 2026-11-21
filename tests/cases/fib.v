fn fib(n int) int {
	if n < 2 {
		return n
	}
	return fib(n - 1) + fib(n - 2)
}

fn main() {
	mut i := 0
	for i <= 10 {
		println('fib(' + str(i) + ') = ' + str(fib(i)))
		i = i + 1
	}
}
