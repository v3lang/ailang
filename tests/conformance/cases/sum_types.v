struct Num {
	v int
}

struct Txt {
	s string
}

struct Pos {
	x int
	y int
}

type Expr = Num | Txt

type Any = int | string | bool

fn eval(e Expr) int {
	return match e {
		Num { e.v }
		Txt { e.s.len }
	}
}

fn main() {
	a := Expr(Num{7})
	b := Expr(Txt{'abc'})
	println(a is Num)
	println(a is Txt)
	println(eval(a))
	println(eval(b))
	n := a as Num
	println(n.v)
	pos := Pos{1, 2}
	println(pos.x + pos.y)
	vals := [Any(1), Any('two'), Any(true)]
	println(vals[0] is int)
	println(vals[1] is string)
	println(vals[2] is bool)
	println(match vals[0] {
		int { 10 }
		string { 20 }
		bool { 30 }
	})
	if b is Txt {
		println(b.s)
	}
}