struct Num {
	v int
}

struct Txt {
	s string
}

type Expr = Num | Txt

fn main() {
	println(Expr(1.5) is Num)
}
