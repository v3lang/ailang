module strings

import runtime

fn C.v_str_from_cp(cp i64) string

// byte_at returns the unsigned byte at `i`, or -1 when the index is outside
// the string. `s[i]` yields a one-character string; parsing code that needs a
// character code uses this instead.
pub fn byte_at(s string, i int) int {
	if i < 0 || i >= s.len {
		return -1
	}
	return runtime.load_u8(runtime.str_ptr(s), i)
}

// from_codepoint encodes one Unicode scalar value as UTF-8. Surrogates and
// values past U+10FFFF become U+FFFD.
pub fn from_codepoint(cp int) string {
	return C.v_str_from_cp(i64(cp))
}

pub fn repeat(s string, n int) string {
	mut out := ''
	for i := 0; i < n; i++ {
		out = out + s
	}
	return out
}

pub fn join(items []string, sep string) string {
	if items.len == 0 {
		return ''
	}
	if items.len == 1 {
		return items[0]
	}
	return join_range(items, sep, 0, items.len)
}

// join_range splits the range in half before concatenating, so the total
// allocated bytes are O(n log n) instead of the O(n^2) of appending item by
// item. The runtime never frees (no GC yet), so one-by-one accumulation keeps
// every intermediate string alive: a 114 KB JSON encode ate 3 GB on 64-bit and
// hit OOM. Recursion depth is only log2(n).
fn join_range(items []string, sep string, lo int, hi int) string {
	if hi - lo == 1 {
		return items[lo]
	}
	mid := lo + (hi - lo) / 2
	return join_range(items, sep, lo, mid) + sep + join_range(items, sep, mid, hi)
}

pub fn contains(s string, needle string) bool {
	return s.contains(needle)
}

pub fn starts_with(s string, prefix string) bool {
	return s.starts_with(prefix)
}

pub fn ends_with(s string, suffix string) bool {
	return s.ends_with(suffix)
}

pub fn index_of(s string, needle string) int {
	return s.index(needle)
}

pub fn trim_space(s string) string {
	return s.trim_space()
}

pub fn to_upper(s string) string {
	return s.to_upper()
}

pub fn to_lower(s string) string {
	return s.to_lower()
}

pub fn split(s string, sep string) []string {
	return s.split(sep)
}

pub fn replace(s string, before string, after string) string {
	return s.replace(before, after)
}

// Builder accumulates pieces and joins them once.  The subset has no
// amortised byte buffer, so the pieces are kept as separate strings and
// `str()` concatenates them in one pass.
pub struct Builder {
pub mut:
	parts []string
	total int
}

pub fn new_builder(initial_size int) Builder {
	return Builder{}
}

pub fn (mut b Builder) write_string(s string) {
	b.parts << s
	b.total = b.total + s.len
}

pub fn (mut b Builder) writeln(s string) {
	b.write_string(s)
	b.write_string('\n')
}

pub fn (b Builder) str() string {
	return join(b.parts, '')
}
