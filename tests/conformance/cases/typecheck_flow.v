interface Speaker {
	speak() string
}

struct Dog {
	name string
}

fn (d Dog) speak() string {
	return "woof " + d.name
}

fn add(a int, b int) int {
	return a + b
}

fn checked(n int) ?int {
	if n < 0 {
		return none
	}
	return n
}

fn greet(s Speaker) string {
	return s.speak()
}

fn main() {
	mut total := 0
	total = add(2, 3)
	println(total)
	println(greet(Dog{name: "Rex"}))
	a := checked(4)
	b := checked(-1)
	if a != none {
		println(a + 1)
	} else {
		println(0)
	}
	if b == none {
		println(-1)
	} else {
		println(b + 1)
	}
}
