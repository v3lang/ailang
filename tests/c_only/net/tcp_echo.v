import net
import thread
import time
import runtime

fn serve(port int) {
	l := net.listen('127.0.0.1', port)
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
	mut c := net.connect('127.0.0.1', 19091)
	mut tries := 0
	for !c.ok() && tries < 100 {
		time.sleep_ms(20)
		c = net.connect('127.0.0.1', 19091)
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
