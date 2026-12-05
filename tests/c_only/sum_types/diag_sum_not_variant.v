struct Num {
	v int
}

struct Txt {
	s string
}

type Expr = Num | Txt

fn main() {
	e := Expr(Num{1})
	println(e is int)
}
