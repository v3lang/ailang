interface Speaker {
	speak() string
}

struct Dog {}

fn (d Dog) speak() string {
	return 'woof'
}

fn call(s Speaker) string {
	return s.speak()
}

fn main() {
	println(call(Dog{}))
}