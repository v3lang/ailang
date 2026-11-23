// fizzbuzz -- if / else if / modulo
fn main() {
	mut i := 1
	for i <= 15 {
		if i % 15 == 0 {
			println('FizzBuzz')
		} else {
			if i % 3 == 0 {
				println('Fizz')
			} else {
				if i % 5 == 0 {
					println('Buzz')
				} else {
					println(i)
				}
			}
		}
		i++
	}
}
