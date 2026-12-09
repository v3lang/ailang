import runtime

fn peek(p voidptr, offset int) int {
	return runtime.load_i64(p, offset)
}

fn main() {
	calls0, bytes0 := runtime.stats()
	println(calls0 >= 0)
	println(bytes0 >= 0)

	block := runtime.alloc(64)
	runtime.store_i64(block, 0, 42)
	runtime.store_i64(block, 8, 7)
	println(peek(block, 0))
	println(peek(block, 8))
	println(peek(block, 0) + peek(block, 8))

	runtime.store_u8(block, 16, 200)
	println(runtime.load_u8(block, 16))

	text := 'hello'
	start := runtime.str_ptr(text)
	println(runtime.load_u8(start, 0))
	println(runtime.load_u8(start, 4))

	other := runtime.alloc(64)
	runtime.copy(other, block, 16)
	println(runtime.load_i64(other, 8))

	calls1, bytes1 := runtime.stats()
	println(calls1 > calls0)
	println(bytes1 > bytes0)

	raw := unsafe { i64(block) }
	println(raw > 0)
	back := unsafe { voidptr(raw) }
	println(back == block)
	println(unsafe { i64(voidptr(0)) })

	runtime.free(block)
	runtime.free(other)

	runtime.use_arena(4096)
	mut total := 0
	mut xs := []int{}
	for i := 0; i < 50; i++ {
		xs << i
		total = total + i
	}
	println(xs.len)
	println(total)
	println(runtime.arena_bytes() > 0)
	runtime.drop_arena()
	println(runtime.arena_bytes())
}