# 线程与同步（P3-1）

本批次给运行时补上线程与同步底座，并交付 `vlib/thread`、`vlib/sync` 两个标准库模块。
没有引入任何新语法：函数值与闭包已经能表达"要跑什么"，`spawn foo()`、`chan`、`select`
留到后面单独做（它们必须改语法与代码生成，属于另一档工作量）。

## 用法

```v
import runtime
import sync
import thread

fn main() {
	runtime.use_threadsafe_alloc()   // 起线程前先切换到加锁分配器
	c := sync.new_counter()
	wg := sync.new_waitgroup()

	mut i := 0
	for i < 4 {
		wg.add(1)
		t := thread.spawn(fn [c, wg] () {
			mut k := 0
			for k < 5000 {
				c.add(1)
				k = k + 1
			}
			wg.done()
		})
		t.join()
		i = i + 1
	}
	wg.wait()
	println(c.load())   // 20000
}
```

要点：

- 同步类型都只包一个 `voidptr` 句柄（`pub h voidptr`），所以**结构体按值拷贝就是共享同一份状态**；
  闭包按值捕获 `Mutex`/`WaitGroup`/`Counter` 时复制的是句柄，不是锁本身。
- `thread.spawn` 收一个 `fn ()`，参数通过闭包捕获传入。返回 `Thread`，`join()` 等线程结束并释放句柄。
- 起线程前调用 `runtime.use_threadsafe_alloc()`。默认的系统分配器不保证可重入；
  切换后 `v_alloc`/`v_free` 等全部走一把锁。arena 分配器刻意不动（它本来就是单线程快速路径）。
- 所有句柄用完调 `free()`；进程退出时未释放不出错，只是不留痕迹地漏掉。

## API

| 模块 | 类型 / 函数 | 说明 |
|------|-------------|------|
| `sync` | `Mutex`、`new_mutex()`、`lock`/`try_lock`/`unlock`/`free` | 互斥量；`try_lock` 立即返回 `bool` |
| `sync` | `Cond`、`new_cond()`、`wait(m)`/`signal`/`broadcast`/`free` | 条件变量，永远和 `Mutex` 配对；`wait` 可能虚假唤醒 |
| `sync` | `WaitGroup`、`new_waitgroup()`、`add(n)`/`done`/`wait`/`free` | 计数归零前 `wait` 阻塞 |
| `sync` | `Counter`、`new_counter()`、`add(n)`（返回旧值）/`load`/`store`/`free` | 64 位计数器，线性一致但**不是无锁** |
| `thread` | `Thread`、`spawn(fn ())`、`join`、`id()`、`sleep(ms)` | 一线程一函数值 |
| `runtime` | `use_threadsafe_alloc()`、`threadsafe_alloc_on()` | 切换/查询加锁分配器 |

## 平台实现与限制

Windows 侧只用 TCC 也能导入的 kernel32 原语。实际测过的情况（不是推测）：

| API | TCC 0.9.27 结果 |
|-----|-----------------|
| `CreateThread`/`WaitForSingleObject`/`CloseHandle`/`Sleep`/`GetCurrentThreadId` | 可用 |
| `InitializeCriticalSection`/`Enter`/`TryEnter`/`Leave`/`Delete` | 可用 |
| `CreateEventW`/`SetEvent`/`ResetEvent` | 可用 |
| `InitializeConditionVariable`/`WakeConditionVariable`/`WakeAllConditionVariable` | **链接期缺符号** |
| `AcquireSRWLockExclusive`/`TryAcquire`/`Release` | **链接期缺符号** |
| `InterlockedExchange`/`InterlockedExchangeAdd`/`InterlockedCompareExchange` | 链接通过，**加载即 `0xC0000139 STATUS_ENTRYPOINT_NOT_FOUND`** |
| `__sync_*` / `__atomic_*` 内建 | **TCC 不支持** |

于是：

- **互斥量** → `CRITICAL_SECTION`（128 字节对齐块，够后续换实现）。
- **条件变量** → 自动复位事件对象 + 等待者计数；`broadcast` 按等待者数量逐个 `SetEvent`。
  代价是**可能虚假唤醒**（先前 `signal` 留下的信号会被后来的 `wait` 立刻消费），
  所以调用方必须在循环里重查谓词——这也是 pthread 的条件变量契约，`WaitGroup` 内部就是这么写的。
- **计数器** → 一把 `Mutex` 加一个 `long long`。线性一致，但不是无锁；
  Windows 上没有可用的 `Interlocked*`，TCC-POSIX 上也没有 `__sync_*`，锁是唯一正确选择。
- **线程安全分配器** → 一把 `CRITICAL_SECTION`（POSIX 用 `pthread_mutex_t`）保护 `malloc`/`realloc`/`free`。
  锁块在首次调用时分配，避免每个产物都带上 128 字节静态存储。
- **POSIX** 全部走 pthread，链接补 `-lpthread`（`vcc.py`、`vlib/compiler/vtcc.py` 的构建命令、
  `selfhost/vdriver` 的 `build_cmd`、`tests/run_module_tests.py` 都已加上）。
  glibc 2.34 起 pthread 合进 libc，老工具链仍需显式链接。

## 与产物体积的关系

运行时裁剪（`vlib/compiler/rt_trim.py` 与自举侧 `selfhost/vtrim`）按函数定义切块，
**非函数文本一律保留，且其中的标识符都当根**。这条规则带来两个必须遵守的写法：

- 不要为同一批函数写前置声明（`static void *f(...);` 落在非函数块里，会把函数体拖进每个产物）；
- 跨 `#if` 分支拆开写的函数签名会让切块器认不出定义（整段被保留），所以平台差异放进宏
  （如 `V_THREAD_RET`），函数定义本身保持单行。

加计程器时踩过两次：`v_ts_allocator` 这张文件级 vtable 让 `hello` 从 22,016 涨到 24,064 字节；
`v_thread_tramp` 的 `#if/#else` 双签名让 `v_fn_call` 被连带保留，再涨 512 字节。
改法分别是"vtable 挪进函数内的 `static`"和"签名收成一行宏"，改完 `hello` 回到 22,016、
`fib` 25,088，体积门禁重新变绿。

## 通道（`sync.Chan`）

库级通道，`vlib/sync` 的 `Chan` 包一个 C 侧句柄（`crt/funcs.c` 的 channels 段）：有界环形缓冲 +
一把互斥量 + 一个条件变量。

```v
ch := sync.new_chan(1)
thread.spawn(fn [ch] () { ch.send(42) })
if ch.recv() {
    println(ch.last())
}
```

- 容量必须 ≥ 1，没有无缓冲会合模式；
- 载荷是 64 位比特：整数、布尔、指针可以直接过；字符串和容器不过通道（FFI 只搬标量）；
- 关闭之后发送返回 false，缓冲区里的值仍可读完，读空之后 `recv` 一直返回 false；
- `try_send`/`try_recv` 不阻塞，用来做背压探测。

**语义坑**：发送方等“有空位”、接收方等“有值”，两边等在同一个条件变量上。Windows 的条件变量是
自动复位事件，普通 `signal` 只放行一个等待者，可能被“另一边”的等待者抢走，导致本该被唤醒的线程
永久睡眠——4 个生产者 + 容量 1 的用例能在几秒内复现。所以通道的每次唤醒都用 `broadcast`
（按等待者数逐个 `SetEvent`），等待者按谓词重查。这是 `docs` 里记下的第二次“事件对象不是
condvar”的教训。

**跨平台坑（2026-12-14 修）**：`VCond` 的 Windows 版本typedef 原本落在 `#if defined(_WIN32)`
外面，POSIX 版本才在 `#else` 里面。Windows 上 `#else` 整段被跳掉，照旧能编；Linux 上两份
`typedef struct VCond` 同时可见，gcc 直接报 `redefinition of 'struct VCond'`——自举
`selfhost/codegen.v` 在 Linux 上根本编不出来。现在两个 typedef 各自待在自己的条件分支里。
教训：**给运行时加平台分支时，typedef 也必须一起进分支**，别只把函数挪进去；
Windows 单侧回归发现不了这类问题，必须让 Linux 至少把 `funcs.c` 编一遍。

**互斥量递归性：Windows 递归、POSIX 非递归（2026-12-14 记）**。运行时按平台直调原生原语：
Windows 是 `CRITICAL_SECTION`（`Enter/Leave/TryEnter`），POSIX 是 `pthread_mutex` 默认属性。
前者递归——同线程重复 `lock` 会成功、按次数 `unlock`；后者非递归，同线程二次 `lock` 就是死锁。
`sync_basics` 原来恰好踩在差异上（`try_lock` 成功后没解锁直接 `lock()`），Windows 一直"过"，
Linux 上整例挂死。现在用例补了解锁，**语言层面约定的语义是"互斥量不可重入"**：
不要依赖 Windows 的递归行为写代码，将来的 GC/调度器要重入也只能走自建锁。

**同一份 golden、两种换行（2026-12-14 记）**。Windows 的 stdout 文本模式把 `\n` 翻成 `\r\n`，
用例若打印含 `\r\n` 的原始报文（HTTP 响应），golden 里就会混入**真实 CR**；工作树一侧统一成
LF 后，Linux 对比永远差一个 `\r`。规矩：**用例打印多行结构化文本时，把 `\r\n` 转义成可见的
`\r\n` 两个字面字符**，golden 就与平台无关；`tests/run_c_only_tests.py` 比较前也只做
`\r\n → \n` 归一化，不会替你把 CR 抹掉。

## 测试

`tests/c_only/threads/` 三个用例（优化开/关各跑一遍，计入 `make test-c-only`）：

| 用例 | 覆盖 |
|------|------|
| `sync_basics.v` | 计数器读写与返回值、互斥量 `try_lock`、WaitGroup 归零 |
| `thread_spawn.v` | 4 线程 × 5,000 次共享计数（必须等于 20,000）+ `join` |
| `cond_var.v` | 生产者/消费者一次完整唤醒，验证条件变量与谓词重查 |

通道相关：`tests/c_only/runtime/chan_ring.v`（4 生产者 × 250 值 + 容量 1 的阻塞/关闭语义）与
`tests/c_only/net/tcp_echo100.v`（100 客户端并发往返）。

这些用例刻意只打印结果、不打印线程 id 与完成顺序，保证输出逐字节可比对。
稳定性另做过 20 次连跑（`thread_spawn` 与 `cond_var` 各 20 次，0 次失败）。

2026-12-14 的 v0.5.0 全量回归里，`chan_ring` 的 `--no-opt`（TCC 32 位）在别的套件同时跑时
卡死过一次（CPU 0.02 s、纯阻塞），进程被手动终止；单独重跑同一二进制 20 次全过。套件因此
加了单例超时（`VLANG_CASE_TIMEOUT`，默认 120 s）：卡死现在报 `FAIL(timeout)` 而不是让整轮
回归永远不结束。低概率、只在负载下出现的通道死锁仍待定位。

## 还没做

- `spawn`/`chan`/`select` 语法糖（库级 `sync.Chan` 已有，见上）；
- 线程安全 arena、GC v1、线程根扫描（当前栈上引用不会被任何 GC 看到）；
- 线程局部存储（`thread_local`）、线程池；
- 通道传输字符串/容器（要代码生成配合复制与生命周期管理）。