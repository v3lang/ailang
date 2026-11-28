fn get(flag bool) !int {
	if flag {
		return 7
	}
	return error('missing')
}

fn main() {
	a := get(true) or { 0 }
	b := get(false) or { 0 }
	println(a)
	println(b)
}