module main

type IntFn = fn () int

fn main() {
	ks := [1, 2, 3]
	mut fs := []IntFn{}
	for k in ks {
		fs << fn [k] () int {
			return k * 100
		}
	}
	println(fs.len)
	for f in fs {
		println(f())
	}
}