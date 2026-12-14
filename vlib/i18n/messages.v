// i18n 解析文案表用到的全部诊断文本。代码里只引用常量，不内联字符串；
// `{...}` 是占位符，由 fill / fill2 替换。
module i18n

pub const msg_empty = 'translation table is empty (no `key,<locale>...` header)'
pub const msg_header = 'header needs a key column plus at least one locale, got {n} column(s)'
pub const msg_ragged = 'row {line}: more cells than the header declares (extra {n})'
pub const msg_dup_key = 'row {line}: duplicate key `{key}`'
pub const msg_dup_locale = 'header line {line}: duplicate locale `{locale}`'
pub const msg_empty_key = 'row {line}: empty key'
pub const msg_unreadable = 'cannot read `{path}`'

pub fn fill(tpl string, key string, val string) string {
	return tpl.replace('{' + key + '}', val)
}

pub fn fill2(tpl string, k1 string, v1 string, k2 string, v2 string) string {
	return fill(fill(tpl, k1, v1), k2, v2)
}
