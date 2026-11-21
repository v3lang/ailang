// 字符串参数、字符串返回值与下标：vgen 的类型传播示例。
fn greet(name string) string {
	return 'hello, ' + name
}

fn first_byte(s string) int {
	return s[0]
}

fn main() {
	mut msg := greet('V 0.0.1')
	println(msg)
	println(msg.len)
	println(first_byte('A'))
}
