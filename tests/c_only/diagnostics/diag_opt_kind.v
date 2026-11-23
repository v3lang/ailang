fn value() !int {
	return 1
}

fn wrong() ?int {
	return value()!
}

fn main() {
}
