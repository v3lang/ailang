// HTTP/1.1 服务端（P4 网络）。与 `http.v` 的客户端同属 `net.http`：
// 复用 `Request` / `Response` / `Header`。解析与响应拼装都是纯函数，不碰 socket，
// 因此可以脱网单测；`Server` 只负责 accept、读、调 handler、写回。
//
// 限制：请求正文只认 Content-Length（不认 chunked）；不支持 gzip；
// 不生成 Date 头（本子集没有本地时区格式化）；`Expect: 100-continue` 只回 100。
module net.http

import net
import os
import strings

const server_name = 'vlang/0.4.0'
const max_head_bytes = 65536

// handler：实现 `handle(req) Response` 的结构体（路由表放字段里）即可。
// 本子集的结构体字段不能存 interface 值，所以 handler 只作为参数传进 run/serve_one。
pub interface Handler {
	handle(req Request) Response
}

// 一个监听中的服务端。`run(handler)` 是死循环；`serve_one(handler)` 只处理一个连接。
pub struct Server {
pub mut:
	host       string
	port       int
	listener   net.TcpListener
	err        string
	// timeout_ms > 0 时给每个已接受连接的读操作设超时（慢客户端不会一直占着）。
	timeout_ms int
	// 已经请求停止（`stop()` 置位）。`run` 在下一轮 accept 前检查它。
	stopped    bool
}

// 绑定并监听。失败时 `err` 非空，`ok()` 为 false。
pub fn serve(host string, port int) Server {
	mut s := Server{}
	s.host = host
	s.port = port
	s.listener = net.listen(host, port)
	if !s.listener.ok() {
		s.err = fill2(msg_err_bind, 'host', host, 'why', s.listener.err())
	}
	return s
}

pub fn (s Server) ok() bool {
	return s.err == ''
}

// set_timeout 设每个连接的读超时；0 表示不设（阻塞等对端）。
pub fn (mut s Server) set_timeout(ms int) {
	s.timeout_ms = ms
}

// accept 一个连接、处理、关闭，返回是否成功处理了一个连接。
pub fn (s Server) serve_one(handler Handler) bool {
	if !s.ok() {
		return false
	}
	c := s.listener.accept()
	if !c.ok() {
		return false
	}
	if s.timeout_ms > 0 {
		c.set_timeout(s.timeout_ms)
	}
	serve_conn(c, handler)
	return true
}
// accept 循环。
//
// 退出条件只有两个：`stop()` 关掉监听 socket 后 accept 失败，或 accept 反复失败。
// **不能再 `continue`**——监听关掉以后 accept 永远失败，`continue` 会变成满 CPU 空转。
// 串行服务端（一次一个连接）里这同时就是“优雅停止”：`stop()` 之后当前请求会跑完，
// 下一条连接不再被接受。
pub fn (s Server) run(handler Handler) {
	for {
		if s.stopped {
			break
		}
		c := s.listener.accept()
		if !c.ok() {
			break
		}
		if s.timeout_ms > 0 {
			c.set_timeout(s.timeout_ms)
		}
		serve_conn(c, handler)
	}
}

// stop 停止接受新连接并唤醒阻塞中的 accept。可以从事先 spawn 的线程里调用。
pub fn (mut s Server) stop() {
	s.stopped = true
	s.listener.close()
}

// 处理一个已连上的 socket。HTTP/1.1 且没写 `Connection: close` 时继续读下一个请求，
// 对端先关（读到空）就结束。
pub fn serve_conn(c net.TcpConn, handler Handler) {
	mut keep := true
	for keep {
		head := read_head(c)
		if head.len == 0 {
			break
		}
		parsed, perr := parse_request(head)
		mut req := Request{}
		req = parsed
		req.peer = c.peer()
		mut res := Response{}
		if perr != '' {
			res = error_response(400, perr)
		} else {
			if req.body_wanted > 0 {
				req.body = read_body(c, req)
			}
			if strings.to_lower(req.header('expect')) == '100-continue' {
				c.write('HTTP/1.1 100 Continue\r\n\r\n')
			}
			res = handler.handle(req)
		}
		if c.write(response_text(res)) <= 0 {
			break
		}
		if req.proto != 'HTTP/1.1' || strings.to_lower(req.header('connection')) == 'close' {
			keep = false
		}
	}
	c.close()
}

// 读到空行为止（含空行）。返回状态/请求行与各头，不含正文。
fn read_head(c net.TcpConn) string {
	mut b := strings.new_builder(256)
	mut total := 0
	for {
		line := c.read_line()
		if line.len == 0 {
			return b.str()
		}
		b.write_string(line + '\n')
		total = total + line.len + 1
		if total > max_head_bytes {
			return b.str()
		}
	}
	return b.str()
}

// 请求行 + 头 → `Request`；正文与 body_wanted 由调用方补。
pub fn parse_request(head string) (Request, string) {
	mut req := Request{}
	lines := strings.split(head, '\n')
	if lines.len == 0 || strings.trim_space(lines[0]).len == 0 {
		return req, msg_err_empty_request
	}
	first := strings.trim_space(lines[0])
	sp1 := strings.index_of(first, ' ')
	if sp1 <= 0 {
		return req, fill(msg_err_request_line, 'line', first)
	}
	req.method = strings.to_upper(first[0..sp1])
	rest := first[sp1 + 1..]
	sp2 := strings.index_of(rest, ' ')
	if sp2 <= 0 {
		return req, fill(msg_err_request_line, 'line', first)
	}
	req.url = rest[0..sp2]
	req.proto = rest[sp2 + 1..]
	if req.url.len == 0 {
		return req, fill(msg_err_request_line, 'line', first)
	}
	mut i := 1
	for i < lines.len {
		line := strings.trim_space(lines[i])
		if line.len == 0 {
			break
		}
		colon := strings.index_of(line, ':')
		if colon <= 0 {
			return req, fill(msg_err_header, 'line', line)
		}
		mut h := Header{}
		h.name = strings.trim_space(line[0..colon])
		h.value = strings.trim_space(line[colon + 1..])
		req.headers << h
		i = i + 1
	}
	cl := req.header('content-length')
	if cl != '' {
		n := parse_dec(cl)
		if n < 0 {
			return req, fill(msg_err_content_length, 'value', cl)
		}
		req.body_wanted = n
	}
	return req, ''
}

// 按 Content-Length 读正文：一次 recv 不够就继续读到够数或对端关闭。
pub fn read_body(c net.TcpConn, req Request) string {
	mut b := strings.new_builder(req.body_wanted + 16)
	mut got := 0
	for got < req.body_wanted {
		mut want := req.body_wanted - got
		if want > 8192 {
			want = 8192
		}
		chunk := c.read_upto(want)
		if chunk.len == 0 {
			break
		}
		b.write_string(chunk)
		got = got + chunk.len
	}
	return b.str()
}

// ---- 请求上的便捷取值 ----

pub fn (r Request) ok() bool {
	return r.method.len > 0
}

pub fn (r Request) header(name string) string {
	return header_of(r.headers, name)
}

pub fn (r Request) path() string {
	return path_of(r.url)
}

pub fn (r Request) query() string {
	q := strings.index_of(r.url, '?')
	if q < 0 {
		return ''
	}
	return r.url[q + 1..]
}

pub fn (r Request) query_param(name string) string {
	return param_of(r.query(), name)
}

// `application/x-www-form-urlencoded` 正文取值；其它类型返回空串。
pub fn (r Request) form_param(name string) string {
	if !strings.contains(strings.to_lower(r.header('content-type')), 'x-www-form-urlencoded') {
		return ''
	}
	return param_of(r.body, name)
}

// `Cookie: a=1; b=2` 里取 `a`。
pub fn (r Request) cookie(name string) string {
	raw := r.header('cookie')
	if raw.len == 0 {
		return ''
	}
	for part in strings.split(raw, ';') {
		pair := strings.trim_space(part)
		sep := strings.index_of(pair, '=')
		if sep <= 0 {
			continue
		}
		if pair[0..sep] == name {
			return pair[sep + 1..]
		}
	}
	return ''
}

pub fn path_of(target string) string {
	q := strings.index_of(target, '?')
	mut path := target
	if q >= 0 {
		path = target[0..q]
	}
	if path.len == 0 {
		return '/'
	}
	return path
}

// `a=1&b=2` 里取 `a`。值里的 `%XX` 不做解码。
pub fn param_of(query string, name string) string {
	if query.len == 0 {
		return ''
	}
	for part in strings.split(query, '&') {
		sep := strings.index_of(part, '=')
		if sep <= 0 {
			continue
		}
		if part[0..sep] == name {
			return part[sep + 1..]
		}
	}
	return ''
}

// ---- 响应构造 ----

pub fn error_response(code int, detail string) Response {
	mut r := Response{}
	r.status = code
	r.reason = status_text(code)
	r.body = detail
	r.set_header('Content-Type', 'text/plain; charset=utf-8')
	return r
}

// 同名头替换而不是追加，避免重复 Content-Length。
pub fn (mut r Response) set_header(name string, value string) {
	low := strings.to_lower(name)
	mut i := 0
	for i < r.headers.len {
		if strings.to_lower(r.headers[i].name) == low {
			r.headers[i].value = value
			return
		}
		i = i + 1
	}
	mut h := Header{}
	h.name = name
	h.value = value
	r.headers << h
}

pub fn (mut r Response) set_status(code int) {
	r.status = code
	r.reason = status_text(code)
}

pub fn (mut r Response) send(content_type string, body string) {
	r.set_status(200)
	r.set_header('Content-Type', content_type)
	r.body = body
}

pub fn (mut r Response) text(body string) {
	r.send('text/plain; charset=utf-8', body)
}

pub fn (mut r Response) html(body string) {
	r.send('text/html; charset=utf-8', body)
}

pub fn (mut r Response) json(body string) {
	r.send('application/json; charset=utf-8', body)
}

pub fn (mut r Response) not_found() {
	r.set_status(404)
	r.set_header('Content-Type', 'text/plain; charset=utf-8')
	r.body = 'not found'
}

pub fn (mut r Response) redirect(location string) {
	r.set_status(302)
	r.set_header('Location', location)
	r.body = ''
}

// `Set-Cookie` 允许多条，所以追加。
pub fn (mut r Response) cookie(name string, value string, path string) {
	mut h := Header{}
	h.name = 'Set-Cookie'
	h.value = name + '=' + value + '; Path=' + path + '; HttpOnly'
	r.headers << h
}

// 静态文件：按扩展名给类型，读不到就 404；`..` 段被丢弃，不会逃出 `dir`。
pub fn static_response(dir string, rel string) Response {
	mut r := Response{}
	clean := strip_dotdot(rel)
	full := join_path(dir, clean)
	if !os.exists(full) {
		r.not_found()
		return r
	}
	body := os.read_file(full)
	if body.len == 0 {
		r.not_found()
		return r
	}
	r.send(content_type_of(full), body)
	return r
}

fn join_path(dir string, clean string) string {
	if dir.len == 0 {
		return clean
	}
	last := strings.byte_at(dir, dir.len - 1)
	if last == 47 || last == 92 {
		return dir + clean[1..]
	}
	return dir + clean
}

fn strip_dotdot(rel string) string {
	mut parts := []string{}
	for part in strings.split(rel, '/') {
		if part.len == 0 || part == '.' || part == '..' {
			continue
		}
		parts << part
	}
	return '/' + strings.join(parts, '/')
}

pub fn content_type_of(path string) string {
	lower := strings.to_lower(path)
	if strings.ends_with(lower, '.html') || strings.ends_with(lower, '.htm') {
		return 'text/html; charset=utf-8'
	}
	if strings.ends_with(lower, '.css') {
		return 'text/css; charset=utf-8'
	}
	if strings.ends_with(lower, '.js') {
		return 'application/javascript; charset=utf-8'
	}
	if strings.ends_with(lower, '.json') {
		return 'application/json; charset=utf-8'
	}
	if strings.ends_with(lower, '.svg') {
		return 'image/svg+xml'
	}
	if strings.ends_with(lower, '.png') {
		return 'image/png'
	}
	if strings.ends_with(lower, '.jpg') || strings.ends_with(lower, '.jpeg') {
		return 'image/jpeg'
	}
	if strings.ends_with(lower, '.csv') {
		return 'text/csv; charset=utf-8'
	}
	if strings.ends_with(lower, '.txt') || strings.ends_with(lower, '.md') || strings.ends_with(lower, '.v') {
		return 'text/plain; charset=utf-8'
	}
	return 'application/octet-stream'
}

pub fn status_text(code int) string {
	if code == 100 {
		return 'Continue'
	}
	if code == 200 {
		return 'OK'
	}
	if code == 204 {
		return 'No Content'
	}
	if code == 301 {
		return 'Moved Permanently'
	}
	if code == 302 {
		return 'Found'
	}
	if code == 304 {
		return 'Not Modified'
	}
	if code == 400 {
		return 'Bad Request'
	}
	if code == 401 {
		return 'Unauthorized'
	}
	if code == 403 {
		return 'Forbidden'
	}
	if code == 404 {
		return 'Not Found'
	}
	if code == 405 {
		return 'Method Not Allowed'
	}
	if code == 413 {
		return 'Payload Too Large'
	}
	if code == 422 {
		return 'Unprocessable Entity'
	}
	if code == 429 {
		return 'Too Many Requests'
	}
	if code == 500 {
		return 'Internal Server Error'
	}
	if code == 501 {
		return 'Not Implemented'
	}
	return 'Unknown'
}

// 线上字节：状态行 + 头 + 空行 + 正文。缺 Content-Type 按纯文本补，缺
// Content-Length 按正文长度补；`Connection: close` 与客户端行为保持一致。
pub fn response_text(r Response) string {
	mut b := strings.new_builder(256 + r.body.len)
	mut status := r.status
	if status <= 0 {
		status = 200
	}
	mut reason := r.reason
	if reason.len == 0 {
		reason = status_text(status)
	}
	b.write_string('HTTP/1.1 ' + '${status}' + ' ' + reason + '\r\n')
	b.write_string('Server: ' + server_name + '\r\n')
	mut has_len := false
	mut has_type := false
	for h in r.headers {
		low := strings.to_lower(h.name)
		if low == 'content-length' {
			has_len = true
		}
		if low == 'content-type' {
			has_type = true
		}
		b.write_string(h.name + ': ' + h.value + '\r\n')
	}
	if !has_type {
		b.write_string('Content-Type: text/plain; charset=utf-8\r\n')
	}
	if !has_len {
		b.write_string('Content-Length: ' + '${r.body.len}' + '\r\n')
	}
	b.write_string('Connection: close\r\n\r\n')
	b.write_string(r.body)
	return b.str()
}




