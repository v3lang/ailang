import runtime

// 请求级 arena：每轮“请求”开一个作用域，里面随便建容器，结束时整块回收。
// 50 轮之后存活字节必须回到 0，否则说明作用域没关干净。

fn handle(round int) int {
	mut xs := []int{}
	mut names := map[int]int{}
	mut i := 0
	for i < 100 {
		xs << i + round
		names[i] = i
		i++
	}
	return xs.len + names.len
}

fn main() {
	mut total := 0
	mut round := 0
	for round < 50 {
		runtime.scope_begin(4096)
		total = total + handle(round)
		runtime.scope_end()
		round++
	}
	println(total)
	println('live_after=${runtime.arena_live() == 0}')
	println('depth=${runtime.arena_depth()}')

	// Nested scopes: the inner one releases only its own blocks.
	runtime.scope_begin(4096)
	mut outer := []int{}
	outer << 1
	runtime.scope_begin(4096)
	mut inner := []int{}
	mut j := 0
	for j < 500 {
		inner << j
		j++
	}
	inner_len := inner.len
	freed := runtime.scope_end()
	println('inner_len=${inner_len}')
	println('inner_freed_positive=${freed > 0}')
	println('outer_alive=${runtime.arena_live() > 0}')
	runtime.scope_end()
	println('after_all=${runtime.arena_live() == 0}')
}
