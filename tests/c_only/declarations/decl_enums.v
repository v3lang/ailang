enum Color {
	red
	green = 5
	blue
}

enum Mode {
	on
	off
}

struct Pixel {
	c Color
}

fn main() {
	println(Color.red)
	println(Color.green)
	println(Color.blue)
	c := Color.blue
	println(c)
	println(str(c))
	println(c.str())
	println(int(c))
	p := Pixel{}
	println(p)
	mut m map[Color]string
	m[Color.red] = 'r'
	m[Color.blue] = 'b'
	println(m)
	for k, v in m {
		println('${k}:${v}')
	}
	println([Color.green])
	if c == Color.blue {
		println('eq')
	}
	if Color.red < Color.blue {
		println('lt')
	}
	println(Mode.on)
}
