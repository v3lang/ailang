// `tmpl` 的全部诊断文本。代码里只引用常量，`{...}` 由 fill 替换。
module tmpl

pub const msg_unclosed_brace = 'template: unclosed `{` at byte {pos}'
pub const msg_extra_brace = 'template: stray `}` at byte {pos}'
pub const msg_unknown_directive = 'template: unknown directive `{name}`'
pub const msg_bad_if = 'template: `@if` needs `条件 { ... }`'
pub const msg_bad_for = 'template: `@for` needs `名字 in 路径 { ... }`'
pub const msg_bad_include = 'template: `@include` needs a quoted name'
pub const msg_bad_cond = 'template: bad condition `{cond}`'
pub const msg_unexpected_else = 'template: `@else` without `@if`'
pub const msg_unknown_template = 'template: no template named `{name}`'
pub const msg_include_too_deep = 'template: include depth over {depth} (cycle?)'
pub const msg_no_file = 'template: cannot read `{path}`'

pub fn fill(tpl string, key string, val string) string {
	return tpl.replace('{' + key + '}', val)
}

pub fn fill2(tpl string, k1 string, v1 string, k2 string, v2 string) string {
	return fill(fill(tpl, k1, v1), k2, v2)
}
