module main
import point

fn total(xs []point.Point) int {
	mut sum := 0
	for p in xs {
		sum = sum + p.sum()
	}
	return sum
}

fn main() {
	xs := [point.Point{ x: 1, y: 2 }, point.Point{ x: 3, y: 4 }]
	println(total(xs))
}