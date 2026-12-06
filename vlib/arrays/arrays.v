module arrays

pub fn sum(xs []int) int {
	mut total := 0
	for x in xs {
		total = total + x
	}
	return total
}

pub fn min(xs []int) int {
	if xs.len == 0 {
		return 0
	}
	mut best := xs[0]
	for x in xs {
		if x < best {
			best = x
		}
	}
	return best
}

pub fn max(xs []int) int {
	if xs.len == 0 {
		return 0
	}
	mut best := xs[0]
	for x in xs {
		if x > best {
			best = x
		}
	}
	return best
}

pub fn contains(xs []int, needle int) bool {
	for x in xs {
		if x == needle {
			return true
		}
	}
	return false
}

pub fn index_of(xs []int, needle int) int {
	for i, x in xs {
		if x == needle {
			return i
		}
	}
	return -1
}

pub fn reverse(xs []int) []int {
	mut out := []int{}
	for i := xs.len - 1; i >= 0; i-- {
		out << xs[i]
	}
	return out
}

// Copy-sorting helpers: `xs.sort()` sorts in place through the builtin, these
// return a sorted copy so callers can keep the original order.
pub fn sorted_strings(xs []string) []string {
	return xs.sorted()
}

pub fn sorted_ints(xs []int) []int {
	return xs.sorted()
}
