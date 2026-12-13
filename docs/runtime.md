# 运行时、内存与外部库（P3-2 / P3-3 / P3-5 / P3-6）

本文记录 P3 第二批到第五批在运行时里新增的能力：时间、socket、作用域 arena、动态加载与 SQLite、
安全基线。线程与同步见 `docs/threads.md`，通道也在那篇里。

## 时间

`vlib/time`：`now_ms`（墙钟毫秒）、`unix`（秒）、`mono_ms`（单调毫秒）、`elapsed_ms(start)`、
`sleep_ms(n)`。

Windows 没有可用的 `GetTickCount`（TCC 的 `kernel32.def` 里没有），单调时钟走
`QueryPerformanceCounter` + `QueryPerformanceFrequency`，频率实测 10,000,000；`Sleep(200)`
量到 208 ms，符合系统定时器粒度。POSIX 走 `clock_gettime` + `nanosleep`。

## 网络

`vlib/net`：`listen`/`connect`/`accept`/`write`/`read_line`/`read_upto`/`set_timeout`/`close`
（UDP 的 `udp_bind`/`send_to`/`recv_from`/`peer` 见本节末尾），
失败以 `h <= 0` 的句柄表示，`ok()` 判可用，`error_text()` 把负码翻成 `crt/messages.h` 里的文案。

Windows 侧的三条硬事实（都实测过）：

1. TCC 0.9.27 自带的 `include/` 只有 `sec_api`/`sys`/`tcc`/`winapi`，**没有 winsock 头文件**，
   `__stdcall` 也没有定义——声明要手写，调用约定用 `__attribute__((stdcall))`；
2. `ws2_32` 的导入库不在 TCC 里，需要
   `tcc -impdef C:\Windows\System32\ws2_32.dll -o third\tcc\lib\ws2_32.def` 生成（198 条导出）；
   该文件是本地生成的、**不入库**，换机器要重跑一次；
3. `gethostbyname` 也要求先 `WSAStartup`，所以 `resolve` 自己会先初始化套接字层，不能假定调用方已经 init。

链接侧：`vcc.py` 在 Windows 上追加 `-lws2_32`（没用套接字的程序不会产生导入项，体积基线不动），
POSIX 仍是 `-lm -lpthread`。

### UDP（P4）

`vlib/net` 的 `udp_bind(host, port)` 返回 `UdpSocket`：`local_port`（port 传 0 时向 OS 要的端口从这里读回）、
`send_to(text, host, port)`、`recv_from(max)`、`peer()`、`set_timeout(ms)`、`close()`。

两个设计点：

- 句柄不是裸套接字，而是 `VUdp`（套接字 + 上一次收包的发送方）。FFI 只能回传一个标量或一个字符串，
  `recv_from` 想同时给出正文与来源，只能把来源放在句柄记录里；所以一个 `UdpSocket` 只能有一个读者，
  多线程共用会让 `peer()` 来回跳。
- `recv_from` 先收进 64 KB 暂存再截断到 `max`。直接用小缓冲调 `recvfrom` 的话，Windows 会丢弃整个
  数据报并报错、POSIX 只截断，两端语义分叉；先收后截让两边都返回“前缀”，尾部由调用方决定丢弃。

## 作用域 arena（请求级）

```v
runtime.scope_begin(4096)
xs := []int{}
// ... 这一段的分配都走 bump 块
runtime.scope_end()   // 整块回收，返回释放的字节数
```

语义：

- 进作用域时如果当前不在 arena，就自己切过去（`owned` 标记）；结束时只有 `owned` 的那层切回来，
  程序显式 `use_arena()` 开的 arena 不受影响；
- 作用域可嵌套、必须 LIFO：`scope_end` 回退块链表到进入时的快照、重置 `used`；
  释放字节数按“回退前 live − 回退后 live”算（第一版用快照 live 差值，嵌套时恒为 0，已修）；
- 作用域结构体本身用 `malloc/free`，不能用 `v_zalloc`——在 arena 里 `free` 是空操作，会泄漏；
- 作用域结束后，里面建的容器全部悬空，这是它“整块回收”的代价，不是缺陷。

用例：`tests/c_only/runtime/arena_scope.v`（50 轮 + 嵌套）、`soak_short.v`（20,000 轮，收尾 live=0）。

## 动态加载与 SQLite

运行时可以按名字加载动态库：Windows 走 `LoadLibraryA`/`GetProcAddress`/`FreeLibrary`，POSIX 走
`dlopen`/`dlsym`/`dlclose`。这样可选依赖就真的可选：不调用这些函数的程序一个导入项都没有
（裁剪器把不可达的函数整段删掉），调用它们也只拿到一个可以探测的句柄，不会在加载期报缺 DLL。

`vlib/sqlite` 是第一个用户：`open_lib(lib, path)`/`exec`/`query_int`/`query_text`/`has_row`/
`error`/`close`。能力边界是有意的——只读第一行第一列，没有参数绑定与多行游标。

**坑（值得记住）**：CPython 自带的 `sqlite3.dll` 是用 `SQLITE_OMIT_AUTOINIT` 编的，直接
`sqlite3_open` 会解引用未初始化的全局并崩溃（`0xC0000005`）。包装器在 open 之前先取
`sqlite3_initialize` 调一次；符号缺失时跳过（老库自己会初始化）。

用例：`tests/c_only/ffi/sqlite_basic.v`。库缺失时它打印 `SKIP:` 并由 `run_c_only_tests.py` 记跳过，
不会把“这台机器没装 SQLite”算成回归失败；`V_SQLITE_DLL` 可以指定任意一份动态库。

## 安全基线

`tests/safety/` + `tests/run_safety_tests.py`（`make test-safety`）把“拒绝”和“沉默”分开记录：

| 用例 | 行为 |
|------|------|
| `array_index.v` | 退出码 2，`vlang: array index out of bounds` |
| `string_index.v` | 同上（字符串下标走同一套检查） |
| `slice_bounds.v` | 退出码 2，`vlang: slice bounds out of range` |
| `div_zero.v` | 退出码 2，`vlang: division by zero` |
| `map_missing.v` | 缺键读零值，不报错（V 语义） |
| `int_wrap.v` | 整数是 64 位，溢出按补码回绕（`max+1` → 最小值，`max*2` → -2） |

也就是：边界和除零在运行期 abort，缺键与溢出是“定义好的沉默”。这些检查在生成的 C 里，
`run_safety_tests.py` 让它们不会被后续 codegen 改动悄悄丢掉。
