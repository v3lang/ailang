import net
import net.http
import os
import runtime
import strings
import sync
import thread
import time

// HTTP 客户端对着本地假服务器跑五种响应：Content-Length、chunked、
// 关连接定界、404 带原因短语、POST 回显请求行；再验四种错误路径。
// 服务器串行 accept，客户端串行发，编号一一对应。
// 默认走回环；设 VLANG_TEST_HOST 走局域网地址（本机拦回环时用）。

const port = 19107

fn test_host() string {
	h := os.getenv('VLANG_TEST_HOST')
	if h == '' {
		return '127.0.0.1'
	}
	return h
}

fn test_bind_host() string {
	if test_host() == '127.0.0.1' {
		return '127.0.0.1'
	}
	return '0.0.0.0'
}

fn dec(text string) int {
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

fn read_request_body(c net.TcpConn, want int) string {
	mut got := 0
	mut out := ''
	for got < want {
		chunk := c.read_upto(want - got)
		if chunk.len == 0 {
			break
		}
		out = out + chunk
		got = got + chunk.len
	}
	return out
}

// 读掉请求头，返回 (请求行, 正文)；正文读走，免得和响应打架。
fn read_request(c net.TcpConn) (string, string) {
	line := c.read_line()
	mut clen := 0
	for {
		h := c.read_line()
		if h.len == 0 {
			break
		}
		low := strings.to_lower(h)
		if strings.index_of(low, 'content-length:') == 0 {
			clen = dec(strings.trim_space(h[15..]))
		}
	}
	if clen > 0 {
		return line, read_request_body(c, clen)
	}
	return line, ''
}

fn reply(c net.TcpConn, plan int) {
	c.set_timeout(5000)
	reqline, reqbody := read_request(c)
	if plan == 0 {
		body := '{"n":1,"ok":true}'
		c.write('HTTP/1.1 200 OK\n')
		c.write('Content-Type: application/json\n')
		c.write('X-Demo: yes\n')
		c.write('Set-Cookie: a=1; Path=/\n')
		c.write('Set-Cookie: b=2; Path=/\n')
		c.write('Content-Length: ${body.len}\n')
		c.write('\n')
		c.write(body)
	} else if plan == 1 {
		c.write('HTTP/1.1 200 OK\n')
		c.write('Transfer-Encoding: chunked\n')
		c.write('\n')
		c.write('6\r\nhello \r\n')
		c.write('8\r\nchunked \r\n')
		c.write('5\r\nworld\r\n')
		c.write('0\r\nX-Trailer: t\n')
		c.write('\n')
	} else if plan == 2 {
		c.write('HTTP/1.1 200 OK\n')
		c.write('Content-Type: text/plain\n')
		c.write('\n')
		c.write('until-close')
	} else if plan == 3 {
		body := 'nope'
		c.write('HTTP/1.1 404 Not Found\n')
		c.write('Content-Length: ${body.len}\n')
		c.write('\n')
		c.write(body)
	} else {
		body := 'reqline=' + reqline + ' reqbody=' + reqbody
		c.write('HTTP/1.1 201 Created\n')
		c.write('Content-Length: ${body.len}\n')
		c.write('\n')
		c.write(body)
	}
	c.close()
}

fn serve(ready sync.Counter) {
	l := net.listen(test_bind_host(), port)
	if !l.ok() {
		println('listen_fail ' + l.err())
		return
	}
	ready.add(1)
	mut i := 0
	for i < 5 {
		conn := l.accept()
		if conn.ok() {
			reply(conn, i)
		}
		i = i + 1
	}
	l.close()
}

fn main() {
	runtime.use_threadsafe_alloc()
	ready := sync.new_counter()
	server := thread.spawn(fn [ready] () {
		serve(ready)
	})
	mut spin := 0
	for ready.load() == 0 && spin < 500 {
		time.sleep_ms(5)
		spin = spin + 1
	}

	// 1) Content-Length + 多个 Set-Cookie
	r1 := http.get('http://${test_host()}:${port}/a?x=1&y=2')
	println('r1 ${r1.status} ${r1.reason} ok=${r1.ok()}')
	println('r1 ctype=${r1.header('content-type')} demo=${r1.header('X-Demo')}')
	println('r1 body=${r1.body} len=${r1.bytes_read}')
	cookies := r1.set_cookies()
	println('r1 cookies=${cookies.len} first=${cookies[0]}')

	// 2) chunked 分块 + trailer
	r2 := http.get('http://${test_host()}:${port}/stream')
	println('r2 ${r2.status} err=[${r2.err}] body=${r2.body} len=${r2.bytes_read}')

	// 3) 既无长度也无 chunked：读到对端关连接
	r3 := http.get('http://${test_host()}:${port}/close')
	println('r3 ${r3.status} body=${r3.body}')

	// 4) 404 不是 ok()，但连接与解析都成功
	r4 := http.get('http://${test_host()}:${port}/missing')
	println('r4 ${r4.status} ${r4.reason} ok=${r4.ok()} reached=${r4.reached()} body=${r4.body}')

	// 5) POST：头 + 正文都发出去了，服务器回显请求行与正文
	r5 := http.post('http://${test_host()}:${port}/submit', 'hello=world')
	println('r5 ${r5.status} body=${r5.body}')

	server.join()

	// 错误路径（都不开套接字，纯解析）
	r6 := http.get('https://example.com/')
	println('r6 status=${r6.status} err=${r6.err}')
	r7 := http.get('ftp://example.com/')
	println('r7 err=${r7.err}')
	r8 := http.get('${test_host()}:${port}/a')
	println('r8 err=${r8.err}')

	ready.free()
}

