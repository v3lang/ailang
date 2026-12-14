// HTTP 客户端用到的全部诊断文本。代码里只引用常量，不内联字符串；
// `{...}` 是占位符，由 fill / fill2 替换。
module net.http

pub const msg_err_url = 'invalid url: expected http://host[:port][/path]'
pub const msg_err_tls = 'https is not supported yet: this client speaks plain http, no TLS'
pub const msg_err_scheme = 'unsupported scheme `{scheme}`: only http'
pub const msg_err_port = 'invalid port `{port}` in url'
pub const msg_err_connect = 'cannot connect to {host}: {why}'
pub const msg_err_write = 'cannot write request to socket'
pub const msg_err_status = 'empty response: server closed before status line'
pub const msg_err_status_line = 'malformed status line `{line}`'
pub const msg_err_header = 'malformed header line `{line}`'
pub const msg_err_short = 'body truncated: want {want} bytes, got {got}'
pub const msg_err_content_length = 'invalid content-length `{value}`'
pub const msg_err_chunk_head = 'chunked body: missing chunk size line'
pub const msg_err_chunk_size = 'chunked body: invalid chunk size `{line}`'

// 服务端（server.v）。
pub const msg_err_bind = 'cannot listen on {host}: {why}'
pub const msg_err_empty_request = 'empty request: client closed before request line'
pub const msg_err_request_line = 'malformed request line `{line}`'

pub fn fill(tpl string, key string, val string) string {
	return tpl.replace('{' + key + '}', val)
}

pub fn fill2(tpl string, k1 string, v1 string, k2 string, v2 string) string {
	return fill(fill(tpl, k1, v1), k2, v2)
}
