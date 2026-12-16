// `veb` 模块用到的全部诊断文本与固定响应文案。代码里只引用常量，不内联字符串；
// `{...}` 是占位符，由 fill / fill2 替换。
module veb

pub const msg_not_found = '404 not found'
pub const msg_method_not_allowed = '405 method not allowed'
pub const msg_bad_pattern = 'invalid route pattern `{pattern}`: empty segment'
pub const msg_bad_param = 'invalid route pattern `{pattern}`: `:` needs a name'
pub const msg_wildcard_not_last = 'invalid route pattern `{pattern}`: `*` must be the last segment'
pub const msg_dup_route = 'duplicate route {method} {pattern}'
pub const msg_bind = 'cannot listen on {host}:{port}'

pub fn fill(tpl string, key string, val string) string {
	return tpl.replace('{' + key + '}', val)
}

pub fn fill2(tpl string, k1 string, v1 string, k2 string, v2 string) string {
	return fill(fill(tpl, k1, v1), k2, v2)
}
