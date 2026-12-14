import net
import os
import runtime
import sync
import thread
import time

// 100 并发 echo：一个监听线程串行 accept 并给每个连接开一条处理线程，
// 100 个客户端线程各自连接、发一行、校验收到的回显。
// 只打印总数，线程调度顺序不影响期望输出。
// 默认走回环；设 VLANG_TEST_HOST 走局域网地址（本机拦回环时用）。

const clients = 100
const port = 19093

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

fn handle_conn(c net.TcpConn, handled sync.Counter) {
	c.set_timeout(5000)
	line := c.read_line()
	c.write('echo:' + line + '\n')
	c.close()
	handled.add(1)
}

fn serve(handled sync.Counter, ready sync.Counter) {
	l := net.listen(test_bind_host(), port)
	if !l.ok() {
		println('listen_fail ' + l.err())
		return
	}
	ready.add(1)
	mut i := 0
	for i < clients {
		conn := l.accept()
		if conn.ok() {
			thread.spawn(fn [conn, handled] () {
				handle_conn(conn, handled)
			})
		}
		i++
	}
	l.close()
}

fn client(id int, okc sync.Counter, wg sync.WaitGroup) {
	mut c := net.connect(test_host(), port)
	mut tries := 0
	for !c.ok() && tries < 200 {
		time.sleep_ms(5)
		c = net.connect(test_host(), port)
		tries++
	}
	if !c.ok() {
		wg.done()
		return
	}
	c.set_timeout(5000)
	c.write('hello:${id}\n')
	reply := c.read_line()
	if reply == 'echo:hello:${id}' {
		okc.add(1)
	}
	c.close()
	wg.done()
}

fn main() {
	runtime.use_threadsafe_alloc()
	handled := sync.new_counter()
	ready := sync.new_counter()
	okc := sync.new_counter()
	wg := sync.new_waitgroup()
	wg.add(clients)

	server := thread.spawn(fn [handled, ready] () {
		serve(handled, ready)
	})
	mut spin := 0
	for ready.load() == 0 && spin < 500 {
		time.sleep_ms(5)
		spin++
	}

	mut ts := []thread.Thread{}
	mut i := 0
	for i < clients {
		t := thread.spawn(fn [i, okc, wg] () {
			client(i, okc, wg)
		})
		ts << t
		i++
	}

	wg.wait()
	for t in ts {
		t.join()
	}

	spin = 0
	for handled.load() < clients && spin < 1000 {
		time.sleep_ms(10)
		spin++
	}
	server.join()
	println('clients=${clients}')
	println('ok=${okc.load()}')
	println('handled=${handled.load()}')
	handled.free()
	ready.free()
	okc.free()
	wg.free()
}

