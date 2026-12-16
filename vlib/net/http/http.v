// HTTP/1.1 客户端（P4 网络）。只跑在 `vlib/net` 的 TCP 之上：连上、写请求、
// 按 Content-Length / chunked / 关连接三种方式读正文。TLS 没做，`https://` 直接报错。
//
// 限制：正文是 C 字符串，含 NUL 的二进制体会被截断；IPv6 字面量（`[::1]:80`）
// 与代理、重定向、keep-alive 复用都不在本文档范围内——`Connection: close` 每次一连接。
module net.http

import net
import strings

const default_timeout_ms = 10000

// 请求头/响应头都是保序的 (name, value) 数组：同名头（`Set-Cookie`）要能全部留住，
// 而本子集里 `map` 会去重。
pub struct Header {
pub mut:
	name  string
	value string
}

pub struct Url {
pub mut:
	scheme string
	host   string
	port   int
	path   string
	query  string
}

pub struct Request {
pub mut:
	method     string
	url        string
	// 服务端侧：请求行里的协议版本（`HTTP/1.1`）与待读正文长度。
	proto       string
	body_wanted int
	headers     []Header
	body        string
	timeout_ms  int
	// 服务端侧：对端地址 `ip:port`（`TcpConn.peer()`）。客户端与纯解析里是空串。
	peer        string
}

pub struct Response {
pub mut:
	proto      string
	status     int
	reason     string
	headers    []Header
	body       string
	err        string
	bytes_read int
}

// 把 URL 切成连接与请求行需要的几段。只认 `http://host[:port][/path][?query]`。
pub fn parse_url(raw string) (Url, string) {
	mut u := Url{}
	sep := strings.index_of(raw, '://')
	if sep <= 0 {
		return u, msg_err_url
	}
	u.scheme = strings.to_lower(raw[0..sep])
	if u.scheme != 'http' {
		if u.scheme == 'https' {
			return u, msg_err_tls
		}
		return u, fill(msg_err_scheme, 'scheme', u.scheme)
	}
	rest := raw[sep + 3..]
	if rest.len == 0 {
		return u, msg_err_url
	}
	slash := strings.index_of(rest, '/')
	mut authority := rest
	if slash >= 0 {
		authority = rest[0..slash]
		u.path = rest[slash..]
	} else {
		u.path = '/'
	}
	q := strings.index_of(u.path, '?')
	if q >= 0 {
		u.query = u.path[q + 1..]
		u.path = u.path[0..q]
	}
	if u.path.len == 0 {
		u.path = '/'
	}
	colon := strings.index_of(authority, ':')
	if colon >= 0 {
		u.host = authority[0..colon]
		port := parse_dec(authority[colon + 1..])
		if port <= 0 {
			return u, fill(msg_err_port, 'port', authority[colon + 1..])
		}
		u.port = port
	} else {
		u.host = authority
		u.port = 80
	}
	if u.host.len == 0 {
		return u, msg_err_url
	}
	return u, ''
}

// `GET`：带默认头，正文为空。
pub fn get(url string) Response {
	mut req := Request{}
	req.method = 'GET'
	req.url = url
	return send(req)
}

// `POST`：正文用 Content-Length 发送。
pub fn post(url string, body string) Response {
	mut req := Request{}
	req.method = 'POST'
	req.url = url
	req.body = body
	return send(req)
}

// 发一个请求。任何一步失败都写进 `Response.err`，调用方只需看 `ok()`/`err`。
pub fn send(req Request) Response {
	mut r := Response{}
	u, uerr := parse_url(req.url)
	if uerr != '' {
		r.err = uerr
		return r
	}
	mut method := 'GET'
	if req.method.len > 0 {
		method = req.method
	}
	mut timeout := default_timeout_ms
	if req.timeout_ms > 0 {
		timeout = req.timeout_ms
	}

	mut c := net.connect(u.host, u.port)
	mut tries := 0
	for !c.ok() && tries < 20 {
		c = net.connect(u.host, u.port)
		tries = tries + 1
	}
	if !c.ok() {
		r.err = fill2(msg_err_connect, 'host', u.host, 'why', c.err())
		return r
	}
	c.set_timeout(timeout)
	text := build_request(method, u, req)
	if c.write(text) <= 0 {
		r.err = msg_err_write
		c.close()
		return r
	}

	mut rd := Reader{
		c: c
	}
	r = rd.read_response()
	c.close()
	return r
}

// 请求行 + 头 + 空行 + 正文。
fn build_request(method string, u Url, req Request) string {
	mut b := strings.new_builder(256)
	authority := u.host
	mut target := u.path
	if u.query.len > 0 {
		target = target + '?' + u.query
	}
	b.write_string(method + ' ' + target + ' HTTP/1.1\n')
	b.write_string('Host: ' + authority + host_port_suffix(u) + '\n')
	b.write_string('User-Agent: vlang/0.4.0\n')
	b.write_string('Accept: */*\n')
	b.write_string('Connection: close\n')
	if req.body.len > 0 {
		b.write_string('Content-Length: ' + '${req.body.len}' + '\n')
	}
	for h in req.headers {
		if h.name.len == 0 {
			continue
		}
		b.write_string(h.name + ': ' + h.value + '\n')
	}
	b.write_string('\n')
	if req.body.len > 0 {
		b.write_string(req.body)
	}
	return b.str()
}

// 默认 80 端口不写进 Host，与常见客户端一致。
fn host_port_suffix(u Url) string {
	if u.port == 80 {
		return ''
	}
	return ':' + '${u.port}'
}

struct Reader {
mut:
	c   net.TcpConn
	err string
}

fn (mut rd Reader) line() string {
	return rd.c.read_line()
}

// 精确读 n 字节：`read_upto` 只 recv 一次，所以要循环到够数或对端关闭。
fn (mut rd Reader) exactly(n int) string {
	mut b := strings.new_builder(n + 16)
	mut got := 0
	for got < n {
		mut want := n - got
		if want > 8192 {
			want = 8192
		}
		chunk := rd.c.read_upto(want)
		if chunk.len == 0 {
			break
		}
		b.write_string(chunk)
		got = got + chunk.len
	}
	text := b.str()
	if text.len > n {
		return text[0..n]
	}
	if text.len < n {
		rd.err = fill2(msg_err_short, 'want', '${n}', 'got', '${text.len}')
	}
	return text
}

// 读到对端关连接为止（没有 Content-Length 也没有 chunked）。
fn (mut rd Reader) until_close() string {
	mut b := strings.new_builder(256)
	for {
		chunk := rd.c.read_upto(8192)
		if chunk.len == 0 {
			break
		}
		b.write_string(chunk)
	}
	return b.str()
}

// chunked：十六进制长度行、数据、CRLF，长度为 0 时读掉 trailer。
fn (mut rd Reader) chunked_body() string {
	mut b := strings.new_builder(256)
	mut more := true
	for more {
		mut head := rd.line()
		if head.len == 0 {
			rd.err = msg_err_chunk_head
			return b.str()
		}
		semi := strings.index_of(head, ';')
		if semi >= 0 {
			head = head[0..semi]
		}
		size := parse_hex(strings.trim_space(head))
		if size < 0 {
			rd.err = fill(msg_err_chunk_size, 'line', head)
			return b.str()
		}
		if size == 0 {
			mut trailing := true
			for trailing {
				tail := rd.line()
				if tail.len == 0 {
					trailing = false
				}
			}
			return b.str()
		}
		part := rd.exactly(size)
		b.write_string(part)
		if part.len < size {
			more = false
		} else {
			rd.line() // 吃掉数据后面的 CRLF
		}
	}
	return b.str()
}

fn (mut rd Reader) read_response() Response {
	mut r := Response{}
	status := rd.line()
	if status.len == 0 {
		r.err = msg_err_status
		return r
	}
	sp1 := strings.index_of(status, ' ')
	if sp1 <= 0 {
		r.err = fill(msg_err_status_line, 'line', status)
		return r
	}
	r.proto = status[0..sp1]
	rest := status[sp1 + 1..]
	sp2 := strings.index_of(rest, ' ')
	mut code_text := rest
	if sp2 >= 0 {
		code_text = rest[0..sp2]
		r.reason = rest[sp2 + 1..]
	}
	code := parse_dec(code_text)
	if code <= 0 {
		r.err = fill(msg_err_status_line, 'line', status)
		return r
	}
	r.status = code

	for {
		line := rd.line()
		if line.len == 0 {
			break
		}
		colon := strings.index_of(line, ':')
		if colon <= 0 {
			r.err = fill(msg_err_header, 'line', line)
			return r
		}
		mut h := Header{}
		h.name = strings.trim_space(line[0..colon])
		h.value = strings.trim_space(line[colon + 1..])
		r.headers << h
	}

	cl := header_of(r.headers, 'content-length')
	te := strings.to_lower(header_of(r.headers, 'transfer-encoding'))
	if strings.contains(te, 'chunked') {
		r.body = rd.chunked_body()
	} else if cl != '' {
		n := parse_dec(cl)
		if n < 0 {
			r.err = fill(msg_err_content_length, 'value', cl)
			return r
		}
		r.body = rd.exactly(n)
	} else {
		r.body = rd.until_close()
	}
	r.bytes_read = r.body.len
	if rd.err != '' {
		r.err = rd.err
	}
	return r
}

// 头名大小写不敏感；同名头取第一个。
pub fn header_of(headers []Header, name string) string {
	want := strings.to_lower(name)
	for h in headers {
		if strings.to_lower(h.name) == want {
			return h.value
		}
	}
	return ''
}

pub fn (r Response) ok() bool {
	if r.err != '' {
		return false
	}
	return r.status >= 200 && r.status < 300
}

// 状态码 2xx/3xx 都算拿到响应，`ok()` 才是「业务成功」。
pub fn (r Response) reached() bool {
	return r.err == '' && r.status > 0
}

pub fn (r Response) header(name string) string {
	return header_of(r.headers, name)
}

// `Set-Cookie` 可以有多个，按出现顺序全取。
pub fn (r Response) set_cookies() []string {
	mut out := []string{}
	for h in r.headers {
		if strings.to_lower(h.name) == 'set-cookie' {
			out << h.value
		}
	}
	return out
}

// 十进制解析，失败返回 -1（本子集没有 strconv，`flag` 的解析器在别的模块）。
fn parse_dec(text string) int {
	if text.len == 0 {
		return -1
	}
	mut value := 0
	mut i := 0
	for i < text.len {
		d := strings.byte_at(text, i)
		if d < 48 || d > 57 {
			return -1
		}
		value = value * 10 + (d - 48)
		i = i + 1
	}
	return value
}

fn parse_hex(text string) int {
	if text.len == 0 {
		return -1
	}
	mut value := 0
	mut i := 0
	for i < text.len {
		c := strings.byte_at(text, i)
		mut d := -1
		if c >= 48 && c <= 57 {
			d = c - 48
		} else if c >= 97 && c <= 102 {
			d = c - 87
		} else if c >= 65 && c <= 70 {
			d = c - 55
		}
		if d < 0 {
			return -1
		}
		value = value * 16 + d
		i = i + 1
	}
	return value
}
