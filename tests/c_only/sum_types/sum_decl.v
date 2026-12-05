struct Num {
	v int
}

struct Neg {
	v int
}

type Expr = Num | Neg

fn sign(e Expr) int {
	if e is Neg {
		return -1
	}
	return 1
}

fn make(n int) Expr {
	if n < 0 {
		return Neg{n}
	}
	return Num{n}
}

struct Pair {
	head Expr
	tail []Expr
}

fn main() {
	e := Expr(Num{7})
	println(e is Num)
	println(e is Neg)
	println(sign(e))
	println(sign(Expr(Neg{7})))
	n := e as Num
	println(n.v)
	p := Pair{
		head: Num{1}
		tail: [Expr(Num{2}), Expr(Neg{3})]
	}
	println(p.head is Num)
	println(p.tail.len)
	for item in p.tail {
		println(item is Neg)
	}
	mut m := make(5)
	println(m is Num)
	m = Neg{9}
	println(m is Neg)
	x := m as Neg
	println(x.v)
}