import sync
import task
import thread

// 优雅停止：drain 等排空、close 先排空再 join、settle 给 0 时立即放弃等待
// 但已入队的任务仍会被跑完（队列关闭只是拒收新任务）。

fn main() {
	// 排空后关闭：20 个 1ms 的任务，全部跑完才返回。
	done := sync.new_counter()
	mut slow task.Job = fn [done] () bool {
		thread.sleep(1)
		done.add(1)
		return true
	}
	mut p := task.new_pool(2, 16)
	p.start()
	mut i := 0
	for i < 20 {
		p.submit(slow)
		i++
	}
	println('drain=${p.drain(10000)}')
	println('ran=${done.load()} succ=${p.succeeded()} fail=${p.failed()}')
	println('close=${p.close(10000)}')

	// settle 给 0：立刻返回 false，但 stop 后队列里剩下的任务仍然跑完。
	done2 := sync.new_counter()
	mut late task.Job = fn [done2] () bool {
		thread.sleep(2)
		done2.add(1)
		return true
	}
	mut p2 := task.new_pool(1, 32)
	p2.start()
	mut k := 0
	for k < 10 {
		p2.submit(late)
		k++
	}
	quick := p2.close(0)
	println('quick=${quick} ran=${done2.load()}')
}
