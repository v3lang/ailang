// 后台任务示例（P5 第七项配套）：工作池 + 指数退避重试 + 优雅停止。
//
// 关掉的路径：任务里不共享可变状态，产物写日志；每个任务自带一个私有计数器
// 模拟「外部 API 抖动」（第一次失败、第二次成功），每 7 个里有一个永久失败。
//
// 构建（在仓库根执行）：
//   python vlib/compiler/vcc.py examples/bgjob/main.v -o examples/bgjob/bgjob.exe
// 运行：
//   examples\bgjob\bgjob.exe -workers 3 -jobs 20
module main

import flag
import log
import sync
import task
import thread

// simulate 返回一个任务：第一次调用失败、之后成功；id 能被 7 整除的永远失败。
fn simulate(id int, seen sync.Counter) task.Job {
	return fn [id, seen] () bool {
		n := seen.add(1)
		if id % 7 == 0 {
			return false
		}
		return n >= 1
	}
}

fn main() {
	mut fs := flag.new_flagset('bgjob')
	fs.int_flag('workers', 3, 'worker 线程数')
	fs.int_flag('queue', 32, '队列容量')
	fs.int_flag('jobs', 20, '任务数')
	fs.int_flag('attempts', 3, '每个任务最多尝试次数')
	fs.int_flag('delay', 20, '首次退避毫秒（之后翻倍）')
	if !fs.parse_os_args() {
		println(fs.error())
		println(fs.usage_text())
		return
	}
	workers := fs.get_int('workers')
	queue := fs.get_int('queue')
	jobs := fs.get_int('jobs')
	attempts := fs.get_int('attempts')
	delay := fs.get_int('delay')

	mut lg := log.new_logger('bgjob')
	lg.set_timestamps(false)

	policy := task.new_retry(attempts, delay)
	mut pool := task.new_pool_with_retry(workers, queue, policy)
	if pool.problem != '' {
		lg.warn(pool.problem)
	}
	pool.start()
	lg.info('started ${pool.workers} worker(s), queue ${pool.queue}, attempts ${policy.attempts}')

	mut i := 0
	for i < jobs {
		seen := sync.new_counter()
		if !pool.submit(simulate(i, seen)) {
			lg.warn('queue closed at job ${i}')
		}
		i++
	}
	lg.info('queued ${jobs} job(s)')

	if !pool.drain(30000) {
		lg.warn('backlog still running after 30s')
	}
	lg.info('finished ok=${pool.succeeded()} failed=${pool.failed()} left=${pool.outstanding()}')
	if !pool.close(5000) {
		lg.warn('shutdown dropped queued work')
	} else {
		lg.info('pool closed cleanly')
	}

	// 优雅停止：先关队列，再等已入队的任务跑完。队列关闭只拒收新任务。
	finished := sync.new_counter()
	mut tail task.Job = fn [finished] () bool {
		thread.sleep(20)
		finished.add(1)
		return true
	}
	mut drainer := task.new_pool(2, 16)
	drainer.start()
	mut k := 0
	for k < 8 {
		drainer.submit(tail)
		k++
	}
	drainer.stop()
	lg.info('queue closed, waiting for in-flight work')
	if drainer.close(10000) {
		lg.info('graceful shutdown finished ${finished.load()} job(s)')
	} else {
		lg.warn('graceful shutdown timed out, finished ${finished.load()} job(s)')
	}
}
