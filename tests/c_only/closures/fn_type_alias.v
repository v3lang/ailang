module main

type IntFn = fn () int

fn five() int {
	return 5
}

fn apply(f IntFn) int {
	return f()
}

struct Box {
	op IntFn
}

fn main() {
	mut fs := []IntFn{}
	ks := [1, 2, 3]
	for k in ks {
		fs << fn [k] () int {
			return k * 100
		}
	}
	for f in fs {
		println(f())
	}
	wrapper := fn (g IntFn) int {
		return g() + 1
	}
	println(wrapper(five))
	println(apply(five))
	b := Box{
		op: five
	}
	println(b.op())
}