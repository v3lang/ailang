struct Num {
	v int
}

struct Txt {
	s string
}

type Expr = Num | Txt

fn eval(e Expr) int {
	match e {
		5 {
			return 1
		}
		else {
			return 0
		}
	}
}

fn main() {
	println(eval(Expr(Num{1})))
}
