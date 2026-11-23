module math5

pub enum Color {
	red
	green
	blue
}

pub fn label(c Color) string {
	return match c {
		Color.red { 'red' }
		Color.green { 'green' }
		Color.blue { 'blue' }
	}
}
