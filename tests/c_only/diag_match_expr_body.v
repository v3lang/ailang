fn main() {
	n := 1
	x := match n {
		1 {
			println('x')
			10
		}
		else { 20 }
	}
	println(x)
}
