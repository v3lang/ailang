import runtime

struct Buffer {
	ptr voidptr
	count int
}

fn (b Buffer) get(index int) int {
	return runtime.load_i64(b.ptr, index * 8)
}

fn fill(block voidptr, n int) {
	mut i := 0
	for i < n {
		runtime.store_i64(block, i * 8, i * i)
		i++
	}
}

fn main() {
	block := runtime.alloc(80)
	fill(block, 10)

	mut total := 0
	mut i := 0
	for i < 10 {
		total = total + runtime.load_i64(block, i * 8)
		i++
	}
	println(total)

	b := Buffer{ptr: block, count: 10}
	println(b.get(0))
	println(b.get(3))
	println(b.get(9))

	calls, bytes := runtime.stats()
	println(calls > 0)
	println(bytes >= 80)

	runtime.use_arena(2048)
	mut xs := []int{}
	mut sum := 0
	for j := 0; j < 20; j++ {
		xs << j * 2
		sum = sum + j * 2
	}
	println(xs.len)
	println(sum)
	println(runtime.arena_bytes() > 0)
	runtime.drop_arena()
	println(runtime.arena_bytes())

	println(b.get(4))
	runtime.free(block)
}