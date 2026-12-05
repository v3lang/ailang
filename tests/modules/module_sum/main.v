import shapes

fn describe(s shapes.Shape) string {
	return match s {
		shapes.Circle { 'circle r=${s.r}' }
		shapes.Square { 'square side=${s.side}' }
	}
}

fn main() {
	s := shapes.Shape(shapes.Circle{3})
	println(s is shapes.Circle)
	println(s is shapes.Square)
	println(shapes.area(s))
	println(shapes.area(shapes.Shape(shapes.Square{4})))
	println(shapes.name(s))
	println(shapes.name(shapes.Shape(shapes.Square{2})))
	c := s as shapes.Circle
	println(c.r)
	println(describe(s))
	println(describe(shapes.Shape(shapes.Square{5})))
}
