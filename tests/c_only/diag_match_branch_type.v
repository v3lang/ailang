fn main() {
	n := 1
	x := match n {
		1 { 'one' }
		else { 2 }
	}
	println(x)
}
