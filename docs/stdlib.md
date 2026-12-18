# 标准库（`vlib`）公开 API 与示例

这份文档只讲**公开**面：`import` 哪个模块、能调哪些函数、语义坑在哪、去哪儿看跑得通的例子。
内部实现（代码生成细节、运行时辅助函数）分别在 `docs/tcc-backend.md` 与 `docs/runtime.md`。

## 0. 用法与通用约定

模块都在仓库的 `vlib/` 下，`import os` 这种写法即按模块名解析；跨模块共享的前端子集有一条硬约束——**结构体不能作为函数参数或返回值的公开签名**（见 `docs/status.md`），所以标准库对外的“复合返回值”一律拆成多个标量或数组。

```v
import strings
import os

fn main() {
	println(strings.join(['a', 'b'], '-'))
	println(os.join_path('tmp', 'x.txt'))
}
```

通用约定（全库一致）：

1. **不抛异常**。可能失败的操作把错误塞进第二个返回值：`(T, string)`，第二项为 `''` 表示成功，否则是可以直接打印给人看的一句话。
2. **资源对象自带 `ok()` / `err()` / `close()`**（`TcpListener`、`TcpConn`、`UdpSocket`、`Server`、`Db`）。`ok()` 为假时先打 `err()`，不要猜。
3. **错误文案不写死在调用点**：每个模块的文案都在自己的 `messages.v` 里，用 `fill` / `fill2` 填占位符；要在日志里区分错误种类就比对常量，不要比对整句话。
4. **示例都在仓库里**：下表“用例”列是可执行的金标准文件（`tests/c_only/` 下由 `run_c_only_tests.py` 逐条比对输出），比文档更难说谎。

快速跑一个例子：

```bash
python vlib/compiler/vcc.py examples/basics/hello.v -o bin/hello --cc tcc
```

## 0.5 语言内建（不走 `import`，由编译器生成）

| 内建 | 行为 |
| --- | --- |
| `println(...)` / `print(...)` | 打印，值之间一个空格 |
| `eprintln(s)` | 写 stderr 并换行 |
| `str(v)` / `string(v)` | 转 string（结构体自动走 `.str()`） |
| `int` / `i8`…`u64` / `f32` / `f64` / `bool` / `byte` / `rune` | 数值/布尔转换 |
| `error(msg)` | 造 error 值，配合 `!T` 返回类型用 |
| `len(v)` | 数组/map/string 长度（也有 `.len`） |
| `exit(code)` | 退出进程 |
| `panic(msg)` | **终止进程**：`vlang: panic: <msg>` + `  at <函数名>`，退出码 2 |
| `argc()` / `arg(n)` | 与 `os.args()` 同源；`arg(0)` 是程序本身 |
| `chr(n)` | int → 单字节 string |
| `read_file` / `write_file` / `append_file` | 与 `os.*` 同名函数等价（内置入口） |
| `sdump()` | 空操作（C 后端不生成 schema 表） |

`panic` 的定位信息是**函数名**，不是行号：穿到 C 之后源行号已经不在代码生成器的上下文里，
硬凑行号会得到一个不可信的数字。要看更深一层，设 `VLANG_PANIC_TRACE=1` 会额外打印几条
原始返回地址（未符号化，GCC 编出的产物才有，TCC 会打印一行说明）。用例见
`tests/c_only/panics/panic_exit.v`（它拉子进程触发，主进程比对 stderr）。

`panic` 和 `assert` 是两种语义：`assert` 在条件为假时也退出码 2，但消息是
`assert failed`（可带自定义文本）；`panic` 是“我明确知道这里不该到”。

## 1. 模块总览

| 模块 | 一句话 | 依赖 | 用例 |
| --- | --- | --- | --- |
| `os` | 文件、目录、环境、进程 | 运行时 | `tests/c_only/stdlib/maps_helpers.v`（间接）、`tests/c_only/containers/*` |
| `strings` | 字节与字符串工具、`Builder` | 无 | `tests/c_only/strings/string_methods_chain.v` |
| `arrays` | 整数/字符串数组的常用统计与排序 | 无 | `tests/c_only/arrays/arrays.v` |
| `maps` | `map[string]X` 的有序遍历与合并 | 无 | `tests/c_only/stdlib/maps_helpers.v` |
| `math` | 浮点与整数数学 | libm | `tests/c_only/defaults/defaults.v` |
| `json` | JSON 值树 + 解析/编码 | 无 | `tests/c_only/json/json_basic.v` |
| `flag` | 命令行参数解析 | `strings` | `tests/c_only/stdlib/flag_parse.v` |
| `log` | 分级日志、结构化字段、JSON 行 | `strings`、`time` | `tests/c_only/stdlib/log_format.v`、`log_structured.v` |
| `i18n` | CSV 翻译表、复数、语言协商 | `strings`、`os` | `tests/c_only/stdlib/i18n_messages.v` |
| `crypto` | SHA-256、HMAC、随机十六进制 | 运行时（位运算在 C 侧） | `tests/c_only/stdlib/crypto_hash.v` |
| `net` | TCP、UDP、DNS、HTTP 客户端 | winsock / BSD socket | `tests/c_only/net/*` |
| `net.http` | HTTP/1.1 服务端 | `net` | `tests/c_only/stdlib/http_server.v` |
| `veb` | 路由框架：`:name`/`*rest`、中间件、分组、404/405 | `net.http` | `tests/c_only/stdlib/veb_routes.v` |
| `tmpl` | 模板引擎：`@if`/`@for`/`@include`/`@content`、HTML 转义 | `json` | `tests/c_only/stdlib/tmpl_render.v` |
| `static` | 静态资源：ETag/304、Cache-Control、Content-Type、路径守卫 | `veb`、`os` | `tests/c_only/stdlib/static_files.v` |
| `time` | 墙钟、单调钟、睡眠 | 运行时 | `tests/c_only/net/time_and_dns.v` |
| `thread` | 起线程、join、线程 id | pthread / Win32 | `tests/c_only/threads/thread_spawn.v` |
| `sync` | `Mutex`/`Cond`/`WaitGroup`/`Counter`/`Chan` | pthread / Win32 | `tests/c_only/threads/*` |
| `runtime` | 分配器、作用域 arena、指针读写 | 运行时 | `tests/c_only/runtime/arena_scope.v`、`chan_ring.v` |
| `sqlite` | SQLite3 动态加载、查询、执行、预处理语句 | 系统 `sqlite3` 库 | `tests/c_only/ffi/sqlite_basic.v` |
| `orm` | 显式列映射的模型、CRUD、事务、迁移、连接池 | `sqlite` | `tests/c_only/stdlib/orm_crud.v`、`tests/run_web_example.py` |

HTTP 服务端是独立模块 `net.http`（客户端是 `net.http` 同名文件的另一组符号，`import net.http` 一次就两者都在）。

## 2. `os`

```v
import os
```

| 签名 | 说明 |
| --- | --- |
| `args() []string` | 程序参数，`args()[0]` 是可执行文件本身（不含编译器塞的源路径） |
| `getenv(key string) string` | 环境变量，未设置返回 `''` |
| `exit(code int)` | 立即退出 |
| `executable() string` | 当前可执行文件的绝对路径 |
| `system(cmd string) int` | 交给 shell 跑，返回退出码 |
| `temp_dir() string` | 系统临时目录 |
| `read_file(path string) string` | 读整个文件 |
| `write_file(path string, text string)` | 覆写整个文件 |
| `exists(path string) bool` | 路径存在 |
| `is_dir(path string) bool` / `is_file(path string) bool` | 类型判断 |
| `getwd() string` | 当前目录 |
| `mkdir(path string) bool` / `mkdir_all(path string) bool` | 建目录（后者建父级） |
| `rmdir(path string) bool` / `rm(path string) bool` | 删目录 / 删文件 |
| `rename(old_path string, new_path string) bool` | 改名 |
| `ls(path string) []string` | 目录项名字 |
| `join_path(a string, b string) string` / `dir` / `base` / `ext` | 路径拼接与拆分 |

坑：`read_file` 失败时返回空串而不是错误——先用 `exists` / `is_file` 判，别把“空文件”和“读失败”混成一件事。

## 3. `strings`

```v
import strings
```

| 签名 | 说明 |
| --- | --- |
| `byte_at(s string, i int) int` | 取第 `i` 个字节（0–255）。`s[i]` 是**单字符字符串**，不是数值 |
| `repeat(s string, n int) string` | 重复；注意 40 万次这种量级会直接 OOM |
| `join(items []string, sep string) string` | 拼接。实现把区间对半切开再拼（`O(n log n)` 字节），不是逐个 `+` 累加——运行时不回收内存，逐个累加会把所有中间串留在堆上（114 KB 的 JSON 在 64 位上曾吃掉 3 GB） |
| `contains` / `starts_with` / `ends_with` | 判定 |
| `index_of(s string, needle string) int` | 第一次出现位置，没有返回 `-1` |
| `trim_space(s string) string` | 去两端空白 |
| `to_upper` / `to_lower` | ASCII 大小写 |
| `split(s string, sep string) []string` | 切分 |
| `replace(s string, before string, after string) string` | 全量替换 |
| `from_codepoint(cp int) string` | 码点转 UTF-8 |

`Builder`（大量拼接时用它，避免 O(n²)）：

```v
mut b := strings.new_builder(64)
b.write_string('key=')
b.write_string('value')
b.writeln('')
println(b.str())
```

## 4. `arrays`

```v
import arrays
```

| 签名 | 说明 |
| --- | --- |
| `sum(xs []int) int` | 求和 |
| `min` / `max(xs []int) int` | 极值 |
| `contains(xs []int, needle int) bool` | 成员判定 |
| `index_of(xs []int, needle int) int` | 位置，没有 `-1` |
| `reverse(xs []int) []int` | 反序副本 |
| `sorted_ints(xs []int) []int` | 升序副本 |
| `sorted_strings(xs []string) []string` | 字典序副本 |

排序返回**副本**，不改入参（要就地排序用切片的 `sort` 方法，见 `docs/status.md`）。

## 5. `maps`

`map` 本身遍历顺序不稳定，这个模块的意义就是提供确定顺序。

```v
import maps
```

| 签名 | 说明 |
| --- | --- |
| `keys_sorted_str(m map[string]string) []string` | 键的字典序 |
| `keys_sorted_int(m map[string]int) []string` | 同上（值为 int 的 map） |
| `values_sorted_int(m map[string]int) []int` | 值的升序 |
| `has_key` / `has_key_int` | 键存在 |
| `get_or` / `get_or_int` | 带默认值取 |
| `clone_str` / `clone_int` | 浅拷贝 |
| `merge_str` / `merge_int` | 后者覆盖前者 |
| `equal_str(a, b) bool` | 同键同值 |
| `sum_int(m) int` | 值求和 |
| `pairs_str(m) []string` | `k=v` 形式的字典序列表 |
| `pairs_text(m, sep) string` | 拼成一行 |
| `from_pairs(items []string) map[string]string` | 从 `k=v` 列表还原 |

## 6. `math`

| 签名 | 说明 |
| --- | --- |
| `pi` | 常量 |
| `abs(x f64) f64` / `abs_int(x int) int` | 绝对值 |
| `min(a int, b int) int` / `max` | 整数极值 |
| `sqrt` / `pow` / `floor` / `ceil` | 浮点运算 |

## 7. `json`

值树，不是结构体映射（结构体双向映射要 comptime 字段迭代，本子集没有，见 `docs/status.md` 的 `json2` 缺口）。

```v
import json

fn main() {
	mut root := json.empty_object()
	root.set('name', json.of_string('vlang'))
	root.set('n', json.of_int(3))
	text := json.encode(root)
	println(text)

	value, err := json.parse('{"a":[1,2,3]}')
	if err != '' {
		println('bad json: ' + err)
		return
	}
	n := value.get('a').at(1).as_int()
	println('${n}')
}
```

| 签名 | 说明 |
| --- | --- |
| `kind_null` / `kind_bool` / `kind_number` / `kind_string` / `kind_array` / `kind_object` | 种类常量 |
| `nullv()` / `of_bool` / `of_int` / `of_float` / `of_string` | 构造标量 |
| `array_of(items []Value)` / `empty_array()` / `empty_object()` | 构造复合值 |
| `(mut v Value) push(child Value)` | 数组追加 |
| `(mut v Value) set(key string, child Value)` | 对象写键（保序） |
| `(v Value) kind_name() string` / `is_null() bool` | 自省 |
| `(v Value) as_bool/as_int/as_float/as_string` | 取值，种类不符给零值 |
| `(v Value) len() int` / `at(i int) Value` | 数组访问 |
| `(v Value) get(key string) Value` / `has(key string) bool` / `keys() []string` | 对象访问 |
| `(v Value) str() string` | 渲染为 JSON 文本 |
| `encode(v Value) string` | 编码 |
| `parse(text string) (Value, string)` | 解析；错误带 `pos` 位置 |

坑：`parse` 有嵌套深度上限（`msg_deep`），超限报错而不是爆栈；数字统一走 `i64`/`f64`，`as_int` 对浮点会截断。

## 8. `flag`

```v
import flag

fn main() {
	mut fs := flag.new_flagset('demo')
	fs.string_flag('name', 'world', 'who to greet')
	fs.bool_flag('v', false, 'verbose')
	if !fs.parse_os_args() {
		println(fs.error())
		println(fs.usage_text())
		return
	}
	println('hello, ' + fs.get_string('name'))
	println('args: ${fs.args().len}')
}
```

| 签名 | 说明 |
| --- | --- |
| `new_flagset(name string) FlagSet` | 建一个集合 |
| `(mut f FlagSet) bool_flag/int_flag/string_flag(name, def, usage)` | 注册 |
| `(mut f FlagSet) parse(argv []string) bool` / `parse_os_args() bool` | 解析，`false` 时看 `error()` |
| `(f FlagSet) error() string` / `help_requested() bool` | 诊断 / `-h` |
| `(f FlagSet) args() []string` | 非选项参数 |
| `(f FlagSet) is_set(name string) bool` | 是否显式给了 |
| `(f FlagSet) get_bool/get_int/get_string(name string)` | 取值 |
| `(f FlagSet) usage_text() string` | 帮助文本 |
| `parse_int(text) (int, bool)` / `parse_bool(text) (bool, bool)` | 独立解析器 |

支持 `-name value`、`-name=value`、`--name`；布尔支持 `-v`、`-v=false`。

## 9. `log`

两条输出线，共用同一份字段：文本行（人看）和 JSON 行（机器收）。

```v
import log

fn main() {
	mut l := log.new_logger('api')
	l.set_request_id('req-7')
	l.emit(log.level_info, 'handled', [
		log.field('method', 'GET'),
		log.field('status', '200'),
	])
	l.emit_json(log.level_warn, 'retry', [log.field('reason', 'slow')])
}
```

输出：

```text
[2025-12-06 05:46:40] [INFO] api: handled request_id=req-7 method=GET status=200
{"ts":"2025-12-06T05:46:40Z","level":"WARN","prefix":"api","msg":"retry","request_id":"req-7","fields":{"reason":"slow"}}
```

| 签名 | 说明 |
| --- | --- |
| `level_debug/info/warn/error` | 级别常量 0–3 |
| `new_logger(prefix string) Logger` | 默认 info 级、带时间戳、写 stdout |
| `(mut l Logger) set_level/set_prefix/set_timestamps/set_stderr/set_utc_offset` | 配置 |
| `(mut l Logger) set_request_id(id string)` | 每条结构化行都带 `request_id`，`''` 清空 |
| `(l Logger) enabled(level int) bool` | 是否放行（写方法都会先过它） |
| `(l Logger) line_at(level, msg, ts)` | 文本行，显式时间戳（纯函数，可断言） |
| `(l Logger) line_fields_at(level, msg, fields, ts)` | 文本行 + 字段 |
| `(l Logger) json_fields_at(level, msg, fields, ts)` | JSON 行 + 字段 |
| `(mut l Logger) debug/info/warn/error(msg)` | 直接写（无字段） |
| `(mut l Logger) emit(level, msg, fields)` / `emit_json(...)` | 带字段写出，受级别过滤 |
| `field(key, value) Field` | 字段构造 |
| `quote_text(v) / quote_json(v) / iso_utc(ts)` | 引号策略与时间格式（纯函数） |
| `timestamp_text(ts)` / `timestamp_now()` / `civil_from_days(days)` | 时间工具 |

要点：
- 字段是**有序数组**，不是 map——顺序稳定才可断言、可 diff；JSON 里允许重复键。
- 值满足 `[A-Za-z0-9_-. :/@+,=]` 时不加引号，否则加 `"` 并转义 `\" \\ \n \r \t`；JSON 形态下其余控制字节走 `\u00XX`。
- `set_timestamps(false)` 时 JSON 的 `ts` 是空串，`prefix` 为空时整个成员省略——这是为了让用例输出稳定，方便做金标准。

## 10. `i18n`

CSV 翻译表（第一列 `key`，其余每列一种语言），格式与校验规则见 [i18n.md](i18n.md)。

| 签名 | 说明 |
| --- | --- |
| `load_file(path) (Catalog, string)` / `load_text(text) (Catalog, string)` | 读取/解析 |
| `(c Catalog) ok() bool` / `locale_count()` / `key_count()` / `locales_str()` | 自省 |
| `(c Catalog) has_locale(locale) / has_key(key)` | 判定 |
| `(c Catalog) tr(locale, key) string` | 取翻译，缺失时回落 |
| `(c Catalog) tr_args(locale, key, args []string) string` | 填 `{0}` 之类占位 |
| `(c Catalog) trn(locale, key, n i64) string` | 复数形式 |
| `(c Catalog) at(locale, key) string` | 严格取（不回落） |
| `(c Catalog) missing() []string` / `coverage() []string` / `table() []string` | 缺项、覆盖率、对照表（做“有没有漏翻”的检查用） |
| `negotiate(accept string, supported []string, fallback string) string` | 解析 `Accept-Language` |
| `plural_suffix(locale string, n i64) string` | 复数后缀 |

## 11. `crypto`

| 签名 | 说明 |
| --- | --- |
| `sha256.hexhash(text string) string` | SHA-256 十六进制摘要 |
| `hmac.hex(key string, text string) string` | HMAC-SHA256 |
| `hmac.verify(key string, text string, hexdigest string) bool` | 校验（定长比较） |
| `rand.hex(n int) string` | `n` 个字节的随机十六进制串 |

SHA-256 的压缩函数需要位运算，本子集没有 `& | ^ << >>`，所以内核写在 `vlib/compiler/crt/funcs.c`，V 侧只是调用入口。要在 V 里写 gzip/deflate 得先补位运算（见 `roadmap.md` 的 P4 缺口）。

## 12. `time`

| 签名 | 说明 |
| --- | --- |
| `unix() i64` | 墙钟秒 |
| `now_ms() i64` | 墙钟毫秒 |
| `mono_ms() i64` | 单调毫秒（测耗时用这个） |
| `elapsed_ms(start i64) i64` | 到现在的单调差 |
| `sleep_ms(ms int)` | 睡眠 |

## 13. `net`（TCP / UDP / DNS）

```v
import net

fn main() {
	c := net.connect('192.168.1.128', 8080)
	if !c.ok() {
		println(c.err())
		return
	}
	c.write('GET / HTTP/1.0\r\n\r\n')
	println(c.read_line())
	c.close()
}
```

| 签名 | 说明 |
| --- | --- |
| `init() bool` | 初始化（Windows 走 WSAStartup，可重复调用） |
| `resolve(host string) string` | 名字解析成 IPv4 点分串，失败 `''` |
| `listen(host string, port int) TcpListener` | 监听；`host` 为 `'0.0.0.0'` 表示全网卡 |
| `(l TcpListener) ok/err/accept()/close()` | 接受连接 |
| `connect(host string, port int) TcpConn` | 建连 |
| `(c TcpConn) ok/err/write(text) int/read_line()/read_upto(max)/set_timeout(ms)/close()` | 收发 |
| `error_text(code int) string` | 套接字错误码转文字 |
| `udp_bind(host string, port int) UdpSocket` | 绑定；`port` 为 0 由系统选 |
| `(u UdpSocket) ok/err/local_port()/send_to(text, host, port) int/recv_from(max)/peer()/set_timeout(ms)/close()` | 数据报收发 |

坑（本机实测，与代码无关）：部分 Windows 机器上 `127.0.0.1` 入站会被系统层丢掉，绑 `0.0.0.0` + 局域网地址正常。用例因此读环境变量 `VLANG_TEST_HOST` 切换目标地址。

## 14. `net.http` 客户端

| 签名 | 说明 |
| --- | --- |
| `parse_url(raw string) (Url, string)` | 拆 `http://host[:port][/path]`，`https` 明确报“还没 TLS” |
| `get(url string) Response` / `post(url string, body string) Response` | 便捷方法 |
| `send(req Request) Response` | 完整控制（方法、头、体） |
| `header_of(headers []Header, name string) string` | 头查找（大小写不敏感） |
| `(r Response) ok() bool` / `reached() bool` | 2xx / 连上了（含 3xx、4xx、5xx） |
| `(r Response) header(name string) string` / `set_cookies() []string` | 响应头与 Cookie |

支持 `Content-Length` 与 chunked 解码；不支持 TLS、代理、gzip（见 `roadmap.md`）。

## 15. `net.http` 服务端

```v
import net.http

struct Router {}

pub fn (r Router) handle(req http.Request) http.Response {
	mut res := http.Response{}
	if req.path() == '/health' {
		res.text('ok\n')
		return res
	}
	res.json('{"code":0}')
	return res
}

fn main() {
	s := http.serve('0.0.0.0', 19420)
	if !s.ok() {
		println('listen failed: ' + s.err)
		return
	}
	s.run(Router{})
}
```

| 签名 | 说明 |
| --- | --- |
| `interface Handler` | `handle(req Request) Response`——**返回响应**，不是写 `mut` 出参 |
| `serve(host string, port int) Server` | 只建监听器；handler 是 `run`/`serve_one` 的入参 |
| `(s Server) ok() bool` / `run(handler Handler)` / `serve_one(handler Handler) bool` / `stop()` | `err` 是字段 `s.err`，不是方法 |
| `serve_conn(c net.TcpConn, handler Handler)` | 已经接受的连接直接服务 |
| `parse_request(head string) (Request, string)` / `read_body(c net.TcpConn, req Request) string` | 请求解析（可单测） |
| `(r Request) ok/header(name)/path()/query()/query_param(name)/form_param(name)/cookie(name)` | 请求访问 |
| `path_of(target)` / `param_of(query, name)` | 纯函数版 |
| `url_decode(s string) string` | `%XX` 解码、`+` 当空格；非法转义（`%zz`、尾部半截）原样保留 |
| `(mut r Response) set_header/set_status/send(content_type, body)/text/html/json/not_found/redirect/cookie` | 响应构造 |
| `static_response(dir string, rel string) Response` | 静态文件（自带类型与路径穿越防护） |
| `content_type_of(path string) string` / `status_text(code int) string` | 映射表 |
| `error_response(code int, detail string) Response` / `response_text(r Response) string` | 错误页与序列化 |

handler 必须是**实现了 interface 的类型**：函数值、闭包、方法值三种写法在当前子集都生成不出可调用的 C 函数指针（已实测，见提交 `478f01e`）。

- **`form_param` 返回已解码的值**：浏览器按 `application/x-www-form-urlencoded` 提交，
  `title=Hello+World` 里的 `+` 就是空格，不解码会把 `dump+comment` 原样写进库里
  （vlang-board 实测踩过）。解码按 UTF-8 合成 1–4 字节码点，所以中文与 emoji 都能还原。
- `query_param` / `param_of` 仍返回原值，要解码就自己调 `url_decode`：query 串里 `+`
  是否代表空格取决于谁拼的，这两个函数不做这个假设。
- 非法转义不报错也不吞字节：`a%zz%4` 解成它本身，避免半截 UTF-8 变成乱码。

## 16. `thread` 与 `sync`

```v
import sync
import thread

fn main() {
	mut wg := sync.new_waitgroup()
	mut c := sync.new_counter()
	mut i := 0
	for i < 4 {
		wg.add(1)
		thread.spawn(fn [c, wg] () {
			c.add(1)
			wg.done()
		})
		i = i + 1
	}
	wg.wait()
	println('${c.load()}')
}
```

| 模块 | 签名 |
| --- | --- |
| `thread` | `spawn(f fn ()) Thread`、`(t Thread) join()`、`id() int`、`sleep(ms int)` |
| `sync` | `new_mutex()/lock()/try_lock()/unlock()/free()`；`new_cond()/wait(m Mutex)/signal()/broadcast()/free()`；`new_waitgroup()/add(n)/done()/wait()/free()`；`new_counter()/add(n) i64/load() i64/store(n)/free()`；`new_chan(cap)/send(bits i64) bool/try_send/recv() bool/try_recv/last() i64/len()/closed()/close()/free()` |

要点：
- `Chan` 传的是 `i64` 位模式，不是泛型负载；要传结构体就传指针或索引。
- `Cond.wait` 有虚假唤醒，判条件要放 `for` 里。
- 闭包捕获必须显式写捕获列表 `[c, wg]`（按值捕获，不带 `mut` 关键字）；被捕获的变量在声明处就要 `mut`。

## 17. `runtime`

给 `unsafe` 代码和请求级内存用的底层面。

| 签名 | 说明 |
| --- | --- |
| `alloc(size int) voidptr` / `free(p voidptr)` | 原始分配 |
| `stats() (int, int)` | 分配次数与字节数 |
| `use_arena(block int)` / `drop_arena()` / `arena_bytes() int` | 整块 arena |
| `scope_begin(block int)` / `scope_end() int` / `arena_live() int` / `arena_depth() int` | 作用域栈（请求进来 `begin`，出去 `end` 一次性回收） |
| `load_i64/store_i64/load_u8/store_u8` | 带偏移的指针读写 |
| `copy(dst, src voidptr, n int)` | 内存拷贝 |
| `str_ptr(s string) voidptr` | 取字符串数据指针（只读用途） |
| `use_threadsafe_alloc()` / `threadsafe_alloc_on() bool` | 切到带锁分配器，多线程分配前必须调 |

## 18. `sqlite`

动态加载系统 `sqlite3`，编译期不需要头文件或库。

| 签名 | 说明 |
| --- | --- |
| `open(path string) Db` / `open_lib(lib string, path string) Db` | 打开数据库（后者指定库文件） |
| `probe(lib string) bool` | 只开一个内存库，试探这个库名能不能加载（挑库用，不碰磁盘） |
| `(d Db) ok() bool` / `error() string` / `close()` | 生命周期 |
| `(d Db) exec(sql string) bool` | 执行 DDL/DML |
| `(d Db) query_int(sql string) int` / `query_text(sql string) string` | 取第一行第一列 |
| `(d Db) has_row() bool` | 上一句是否有行 |
| `prepare(sql string) Stmt` | 编译一条语句（值走绑定，天然免注入） |
| `changes(d Db) int` / `last_id(d Db) int` | 上一条 DML 影响行数 / 自增主键 |
| `(s Stmt) ok() bool` / `finalize()` | 语句生命周期（用完必须 `finalize`） |
| `(s Stmt) bind_text(i int, v string)` / `bind_int(i int, v int)` / `bind_null(i int)` | 1 基编号绑定 |
| `(s Stmt) step() int` | 返回 `step_row`(100)/`step_done`(101)；到 `step_done` 后要再用必须 `reset` |
| `(s Stmt) cols() int` / `col_type(i int) int` / `col_int(i int) int` / `col_text(i int) string` / `col_null(i int) bool` | 取列（0 基）；类型常量 `col_int/col_float/col_text/col_blob/col_null` |

没装 sqlite3 的机器上 `open` 失败，用例打印 `SKIP:` 自证跳过而不是报错。

- **`LoadLibraryA("sqlite3.dll")` 只搜 exe 目录与 PATH，不搜仓库**：库文件放在
  `third/sqlite3/`（不入库），所以从例子目录启动时必须给 `-lib`、设 `V_SQLITE_DLL`，
  或者把 `sqlite3.dll` 放到 exe 旁边。示例程序的 `app.open_db` 因此按
  `-lib` → `V_SQLITE_DLL` → `sqlite3.dll` → exe 同目录 → 从 exe 目录向上找到的仓库
  `third/sqlite3/` → cwd 相对路径 的顺序挑，`probe` 用来判断某个候选能不能加载。
- **`error()` 的 `cannot open sqlite database` 有两种来源**：库没加载（-1）和
  库加载了但 `sqlite3_open` 失败（-3）。要区分就先 `probe`，再打开真实路径——
  前者的修法是把库放对位置，后者看 SQLite 自己的 errmsg（目录不存在、权限）。

## 19. `veb` 路由框架

在 `net.http` 上搭的一层路由：`dispatch(req Request) Response` 是**纯函数**，
不碰 socket，所以整条路由链都能脱网单测（`tests/c_only/stdlib/veb_routes.v`）。

```v
import net.http
import veb

fn home(c veb.Ctx) http.Response {
	return c.text('home')
}

fn hello(c veb.Ctx) http.Response {
	return c.text('hello ' + c.param('name'))
}

fn files(c veb.Ctx) http.Response {
	return c.text('files ' + c.param('rest'))
}

fn wrap_a(next fn (veb.Ctx) http.Response) fn (veb.Ctx) http.Response {
	return fn [next] (c veb.Ctx) http.Response {
		mut r := next(c)
		r.set_header('X-A', 'a')
		return r
	}
}

fn main() {
	mut app := veb.new_app()
	app.use(wrap_a)
	app.get('/', home)
	app.get('/hello/:name', hello)
	app.get('/static/*rest', files)
	app.group('/admin')
	app.get('/users', home)
	app.ungroup()
	veb.run(app, '0.0.0.0', 19430)
}
```

| 签名 | 说明 |
| --- | --- |
| `type Handler = fn (Ctx) http.Response` / `type Middleware = fn (Handler) Handler` | 处理函数与中间件；**纯函数**，无 `mut` 形参 |
| `new_app() App` | 空路由表 |
| `(mut app) get/post/put/patch/delete(path, Handler)` | 注册路由 |
| `(mut app) add(method, path, Handler)` / `add_with(method, path, []Middleware, Handler)` | 任意方法 / 路由级中间件 |
| `(mut app) use(Middleware)` | App 级中间件，**后注册的在内层**（`use(a); use(b)` → `a(b(handler))`） |
| `(mut app) group(prefix)` / `ungroup()` | 单层前缀分组（不嵌套）；重复斜杠与尾斜杠会归一 |
| `(mut app) not_found(Handler)` / `method_not_allowed(Handler)` | 换掉默认 404 / 405 |
| `(app) dispatch(req http.Request) http.Response` | 纯函数分发，可直接单测 |
| `(c Ctx) param(name)` / `query_param(name)` / `header(name)` / `cookie(name)` / `body()` | 上下文读取 |
| `(c Ctx) text/html/json/status(code, body)/redirect(location)` | 响应快捷方式 |
| `join_path(prefix, path)` | 路径归一（根为 `/`） |
| `run(app App, host string, port int)` / `serve_one(app App, s http.Server) bool` | 挂到 `net.http` 上 |

匹配语义与坑位：

- 静态段、`:name` 位置参数、`*rest` 通配尾段；`*rest` **必须**是最后一段，否则注册时 `panic`。
- 按注册顺序先到先得，不做优先级排序，也没有正则段/可选段。
- `HEAD` 自动回落 `GET`；命中路径但方法不符返回 405 并带 `Allow`（自动补 `HEAD`/`OPTIONS`），`OPTIONS` 直接 204。
- `Request.query_param` 不做 `%XX` 解码（`a=1+2` 原样返回），需要解码就用 `url_decode`。
- 用户模块里写中间件时，形参要写成**裸函数类型** `fn (veb.Ctx) http.Response`，
  写 `veb.Handler` 会报 `` `veb.Handler` is not callable`（sem 只认本模块的函数类型别名）。
- 函数类型**不能带 `mut`**：`fn (mut Ctx) bool` 这种注解在 codegen 里解析不了。

## 20. `tmpl` 模板引擎

**解析一次、渲染多次**的极小 HTML 模板。数据是一棵 `json.Value`
（`json.parse` 直接喂进来），所以不用反射、不用给每个页面写结构体，模板也能
在编译期之外随包发布（`Set` + `@include`）。

```v
import json
import tmpl

fn main() {
	mut set := tmpl.new_set()
	set.add('row', '<li>@it.t</li>')
	set.add('list', '<ul>@for it in items {@include "row"}</ul>')
	set.add('page', '<html><body>@content</body></html>')

	data, _e := json.parse('{"items":[{"t":"one"},{"t":"two"}]}')
	body, err := tmpl.render_layout(set, 'page', 'list', data)
	if err != '' {
		println(err)
		return
	}
	println(body)
	// <html><body><ul><li>one</li><li>two</li></ul></body></html>
}
```

模板语法（`@` 开头，`@@` 输出一个字面量 `@`）：

| 写法 | 含义 |
| --- | --- |
| `@name` / `@{a.b.0}` | 取路径值，**HTML 转义**后输出（`& < > " '` 五个字符） |
| `@raw name` / `@raw{a.b}` | 取路径值，原样输出（只对可信内容用） |
| `@if 条件 { ... } @else if 条件 { ... } @else { ... }` | 条件分支；`@else if` 可以省掉空格写成 `@else{...}`，`}` 与 `@else` 之间可以有空格或换行 |
| `@for it in items { ... }` | 数组逐项，`items` 可以是根路径或循环变量下的路径 |
| `@include "name"` | 插入注册表里另一个模板，渲染期解析，深度上限 16 层 |
| `@content` | 布局占位，由 `render_layout` 用正文填充 |

条件只支持四种：`path`、`!path`、`path == "字面量"`、`path != "字面量"`
（比较前把左侧转成文本，所以 `@if n == "0"` 对数字 `0` 成立）。
真假遵循 JSON 语义：`false`／`0`／空串／空数组／空对象／`null` 为假。

| 签名 | 说明 |
| --- | --- |
| `parse(name, src) (Template, string)` | 解析模板；第二个返回值非空即错误 |
| `parse_file(name, path)` | 读文件再解析，读不到报 `cannot read` |
| `new_set() Set` / `(mut s Set) add(name, src)` / `add_file(name, path)` | 模板注册表，**同名覆盖** |
| `(s Set) names() []string` / `find(s, name) (Template, bool)` | 列举 / 查找 |
| `render(t, data) (string, string)` | 渲染单个模板 |
| `render_with(t, set, data)` | 带注册表渲染（模板里有 `@include` 时必须用这个） |
| `render_named(set, name, data)` | 按名字渲染 |
| `render_layout(set, layout, name, data)` | 先渲染正文，再填进布局的 `@content` |
| `escape_html(s)` / `value_text(v)` | 转义 / 值转文本（`null` → 空串，数组/对象走 JSON 文本） |

坑位：

- **分支要写 `@else`，不是 `else`**：漏掉 `@` 时 `else` 和它的花括号会被当正文原样输出
  （页面里直接出现 `else {`），所以模板里检查 `@` 比检查逻辑更划算。
- **`}` 与 `@else` 之间可以有空白**（2026-12-18 修）：此前必须写成 `}@else{`，写成
  `} @else {` 或换行后写 `@else` 会报 `` `@else` without `@if` ``。现在两者都行；
  后面不是 `@else` 时，那段空白仍按正文输出（`@if a { V }  tail` 保留两个空格）。
- **缺键不报错**，渲染成空串（`@nope.deeper` → `''`），方便模板先写后填数据。
- 一切入口都是**自由函数**，因为本子集的**方法不支持多返回值**
  （渲染要同时给出结果与错误）。同理，`return f()` 也不能直接转发多返回值，要先解构。
- `@include` 在**渲染期**解析，所以模板可以在运行时从磁盘/数据库装进 `Set`；
  但名字写错不会在 `parse` 阶段发现，要到渲染才报 `no template named`。
- 顶层 `}` 当普通文本，方便模板里内联 CSS/JS；错配的 `}` 只能在块内被发现。
- 没有函数调用、算术、属性过滤、模板继承链（布局只有一层 `@content`）。

## 21. `static` 静态资源

挂在 `veb` 上的静态文件处理器：URL → 磁盘路径，给出 `Content-Type`、强 `ETag`
（文件内容 SHA-256 前 16 个十六进制位）、`Cache-Control`，并支持 `If-None-Match`
条件请求回 `304`。

```v
import static
import veb

fn main() {
	mut site := static.new_site('./public', '/static')
	site.set_cache(3600, true) // max-age=3600, immutable（文件名带指纹时用）
	mut app := veb.new_app()
	app.get('/static/*rest', static.handler(site))
	app.get('/static', static.handler(site)) // 根路径给 index.html
	veb.run(app, '0.0.0.0', 8080)
}
```

| 签名 | 说明 |
| --- | --- |
| `new_site(root, prefix) Site` | `root` 是磁盘目录，`prefix` 是 URL 前缀（都会去掉尾斜杠、前缀补前导斜杠） |
| `(mut s Site) set_cache(max_age, immutable)` | `max_age<=0` → `no-cache`；否则 `public, max-age=N[, immutable]` |
| `(mut s Site) set_index(name)` | 目录首页文件名，默认 `index.html` |
| `handler(site) veb.Handler` | `GET`/`HEAD` 用；挂在 `<prefix>/*rest` 上从 `:rest` 取路径，否则按前缀裁剪 `c.path` |
| `resolve(root, url_path, index) (string, bool)` | URL → 磁盘路径；`..` 一律拒绝 |
| `clean_rel(url_path) (string, bool)` | 归一斜杠、丢空段与 `.`、拒绝 `..` 与含 `:` 的段 |
| `etag_for(path)` | `"` + sha256 前 16 位 + `"`；读不到给空串 |
| `matches_etag(if_none_match, tag)` | 支持 `*`、逗号多值、`W/` 弱标签 |
| `cache_control(max_age, immutable)` / `content_type(path)` | 缓存头 / 按扩展名给类型 |

行为与坑位：

- 命中 `If-None-Match` 时回 `304`，带 `ETag` 与 `Cache-Control`，**不含正文**。
- `..` 不做“规范化后仍在根里”的宽容处理，直接 404；`a\b` 与 `a:b` 也拒绝
  （Windows 上 `a:b` 是另一条数据流）。
- 目录不发列表，只探测首页文件；没有首页就 404。
- 非 `GET`/`HEAD` 回 `405` 并带 `Allow: GET, HEAD`。
- **二进制文件显式失败**：正文是 NUL 结尾的 `char *`，读进来的长度和
  `os.file_size` 不一致就回 500（`static: ... is binary`），不给客户端发半截文件。
  实测：4 字节的 `A\0BC` 读出来 `len=1`。
- 因此**没有 gzip、没有 Range**：deflate 输出必然含 `\x00`，现在发不出去。
  这一项要等运行时能搬二进制（见第 24 节）。

## 22. `ops` 运维面（健康检查、限流、超时、优雅停止）

服务上线要的四件事：探针、限流、读超时、优雅停止。`ops` 只放**能脱网测**的纯函数；
socket 那一半在 `net.http.Server` 上，`veb.serve_app()` 负责把两者接起来。

```v
import net.http
import ops
import thread
import veb

fn main() {
	mut app := veb.new_app()
	app.get('/healthz', ops.health())       // 200 “ok”，no-store
	app.get('/readyz', ops.ready(true))     // 就绪 200；传 false 时 503
	app.get('/deny', fn (c veb.Ctx) http.Response {
		return ops.too_many(2)              // 429 + Retry-After
	})

	mut srv := veb.serve_app(app, '0.0.0.0', 8080, 5000) // 每条连接 5s 读超时
	w := thread.spawn(fn [srv, app] () {
		mut h := veb.AppHandler{}
		h.app = app
		srv.run(h)
	})
	// …收信号后：
	srv.stop()
	w.join()
}
```

| 签名 | 说明 |
| --- | --- |
| `health() veb.Handler` | liveness：固定 200、正文 `ok`、`Cache-Control: no-store` |
| `ready(ok bool) veb.Handler` | readiness：`true` → 200 `ready`；`false` → 503 `not ready` |
| `client_key(req) string` | 限流分桶键：`Request.peer` 去掉端口；空时取 `X-Forwarded-For` 首段；再空给 `-` |
| `allow(tokens, last_ms, now_ms, capacity, refill_ms) (int, i64, bool)` | 令牌桶纯函数：进上次的 `(tokens, last_ms)`，出新的与是否放行 |
| `retry_after_sec(tokens, last_ms, now_ms, refill_ms) int` | 还要等几秒才有一个令牌（向上取整，最小 1） |
| `too_many(sec int) http.Response` | 429，带 `Retry-After` 与 `Cache-Control: no-store` |
| `uptime_text(ms) string` | `90s` → `1m30s`、`3661000` → `1h1m1s` |
| `now_ms() i64` | `time.now_ms()` 的别名 |

`net.http.Server` 上新增：`set_timeout(ms)`、`timeout_ms`/`stopped` 两个字段，
`stop()` 改成可写方法；`Request.peer`（服务端填 `ip:port`，客户端与纯解析为空串）。
`veb.serve_app(app, host, port, timeout_ms)` 绑定并设超时后把 `Server` 交回来。

行为与坑位：

- **限流状态不由 `ops` 保存**：本子集的闭包按值捕获、模块内没有可变全局，
  所以 `allow` 是纯函数，计数由调用方存（`map[string][2]i64` 或自己的结构体）。
- **优雅停止靠串行 accept**：`stop()` 关监听 socket，`run` 的 accept 失败即退出，
  当前这条请求会跑完；下一条连接不再被接受。
- **`run` 的 accept 失败必须 `break`**：监听关掉后 accept 永远失败，原来的
  `continue` 会退化成满 CPU 空转（已修）。
- **超时只在 socket 层**：慢客户端读超时后连接被关闭；本子集没有抢占式取消，
   handler 执行到一半无法中断，不要假装有请求级 deadline。
- `Request.peer` 走 `getpeername`（C 侧 `v_net_tcp_peer`），拿不到给空串；
  纯解析出来的 `Request` 永远是空串。

## 23. `orm`（SQLite 之上：模型、CRUD、事务、迁移、连接池）

本子集**没有反射**，所以没有 `@[table]` 那套「结构体自动映射」。映射是**显式声明**：
先描述表，再拿 `Model` 去生成 SQL、读写 `Row`。所有值都走 `?` 绑定，SQL 注入在结构上
不可能（用例里专门插了一条 `x'); DROP TABLE contacts; --` 验证）。

```v
import orm
import sqlite

mut m := orm.new_model('contacts')
m.add_pk()                       // id INTEGER PRIMARY KEY AUTOINCREMENT
m.add_text_required('name')
m.add_text('phone')
m.add_text_default('note', "'-'")

db := sqlite.open('contacts.db') // 或 sqlite.open_lib(lib, path)
created, cerr := orm.create_table(db, m)
mut row := orm.new_row()
row.set_text('name', "O'Brien")  // set_int / set_null
id, ierr := orm.insert(db, m, row)
```

| 签名 | 说明 |
| --- | --- |
| `new_model(table string) Model`；`(mut m) add_pk()` / `add_int(name)` / `add_text(name)` / `add_text_required(name)` / `add_text_unique(name)` / `add_text_default(name, default_sql)` | 声明表结构（列顺序即 `CREATE TABLE` 顺序；`add_text_default` 要写 SQL 字面量，如 `"'-'"`） |
| `(m) pk_name() string` / `column_names() []string` / `data_columns() []string` / `has(name string) bool` | 元数据查询 |
| `(m) create_sql() string` / `select_sql() string` | 生成 SQL（`all`/`search` 内部再拼 `WHERE`/`ORDER BY`/`LIMIT`） |
| `create_table(db sqlite.Db, m Model) (bool, string)` | `CREATE TABLE IF NOT EXISTS` |
| `insert(db, m, row Row) (int, string)` | 返回 `last_insert_rowid`；**只写 `Row` 里给了的列**，空行走 `DEFAULT VALUES` |
| `update(db, m, row Row, id int) (bool, string)` | 只更新给了的列；空行返回 `msg_update_empty` 并失败 |
| `delete(db, m, id int) (bool, string)` | 按主键删 |
| `count(db, m) (int, string)` / `exists(db, m, id int) (bool, string)` | 计数 / 存在性 |
| `find(db, m, id int) (Row, bool, string)` | 按主键取一行 |
| `all(db, m, order string, limit int, offset int) ([]Row, string)` | 取多行；`order` 走白名单，非法即回退主键升序 |
| `find_eq_text(db, m, col string, value string) ([]Row, string)` | 等值查询（值走绑定） |
| `search(db, m, cols []string, term string, limit int) ([]Row, string)` | `LIKE` 搜索；`%`/`_`/`\` 先转义，配 `ESCAPE '\'`；`cols` 为空返回 `msg_no_search_columns` |
| `search_page(...term, limit, offset) ([]Row, string)` / `count_search(...term) (int, string)` | 分页搜索 + 命中总数 |
| `like_pattern(term string) string` | 手工拼 `LIKE` 模式时复用同一套转义 |
| `begin(db) bool` / `commit(db) bool` / `rollback(db) bool` | 手动事务 |
| `new_row() Row`；`(mut r) set_text(name, v)` / `set_int(name, v)`；`(r) text(name)` / `int(name)` / `null(name)` / `has(name)` / `names() []string` / `id() int` | 一行的列值（有序，`id()` 取主键） |
| `Row` 的格是 `Cell{kind, text, num}`，`kind` 归一化为 `cell_text`/`cell_int`/`cell_null` | 单格三态 |

迁移与连接池（`orm/pool.v`）：

```v
mut mg := orm.new_migration(1, 'create contacts')
mg.add(orm.create_sql(m))
mut later := orm.new_migration(2, 'add index')
later.add('CREATE INDEX IF NOT EXISTS idx_contacts_name ON contacts(name)')
applied, merr := orm.migrate(db, [mg, later])  // 只跑没跑过的版本；每条一个事务

mut p := orm.open_pool('app.db', 4)        // 或 open_pool_lib(lib, path, size)
if p.ok() {
	i := p.use()                           // 就是 acquire()：没空位返回 -1
	if i >= 0 {
		n, _ := orm.count(p.at(i), m)
		p.release(i)
	}
}
p.close_all()                              // 幂等，并可重复调用
```

- **迁移版本存在 `schema_migrations` 表**（`version/name/applied_at`），
  `schema_version` 给最大版本、`applied_versions` 给全部；单条失败即回滚并停，
  不会留下半套 schema，错误经 `msg_migrate_failed` 带版本与原因。
- **连接池是「固定大小 + 非阻塞取用」**：`acquire` 没有空位就给 `-1`，不等待；
  `release(i)` 重复归还是无害空操作；`use()` 只是 `acquire()` 的别名（本子集没有
  泛型闭包参数，所以不提供「借-用-还」一次性封装），归还由调用方负责。
- **`sync.Mutex` 零值不能直接用**：`Pool{}` 里内嵌的 `Mutex` 必须显式
  `sync.new_mutex()`，否则第一次 `lock()` 就是空指针崩溃（0xC0000005）。
  这是本子集最容易踩的一条，`open_pool_lib` 已处理好；自己包 Mutex 时要照做。
- **`Pool.close_all` 之后再 `acquire` 没有意义**：句柄已释放，`at(i)` 返回空 `Db`。

## 24. `auth`（会话、口令哈希、CSRF、CORS、安全头）

认证相关的安全原语。**不 import `veb`**（否则 `veb`↔`auth` 成环），只依赖
`net.http` / `sqlite` / `crypto.*`；中间件与守卫写在应用侧（示例见
`examples/web/contacts/app/auth.v`）。

本子集没有 `mut` 形参，所以「给响应补头」的函数都是**进一个 `Response`、出一个
`Response`**；会话存储用 SQLite 表而不是进程内 map（闭包按值捕获 + 数组 push 会与
原件分家，而 `sqlite.Db` 是句柄，拷贝共享同一连接）。

```v
import auth
import sqlite

// 口令
h := auth.hash_password('correct horse')          // sha256$12000$<salt>$<hash>
assert auth.verify_password('correct horse', h)
assert !auth.verify_password('Correct horse', h)  // 大小写敏感
assert auth.password_ok('12345678')               // 至少 8 字符

// 会话（表在同一个 Db 里）
d := sqlite.open('app.db')
s := auth.new_sessions(d, 8 * 3600 * 1000)        // TTL 毫秒
s.init()                                          // 建表 + 过期索引，幂等
id := s.create('ada')
sess := s.find(id)                                // 过期即删，返回 id == ''
s.destroy(id)                                     // 退出登录
n := s.sweep()                                    // 清过期行，返回条数
```

| 签名 | 说明 |
| --- | --- |
| `hash_password(plain string) string` / `hash_password_iter(plain, iterations)` | 生成 `sha256$<iter>$<salt_hex>$<hash_hex>`；默认 12k 轮、16 字节盐 |
| `verify_password(plain string, stored string) bool` | 按存库参数重算再比；格式不认识一律 false；恒定工作量比较 |
| `password_ok(plain string) bool` | 长度下限检查（`min_password_len = 8`） |
| `new_sessions(db sqlite.Db, ttl_ms i64) Sessions`；`(s) init() bool` | 会话门面；建表 `auth_sessions(id,user,csrf,created_ms,expires_ms)` |
| `(s) create(user string) string` | 新建会话，返回 48 字符 id（ID 24 字节随机），失败空串 |
| `(s) find(id string) Session` | 取会话；过期立即删并返回零值（`id == ''` 即无） |
| `(s) destroy(id string) bool` / `(s) sweep() int` / `(s) count() int` | 删一条 / 清过期 / 计数 |
| `from_request(s Sessions, req http.Request, cookie_name string) (Session, bool)` | 读 cookie → 查表 → 判过期一步到位（自由函数可多返回） |
| `safe_equal(a, b string) bool` | 恒定工作量比较（令牌、摘要） |
| `new_csrf() string` / `csrf_ok(expected, got string) bool` / `csrf_of(req) string` | 生成 / 比对 / 从 `X-CSRF-Token` 头或 `_csrf` 表单字段取值 |
| `csrf_input(token string) string` | 生成隐藏输入框 |
| `session_cookie(name, id string, max_age_sec int, secure bool) string` | `HttpOnly; SameSite=Lax; Path=/`（+ `Max-Age` / `Secure`），非法名回落默认名 |
| `clear_cookie(name string) string` / `with_cookie(r http.Response, value string) http.Response` | 作废 cookie / 追加一条 `Set-Cookie`（不能走 `set_header`，同名会被替换） |
| `new_cors(origins string) CorsPolicy`；`cors_allows(p, origin) bool`；`apply_cors(r, p, origin) http.Response`；`preflight(p, origin) http.Response` | 白名单（逗号分隔或 `*`）+ 预检 204；`*` 与 `credentials` 同时用时回显具体 Origin |
| `security_headers(r http.Response, https bool) http.Response` | `nosniff` / `X-Frame-Options: DENY` / `Referrer-Policy` / `Permissions-Policy` / CSP；`https` 才加 HSTS |
| `no_store(r http.Response) http.Response` | `Cache-Control: no-store` |
| `client_ip(req http.Request) string` | 优先 `peer` 去端口，其次 `X-Forwarded-For` 第一段（与 `ops.client_key` 同口径） |

- **`Set-Cookie` 必须追加**：`Response.set_header` 同名替换，一次下发多条 cookie
  （会话 + CSRF + 主题）只能用 `auth.with_cookie`。
- **会话表名固定**，不接受外部传入表名（那会成注入点）；`init()` 建表语句与索引都在
  模块内，重复调用无害。
- **口令哈希不是严格 PBKDF2**：位运算缺口让 block 索引拼装只能落 C 侧，这里用
  「salt 前缀 + 迭代摘要链」，强度同阶、换语言要照抄规则；格式串带 `sha256$` 前缀，
  将来按前缀分流即可升级。
- **`crypto.rand` 的随机性依赖系统源**：Windows 走 `bcrypt.dll` 的 `BCryptGenRandom`，
  POSIX 读 `/dev/urandom`；两者都不可用时退回「时钟 + 计数器」，只够区分值、不能当密钥。

## 25. `task`（工作池、退避重试、优雅停止）

把活干到请求线程之外。只依赖 `sync` / `thread` / `runtime`，**不 import `veb` 或
`sqlite`**；任务要写库就把 `sqlite.Db` 捕获进闭包（C 句柄，多个线程指同一连接）。

队列是 `sync.Chan`，跑的是**函数值的位模式**：任务在运行时是 tag 20 的 Value，
payload 是堆上的 `VFn` 指针（闭包捕获环境 `v_clo_env` 也在堆上），所以同一份 VFn
被多个 worker 只读共享是安全的；还原并调用那一层在 C 侧（`v_fn_bits_call0`），V
侧永远只搬 `i64`。

```v
import sync
import task

mut pool := task.new_pool_with_retry(2, 64, task.new_retry(3, 200))  // 2 worker、队列 64、最多 3 次
if pool.problem != '' {
	println(pool.problem)          // 非法尺寸被钳到 1，原文案留在这里
}
pool.start()

mut job task.Job = fn [] () bool {
	// 干一件事；返回 false 表示这次尝试失败
	return true
}
pool.submit(job)                    // 队列满则阻塞；try_submit 不阻塞
pool.drain(5000)                    // 等队列排空且在跑的也结束；超时返回 false
println('${pool.succeeded()} / ${pool.failed()} / ${pool.pending()}')
pool.close(5000)                    // 排空 → 关队列 → join → 释放句柄
```

| 签名 | 说明 |
| --- | --- |
| `type Job = fn () bool` | 一个工作单元；`false` = 这次尝试失败，交给重试策略 |
| `no_retry() RetryPolicy` / `new_retry(attempts, delay_ms) RetryPolicy` | 只跑一次 / 指数退避（首次 `delay_ms`，翻倍，封顶 60s，`attempts` 至少 1） |
| `(r) delay_for(attempt int) int` | 第 `attempt` 次失败后等多久；纯函数，不 sleep |
| `run_once(job) bool` / `run_with_retry(job, r) Outcome` | 在**当前线程**同步跑（`Outcome{ok, attempts}`），适合启动迁移、CLI |
| `new_pool(workers, queue) Pool` / `new_pool_with_retry(workers, queue, r) Pool` | 构造；`< 1` 钳到 1，诊断放在 `problem` |
| `(mut p) start()` | 起 `workers` 个线程，顺带切到加锁分配器；再调一次会再加一批 worker |
| `(p) submit(job) bool` / `(p) try_submit(job) bool` | 入队；`false` 表示池已停（`submit` 满时阻塞，`try_submit` 满时也返回 false） |
| `(p) pending() int` / `started_count()` / `succeeded()` / `failed()` / `completed()` / `outstanding() int` | 队列长度 / 已开始 / 成功 / 用完尝试 / 出结果 / 未完成（队列 + 在跑） |
| `(p) drain(timeout_ms int) bool` | 等到 `outstanding() == 0`；超时 false（池继续干活，只是这次等待放弃） |
| `(mut p) stop()` / `(mut p) wait()` | 关队列（拒收新任务，已入队照收）/ join 所有 worker |
| `(mut p) close(settle_ms int) bool` | 优雅停止四步；返回 false 表示 `settle_ms` 内没排空（任务仍会跑完才返回） |
| `(p) stopped() bool` | 队列是否已关 |

- **`close` 之后 `Pool` 不可再用**：它释放了队列与计数器句柄，`succeeded()` 之类的读数会
  碰到已释放的句柄。要留统计就在 `close` 之前读。
- **`stop` 不等于丢任务**：队列关闭只拒收新任务，缓冲区里的值仍然可被接收，worker
  会一直取到空才退出 —— 这就是「优雅停止」的实现方式。
- **任务之间不要共享非句柄状态**：`sync.Counter` / `sync.Chan` / `sqlite.Db` 拷来拷去是
  同一个句柄，可以共享；数组字段 `push` 会让副本与原件分家，别在 worker 里改捕获的
  数组。要累计结果就写库或写日志。
- **重试发生在 worker 里，会占住该 worker**：退避期间这个线程不接别的任务。退避时间
  长的任务宁可单独用一个池。
- **队列只能搬 64 位**：`Job` 本身是位模式（函数指针），所以能过 `Chan`；字符串、数组、
  `map` 不能过 `Chan`，要带参数就捕获进闭包。

## 26. `config`（分层配置、`.env`、密钥、分环境）

配置是**启动时装配好的只读快照**。四层，优先级从高到低：`set`（命令行落点）/
环境变量 `<PREFIX>_<KEY>` / `.env` 文件 / `with_default`。查找时逐层实时判定，
不预先合并成大表，所以 `origin` 能准确说出「这个值是谁给的」。

```v
import config

base := config.new_settings('contacts', 'dev', 'CONTACTS')   // 前缀默认取 app 的大写
step := base.with_default('port', '8080')
step2 := step.with_default('log_level', 'info')
s, err := config.load_profile(step2, 'config')   // config/contacts.env + config/contacts.dev.env
if err != '' {
	println(err)
}
println(s.str('port'))       // 8080
println(s.origin('port'))    // default / file / env / override / missing
println(s.summary())         // 敏感键只显示长度
```

| 签名 | 说明 |
| --- | --- |
| `new_settings(app, env, prefix) Settings` | 用真实 `os.getenv`；`prefix` 空则取 `app` 大写；`env` 空按 `dev` |
| `new_settings_with(app, env, prefix, getenv fn (string) string) Settings` | 注入环境变量读取器（用例靠它模拟 env） |
| `(s) with_default(key, value)` / `with_defaults(pairs)` | 写最低层；返回新快照 |
| `(s) set(key, value)` | 写最高层（CLI 覆盖） |
| `(s) str(key)` / `int_of(key, fallback)` / `bool_of(key, fallback)` | 取值；整数/布尔解析失败给 fallback |
| `(s) has(key)` / `origin(key)` | 是否存在 / 来源层名 |
| `(s) keys()` | defaults + entries + overrides 去重保序；**枚举不到只在 env 里的键** |
| `(s) missing(keys)` / `require(keys)` / `validate(secret_keys)` | 缺项列表 / 缺口错误文案 / 环境名 + prod 密钥校验 |
| `(s) recent_file()` / `(s) summary()` | 最后加载的文件 / 多行可打印摘要（脱敏） |
| `load_file(s, path)` / `load_file_if_exists(s, path)` | 叠一个 `.env`；前者文件不存在算错 |
| `load_profile(s, dir)` | `<dir>/<app>.env` 打底 + `<dir>/<app>.<env>.env` 覆盖 |
| `profile_base(dir, app)` / `profile_env(dir, app, env)` | 两个路径的拼接规则（目录带不带分隔符都行） |
| `parse_env_text(text)` / `parse_env_line(raw, lineno)` | 解析整份 / 单行，返回键值、是否键值行、带行号的错误 |
| `parse_int(text)` / `parse_bool(text)` / `key_valid(key)` | 标量解析与键名校验 |
| `gen_secret(nbytes) string` | hex 随机串（长度 2n，n 钳在 16..4096） |
| `load_or_create_secret(path, nbytes) (string, string)` | 有则读、无则生成落盘；幂等 |
| `secret_ok(v) bool` / `is_secret_key(key) bool` / `redact(s, key)` | 长度下限（32）/ 敏感键猜测 / 脱敏取值 |

- **不要用 `mut out := s` 复制快照**：本子集的结构体是堆对象 Value，`mut out := s`
  只复制引用，随后 `out.entries = ...` 生成 `((S*)v_out.u.p)->f_entries = ...`，改的
  就是**原件**（实测三份快照的 `len` 全变成 2）。模块内部统一用结构体字面量重建
  （`rebuild`）；业务代码只用 `with_default` / `set`，它们返回新对象。
- **函数类型字段必须放 `pub:` 段**：写进 `pub mut:` 段时 C 生成会把它当数据指针，
  编译报 `error: function pointer expected`。
- **本地变量别叫 `eq` / `lt` / `len` / `str`**：生成名 `v_eq` 会遮蔽运行时 helper，
  同样报 `function pointer expected`（`parse.v` 里踩过，改名 `at`）。
- `.env` 语法：`KEY=value`、可选 `export ` 前缀、两侧同种引号整体剥离、未加引号时
  ` #` 之后算注释。不支持多行值、`\n` 转义与 `${VAR}` 展开。错误带行号，`load_file`
  只报第一条。
- **`load_profile` 宁可起不来**：目录不存在、底稿 `<app>.env` 缺失都算错误，不静默
  退回默认值（配置目录写错却跑在错误端口上，比起不来更危险）。
- 环境变量读成空串视为「没设置」，故意留空要显式 `set`。
- **密钥不进 `.env`**：`load_or_create_secret` 幂等（同一路径反复调用值不变），目录
  不自动创建；文件权限不在本模块管（Windows 上也没 chmod）。
- `gen_secret` 依赖 `crypto.rand` 的系统源；两条都拿不到时它退回时钟混合，那种值只
  能区分实例，不能当签名密钥。

用例 `tests/c_only/stdlib/config_{layers,parse,profile,secret}.v`，示例 `examples/config`。

## 27. 已知缺口（别在这儿找）

| 缺口 | 影响 | 备注 |
| --- | --- | --- |
| 位运算 `& \| ^ ~ << >>` | 密码学、压缩、哈希只能落在 C 侧 | 语言级缺口，`roadmap.md` P4 单列 |
| TLS | 没有 HTTPS 客户端/服务端 | 需要绑 mbedTLS/OpenSSL |
| `json2` 结构体映射 | 只能用手搭 `Value` 树 | 缺 comptime 字段迭代 |
| gzip / deflate | 静态资源发不出压缩体 | 位运算缺口之外，正文还是 NUL 结尾的 `char *`：deflate 输出含 `\x00` 会被 `strlen` 截断 |
| 二进制正文（图片、字体、wasm） | 只能 500 报错，不能直接下发 | `static` 里用 `len != file_size` 判断并显式失败 |
| 结构体作为公开参数/返回值 | 对外签名尽量只用标量、数组、`voidptr`；`veb.Ctx`/`static.Site` 这类只读结构体已可用 | 历史 AOT 路径仍有限制，以 `status.md` 为准 |
| 运行时不回收内存（无 GC） | 大量拼接/长跑进程的内存只涨不落；64 位上自举编译 `selfhost/codegen.v` 需要约 3.7 GB 峰值 | 32 位 TCC 产物能挤进 2 GB 地址空间；GC 在 `roadmap.md` 里排 P5 |

以上缺口的现状与验证边界以 [status.md](status.md) 为准；路线与优先级见仓库根的 `roadmap.md`。
