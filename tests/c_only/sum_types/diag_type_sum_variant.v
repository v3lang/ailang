struct Num {
	v int
}

type Expr = Num | ?int

fn main() {
	println(Expr(Num{1}) is Num)
}
