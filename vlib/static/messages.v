// `static` 的全部诊断文本。代码里只引用常量，`{...}` 由 fill 替换。
module static

pub const msg_not_found = 'static: not found'
pub const msg_method = 'static: only GET and HEAD'
pub const msg_binary = 'static: `{path}` is binary; the runtime cannot carry NUL bytes in a body yet'

pub fn fill(tpl string, key string, val string) string {
	return tpl.replace('{' + key + '}', val)
}
