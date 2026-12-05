struct Num {
	v int
}

type Expr = Num | Num

fn main() {
	println(Expr(Num{1}) is Num)
}
