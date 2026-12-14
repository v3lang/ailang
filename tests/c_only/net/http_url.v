import net.http

// 不开套接字的那一半：URL 切分、头名大小写、多个 Set-Cookie、ok/reached。
// 需要真连接的路径在 http_client.v。

fn main() {
	u1, e1 := http.parse_url('http://example.com:8080/a/b?x=1&y=2')
	println('u1 ${u1.scheme} ${u1.host} ${u1.port} ${u1.path} ${u1.query} err=[${e1}]')

	u2, e2 := http.parse_url('http://example.com')
	println('u2 ${u2.host} ${u2.port} ${u2.path} err=[${e2}]')

	u3, e3 := http.parse_url('HTTP://Host:80/p')
	println('u3 ${u3.scheme} ${u3.host} ${u3.port} ${u3.path} err=[${e3}]')

	u4, e4 := http.parse_url('https://example.com/')
	println('u4 scheme=[${u4.scheme}] err=${e4}')

	u5, e5 := http.parse_url('example.com/x')
	println('u5 host=[${u5.host}] err=${e5}')

	u6, e6 := http.parse_url('http://h:abc/')
	println('u6 host=[${u6.host}] err=${e6}')

	u7, e7 := http.parse_url('gopher://h/')
	println('u7 scheme=[${u7.scheme}] err=${e7}')

	mut r := http.Response{}
	r.status = 200
	r.headers << http.Header{
		name: 'Content-Type'
		value: 'text/plain'
	}
	r.headers << http.Header{
		name: 'set-cookie'
		value: 'a=1'
	}
	r.headers << http.Header{
		name: 'Set-Cookie'
		value: 'b=2'
	}
	println('r ok=${r.ok()} reached=${r.reached()} ctype=${r.header('content-TYPE')} missing=[${r.header('x-none')}]')
	cookies := r.set_cookies()
	println('cookies=${cookies.len} ${cookies[0]} ${cookies[1]}')

	r.status = 500
	println('r500 ok=${r.ok()} reached=${r.reached()}')

	r.err = 'boom'
	println('rerr ok=${r.ok()} reached=${r.reached()}')
}
