fn down(n int) int {
	if n == 0 { return 0 }
	return down(n-1)
}
fn main() { println(down(1500)) }
