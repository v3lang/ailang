import os

fn main() {
	println(os.args().len >= 1)
	println(os.getenv('PATH').len > 0)
	println(os.temp_dir().len > 0)
}
