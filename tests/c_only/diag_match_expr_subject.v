fn get() int {
	return 1
}

fn main() {
	x := match get() {
		1 { 10 }
		else { 20 }
	}
	println(x)
}
