import sync
import task

// 退避计划是纯函数：先把 schedule 钉死，再验证同步重试的尝试次数。

fn always_true() bool {
	return true
}

fn always_false() bool {
	return false
}

fn main() {
	z := task.no_retry()
	println('no_retry attempts=${z.attempts} d1=${z.delay_for(1)}')

	r := task.new_retry(5, 100)
	println('attempts=${r.attempts} delay=${r.delay_ms} cap=${r.max_delay_ms}')
	println('d0=${r.delay_for(0)}')
	println('d1=${r.delay_for(1)}')
	println('d2=${r.delay_for(2)}')
	println('d3=${r.delay_for(3)}')
	println('d9=${r.delay_for(9)}')

	big := task.new_retry(30, 10000)
	println('capped=${big.delay_for(30)}')

	clamped := task.new_retry(0, -5)
	println('clamped attempts=${clamped.attempts} delay=${clamped.delay_ms}')

	// Counter.add 返回旧值，所以旧值 >= 2 是第三次调用：前两次失败、第三次成功。
	hits := sync.new_counter()
	mut flaky task.Job = fn [hits] () bool {
		n := hits.add(1)
		return n >= 2
	}
	o := task.run_with_retry(flaky, task.new_retry(4, 1))
	println('flaky ok=${o.ok} attempts=${o.attempts} calls=${hits.load()}')

	// 一直失败：尝试次数用完就放弃，不会多打一次。
	calls := sync.new_counter()
	mut never task.Job = fn [calls] () bool {
		calls.add(1)
		return false
	}
	o2 := task.run_with_retry(never, task.new_retry(3, 0))
	println('never ok=${o2.ok} attempts=${o2.attempts} calls=${calls.load()}')

	// 单次执行：不重试。
	println('once_true=${task.run_once(always_true)}')
	println('once_false=${task.run_once(always_false)}')
}
