struct Point {
	x int
}

fn main() {
	a := [Point{}, Point{}]
	b := a.sorted()
	println(b)
}