fn fact(n int) int {
	if n <= 1 { return 1 }
	return n * fact(n - 1)
}
fn ack(m int, n int) int {
	if m == 0 { return n + 1 }
	if n == 0 { return ack(m - 1, 1) }
	return ack(m - 1, ack(m, n - 1))
}
fn main() {
	println(fact(10))
	println(ack(2, 3))
	println(0x1f)
	println(-5 + 3)
	println((1 + 2) * 3)
	println(!false)
	println(true && false)
	println(true || false)
	println('abc' == 'abc')
	println('abc' != 'abd')
	mut s := ''
	mut i := 0
	for i < 5 {
		s = s + str(i)
		i++
	}
	println(s)
	println('len=' + str(s.len))
}
