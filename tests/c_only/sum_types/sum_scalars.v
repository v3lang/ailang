type Any = int | string | bool

fn kind(v Any) string {
	return match v {
		int { 'int' }
		string { 'string' }
		bool { 'bool' }
	}
}

fn main() {
	vals := [Any(1), Any('x'), Any(true)]
	for v in vals {
		println(kind(v))
	}
	println(vals[0] is int)
	println(vals[0] is string)
	println(vals[1] is string)
	n := vals[0] as int
	println(n + 41)
	s := vals[1] as string
	println(s)
}