// 文案表用一份 CSV 装所有语言：第一列是 key，其余列是 locale，表头写语言名。
// 这样同一句话的各语种并排在同一行，缺哪一格一眼能看出来——`missing()` 会把
// 空单元格逐条列出来（`key<TAB>locale`），`table()` 则打印对齐的对照表。
//
// 约定：
//   - 单元格按标准 CSV 处理：首字符是 `"` 时读到配对引号，`""` 表示一个引号；
//     不加引号的单元格可以含空格，但不能含逗号（那一行会被切成多列并报错）；
//   - `#` 开头的行与空行是注释/分隔，忽略；
//   - 重复 key、空 key、列数与表头不齐都会让 `load_text` 返回错误文本（文案在
//     `messages.v`），错误里带行号；
//   - `tr(locale, key)` 的优先级：该 locale（`zh-CN` 会退回 `zh`）→ `en` →
//     第一个非空列 → 实在没有就把 key 本身返回，别让界面出现空字符串。
module i18n

import os
import strings

// Catalog 是解析后的文案表。`cells` 按行优先存放：第 r 行第 c 列在
// `cells[r * columns + c]`，c 从 0 起对应 `locales[0]`。
pub struct Catalog {
pub mut:
	locales []string
	keys    []string
	cells   []string
	columns int
}

// load_file 读一个 CSV 文件再解析；读不到时错误文本来自 messages.v。
pub fn load_file(path string) (Catalog, string) {
	if !os.exists(path) {
		return Catalog{}, fill(msg_unreadable, 'path', path)
	}
	cat, err := load_text(os.read_file(path))
	return cat, err
}

// load_text 解析整张表。成功时错误文本为空串。
pub fn load_text(text string) (Catalog, string) {
	mut cat := Catalog{}
	lines := text.split('\n')
	mut header_seen := false
	for k := 0; k < lines.len; k++ {
		line := trim_cr(lines[k])
		if is_skippable(line) {
			continue
		}
		cells := split_csv_line(line)
		if !header_seen {
			if cells.len < 2 {
				return Catalog{}, fill(msg_header, 'n', '${cells.len}')
			}
			for c := 1; c < cells.len; c++ {
				cat.locales << strings.trim_space(cells[c])
			}
			cat.columns = cat.locales.len
			dup := duplicate_index(cat.locales)
			if dup >= 0 {
				return Catalog{}, fill2(msg_dup_locale, 'locale', cat.locales[dup], 'line', '${k + 1}')
			}
			header_seen = true
			continue
		}
		if cells.len > cat.columns + 1 {
			return Catalog{}, fill2(msg_ragged, 'line', '${k + 1}', 'n', '${cells.len - 1}')
		}
		key := strings.trim_space(cells[0])
		if key == '' {
			return Catalog{}, fill(msg_empty_key, 'line', '${k + 1}')
		}
		if cat.has_key(key) {
			return Catalog{}, fill2(msg_dup_key, 'key', key, 'line', '${k + 1}')
		}
		cat.keys << key
		for c := 0; c < cat.columns; c++ {
			if c + 1 < cells.len {
				cat.cells << cells[c + 1]
			} else {
				cat.cells << ''
			}
		}
	}
	if !header_seen {
		return Catalog{}, msg_empty
	}
	return cat, ''
}

// ok 表示表里至少有一个 locale 和一行文案。
pub fn (c Catalog) ok() bool {
	return c.columns > 0 && c.keys.len > 0
}

pub fn (c Catalog) locale_count() int {
	return c.columns
}

pub fn (c Catalog) key_count() int {
	return c.keys.len
}

pub fn (c Catalog) locales_str() string {
	return strings.join(c.locales, ',')
}

pub fn (c Catalog) has_locale(locale string) bool {
	return c.column_of(locale) >= 0
}

pub fn (c Catalog) has_key(key string) bool {
	return c.row_of(key) >= 0
}

// tr 取一条文案，按 locale → 语言基名 → en → 第一个非空列的顺序回退。
// 全都空时返回 key，界面不会出现空白。
pub fn (c Catalog) tr(locale string, key string) string {
	col := c.column_of(locale)
	if col >= 0 {
		v := c.at_col(key, col)
		if v != '' {
			return v
		}
	}
	en := c.column_of('en')
	if en >= 0 && en != col {
		v := c.at_col(key, en)
		if v != '' {
			return v
		}
	}
	for i := 0; i < c.columns; i++ {
		if i == col || i == en {
			continue
		}
		v := c.at_col(key, i)
		if v != '' {
			return v
		}
	}
	return key
}

// tr_args 在 tr 的基础上把 `{0}`、`{1}`… 换成实参。
pub fn (c Catalog) tr_args(locale string, key string, args []string) string {
	mut s := c.tr(locale, key)
	for i := 0; i < args.len; i++ {
		s = s.replace('{' + '${i}' + '}', args[i])
	}
	return s
}

// trn 取带数量的文案：先找 `key|one` / `key|other`，找不到再退回 `key`，
// 两者都会把 `{n}` 换成数字本身。
pub fn (c Catalog) trn(locale string, key string, n i64) string {
	suffix := plural_suffix(locale, n)
	plural_key := key + '|' + suffix
	v := c.tr(locale, plural_key)
	if v != plural_key {
		return v.replace('{n}', '${n}')
	}
	return c.tr(locale, key).replace('{n}', '${n}')
}

// at 取原始单元格，缺失给空串（不做回退，缺格检查用它）。
pub fn (c Catalog) at(locale string, key string) string {
	col := c.column_of(locale)
	if col < 0 {
		return ''
	}
	return c.at_col(key, col)
}

// missing 列出所有空单元格，一行一个 `key<TAB>locale`；CI 里断言它为空即
// 等价于"没有漏翻"。
pub fn (c Catalog) missing() []string {
	mut out := []string{}
	for r := 0; r < c.keys.len; r++ {
		for col := 0; col < c.columns; col++ {
			if c.cells[r * c.columns + col] == '' {
				out << c.keys[r] + '\t' + c.locales[col]
			}
		}
	}
	return out
}

// coverage 每个 locale 一行 `name filled/total`。
pub fn (c Catalog) coverage() []string {
	mut out := []string{}
	for col := 0; col < c.columns; col++ {
		mut filled := 0
		for r := 0; r < c.keys.len; r++ {
			if c.cells[r * c.columns + col] != '' {
				filled = filled + 1
			}
		}
		out << c.locales[col] + ' ' + '${filled}' + '/' + '${c.keys.len}'
	}
	return out
}

// table 按显示宽度对齐打印整张表，空单元格写成 `—`，用于人工对照。
// 列宽按"东亚字符占两格"估算，所以中英混排也能对齐。
pub fn (c Catalog) table() []string {
	mut widths := []int{}
	widths << display_width('key')
	for i := 0; i < c.columns; i++ {
		widths << display_width(c.locales[i])
	}
	for r := 0; r < c.keys.len; r++ {
		kw := display_width(c.keys[r])
		if kw > widths[0] {
			widths[0] = kw
		}
		for col := 0; col < c.columns; col++ {
			v := c.cells[r * c.columns + col]
			if v == '' {
				continue
			}
			w := display_width(v)
			if w > widths[col + 1] {
				widths[col + 1] = w
			}
		}
	}
	mut out := []string{}
	mut head := pad_right('key', widths[0])
	for i := 0; i < c.columns; i++ {
		head = head + ' | ' + pad_right(c.locales[i], widths[i + 1])
	}
	out << head
	mut sep := strings.repeat('-', widths[0])
	for i := 0; i < c.columns; i++ {
		sep = sep + '-+-' + strings.repeat('-', widths[i + 1])
	}
	out << sep
	for r := 0; r < c.keys.len; r++ {
		mut line := pad_right(c.keys[r], widths[0])
		for col := 0; col < c.columns; col++ {
			mut cell := c.cells[r * c.columns + col]
			if cell == '' {
				cell = '—'
			}
			line = line + ' | ' + pad_right(cell, widths[col + 1])
		}
		out << line
	}
	return out
}

// negotiate 从 `Accept-Language` 里挑第一个受支持的语言（按出现顺序，
// 不解析 q 值权重），都不支持时返回 `fallback`。
pub fn negotiate(accept string, supported []string, fallback string) string {
	parts := accept.split(',')
	for i := 0; i < parts.len; i++ {
		mut item := strings.trim_space(parts[i])
		semi := strings.index_of(item, ';')
		if semi >= 0 {
			item = strings.trim_space(head_before(item, semi))
		}
		if item == '' || item == '*' {
			continue
		}
		base := base_locale(item)
		for j := 0; j < supported.len; j++ {
			if supported[j] == item || supported[j] == base {
				return supported[j]
			}
		}
	}
	if supported.len == 0 {
		return fallback
	}
	for j := 0; j < supported.len; j++ {
		if supported[j] == fallback {
			return fallback
		}
	}
	return supported[0]
}

// plural_suffix 只覆盖常见两类：中日韩越泰印尼永远 `other`，其余按 n == 1
// 走 `one`。
pub fn plural_suffix(locale string, n i64) string {
	base := base_locale(locale)
	if base == 'zh' || base == 'ja' || base == 'ko' || base == 'vi' || base == 'th' || base == 'id' {
		return 'other'
	}
	if n == 1 {
		return 'one'
	}
	return 'other'
}

fn (c Catalog) at_col(key string, col int) string {
	r := c.row_of(key)
	if r < 0 || col < 0 || col >= c.columns {
		return ''
	}
	return c.cells[r * c.columns + col]
}

fn (c Catalog) row_of(key string) int {
	for i := 0; i < c.keys.len; i++ {
		if c.keys[i] == key {
			return i
		}
	}
	return -1
}

// column_of 先精确匹配，再把 `zh-CN` 退成 `zh`。
fn (c Catalog) column_of(locale string) int {
	for i := 0; i < c.locales.len; i++ {
		if c.locales[i] == locale {
			return i
		}
	}
	base := base_locale(locale)
	if base != locale {
		for i := 0; i < c.locales.len; i++ {
			if c.locales[i] == base {
				return i
			}
		}
	}
	return -1
}

fn duplicate_index(items []string) int {
	for i := 0; i < items.len; i++ {
		for j := i + 1; j < items.len; j++ {
			if items[i] == items[j] {
				return j
			}
		}
	}
	return -1
}

fn base_locale(locale string) string {
	cut := strings.index_of(locale, '-')
	if cut < 0 {
		return locale
	}
	return head_before(locale, cut)
}

fn head_before(s string, cut int) string {
	mut b := strings.new_builder(cut + 1)
	for i := 0; i < cut; i++ {
		b.write_string(s[i])
	}
	return b.str()
}

fn trim_cr(line string) string {
	if line.ends_with('\r') {
		return head_before(line, line.len - 1)
	}
	return line
}

fn is_skippable(line string) bool {
	trimmed := strings.trim_space(line)
	if trimmed == '' {
		return true
	}
	return trimmed.starts_with('#')
}

// split_csv_line 切一行。引号只在单元格开头生效，`""` 转义成一个引号。
fn split_csv_line(line string) []string {
	mut out := []string{}
	mut cur := strings.new_builder(32)
	mut in_quote := false
	mut cell_start := true
	mut i := 0
	for i < line.len {
		ch := line[i]
		if in_quote {
			if ch == '"' {
				if i + 1 < line.len && line[i + 1] == '"' {
					cur.write_string('"')
					i = i + 2
				} else {
					in_quote = false
					i = i + 1
				}
			} else {
				cur.write_string(ch)
				i = i + 1
			}
			continue
		}
		if ch == '"' && cell_start {
			in_quote = true
			cell_start = false
			i = i + 1
			continue
		}
		if ch == ',' {
			out << cur.str()
			cur = strings.new_builder(32)
			cell_start = true
			i = i + 1
			continue
		}
		cur.write_string(ch)
		cell_start = false
		i = i + 1
	}
	out << cur.str()
	return out
}

// display_width 按 UTF-8 首字节估算显示宽度：三/四字节的多为全角，算两格。
fn display_width(s string) int {
	mut w := 0
	for i := 0; i < s.len; i++ {
		b := strings.byte_at(s, i)
		if b >= 0x80 && b < 0xC0 {
			continue
		}
		if b >= 0xE0 {
			w = w + 2
		} else {
			w = w + 1
		}
	}
	return w
}

fn pad_right(s string, w int) string {
	mut out := s
	mut cur := display_width(s)
	for cur < w {
		out = out + ' '
		cur = cur + 1
	}
	return out
}
