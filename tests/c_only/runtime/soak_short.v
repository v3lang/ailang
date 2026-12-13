import runtime

// 短时 soak：20,000 轮请求循环，每轮在作用域里建切片和 map 再整块回收。
// 只打印收尾状态，方便进回归；24h 长跑见 roadmap 的未完成项。

const rounds = 20000

fn request(round int) int {
	mut xs := []int{}
	mut m := map[int]int{}
	mut i := 0
	for i < 20 {
		xs << i + round
		m[i] = round
		i++
	}
	return xs.len + m.len
}

fn main() {
	mut total := 0
	mut round := 0
	for round < rounds {
		runtime.scope_begin(8192)
		total = total + request(round)
		runtime.scope_end()
		round++
	}
	println('rounds=${rounds}')
	println('total=${total}')
	println('live_final=${runtime.arena_live() == 0}')
	println('depth_final=${runtime.arena_depth()}')
	println('ok=${round == rounds}')
}
