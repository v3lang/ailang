module main

fn run(f fn (int) int, n int) int {
	return f(n)
}

fn main() {
	square := fn (x int) int {
		return x * x
	}
	println(square(7))
	println(run(fn (x int) int {
		return x + 1
	}, 41))

	note := fn () {
		println("note")
	}
	note()
	println(note)

	answer := fn () int {
		return 42
	}()
	println(answer)
}