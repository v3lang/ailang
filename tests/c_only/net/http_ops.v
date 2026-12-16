// 服务端运维面（P5 第四项）在真 socket 上的两件事：读超时与优雅停止。
// 超时：连上不发数据，服务端按 `set_timeout` 关连接，且**不影响后续请求**。
// 停止：`stop()` 关监听 socket，`run` 退出（旧实现会退化成满 CPU 空转），之后连不上。
// 另外验 `Request.peer` 确实由 `getpeername` 填上了对端地址。
// 默认走回环；设 VLANG_TEST_HOST 走局域网地址（本机拦回环时用）。
import net
import net.http
import ops
import os
import runtime
import strings
import time
import thread
import veb

const port = 19111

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

fn peer_route(c veb.Ctx) http.Response {
	mut r := http.Response{}
	r.status = 200
	r.set_header('Content-Type', 'text/plain; charset=utf-8')
	r.body = c.req.peer
	return r
}

fn deny_route(c veb.Ctx) http.Response {
	return ops.too_many(2)
}

fn main() {
	runtime.use_threadsafe_alloc()

	mut app := veb.new_app()
	app.get('/healthz', ops.health())
	app.get('/readyz', ops.ready(true))
	app.get('/busy', ops.ready(false))
	app.get('/deny', deny_route)
	app.get('/peer', peer_route)

	mut srv := http.serve(test_bind_host(), port)
	println('bind_ok=${srv.ok()}')
	srv.set_timeout(300)
	println('timeout=${srv.timeout_ms}')

	worker := thread.spawn(fn [srv, app] () {
		mut a := veb.AppHandler{}
		a.app = app
		srv.run(a)
	})

	base := 'http://${test_host()}:${port}'

	// 1) 健康 / 就绪 / 限流 都过一遍真 socket
	h1 := http.get('${base}/healthz')
	println('healthz ${h1.status} body=${h1.body} cc=${h1.header('cache-control')}')
	h2 := http.get('${base}/readyz')
	println('readyz ${h2.status} body=${h2.body}')
	h3 := http.get('${base}/busy')
	println('busy ${h3.status} body=${h3.body}')
	h4 := http.get('${base}/deny')
	println('deny ${h4.status} retry=${h4.header('retry-after')} body=${h4.body}')

	// 2) 对端地址：服务端填的 peer 应该是客户端 ip:port
	p := http.get('${base}/peer')
	println('peer_has_colon=${strings.contains(p.body, ':')} peer_from_client=${strings.starts_with(p.body, test_host())}')

	// 3) 慢客户端：连上不说话，超时后服务端关连接，读到空
	c := net.connect(test_host(), port)
	println('slow_connected=${c.ok()}')
	t0 := time.mono_ms()
	silent := c.read_upto(64)
	waited := time.elapsed_ms(t0)
	println('slow_len=${silent.len} slow_closed_after_timeout=${waited >= 200}')
	c.close()

	// 4) 超时只干掉那一个连接，服务端继续服务
	h5 := http.get('${base}/healthz')
	println('after_timeout ${h5.status} body=${h5.body}')

	// 5) 优雅停止：关监听、run 退出、端口不再可连
	srv.stop()
	println('stopped=${srv.stopped}')
	worker.join()
	late := net.connect(test_host(), port)
	println('after_stop_connect_ok=${late.ok()} err=[${late.err()}]')
	late.close()
}
