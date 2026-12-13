module maps

import strings
import arrays

// P4 基础库：map 的常用操作。
//
// 本子集没有泛型，所以这里按「键是 string、值分别是 string / int / bool」分别提供。
// 键的遍历顺序统一用 `keys()`（内建即有序），因此这些函数的输出是稳定的，
// 可以直接进测试期望。
//
// 约定：
//   - 所有返回新 map 的函数都不改动入参（入参按值传入，内部先克隆再写）；
//   - 合并时右边的值覆盖左边的值，键集合为两侧并集；
//   - `pairs_*` 输出 `key=value`，按 key 排序，可直接写日志或配置文件。

// keys_sorted_str lists the keys of a string map in ascending order.
pub fn keys_sorted_str(m map[string]string) []string {
	return m.keys()
}

// keys_sorted_int lists the keys of an int map in ascending order.
pub fn keys_sorted_int(m map[string]int) []string {
	return m.keys()
}

// has_key reports whether a string map defines `key`.
pub fn has_key(m map[string]string, key string) bool {
	return key in m
}

// has_key_int reports whether an int map defines `key`.
pub fn has_key_int(m map[string]int, key string) bool {
	return key in m
}

// get_or reads a string map member, falling back to `def`.
pub fn get_or(m map[string]string, key string, def string) string {
	if key in m {
		return m[key]
	}
	return def
}

// get_or_int reads an int map member, falling back to `def`.
pub fn get_or_int(m map[string]int, key string, def int) int {
	if key in m {
		return m[key]
	}
	return def
}

// clone_str copies a string map; the copy shares no storage with the input.
pub fn clone_str(m map[string]string) map[string]string {
	mut out := map[string]string{}
	for k, v in m {
		out[k] = v
	}
	return out
}

// clone_int copies an int map.
pub fn clone_int(m map[string]int) map[string]int {
	mut out := map[string]int{}
	for k, v in m {
		out[k] = v
	}
	return out
}

// merge_str unions two string maps; values from `extra` win on duplicate keys.
pub fn merge_str(base map[string]string, extra map[string]string) map[string]string {
	mut out := clone_str(base)
	for k, v in extra {
		out[k] = v
	}
	return out
}

// merge_int unions two int maps; values from `extra` win on duplicate keys.
pub fn merge_int(base map[string]int, extra map[string]int) map[string]int {
	mut out := clone_int(base)
	for k, v in extra {
		out[k] = v
	}
	return out
}

// sum_int adds every value of an int map.
pub fn sum_int(m map[string]int) int {
	mut total := 0
	for _k, v in m {
		total = total + v
	}
	return total
}

// equal_str reports whether two string maps hold the same pairs.
pub fn equal_str(a map[string]string, b map[string]string) bool {
	if a.len != b.len {
		return false
	}
	for k, v in a {
		if !(k in b) {
			return false
		}
		if b[k] != v {
			return false
		}
	}
	return true
}

// pairs_str renders a string map as sorted `key=value` items.
pub fn pairs_str(m map[string]string) []string {
	mut out := []string{}
	keys := m.keys()
	for k in keys {
		out << k + '=' + m[k]
	}
	return out
}

// pairs_text joins `pairs_str` with `sep`, handy for logs.
pub fn pairs_text(m map[string]string, sep string) string {
	return strings.join(pairs_str(m), sep)
}

// from_pairs parses `key=value` items back into a map. Items without `=` are
// ignored; the value may itself contain `=` (only the first one splits).
pub fn from_pairs(items []string) map[string]string {
	mut out := map[string]string{}
	for item in items {
		text := strings.trim_space(item)
		if text == '' {
			continue
		}
		eqpos := strings.index_of(text, '=')
		if eqpos <= 0 {
			continue
		}
		key := text.substr(0, eqpos)
		val := text.substr(eqpos + 1, text.len)
		out[strings.trim_space(key)] = strings.trim_space(val)
	}
	return out
}

// values_sorted_int lists the values of an int map in ascending order.
pub fn values_sorted_int(m map[string]int) []int {
	mut out := []int{}
	for _k, v in m {
		out << v
	}
	return arrays.sorted_ints(out)
}

