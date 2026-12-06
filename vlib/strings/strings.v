module strings

pub fn repeat(s string, n int) string {
	mut out := ''
	for i := 0; i < n; i++ {
		out = out + s
	}
	return out
}

pub fn join(items []string, sep string) string {
	mut out := ''
	for i, item in items {
		if i > 0 {
			out = out + sep
		}
		out = out + item
	}
	return out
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
