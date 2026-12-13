// 求值顺序：C 不规定函数实参的求值次序（TCC 从左到右，GCC 从右到左），
// 编译器必须把有副作用的操作数提前落成临时变量，保证按源码顺序求值。
// 每条输出都在记录调用轨迹，顺序错一个就整行不同。

struct Log {
mut:
	trace []string
}

fn (mut l Log) note(name string) string {
	l.trace << name
	return name
}

fn pair(a string, b string) string {
	return a + b
}

fn main() {
	mut l := Log{}
	println('one=${l.note('A')} two=${l.note('B')} three=${l.note('C')}')
	println(pair(l.note('D'), l.note('E')))
	println('nested=${pair(l.note('F'), l.note('G'))}')
	println(pair(l.note('H') + l.note('I'), l.note('J')))
	println(l.trace)
}
