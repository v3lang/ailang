// `.env` 解析器：一行一个 `key=value`，够用就行。
//
// 支持的写法（就是 12-factor 那套）：
//   KEY=value            原样保留，去掉首尾空白
//   KEY = value          等号两侧空白会被 trim
//   export KEY=value     前缀 `export ` 被忽略
//   KEY="a b"            两侧同种引号整体剥掉（不处理内部转义）
//   KEY=a # note         未加引号时，` #` 之后当注释丢掉
//   # 注释 / 空行         跳过
//
// 不支持的：多行值、`\n` 转义、变量展开（`${OTHER}` 原样保留）。值里的 `#`
// 只要不是「空格 + #」就属于值本身（比如密码 `p#1`）。
//
// 错误都带行号，且是「首错即停」——`load_file` 只报第一条，避免一屏噪声。
module config

import strings

// parse_int 解析十进制整数（可带 +/-）。空串、多余字符一律 false。
pub fn parse_int(text string) (int, bool) {
	t := strings.trim_space(text)
	if t.len == 0 {
		return 0, false
	}
	mut i := 0
	mut neg := false
	c := strings.byte_at(t, 0)
	if c == 45 {
		neg = true
		i = 1
	} else if c == 43 {
		i = 1
	}
	if i >= t.len {
		return 0, false
	}
	mut v := 0
	for i < t.len {
		ch := strings.byte_at(t, i)
		if ch < 48 || ch > 57 {
			return 0, false
		}
		v = v * 10 + (ch - 48)
		i++
	}
	if neg {
		return 0 - v, true
	}
	return v, true
}

// parse_bool 认 1/true/yes/on 与 0/false/no/off，大小写不限。
pub fn parse_bool(text string) (bool, bool) {
	t := strings.to_lower(strings.trim_space(text))
	if t == '1' || t == 'true' || t == 'yes' || t == 'on' {
		return true, true
	}
	if t == '0' || t == 'false' || t == 'no' || t == 'off' {
		return false, true
	}
	return false, false
}

// parse_env_line 解析一行。第二个返回值表示这行是不是键值行（空行与注释为
// false），第三个返回值非空则是带行号的格式错误。
pub fn parse_env_line(raw string, lineno int) (Pair, bool, string) {
	mut line := raw
	if lineno == 1 {
		// UTF-8 BOM：EF BB BF
		if line.len >= 3 && strings.byte_at(line, 0) == 239 && strings.byte_at(line, 1) == 187 && strings.byte_at(line, 2) == 191 {
			line = line[3..]
		}
	}
	if strings.ends_with(line, '\r') {
		line = line[0..line.len - 1]
	}
	line = strings.trim_space(line)
	if line == '' {
		return empty_pair(), false, ''
	}
	if strings.byte_at(line, 0) == 35 {
		return empty_pair(), false, ''
	}
	mut body := line
	if strings.starts_with(body, 'export ') {
		body = strings.trim_space(body[7..])
	}
	at := strings.index_of(body, '=')
	if at < 0 {
		return empty_pair(), false, fill(fill(msg_line_no_equal, 'line', '$lineno'), 'text', line)
	}
	key := strings.trim_space(body[0..at])
	value := strings.trim_space(body[at + 1..])
	if key == '' {
		return empty_pair(), false, fill(fill(msg_line_empty_key, 'line', '$lineno'), 'text', line)
	}
	if !key_valid(key) {
		return empty_pair(), false, fill(fill(msg_line_bad_key, 'line', '$lineno'), 'text', key)
	}
	return Pair{
		key:   key
		value: strip_value(value)
	}, true, ''
}

// parse_env_text 解析整份文本，返回键值对与错误列表（每行最多一条）。
pub fn parse_env_text(text string) ([]Pair, []string) {
	mut pairs := []Pair{}
	mut errs := []string{}
	if text == '' {
		return pairs, errs
	}
	lines := strings.split(text, '\n')
	mut i := 0
	for i < lines.len {
		p, is_pair, err := parse_env_line(lines[i], i + 1)
		if err != '' {
			errs << err
		} else if is_pair {
			pairs << p
		}
		i++
	}
	return pairs, errs
}

// key_valid：键只允许 [A-Za-z0-9_.-]，方便直接映射成环境变量名。
pub fn key_valid(key string) bool {
	mut i := 0
	for i < key.len {
		c := strings.byte_at(key, i)
		ok := (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122)
		if !ok && c != 95 && c != 46 && c != 45 {
			return false
		}
		i++
	}
	return key != ''
}

fn strip_value(v string) string {
	if v.len >= 2 {
		first := strings.byte_at(v, 0)
		last := strings.byte_at(v, v.len - 1)
		if (first == 34 && last == 34) || (first == 39 && last == 39) {
			return v[1..v.len - 1]
		}
	}
	cut := strings.index_of(v, ' #')
	if cut >= 0 {
		return strings.trim_space(v[0..cut])
	}
	return v
}

fn empty_pair() Pair {
	return Pair{
		key:   ''
		value: ''
	}
}
