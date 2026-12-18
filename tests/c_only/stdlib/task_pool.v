import sync
import task

// 工作池：容量钳制、并行跑完、失败重试、停止后拒收。

fn always_true() bool {
	return true
}

fn always_false() bool {
	return false
}

fn main() {
	// 非法尺寸被钳到 1，并留下诊断。
	mut tiny := task.new_pool(0, 0)
	println('problem=${tiny.problem}')
	println('workers=${tiny.workers} queue=${tiny.queue}')
	println('tiny close=${tiny.close(0)}')

	// 10 个任务、2 个 worker。
	ct := sync.new_counter()
	mut job task.Job = fn [ct] () bool {
		ct.add(1)
		return true
	}
	mut p := task.new_pool(2, 8)
	p.start()
	mut i := 0
	for i < 10 {
		p.submit(job)
		i++
	}
	println('drain=${p.drain(10000)}')
	println('started=${p.started_count()} succ=${p.succeeded()} fail=${p.failed()}')
	println('pending=${p.pending()} ctr=${ct.load()}')
	println('close=${p.close(1000)}')

	// 池内重试：每个任务第一次失败、第二次成功。
	mut p2 := task.new_pool_with_retry(2, 4, task.new_retry(3, 0))
	p2.start()
	mut k := 0
	for k < 4 {
		seen := sync.new_counter()
		mut once_fail task.Job = fn [seen] () bool {
			n := seen.add(1)
			return n >= 1
		}
		p2.submit(once_fail)
		k++
	}
	println('retry drain=${p2.drain(10000)} succ=${p2.succeeded()} fail=${p2.failed()}')
	println('retry close=${p2.close(1000)}')

	// 一直失败：算进 failed，不算 succeeded。
	mut p3 := task.new_pool_with_retry(1, 4, task.new_retry(2, 0))
	p3.start()
	bad task.Job = always_false
	p3.submit(bad)
	p3.submit(bad)
	println('bad drain=${p3.drain(10000)} succ=${p3.succeeded()} fail=${p3.failed()}')

	// 停止后提交被拒；此时队列已空，所以 close 仍报排空成功。
	println('stopped_before=${p3.stopped()}')
	p3.stop()
	println('stopped_after=${p3.stopped()}')
	println('submit_after_stop=${p3.submit(bad)}')
	println('try_after_stop=${p3.try_submit(bad)}')
	println('close_after_stop=${p3.close(0)}')

	// 满队列：容量 1、没有 worker 消费。
	mut p4 := task.new_pool(1, 1)
	println('try1=${p4.try_submit(bad)}')
	println('try2=${p4.try_submit(bad)}')
	println('full_pending=${p4.pending()}')
	println('full close=${p4.close(0)}')

	// 单个任务：成功计数一次，关闭报排空成功。
	ct2 := sync.new_counter()
	mut ok_job task.Job = fn [ct2] () bool {
		ct2.add(1)
		return true
	}
	mut p5 := task.new_pool(1, 2)
	p5.start()
	p5.submit(ok_job)
	println('single drain=${p5.drain(10000)} succ=${p5.succeeded()}')
	println('single close=${p5.close(1000)}')
}
