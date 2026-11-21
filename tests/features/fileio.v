fn main() {
	println(write_file("tests/features/out.txt", "hello"))
	println(append_file("tests/features/out.txt", " world"))
	println(read_file("tests/features/out.txt"))
}
