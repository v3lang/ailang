# 语言能力矩阵与 C-only 阶段

状态：v0.6.0（2026-12-20）。C/TCC 是默认后端，也是新语法的参考实现。
解释器、Legacy 汇编 AOT、`vgen` 在本阶段冻结；它们只保证共享子集，不跟随
`c-only` 语法。方法值、诊断 span、未使用告警、接口、字段修饰/嵌入、版本命令、C FFI、
最小标准库、共享 `front.py`、`?T` 分支收窄、sum type、泛型函数、泛型结构体、
函数值/闭包、`$if T is` 编译期分派、多返回值、默认/可变参数、文件系统与
`strings.Builder`/排序、分配器抽象与最小 `unsafe` 已落地；词法器/语法分析器/C
代码生成器三件自举武器的逐字节差分全部对齐，且 F4/F5 把自举推到“自编译产物跑通
语料 + 三阶段不动点”；`bin/vlang` 已是可用编译器本身（一步出可执行文件，产物与
`vcc.py` 路径字节数相同）；产物体积有 CI 门禁，编译缓存默认开启。P3 的第一批
（线程与同步：`vlib/thread`、`vlib/sync`、加锁分配器）已落地，没有引入新语法，
取舍见 `docs/threads.md`。

P5（生产可用）在 0.6.0 收口：`vlib` 增到 20 个模块（`veb` 路由、`tmpl`、`static`、
`ops`、`sqlite`、`orm`、`auth`、`task`、`config`），board/contacts 两个 E2E 示例，
`v new`/`v run`/`v build`，目录打包与 Docker 部署；运行时把**请求级 arena 接到 HTTP 请求
边界**，并把结构体的堆实例从裸 `calloc` 改为 `v_zalloc`（此前每个 `json.Value` 144 字节
绕开 arena），再补一层**连接级作用域**（之前每个新连接在系统堆上留约 100 字节，Linux
1,800 s 才暴露 +27%）。soak 现在：Linux 1,800 s / 12,000 请求 **7.9 MiB 全程不变（0.00%）**，
Windows 1,200 s / 24,000 请求 −24%，指针级（`--wrap` 的 `live_bytes`）50 与 450 请求完全相同；
数字与验收命令见 `docs/perf.md`。同名重载仍留待解冻批次。


## 能力矩阵

| 能力 | 解释器 | C/TCC | Legacy AOT | `vgen` | 状态 |
|------|--------|-------|------------|--------|------|
| 函数、变量、`if/else`、三种 `for`、`break/continue/return` | 是 | 是 | 是 | 是 | 共享子集 |
| 字符串、动态数组、结构体、结构体数组字段 | 是 | 是 | 是 | 是 | 共享子集 |
| 数值类型、零值、文件 IO、`argc/arg()` | 是 | 是 | 是 | 是 | 共享子集 |
| 作用域符号表、函数/字段/条件检查 | 否 | 是 | 否 | 否 | `c-only` |
| `map` 字面量、读写、`.len`、`in` | 否 | 是 | 否 | 否 | `c-only` |
| 嵌套容器 `[]map` / `map[]` / `[N]map` / `map[K]map[K]V`、类型化 map 字面量 | 否 | 是 | 否 | 否 | `c-only` |
| `[]T{}` / `[N]T{}`、`<<` 追加、`sort`/`sorted`、整数移位 | 否 | 是 | 否 | 否 | `c-only` |
| 字符串插值 `$name` / `$obj.field` / `${expr}`、原始字符串、11 个字符串方法 | 否 | 是 | 否 | 否 | `c-only` |
| 切片 `a[start..end]` / 字符串切片 | 否 | 是 | 否 | 否 | `c-only` |
| `for x in` 数组 / map / 字符串 | 否 | 是 | 否 | 否 | `c-only` |
| 结构体方法（值 / `mut` / `&S` 接收者、可见性、自动 `str/new/del`） | 否 | 是 | 否 | 否 | `c-only` |
| 结构体字段修饰（默认/`mut:`/`pub:`/`pub mut:`/内联）与嵌入、字段/方法提升 | 否 | 是 | 否 | 否 | `c-only` |
| 方法值 `f := p.method`（值接收者复制、`&S` 共享、签名检查） | 否 | 是 | 否 | 否 | `c-only` |
| 接口 `interface`（值接收者方法集、运行期标签分派、`pub interface`） | 否 | 是 | 否 | 否 | `c-only` |
| 诊断 `file:line:col`、未使用局部变量/导入告警 | 否 | 是 | 否 | 否 | `c-only` |
| 模块 `module` / `import` / `pub` / `v.mod` / 别名 / 循环导入 | 否 | 是 | 否 | 否 | `c-only` |
| C FFI `#include` / `fn C.name` / 整数/浮点/字符串/`voidptr` 包装器 | 否 | 是 | 否 | 否 | `c-only` |
| 标准库 `vlib/math`、`os`、`strings`、`arrays` | 否 | 是 | 否 | 否 | `c-only` |
| 顶层 `const`、`type` 别名、`enum` | 否 | 是 | 否 | 否 | `c-only` |
| `match` 语句/表达式、多值/范围/enum 穷尽分支 | 否 | 是 | 否 | 否 | `c-only` |
| `defer`（函数体顶层、LIFO）、`assert` | 否 | 是 | 否 | 否 | `c-only` |
| `?T` / `!T` 完整可选类型（参数/字段/局部/容器、多语句 `or`、`err`、`or { return }`、`none` 比较与分支收窄） | 否 | 是 | 否 | 否 | `c-only` |
| sum type `type X = A | B`（构造、`is`/`as`、`match` 收窄与穷尽检查、跨模块 `pub type`） | 否 | 是 | 否 | 否 | `c-only` |
| 泛型函数 `fn f[T](x T) T`（推断、显式实参、单态化、`?T`/`[]T`/`map[K]V`、跨模块 `pub fn`） | 否 | 是 | 否 | 否 | `c-only` |
| 共享前端 `front.py`（lexer/parser/AST/span，C 后端与 `vc.py` 共用） | 否 | 是 | 是（经 `vc.py` 导入） | 否 | `front` |
| 泛型结构体 `struct Name[T]`（`Name[int]` 注解/字面量、字段替换、泛型方法、零值、跨模块 `pub struct`） | 否 | 是 | 否 | 否 | `c-only` |
| 函数类型与函数值（`fn (int) int` 注解/字段/数组元素/`type` 别名、具名函数作值、任意表达式作 callee、匿名函数、跨模块 `pub fn` 作值） | 否 | 是 | 否 | 否 | `c-only` |
| 闭包（显式 `fn [a, b]` / 隐式捕获、按值快照、返回闭包、嵌套闭包；超集：隐式列表、`fn` 类型零值声明） | 否 | 是 | 否 | 否 | `c-only` |
| 泛型约束（官方语法 `$if T is Type` 编译期分派；`[T: X]` 已被官方 0.5.2 移除） | 否 | 是 | 否 | 否 | `c-only` |
| 多返回值（`fn f() (int, string)`、`return a, b`、`a, b := f()` / `a, b = f()`、`_` 丢弃；C 层用出参；方法/泛型/作值/`main` 拒绝） | 否 | 是 | 否 | 否 | `c-only` |
| 默认参数 `b int = 3` 与可变参数 `xs ...int`（调用侧 `f(a, 1, 2)` / 展开 `f(a, arr...)`；方法支持；泛型/FFI/接口/函数字面量/作值拒绝；AOT 报专用诊断） | 否 | 是 | 否 | 否 | `c-only` |
| 分配器抽象与最小 `unsafe`（`voidptr` 独立标签 22、`unsafe { ... }` 块内指针↔整数转换、`vlib/runtime` 的 `alloc/use_arena/load_i64/store_u8/copy/str_ptr` 等；AOT 拒绝 `unsafe`） | 否 | 是 | 否 | 否 | `c-only` |
| 线程 `vlib/thread`（`spawn(fn ())`/`join`/`id`/`sleep`）与同步 `vlib/sync`（`Mutex`/`Cond`/`WaitGroup`/`Counter`/`Chan`）、`runtime.use_threadsafe_alloc()`；无 `spawn`/`chan`/`select` 语法糖 | 否 | 是 | 否 | 否 | `c-only` |
| 请求级 arena：`runtime.scope_begin/scope_end/arena_live/arena_depth`（LIFO、嵌套、最外层自动关） | 否 | 是 | 否 | 否 | `c-only` |
| OS 层时间 `vlib/time`（`now_ms`/`unix`/`mono_ms`/`elapsed_ms`/`sleep_ms`，Windows 用 QPC） | 否 | 是 | 否 | 否 | `c-only` |
| TCP/UDP `vlib/net`（`listen/connect/accept/write/read_line/read_upto/set_timeout/close`、`udp_bind`/`send_to`/`recv_from`/`peer`/`local_port`、`resolve`、错误文案归档） | 否 | 是 | 否 | 否 | `c-only` |
| HTTP/1.1 客户端 `vlib/net/http`（`import net.http`；`parse_url`、`Request`/`Response`、`get/post/send`、`header`/`set_cookies`/`ok`/`reached`；Content-Length / chunked / 关连接三种定界，无 TLS/代理/重定向） | 否 | 是 | 否 | 否 | `c-only` |
| HTTP/1.1 服务端 `vlib/net/http`（同模块 `server.v`：`serve(host,port)` + `Server.run(handler)`/`serve_one(handler)`，handler 是实现了 `handle(req) Response` 的结构体，走 `pub interface Handler`；`parse_request`/`read_body`、`path`/`query_param`/`form_param`/`cookie`、`text`/`html`/`json`/`redirect`/`not_found`/`cookie` 写回、`static_response` 带扩展名类型与 `..` 过滤、`response_text` 补 Content-Length；请求正文只认 Content-Length，无 gzip/Date 头） | 否 | 是 | 否 | 否 | `c-only` |
| 运行时动态加载（`LoadLibraryA`/`dlopen`）与 `vlib/sqlite`（`open_lib/exec/query_int/query_text`），链接期不依赖 sqlite3 | 否 | 是 | 否 | 否 | `c-only` |
| 摘要与随机 `vlib/crypto`（`crypto.sha256.hexhash`、`crypto.hmac.hex/verify`、`crypto.rand.hex`；轮函数在 `crt/funcs.c`，Windows 随机源走动态加载的 `BCryptGenRandom`、其它平台读 `/dev/urandom`，均无新增链接依赖） | 否 | 是 | 否 | 否 | `c-only` |
| 多语言文案 `vlib/i18n`（CSV 表 `key,en,zh,...` 让各语种并排；`load_text`/`load_file`、`tr`/`tr_args`/`trn` 回退链 locale→语言基名→`en`→首个非空→key、`missing`/`coverage`/`table` 查漏翻与人工对照、`negotiate` 取 `Accept-Language`；复数按 `key|one`/`key|other`） | 否 | 是 | 否 | 否 | `c-only` |
| 安全基线：数组/字符串下标、切片越界、除零在运行期 abort（退出码 2）；map 缺键为零值；整数 64 位按补码回绕 | 否 | 是 | 否 | 否 | `c-only` |
| 结构化日志 `vlib/log`（`Field`/`field`/`set_request_id`/`line_fields[_at]`/`json_fields_at`/`emit`/`emit_json`；字段是有序数组、值按需加引号转义、JSON 行的控制字节走 `\u00XX`、`set_timestamps(false)` 可关时间戳） | 否 | 是 | 否 | 否 | `c-only` |
| 内建 `panic(msg)`（打印消息与所在函数、`VLANG_PANIC_TRACE=1` 时打三帧原始返回地址、退出码 2；位置只到函数名不到行号） | 否 | 是 | 否 | 否 | `c-only` |
| 路由框架 `vlib/veb`（`Handler = fn (Ctx) http.Response`、`Middleware = fn (Handler) Handler`、`:name`/`*rest`、App 级与路由级中间件按注册逆序包裹、`group`/`ungroup` 单层前缀、404/405 可替换、`HEAD` 回落 `GET`、`OPTIONS` 204 + `Allow` 自动补全；`dispatch` 是纯函数，可脱网单测） | 否 | 是 | 否 | 否 | `c-only` |
| 模板引擎 `vlib/tmpl`（`@name`/`@{path}`/`@raw`/`@@`、`@if`+`@else if`/`@else`、`@for x in path`、`@include`（深度 16）、`@content` 布局；数据是 `json.Value`，`parse` 一次渲染多次；入口为自由函数，缺键渲染空串；HTML 转义 `& < > " '`） | 否 | 是 | 否 | 否 | `c-only` |
| 静态资源 `vlib/static`（`new_site`/`set_cache`/`set_index`/`handler`；强 `ETag`=文件 sha256 前 16 位、`If-None-Match`→304、`Cache-Control`（`no-cache` 或 `public, max-age=N[, immutable]`）、按扩展名给 `Content-Type`、`..` 与含 `:` 路径段一律 404、`GET/HEAD` 之外 405；二进制正文按 `len != file_size` 显式 500，故无 gzip/Range） | 否 | 是 | 否 | 否 | `c-only` |
| 运维面 `vlib/ops`（`health`/`ready` 探针 handler、`client_key` 分桶（`Request.peer` 去端口 → `X-Forwarded-For` 首段 → `-`）、`allow` 令牌桶纯函数、`retry_after_sec`、`too_many`（429 + `Retry-After`）、`uptime_text`）；配套 `net.http.Server.set_timeout`/`timeout_ms`/`stopped`、`stop()` 可写、`Request.peer`（`getpeername`）与 `veb.serve_app(app,host,port,timeout_ms)`；`run` 的 accept 失败改为 `break`，不再空转 | 否 | 是 | 否 | 否 | `c-only` |
| 数据层 `vlib/sqlite` 预编译语句（`prepare`/`bind_text`/`bind_int`/`bind_null`/`step`/`reset`/`cols`/`col_type`/`col_int`/`col_text`/`col_null`/`finalize`、`changes`/`last_id`）与 `vlib/orm`（显式列声明的 `Model`/`Row`/`Cell`、`create_table`/`insert`/`update`/`delete`/`find`/`all`/`find_eq_text`/`count`/`exists`/`search`/`search_page`/`count_search`、`begin`/`commit`/`rollback`、`Migration`+`migrate`（`schema_migrations` 记版本、每条一个事务）、`Pool` 固定大小句柄池；值全走绑定，`LIKE` 转义 `%`/`_`/`\`）；端到端示例 `examples/web/contacts`（Web 版通讯录，见 `tests/run_web_example.py`） | 否 | 是 | 否 | 否 | `c-only` |
| 认证与会话 `vlib/auth`（口令 `sha256$<iter>$<salt>$<hash>` 摘要链 + 恒定工作量校验、`auth_sessions` 表（TTL/过期即删/`from_request`）、CSRF 令牌跟会话走（头或 `_csrf`）、Cookie `HttpOnly; SameSite=Lax` + 追加下发、CORS 白名单 + 预检、安全头 nosniff/DENY/Referrer/Permissions/CSP/HSTS）；不 import `veb`，守卫在应用侧 `app.Guard`；`sqlite` 补 `bind_i64`/`col_i64` | 否 | 是 | 否 | 否 | `c-only` |
| 后台任务 `vlib/task`（`Job = fn () bool`、固定大小 `Pool`：`sync.Chan` 当有界队列、搬函数值位模式、worker 侧由运行时 `v_fn_bits_call0` 还原调用；`RetryPolicy` 指数退避（`delay_for` 纯函数、封顶 60s）、`run_once`/`run_with_retry` 同步版本；`sync.Counter` 统计、`drain` 等排空、`stop` 只拒收新任务、`close(settle_ms)` 排空→关队列→join→释放）；不 import `veb`/`sqlite` | 否 | 是 | 否 | 否 | `c-only` |
| 分层配置 `vlib/config`（`Settings` 是启动时装配的**只读快照**，`with_default`/`with_defaults`/`set`/`load_file` 均返回新对象 —— 靠结构体字面量 `rebuild` 复制，`mut out := s` 只复制引用会改到原件；四层 `set`(CLI) > 环境变量 `<PREFIX>_<KEY>` > `.env` > 默认值，`origin` 报来源；`.env` 支持 `export `、同种引号、` #` 行内注释、CRLF/BOM、重复键后者胜、错误带行号；`load_profile(dir)` 叠 `app.env` + `app.<env>.env`，目录/底稿缺失直接报错；密钥 `gen_secret`/`load_or_create_secret`（幂等）/`secret_ok`/`redact`/`summary`；`validate` 校验环境名与 prod 密钥长度）；示例 `examples/config` | 否 | 是 | 否 | 否 | `c-only` |
| 参考应用 `examples/web/board`（全栈论坛：模块 `app` 直接放示例目录（无 `modules/` 层）、`users`/`posts`/`comments` 三表三条迁移、`-seed` 种子、`/posts/new` 必须先于 `/posts/:id` 注册、`can_touch` 内容级权限（越权 403）、所有 POST 校验 CSRF、`?q=` 搜索 + `?page=` 分页、`i18n/messages.csv` 三列并排 61 key × 2 语言、`/admin` 管理页；脱网 E2E 在 `examples/web/board/selftest/`，由 `tests/run_web_example.py` 对拍 `main.out`） | 否 | 是 | 否 | 否 | `c-only` |
| 项目脚手架与一键运行 `vlib/compiler/vcmd.py`（`v new <name>` 生成 `v.mod`/`main.v`/`README.md`/`.gitignore`/`v.bat`/`v.sh`；`v run [dir]` 先编译到 `<dir>/.build/` 再启动，`--` 之后原样透传给程序；`v build [dir] [-o out]` 编译到 `<dir>/bin/`；`--release`/`--cc`/`--no-cache` 转发给 `vcc`；项目根=最近的 `v.mod`（否则含 `main.v` 的目录）、项目名=`v.mod` 的 `name`、入口=`main.v`；`vcc.py new\|run\|build\|version` 转发到同一入口；文案在 `vcmd_msgs.py`） | 否 | 否 | 否 | 否 | Python 驱动 |
| 部署打包 `scripts/package.py`（`--app board\|contacts`、`--release`、`--cc`、`--no-archive`；产出 `dist/<app>-<platform>/`：exe、按需 `templates/`/`public/`/`i18n/`、Windows 的 `sqlite3.dll`、`run.cmd`/`run.sh`、`README.md`、`SHA256SUMS`，再打 zip（Windows）/`tar.gz`（POSIX）；`run.cmd` 用 `%~dp0` 定位、`run.sh` 认 `HOST`/`PORT`、两者都认 `ADMIN_PASS`）；配套 `deploy/Dockerfile`（多阶段构建、运行阶段只留 `libsqlite3-0`+`curl`、`HEALTHCHECK` 打 `/healthz`、`VOLUME /app/data`）、`deploy/vlang-board.service`（systemd，口令走 `EnvironmentFile`）、`docs/deploy.md`；运行时侧：POSIX 上默认库名 `sqlite3.dll` 回退 `libsqlite3.so.0/.so/.dylib`，`-db` 父目录由 `open_db` 自动创建。Docker 与 systemd **未实测** | 否 | 否 | 否 | 否 | Python 驱动 |

“否”表示该端没有实现；遇到 `c-only` 语法时应报语法/节点不支持，不能静默产生
另一种结果。

## 共享前端

`vlib/compiler/front.py` 是 lexer、parser、AST 元组、`Tok`/span、类型辅助与
消息目录的唯一实现。C/TCC 后端链路 `vtcc.py -> modules.py -> sem.py -> viropt.py`
全部从 `front.py` 导入；Legacy AOT `vc.py` 删除了重复的 lexer/parser，只保留
`Codegen` 和 CLI，也从 `front.py` 消费同一 AST。`vgen` 与汇编解释器仍冻结在共享
子集，不消费 Python AST；它们不新增 C-only 语法。

`front.py` 的 AST 仍是轻量元组（如 `("bin", op, lhs, rhs)`），span 通过
`Tok.line`、`Parser.spans` 和诊断位置传递，不引入新的对象分配层。这样做避免了
一次性重写后端，同时消除了 `vc.py`/`vtcc.py` 两份 lexer/parser 的漂移风险。

## 运行时裁剪与产物体积

`vlib/compiler/crt/funcs.c` 是 216 个通用辅助函数的合集（字符串/数值格式化、
数组、map、可选类型、接口分派、结构体格式化、文件读写、线程与同步、时间、socket、
通道、动态加载与 SQLite 等），约 75 KB 源码。
生成 C 以 `#include "funcs.c"` 引入它，属于 unity build；TinyCC 不做函数级死代码
消除，因此过去每个产物都把整份运行时带进 `.text`——`hello.v` 的 45,056 字节里
87% 是程序用不到的辅助函数。

现在 `vtcc.py` 在写出 `funcs.c` 前调用 `vlib/compiler/rt_trim.py` 裁剪：

- 以生成 C 中出现的标识符为根，对运行时函数定义做名字闭包；
- 声明、typedef、宏、静态表等非函数片段永远保留，它们提到的符号也计入根，
  所以结构体格式化表、接口分派表指针指向的函数不会被删；
- 函数值、闭包、泛型实例在生成 C 里都以名字出现，同样能成为根。

实测（Windows TCC 0.9.27，x64 PE）：

| 程序 | 裁剪前 | 裁剪后 | 保留辅助函数 |
|---|---|---|---|
| `examples/basics/hello.v` | 45,056 | 19,968 | 27 / 95 |
| `tests/c_only/closures/closure_capture.v` | 49,152 | 26,624 | — |

输出逐字节一致；`tests/run_c_only_tests.py` 增加 `check_runtime_trim` 自检，断言
可达函数保留、不可达函数丢弃、计数一致。进一步压缩需要把运行时拆成多翻译单元
并用静态库缓存，这一步留给增量编译。

## C-only 语法与语义

### 类型化符号表

`vlib/compiler/sem.py` 在生成 C 前构建作用域符号表，当前检查范围是“最小但有用”：

- 同一作用域重复声明；
- 变量、参数、结构体字段的已知类型冲突；
- 用户函数与内建函数的参数数量；
- 结构体字面量/字段访问的字段是否存在；
- `if` / `for` 条件必须是 `bool`；
- 数组下标必须是整数，map 键/值类型必须匹配；
- `return` 的值与函数返回类型兼容；
- `?T` 的 `none` 比较与收窄：`if x != none { ... }` 的真分支、`if x == none { ... }`
  的假分支把 `x` 视为 `T`，分支外恢复 `?T`；`none` 只能与 `?T` 比较，只能从
  `?T` 函数返回；
- `break` / `continue` 必须在循环内；
- 方法接收者/参数/返回类型、`mut` 接收者是否可变、赋值目标必须是变量/字段/下标；
- 接口方法签名、具体结构体是否实现接口、接口声明不能使用 `mut`/`&S` 接收者。

未知类型用空字符串表示，不参与报错；数值类型之间允许隐式兼容。这里不是完整的
V 类型系统：泛型约束靠 `$if T is` 静态分派（见下文），没有完整的表达式推导与
控制流分析。

### map

```v
mut m := {'a': 1, 'b': 2}
m['c'] = 3
println(m.len)
println(m['a'])
println('b' in m)
```

- 键支持 `string`、整数和 `bool`；值可以是任意 `Value`。
- `m[k]` 读取不存在的键时返回“该 map 首次写入值类型”的零值；空 map 默认 `int` 零值。
  这使 `map[string]string` 的缺失读取得空串，而不是运行期崩溃。
- `map` 的格式化与遍历顺序是确定的：数值键按数值排序，其余键按渲染后的字符串，
  同键再按值、槽位兜底。`println(map)` / `str(map)` 和 `for-in` 共用这套键序，
  与插入顺序和哈希槽无关。仍不要在 `for-in` 遍历期间插入/删除键，扩容会使遍历失效。
- `m.delete(key)` 要求可变 map，键不存在时静默返回；删除使用线性探测的向后搬移，
  不引入墓碑。`m.keys()` 返回 `[]K`，`m.values()` 返回 `[]V`，都是新数组，顺序与
  `for-in` / 格式化一致。

### 嵌套容器

```v
mut by_key := map[string][]int{}
by_key['x'] = [1, 2]
by_key['x'][0] = 7

mut rows := []map[string]int{}
rows << {'x': 1}
rows[0]['x'] = 9

mut typed := map[string][]int{'u': [4]}
mut fixed := [2]map[string]int{}
fixed[1] = {'z': 5}
```

- 支持 `[]map[K]V`、`map[K][]V`、`[N]map[K]V` 和 `map[K]map[K]V`；动态数组、固定数组、
  类型化数组的元素类型可以继续是 map，map 的值也可以是数组或另一个 map。
- `map[K]V{...}` 是显式类型 map 字面量，空 `{}` 与非空 `{'k': v}` 都支持；键和值按
  `K` / `V` 检查，沿用 `map key must be ...` 与 `cannot assign ... to map value ...` 诊断。
- 嵌套下标可链式读写，例如 `m['x'][0] = 7`、`rows[0]['x'] = 9`、`deep['p']['q'] = 8`；
  读取时逐层返回内层容器，内层缺失仍按该容器类型的零值处理。
- `for` 嵌套遍历安全：外层 `for row in rows` 内再 `for k, v in row`，或
  `for k, vals in by_key` 内再 `for v in vals`，编译与运行都正常。map 迭代指针在循环
  入口统一声明、派发链结束后释放，不再受内层块作用域影响。
- 仍不要在遍历期间插入/删除正在遍历的 map；嵌套容器不改变各层 map 的键序规则。

### 数组、固定数组与排序

```v
mut a := []int{}
a << 3
a.sort()
b := a.sorted()

mut fixed := [3]int{}
fixed[1] = 7
n := 1 << 3
m := 16 >> 2
```

- `[]T{}` 是类型化空数组，`[]T{1, 2}` 按声明元素类型检查每个元素。
- `[N]T{}` 是长度 N 的固定数组零值；`[N]T{...}` 的元素个数必须等于 N。省略的
  固定数组字段/零值按元素类型递归生成，嵌套固定数组的每个槽独立。
- 固定数组运行期仍是 `Arr`（`T_ARR=3`），但 `len == cap == N`，不可扩容；`<<` 与
  `.push()` 对固定数组报编译诊断。
- `<<` 左值是动态数组时追加单个元素，要求根变量 `mut` 且元素类型兼容；左值是整数
  时是左移，`>>` 是右移，操作数必须是整数。批量 `arr << [1, 2]` 尚未实现。
- `.sort()` 原地排序并要求根变量 `mut`；`.sorted()` 返回新 `[]T`，不要求 `mut`。
  元素限数值、`string`、`bool`；排序不承诺稳定。
- 固定数组暂时不能赋给 `[]T` 变量/字段/参数；两者只在各自类型内兼容。

### 字符串插值、原始字符串与方法

```v
name := 'world'
println('hello $name')
println('sum=${3 + 4}')
println('price: \$5')
println(r'raw\n$name')

s := '  Hello World  '
println(s.trim_space().to_upper())
println(s.contains('World'))
println('a-b-c'.split('-'))
```

- 插值：`$name` 插变量，`$obj.field` 插字段/限定名链（如 `$p.x`、`$math.Color.red`），
  `${expr}` 插完整表达式，`\$` 输出字面 `$`；未转义 `$` 后不跟标识符或 `{` 时按
  字面处理。插值结果类型是 `string`，非字符串子表达式按目标类型自动 `.str()`。
  `$arr[i]` 下标简写尚未实现，请用 `${arr[i]}`。
- 原始字符串：`r'...'` / `r"..."` 不做转义和插值，内容原样保留；由共享 lexer 识别，
  C/TCC 已验收，解释器/Legacy AOT/`vgen` 未单独验收。
- 方法：`contains(string) bool`、`starts_with(string) bool`、`ends_with(string) bool`、
  `to_upper() string`、`to_lower() string`、`trim_space() string`、
  `replace(old, new) string`、`repeat(int) string`、`split(string) []string`、
  `substr(start, len) string`、`index(string) int`。参数数量/类型在编译期检查，
  未知方法报 `string has no method ...`。
- 字节语义：`to_upper` / `to_lower` 只转换 ASCII；`split('')` 按字节切分；
  `substr` 的偏移与长度是字节，负值归零并夹取到字符串边界；`replace` 替换全部
  非重叠出现，空旧串返回原串副本；`index` 未找到返回 `-1`；`repeat` 次数 ≤ 0
  返回空串。
- 字符串方法仅 C 后端可用；解释器、Legacy AOT、`vgen` 未实现。

### 常量、类型别名与 enum

```v
type Count = int
type R = Rect

enum Color {
	red
	green = 5
	blue
}

const (
	BASE = 10
	NEXT = BASE + 1
	ORIGIN = Rect{}
	COLORS = [Color.red, Color.green]
)
```

- `const` 生成只读全局 `Value`，在 `init_consts()` 中按依赖拓扑序初始化。表达式可用
  字面量、数组/map、结构体字面量、enum 成员、其他常量，以及算术/比较/逻辑/字符串
  拼接与 `str/int/bool` 等内建转换；调用用户函数、引用普通变量、自引用或成环分别
  报 `cannot call`、`cannot reference variable`、`cyclic constant definition`。
- `type Name = Existing` 是透明别名，`resolve_type()` 会递归展开 `[]T`、`[N]T`、
  `map[K]V` 和别名链，并检测别名循环。目标可以是标量、struct、enum、容器或其他
  别名；别名可用于变量/参数/返回/字段/数组元素/方法接收者。**别名必须在使用前
  声明**，暂不支持前向/后置别名。
- `enum Name { a, b = 5, c }` 成员默认从 0 递增，也可显式写整数（可负数）。运行期
  标签为 `200 + enum_id`（struct 仍为 `100 + struct_id`），payload 为成员数值；
  打印、`str(e)`、`e.str()`、容器元素与 map 数值键都输出成员名，零值取首成员。
  enum 只支持同类型比较（`== != < <= > >=`），算术/移位报
  `operator ... is not supported for enum`；其他方法只允许 `.str()`。当前不支持
  `as u8` 基类型、重复数值检查和 enum 与整数隐式互转。

### `match` 语句与表达式

```v
match n {
	0 { println('zero') }
	1, 2 { println('small') }
	3...5 { println('middle') }
	else { println('other') }
}

label := match color {
	Color.red { 'red' }
	Color.green { 'green' }
	Color.blue { 'blue' }
}
```

- 语句形式可包含任意语句块；表达式形式每个分支必须是**单个表达式**，结果类型必须
  兼容。表达式分支需要 `else`，除非主体是 enum 且所有成员都被覆盖。
- 分支模式支持整数/浮点/字符串/布尔字面量、enum 成员、`a...b` 闭区间、逗号多值；
  常量变量、绑定模式、struct 解构和 guard 尚未实现。
- enum 主体必须穷尽全部成员或写 `else`，缺失时报 `enum ... is not exhaustive`；
  非 enum 表达式缺 `else` 报 `match expression requires else`。重复模式、`else`
  不在末尾、分支类型不一致、表达式分支含多条语句均有独立诊断。
- 表达式主体为避免重复求值，限制为变量、字段/下标、字面量或 enum 值；临时值和
  函数调用作主体会报 `subject must be a variable...`。语句主体会先存入局部临时值。
- 生成策略：语句用 `if/else if` 链（主体只求值一次），表达式在同一作用域生成临时
  `Value` 与分支赋值，避免 TCC 在 `Value` 聚合类型上使用 C 三目运算的 ABI 缺口。
- 仅 C 后端可用；解释器、Legacy AOT、`vgen` 未实现。

### sum type

```v
struct Num {
	v int
}

struct Add {
	l int
	r int
}

type Expr = Num | Add

fn eval(e Expr) int {
	if e is Num {
		return e.v
	}
	return match e {
		Num { e.v }
		Add { e.l + e.r }
	}
}
```

- 声明 `type X = A | B`：成员必须是裸类型名，可以是 struct、enum 或内建标量
  （`int`/`string`/`bool`/`f64`/`i64` 等），不能带 `?`/`!`/`&`/`[]`/`map[...]`/固定数组；
  只有一个成员时按类型别名处理，与官方 V 一致。
- 构造必须显式：`Expr(Num{7})`。赋值、传参、返回、结构体字段与容器初始化允许隐式
  转换（`e = Num{9}`、`return Num{42}`、`[]Expr{Num{1}}`）。
- `is` 返回 `bool`；`as` 在运行期校验成员，取错成员由 `v_sum_check` 报错并以退出码 2
  结束，消息来自消息目录 `msg_sum_as`；`(c as Add).l` 可继续取字段。
- `match` 分支写成员名；裸名按主体类型的所属模块补全，跨模块写 `mod.Member`
  （如 `shapes.Circle`）。分支内自动收窄，成员穷尽即可省 `else`，缺失时报
  `match: sum type `X` is not exhaustive; missing `A``。`return match ... {}` 表达式形式
  同样参与穷尽检查，因此无需额外 `else` 就能满足“缺 return”检查。
- 运行期不引入新表示：sum 值就是成员自身的 `Value`，构造与隐式转换在 C 生成阶段是
  恒等传递，静态类型只存在于编译器侧；`T_ANYSUM = -2` 只用于让字段标签解析失败时
  透传，并让零值走 `v_void()`。
- 局限：`if`/`match` 收窄只对**裸变量**主体生效——`t.first is Num` 可以判断，但不能在
  分支内直接写 `t.first.v`；`as` 不做编译期判定，失败即运行期退出。打印为单行
  `Name(...)`、字符串成员不带引号（`Any(two)`），与官方多行 `Any('two')` 格式不同，
  所以 conformance 用例只比较判定结果，不打印 sum 值。
- 仅 C 后端可用；解释器、Legacy AOT、`vgen` 未实现。

### 泛型函数

```v
fn max_of[T](a T, b T) T {
	if a > b {
		return a
	}
	return b
}

fn first_or[T](items []T, fallback T) T {
	if items.len == 0 {
		return fallback
	}
	return items[0]
}

fn main() {
	println(max_of(3, 7))            // 推断 T = int
	println(max_of[int](10, 2))      // 显式实例化
	println(first_or([]string{}, 'none'))
}
```

- 声明写 `fn name[T](...)`（V 语法），也接受旧写法 `fn name<T>(...)`；调用侧对应
  `name[T](...)` / `name<T>(...)`，两种括号可以混用。类型参数多于一个时写
  `fn pair[K, V](...)`。
- 不做约束检查：`T` 只用于替换类型标注，方法调用按替换后的具体类型解析，因此
  `max_of` 用在 `string` 上会退化成字符串比较，用在 struct 上会在 C 生成阶段报
  字段/运算错误。
- **单态化**：每个 `(函数, 类型实参)` 组合只生成一份特化函数，符号名由
  `mangle_instance` 给出（`max_of__int`、`first_or__arr_string`、
  `pick__map_string_int`），类型参数替换走 `subst_node`，函数体在语义检查的
  worklist 里排队复查，泛型调泛型会继续展开。
- 推断按参数顺序逐个 `unify_type`：裸 `T`、`?T`/`!T`、`[]T`、`[N]T`、`map[K]V`
  都能匹配；实参类型未知（`''`）时不绑定。推断不出来报
  ``cannot infer type parameter `T` of `f` ``，显式实参个数不符报
  `` `f` expects 1 type argument(s), got 2 ``，实参类型冲突报
  ``argument `b` expects int, got string``（期望类型会先用已绑定的参数替换）。
- 泛型函数可以返回 `?T`，也可以在函数体里用 `or { ... }`、字符串插值或调用别的
  泛型函数；`pub fn` 泛型函数可跨模块使用（`shapes.max_of(3, 9)`），实例名带模块
  前缀（`shapes.max_of__int`）。
- 约束用官方的 `$if T is Type` 编译期分派表达（见下文小节），没有 `[T: X]` 语法。
- 局限：泛型体内不能用类型参数做零值声明（`mut x T`），解析期报
  ``generic type parameter `T` cannot be zero-initialised here``；泛型函数不能取为
  函数值（报 ``generic function `f` needs explicit type arguments```）。
- 仅 C 后端可用；解释器、Legacy AOT、`vgen` 未实现。

### 函数值与闭包

```v
fn add(a int, b int) int { return a + b }

fn apply(f fn (int, int) int, x int, y int) int { return f(x, y) }

fn adder(base int) fn (int) int {
	return fn [base] (x int) int { return base + x }
}

fn main() {
	f := add                       // 具名函数作值
	println(f(2, 3))               // 5
	println(f)                     // fn (int, int) int
	println(apply(add, 4, 5))      // 9
	mut count := 10
	bump := fn [count] (x int) int { return count + x }
	count = 99
	println(bump(5))               // 15，按值快照
	plus := adder(100)
	println(plus(1))               // 101
}
```

- 函数类型规范化为 `fn(int,string)bool`、`fn()`、`fn(int)`（无返回），跨模块、
  mangling 与 `type IntFn = fn () int` 别名共用同一套文本；打印与插值还原成 V 风格
  `fn (int, int) int` / `fn ()`，与官方一致。
- 函数值可作参数、返回值、结构体字段、数组/map 元素与变量初值；callee 支持任意
  表达式（`fns[0](x)`、`h.op(x)`、`(fn () int {...})()`）；跨模块 `pub fn` 可作值
  （`f := shapes.double`）。
- 运行时复用既有 `VFn{fn, recv}`：具名函数经 `v_fnv_<name>` 包装器，闭包把捕获环境
  包成 `Arr*` 放进 `recv` 槽；调用统一走 `v_fn_call`，捕获环境由 `v_clo_env` 分配。
- 捕获分析用自由变量扫描：写 `fn [a, b] (...)` 时按列表声明**只读**局部变量，漏写报
  `` `a` must be explicitly listed as inherited variable to be used inside a closure ``，
  未知名字报 ``closure captures unknown variable `nope```；不写列表时按自由变量自动
  捕获（**本子集超集**，官方 V 要求显式列出）。捕获取值快照，捕获后改原变量不影响闭包。
- 诊断：调用值类型不符报 ``argument 1 of `f` expects int, got string``、个数不符报
  `` `f` expects 1 argument(s), got 2``，调用非函数值报 `` `int` is not callable``。
- 局限：捕获结构体是浅拷贝（`Value` 指针），与 V 深拷贝语义有差；捕获环境不参与
  回收；闭包内不能 `break`/`continue` 外层循环；`fn` 类型零值声明（`mut h fn (int) int`）
  与结构体未初始化 `fn` 字段是本子集的超集（官方为语法错误/notice）。
- 仅 C 后端可用；解释器、Legacy AOT、`vgen` 未实现。

### 泛型结构体

```v
struct Stack[T] {
pub mut:
	items []T
}

fn (mut s Stack[T]) push(v T) {
	s.items << v
}

fn (s Stack[T]) size() int {
	return s.items.len
}

fn main() {
	mut s := Stack[int]{}
	s.push(1)
	println(s.size())                 // 1
	b := Box[Pair[string]]{inner: Pair[string]{'k', 'v'}}
	println(b.inner.a)                // k
}
```

- 声明写 `struct Name[T]`，字段类型里的 `T` 在实例化时替换；标注与字面量都用
  `Name[int]` / `Name[int]{...}`，**只支持方括号**（`Pair<int>{}` 不解析）。
- 与函数泛型同一条单态化路线：`struct Pair[T]` 本身不产生真实类型，语义检查按
  `(base, targs)` 生成一个普通具体结构体，名字由 `mangle_instance` 给出
  （`Pair__int`、`Box__Pair__string`）；同一组合只生成一次，递归引用有占位保护。
- 字面量支持字段名、位置式（`Pair[int]{1, 2}`）与零值（`Pair[int]{}`）；类型可用于
  变量、参数、返回、字段、数组元素（`[]Pair[int]`）、`map` 值
  （`map[string]Pair[int]`）与嵌套泛型（`Box[Pair[string]]`）。
- 泛型方法 `fn (s Stack[T]) push(v T)` 随实例化展开成 `Stack__int` 的方法；`mut`
  接收者、方法值、`fn new_stack[T]() Stack[T]` 返回泛型结构体均已支持。
- 跨模块：`pub struct Pair[T]` 与 `pub fn (p Pair[T]) first()` 实例化后按
  `shapes.Pair__int` 合并，`shapes.pair(3, 4)` 的推断结果能直接当 `shapes.Pair[int]` 用。
- 诊断：实参个数不符报 ``struct `Pair` expects 1 type argument(s), got 2``，未知泛型
  结构体报 ``unknown generic struct `Nope```，字段类型错误报
  ``field Pair[int].b expects int, got string``——文案里的类型名还原成 `Pair[int]`，
  不暴露 mangled 名。
- 局限：没有约束检查（字段运算按替换后的具体类型报错）；结构体打印为单行
  `Pair[int]{a: 1}`，官方 V 是多行；泛型结构体还不能作为接口实现者按实例分派。
- 仅 C 后端可用；解释器、Legacy AOT、`vgen` 未实现。

### 编译期类型分派 `$if T is`（泛型约束的等价能力）

```v
fn add_twice[T](a T, b T) T {
	$if T is int {
		return a + b + a + b
	} $else $if T is string {
		return a + b + a
	} $else {
		return a
	}
}
```

- 官方 V 0.5.2 已移除 `[T: X]` 约束语法（`fn f[T: Shape]` 在 `:` 处报
  `unexpected token ':', expecting ','`），现行做法就是 `$if T is Type` 静态分派，
  因此本子集按官方语法实现，不引入不可移植的 `[T: X]` 超集。
- 语法：`$if <类型参数> is <类型> { ... }`，可接 `$else $if ...` 链与收尾 `$else { ... }`。
  节点形如 `("ctif", param, ttype, then_list, other)`，`other` 为语句列表、嵌套
  `ctif` 或 `None`；`$` 在 lexer 里本来就是单字符 `p` token，词法不用改。
- 语义：在函数单态化时（`sem.instantiate`）调用 `front.select_ctif`，用
  `subst_type` 把被比较类型与绑定类型都替换成具体类型后按文本比较；命中分支被内联，
  其余分支**直接丢弃**，因此未选中分支里的方法/运算符不必对该类型合法——这正是
  "约束"的实际效果。
- 匹配规则：内建与复合类型（`[]int`、`map[string]int`）按完整类型文本比，struct/enum
  按替换后的名字比，interface 额外检查实例化类型是否实现该接口（`$if T is Shape`
  对实现了 `area()` 的 struct 命中）。
- 嵌套位置：`block`、`for`、`forin`、`if`（含 `else` 分支）与 `match` 分支体里的
  `ctif` 都会被递归裁剪；泛型结构体方法在 `GenericStructInstances.expand_methods`
  展开时同样裁剪（共用 `select_ctif`）。
- 跨模块：`modules.Resolver._expr` 对 `ctif[2]` 走 `type_name`，模块内写
  `$if T is Point` 会限定成 `kit.Point`，与实例化后的类型名对齐。
- 诊断：非泛型函数里写 `$if T is int` 报
  ``unexpected generic variable `T` in non-generic function `f` ``（与官方文案一致）；
  `$if` 里的名字不是该函数声明的类型参数时报
  ``$if` compares unknown type parameter `U` of `f` ``。
- 局限：只支持类型分派，没有 `$if x > 3` 这类常量/字段条件（`comptime` 基础仍在后续
  批次）；分支选择发生在单态化，泛型函数仍不能取为函数值。
- 仅 C 后端可用；conformance 用例 `tests/conformance/cases/comptime_if.v` 与官方
  0.5.2 输出逐字节一致。

### `defer` 与 `assert`

```v
fn greet(name string) string {
	defer { println('cleanup ' + name) }
	defer { println('second') }
	println('body ' + name)
	return 'ret ' + name
}

assert 2 > 1
assert ok, 'state must be valid'
```

- `defer` 只允许写在函数体顶层，可接块 `{ ... }` 或单条语句。函数返回前按后进先出
  顺序执行；显式 `return` 的返回值先求值存入临时值，再跑 defer，最后返回，因此
  defer 中的赋值不会改变已求值的返回值。函数自然结束时也会执行 defer。
- 嵌套块（`if`/`for`/另一个 `defer` 内）中的 `defer` 报
  `defer is only allowed directly in a function body`；defer 内写
  `return`/`break`/`continue` 会报 `... is not allowed inside defer`，消息中的关键字
  按实际控制流替换。首版不支持块级作用域 defer 与按条件注册。
- `assert cond` 的条件必须是 `bool`（未知类型放行），`assert cond, message` 的消息
  必须是 `string`；条件与消息分别在编译期检查。
- 失败路径由 C 运行时 `v_assert_fail` 处理：有消息输出
  `vlang: assert failed: <message>`，无消息输出 `vlang: assert failed`，退出码 2。
  失败不会执行 defer；源文件/行号定位尚未实现。
- 仅 C 后端可用；解释器、Legacy AOT、`vgen` 未实现。

### 模块与导入

```v
// main.v
module main
import math
import point as p

fn main() {
	println(math.add(2, 3))
	q := p.Point{ x: 1, y: 2 }
	println(q.sum())
}
```

```v
// modules/point/point.v
module point

pub struct Point {
	x int
	y int
}

pub fn (q Point) sum() int {
	return q.x + q.y
}
```

- 每个文件可写 `module <name>`；省略时为 `main`。入口文件必须属于 `main`，否则报
  `entry file must declare module main`。
- `import <name>` 默认别名是模块名最后一段；`import foo.bar` 用 `bar` 调用，也支持
  `import foo.bar as b`。同一文件重复别名在解析期报错。
- 查找顺序为仓库标准库 `vlib/<module>/*.v`、当前目录 `<cwd>/<module>/*.v`、
  项目根 `<project>/<module>/*.v`；入口目录 `<entry_dir>/<module>/*.v` 与
  `modules/<module>/*.v` 作为兼容回退。模块目录必须存在至少一个 `.v` 文件，
  也接受对应根下的 `<module>.v` 单文件模块。
- `v.mod` 从入口文件向上查找最近祖先；存在时该项目根同时聚合根目录全部 `.v` 为
  `main`。`v.mod` 只解析 `Module { name: '...' }` 的 `name`，缺失或空名分别报错；
  依赖字段暂不参与编译。
- 模块目录内所有文件必须声明同一个模块名，否则报 mixed-module 诊断。同名模块只加载
  一次；加载栈检测循环，输出完整链路，例如 `main -> a -> b -> a`。
- 跨模块可见 `pub fn`、`pub struct`、`pub const`、`pub type` 与 `pub enum`；未 `pub` 的
  函数/结构体/常量/类型/enum 分别报 `is not pub`。方法可见性按 `pub` 方法检查，字段
  可见性按字段修饰检查：默认私有、跨模块读报 `private to module`；`pub` 字段可跨模块
  只读；`pub mut` 字段可跨模块读写。
- 所有声明在合并 AST 时限定为 `<module>.<name>`（`main` 保持裸名）；类型注解、
  结构体字面量、方法接收者、`S.new()`、自动 `.str()`、`foo.CONST`、`foo.Type`、
  `foo.Color.member` 与结构体方法一起改写。
  C 后端把限定名中的 `.` 换成 `__` 生成合法 C 标识符，因此 `foo.bar` 与
  `foo_bar` 不会冲突。
- 只有已导入别名后的 `alias.member(` 才按模块函数调用解析；普通 `obj.method()`
  保持对象方法语义，不会被别名劫持。模块函数的参数类型可写 `[]foo.Point`、
  `map[string]foo.Point` 等限定类型。
- 模块加载在 `vtcc.generate` 的单文件路径之前：`source_path` 是真实文件时走
  `modules.load()`，合并完成后仍由同一个 `sem` / `viropt` / `CGen` 处理；
  解释器、AOT、`vgen` 不走这条路径。

### C FFI

```v
module math

#include <math.h>

fn C.sqrt(x f64) f64
fn C.pow(x f64, y f64) f64

pub fn sqrt(x f64) f64 {
	return C.sqrt(x)
}
```

- `#include <header>` / `#include "header"` 在 `module` 行之后声明；所有模块的 include
  按加载顺序聚合去重，生成在 `#include "funcs.c"` 之前。
- `fn C.name(args) ret` 只声明、不写函数体（可写或不写末尾 `;`）。参数/返回类型限定为
  `int`、`i8..u64`、`f32/f64`、`bool`、`string`、`voidptr`，返回可为 `void`；其他类型
  报 `unsupported C FFI type`。变参函数暂不支持。
- CGen 为每个声明生成 `extern` 原型和 `Value fn_C__name(Value...)` 包装器：整数/浮点
  从 `Value` 拆箱后按 C 类型传参，字符串传 `const char*`，返回按 V 类型重新装箱；
  `string` 返回的空指针按空串处理。
- `C.name` 是规范名，不经模块限定；在模块内调用不会被改写成 `<module>.C.name`，
  `Resolver.call_name` 对 `C.` 前缀直接放行。函数体内 `C.name(...)` 与普通函数调用同形。
- `vcc.py` 在 Linux/macOS 链接阶段追加 `-lm`；Windows TCC/GCC 由运行时库直接解析
  `sqrt`/`pow`。
- 首批 shim 由 `crt/funcs.c` 提供：`v_ffi_read_file` / `v_ffi_write_file` 用普通 C
  字符串包装现有 `read_file` / `write_file`，供 `vlib/os` 通过 FFI 暴露同名 API。

### 标准库 `vlib`

首批标准库只依赖现有语言能力；当时编译器还没有泛型，容器函数按具体元素类型提供，
泛型落地后可以逐步改成 `pub fn` 泛型。

| 模块 | API |
|------|-----|
| `math` | `pi`、`abs(f64)`、`abs_int(int)`、`min/max(int,int)`、`sqrt/pow/floor/ceil(f64)`，浮点函数走 `C.*` |
| `os` | `args()`、`getenv(key)`、`exit(code)`、`temp_dir()`、`read_file(path)`、`write_file(path,text)`、`exists`/`is_dir`/`is_file`、`mkdir`/`mkdir_all`/`rmdir`/`rm`/`rename`、`ls(path)`、`getwd()`、`join_path`/`dir`/`base`/`ext` |
| `strings` | `repeat`、`join([]string,sep)`、`contains`、`starts_with`、`ends_with`、`index_of`、`trim_space`、`to_upper`、`to_lower`、`split`、`replace`；`Builder`（`new_builder`、`write_string`、`writeln`、`str`、`total`） |
| `arrays` | `sum/min/max/contains/index_of/reverse`（`[]int`）、`sorted_strings`/`sorted_ints`（拷贝排序） |

`vlib/<module>` 优先于当前目录和项目根，因此用户自己的 `math` 模块需要改名（测试里的
本地 `math` 已改为 `vmath`）。`os.read_file` / `os.write_file` 通过 C shim 复用核心
`read_file`/`write_file`，避免模块内同名调用递归到自身。

文件系统部分和 C FFI 一样走 `fn C.v_ffi_*` shim：谓词返回 `int`（1 表示成立/成功），
V 侧包成 `bool`。失败不抛错而是返回 `false`，编译器场景按“没有就跳过”处理，省掉
`!` 传播语法。`ls` 因 FFI 不映射 `[]string`，由 shim 返回换行拼接的名字串、V 侧
`split('\n')` 后再 `sort()`，构建顺序因此与文件系统枚举顺序无关；`join_path` 把
`\` 归一到 `/`，让拼接结果与 `dir()` 的归一化结果可比较。就地排序仍用内建
`sort()`/`sorted()`（`[]int`、`[]string`、`f32/f64`），`arrays.sorted_*` 只是拷贝的
显式入口——本子集的调用点还不支持 `mut` 实参，带比较器的泛型排序留待需要时再加。

### 切片

```v
a := [10, 20, 30, 40]
s := a[1..3]     // [20, 30]
p := a[..2]      // [10, 20]
q := a[2..]      // [30, 40]
```

- 切片是**副本**，不是共享视图；修改切片不会改原数组。
- 字符串切片按 UTF-8 字节下标，返回新字符串。
- 越界、`end < start` 或负下标是运行期错误。

### for-in

```v
for x in arr { }       // x 是元素
for i, x in arr { }    // i 是下标，x 是元素
for k in m { }         // k 是键
for k, v in m { }      // k 是键，v 是值
for c in 'abc' { }     // c 是单字节字符串
for i, c in 'abc' { }  // i 是字节下标
```

- 数组与字符串的索引是 `int`。
- map 的单变量形式给键，双变量形式给键和值。
- `break` / `continue` 与普通 `for` 一致。

### 结构体字段修饰与嵌入

```v
pub struct User {
	id int        // 私有、不可变
mut:
	name string   // 私有、可变
pub:
	code int      // 公有、只读
pub mut:
	age int       // 公有、可变
	Person        // 匿名嵌入字段
}
```

- 字段默认私有且不可变；`mut:`、`pub:`、`pub mut:` 分组修饰作用于后续字段，直到
  下一个修饰块。内联写法 `mut b int`、`pub c int`、`pub mut d int` 只覆盖当前字段，
  可与分组混用。未实现 `__global` 字段。
- 同一模块内可读写私有字段；跨模块读私有字段报
  `field ... is private to module ...`，写 `pub` 只读字段报
  `cannot assign to immutable field ...`，`pub mut` 字段可写。结构体字面量可以按名
  初始化任意字段，只有赋值目标才检查可变性。
- 裸类型名单独占一行表示嵌入字段，例如 `Person` 实际存储为名为 `Person`、类型为
  `Person` 的普通字段。访问 `u.name` 时若 `User` 没有直接 `name`，递归进入嵌入字段，
  生成 `u.Person.name`；直接字段优先于嵌入字段。
- 方法提升：`u.label()` 在 `User` 没有 `label` 时沿嵌入路径找到 `Person.label()`；
  值、`mut` 和 `&S` 方法都支持提升。`mut`/`&S` 方法提升要求根变量和路径上每个字段
  均可变；值方法复制叶子结构体，`&S` 方法绑定路径上的叶子接收者。
- 嵌入字段仍受普通字段的可见性和可变性约束。结构体字面量仍写
  `Person: Person{...}`，不会把 `name:` 自动展开到外层 `User` 字面量。
- 嵌入必须独占一行；`&T` 嵌入报 `embedding `&T` is not supported`，嵌入环报
  `embedded struct cycle: A -> B -> A`，嵌入非 struct 类型报
  `embedded field ... is not a struct`。普通值递归字段（如 `next Node`）不是嵌入，
  仍按指针链生成。

### 结构体方法

```v
struct Point {
	x int
	y int
}

fn (p Point) sum() int {
	return p.x + p.y
}

fn (mut p Point) shift(dx int) {
	p.x = p.x + dx
}

fn main() {
	mut p := Point{x: 1, y: 2}
	println(p.sum())
	p.shift(10)
	println(p.sum())
}
```

- 声明形式为 `fn (p S) name(args) Ret { ... }`、`fn (mut p S) ...` 和
  `fn (p &S) ...`；接收者写在 `fn` 后的括号里；方法按 `(结构体, 方法名)` 独立存储，
  不与顶层函数重名冲突。
- 值接收者在方法内不可变；调用时传结构体副本，方法体不能改调用方的字段。副本是
  浅拷贝，数组/map 字段仍与调用方共享。
- `mut` 接收者直接操作原结构体，调用点必须是可赋值的变量、字段或下标，且根变量
  必须为 `mut`；不能对字面量或方法返回值调用 `mut` 方法。
- `&S` 指针接收者不复制接收者，可修改共享结构体；`p.value()` 与 `p.bump()` 均可
  作用于 `mut p`。
- 方法调用写作 `p.name(args)`，可链式使用返回值：`p.scaled(2).sum()`。接收者可以是
  变量、结构体字段、数组/切片元素或 map 值。
- 方法值写作 `f := p.name`。值接收者在绑定时复制，之后修改 `p` 不影响 `f`；
  `&S` 接收者绑定原对象，后续修改可见。`f(args)` 按方法签名检查参数和返回类型；
  `mut` 接收者的方法值会报 `cannot take a method value from mutable receiver method`。
- `pub fn (p S)` 可跨模块调用；非 `pub` 方法只能在声明模块内调用，跨模块报
  `method ... is private to module ...`。
- 方法可以调用同结构体的其他方法，也可以调用顶层函数。
- 限制：不支持同名多签名重载；接口方法见下一节。方法名 `push` / `len` 与现有内建成员语法
  冲突，暂不可用。赋值目标不是变量/字段/下标（如 `p.scaled(2).x = 9`）会报错。
  自动 `str/new/del` 可被同名显式方法覆盖，但不是多签名重载。结构体 `==` / `!=` /
  `<` / `<=` / `>` / `>=` 暂不支持，编译期报 `struct ... does not support ... comparison`，
  需要逐字段比较；字段级 `__global` 尚未实现。
- 解释器、Legacy AOT 和 `vgen` 遇到方法声明会显式失败：Legacy 报
  `struct methods are C-only; use the C backend`，其余端报语法/节点不支持，不会静默
  忽略方法。

### 接口

```v
interface Speaker {
	speak() string
}

struct Dog {
	name string
}

fn (d Dog) speak() string {
	return d.name
}

fn main() {
	mut s Speaker = Dog{name: 'dog'}
	println(s.speak())
}
```

- `interface Name { method(params) Ret ... }` 只声明方法集合，方法不带接收者；分号可省。
- 赋值、函数实参和 `return` 处会检查具体结构体是否实现接口：方法名、参数类型、返回
  类型必须完全一致，且方法必须是值接收者（不能是 `mut` / `&S`）。
- 接口变量的静态类型决定调用解析；C 生成器按 `Value.tag == 100 + sid` 分派到具体
  结构体方法，因此 `mut s Speaker = Dog{}` 可以重新赋值为另一个实现类型。
- 接口不能有零值；必须写初始化器。实现缺失报
  `struct S does not implement interface I`，调用接口不存在的方法报
  `interface I has no method ...`。
- 首批限制：接口方法只能是值接收者；接口暂不能作为结构体字段、数组元素或 map 值的
  静态类型；不支持接口到具体类型的下转。跨模块使用需 `pub interface`。

#### 自动方法：`.str()` / `.new()` / `.del()`

每个 `struct` 即使没有声明方法，也可以调用这三个方法。若存在同名显式方法，显式方法
优先；自动版本只作为缺失时的回退。

```v
struct Point {
	x int
	y int
}

fn main() {
	p := Point{x: 1, y: 2}
	println(p.str())     // Point{x: 1, y: 2}
	println(p)           // 同上，字符串上下文自动调用 .str()
	println('p=' + p)    // p=Point{x: 1, y: 2}

	q := Point.new()     // 字段全为零值
	println(q.str())     // Point{x: 0, y: 0}

	mut r := Point{x: 3, y: 4}
	r.del()              // 字段重置为零值
	println(r.str())     // Point{x: 0, y: 0}
}
```

- `.str()`：零参数，返回 `string`，默认格式为 `S{field: value, ...}`；空结构体输出
  `S{}`，空指针也回退为 `S{}`。字符串字段不加引号；数组/map 字段走 `v_to_str`
  （map 输出 `{key: value}`，数值键按数值、其余按键的字符串排序，再按值、槽位兜底）；
  嵌套结构体字段若定义了零参数、值接收者且返回 `string` 的显式 `str()` 就调用它，
  否则调用自动 `.str()`。隐式字符串转换只使用“值接收者、零参数、返回 `string`”的显式
  `str()`；其他签名的显式 `str()` 仍可用于 `p.str(...)`，但隐式转换会回退自动 helper。
- `.str()` 是三个自动方法里**唯一会被隐式触发**的：`println/print/eprintln` 的结构体
  参数、`str(p)` / `string(p)`、至少有一个字符串操作数的 `+`、声明为 `string` 的函数或
  方法实参、返回 `string` 的 `return`，以及写入 `string` 变量/字段/数组元素/map 键/
  map 值、结构体字面量 `string` 字段的赋值，都按静态类型调用 `p.str()`。`map[string]V`
  的键查找与 `in`、`[]string` 的 `.push()`、`read_file`/`write_file`/`append_file`
  的字符串参数也按目标类型转换。`println(p)` 因此不再
  输出 `<struct>`；数组、map 及嵌套容器中的结构体经运行期 `sid → formatter` 分派表
  格式化，同样输出 `S{...}`，显式 `str()` 保持优先。在显式 `str()` 内转换自身类型时
  强制使用自动 helper，避免递归。
- `.new()`：类型级 `S.new(...)` 存在显式 `new` 时调用显式方法（接收者是新建的零值
  对象，参数按显式方法检查），否则必须零参数并生成字段零值的新对象；实例级
  `p.new(...)` 同样显式优先，缺失时返回新的零值对象，原接收者只作为表达式求值保留
  副作用。
- `.del()`：零参数，接收者必须是 `mut` 根变量下的变量、字段或下标，返回 `void`。
  自动版本把每个字段重置为对应类型的零值（数组为空数组头，map 为空 map）；它**不**
  `free` 结构体本身，也不递归调用嵌套对象的 `.del()`，因为当前运行时没有所有权/GC，
  `Value` 可能共享底层对象。存在显式 `del()` 时走显式版本，显式版本同样要求
  `mut` 接收者。
- 诊断：自动 `str`/`new` 带参数报 `method ... expects 0 argument(s)`；对不可变接收者
  调用自动 `del` 报 `mut method ... requires a mutable receiver`。显式方法按普通方法
  规则检查参数、返回和接收者可变性。

## 无 Python 起步（C 种子）

- `bootstrap/stage1.c` 是 `vtcc.py --no-opt selfhost/codegen.v` 的输出（5,291,000 字节，
  SHA-256 `2DA67592ADD1…`），已入库；`build_selfhost.sh` / `build_selfhost.ps1`
  （`make bootstrap`）把它编成 `bin/vlang-stage1`，再让这台编译器编自己出 `bin/vlang`
  ——**第一次构建不再需要 Python**。
- 判据是不动点：每一步都用 `-c` 重算 C，与种子逐字节比较；种子平台中立
  （Windows 与 Linux 复算同一串字节），`.gitattributes` 用 `-text` 保护换行。
  CI 额外用 `vtcc.py` 复算一次（"C seed drift check"）防止改了 `selfhost/` 忘重生成。
- 语义检查已进自举件（第二步 S1/S2）：`selfhost/vsem` 是 `sem.py` 的 `Analyzer` 的 V 版本，
  由 `selfhost/codegen.v` 在 parse 之后调用，`x int = 'abc'`、未知函数、参数 arity/类型、
  不可变赋值、缺 return 等报 `vc: error: sem: ...` 并以 2 退出；覆盖不到的构造
  返回 unsupported 时按“不检查”继续生成。差分门禁 `make test-sem`（已进 CI）当前
  331 个语料 accept=213 / reject=116 / unsupported=0 / mismatch=2 / skipped=95，
  误拒为 0，2 条 mismatch 只是「同样拒绝、文案优先级不同」。
- 中端与缓存（第三步 S3）：`selfhost/viropt` 提供 `-O`/`--opt` 常量折叠（默认关，
  种子与不动点比对走默认路径），`selfhost/vcache` 提供默认开启的 SHA-256 内容寻址
  构建缓存（`--no-cache`/`--cache-dir`/`--cache-stats`/`--cache-clear`）。
  `-O` 对编译器自身只省千分之一量级，别把它当瘦身手段。
- 位置信息（第四步 S4）：`vparse.Node` 带 `pos`（源文件字节偏移，`-1` 为未知），
  自举件的语义诊断与 Python 侧同形 `<file>:<line>:<col>: vc: error: sem: ...`。
  打点在 `parse_stmt`/`parse_expr` 入口（节点位置 = 第一个 token），声明位置另记
  `Parser.dpos` 并在 `dump_program` 打点；`vsem` 在 `stmt()`/`fn_body()`/各声明循环
  入口快照位置，`fail_*` 时把快照存进 `err_pos`。
  差分：`tests/run_sem_diff_tests.py --check-pos` 比 line:col，116 条拒绝里
  `same=115 / diff=0 / quirk=1`。
- 产物选型（第五步 S5）：`--cc-opt <-O0|-O1|-O2|-O3|-Os|-g|-g0>` 把开关转给 C 编译器，
  `--release` 在未显式给 `--cc` 时改用 gcc 并加 `-O2`；缓存键含 `ccopt=` 段。
  实测 `fib(32)`：tcc 24,576 B / 409 ms，gcc `-O2` 96,334 B / 25.6 ms（快 16 倍、
  体积 3.9 倍）；分配密集负载（反复拼串）只快 11%，瓶颈不在代码生成。`-O` 常量折叠
  在任何一格都没有可测变化。编译器自身用 gcc -O2 编：3,458,090 B（tcc 版 7,649,280 B）、
  编 `selfhost/codegen.v` 24.87 s → 16.74 s，一次性构建 90.9 s。复跑
  `make bench-selfhost`。
- 发布构建（第六步 S6）：`build_selfhost.ps1 -Release` / `build_selfhost.sh --release`
  （`make bootstrap-release`）把上面的选型收成一条命令——有 gcc 就用 gcc、种子与自身
  都 `-O2`，三阶段逐字节 C 比较不变；CI 在免 Python 构建之后加跑一次并冒烟
  （`SKIP_RELEASE=1` 跳过）。Windows 实测产物 3,458,090 字节，三步全绿。
- 内存：`selfhost/codegen.v` 的 64 位自举峰值本就在 4 GB 量级（`vsem` 接入后还要多建
  一遍 AST dump），4 GB 机器会被 OOM kill，与 Python 驱动路径同一已知限制；
  脚本此时打印提示并以非 0 退出。

## 与旧端的关系

- 解释器 `bin/v001`、Legacy AOT `vcc-asm.sh`、`vgen` **不承诺**支持
  `map`、切片、`for-in`、结构体方法、字符串插值/方法、模块导入或 `sem.py` 的类型检查。
- 旧端遇到这些语法时应失败，而不是悄悄按另一种语义执行；共享子集仍由
  `make test` / `tests/run_tcc_tests.*` 保持四端一致。
- 当某个 `c-only` 特性稳定后，按“先规范、再四端实现、最后晋级矩阵”的顺序
  迁入共享子集。

## 诊断消息

`c-only` 的错误文案不在 Python 或 C 源码里写死：

- `sem.py` / `vtcc.py` / `modules.py` 引用 `messages.inc` 的 `sem_prefix`、
  `msg_sem_*`、`msg_c_*`、`msg_module_*`；改文案或翻译只动消息目录。
- C 运行时 `v_die()` 引用 `vlib/compiler/crt/messages.h` 的 `VMSG_*` 宏；
  `vtcc.py -o` 会把该头文件复制到生成 C 的目录。
- `run_c_only_tests.py` 在跑用例前检查目录键是否存在、是否残留内联文案、
  `VMSG_*` 是否全部有定义。
- 诊断统一带 `file:line:col:` 前缀：语句级错误用语句起始位置，声明错误用声明位置，
  模块加载失败回退到入口文件第 1 行。
- 未使用局部变量与未使用导入输出 `vc: warning: ...`；函数参数、方法接收者和
  `or` 的 `err` 不告警。`.out` 用例可在同名 `.warn` 中固定期望告警子串。

## 测试

| 套件 | 数量 | 说明 |
|------|------|------|
| `make test` | 201 | 基础 182（解释器、AOT、token/AST、功能、负例、vgen、平台、消息、版本、模块查找）+ conformance golden 19 |
| `make test-tcc` | 23 | C 产物与解释器逐项对比 |
| `make test-ir` | 7 | IR 折叠/传播/死分支/循环环境/`--no-opt` |
| `make test-c-only` | 354 | 177 个成功用例各跑优化开关（即 354 项检查）；Windows 上 354 项通过、0 项跳过（设了 `V_SQLITE_DLL` 后 sqlite 组不再走 `SKIP:` 分支），TCC 与 GCC 两份结果一致。`sqlite_basic`/`orm_crud`/`auth_session` 需要 `V_SQLITE_DLL` 指向 `third/sqlite3/sqlite3.dll`（该目录不入库），`net` 组 10 项经局域网地址实测通过 |
| `make test-safety` | 6 | 安全基线：数组/字符串下标、切片越界、除零必须 abort（退出码 2 + 目录文案）；map 缺键读零值、64 位整数按补码回绕必须有确定输出 |
| `make test-modules` | 83 | 32 个模块成功用例在优化开/关下运行；19 个加载/可见性/`v.mod`/FFI 诊断；四条工具链均 83/83 |
| `make test-lexer` | 509 | `selfhost/lex.v` 对拍 `front.py`：全仓库 509 个 `.v` 的 token 流（kind/line/pos/digits/val）逐行一致 |
| `make test-ast` | 484 + 25 | `selfhost/parse.v` 对拍 `front.py`：同一批 `.v` 的 AST 树（tag/文本/子节点）逐行一致，484 例通过；25 个诊断夹具两侧同时拒绝即算通过 |
| `make test-cgen` | 234 | `selfhost/codegen.v` 对拍 `vtcc.py --no-opt`：234 个 `.v` 的 C 源码逐字节一致，0 差异、0 个 `unsupported`，Python 拒绝的 221 个诊断/模块夹具跳过 |
| `make test-selfhost` | 236 + 2 | F4/F5：Python 引导 stage1，stage1→stage2→stage3 三段 C 逐字节相同；`bin/vlang`（stage2）重跑同一语料 236 个成功用例全部一致，`hello`/`fib` 两个可执行文件运行输出与 Python 路径相同 |
| `make test-compile` | 37 | `bin/vlang` 的一步编译命令行契约：默认命名、`-o`（含空格路径）、`-c`/`-k`、中间文件清理、与 Python 的 C 和裁剪 `funcs.c` 逐字节对拍、产物字节数、模块工程、解析错误退出码 3、参数错误 2、`-v`；S5 起另加 `--cc-opt` 白名单、开关确实到达 C 编译器、产物可运行、`-O0`/`-O2` 缓存不串味 |
| `make test-size` | 2 | 产物体积门禁：`hello` 22,016 字节、`fib` 25,600 字节（Windows TCC）记入 `tests/size_baseline.json`，超基线 2% 或超硬上限（48 KB / 64 KB）即失败 |
| `make test-cache` | 21 | 编译缓存矩阵：冷/热命中、删除产物后命中可复原、`touch` 不失效、改源/改模块/往模块目录加文件/换标志/换 cwd/换路径写法全部失效、`--no-cache`、`--keep-c`、`VLANG_NO_CACHE`、告警重放、目录参与键、条目损坏按未命中、`vtcc` 层 C 缓存、`--stats`/`--clear` |
| `make test-conformance` | 19 | 官方 V 0.5.2 对照；`--golden-only` 无官方 V 门禁，`--official-v` 实时差分 |
| `make test-vcmd` | 15 | `v new` / `v run` / `v build`：脚手架 6 个文件与占位替换、重名/非法名/缺名/非项目目录的退出码与文案、`build` 产物、`run` 真实起服务并探活 `/healthz` 与 `/`、`-port` 不被当成目录、`vcc.py` 转发入口。工作目录建在 `.build/vcmd_tests/` |
| `make bench-http` | — | 不是门禁：HTTP 压测（board release、8 并发、2000 请求混合免认证路由），打印 QPS 与 p50/p90/p99，可用 `--json` 落盘。Windows 2,083 QPS / p99 12.14 ms，Linux 2,285 QPS / p99 6.53 ms，数据见 `docs/perf.md` |
| `make soak` | — | 不是门禁：60 秒 soak，按失败率与常驻内存增长率判定 PASS/FAIL；24h 用 `python tests/soak_http.py --duration 86400`。0.6.0 起内存门槛已达标：Linux 1,800 s / 12,000 请求 0.00%、Windows 1,200 s −24%，见 `docs/perf.md` |


当前总回归：`182 + 23 + 7 + 354 + 83 + 19 + 6 = 674` 项（`net` 组已按上文改用
`VLANG_TEST_HOST` 复跑；本轮设了 `V_SQLITE_DLL`，354 项全过、0 跳过）；另有 2 个 Web
端到端示例（`contacts`、`board`；`python tests/run_web_example.py` 各构建一次、走真 socket
与真 SQLite，和 `main.out` 逐行对拍，不计入 674）；`tests/` 下共 404 个 `.v` 文件。
本轮同时复跑差分套件：词法 520/520（全仓库 520 个 `.v`）、AST 495 + 25、C 生成 236/236、
语义 354 例错配 2（历史两条 `examples/compiler/*` 文案差异，`--max-mismatch 2` 门禁内；
位置 same=115 diff=0）、自举 F4 236 例 + F5 双不动点。
`bin/vlang.exe` 7,666,688 字节（TCC，2026-12-20 由 C 种子重建，双不动点）；
C 种子 5,292,748 字节 / `D5F5BA302509…`。
`make test-cache` 的 21 项是缓存自检（每个用例用自己的 `VLANG_CACHE_DIR`），
不计入 674（本轮 21/21 通过）；体积门禁 `hello` 23,040 / `fib` 26,624 字节，与基线一致。
共享前端抽取后 Legacy AOT 独立复跑 25/25；WSL 基础套件在比较前统一去除 CRLF
后 20/20；Linux IR 在 `TCC=gcc` 下 7/7。
v0.5.0 收口在 Windows TCC（0.9.27，32 位）与 GCC 上把 15 个套件全部跑了一遍：
C-only 320 项检查里 TCC 与 GCC 都是 316 通过、4 项自证跳过、0 失败
（词法器 450/450、AST 425+25、C 生成差分 212/212 零 `unsupported`、模块 83/83、
安全 6/6、IR 7/7、缓存 21/21、版本 4/4、模块查找 5/5、自举驱动 19/19、
conformance 19/19、体积门禁 22,016 / 25,600 字节）。
Linux 侧（4 GB 云主机，TCC 0.9.27 由 `scripts/setup_tools.py` 从源码自建 + gcc 13）
同一批改动复跑：C-only 在 TCC 与 GCC 下都是 **318 通过、2 跳过、0 失败**，
模块 83/83、安全 6/6、IR 7/7、缓存 21/21、conformance 19/19、词法器 450/450、
AST 425+25 一致；C 生成差分 211/212，唯一失败是 `selfhost/codegen.v` 自生成时
被 4 GB cgroup 以 SIGKILL 终止（v0.4.0 基线在同一点同样 OOM，属 64 位内存下限，
不是本版回归；32 位 TCC 产物在 2 GB 内可完成）。
Linux 复跑额外暴露并修掉 7 个 Windows 单侧看不见的缺陷，见 `CHANGELOG.md` 的
`### Fixed` 与本文件末段。
v0.5.1（S7）把 S1–S6 的自举基建在**四格**上重跑：Windows × {tcc, gcc} 与
Linux × {tcc, gcc}，同一份代码、同一套命令。两格的判定一致，差异只出现在
"逐字节相等"这类只有 tcc 才成立的检查上：C-only 316/4（Linux 318/2）、模块 83/83、
sem diff 331 例错配 2、C 生成差分 212/212、selfhost 驱动 37/37、缓存 21/21；
Windows 另跑三个 PowerShell 套件（20/20、11/11、23/23）。Linux 那两格的
F4/F5、种子漂移与免 Python 自举**跑不完**：编 `selfhost/codegen.v` 时
`vlang-stage1` 的 RSS 到 3.65 GB 就被 4 GB cgroup 杀掉（`exit -9`），容器内
`swapon` 被拒、`memory.max` 只读——这是内存下限而不是判定差异，`scripts/ci_linux.sh`
为此加了 `SKIP_HEAVY=1`。四格复跑逼出四个测试基建缺陷（vlex 关键词表漏 `struct`、
体积门禁在非 tcc 下拿 gcc 产物比 tcc 基线、`size_matches_vcc` 对 gcc 的 PE 时间戳
过严、缓存套件被系统临时目录上层的 `v.mod` 毒化），均见 `CHANGELOG.md`。
注意 `net` 组默认连 `127.0.0.1`：本机 2026-12-14 出现过"监听已建立但对端 SYN 收不到"
的回环故障。当天用三段对照把它钉死为**环境**问题而不是运行时问题：同一台机上
V 客户端连 Python 服务端成功、Python 客户端连 V 服务端超时、V 客户端连 V 服务端
也超时；而**不经 V、纯 gcc 编的 C 监听程序在 `127.0.0.1` 上同样收不到连接**；
把服务端改绑 `0.0.0.0` 后从局域网地址（`192.168.1.128`）连接一切正常。
为此四个碰套接字的用例（`tcp_echo`、`tcp_echo100`、`http_client`、`udp_roundtrip`）
改成读环境变量 `VLANG_TEST_HOST`：不设就是原来的 `127.0.0.1`，设了就连那个地址、
服务端改绑 `0.0.0.0`，断言只看端口不看地址，期望输出与主机无关。
本机用 `VLANG_TEST_HOST=192.168.1.128` 复跑：TCP 与 HTTP 的 10 项全部通过，
只剩 `udp_roundtrip` 跳过——绑 0.0.0.0 后发给本机局域网地址的**首个数据报**根本不到，
重发一次仍不到，用例自己打印 `SKIP: inbound UDP datagrams are dropped`。
所以该组在本机默认配置下仍表现为卡死而不是失败，换机或重启后再复跑。
2026-12-14 晚又把这台机上的回环故障查深一层，结论是它比"网络不通"更窄：
**只有 python.exe 例外**。同一台机上 `powershell` 的 `TcpListener`、纯 C（w64devkit
gcc，只 Winsock）编的监听程序，只要 `bind` 的是 `127.0.0.1`，客户端（Python 或 V）
一律 `connect` 超时，监听侧也从不出现 `SynReceived`；改成绑 `0.0.0.0` 立刻可从
`127.0.0.1` 和局域网地址连上；`SO_REUSEADDR`、`SO_EXCLUSIVEADDRUSE`、
`WSA_FLAG_OVERLAPPED`、把 exe 搬到别的目录、换成 WMI 起进程都不改变结果。同时
`ping 127.0.0.1` 报 General failure，`Get-NetRoute` 的 127.0.0.0/8 路由正常，
当前账号不是管理员，机上有腾讯电脑管家系统防护与 Windows Defender，防火墙里还有
沙箱自建的 `codex_sandbox_offline_block_loopback_tcp/udp` 出站 block 规则。因此判定为
**主机侧安全/过滤策略**（按进程白名单放行回环监听），不是运行时缺陷；需要管理员权限
才能继续验证（加一条入站 Allow 规则或暂停第三方网络防护）。工程上的结论已固化成上面
`VLANG_TEST_HOST` 的用法：这台机跑 `net` 组必须设它，构建产物里的服务端一律绑
`0.0.0.0`，不要再绑 `127.0.0.1`。
本轮非网络 300 项、词法器/AST/C 生成差分、模块、安全、IR、
缓存、版本、查找、conformance、自举驱动、体积门禁均为实测。
`make test-lexer`（F1 词法器差分）不在上面 674 项内：它把 `selfhost/lex.v` 与
`tests/dump_tokens.py` 的输出逐行比对，覆盖全仓库 509 个 `.v`（0.4.0 时四条工具链均 428/428；
新增 UDP 用例后 Windows 为 429/429，再加求值顺序用例为 430/430，HTTP 用例后为 434/434，
crypto 三个模块与一个用例后为 438/438，i18n 两个模块、一个用例与一个示例后为 442/442，
HTTP 服务端模块、纯函数用例与示例后为 445/445，P4-8 的 panic/结构化日志/JSON 1000 条
等五个用例后为 450/450，P5 六项后为 494/494，P5 第七项 `task` 后为 498/498，
P5 第八项 `config` 的模块、用例与示例后为 509/509）。
`make test-ast`（F2 AST dump 差分）同理不计入 674：`selfhost/parse.v` 与
`tests/dump_ast.py` 的树形输出逐行比对同一批 `.v`（0.4.0 时 428 个），484 例一致、25 例是
两侧都拒绝的诊断夹具，Windows TCC/GCC 与 Linux 均 0 差异（只比结构不比位置：dump
本身不输出 `pos`，位置由 `make test-sem --check-pos` 单独比，见上）。
`make test-cgen`（F3 C 代码生成差分）同样不在 674 内：`selfhost/codegen.v` 用本
子集重写 `vtcc.py` 的 `CGen`，`tests/run_cgen_diff_tests.py` 以 `--no-opt` 生成
参考 C 源码再逐字节比对，F3-6 收官后 200 个文件全部一致、0 个 `unsupported`
（新增 UDP 用例后 201 个，再加固求值顺序后 202 个，加上 HTTP 两个用例为 204 个，再加 crypto 用例为 205 个、i18n 用例与示例为 207 个，HTTP 服务端用例与示例为 209 个，P4-8 的 panic/日志/JSON 用例后为 212 个，P5 六项（veb/tmpl/static/ops/orm/auth）后为 225 个，P5 第七项 `task` 的用例与示例后为 229 个，P5 第八项 `config` 的用例与示例后为 234 个）；
`selfhost/codegen.v` 在 `--no-opt` 下生成的 C 与 Python 侧产物哈希相同，说明
V 版生成器已经能生成自己。语料里再出现未覆盖构造时仍会打
`codegen: unsupported ...` 并以 4 退出，驱动把它计成覆盖缺口而不是通过，
Python 自己拒绝的 211 个诊断/模块夹具直接跳过。解析器同时抽成
`selfhost/vparse`，`selfhost/parse.v` 退化成 30 行 CLI。
`make test-selfhost`（F4 + F5）把这条链推到"编译器真的能编自己"：Python 侧产出
`stage1.c`，stage1 编出 `stage2.c`，stage2 编出 `stage3.c`，三段逐字节相同
（不动点，2026-12-10 实测）；stage2 落盘成 `bin/vlang`，再用它把同一批语料
重跑一遍，212 个成功用例的 C 与 Python 侧完全一致，`hello`/`fib` 编出的可执行
文件运行输出也逐字节相同。
`make test-compile` 从另一头看同一个二进制：`bin/vlang hello.v` 直接出可执行
文件，产物与 `vcc.py` 路径字节数相同（运行时按可达性裁过），`-c` 出的 C 与
`vtcc.py --no-opt` 逐字节相同，共 37 项（含 `--cc-opt` 转发与缓存分离）。
`make test-size` 是体积门禁：`examples/basics/hello.v` 与 `fib.v` 经默认 TCC
后端编出的可执行文件大小写进 `tests/size_baseline.json`（Windows:
22,016 / 25,600 字节为 v0.3.1 时的基线，0.6.0 的 arena 改动后为
23,040 / 26,624 字节；v0.3.1 的运行时裁剪已把 hello 从 43 KB 降到 22 KB），
超过基线 2% 或超过硬上限（48 KB / 64 KB）即失败；Linux 没有基线时按硬上限判定，
`--update` 才有意刷新基线。
`make test-cache` 自检编译缓存：`vlib/compiler/vcache.py` 的内容键覆盖编译器源码、
消息目录、C 运行时、入口文件字节与路径写法、cwd、构建标志与 C 编译器身份，条目另存
本次读过的文件与所在目录摘要并在命中前逐个复核。实测 Windows TCC 0.9.27：`hello`
162 → 67 ms、`selfhost/codegen.v` 879 → 97 ms（97 ms 是 Python 启动 + 前端导入的地板），
40 个 `tests/c_only` 语料 102 → 93 ms/个；整套 `run_cgen_diff_tests.py` 基本不变
（61.6 s → 64.8 s），因为那部分时间花在自举出的 `bin/vlang` 上。设计说明见
`docs/build-cache.md`。
基准测试由 `tests/run_benchmarks.py` 单独运行，不计入回归门禁；`baseline.json`
记录一次 Windows TCC/GCC 快照。`tests/run_version_tests.py` 验证 `vlang -v`、
`vlang --version` 与 `vcc -v` 都输出同一个 `vlang 0.6.0`，并拒绝多余的版本参数。
`tests/run_module_lookup_tests.py` 用临时目录验证 `vlib`、当前目录、项目根三级
优先级，以及 `modules/` 兼容回退和缺失模块的搜索根提示。
`tests/run_conformance_tests.py` 对 `tests/conformance/cases/` 做官方 V 0.5.2
差分：有官方 V 时先校验 golden 未过期，再比较 vlang 的 stdout 逻辑行与退出码；
`--golden-only` 只对提交的 `.out` 跑 vlang，供无官方 V 的 CI 使用；`--cc gcc`
可显式指定 Linux 系统 GCC。当前 19 例，
覆盖最小入口、算术、控制流、字符串、数组、结构体、方法、enum、defer、`!T` 结果、
接口、嵌套容器、共享前端 lexer/parser 语法，以及签名/赋值/接口/可选类型收窄、sum type
与泛型函数、泛型结构体、函数值与闭包、`$if T is` 编译期类型分派；
已知语法分歧见 `tests/conformance/README.md`。

C-only 用例按类型分组在 `tests/c_only/`：`arrays/`、`containers/`、`strings/`、
`declarations/`、`control_flow/`、`methods/` 存放成功用例，`diagnostics/` 存放
`diag_*.err` / `err_*.err` 诊断夹具；`run_c_only_tests.py` 递归扫描各分组。
`containers/containers.v` 覆盖 map/切片/数组与 map `for-in`、
`delete`/`keys()`/`values()`，`containers/typed.v` 覆盖结构体容器字段、类型化零值声明和字符串 `for-in`，`methods/methods.v` 覆盖
值/`mut` 接收者、方法链式调用、字段/数组元素/map 值接收者，`methods/auto_methods.v` 覆盖
显式 `str` 覆盖、嵌套自动 `str`、类型级/实例级 `new`、自动 `del` 清零与显式覆盖，
`arrays/arrays.v` 覆盖 `[]T{}`/`<<`/固定数组/嵌套固定数组/`sort()`/`sorted()`/移位；
`strings/strings.v` 覆盖 `$name`/`$obj.field`/`${expr}`/`\$`、原始字符串与 11 个字符串方法的成功路径和边界；
`declarations/decl_enums.v` 覆盖 enum 打印/`str`/`int`/零值/比较/结构体字段/map 键/数组/`for-in`，
`declarations/decl_consts.v` 覆盖常量依赖、字符串拼接、数组/map/结构体/enum 常量与插值，
`declarations/decl_types.v` 覆盖标量/struct/数组/map/enum 别名、别名字段、参数与返回类型、
别名的 struct 方法；`declarations/field_modifiers.v` 覆盖分组与内联字段修饰、
`declarations/embed_fields.v` 覆盖两级嵌入、字段提升、值/`mut`/`&S` 方法提升与路径赋值；
`control_flow/defer_assert.v` 覆盖顶层 defer 的 LIFO、返回值先求值、自然
结束与显式 return 路径，以及 assert 成功路径；`control_flow/optionals.v` 覆盖
`?int` / `!int` 返回、`error('msg')`、`?` / `!` 传播与单表达式 `or {}` 的成功/失败
分支，`diag_opt_*.v/.err` 锁定可选参数/字段、传播前缀、回退类型与普通函数返回
错误；`generics/generic_infer.v`、`generic_explicit.v`、`generic_struct.v`、
`generic_chain.v` 覆盖推断/显式实参/复合类型/泛型调泛型；
`generics/struct_generic.v` 覆盖 `Pair[int]`/`Pair[string]` 字面量、位置式、零值、
嵌套 `Box[T]`、`[]Pair[int]` 与 `map[string]Pair[int]`，`struct_generic_method.v`
覆盖 `Stack[T]` 的 `push`/`size`/`top` 与 `new_stack[T]`；`generics/diag_generic_*.v/.err`
锁定实参个数、推断失败、实参冲突、非泛型名与类型参数重复、泛型体内零值声明，
`diag_struct_arity/unknown/field_type` 锁定泛型结构体的实参个数、未知泛型与字段类型；
`generics/ctif_*.v` 覆盖 `$if T is`：`ctif_dispatch.v`（int/string/`[]int`/struct/`$else`
五路分派）、`ctif_chain.v`（`$else $if` 链 + 显式类型实参）、`ctif_multi_param.v`
（两个类型参数的嵌套 `$if`）、`ctif_struct_method.v`（泛型结构体方法内分派与只在命中分支
里做的运算）、`ctif_nested.v`（`for-in` 与 `if` 体内分派）、`ctif_interface.v`
（`$if T is Shape` 接口实现匹配）、`ctif_constraint.v`（不同分支用不同运算符/方法），
`diag_ctif_context.v/.err` 锁定非泛型函数里使用 `$if T is` 的报错；
`diag_*.v/.err` 锁定语义诊断文本。
`closures/` 覆盖函数值与闭包：`fn_value.v`（具名函数作值、函数类型参数、结构体字段、
数组元素、可变函数值变量与 `f(2, 3)`、`println(f)` 的 `fn (int, int) int` 形态）、
`fn_type_alias.v`（`type IntFn = fn () int` 作参数/字段/`[]IntFn` 元素、lambda 形参为别名）、
`closure_capture.v`（显式捕获、按值快照、返回闭包、嵌套闭包）、`closure_lambda.v`
（匿名函数、立即调用、`fn ()` 无返回与打印）、`closure_loop.v`（循环内逐次捕获
`fn [k]`）、`closure_extension.v`（本子集超集：隐式捕获列表与 `fn` 类型零值声明）；
`diag_capture_missing/unknown/immutable`、`diag_fn_arity/arg`、`diag_not_callable`
锁定捕获列表漏写/未知变量/改写捕获变量与函数值调用错误。
`returns/` 覆盖多返回值：`multi_return.v`（两值/三值、`_` 丢弃、`a, b = f()`
重赋值、循环内声明）、`multi_return_struct.v`（返回结构体 + int、`defer` 与
多返回值共存）；`diag_single_assign/arity/return_count/type/main/method/generic/value/decl/reassign`
锁定单值接收、名字个数、`return` 个数与类型、`main`、方法、泛型函数、作值与非多值调用。
`defaults/` 覆盖默认参数：常量默认值、`base * 2` 这类常量表达式、`bool` 默认、
`greet` 的三级省略组合、可变方法 `(mut c Counter) add(delta int = 1)` 的 `c.add()`；
`variadic/` 覆盖可变参数：零个/一个/多个实参、`nums...` 展开、
`for i, part in parts` 遍历与 `first_or` 的空参回退。
`diag_default_order/param/generic/value`、`diag_variadic_last`、
`diag_spread_nonvariadic/not_array`、`diag_arity_min` 锁定默认值尾随、
默认值引用参数、泛型拒绝、作值拒绝、可变参数位置、展开目标与最小 arity 文案。
`unsafe/unsafe.v` 覆盖分配器与裸内存：`runtime.alloc` 与 `store_i64`/`load_i64`、
`store_u8`/`load_u8`、`runtime.str_ptr` 读字符串字节、`runtime.copy`、
`stats()` 计数递增、`use_arena`/`arena_bytes`/`drop_arena` 与 arena 下的切片增长，
以及 `unsafe { }` 内的指针↔整数互转与指针相等比较；
`diag_unsafe_ptr`（块外 `voidptr(...)`）、`diag_unsafe_int`（块外 `i64(p)`）、
`diag_unsafe_operand`（`voidptr('x')` 类型不符）锁定三处诊断文案。

模块用例在 `tests/modules/<case>/`：成功用例以 `main.v` 为入口、`expect.out` 比对
stdout，覆盖默认别名、`as` 别名、带点模块名、`v.mod` 多文件主模块、模块方法/自动
`str`、限定类型数组、跨文件结构体、传递导入、零值结构体、`pub const/type/enum` 与
`module_fields` 的跨模块字段可见性/嵌入/方法提升、`module_sum` 的跨模块 sum type
与 `module_generic` 的 `pub fn` 泛型推断/显式实例化、`module_generic_struct` 的跨模块
`pub struct Pair[T]`/`Stack[T]` 与泛型方法、`module_fn_value` 的跨模块 `pub fn` 作值
（`f := shapes.double`、`apply(shapes.double, 5)`、`[]fn` 数组元素调用）、
`module_ctif` 的跨模块 `$if T is`（模块内 `$if T is Point` 由 resolver 限定成
`kit.Point`，`first_or[T]` 只在 string 实例里用 `+`）；新增 `vlib_math` / `vlib_strings` /
`vlib_arrays` / `vlib_os` 四个标准库用例、`vlib_os_fs` / `vlib_strings_builder` /
`vlib_arrays_sort` 三个 E2 用例、`default_variadic`（跨模块 `pub fn tag(name string, sep string = sep_default)`
的常量默认值、`total(base int, xs ...int)` 的展开、`pub fn (mut s Shelf) stock(n int = 1)`
的方法默认值）和 `ffi_math` 直接 FFI 用例；`runtime_alloc` 覆盖跨模块使用
`vlib/runtime`（`struct` 里存 `voidptr` 字段、方法内经 `runtime.load_i64` 读回、
`stats()` 计数与 arena 段），是 E3 的模块侧回归；失败用例用 `expect.err`
锁定循环导入、缺失/空模块、混合模块名、重复别名、私有函数/结构体/常量/enum、私有字段、
只读 `pub` 字段写入、入口模块、
重复声明、`v.mod` 缺失/空名、未导入类型与非法 FFI 类型/`#include`。`tests/run_module_tests.py` 对成功用例跑
优化开/关两种生成模式，并分别用 TCC/GCC 编译执行。






