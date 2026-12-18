# vlib — 最小标准库

这是 vlang 编译器自带的标准库根目录，查找优先级高于当前目录与项目根：
`vlib/<module>/*.v` → 当前目录 `<module>/*.v` → 项目根 `<module>/*.v`。
因此项目内不能再用同名模块覆盖这里的 `math`、`os`、`strings`、`arrays`；
需要自定义时请改名（测试里的本地 `math` 已改为 `vmath`）。

当前只覆盖不依赖泛型的第一批 API；容器函数按具体元素类型提供。

| 模块 | API | 实现 |
|------|-----|------|
| `math` | `pi`、`abs(f64)`、`abs_int(int)`、`min/max(int,int)`、`sqrt/pow/floor/ceil(f64)` | 纯 V + `fn C.sqrt/pow/floor/ceil` |
| `os` | `args()`、`getenv(key)`、`exit(code)`、`temp_dir()`、`read_file(path)`、`write_file(path,text)`；`exists/is_dir/is_file`、`mkdir/mkdir_all/rmdir/rm/rename`、`ls(path)`、`getwd()`；路径 `join_path/dir/base/ext` | 内建 `argc/arg` + `fn C.*` + C shim（`_mkdir`/`_findfirst` 与 `dirent`） |
| `strings` | `repeat`、`join([]string,sep)`、`contains`、`starts_with`、`ends_with`、`index_of`、`trim_space`、`to_upper`、`to_lower`、`split`、`replace`；`Builder`（`new_builder`/`write_string`/`writeln`/`str`/`total`） | 组合现有字符串方法 |
| `arrays` | `sum/min/max/contains/index_of/reverse`（`[]int`）、`sorted_strings`/`sorted_ints`（拷贝排序） | 纯 V；就地排序走内建 `sort()` |
| `runtime` | `alloc(size)`、`free(p)`、`stats() (int, int)`、`use_arena(block)`、`drop_arena()`、`arena_bytes()`、`scope_begin(block)`/`scope_end()`/`arena_live()`/`arena_depth()`、`use_threadsafe_alloc()`、`threadsafe_alloc_on()`、`load_i64/store_i64`、`load_u8/store_u8`、`copy(dst, src, n)`、`str_ptr(s)` | `fn C.v_alloc` 等运行时钩子（`VAllocator` vtable + arena + 加锁分配器） |
| `sync` | `Mutex`（`lock/try_lock/unlock/free`）、`Cond`（`wait(m)/signal/broadcast/free`）、`WaitGroup`（`add/done/wait/free`）、`Counter`（`add/load/store/free`）、`Chan`（`new_chan/send/try_send/recv/try_recv/last/len/closed/close/free`） | `fn C.v_mutex_* / v_cond_* / v_wg_* / v_counter_* / v_chan_*`；Windows 用 `CRITICAL_SECTION` + 事件对象，POSIX 用 pthread |
| `thread` | `spawn(fn ()) Thread`、`join()`、`id()`、`sleep(ms)` | `fn C.v_thread_*`，函数值以 `i64` 位模式过桥 |
| `time` | `now_ms()`、`unix()`、`mono_ms()`、`elapsed_ms(start)`、`sleep_ms(n)` | `fn C.v_time_*`；Windows 用 `QueryPerformanceCounter`，POSIX 用 `clock_gettime` |
| `net` | `listen/connect/accept`、`TcpConn`（`ok/err/write/read_line/read_upto/set_timeout/close`）、`udp_bind`、`UdpSocket`（`ok/err/local_port/send_to/recv_from/peer/set_timeout/close`）、`resolve`、`error_text` | `fn C.v_net_*`；Windows 手写 winsock 声明 + `-lws2_32`；UDP 句柄是“套接字 + 上一次发送方”记录，`peer()` 读它 |
| `sqlite` | `open/open_lib`、`Db`（`ok/exec/query_int/query_text/has_row/prepare/changes/last_id/error/close`）、`Stmt`（`ok/bind_text/bind_int/bind_null/step/reset/cols/col_type/col_int/col_text/col_null/finalize`） | 运行时动态加载（`LoadLibraryA`/`dlopen`），链接期不依赖 sqlite3；预处理语句的函数指针按“可选”处理，缺了也不会在 `open` 阶段失败 |
| `json` | `parse(text) (Value, string)`、`Value`（`kind_name/is_null/as_bool/as_int/as_float/as_string/len/at/get/has/keys/str/push/set`）、构造 `nullv/of_bool/of_int/of_float/of_string/array_of/empty_array/empty_object`、`encode` | 纯 V + `strings.byte_at/from_codepoint`；UTF-8 助手在 `crt/funcs.c` |
| `flag` | `new_flagset`、`bool_flag/int_flag/string_flag`、`parse(argv)`/`parse_os_args`、`get_bool/get_int/get_string`、`is_set/args/help_requested/error`、`usage_text`、`parse_int/parse_bool` | 纯 V；不反射，按名字查表 |
| `log` | `new_logger(prefix)`、`Logger`（`debug/info/warn/error/enabled/set_level/set_prefix/set_timestamps/set_stderr/set_utc_offset`）、`line_at/line`、`timestamp_text/timestamp_now/civil_from_days`、`level_name` | 纯 V；时间用 Hinnant civil_from_days，不依赖 localtime |
| `maps` | `keys_sorted_str/keys_sorted_int`、`has_key/has_key_int`、`get_or/get_or_int`、`clone_str/clone_int`、`merge_str/merge_int`、`sum_int`、`equal_str`、`pairs_str/pairs_text/from_pairs`、`values_sorted_int` | 纯 V（无泛型，按值类型提供） |
| `veb` | `new_app`、`get/post/put/patch/delete/add/add_with`、`use`、`group/ungroup`、`not_found/method_not_allowed`、`dispatch`、`Ctx`（`param/query_param/header/cookie/body` + `text/html/json/status/redirect`）、`run/serve_app/serve_one` | 建在 `net.http` 上的路由层；`dispatch` 是纯函数，脱网可测 |
| `tmpl` | `new_set`、`parse/parse_file`、`Set.add/add_file/names`、`find`、`render/render_with/render_named/render_layout`、`escape_html/value_text` | 解析一次、渲染多次；数据是 `json.Value`，入口全是自由函数（方法不支持多返回值） |
| `static` | `new_site`、`set_cache`、`set_index`、`handler`、`resolve/clean_rel`、`etag_for`、`matches_etag`、`cache_control/content_type` | 挂到 veb 的静态资源；ETag/304/缓存头；二进制正文显式 500，无 gzip/Range |
| `ops` | `health`、`ready`、`client_key`、`allow`（令牌桶纯函数）、`retry_after_sec`、`too_many`、`uptime_text`、`now_ms` | 探针 + 限流 + 429；配套 `net.http.Server.set_timeout/stop` 与 `veb.serve_app`，超时与优雅停止落在 socket 层 |
| `orm` | `new_model`（`add_pk/add_int/add_text/add_text_required/add_text_unique/add_text_default`）、`Row`/`Cell`、`create_table/insert/update/delete/find/all/find_eq_text/count/exists/search/search_page/count_search`、`begin/commit/rollback`、`new_migration`/`migrate`、`open_pool/open_pool_lib`/`Pool` | 建在 `sqlite` 预编译语句上；没有反射所以映射是显式列声明；值一律 `?` 绑定（注入免疫），`insert/update` 只写给了的列 |
| `auth` | `hash_password/hash_password_iter/verify_password/password_ok`、`new_sessions`/`init/create/find/destroy/sweep/count`/`from_request`、`new_csrf/csrf_ok/csrf_of/csrf_input`、`session_cookie/clear_cookie/with_cookie`、`new_cors/cors_allows/apply_cors/preflight`、`security_headers/no_store`、`safe_equal/is_token/client_ip` | 不 import `veb`（避免成环），只依赖 `net.http`/`sqlite`/`crypto.*`；会话存 `auth_sessions` 表（句柄拷贝共享连接）；没有 `mut` 形参，补头函数都是「Response 进出」 |
| `task` | `new_pool/new_pool_with_retry`、`start`、`submit/try_submit`、`pending/started_count/succeeded/failed/completed/outstanding`、`drain`、`stop/wait/close`；`no_retry/new_retry/delay_for`、`run_once/run_with_retry`、`Job = fn () bool` | 工作池 + 退避重试 + 优雅停止；不 import `veb`/`sqlite`；队列是 `sync.Chan`（只搬函数值位模式），统计是 `sync.Counter`；`close` 之后池不可再用 |
| `config` | `new_settings/new_settings_with`、`with_default/with_defaults/set`、`str/int_of/bool_of/has/origin/keys/missing/require/validate`、`load_file/load_file_if_exists/load_profile`、`profile_base/profile_env`、`parse_env_text/parse_env_line/parse_int/parse_bool/key_valid`、`gen_secret/load_or_create_secret/secret_ok/is_secret_key/redact/summary` | 启动时装配的只读快照（四层：`set` > 环境变量 > `.env` > 默认值，`origin` 报来源）；快照靠结构体字面量复制，**不能** `mut out := s` 改字段；`.env` 支持 `export`/引号/行内注释/CRLF/BOM；分环境叠 `app.env` + `app.<env>.env`；密钥走环境变量或密钥文件（幂等）|

约束：

- 所有用户可见错误文案必须放入 `vlib/compiler/messages.inc`，代码通过 `msg("key")`
  引用，禁止硬编码。
- `vlib` 模块只使用当前编译器已支持的语法：没有范围 `for-in`、`+=`；循环用
  三段 `for`，累加用 `x = x + y`。
- 参数默认值与可变参数可用（默认值必须是常量或常量表达式并尾随、可变参数必须最后且
  写元素类型）；但泛型函数/方法上不支持，`vlib` 的泛型封装不要依赖它们。
- `os.read_file`/`os.write_file` 通过 `crt/funcs.c` 的普通 C 字符串 shim 复用核心
  `read_file`/`write_file`，避免模块内同名函数递归到自身。
- 文件系统失败返回 `bool` 而不是 `!`：编译器场景按“没有就跳过”处理，省掉错误传播。
  `ls` 在 shim 里拼成换行分隔的字符串、V 侧切分并排序，因为 FFI 不映射 `[]string`。
- `runtime` 的 `voidptr` 形参在生成的 C 里是裸 `void*`，shim 签名必须写裸指针
  （`static void *v_str_ptr(const char *s)`），写成 `Value` 会与生成的 `extern` 原型冲突；
  指针只来自 `runtime.alloc` 与 `runtime.str_ptr`，`drop_arena()` 之后先前取到的指针失效。
- 新增模块必须同时补 `tests/modules/<case>/main.v` 与 `expect.out`，并在
  `docs/status.md`、`roadmap.md`、`CHANGELOG.md` 登记。
- `sync`/`thread` 的句柄类型按值拷贝即共享状态；起线程前必须先调
  `runtime.use_threadsafe_alloc()`，`Counter` 是锁实现（不是无锁），`Cond.wait`
  可能虚假唤醒。三条都写在 [docs/threads.md](../docs/threads.md)。
- `Chan` 的载荷是 64 位比特（整数/布尔/指针），容量至少为 1；字符串与容器不过通道。
  通道的唤醒一律用 `broadcast`，理由见 [docs/threads.md](../docs/threads.md)。
- `scope_begin`/`scope_end` 是 LIFO 的；作用域结束后里面的容器全部悬空。
  时间、socket、动态加载、SQLite、安全基线见 [docs/runtime.md](../docs/runtime.md)。
- `sqlite` 依赖运行时加载：没装库时 `ok()` 为 false 而不是链接失败；
  测试用 `SKIP:` 表达“这台机器没有”，由 `run_c_only_tests.py` 记跳过。
- `json` 的对象是“键数组 + 值数组”，不是 `map[string]Value`：模块解析器会把递归
  类型里的 `Value` 限定成 `json.Value`，map 值类型仍写裸 `Value`，两者被判成不同类型；
  并列数组还顺带保住了键的插入顺序，编码结果因此可复现。对象成员用
  `get/has/keys/set`，数组用 `len/at/push`；`Value` 是值类型，`push/set` 要 mut 接收者。
- `json` 暂不做结构体字段映射（没有运行期反射），字段名到键的对应等 `json2` 那批
  代码生成方案；错误文本同样来自 `vlib/json/messages.v`（走 `msg_*` 常量 + `fill`）。
- 数字按 `int`/`float` 两类保存，编码时 float 若打印成 `2` 会补 `.0`，保证输出是合法 JSON；
  嵌套深度上限 64，避免恶意输入打穿栈。
- `flag` 的语义与 Go 的 `flag` 包一致：`-x`/`--x`/`-x=v` 均可，需要值的 flag 也接受
  空格分隔的下一项；bool flag 不出值即真，`-v=false`/`-v=0` 显式关掉；`-h`/`--help`
  只置 `help_requested()`，打印帮助由调用方决定；`--` 之后全部进 `args()`。
  解析失败返回 false 并把文案放进 `error()`，全部来自 `vlib/flag/messages.v`。
- `log` 的时间戳默认按 UTC 渲染（`timestamp_text` 是纯函数，便于测试），需要本地时间用
  `set_utc_offset(28800)` 这类偏移；`line_at(level, msg, ts)` 是确定性入口，测试都用它，
  不要用带 `now` 的 `line()` 写期望；默认写 stdout，诊断可 `set_stderr(true)`。
- `maps` 没有泛型，字符串/整数两种值类型各有一套函数；入参 map 按值传入，返回新 map 的
  函数（`clone_*`/`merge_*`/`from_pairs`）不改动入参，键序一律用内建 `keys()`（已排序）。

FFI 细节与限制见 [docs/status.md](../docs/status.md) 的“C FFI”和
[docs/tcc-backend.md](../docs/tcc-backend.md) 的“C FFI 与 `vlib`”。