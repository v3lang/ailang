// JSON 解析与编码用到的全部诊断文本。代码里只引用常量，不内联字符串；
// `{...}` 是占位符，由 fill / fill2 替换。
module json

pub const msg_expected = 'expected {want} at {pos}'
pub const msg_unexpected = 'unexpected character `{char}` at {pos}'
pub const msg_unterminated = 'unterminated string from {start} at {pos}'
pub const msg_bad_escape = 'invalid escape sequence `{char}` at {pos}'
pub const msg_bad_unicode = 'invalid unicode escape at {pos} (hex digit {digit})'
pub const msg_bad_number = 'invalid number from {start} to {pos}'
pub const msg_deep = 'nesting deeper than {max} levels at {pos}'
pub const msg_trailing = 'trailing character `{char}` at {pos}'

pub fn fill(tpl string, key string, val string) string {
	return tpl.replace('{' + key + '}', val)
}

pub fn fill2(tpl string, k1 string, v1 string, k2 string, v2 string) string {
	return fill(fill(tpl, k1, v1), k2, v2)
}
