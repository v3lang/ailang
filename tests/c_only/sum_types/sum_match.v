struct Lit {
	v int
}

struct Add {
	l int
	r int
}

enum Op {
	plus
	minus
}

type Expr = Lit | Add | Op

fn eval(e Expr) int {
	match e {
		Lit {
			return e.v
		}
		Add {
			return e.l + e.r
		}
		Op {
			if e == Op.plus {
				return 1
			}
			return 2
		}
	}
}

fn label(e Expr) string {
	return match e {
		Lit { 'lit' }
		Add { 'add' }
		Op { 'op' }
	}
}

fn flat(e Expr) int {
	match e {
		Lit, Add {
			return 0
		}
		Op {
			return 3
		}
	}
}

fn loud(e Expr) int {
	match e {
		Lit {
			return e.v * 10
		}
		else {
			return 99
		}
	}
}

fn main() {
	println(eval(Expr(Lit{5})))
	println(eval(Expr(Add{2, 3})))
	println(eval(Expr(Op.plus)))
	println(eval(Expr(Op.minus)))
	println(label(Expr(Lit{1})))
	println(label(Expr(Add{1, 1})))
	println(label(Expr(Op.plus)))
	println(flat(Expr(Lit{1})))
	println(flat(Expr(Op.plus)))
	println(loud(Expr(Lit{4})))
	println(loud(Expr(Add{1, 1})))
}