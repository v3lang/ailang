import runtime
import sync
import thread

// 库级通道：4 个生产者共发 1000 个值，单消费者求和并校验。
// 容量 1 的通道顺便验证“满了阻塞、空了阻塞”两个方向。

const total = 1000

fn producer(ch sync.Chan, id int, wg sync.WaitGroup) {
	mut i := 0
	for i < total / 4 {
		ch.send(i64(id * 1000 + i))
		i++
	}
	wg.done()
}

fn main() {
	runtime.use_threadsafe_alloc()
	ch := sync.new_chan(1)
	wg := sync.new_waitgroup()
	wg.add(4)

	mut ts := []thread.Thread{}
	mut id := 0
	for id < 4 {
		t := thread.spawn(fn [ch, id, wg] () {
			producer(ch, id, wg)
		})
		ts << t
		id++
	}

	mut sum := i64(0)
	mut got := 0
	for got < total {
		if ch.recv() {
			sum = sum + ch.last()
			got++
		}
	}
	wg.wait()
	for t in ts {
		t.join()
	}
	println(got)
	println(sum)
	ch.close()
	println('closed=${ch.closed()}')
	println('drained=${ch.len() == 0}')
	println('send_after_close=${ch.send(7)}')
	println('recv_after_close=${ch.recv()}')

	full := sync.new_chan(2)
	println('try1=${full.try_send(1)}')
	println('try2=${full.try_send(2)}')
	println('try3=${full.try_send(3)}')
	println('len=${full.len()}')
	println('first=${full.try_recv()}')
	println('first_val=${full.last()}')
	full.free()
	ch.free()
}
