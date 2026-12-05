struct Num {
	v int
}

struct Txt {
	s string
}

type Expr = Num | Txt

fn main() {
	println(Expr(Num{1}, Num{2}) is Num)
}
