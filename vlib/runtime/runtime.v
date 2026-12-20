module runtime

// Thin wrappers over the C runtime allocator. The runtime routes every
// allocation (arrays, maps, strings, structs) through these hooks, so
// `use_arena` turns a whole compile run into a handful of large blocks.
//
// Error text lives in vlib/compiler/messages.inc, never here.

fn C.v_alloc(size i64) voidptr
fn C.v_free(p voidptr) void
fn C.v_alloc_calls() i64
fn C.v_alloc_bytes() i64
fn C.v_arena_on(block i64) void
fn C.v_arena_off() void
fn C.v_arena_bytes() i64
fn C.v_ptr_load(p voidptr, offset i64) i64
fn C.v_ptr_store(p voidptr, offset i64, value i64) void
fn C.v_ptr_load_u8(p voidptr, offset i64) i64
fn C.v_ptr_store_u8(p voidptr, offset i64, value i64) void
fn C.v_mem_copy(dst voidptr, src voidptr, n i64) void
fn C.v_str_ptr(s string) voidptr

// alloc returns a raw block of `size` bytes.
pub fn alloc(size int) voidptr {
	return C.v_alloc(size)
}

// free releases a block obtained from alloc. Inside an arena it is a no-op.
pub fn free(p voidptr) {
	C.v_free(p)
}

// stats returns the number of allocation requests and their total byte count
// since the process started.
pub fn stats() (int, int) {
	return C.v_alloc_calls(), C.v_alloc_bytes()
}

// use_arena sends every runtime allocation through a bump allocator whose
// blocks are at least `block` bytes. Nothing is released until drop_arena.
pub fn use_arena(block int) {
	C.v_arena_on(block)
}

// drop_arena releases every arena block and restores the system allocator.
pub fn drop_arena() {
	C.v_arena_off()
}

// arena_bytes is the number of bytes handed out by the arena so far.
pub fn arena_bytes() int {
	return C.v_arena_bytes()
}

fn C.v_arena_live() i64
fn C.v_arena_depth() i64
fn C.v_arena_scope_begin(block i64) i64
fn C.v_arena_scope_end() i64
fn C.v_arena_new_blocks() i64
fn C.v_sys_calls() i64
fn C.v_sys_bytes() i64
fn C.v_rss_bytes() i64

// rss_bytes is the resident set size of this process; 0 when the host cannot
// report it. Long-running servers use it for their own soak logs.
pub fn rss_bytes() int {
	return int(C.v_rss_bytes())
}

// arena_new_blocks counts the bump blocks ever malloc'd; a healthy request loop
// should stop growing once the spare pool is warm.
pub fn arena_new_blocks() int {
	return int(C.v_arena_new_blocks())
}

// sys_stats is the (calls, bytes) that went straight to the system heap instead
// of the active arena; useful when tracking down per-request growth.
pub fn sys_stats() (int, int) {
	return int(C.v_sys_calls()), int(C.v_sys_bytes())
}

// scope_begin opens a request scope: if no arena is active it switches one on,
// and every allocation until the matching scope_end comes from bump blocks.
// Scopes nest LIFO; the outermost one also switches the arena back off.
pub fn scope_begin(block int) {
	C.v_arena_scope_begin(i64(block))
}

// scope_end closes the innermost scope and returns the bytes it released.
// Values allocated inside the scope are dangling afterwards.
pub fn scope_end() int {
	return int(C.v_arena_scope_end())
}

// arena_live is the number of arena bytes still held by open blocks.
pub fn arena_live() int {
	return int(C.v_arena_live())
}

// arena_depth is the number of open scopes.
pub fn arena_depth() int {
	return int(C.v_arena_depth())
}

pub fn load_i64(p voidptr, offset int) int {
	return C.v_ptr_load(p, offset)
}

pub fn store_i64(p voidptr, offset int, value int) {
	C.v_ptr_store(p, offset, value)
}

pub fn load_u8(p voidptr, offset int) int {
	return C.v_ptr_load_u8(p, offset)
}

pub fn store_u8(p voidptr, offset int, value int) {
	C.v_ptr_store_u8(p, offset, value)
}

// copy moves `n` bytes from src to dst; overlapping blocks are not supported.
pub fn copy(dst voidptr, src voidptr, n int) {
	C.v_mem_copy(dst, src, n)
}

// str_ptr exposes the bytes behind a string. Only valid while the string lives.
pub fn str_ptr(s string) voidptr {
	return C.v_str_ptr(s)
}

fn C.v_use_threadsafe_alloc() void
fn C.v_threadsafe_alloc_on() i64

// use_threadsafe_alloc routes every allocation through a locked allocator.
// Call it once on the main thread, before the first `thread.spawn`: the default
// system allocator is not guaranteed to be reentrant.
pub fn use_threadsafe_alloc() {
	C.v_use_threadsafe_alloc()
}

// threadsafe_alloc_on reports whether the locked allocator is active.
pub fn threadsafe_alloc_on() bool {
	return C.v_threadsafe_alloc_on() != 0
}