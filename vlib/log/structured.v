module log

import strings
import time

// 结构化日志：一条日志 = 级别 + 消息 + 若干有序字段。
//
// 设计口径（One Policy）：
//   - 字段用 `Field{key, value}` 的有序数组表示，不用 map——map 会丢插入顺序，
//     而日志字段顺序应当稳定可读、可断言；
//   - 两种落地形态共用同一份字段：文本形态 `msg key=value key2="with space"`，
//     JSON 形态 `{"ts":"…","level":"…","msg":"…","fields":{…}}`；
//   - 值能不加引号就不加（字母/数字/`_-. :/@+,=`），需要时用 `"` 包起来并转义
//     `\" \\ \n \r \t`；JSON 形态对控制字符额外转成 `\u00XX`；
//   - `request_id` 是 Logger 上的一个特殊字段（`set_request_id`），设了就每条都带，
//     用来把一次请求的多条日志串起来——调用方不必每条都手工传。

// Field is one key/value pair carried by a structured log line.
pub struct Field {
pub:
	key   string
	value string
}

// field builds a Field; the constructor keeps call sites short.
pub fn field(key string, value string) Field {
	return Field{
		key:   key
		value: value
	}
}

// is_bare reports whether a value can be printed without quotes.
fn is_bare(v string) bool {
	if v == '' {
		return false
	}
	mut i := 0
	for i < v.len {
		c := strings.byte_at(v, i)
		alpha := (c >= 97 && c <= 122) || (c >= 65 && c <= 90)
		digit := c >= 48 && c <= 57
		punct := c == 95 || c == 45 || c == 46 || c == 58 || c == 47
		extra := c == 64 || c == 43 || c == 44 || c == 61
		if !alpha && !digit && !punct && !extra {
			return false
		}
		i = i + 1
	}
	return true
}

// hex_digit maps 0..15 to a lowercase hex character.
fn hex_digit(n int) string {
	table := '0123456789abcdef'
	return table[n..n + 1]
}

// escape_body escapes a string for a double-quoted literal (no surrounding quotes).
// When `for_json` is set, control bytes below 0x20 that have no short form become
// \u00XX so the result is valid JSON as well.
fn escape_body(v string, for_json bool) string {
	mut b := strings.new_builder(v.len + 16)
	mut i := 0
	for i < v.len {
		c := strings.byte_at(v, i)
		if c == 34 {
			b.write_string('\\"')
		} else if c == 92 {
			b.write_string('\\\\')
		} else if c == 10 {
			b.write_string('\\n')
		} else if c == 13 {
			b.write_string('\\r')
		} else if c == 9 {
			b.write_string('\\t')
		} else if for_json && c < 32 {
			b.write_string('\\u00')
			b.write_string(hex_digit(c / 16))
			b.write_string(hex_digit(c % 16))
		} else {
			b.write_string(v[i..i + 1])
		}
		i = i + 1
	}
	return b.str()
}

// quote_text renders one field value for the text form.
pub fn quote_text(v string) string {
	if is_bare(v) {
		return v
	}
	return '"' + escape_body(v, false) + '"'
}

// quote_json renders one field value as a JSON string literal.
pub fn quote_json(v string) string {
	return '"' + escape_body(v, true) + '"'
}

// iso_utc renders Unix seconds as `YYYY-MM-DDTHH:MM:SSZ`, the JSON timestamp form.
pub fn iso_utc(ts i64) string {
	text := timestamp_text(ts)
	return text[0..10] + 'T' + text[11..19] + 'Z'
}

// set_request_id tags every following line with `request_id`; '' clears it.
pub fn (mut l Logger) set_request_id(id string) {
	l.request_id = id
}

// fields_text appends ` key=value` pairs, request id first when set.
pub fn (l Logger) fields_text(fields []Field) string {
	mut b := strings.new_builder(64)
	if l.request_id != '' {
		b.write_string(' request_id=')
		b.write_string(quote_text(l.request_id))
	}
	for f in fields {
		b.write_string(' ')
		b.write_string(f.key)
		b.write_string('=')
		b.write_string(quote_text(f.value))
	}
	return b.str()
}

// line_fields_at is the text form with an explicit timestamp (testable).
pub fn (l Logger) line_fields_at(level int, msg string, fields []Field, ts i64) string {
	return l.line_at(level, msg, ts) + l.fields_text(fields)
}

// line_fields uses the current wall clock.
pub fn (l Logger) line_fields(level int, msg string, fields []Field) string {
	return l.line_fields_at(level, msg, fields, time.unix())
}

// json_fields_at is the JSON form with an explicit timestamp (testable).
// Fields keep their order and may repeat a key; `request_id` is a separate member.
pub fn (l Logger) json_fields_at(level int, msg string, fields []Field, ts i64) string {
	mut b := strings.new_builder(128)
	b.write_string('{"ts":')
	if l.timestamps {
		b.write_string(quote_json(iso_utc(ts + i64(l.offset_seconds))))
	} else {
		b.write_string('""')
	}
	b.write_string(',"level":')
	b.write_string(quote_json(level_name(level)))
	if l.prefix != '' {
		b.write_string(',"prefix":')
		b.write_string(quote_json(l.prefix))
	}
	b.write_string(',"msg":')
	b.write_string(quote_json(msg))
	if l.request_id != '' {
		b.write_string(',"request_id":')
		b.write_string(quote_json(l.request_id))
	}
	b.write_string(',"fields":{')
	mut i := 0
	for f in fields {
		if i > 0 {
			b.write_string(',')
		}
		b.write_string(quote_json(f.key))
		b.write_string(':')
		b.write_string(quote_json(f.value))
		i = i + 1
	}
	b.write_string('}}')
	return b.str()
}

// emit writes one text line with fields, honouring the level filter.
pub fn (mut l Logger) emit(level int, msg string, fields []Field) {
	if !l.enabled(level) {
		return
	}
	l.write_line(l.line_fields(level, msg, fields))
}

// emit_json writes one JSON line with fields, honouring the level filter.
pub fn (mut l Logger) emit_json(level int, msg string, fields []Field) {
	if !l.enabled(level) {
		return
	}
	l.write_line(l.json_fields_at(level, msg, fields, time.unix()))
}

// write_line routes one already-rendered line to stdout or stderr.
fn (mut l Logger) write_line(text string) {
	if l.to_stderr {
		eprintln(text)
	} else {
		println(text)
	}
}

