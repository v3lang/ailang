module main

fn main() {
	mut total := 0
	for i := 0; i < 5; i = i + 1 {
		total = total + i
	}
	println(total)

	mut n := 0
	for n < 3 {
		n = n + 1
	}
	println(n)

	for i := 0; i < 6; i = i + 1 {
		if i == 2 {
			continue
		}
		if i == 5 {
			break
		}
		print(i)
		print(' ')
	}
	println('')
}