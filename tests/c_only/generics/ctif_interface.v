interface Shape {
	area() int
}

struct Sq {
	side int
}

fn (s Sq) area() int {
	return s.side * s.side
}

struct Point {
	x int
}

fn shape_of[T](x T) string {
	$if T is Shape {
		return 'shape'
	} $else {
		return 'not-shape'
	}
}

fn main() {
	println(shape_of(Sq{ side: 2 }))
	println(shape_of(Point{ x: 1 }))
	println(shape_of(3))
}