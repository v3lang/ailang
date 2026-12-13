import net
import runtime
import sync
import thread
import time

// 100 并发 echo：一个监听线程串行 accept 并给每个连接开一条处理线程，
// 100 个客户端线程各自连接、发一行、校验收到的回显。
// 只打印总数，线程调度顺序不影响期望输出。

const clients = 100
const port = 19093

fn handle_conn(c net.TcpConn, handled sync.Counter) {
	c.set_timeout(5000)
	line := c.read_line()
	c.write('echo:' + line + '\n')
	c.close()
	handled.add(1)
}

fn serve(handled sync.Counter, ready sync.Counter) {
	l := net.listen('127.0.0.1', port)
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
	mut c := net.connect('127.0.0.1', port)
	mut tries := 0
	for !c.ok() && tries < 200 {
		time.sleep_ms(5)
		c = net.connect('127.0.0.1', port)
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
