# bgjob —— 后台任务示例

演示 `vlib/task`（P5 第七项）的三件事：**工作池**、**指数退避重试**、**优雅停止**。

## 构建与运行

在仓库根执行：

```powershell
python vlib/compiler/vcc.py examples/bgjob/main.v -o examples/bgjob/bgjob.exe
examples\bgjob\bgjob.exe -workers 3 -jobs 20
```

Linux 上用 `third/tcc/tcc` 或 `vlib/compiler/vtcc.py` 同样可以，示例不含平台相关代码。

参数：`-workers` 线程数、`-queue` 队列容量、`-jobs` 任务数、`-attempts` 每个任务最多尝试次数、`-delay` 首次退避毫秒（之后翻倍，封顶 60s）。

## 预期输出

```
[INFO] bgjob: started 3 worker(s), queue 32, attempts 3
[INFO] bgjob: queued 20 job(s)
[INFO] bgjob: finished ok=17 failed=3 left=0
[INFO] bgjob: pool closed cleanly
[INFO] bgjob: queue closed, waiting for in-flight work
[INFO] bgjob: graceful shutdown finished 8 job(s)
```

20 个任务里 `id % 7 == 0` 的三个永远失败（计入 `failed`），其余第一次失败、第二次成功（`ok=17`）。

## 要点

- 任务是 `task.Job = fn () bool`：返回 `false` 表示这次尝试失败，由重试策略决定下一步。
- 任务之间的状态各自独立：示例里每个任务带一个私有 `sync.Counter`，模拟外部接口抖动。共享状态必须用句柄（`sync.Counter`、`sync.Chan`、`sqlite.Db`），不能用数组字段直接 `push`。
- `submit` 在队列满时阻塞；`try_submit` 不阻塞。`stop` 只拒收新任务，已入队的照常跑完。
- `close(settle_ms)` 先等最多 `settle_ms` 排空，再关队列、join 线程、释放句柄；返回 `false` 表示没等够（任务照样会被跑完才返回）。关闭之后 `Pool` 不可再用。

## 接进 web 应用

`veb` 应用在 `srv.run` 之前 `start`，在它返回之后 `close`：

```v
mut pool := task.new_pool_with_retry(2, 64, task.new_retry(3, 200))
pool.start()
defer {
	pool.close(5000)
}
// 请求处理里：pool.try_submit(send_receipt) —— 队列满就丢弃/落盘，别阻塞请求线程
srv.run(handler)
```

周期性维护（清理过期会话之类）不适合塞进一次性任务，因为它会长期占住一个 worker。做法是让任务自己带停止标志：

```v
stopping := sync.new_counter()
mut loop task.Job = fn [sessions, stopping] () bool {
	mut waited := 0
	for stopping.load() == 0 {
		thread.sleep(500)
		waited = waited + 500
		if waited >= 60000 {
			sessions.sweep()
			waited = 0
		}
	}
	return true
}
```

退出时先 `stopping.store(1)`，再 `pool.close(...)`：任务在 500ms 内看到标志并返回，join 不会久等。
