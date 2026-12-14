import net
import os
import thread
import time
import runtime

// Loopback by default; set VLANG_TEST_HOST to a LAN address when the machine
// blocks inbound 127.0.0.1 (then the server binds 0.0.0.0 so it is reachable).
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

fn serve(port int) {
	l := net.listen(test_bind_host(), port)
	if !l.ok() {
		println('listen_fail ' + l.err())
		return
	}
	println('listening')
	c := l.accept()
	if !c.ok() {
		println('accept_fail')
		l.close()
		return
	}
	c.set_timeout(3000)
	line := c.read_line()
	c.write('echo:' + line + '\n')
	c.close()
	l.close()
}

fn main() {
	runtime.use_threadsafe_alloc()
	t := thread.spawn(fn () {
		serve(19091)
	})
	mut c := net.connect(test_host(), 19091)
	mut tries := 0
	for !c.ok() && tries < 100 {
		time.sleep_ms(20)
		c = net.connect(test_host(), 19091)
		tries++
	}
	if !c.ok() {
		println('connect_fail ' + c.err())
		t.join()
		return
	}
	c.set_timeout(3000)
	c.write('hello\n')
	reply := c.read_line()
	println('reply=' + reply)
	c.close()
	t.join()
	println('done')
}

