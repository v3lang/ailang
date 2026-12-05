struct Num {
	v int
}

struct Add {
	l int
	r int
}

type Expr = Num | Add

fn eval(e Expr) int {
	match e {
		Num {
			return e.v
		}
	}
	return 0
}

fn main() {
	println(eval(Expr(Num{1})))
}
