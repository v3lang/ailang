
# Changelog

本项目是 V 语言最小可用子集的实现，以 Linux ELF 与 Windows PE 为主目标，
并提供 BSD ELF / macOS Mach-O 实验目标；默认路径使用 C/TCC 与宿主 libc，
legacy 路径保持零 libc 依赖。当前发布版本为 0.6.0（P5 生产可用收口：请求级 arena 真正接到
HTTP 请求边界，结构体实例不再绕开 arena，**24h soak 的内存门槛（< 5%）实测达标**——
同一套 `bench_http.py`/`soak_http.py`，board 180 s / 2,400 请求从 14.4 MiB 到 14.2 MiB（−0.9%），
1,200 s / 24,000 请求在 10.6–15.2 MiB 的工作集噪声内无上行趋势，修复前同参数是 14.6 → 72.5 MiB；
`vlib` 共 20 个模块，含 `veb`/`tmpl`/`static`/`ops`/`sqlite`/`orm`/`auth`/`task`/`config`、
board 与 contacts 两个 E2E 示例、`v new`/`v run`/`v build`、单二进制部署）；
0.5.1 是自举基建矩阵复跑版本（Windows/Linux ×
tcc/gcc 四格全跑一遍，修掉词法器关键词表、体积门禁与 gcc 产物比对三处可复现性问题；
语言与标准库内容仍是 0.5.0 的 P4 收口：JSON 值树、TCP/UDP、
HTTP 客户端与服务端、`json`/`maps`/`flag`/`log`/`crypto`/`i18n` 标准库、结构化日志与
请求 ID、`panic` 内建、JSON 1000 条往返用例与标准库公开 API 文档，`vlib` 共 17 个模块）；
0.4.0 是自举闭环 + 编译缓存版本（F4 用自编译产物跑通语料、F5 三阶段 C 逐字节相同即编译器已是自身不动点、
产物体积进 CI 门禁、新增内容寻址编译缓存把 `hello` 从 162 ms 压到 67 ms、
`selfhost/codegen.v` 从 879 ms 压到 97 ms；运行时拆多翻译单元一项经实测否决）；
0.3.1 是自举前置收口版本（多返回值、
默认/可变参数、`os` 文件系统与 `strings.Builder`/排序、分配器抽象与最小 `unsafe`、
运行时按可达性裁剪，以及 F1/F2/F3 三条自举差分——词法器 393 个文件、AST 368 个文件、
C 代码生成 180 个文件全部与 Python 侧一致，`selfhost/codegen.v` 已能生成自己）；
0.3.0 是批次 D 语言核心版本（sum type、泛型函数与结构体、`$if T is` 编译期类型分派、
函数值与闭包）；0.2.2 是 Windows 自举 / 接口 / 字段修饰收口版本；0.2.0 是 P1 语言核心与模块收口版本；0.1.0 是基于里程碑 6 的审计稳定版本；0.1.1 增加 Unix/BSD/macOS 平台层；
0.1.2 把面向用户的诊断文本集中到单一消息目录；
0.1.3 让 AOT 前端 `vc.py` 也读取同一目录；
0.1.4 把 `vgen` 的编译期文案接入目录，完成最后一块。

## [0.6.0] - 2026-12-19

### Added

- **请求级 arena 接线与 24h soak 门槛达标（P5 第十三项收尾，2026-12-19）**：
  `vlib/net/http/server.v` 的请求循环改成 `serve_conn_scoped`——每请求
  `runtime.scope_begin(64 KiB)` → 读头/解析/路由/渲染/写回 → `scope_end`，
  keep-alive、协议与 `Connection: close` 的判定挪到 `scope_end` 之前（判完再回收，
  因为 `req` 字符串还在作用域里）；`Server.set_scope(bytes)` 可调块大小。
  实测（`--release --cc gcc`，board，`-host 0.0.0.0`）：180 s / 2,400 请求
  14.4 → 14.2 MiB（−0.9%）、1,200 s / 24,000 请求 14.4 → 10.9 MiB（工作集被系统回收，
  1,200 s 全程 10.6–15.2 MiB 无上行趋势）；修复前同一脚本 180 s 是 14.6 → 72.5 MiB。
  per-route 探针数字见 `docs/perf.md`。

### Fixed

- **结构体实例绕开 arena：每个 `json.Value` 泄漏 144 字节（24h soak 的真正阻塞点）**：
  生成器的 `v_new_*`/`v_make_*`/`v_copy_*` 用裸 `calloc(1, sizeof(S_n))` 建堆实例，
  于是每一个 `json.Value`（9 个字段 = 144 字节）都落在系统堆上，`scope_end` 收不到。
  用 `--wrap=malloc/free/calloc/realloc` 统计“未释放字节”精确定位：4,800 轮探针里
  864,000 次 144 字节分配（每轮 360 次），RSS 增长量与 `360 × 144 B` 完全吻合；
  gdb 断点确认调用链 `fn_main → fn_json__of_string → v_make_0 → calloc(1,144)`。
  改成 `v_zalloc(sizeof(S_n))` 后，同一探针 RSS 从 143 MiB 线性增长变为 7.7 MiB 恒定。
  Python（`vtcc.py`）与自举（`selfhost/codegen.v`）两侧同步修改，C 种子重生成：
  `bootstrap/stage1.c` 5,292,748 字节 / SHA-256 前缀 `D5F5BA302509`。
- **`v_realloc(NULL, n)` 落到系统堆**：`realloc(NULL, n)` 语义就是 `malloc(n)`，生成码里
  “空串/空数组先长成缓冲”走的正是这条路，于是整条倍增链（128→256→…→4096）留在系统堆上，
  每请求十几 KiB。改成“在 arena 里就以 `v_arena_alloc(n)` 起步”。
- **arena 的线程归属**：`g_arena_owner` 记打开它的线程 id，只有 owner 线程的分配进块；
  其它线程照旧走系统分配器，避免请求作用域一收、工作线程手里的指针变悬垂
  （TCC 不支持 `__thread`，用运行时自己的线程 id 判定）。`v_free` 对 arena 指针是空操作，
  对系统堆指针照常 `free`。
- **每请求一次 64 KiB malloc/free 的堆抖动**：作用域结束时不把块还给系统，而是挂到
  待用链（上限 8 块）给下一个作用域复用——Windows 堆不会把刚 free 的页立刻交还，
  每请求一块会让 RSS 一直涨（`v_arena_pool_release()` 留作收尾统一归还）。
- **连接对象建在请求作用域之外（Linux 才暴露的 ~100 字节/连接）**：`accept()` 之后创建的
  `TcpConn`、`peer()` 返回的字符串落在请求作用域外面，每个新连接在系统堆上留下 4 个
  24 字节块。Windows 上看不出来（180 s −0.9%、1,200 s −24%），Linux 云主机
  1,800 s / 12,000 请求涨 27.03%（4.6 → 5.9 MiB）。定位时 RSS 页粒度（128 KiB）会把
  它淹没，必须看 `--wrap` 的 `live_bytes`/`live_blocks`：400 请求 +38,416 B / +1,600 块；
  去掉模板渲染、`c.text` 替代 `c.html`、去掉 `no_store` 的四个 handler 变体斜率完全一样
  （327.7 B/请求），确认与路由无关。修法：`vlib/net/http/server.v` 的 `run`/`serve_one`/
  `serve_conn` 外面再包一层**连接级作用域**（accept 之前 `scope_begin`，连接处理完
  `scope_end`，请求作用域嵌套在内，accept 失败分支也配对）。修后 Linux 同一 exe 跑 50
  与 450 请求的 `live_bytes`/`live_blocks` 完全相同（3,698,448 / 52,962，零增长），
  951 s / 6,360 请求 RSS 4.5 → 4.6 MiB 持平；WSL2（Ubuntu 24.04 / gcc 13）180 s / 1,200
  请求 7.9 → 7.9 MiB（+0.05%），1,800 s 见 `docs/perf.md`。

- **HTTP 压测与 soak（P5 第十二项，2026-12-19）**：`tests/loadlib.py` 提供"编译示例 →
  绑 0.0.0.0 起真服务 → 轮询 `/healthz` 就绪 → 收尾"的共用底座；`tests/bench_http.py`
  按 6:2:2 打 `/healthz`、`/static/style.css`、`/login`（免认证，覆盖路由 + 模板渲染 +
  文件 IO），报 QPS 与 p50/p90/p99，`--json` 落盘；`tests/soak_http.py` 按固定节奏
  长跑，采样服务进程常驻内存（Windows `GetProcessMemoryInfo` / Linux `/proc/<pid>/statm`），
  按"0 失败 + 内存增长 < `--max-growth`"判 PASS/FAIL；`make bench-http` / `make soak`。
  报告 `docs/perf.md`。实测（Windows 11、GCC 15.2.0 `-O2`、8 并发、2000 请求）：
  board 2,083 QPS / p50 1.87 ms / p99 12.14 ms / 0 失败，contacts 2,944 QPS / p99 11.82 ms；
  Linux（Ubuntu 22.04 / gcc 11.4 / 2 核 3 GB）同参数 board 2,285 QPS / p99 6.53 ms / 0 失败。
  这一项落地时 soak 的内存门槛**还没过**（release 版 180 s / 2,400 请求 14.6 → 72.5 MiB，
  约 24.7 KiB/请求；Linux 同跑 4.6 → 128.8 MiB），门槛由 0.6.0 的请求级 arena 收口补上，
  修复前后数字见 `docs/perf.md` 的 soak 表。

- **部署：目录打包 / Dockerfile / systemd / 部署文档（P5 第十一项，2026-12-19）**：
  `scripts/package.py --app board|contacts [--release] [--cc ...] [--no-archive]` 把应用编到
  `.build/package/`，再摊成 `dist/<app>-<platform>/`（exe、按需带 `templates/`/`public/`/
  `i18n/`、Windows 另带 `sqlite3.dll`、`run.cmd`+`run.sh`、`README.md`、`SHA256SUMS`），
  并打 `zip`（Windows）或 `tar.gz`（POSIX）。`run.cmd` 用 `%~dp0` 定位、`run.sh` 认
  `HOST`/`PORT`，两者都支持 `ADMIN_PASS`。新增 `deploy/Dockerfile`（多阶段：
  `debian:bookworm-slim` + gcc 构建，运行阶段只留 `libsqlite3-0` 与 `curl`，
  `HEALTHCHECK` 打 `/healthz`，`VOLUME /app/data`）、`deploy/vlang-board.service`
  （systemd，口令走 `/etc/vlang-board.env`）、`.dockerignore`、`docs/deploy.md`
  （三种方式 + 参数表 + 运维要点 + 如实标注未验证部分）。
  实测：Windows 上 `board-win64` 2,331,905 字节（`board.exe` 693,248 + `sqlite3.dll`）、
  `contacts-win64` 2,224,707 字节（`contacts.exe` 595,456），起服务后 `/healthz`=`ok`、
  `/`=302、`data/*.db` 自动建表；Linux（Ubuntu 22.04 / gcc 11.4）上打包 10.7 s 得
  `board-linux-x64` 499,699 字节，其中 ELF 481,608 字节，`ldd` 只依赖 `libm`/`libc`，
  运行后 `/healthz`=`ok`。Docker 与 systemd **未实测**（本机无 Docker），文档里写明。

- **`v new` / `v run` / `v build`（P5 第十项，2026-12-19）**：`vlib/compiler/vcmd.py` 补上
  全栈 DoD 里「一条命令起项目」这条。`v new <name>` 在当前位置生成 `v.mod`/`main.v`/
  `README.md`/`.gitignore`/`v.bat`/`v.sh`（`main.v` 是 `veb` 路由 + `/healthz` + `flag`
  参数的起步项目）；`v run [dir]` 编到 `<dir>/.build/` 后启动，`--` 之后原样透传给程序；
  `v build [dir] [-o out]` 编到 `<dir>/bin/`；`--release`/`--cc`/`--no-cache` 转发给 `vcc`。
  项目根是最近的 `v.mod`（否则含 `main.v` 的目录），项目名取 `v.mod` 的 `name`，入口固定
  `main.v`。`vcc.py new|run|build|version` 转发到同一入口，只需记一个脚本路径。
  文案集中在 `vcmd_msgs.py`，代码里不写死错误串。回归 `tests/run_vcmd_tests.py`
  （`make test-vcmd`，15 项，含真实起服务探活 `/healthz` 与 `/`）。
  实测：生成的 `helloapp` 用 TCC 编出 469,504 字节，`v run` 走缓存 1 秒内起服务，
  `/healthz` 返回 `ok`、`/` 返回 265 字节页面。

### Fixed

- **`v_net_recv_line` / `v_net_recv_upto` 每行泄漏整块缓冲（P5 第十二项，2026-12-19）**：
  两个函数原来 `v_alloc(max + 1)` 后把整块缓冲直接当返回值交给 V，一个 HTTP 请求头 9 行
  就是 9 × 4 KiB 常驻，且永不释放。改为临时缓冲 `malloc`/`free` + `v_strdup_len` 按实际
  长度复制。单路由实测：`/healthz` 36.8 → 12.9 KiB/请求、`/static/style.css` 70.5 → 45.8、
  `/login` 124.0 → 100.2；压测吞吐与尾延迟不变（p99 12.14 ms）。

- **压测探活在 Linux 上误报"端口被占用"（P5 第十二项，2026-12-19）**：`tests/loadlib.py`
  的 `port_free` 直接 `bind("127.0.0.1", port)`，上一轮压测留下的 `TIME_WAIT` 会让它失败，
  脚本因此拒绝启动。POSIX 上改为先开 `SO_REUSEADDR` 再探（与服务端 bind 的选项一致）；
  Windows 的 `SO_REUSEADDR` 语义是"允许抢端口"，保持不开。

- **POSIX 默认 SQLite 库名回退（P5 第十一项）**：`vlib/compiler/crt/funcs.c` 的
  `v_sqlite_open` 改走 `v_dyn_open_sqlite`：只在名字恰为 `sqlite3.dll` 时，非 Windows 平台
  依次回退 `libsqlite3.so.0` / `libsqlite3.so` / `libsqlite3.dylib`，显式传入的其它名字原样
  使用。此前 Linux 上 `dlopen("sqlite3.dll")` 必然失败，`vlib/sqlite` 在 POSIX 上等于不可用。

- **`-db` 父目录自动创建（P5 第十一项）**：`board`/`contacts` 的 `app.open_db` 先按 `-db`
  的父目录 `os.mkdir_all`，所以把 exe 拷到空目录直接起（`board -db data/board.db`）也能跑，
  不必先手动 `mkdir data`。`:memory:` 与空路径跳过；建不出来时仍由 open 失败统一报错。

- **`vlang-board` 参考应用（P5 第九项，2026-12-18）**：`examples/web/board/` 是一个小型论坛，
  把 P5 攒下的模块一次用齐——`veb` 路由、`tmpl` 模板、`static` 静态资源、`orm`+`sqlite`
  三张表与迁移、`auth` 会话与 CSRF、`i18n` 双语，对应 roadmap 第 9 项
  「用户、登录、文章、评论、分页、搜索、i18n、管理页」。

  - 数据：`users`（名字唯一、`role` 默认 `user`）/`posts`/`comments`，三条迁移，
    `-seed` 灌 2 篇文章 + 3 条评论。无外键，删帖时在 `posts.v` 里先删评论再删帖。
  - 权限：所有 `POST` 校验 CSRF（登录/注册除外）；文章与评论共用一套内容级判断
    `can_touch`——管理员能动一切、普通用户只能动自己的，越权是 403 不是静默。
  - i18n：`i18n/messages.csv` 三列 `key,zh,en` 并排，61 个 key、2 种语言、空格 0；
    语言顺序 `?lang=` > cookie `vlang_lang` > `Accept-Language` > `zh`，手选语言写一年期
    cookie。模板不认函数调用，页面文案在 `view.v` 里先算成 `L` 对象再注入。
  - 视图一律用正条件（页面数据带互补布尔字段 `has_user`/`is_anon`、
    `has_comments`/`has_no_comments`），分支留在 `view.v` 里；模板本身支持
    `@if ... @else if ... @else` 与 `@if !x`（见下面模板修复条目）。  - 脱网 E2E：`examples/web/board/selftest/` 走真 socket、真 SQLite，覆盖登录/发帖/评论/
    编辑/删除/越权/搜索/双语切换/404/400/优雅停止，输出与 `main.out` 逐行对拍。
  - 时间戳用 days-from-civil 逆算 `YYYY-MM-DD HH:MM`（本子集 `time` 只有 unix/mono，按 UTC 显示）。
- **`config` 分层配置（P5 第八项，2026-12-18）**：`vlib/config` 提供「启动时装配好的
  只读配置快照」。四层优先级 `set`（CLI 落点）> 环境变量 `<PREFIX>_<KEY>` > `.env`
  文件 > `with_default`，`origin` 能报出每个值来自哪一层。

  - 快照**不可变**：`with_default`/`with_defaults`/`set`/`load_file` 都返回新对象。
    实现上不能写 `mut out := s` —— 本子集结构体是堆对象 Value，那只是复制引用，
    随后改字段会改到原件（实测三份快照的 `len` 全变成 2）；模块内部统一用结构体
    字面量 `rebuild` 重建。
  - `.env` 解析：`KEY=value`、可选 `export ` 前缀、两侧同种引号剥离、未加引号时
    ` #` 起注释、CRLF/BOM 兼容、重复键后者胜；错误带行号
    （`config: line 3 has an empty key: =novalue`）。
  - 分环境：`profile_base`/`profile_env` + `load_profile(dir)` 叠 `app.env` 与
    `app.<env>.env`；**目录不存在或底稿缺失直接报错**，不静默退回默认值。
  - 密钥：`gen_secret`（走 `crypto.rand.hex`，16..4096 字节）、
    `load_or_create_secret`（幂等落盘）、`secret_ok`（>= 32 字符）、
    `is_secret_key`/`redact`/`summary` 脱敏输出。
  - 校验：`missing`/`require`/`validate`（环境名白名单 + prod 下密钥非空且够长）。
  - 用例 `tests/c_only/stdlib/config_{layers,parse,profile,secret}.v`；
    示例 `examples/config`（默认值 → 文件 → 环境变量 → flag 的完整链路）。
- **`task` 后台任务（P5 第七项，2026-12-18）**：`vlib/task` 提供工作池、指数退避重试与
  优雅停止，只依赖 `sync`/`thread`/`runtime`（不 import `veb` 或 `sqlite`）。

  - 任务类型是 `Job = fn () bool`，返回 `false` 表示这次尝试失败，交给重试策略。
  - 队列用 `sync.Chan`：本子集模块内没有可变全局，数组字段按值拷贝后 push 会与原件分家，
    而 `Chan` 拷来拷去是同一个句柄。队列里跑的是**函数值位模式**——任务在运行时是 tag 20
    的 Value、payload 是堆上的 `VFn` 指针（闭包捕获环境 `v_clo_env` 也在堆上），同一份
    VFn 被多个 worker 只读共享安全；还原并调用那一层在 C 侧新增的 `v_fn_bits_call0`。
  - 重试：`no_retry`/`new_retry(attempts, delay_ms)`；`delay_for(attempt)` 是纯函数
    （首次 `delay_ms`、翻倍、封顶 60s），`run_once`/`run_with_retry` 是当前线程同步版本。
  - 池：`new_pool`/`new_pool_with_retry`（`< 1` 钳到 1，诊断留 `problem`）、`start`（切到
    加锁分配器）、`submit`/`try_submit`、`pending`/`started_count`/`succeeded`/`failed`/
    `completed`/`outstanding`、`drain(timeout_ms)`；`stop` 只拒收新任务、已入队照跑完，
    `wait` join，`close(settle_ms)` = 排空 → 关队列 → join → 释放。
  - 用例 `tests/c_only/stdlib/task_retry.v`、`task_pool.v`、`task_shutdown.v`；
    示例 `examples/bgjob`（工作池 + 退避重试 + 优雅停止，含 web 接入片段）。
- **运行时 `v_fn_bits_call0`**：把位模式还原成函数值并无参调用、返回是否真值。
  与 `v_thread_start_bits` 同一座桥（FFI 只搬标量），供 `task` worker 使用。
- **`auth` 认证与会话（P5 第六项，2026-12-18）**：`vlib/auth` 是认证相关的安全原语，
  **不 import `veb`**（否则成环），只依赖 `net.http`/`sqlite`/`crypto.*`。

  - 口令：`hash_password`/`hash_password_iter` 生成 `sha256$<iter>$<salt>$<hash>`（默认 12k 轮、
    16 字节盐、摘要链），`verify_password` 按存库参数重算并恒定工作量比较，格式不认识一律 false；
    `password_ok` 做长度下限。
  - 会话：`auth_sessions(id,user,csrf,created_ms,expires_ms)` 表（`new_sessions`/`init`/`create`/
    `find`/`destroy`/`sweep`/`count`），过期在 `find` 时即删；`from_request` 一步完成
    「读 cookie → 查表 → 判过期」。**存表而非进程内 map**：闭包按值捕获 + 数组 push 会与原件
    分家，而 `sqlite.Db` 是句柄，拷贝共享同一连接，还顺带获得重启不丢会话。
  - CSRF：`new_csrf`/`csrf_ok`/`csrf_of`（头 `X-CSRF-Token` 或 `_csrf` 表单字段）/
    `csrf_input`，令牌跟会话走。
  - Cookie：`session_cookie`（`HttpOnly; SameSite=Lax; Path=/`，可选 `Max-Age`/`Secure`）、
    `clear_cookie`、`with_cookie`（**追加** `Set-Cookie`；`set_header` 同名会替换）。
  - CORS：`new_cors`/`cors_allows`/`apply_cors`/`preflight`；`*` 与 `credentials` 同时用时
    回显具体 Origin 并加 `Vary`。
  - 安全头：`security_headers`（nosniff / DENY / Referrer-Policy / Permissions-Policy / CSP，
    HTTPS 才加 HSTS）、`no_store`。本子集没有 `mut` 形参，这几个函数都是
    「进一个 `Response`、出一个 `Response`」。
  - 用例 `tests/c_only/stdlib/auth_password.v`、`auth_session.v`、`auth_http.v`。
- **`sqlite` 补 `bind_i64` / `col_i64`**：毫秒时间戳超过 32 位，`bind_int`/`col_int`
  会把会话的 `expires_ms` 截断。

### Changed

- **`tests/run_web_example.py` 支持多个 Web 示例**：从只认 `contacts` 改成按名字跑
  `contacts` / `board`（不带参数两个都跑，`python tests/run_web_example.py board` 只跑一个），
  输出改为 `N passed, M failed (K skipped, web example)`。board 的 E2E 因此进入常规回归。
- **`examples/web/contacts` 加上登录（P5 第六项）**：新增 `app/auth.v`（用户表、登录/退出、
  `app.Guard` 守卫）、`templates/login.html`；迁移升到 2（`users` 表），flag 增
  `-admin-pass`（仅空用户库时生效）。守卫统一做「未登录 302 `/login`、POST 校验 CSRF、
  补安全头」；`selftest` 覆盖未登录跳转、错误口令 401、无 CSRF 403、退出后会话失效。
- `vlib/sqlite` 顶部能力边界注释更新：不再是「没有参数绑定」。
- **回归（P5 第六项）**：C-only 从 332 项增到 340 项（成功用例 166 → 170），
  设 `V_SQLITE_DLL` 后 TCC 是 340 通过、0 跳过、0 失败；GCC 是 339 通过 + 1 项 `chan_ring`
  在 120 s 上限内没退出（既有并发抖动，单跑该用例 268 ms 通过，与本次改动无关）；
  差分套件：词法 470/470、AST 466 + 25、C 生成 225/225、语义 343 例错配 2（历史两条）。
  示例 `tests/run_web_example.py` 通过。

### Fixed

- **两个 Web 示例找不到 sqlite3 库，却被报成「打不开数据库」**：`third/sqlite3/sqlite3.dll`
  不入库（gitignore），旧 `open_db` 只试 `sqlite3.dll` 与 cwd 相对的 `third/sqlite3/…`，
  所以从 `examples/web/<name>/` 里启动必然加载失败；而 `error()` 把「库没加载」（-1）和
  「库加载了但 `sqlite3_open` 失败」（-3）报成同一句 `cannot open sqlite database`，
  看着像路径问题。现在 `open_db` 按 `-lib` → `V_SQLITE_DLL` → `sqlite3.dll` → exe 同目录
  → 从 exe 目录向上找到的仓库 `third/sqlite3/` → cwd 相对 挑第一个能用的库（新增
  `sqlite.probe(lib)`，只开内存库、不碰磁盘），并把「库没找到」（列出试过的候选 +
  提示 `-lib`/`V_SQLITE_DLL`）与「库文件打不开」（附 SQLite 自己的消息）分开报。
  实测：从 `examples/web/board` 与 `examples/web/contacts` 里直接启动都能建库并起服务；
  `-lib nosuch.dll` 打印 `sqlite3 library not found (tried: nosuch.dll)`。
- **模板 `}` 与 `@else` 之间不能有空白**：`@if a { A } @else { B }`（哪怕只是换行后写
  `@else`）会报 `` `@else` without `@if` ``，只有紧贴的 `}@else{` 能用——而文档一直写着
  支持 `@else if`/`@else`，写模板的人第一反应就是带空格。`if_body` 现在先记位置、
  跳过空白看是不是 `@else`，不是就把位置还原，所以那段空白照旧作为正文输出
  （实测 `@if user.vip {V}  tail` → `V  tail`）。顺手确认 `@if !x` 本来就支持
  （之前误记为不支持）。用例 `tests/c_only/stdlib/tmpl_render.v` 加两行断言
  （`else_space` / `space_kept`）。
- **`Request.form_param` 完全不解码**：浏览器按 `application/x-www-form-urlencoded` 提交，
  `title=Hello+World` 里的 `+` 就是空格，旧实现原样返回，实测把 `dump+comment` 直接写进了库
  （vlang-board 写评论时发现）。现在 `form_param` 返回 `url_decode` 后的值，并新增
  `pub fn url_decode(s)`：`+`→空格、`%XX` 按 UTF-8 合成 1–4 字节码点、非法转义
  （`%zz`、尾部半截 `%4`）原样保留，中文与 emoji 都能还原。`param_of`/`query_param`
  语义不变（query 串里 `+` 是否等于空格取决于拼接方，不在底层替调用方假设）；
  `examples/web/contacts` 与 `examples/web/board` 各自的本地实现删掉，改为薄包装。
  用例 `tests/c_only/stdlib/http_server.v` 加三行断言（`Bo Li` / `模板` / `😀` / 非法转义）。
- **本地变量名 `eq` 又撞运行时 helper**：`board/app/lang.v` 的 `query_value` 里 `eq` 生成
  `v_eq`，TCC 报 `function pointer expected`（`board.c:4526`），改名 `sep` 通过。
  和 `lt`/`len`/`str` 同类，取名避开运行时的 `v_*` 短名。
- **`vsem` 把常量初值的 AST 标签当类型名**：`const p = 'x'` 登记成 `str`，随后 `p.len`
  被判成「对 str 取长度」而误拒（Python 侧同样代码通过）。抽出 `lit_type(tag)` 做规范化，
  常量登记与 `expr_type` 共用同一张映射表；自举路径下示例 `selftest/main.v` 因此能编过。
  语义差分随之从 3 条错配回到历史 2 条。
- **C 生成与运行时符号撞名的坑**：V 侧局部变量 `lt` 生成为 `v_lt`，与运行时的比较辅助
  `v_lt(a,b)` 冲突（TCC 报 `function pointer expected`，GCC 报 `called object 'v_lt' is not
  a function`）。该局部改名 `lty` 即解；以后给局部变量取名要避开运行时的 `v_*` 短名。
- **种子与自举产物重新生成**：`bootstrap/stage1.c` 变为 5,291,000 字节
  （SHA-256 `2DA67592ADD1…`），`bin/vlang.exe` 7,665,664 字节；F5 的三个阶段仍逐字节相同。

### Added

- **`veb` 路由框架（P5 第一项，2026-12-16）**：`vlib/veb` 是 `net.http` 之上的一层路由，
  处理函数是 `fn (Ctx) http.Response`、中间件是 `fn (Handler) Handler`（用闭包包住 next），
  `dispatch(req)` 是**纯函数**，不需要 socket 就能把整条路由链跑一遍。

  - 匹配：静态段、`:name` 位置参数、`*rest` 通配尾段（`*` 必须是最后一段，否则注册时 `panic`）；
    `HEAD` 回落 `GET`；方法不符返回 405 并带 `Allow`（自动补 `HEAD`/`OPTIONS`），`OPTIONS` 直接 204。
  - 组装：App 级 + 路由级中间件，**后注册的在内层**（`use(a); use(b)` → `a(b(h))`）；
    `group('/admin')`/`ungroup()` 单层前缀分组；`join_path` 归一重复斜杠与尾斜杠。
  - 可替换的 404/405；`run(app, host, port)` / `serve_one(app, s)` 挂到 `net.http`。
  - 诊断文案集中在 `vlib/veb/messages.v`，代码里只引用常量。
  - 用例 `tests/c_only/stdlib/veb_routes.v`（29 行输出固化在同名 `.out`，覆盖 404/405/OPTIONS/分组/中间件顺序）。

- **`tmpl` 模板引擎（P5 第二项，2026-12-16）**：`vlib/tmpl` 是"解析一次、渲染多次"的
  极小 HTML 模板。数据是 `json.Value`（`json.parse` 直接喂），所以不用反射、也不用给
  每个页面写结构体；模板能随包发布，`@include` 在**渲染期**按名字查注册表。

  - 语法：`@name` / `@{a.b.0}`（HTML 转义）、`@raw name` / `@raw{...}`（原样）、`@@`（字面量 `@`）、
    `@if 条件 { } @else if { } @else { }`、`@for it in items { }`、`@include "name"`（深度 16）、
    `@content`（布局占位）。
  - 条件只有四种：`path`、`!path`、`path == "字面量"`、`path != "字面量"`；真假按 JSON 语义
    （`false`/`0`/空串/空数组/空对象/`null` 为假）。
  - 缺键渲染成空串而不报错；顶层 `}` 当普通文本（方便内联 CSS/JS）。
  - 入口全是**自由函数**（`render`/`render_with`/`render_named`/`render_layout` 都要同时返回结果与错误，
   而本子集的方法不支持多返回值），`parse` 的错误走第二个返回值。
  - 诊断文案集中在 `vlib/tmpl/messages.v`。
  - 用例 `tests/c_only/stdlib/tmpl_render.v`（22 行输出固化在同名 `.out`，覆盖转义/分支/循环/下标/include/布局/7 条错误路径/500×20 次渲染）。

- **`static` 静态资源（P5 第三项，2026-12-16）**：挂在 `veb` 上的静态文件处理器。

  - `new_site(root, prefix)` + `set_cache(max_age, immutable)` + `set_index(name)` + `handler(site)`；
    挂在 `<prefix>/*rest` 上从 `:rest` 取路径，挂在别的路径上按前缀裁剪 `c.path`。
  - 强 `ETag` = 文件内容 SHA-256 前 16 个十六进制位；`If-None-Match` 命中（支持 `*`、逗号多值、
    `W/` 弱标签）回 `304`，带 `ETag` 与 `Cache-Control`、无正文。
  - `Cache-Control`：`max_age<=0` → `no-cache`，否则 `public, max-age=N`（`immutable` 可选）。
  - `Content-Type` 按扩展名（html/css/js/mjs/json/svg/txt/xml/map），其余 `application/octet-stream`。
  - 路径守卫：`..` 一律 404（不做“规范化后仍在根里”的宽容），含 `:` 的段也拒绝；
    目录只探首页，不发列表；非 `GET`/`HEAD` 回 405 + `Allow`。
  - **二进制正文显式失败**：正文是 NUL 结尾的 `char *`，`body.len != os.file_size` 就回 500
    （`static: ... is binary`），不发半截文件；因此没有 gzip、没有 Range。
  - 诊断文案集中在 `vlib/static/messages.v`。
  - 用例 `tests/c_only/stdlib/static_files.v`（23 行输出固化在同名 `.out`：路径守卫 5 例、类型表、
    三条缓存头、5 条 `If-None-Match` 规则、304、ETag 变化、405、索引页、清理）。

- **`ops` 运维面（P5 第四项，2026-12-16）**：健康检查、限流、读超时与优雅停止。
  `vlib/ops` 只放能脱网测的纯函数，socket 那一半留在 `net.http.Server`，`veb.serve_app()` 把两者接起来。

  - 探针：`health()` 固定 200 `ok`、`ready(ok)` 传 `false` 时 503 `not ready`，都带 `Cache-Control: no-store`。
  - 限流：`allow(tokens, last_ms, now_ms, capacity, refill_ms) (int, i64, bool)` 是**纯函数**令牌桶
    （进上次的计数与时钟，出新的计数与是否放行），状态由调用方自己存——本子集的闭包按值捕获、
    模块内没有可变全局，做不成自带状态的中间件；`client_key(req)` 给分桶键
    （`Request.peer` 去端口 → `X-Forwarded-For` 首段 → `-`），`too_many(sec)` 回 429 + `Retry-After`。
  - 超时：`Server.set_timeout(ms)` 给每条连接设读超时，慢客户端读超时即关连接。
  - 优雅停止：`stop()` 关监听 → `run` 的 accept 失败即退出，串行服务端里当前请求会跑完；
    handler 级抢占式取消做不到（单线程、无取消机制），不假装有。
  - `Request.peer`（C 侧新增 `v_net_tcp_peer`，走 `getpeername`，拿不到给空串）；
    `veb.serve_app(app, host, port, timeout_ms)` 绑定并设超时后把 `Server` 交回调用方。
  - 诊断文案集中在 `vlib/ops/messages.v`。
  - 用例：`tests/c_only/stdlib/ops_health.v`（18 行，脱网：探针、分桶键、令牌桶 7 步、429、uptime、Server 字段）
    与 `tests/c_only/net/http_ops.v`（12 行，真 socket：探针、429、`peer` 前缀、慢客户端超时后读到空、
    超时后服务端仍服务、`stop()` 后连不上）。

- **`sqlite` 预编译语句 + `orm`（P5 第五项，2026-12-16）**：数据层从"拼 SQL 字符串"
  换成"`?` 绑定"。

  - `vlib/sqlite`：`Db.prepare()` 给 `Stmt`（`bind_text/bind_int/bind_null`、`step`
    返回 `step_row`/`step_done`、`reset`、`cols/col_type/col_int/col_text/col_null`、
    `finalize`），加 `changes(db)`/`last_id(db)` 与 `col_*` 类型常量。C 侧（`crt/funcs.c`）
    新增 `VStmt` 与 12 个转发函数，`VDb` 里 10 个函数指针按**可选**处理（使用点判空，
    不进 `open` 必需清单），所以老机器没有 `prepare` 也不会在 `open` 阶段就失败。
  - `vlib/orm`：`Model`（`add_pk`/`add_int`/`add_text`/`add_text_required`/`add_text_unique`/
    `add_text_default`）+ `Row`/`Cell`；`create_table/insert/update/delete/find/all/
    find_eq_text/count/exists/search/search_page/count_search`；`begin/commit/rollback`；
    `Migration`+`migrate`（`schema_migrations` 记版本与时间，每条迁移一个事务，失败回滚即停）；
    `Pool`（固定大小句柄池，`acquire` 非阻塞、没空位给 `-1`）。
  - **只写给了的列**：`insert`/`update` 走 `present_columns`，所以 `add_text_default`
    真的生效（`note` 不给就是 `-`），也能只改一列；空 `Row` 的 `insert` 走 `DEFAULT VALUES`，
    空 `Row` 的 `update` 明确失败（`orm: update needs at least one column`）。
  - **注入免疫**：SQL 里不拼用户输入，值全走 `?`；用例真插了一条
    `x'); DROP TABLE contacts; --` 当姓名字段，表照样在。`LIKE` 搜索把 `%`/`_`/`\` 转义
    再配 `ESCAPE '\'`，所以搜 `%` 只匹配字面 `%`。
  - 文案集中在 `vlib/orm/messages.v`（6 条，带 `{version}`/`{path}` 占位）。
  - 用例 `tests/c_only/stdlib/orm_crud.v`（23 行，内存库：DDL、只写部分列、注入串、
    非法 `order` 回退、分页、转义搜索、迁移幂等与失败回滚、事务回滚、池取用/归还/缺库）。

- **示例 `examples/web/contacts`：Web 版通讯录（P5 第五项配套，2026-12-16）**：`veb` + `tmpl` +
  `static` + `orm/SQLite` 全部串起来的一个可运行应用，模块 `app` 与两个入口（`main.v`、`selftest/main.v`）。

  - 路由：列表（`?q=` 搜索 + `?page=` 分页，每页 5）、新建、编辑、删除、`/healthz`、`/static/*rest`。
  - 数据：`contacts(id, name, phone, email, note)`，迁移版本 1，空库灌 3 条种子；
    搜索列 `name/phone/email`。
  - 表单校验失败回 422 并回填；目录穿越与不存在的 id 回 404。
  - `selftest/main.v` 脱网起真服务走真 socket，19 行输出固化为 `main.out`；
    `tests/run_web_example.py` 负责"构建 + 跑 + 对拍"，缺 sqlite3 时按 `SKIP:` 跳过。
  - 顺带补 `net.http.status_text()` 的 `422`/`429`（原来显示 `Unknown`）。

### Fixed

- **`net.http.Server.run` 的 accept 失败不再空转（P5 第四项）**：原来是
  `if !c.ok() { continue }`，`stop()` 关掉监听 socket 后 accept 会一直失败，
  循环退化成满 CPU 空转。改成 `break`，退出条件只剩“监听关了”或“反复失败”。
  同时 `stop()` 改为 `mut` 方法并置 `stopped` 标志，循环每轮开头检查。
- **`vlib/ops` 里的形参不可变**：本子集的形参不能赋值（`capacity = 3` 会报
  `cannot assign to immutable`），需要夹取/递增的入参先过一层 `mut` 局部变量。
- **`sync.Mutex` 零值句柄是 NULL（P5 第五项，踩坑记录）**：`Pool{}` 里内嵌的 `Mutex`
  直接 `lock()` 会 0xC0000005 崩溃。所有自带锁的结构体都必须 `sync.new_mutex()` 显式建，
  `close_all` 末尾 `free()`；`Pool` 再加 `closed` 标志让关闭幂等。
- **`net.http.status_text()` 缺 422/429**：`ops` 的 429 与表单校验失败的 422 原来都显示
  `Unknown`，补上标准短语。
- **`viropt.py` 的 `if` 分支环境别名 bug（把 `mut` 局部错折成字面量）**：
  `then_env` 在进分支前取了 `self.env` 的引用，而嵌套 `if` 会把 `self.env` 换成新 dict，
  于是分支里的 `dir = up` 落在新 dict 上，合并时读到的仍是旧常量 `'ASC'`，
  函数返回值被永久钉成 `ASC`——`vlib/orm` 的 `safe_order` 就是这么吞掉 `ORDER BY ... DESC` 的
  （`all(..., 'age DESC')` 实际按 ASC 返回，优化开/关结果不一致）。修法是分支跑完后
  从 `self.env` 重新取后置状态再合并；回归用例 `tests/c_only/control_flow/opt_if_prop.v`。
  `selfhost/viropt` 不受影响：它对“函数内被重新赋值过的名字”本来就整体不传播。
- **Windows 上 `getpeername` 缺 stdcall 原型**：`crt/funcs.c` 的 winsock 手写声明段漏了它，
  TCC 容忍隐式声明所以一直没暴露，但 `gcc -std=c99` 直接把所有 `import net` 的用例编挂
  （16 个 net 用例 + 6 个 veb/static/ops 用例）。补上原型后 TCC 与 GCC 都是 332 通过、2 跳过。

- **编译器：函数类型作为一等值时的四处缺口**（`veb` 用例暴露的，Python 与 selfhost 两侧对齐）：

  | 位置 | 症状 | 修法 |
  | --- | --- | --- |
  | `vlib/compiler/modules.py` `type_name()` | `fn(veb.Ctx)http.Response` 被当成带点类型名，报 ``module `fn(veb` is not imported`` | 新增 `fn_type_parts` 分支，递归限定参数与返回值 |
  | `vlib/compiler/modules.py` `_expr()` | lambda 返回 `http.Response` 没被限定，报 `cannot return net.http.Response from http.Response function` | 新增 `lambda` 分支，形参类型与返回类型都过 `type_name` |
  | `vlib/compiler/front.py` `resolve_type()` / `selfhost/vsem` `norm()` | `use(mw Middleware)` 收到裸 `fn(...)…` 实参时类型不匹配 | 别名展开递归进函数类型内部；selfhost 新增 `Checker.norm()` 与 `compatible()` 接线 |
  | `vlib/compiler/sem.py` `_type_exists()` | `type Middleware = fn (Handler) Handler` 被判 `unknown type` | 类型存在性判断认 `self.aliases` |

- **selfhost AST dump 的方法排序**：key 用 `owner + '|' + name` 时，`add` 与 `add_with` 的
  排序与 Python 的 `sorted((owner, name))` 元组序不一致（`'|'` > `'_'`），把分隔符换成 `'\t'`
  后 434 个语料文件 AST 全等。

- **selfhost：lambda 函数体里的类型没被模块限定**（`static` 用例暴露）：`selfhost/vmodules/modules.v`
  的 `lambda` 分支只限定形参与返回类型，函数体原样透传，于是 `fn () http.Response { mut r := http.Response{} }`
  里的 `http.Response{}` 停在裸名字上，codegen 找不到结构体（结构体表里是 `net.http.Response`），
  报 `codegen: unsupported unknown struct http.Response`；Python 侧 `modules.py` 一直是 `self.expr(node[4])`，
  所以只有自举件失败。修法：lambda 分支里的函数体也走 `r.ex(node.kids[3])`。

### Changed

- C 种子重生成：`bootstrap/stage1.c` 5,289,949 字节 / SHA-256 前缀 `1732227BC786`
  （上一次 `B7AF3551C1BE · 5,280,729`），`bin/vlang.exe` 7,664,640 字节，不动点成立。

## [0.5.1] - 2026-12-15

### Added

- **全平台矩阵复跑与 0.5.1 版本落点（第七步 S7，2026-12-15）**：把 S1–S6 的自举基建
  在 **Windows × {tcc, gcc}** 与 **Linux × {tcc, gcc}** 四格上重跑了一遍，用同一份代码、
  同一套命令做对照。结论是**两个 C 编译器给出同一套判定**，差异只出现在"逐字节相等"
  这类只有 tcc 才成立的检查上（见下）：

  | 套件 | Windows tcc | Windows gcc | Linux tcc | Linux gcc |
  | --- | --- | --- | --- | --- |
  | `run_c_only_tests.py` | 316 通过 / 4 跳过 | 316 / 4 | 318 / 2 | 318 / 2 |
  | `run_module_tests.py` | 83 / 83 | 83 / 83 | 83 / 83 | 83 / 83 |
  | `run_sem_diff_tests.py --check-pos` | 331 例，mismatch 2，pos diff 0 | 同 | 同 | 同 |
  | `run_selfhost_tests.py`（F4/F5） | 213 语料通过、不动点成立 | 同 | **OOM**（见下） | **OOM** |
  | `run_selfhost_compile_tests.py` | 37 / 37 | 37 / 37 | 37 / 37 | 37 / 37 |
  | `run_size_gate.py` | hello 22,016 / fib 25,600（+0.0%） | 跳过（非 TCC） | 22,532 / 31,800 | 跳过 |
  | `run_cache_tests.py` | 21 / 21 | — | 待补 | — |

  Windows 侧另外把三个 PowerShell 套件（`run_win_tests`、`run_win_feature_tests`、
  `run_tcc_tests`）也跑了一遍，Linux 侧跑的是 `make test` + `ci_linux.sh` 的前半段
  （解释器/平台/消息目录/test-tcc/test-ir/三条差分）。**Linux 云主机只有 4 GB 内存**，
  编 `selfhost/codegen.v` 时 `vlang-stage1` 的 RSS 到 3.65 GB 就被 OOM-kill（exit -9），
  所以 Linux 那两格的 F4/F5 与种子漂移检查跑不完——这是内存限制，不是判定差异；
  `scripts/ci_linux.sh` 因此新增 `SKIP_HEAVY=1`（跳过硬三组）与 `SKIP_RELEASE=1`。

- **`scripts/ci_linux.sh` 的 `SKIP_HEAVY` 开关（S7）**：编 `selfhost/codegen.v` 的三组
  （F4/F5 不动点、种子漂移、免 Python 自举）在 4 GB 机器上会被 OOM-kill，加开关后
  其余分组照跑，跳过的每组都打印一行说明。发布构建（`-O2`）同时受 `SKIP_HEAVY`
  与 `SKIP_RELEASE` 管。

- **构建工作目录收进仓库（S7）**：`build_selfhost.ps1` 与 `build_selfhost.sh` 原来把
  种子副本写到 `%TEMP%` / `/tmp` 下的 `vlang-selfbuild-*`，现在改到仓库内的
  `.build/selfhost-<pid>`（`.gitignore` 已加 `/.build/`），构建结束后自删。
  除了"文件只放项目目录"这条约定，系统临时目录上层的 `v.mod` 也确实会把工具骗成
  "多文件工程"（见 `### Fixed` 最后一条）。`sh -n` 校验通过，Windows 侧三次构建
  （种子复现 + 不动点 + hello 冒烟）全绿，`bin/vlang.exe` 仍是 7,649,280 字节。

- **发布构建开关 `-Release`/`--release`（第六步 S6，2026-12-15）**：`build_selfhost.ps1`
  与 `build_selfhost.sh` 新增发布模式——默认改用 gcc（有 gcc 就不选 tcc）、种子编译
  从 `-O1` 换 `-O2`、自编译那一步补 `--cc-opt -O2`。三阶段的逐字节 C 比较照旧：
  判据是生成的 C 而非可执行文件，所以优化不破坏不动点。实测 Windows 产物
  **3,458,090 字节**（tcc 版 7,649,280，小 2.2 倍），三步全绿、`seed OK: B7AF3551C1BE`。
  `make bootstrap-release` 是同一条命令；`scripts/ci_linux.sh` 在免 Python 构建之后
  加跑一次发布构建 + 冒烟（`SKIP_RELEASE=1` 可跳过），Linux 侧的 `.sh` 只做了
  `sh -n` 语法校验，未在本机执行。

- **`--cc-opt`/`--release` 与 GCC 优化产物基准（第五步 S5，2026-12-15）**：自举件的命令行
  新增 `--cc-opt <-O0|-O1|-O2|-O3|-Os|-g|-g0>`（把开关原样转给 C 编译器）与 `--release`
  （未显式给 `--cc` 时改用 gcc 并加 `-O2`）。开关走 `vdriver.check_cc_opt` 白名单：命令行
  最后是拼成一条 shell 串交给 `os.system`，自由文本会被当成第二条命令，因此只放行已知
  优化开关，其它值报 `unsupported --cc-opt value ...` 并以 2 退出。缓存键补 `ccopt=`
  段，`-O0` 与 `-O2` 的产物不会互相顶替。
  新增 `tests/run_selfhost_opt_bench.py`（`make bench-selfhost`）量 `{tcc 默认, gcc
  -O0/-O1/-O2/-Os} × {-O 关, -O 开}` 四组工作负载的构建时间、产物体积与运行时间，快照
  写入 `tests/benchmarks/selfhost_opt.json`。实测结论（Windows 11 / w64devkit GCC /
  TCC 0.9.27）：

  | 工作负载 | tcc 产物 | gcc -O2 产物 | 体积 | 运行 |
  |---|---|---|---|---|
  | fib(32) | 24,576 B / 409 ms | 96,334 B / 25.6 ms | ×3.92 | **×0.06（快 16 倍）** |
  | arrays | 26,624 B / 29.3 ms | 96,500 B / 16.1 ms | ×3.62 | ×0.55 |
  | maps | 29,696 B / 25.7 ms | 98,585 B / 19.2 ms | ×3.32 | ×0.75 |
  | strings | 24,576 B / 71.8 ms | 95,786 B / 64.0 ms | ×3.90 | ×0.89 |

  构建时间 tcc 约 95–121 ms、gcc 约 280–393 ms（慢 3 倍左右）；`-O`（常量折叠）在任何
  一格都没有可测变化，与 S3 的结论一致——它不是性能手段。把编译器自身用 gcc -O2 编出来：
  3,458,090 B（tcc 版 7,649,280 B，小 2.2 倍）、编 `selfhost/codegen.v` 的中位时间
  24.87 s → 16.74 s（快 1.49 倍），代价是一次性构建 90.9 s（tcc 0.1 s）。
  `run_selfhost_compile_tests.py` 新增四项（33 → 37）：注入式开关被拒、开关确实到达 C
  编译器（用记录 argv 的包装器）、产物可运行、`-O0`/`-O2` 缓存互不串味。

- **自举件的语义诊断补齐 `line:col`（第四步 S4，2026-12-15）**：`vparse.Node` 新增
  `pos int`（源文件字节偏移，`-1` 为未知），九个构造器补 `pos: -1`，新增
  `stamp(n, pos)` 与 `line_col(src, offset)`（逐字节扫 `chr(10)`，返回 1 起的行/列）。
  打点走"入口"而不是全量 span：`parse_stmt()`/`parse_expr()` 先记 `token_pos()` 再
  `stamp()` 内层结果，节点位置 = 该语句/表达式的第一个 token；声明不是
  `parse_stmt` 产出的节点，因此另记 `Parser.dpos`（`struct:/gstruct:/iface:/enum:/fn:/
  gfn:/method:/const:/alias:` + 名字 → 起点+1），由 `dump_program` 造节点时打点。
  `vsem.Checker` 新增 `pos`/`err_pos`/`sdpos`：`stmt()`、`fn_body()` 与常量/别名/函数
  /FFI/结构体循环入口把位置快照进 `c.pos`，`fail_fe`/`fail_sem` 再把快照写进
  `err_pos`（`-1` 时退回原来不带位置的格式）；`check()` 改返回三元
  `(diag, unsup, pos)`，新增 `vsem.diag_line()` 统一拼
  `<file>:<line>:<col>: vc: error: <msg>`，`selfhost/codegen.v` 与 `selfhost/sem.v`
  都改走它。位置透传补齐 8 处节点字面量（`codegen` 的 `subst`/`select_ctif`/四个
  ctif 展开/list 重建、`vmodules.ex`、`viropt.rebuild`），AST 差分不受影响（`dump`
  不输出 `pos`）。`tests/run_sem_diff_tests.py` 加 `--check-pos`：116 条拒绝
  **same=115 / diff=0 / quirk=1**，唯一 quirk 是 `p := unsafe { voidptr('x') }`
  （Python 侧该语句的 span 落在 unsafe 操作数上，自举报真正的语句起点），已在脚本里
  列 `POS_QUIRKS` 并写明原因。同一脚本新增 `--max-mismatch N`，`make test-sem` 与
  `scripts/ci_linux.sh` 改走 `--check-pos --max-mismatch 2`：把两条历史「同判定、
  首条错文不同」钉成基线（出现第三条即失败），位置差异则零容忍——门禁因此从
  「已知红」变成真正能拦住回归的绿灯。种子重生成 **5,276,072 字节 / SHA-256 `1B1F4C3AB1B9…`**，
  `build_selfhost.ps1` 三步全绿、`run_selfhost_compile_tests.py` 33 项全过、体积门禁
  `hello` 22,016 / `fib` 25,600（+0.0%）。

- **`bootstrap/stage1.c`：构建链不再需要 Python（2026-12-14）**：把 `vtcc.py --no-opt`
  对 `selfhost/codegen.v` 的输出（3,124,129 字节）随仓库提交，配 `build_selfhost.sh` /
  `build_selfhost.ps1` 与 `make bootstrap` / `make bootstrap-check`：种子 C →
  `bin/vlang-stage1` → 它编自己出 `bin/vlang`，每一步把 `-c` 重算的 C 与种子逐字节比较。
  Windows TCC 0.9.27 与 w64devkit GCC 15.2 上全链通过（种子 → stage1 → stage2 不动点 →
  `hello` 冒烟）；Linux 上种子可编、其生成的 C 与 `vtcc.py` 逐字节一致。种子平台中立
  （Linux 复算与 Windows 生成的字节相同），`.gitattributes` 用 `-text` 禁止换行转换。
  CI 增加 "C seed drift check"（`vtcc.py` 复算 + `cmp`）与一次免 Python 构建。
  已知边界：`selfhost/` 仍无 `sem.py` 的对应物，语义检查只在 Python 侧；
  4 GB 机器上编译 `selfhost/codegen.v` 会被 OOM kill（既有已知限制）。（该边界已在
  下一条解决。）

- **`selfhost/vsem`：语义检查移植进自举件（第二步 S1，2026-12-14）**：
  `sem.py` 的 `Analyzer` 重写成 V（声明表、作用域栈、参数 arity 与类型、不可变赋值、
  missing return、方法调用与 `Struct.new` 自动构造器、struct/interface 接收者判定），
  文案全部走 `selfhost/vsem/messages.v`。接进 `selfhost/codegen.v` 后，自举件对
  `x int = 'abc'`、未知函数等报 `vc: error: sem: ...` 并以 2 退出；覆盖不到的构造
  返回 unsupported 时按“不检查”继续生成，不误拒合法程序。新增 `selfhost/sem.v`
  （同一套检查的 CLI）与差分门禁 `tests/run_sem_diff_tests.py`（`make test-sem`，
  已进 CI）：331 个语料 accept=203 / reject=18 / unsupported=20 / mismatch=90 /
  skipped=95，**误拒为 0**，90 个 mismatch 全是 S2 待补的欠检（泛型参数、sum type
  构造与 match、闭包捕获、函数值调用、const 表达式、defer 嵌套、enum 运算等）。
  差分只比 `vc: error: ` 之后的正文——`vparse` 的 AST 没有 span，位置信息排在 S2 之后。
  种子随之重生成（3,592,559 字节，SHA-256 `318D2DFE090A…`），不动点复验通过，
  `bin/vlang` 由 4,496,896 涨到 5,254,144 字节；`make test-compile` 增加三项语义用例
  （19 → 24 项）。

- **`selfhost/vsem`：语义检查追平 Python 侧（第二步 S2，2026-12-15）**：
  S1 基线里 90 条「参照拒绝、自举件放行」的欠检全部补齐：`compatible`/`unalias`/
  `sum_cast` 类型相容与和类型转换、`match` 模式（重复模式、`else` 位置、enum/sum 穷尽）、
  泛型函数与泛型结构体字面量的形参绑定（`Pair[int]{...}` 逐字段按 `subst_type` 复核）、
  闭包按值捕获与函数值调用、`const` 表达式、default 参数、`defer` 嵌套与作用域、
  enum 运算与 `str`、interface 实现、多返回值（`a, b := f()`）、容器与方法的可变性、
  `$if T is` 只能出现在泛型函数里、`voidptr()` 与 unsafe 上下文、`C.*` 参数类型白名单，
  以及跨模块可见性（`import` 模块的 pub 字段/pub 方法、私有字段与私有方法拒绝、
  跨文件类型限定 `mod.Name`、嵌入字段提升到真正持有者）。
  差分门禁 `tests/run_sem_diff_tests.py` 现在 331 个语料
  **accept=213 / reject=116 / unsupported=0 / mismatch=2 / skipped=95，误拒仍为 0**；
  剩下 2 条是「同样拒绝、但报的是另一个错误」——`vparse` 的 AST dump 把 `fns` 按名字
  排序输出，Python 按声明序检查，两个错误都合法，只是谁先命中不同，已在
  `tests/run_sem_diff_tests.py` 的输出里单列。`tests/run_selfhost_compile_tests.py`
  24 项全过。

- **`selfhost/viropt`：自举件的中端常量折叠（第三步 S3，2026-12-15）**：新增
  `-O`/`--opt` 开关（默认关，种子与 F5 不动点比对都走默认路径，默认路径生成的 C
  与旧 `bin/vlang` 逐字节相同）。折叠口径比 Python 侧 `vlib/compiler/viropt.py` 更保守，
  只做确定安全的一档：整数字面量之间的 `+ - * / %` 与六个比较（两侧与结果都必须在
  32 位范围内，除零、`INT_MIN / -1`、`INT_MIN % -1` 一律不折）、布尔 `&& || == !=`、
  一元 `-` 与 `!`；**字符串拼接与 `len("abc")` 故意不折**（要先反解再重新转义）。
  语句级：`if` 条件折成布尔字面量后把选中分支 splice 到父语句表，`return/break/continue`
  之后的同层语句删除；常量传播只对**函数体内从未被重新赋值**的名字生效（见下方 Fixed）。
  实测：一个含 `6*7`、`if true`、`7/2`、`7%2` 的小样例（`run_selfhost_compile_tests.py`
  的 `opt_*` 用例自建）的 C 由 3,460 降到 3,083 字节、产物输出逐行相同；
  自举件自编译 C 由 5,241,791 降到 5,241,222 字节、TCC 产物由 7,573,504 降到
  7,569,920 字节——**收益只有千分之一量级**，因为编译器自身的 `if`/`for` 条件基本都不是
  字面量，能折的只有零散常量。这条结论一并写进 `roadmap.md`，不要再指望 `-O` 显著瘦身。
- **`selfhost/vcache`：自举件的内容寻址构建缓存（第三步 S3，2026-12-15）**：默认开启，
  key 是 SHA-256，覆盖 schema、kind、编译指纹（`selfhost/**/*.v` 与
  `vlib/compiler/crt` 全量文件摘要）、源文件绝对路径与原样路径、`cwd`、参与构建的
  flags，再混入源文件正文摘要；条目布局 `<root>/exe/<key 前两位>/<key>/`，内含
  `main.bin` 与 `meta.txt`（逐行 `schema`/`kind`/`key`/`artifact`/`artifact_sha`/`dep`/`dir`），
  先写 `.stage-<key>` 再 `rename` 落盘，半成品不会命中；命中时逐个复核产物摘要、每个
  依赖文件摘要与每个依赖目录下 `*.v` 集合摘要。CLI 增 `--no-cache`、`--cache-dir <path>`、
  `--cache-stats`（条目数 + 占用字节）、`--cache-clear`，环境变量 `VLANG_CACHE_DIR` /
  `VLANG_NO_CACHE`，默认根 `<repo>/.cache/build`（与 Python 侧缓存同根、格式独立，只缓存
  exe 不缓存 C）。为了让缓存与运行时能搬二进制，`vlib/os` 新增
  `copy_file`/`file_hash`/`file_size` 与对应的三个 C shim（`v_ffi_copy_file` 走
  `fopen rb/wb` 64KB 块，`v_ffi_file_sha256` 复用 `VHash` 流式接口，`v_ffi_file_size`
  走 `stat`）——`read_file` 遇 NUL 会截断，搬不了 exe。
  实测：首次 `built: ...`、二次 `built: ... (cache)`、`--cache-stats` 报
  `1 entries, 26985 bytes`、改源文件后 miss 且产物行为随之改变、`--cache-clear` 报
  `removed 2 entries`。`tests/run_selfhost_compile_tests.py` 由 24 项扩到 **33 项全过**
  （新增 `-O` 折叠/剪枝/体积/运行一致与缓存命中/统计/编辑失效/清理），种子重生成
  **5,241,791 字节 / SHA-256 `80B24D359DF3…`**，`build_selfhost.ps1` 三步全绿
  （stage1 复现种子、stage2 不动点一致、`hello` 冒烟），`bin/vlang.exe` 7,573,504、
  `bin/vlang-stage1.exe` 7,592,448、体积门禁 `hello` 22,016 / `fib` 25,600（+0.0%）、
  `run_sem_diff_tests.py` 仍 `331 cases accept=213 reject=116 unsupported=0 mismatch=2`、
  `run_selfhost_tests.py`：F5 三阶段不动点成立，F4 语料 **213 passed / 0 failed /
  0 unsupported / 216 skipped（Python 侧拒绝的语料）、两二进制输出 2/2 一致**。

### Fixed

- **词法器关键词表漏了 `struct`（S7，Linux `make test` 红）**：`examples/compiler/vlex.v`
  的 `kw()` 只认到 `continue`，`struct` 被当成标识符，于是 `tests/compare_tokens.sh`
  在 `examples/features/http_server.v` 上差了第 5 个 token（ASM 侧 `kind=5 val=11`、
  V 侧 `kind=1 val=struct`）。补上 `if s == 'struct' { return 11 }` 后 **37/37 全绿**
  （这个文件是 P5 才加入语料，之前没有用例踩到）。Windows 侧因为没有
  `compare_tokens.sh` 的入口，长期没暴露。

- **体积门禁在 gcc 格子里必然误报（S7）**：`run_size_gate.py` 走 `vcc.py`，而 `vcc.py`
  认 `$TCC`；gcc 格子把 `$TCC` 指向 gcc 时，它拿 gcc 产物（106,036 / 108,251 字节）
  去比 tcc 基线（22,016 / 25,600），必然 +380%。门禁现在先看选中的 C 编译器，
  非 TCC 直接打印 `size gate: skipped (gcc selected; the gate tracks the TCC product)`
  并以 0 退出——门禁的定义就是"默认 tcc 产物不许变胖"，gcc 产物由
  `run_selfhost_opt_bench.py` 量。

- **`size_matches_vcc` 只在 tcc 下成立（S7）**：`run_selfhost_compile_tests.py` 第 6 项
  要求自举驱动的 hello 产物与 `vcc.py` 的逐字节同尺寸。tcc 产物是可复现的，gcc 会
  写 PE 时间戳并做节对齐，两个路径差 23 字节（106,013 vs 106,036）就判红。现在
  tcc 下仍要求**严格相等**，其它编译器改用 2% 容差（与体积门禁同一口径）。

- **编译缓存套件被临时目录上层的 `v.mod` 污染（S7）**：本机 `F:\Temp\v.mod`（一个
  无关项目留下的）让 `_find_project_root` 把 `F:\Temp` 当成项目根，于是 temp 里的
  每个 fixture 都被当成"多文件 main 工程"，`hello.v` 与 `mod_app.v` 两个 `main` 撞成
  `duplicate declaration main`，21 个用例里 13 个红。缓存套件现在把 fixture 建在
  仓库的 `.cache/` 下（仓库本身没有 `v.mod`），根因与规避都写在了 `sandbox_root()`
  的注释里。

- **`-O` 编出的自举件自己崩（2026-12-15）**：`viropt` 把 `mut i := 1` 的值常量传播进
  `for i < args.len` 的条件，条件被焊成 `1 < args.len` 恒真，循环跑到 `args[2]` 越界
  （`vlang: array index out of bounds`，`--help` 一个参数就复现）。修法是先扫一遍函数体，
  把被 `x = ...`、`x++/--`、`x.f = ...` 改过的名字收进 `frozen` 集合，这些名字**永不传播**
  （`collect_assigned`；坑：解析器把赋值目标写成 `lit` 叶子，不是 `var`）。
- **`else if` 链在 `-O` 下整段丢失（2026-12-15）**：解析器把 `else if` 直接挂一个嵌套
  `if` 节点、不套 `block`，而 `viropt.branch()` 只认 `block`/`list`/`nil`，于是除第一支
  以外的所有分支被当成空分支删掉——`parse_args` 于是只认 `-h`，其余 flag 全失效。
  现已把 `if` 节点也视为一条语句表。
- **自举件 23 GB 内存回归（2026-12-15）**：`selfhost/vtrim` 的闭包用
  `queue = queue[..queue.len - 1]` 弹队列，而本项目运行时的数组切片是深拷贝
  （`v_slice` 逐元素复制），在 7 万项的队列上就是平方级分配——编译 `selfhost/codegen.v`
  峰值 24 GB 直接被 `VMSG_OOM` 打死，种子链整条断掉。改成下标游标 + 入队去重后
  峰值回落到 7.2 GB（S1 时约 3.7 GB，涨的是检查器本身），`build_selfhost.ps1` 三步
  全绿：种子重生成 **5,060,904 字节 / SHA-256 `0AE808E54009…`**，stage1 与 stage2
  重算的 C 与种子逐字节相同，`bin/vlang` 由 5,254,144 涨到 7,293,952 字节，
  `hello`/`fib` 体积门禁仍是 22,016 / 25,600（+0.0%）。
- **空类型化 map 字面量的默认值标签（2026-12-15）**：`map[string]string{}` 之前的
  `default_tag` 是 0（int），取不存在的键会拿到 int 0 而不是空串，`strings.split`
  这类入参当场段错误（自举件在 `x int = 'a'`、map 字面量等用例上 `-1073741819`）。
  运行时新增 `v_map_new_t(long long tag)`，Python 侧 `vtcc.py` 与自举件都按字段类型
  生成 tag。

## [0.5.0] - 2026-12-14

P4 收口版本：数据（JSON 值树）、网络（TCP/UDP/HTTP 客户端与服务端）、标准库的
`json`/`maps`/`flag`/`log`/`crypto`/`i18n` 与并发底座全部落地，并补上可观测性三件
（结构化日志、请求 ID、`panic`）与标准库公开 API 文档。自举件在此版本升级为可用
编译器：`bin/vlang` 不再只会出 C，而是像 `vcc.py` 一样一步编译到可执行文件；
顺带把编译产物的 `argv` 语义修回与 V 一致。

### Added

- **回归（v0.5.0 收口，2026-12-14，Windows TCC + GCC）**：C-only 320 项检查里 316
  通过、4 项自证跳过（`sqlite_basic` 缺库、`udp_roundtrip` 首包被丢），96 个成功
  用例各跑一遍优化开/关；词法器差分 450/450、AST 差分 425+25、C 生成差分 212/212
  （0 个 `unsupported`）、模块 83/83、安全 6/6、IR 7/7、缓存 21/21、版本 4/4、
  模块查找 5/5、自举驱动 19/19、conformance 19/19、体积门禁 `hello` 22,016 /
  `fib` 25,600（+0.0%）、自举 F4/F5 212+2 且三阶段 C 逐字节不动点；`tests/` 下 387 个
  `.v`，总回归 640 项。Linux 侧（4 GB 云主机，TCC 0.9.27 由 `scripts/setup_tools.py`
  从源码自建 + gcc 13）同一批改动复跑：C-only 在 TCC 与 GCC 下都是 318 通过、2 跳过、
  0 失败；模块 83/83、安全 6/6、IR 7/7、缓存 21/21、conformance 19/19、
  词法器 450/450、AST 425+25；C 生成差分 211/212，唯一失败是 `selfhost/codegen.v`
  自生成被 4 GB cgroup 终止（v0.4.0 基线在同一点同样 OOM，属 64 位内存下限而非本版
  回归）。Linux 复跑另外抓出 7 个 Windows 单侧看不见的缺陷，见下方 `### Fixed`。

- **结构化日志（P4-8a，2026-12-14）**：`vlib/log/structured.v` 给 `Logger` 加了
  `Field{key,value}` 有序字段、`set_request_id`、文本行 `line_fields_at`/`emit` 与
  JSON 行 `json_fields_at`/`emit_json`。两种形态共用同一份字段：文本是
  `msg key=value`（值满足 `[A-Za-z0-9_-. :/@+,=]` 就不加引号，否则加引号并转义
  `\" \\ \n \r \t`），JSON 把其余控制字节转成 `\u00XX` 并保字段顺序（允许重复键）。
  带显式时间戳的 `*_at` 版本是纯函数，输出可金标准比对；`set_timestamps(false)` 时
  JSON 的 `ts` 为空串、`prefix` 为空时整个成员省略。用例
  `tests/c_only/stdlib/log_structured.v`。
- **`panic` 内建与栈线索（P4-8b，2026-12-14）**：语义层登记 `panic(msg)` 为 `void`，
  代码生成把当前函数名（方法与 lambda 也覆盖）一并烧进调用，运行时 `v_panic` 打印
  `vlang: panic: <msg>` + `  at <函数名>` 并以退出码 2 结束，空消息打印
  `(no message)`；`VLANG_PANIC_TRACE=1` 额外输出 3 条原始返回地址（未符号化，GCC
  产物才有，TCC 打一行说明）。行号不做：源行号没有传到代码生成器，硬凑会给出
  不可信的数字。`selfhost/codegen.v` 逐字镜像，`run_cgen_diff_tests.py` 211 例全绿；
  用例 `tests/c_only/panics/panic_exit.v`（拉子进程触发，主进程比对 stderr）。
- **JSON 1,000 条往返用例（P4-8c，2026-12-14）**：`tests/c_only/json/json_roundtrip1000.v`
  造 1000 条嵌套记录（含转义引号、浮点、数组、嵌套对象、null），编码成 114 KB
  文本再解析回树，逐字段核对 0 处错位、`id` 求和 499500、重编码长度一致；只打印
  摘要与首尾两条抽样，TCC 与 GCC 输出逐字一致。
- **标准库公开 API 文档（P4-8d，2026-12-14）**：`docs/stdlib.md` 覆盖 17 个模块的公开
  签名、语义坑（切片是副本、`read_file` 失败返回空串、`Chan` 传 `i64` 位模式、闭包
  捕获要写捕获列表等）、语言内建表与每个模块的可跑用例指路；README/README.en 挂链接。
- **`net` 组可用环境变量换地址（2026-12-14）**：四个碰套接字的用例改读
  `VLANG_TEST_HOST`，不设时仍是原来的 `127.0.0.1`；设了就由客户端连该地址、服务端绑
  `0.0.0.0`，断言改成与主机无关（peer 串按 `ends_with(':port')` 比）。这样在
  “回环入站被系统拦掉”的机器上也能把 `net` 组跑绿。
- **`vlib/net/http` 服务端（P4 网络，2026-12-14）**：与客户端同模块的 `server.v`，
  复用 `Request`/`Response`/`Header`。解析与拼装全是纯函数（`parse_request`、
  `path`/`query_param`/`form_param`/`cookie`、`status_text`、`content_type_of`、
  `response_text`、`static_response`），socket 只在 `serve_conn` 里出现，因此
  没有回环也能单测。handler 是 `fn (Request) Response` 的函数值（`pub type Handler`
  别名 + `serve(host, port, handler)`），闭包可以直接带着路由表进函数；`Server.run()`
  是 accept 循环，`serve_one()` 处理一个连接便于嵌入。响应侧始终补 `Content-Length`
  与 `Content-Type`，`Set-Cookie` 允许多条，`static_response` 按扩展名给类型并丢弃
  `..` 段。HTTP/1.1 默认 keep-alive，收到 `Connection: close` 或对端关闭才收尾。
  限制：请求正文只认 `Content-Length`（不收 chunked 请求），无 gzip、无 Date 头。
  handler 走接口（`pub interface Handler { handle(req Request) Response }`）而不是
  函数值：本子集的结构体字段既不能存 interface 值、也不能存带 `net.http.Request`
  的函数类型，所以 `Server` 只持监听器，handler 作为 `run`/`serve_one` 的入参传入。
  用例 `tests/c_only/stdlib/http_server.v`（46 行输出，TCC 与 GCC 逐字一致）；
  示例 `examples/features/http_server.v` 起在 19420 端口，用 Python `http.client`
  实测 200/404、`Content-Type`、`Content-Length`、`Set-Cookie`、查询串与表单参数
  全部符合预期。
- **回归**（HTTP 服务端批次）：非网络 C-only 300 项通过、2 项跳过（`sqlite_basic`
  缺库）；词法器差分 445/445、AST 差分 420+25、C 生成差分 209/209、模块 83/83、
  安全 6/6、IR 7/7、缓存 21/21、版本 4/4、模块查找 5/5、自举驱动 19/19、
  conformance 19/19、体积门禁 `hello` 22,016 / `fib` 25,600（+0.0%）全绿；
  `tests/` 下 385 个 `.v`，总回归 634 项。`net` 组 12 项仍待回环恢复后复跑。

- **`vlib/i18n` 多语对照文案表（P4 标准库，2026-12-14）**：整张表是一份 CSV，
  第一列 key、其余列 locale，表头写语言名，**同一句话的各语种并排在同一行**——
  这是为了人工对照与查漏：`missing()` 逐条列出空格（`key<TAB>locale`）、
  `coverage()` 给每列 `filled/total`、`table()` 按东亚字符双宽的规则打印对齐的
  对照表（空格显示 `—`）。读取侧 `load_text`/`load_file` 返回 `(Catalog, err)`，
  支持标准 CSV 引号与 `""` 转义、`#` 注释与空行、CRLF；重复 key、空 key、
  列数超出表头、重复 locale、读不到文件都有带行号的文案（全部在
  `vlib/i18n/messages.v`）。取词侧 `tr(locale,key)` 的回退链是
  locale（`zh-CN` 退 `zh`）→ `en` → 第一个非空列 → key 本身，界面不会出现空白；
  `tr_args` 填 `{0}`/`{1}`，`trn(locale,key,n)` 先找 `key|one`/`key|other`
  再退回 `key`，都替换 `{n}`；`plural_suffix` 让中日韩越泰印尼永远走 `other`。
  `negotiate(accept_language, supported, fallback)` 按出现顺序挑第一个受支持语言
  （不解析 q 值权重）。用例 `tests/c_only/stdlib/i18n_messages.v`（48 行输出，
  覆盖回退链、复数、插值、引号转义、7 条错误文案与整张对照表）；示例
  `examples/features/{i18n_csv.v,messages.csv}` 是一份可运行的中英日对照表，
  故意留一格 ja 演示 `missing()`。
- **`vlib/crypto` 摘要与随机（P4 标准库，2026-12-14）**：`crypto.sha256.hexhash`、
  `crypto.hmac.hex`/`verify`、`crypto.rand.hex` 三个子模块照官方命名分目录。
  轮函数、填充、key 压缩、keyed digest 两轮计算都在运行时 `crt/funcs.c` 里，原因
  直白：本子集完全没有位运算（`& | ^ ~`），纯 V 写不出摘要。随机源优先系统：
  Windows 动态加载 `bcrypt.dll` 的 `BCryptGenRandom`（不新增链接依赖），其它平台
  读 `/dev/urandom`；两者都拿不到时退回"时钟 + 计数器"混合，能区分值但不适合当密钥。
  `hmac.verify` 长度不同立刻 false，其余按恒定工作量逐字节比较。用例
  `tests/c_only/stdlib/crypto_hash.v`（15 行输出）：FIPS 180-4 与 RFC 4231 向量，
  另加 1,000 字节 `'a'`（跨 16 个块）与 80 字节 key（走压缩分支）两例，期望值由
  本机 Python `hashlib` 对照生成；随机行只断言长度/十六进制字符/两次不同。
- **`vlib/net/http` HTTP/1.1 客户端（P4，2026-12-14）**：模块目录照官方命名落在
  `vlib/net/http/`（`import net.http`），由 `parse_url`、`Request`/`Response`、
  `get/post/send` 组成。`Url{scheme,host,port,path,query}` 只认 `http://`，
  `https://` 明确报 "没有 TLS"，其它 scheme 报错并回显；`send` 先连
  `net.connect`（最多 20 次重试）再 `set_timeout`（默认 10 s），请求头带
  `Host`/`User-Agent`/`Accept`/`Connection: close`，有正文才发 `Content-Length`。
  响应按三种定界方式读正文：`Content-Length`（循环 `read_upto` 到够数，短读报
  "want N got M"）、`Transfer-Encoding: chunked`（十六进制长度行 + 数据 + CRLF，
  末块吃掉 trailer）、两者都没有则读到对端关连接。头是保序的 `[]Header`，
  `header(name)` 大小写不敏感取第一个，`set_cookies()` 按出现顺序取全部
  `Set-Cookie`；`ok()` 是 2xx，`reached()` 是"有响应但可能非 2xx"。诊断文本全部在
  `vlib/net/http/messages.v`。限制写在文件头：正文是 C 字符串，含 NUL 的二进制体会
  截断；没有代理、重定向、keep-alive 复用、IPv6 字面量。用例
  `tests/c_only/net/{http_url,http_client}.v`（11/11 行输出，前一个不开套接字只验
  URL 切分与响应取值语义，后一个对着本地假服务器验五种响应 + 三条错误路径）。
- **`vlib/net` UDP（P4，2026-12-14）**：`udp_bind(host, port)` 返回 `UdpSocket`，
  方法 `ok/err/local_port/send_to/recv_from/peer/set_timeout/close`；port 传 0 由 OS 分配，
  用 `local_port()` 读回。运行时新增 `v_net_udp_bind/port/send_to/recv_from/peer/timeout/close`，
  句柄是 `VUdp` 记录（套接字 + 上一次收包的发送方），因为 FFI 一次只回传一个值；
  因此一个套接字只给一个读者，多线程共用会让 `peer()` 抖动。`recv_from` 先收进 64 KB
  暂存再截断到 `max`，避免 Windows 丢包报错与 POSIX 截断的语义分叉；超时/失败返回空串，
  错误码仍由 `error_text()` 翻文案。用例 `tests/c_only/net/udp_roundtrip.v`（25 行输出，
  覆盖绑定/收发/回包/连发顺序/截断/主机名/超时/非法地址）。
- **`vlib/maps`（P4 基础库，2026-12-14）**：`keys_sorted_str/keys_sorted_int`、
  `has_key(_int)`、`get_or(_int)`、`clone_str/clone_int`、`merge_str/merge_int`、
  `sum_int`、`equal_str`、`pairs_str/pairs_text/from_pairs`（`key=value` 往返，只在
  第一个 `=` 处切分）、`values_sorted_int`。没有泛型，字符串/整数各一套；返回新 map
  的函数不改动入参。
- **`vlib/flag`（P4 基础库，2026-12-14）**：Go 风格解析器。`new_flagset` 加
  `bool_flag/int_flag/string_flag` 定义，`parse(argv)`/`parse_os_args()` 解析，
  `get_bool/get_int/get_string/is_set/args/help_requested/error/usage_text` 读取。
  支持 `-x`/`--x`/`-x=v` 与空格分隔取值、bool 的 `=false/=0`、`--` 终止、
  `-h/--help` 只置标志位；`parse_int/parse_bool` 单独导出。错误文案全部在
  `vlib/flag/messages.v`。
- **`vlib/log`（P4 基础库，2026-12-14）**：`new_logger(prefix)` 与
  `debug/info/warn/error`，级别过滤（`level_debug..level_error`，默认 info）、
  stdout/stderr 切换、可关时间戳；`timestamp_text(unix 秒)` 用 Howard Hinnant 的
  `civil_from_days` 走纯整数运算，不依赖 libc `localtime`，`set_utc_offset` 只调整
  渲染偏移；`line_at(level, msg, ts)` 是确定性入口。级别名在 `vlib/log/messages.v`。
- **测试**：`tests/c_only/stdlib/{maps_helpers,flag_parse,log_format}.v`
  （20/37/23 行输出），成功用例 83 → 86、C-only 检查 294 → 300。

- **线程与同步（P3-1）**：`crt/funcs.c` 新增 `v_thread_start_bits`/`v_thread_join`/
  `v_thread_id`/`v_thread_sleep`、`v_mutex_*`、`v_cond_*`、`v_wg_*`、`v_counter_*`，
  以及 `v_use_threadsafe_alloc`/`v_threadsafe_alloc_on`。Windows 只用 TCC 能导入的
  kernel32 原语（`CRITICAL_SECTION` + 事件对象），POSIX 走 pthread；详细取舍与实测
  见 `docs/threads.md`。
- **`vlib/thread`**：`spawn(fn ())` → `Thread`，`join`/`id`/`sleep(ms)`。函数值以位模式
  交给运行时（`i64(f)` → C 侧重建 tag 20 的 `Value`），因为本编译器的 FFI 只搬标量。
- **`vlib/sync`**：`Mutex`、`Cond`、`WaitGroup`、`Counter`，每个只包一个 `voidptr` 句柄，
  结构体按值拷贝即共享状态；`Counter.add` 返回旧值。
- **`vlib/runtime`**：`use_threadsafe_alloc()`、`threadsafe_alloc_on()`——起线程前把
  `v_alloc` 一族切到一把锁后面（arena 分配器不变）。
- **测试**：`tests/c_only/threads/` 三个用例（`sync_basics`、`thread_spawn` 4 线程×5,000、
  `cond_var` 生产者/消费者），成功用例从 72 增至 75、C-only 总数 272 → 278。
- **消息目录**：`VMSG_THREAD_FAILED`、`VMSG_MUTEX_FAILED`、`VMSG_COND_FAILED` 三条
  进入 `crt/messages.h`，C 侧只引用常量。
- **一步编译到可执行文件**：`bin/vlang hello.v` 直接出 `hello.exe`（Windows）/
  `hello`（POSIX），中间 C 与裁剪后的 `funcs.c`/`messages.h` 写在产物旁边、默认
  编译完即清理。参数：`-o <path>`、`-c`（只出 C，与 `vtcc.py --no-opt` 逐字节
  相同）、`-k`（保留中间文件）、`--cc tcc|gcc|clang|<path>`、`-v`、`-h`。
  仓库根由 exe 位置反推（向上找 `vlib/compiler/crt/funcs.c`），所以在任意目录
  调用都行。退出码：参数 2、解析 3、找不到运行时 5、C 编译器失败 6。
- **`selfhost/vdriver`**：命令行解析（`Opts`/`parse_args`）、产物命名、仓库根定位、
  C 编译器发现（`TCC` 环境变量 → `third/tcc/tcc.exe` → 裸 `tcc`）与命令拼装；
  全部文案集中在 `messages.v`，代码里只引用常量。
- **`selfhost/vtrim`**：`vlib/compiler/rt_trim.py` 的 V 重写，按可达性裁掉程序用不到
  的运行时 helper，输出与 Python 侧逐字节相同——所以自举产物与 `vcc.py` 路径的
  字节数一致（`hello` 22,016）。
- **运行时**：`v_exe_path()`（Windows `GetModuleFileNameA`、POSIX `/proc/self/exe`），
  `vlib/os` 新增 `executable()` 与 `system(cmd)`。
- **`tests/run_selfhost_compile_tests.py`（`make test-compile`）**：19 项检查覆盖上面
  整条链——默认命名、`-o` 带空格路径、`-c`/`-k`、中间文件清理、与 Python 的 C 和
  裁剪 `funcs.c` 逐字节对拍、产物字节数、模块工程、错误退出码、`-v`。

- **OS 层时间 `vlib/time`（P3-2）**：`now_ms`/`unix`/`mono_ms`/`elapsed_ms`/`sleep_ms`。
  Windows 的 `kernel32.def` 没有 `GetTickCount`，单调时钟只能走
  `QueryPerformanceCounter`（实测频率 10,000,000，`Sleep(200)` 量到 208 ms）；
  POSIX 走 `clock_gettime`。
- **TCP `vlib/net`（P3-2）**：`TcpListener`/`TcpConn` 的 `listen`/`accept`/`connect`/`write`/
  `read_line`/`read_upto`/`set_timeout`/`close`、`resolve`（先 `inet_addr` 再
  `gethostbyname`）、`error_text`。TCC 0.9.27 不带 winsock 头文件，声明手写、
  调用约定用 `__attribute__((stdcall))`；`ws2_32` 导入库由
  `tcc -impdef ... -o third/tcc/lib/ws2_32.def` 本地生成，**不入库**。`vcc.py` 在
  Windows 上追加 `-lws2_32`。用例 `tests/c_only/net/tcp_echo.v`、`time_and_dns.v`。
- **100 并发 echo（P3-4）**：`tests/c_only/net/tcp_echo100.v`——监听线程串行 accept 并给每个
  连接开处理线程，100 个客户端线程各自往返，输出 `clients=100 / ok=100 / handled=100`。
- **请求级 arena（P3-3）**：`runtime.scope_begin(n)` / `scope_end()` / `arena_live()` /
  `arena_depth()`。作用域可嵌套 LIFO，最外层结束时自动关掉 arena，显式 `use_arena()`
  开的不受影响；释放字节数按“回退前 live − 回退后 live”计算。用例
  `tests/c_only/runtime/arena_scope.v` 与 `soak_short.v`（20,000 轮，收尾 live=0）。
- **通道 `sync.Chan`（P3-4）**：有界环形缓冲 + 互斥量 + 条件变量，
  `send/try_send/recv/try_recv/last/len/closed/close/free`；载荷是 64 位比特，容量至少 1。
  唤醒一律 `broadcast`——发送方与接收方共用一个条件变量，Windows 自动复位事件下普通
  `signal` 会被另一侧抢走并造成永久睡眠（4 生产者 + 容量 1 可复现）。用例
  `tests/c_only/runtime/chan_ring.v`。
- **运行时动态加载与 `vlib/sqlite`（P3-5）**：`LoadLibraryA`/`GetProcAddress`/`FreeLibrary`
  与 `dlopen`/`dlsym`/`dlclose`，链接期不依赖被加载的库；`sqlite.open_lib/exec/query_int/
  query_text/has_row/error/close`。踩坑：CPython 自带的 `sqlite3.dll` 用
  `SQLITE_OMIT_AUTOINIT` 编译，直接 open 会空指针崩溃，包装器先调 `sqlite3_initialize`。
  用例 `tests/c_only/ffi/sqlite_basic.v`（缺库时打印 `SKIP:`）。
- **安全基线（P3-6）**：`tests/safety/` 六个用例 + `tests/run_safety_tests.py`
  （`make test-safety`）。数组/字符串下标、切片越界、除零必须退出码 2 并打印目录文案；
  map 缺键读零值、64 位整数按补码回绕必须有确定输出。
- **测试口径**：`run_c_only_tests.py` 支持用例打印 `SKIP:` 记跳过（本机 sqlite 2 项跳过），
  并在链接时补平台库（Windows `-lws2_32`、POSIX `-lm -lpthread`），与 `vcc.py` 对齐。
- **文档**：新增 `docs/runtime.md`（时间、socket、arena、动态加载与 SQLite、安全基线）；
  `docs/threads.md` 增补通道一节；`vlib/README.md` 增 `time`/`net`/`sqlite` 与 `Chan`。
- **`vlib/json`（P4-1）**：JSON 值树 + 解析 + 编码。`parse(text) (Value, string)` 一次
  走完，失败返回 `(null, 错误文本)`；`Value` 提供 `kind_name/is_null/as_bool/as_int/
  as_float/as_string/len/at/get/has/keys/str`，可变端 `push/set`；构造器
  `nullv/of_bool/of_int/of_float/of_string/array_of/empty_array/empty_object`，`encode`
  是 `str()` 的自由函数形式。对象用“键数组 + 值数组”而不是 `map[string]Value`
  （模块解析器会把递归类型里的 `Value` 限定成 `json.Value`，map 值类型仍是裸
  `Value`），顺带保住插入顺序；数字区分 int/float，float 打印成 `2` 时补 `.0`；
  `\uXXXX` 支持代理对，非法标量变 U+FFFD；深度上限 64。文案全部进
  `vlib/json/messages.v`。用例 `tests/c_only/json/json_basic.v`（27 行输出）。
- **`vlib/strings`**：新增 `byte_at(s, i)`（`runtime.load_u8` 的包装，因为 `s[i]`
  返回单字符字符串、`int(s[i])` 恒为 0）与 `from_codepoint(cp)`；运行时新增
  `v_str_from_cp`（UTF-8 编码 1–4 字节，代理/越界变 U+FFFD）。
- **修复：单段插值不转字符串**。`s := '${f}'` 原先编译成 `Value v_s = v_f;`，
  变量里躺的是 float，随后 `.len`/`.index` 直接按字符串读指针，0xC0000005。
  `vtcc.py` 新增 `istr_part`，`value_for` 未做转换且类型不是 `string` 时包一层
  `v_to_str`；`selfhost/codegen.v` 同步（`v_to_str` 对字符串是恒等，双重包裹无害）。
- **修复：多返回值调用的实参被误报未使用**。`u, e := f(t)` 只检查返回类型、
  不检查实参，`t` 因此永远 `unused`。`sem.py` 的 `mvardecl`/`massign` 分支补一遍
  实参类型检查（顺带也能报出实参类型错误）。
- **回归**：C-only 294 项检查（292 通过、2 跳过）、词法器差分 420/420、AST 差分
  395+25、C 生成差分 197/197、自举 F4/F5 197+2 且三段 C 不动点、安全基线 6/6、
  自举驱动契约 19/19、模块 83/83、conformance 19/19、体积门禁
  `hello` 22,016 / `fib` 25,088 全绿；`tests/` 下 374 个 `.v`，总回归 614 项。
  自举产物 `bin/vlang.exe` 4,308,992 字节。

- **修复：插值/实参的求值顺序不再是未定义行为**（2026-12-14）。多层插值原先展开成
  `v_add(v_add(v_str("a="), f()), g())`，C 不规定实参求值顺序：TCC 从左到右、
  GCC（x86-64，`-O0` 亦然）从右到左，于是 `'e1=${fs.parse(x)} ${fs.error()}'` 在 GCC 下
  先读 `error()`、再解析，读到旧值。现在 `vtcc.py` 的 `CGen` 增加 `seq_id`/`no_hoist`
  与 `istr_pure`/`hoist`：有副作用的操作数一律落成 `Value v_seq_N = ...;` 语句，
  按源码顺序插在表达式生成处；纯操作数（字面量、变量、字段读取）保持内联，不长胖。
  覆盖面：多段插值的每个 part、二元运算两侧、定参与变参实参、`args_for`/`call_values`。
  两处例外值得记住：`&&`/`||` 的右操作数保持内联（提前求值会破短路语义，用 `no_hoist`
  计数保护）；`arr << f()` 的右操作数交给 `value_for` 打包，若同时 hoist 会调两次。
  `selfhost/codegen.v` 逐字镜像（含 `G` 新增 `seq_id`/`no_hoist`、自由函数 `istr_pure`、
  方法 `hoist_expr`，以及 `method_args`、struct 的 `push`、函数字段调用、接口方法调用
  四处实参循环），`run_cgen_diff_tests.py` 202 项逐字节相同。
  验证：`--cc gcc` 的 C-only 从 298/302 变为 **300 通过、2 跳过、0 失败**，与 TCC 完全对齐；
  新用例 `tests/c_only/control_flow/eval_order.v` 用记录调用轨迹的方式钉住左到右顺序
  （TCC 与 GCC 输出逐字相同）。
- **修复：`arr << f()` 实参被求值两次**（同上）：`v_arr_pushv` 的值走 `value_for`，
  早先的 hoist 版本又在前面算了一遍 `expr`。现在数组 push 分支先判类型再决定是否 hoist；
  这个坑让自举件自身编译出错（`bin/vlang` 编任何输入都报 `parse error`），
  是本次回归里最贵的一次定位。
- **修复：`f(x)` 里方法值/泛型调用的实参重复生成**：`call()` 早先会为 `lookup_fn_method`
  与泛型分支先算一遍 `expr`，分支内再用 `args_for` 算一遍；lambda thunk 与 hoist 临时变量
  因此各被发一次。现在这两类名字直接跳过预求值。
- **回归**：C-only 304 项检查（302 通过、2 跳过、0 失败，TCC 与 GCC 同结果）、词法器差分
  430/430、AST 差分 405+25、C 生成差分 202/202、自举 F4/F5 202+2 且三段 C 不动点、安全基线
  6/6、自举驱动契约 19/19、模块 83/83、conformance 19/19、IR 7/7、缓存 21/21、版本 4/4、
  模块查找 5/5、体积门禁 `hello` 22,016 / `fib` 25,600（hoist 临时变量带来的 512 字节已更新
  基线）全绿；`tests/` 下 379 个 `.v`，总回归 624 项。自举产物 `bin/vlang.exe`
  4,489,728 字节（+180 KB，同样来自临时变量）。

- **修复：自举件在 Windows 上链不出 socket 程序**（2026-12-14）。`vcc.py` 在 Windows
  上始终补 `-lws2_32`，而 `selfhost/vdriver/driver.v` 的 `build_cmd` 只补了 Unix 的
  `-lm -lpthread`，于是 `bin/vlang` 编译任何 `import net` 的程序都停在
  `tcc: error: undefined symbol '_WSAStartup@16'`。现在 Windows 分支同样补
  `-lws2_32`（没有 socket 调用的程序不留导入项，体积门禁不受影响）。
- **回归**：C-only 非网络 294 项实测通过、2 项跳过（`sqlite_basic` 缺库），`net` 组
  6 个用例（12 次调用，含新增两个 HTTP 用例）待复跑；词法器差分 434/434、AST 差分
  409+25、C 生成差分 204/204、安全基线 6/6、模块 83/83、conformance 19/19、IR 7/7、
  缓存 21/21、版本 4/4、模块查找 5/5、体积门禁 `hello` 22,016 / `fib` 25,600 全绿；
  `tests/` 下 381 个 `.v`，总回归 628 项。自举 F4/F5 未在本轮复跑（语料含 `net` 用例，
  见 Known issues）。
- **回归**（crypto 批次）：非网络 C-only 296 项通过、2 项跳过（`sqlite_basic` 缺库），
  `net` 组 12 次调用仍待回环恢复后复跑；词法器差分 438/438、AST 差分 413+25、
  C 生成差分 205/205、安全基线 6/6、模块 83/83、自举驱动契约 19/19、conformance 19/19、
  IR 7/7、缓存 21/21、版本 4/4、模块查找 5/5、体积门禁 `hello` 22,016 / `fib` 25,600
  全绿（运行时新增约 200 行摘要/随机代码全被裁剪掉，`bin/vlang` 编 `hello` 也是
  22,016 字节）；`tests/` 下 382 个 `.v`，总回归 630 项。
- **回归**（i18n 批次）：非网络 C-only 298 项通过、2 项跳过（`sqlite_basic` 缺库），
  `net` 组 12 次调用仍待回环恢复后复跑；词法器差分 442/442、AST 差分 417+25、
  C 生成差分 207/207、模块 83/83、安全 6/6、IR 7/7、缓存 21/21、版本 4/4、
  模块查找 5/5、体积门禁 `hello` 22,016 / `fib` 25,600（+0.0%）全绿；`tests/` 下
  383 个 `.v`，总回归 632 项。示例 `examples/features/i18n_csv.v` 的三十六行输出
  与对照表已人工核对（含一格故意留空）。

### Known issues

- 已知偶发：`run_lexer_diff_tests.py` / `run_ast_diff_tests.py` 偶尔报 1–3 个
  `V: <missing>`（每次文件不同、重跑即绿），属内存压力下的环境抖动。
- `tests/c_only/net` 的用例依赖本机回环 TCP。若回环异常（监听已建立、对端却收不到
  SYN，2026-12-14 在 Windows 本机出现过一次），该组表现为**卡住**而不是失败；
  这类故障与代码无关，重启或换机后复跑即可。当天用三段对照定性：V 客户端连
  Python 服务端成功、Python 客户端连 V 服务端超时、V 连 V 也超时，而**纯 gcc
  编的 C 监听程序在 `127.0.0.1` 上同样收不到连接**、把服务端改绑 `0.0.0.0` 后从
  局域网地址连接完全正常——因此判定为操作系统/安全软件层的回环入站拦截。
  同一台机上 UDP 更狠一步：绑 `0.0.0.0` 后发往本机局域网地址的首个数据报收不到，
  所以 `udp_roundtrip` 在 `VLANG_TEST_HOST` 模式下自己打印 `SKIP:` 退出。
- 本机 git 的 https 也有一个独立坑：自带 libcurl 是 `AsynchDNS`（解析线程）构型，
  在本机每次真实域名解析都卡满约 21 秒再报 `getaddrinfo() thread failed to start`，
  而系统 `curl.exe`、python、OpenSSH 解析同域名都是毫秒级；另外
  `C:\Program Files\Git\etc\gitconfig` 写着 `http.sslbackend=openssl`，但该安装只
  带 `schannel`。临时处置：全局 `http.sslBackend=schannel` +
  `http.curloptResolve` 钉 IP（`.scratch/git-repin.ps1` 可重钉），长期办法是换 SSH 远程。
- 局部变量名不能与运行时辅助函数撞名：C 生成器把局部变量写成 `v_<name>`，
  名字取 `eq`/`add`/`neg` 之类会与 `v_eq`/`v_add`/`v_neg` 撞车，报错停在 C 行号上
  （`function pointer expected`）。改名即可（本次把 `sep` 而不是 `eq` 用在新代码里）。
  曾尝试在 sem 阶段按名字直接拒绝，但自举解析器自己就用 `neg`/`sub` 做局部名，
  一刀切会把自举编译打断，故只记档不做检查。

### Changed

- **`net` 组可以用 `VLANG_TEST_HOST` 换个地址复跑**：`tcp_echo`、`tcp_echo100`、
  `http_client`、`udp_roundtrip` 四个碰套接字的用例改成先读环境变量——不设就是原来
  的 `127.0.0.1`（服务端也只绑回环），设了就客户端连该地址、服务端绑 `0.0.0.0`；
  断言只看端口不看地址（peer 串按 `ends_with(':port')` 比），所以期望输出与主机无关。
  本机因此第一次把 `net` 组真跑了一遍：TCP 与 HTTP 10 项全过，UDP 两项自证跳过。
  C-only 最新实测 314 项检查里 310 通过、4 跳过（另一个跳过是缺 sqlite3 库）。
- **POSIX 链接补 `-lpthread`**：`vcc.py`、`selfhost/vdriver` 的 `build_cmd`、
  `tests/run_module_tests.py` 一起加；Windows 路径不变。
- **开发期临时文件收进项目**：探针 `.v`、生成的 C、一次性 exe 与 git 临时索引统一放
  `.scratch/`（已进 `.gitignore`）；此前散落在 `D:\` 根的 68 个调试件已清理。
- **删掉 `_wintest2/`**：`d26cdb1 initial` 误提交的 Windows 自举语料快照（58 个文件、
  含一个 `v001.exe`），与 `examples/`、`tests/` 完全重复且全仓无引用。
- **`dist/` 只留历史 release notes**：v0.2.1 的 `vlang.linux`/`vlang.win.exe`、
  `SHA256SUMS.txt` 以及 `dist/verify/` 里的第二份副本一并删除（当前已是 0.4.0，
  二进制属于可再生产物）。
- **运行时裁剪的新约束（写进 `docs/threads.md`）**：`rt_trim.py` 把非函数文本全部保留、
  并把其中标识符当根，所以运行时里不能把函数前置声明成 `static X f(...);`，也不能用
  `#if` 拆开写同一函数的签名。P3-1 两次踩线（文件级 vtable、条件编译的线程入口签名）
  分别让 `hello` 涨到 24,064 与 22,528 字节，改法已落到代码：vtable 挪进函数内
  `static`、线程入口签名收成 `V_THREAD_RET` 宏。修完 `hello` 22,016、`fib` 25,088。
- **编译产物的 `argv` 语义修正（对既有程序可见）**：此前后端把程序自身的源文件
  路径硬塞进 `argv[1]`，于是 `os.args()` 是 `[exe, 源文件, 真参数...]`；现在与 V
  一致，`argv[1]` 就是第一个真参数，`os.args()` 是 `[exe, 真参数...]`。
  受影响的是 `selfhost/lex.v`、`selfhost/parse.v`、`selfhost/codegen.v` 与
  `tests/modules/vlib_os/main.v`，全部已随本次改动调整。
- **`vtrim` 对 MB 级文本的处理**：运行时没有缓存字符串长度，`s[i]`、`s[a..b]`、
  `s.len` 内部都要 `strlen(整串)`，逐字符扫一遍就是平方级（实测 437 KB 需要 15 s，
  2.9 MB 跑不完）。改为先用 C 层 `split('\n')` 切行（只在入口算一次长度），再逐行
  扫描，2.9 MB 降到约 12 s，自举三段因此重新可跑。

### Fixed

- **Linux 上 `funcs.c` 编不过：`VCond` 重复定义（2026-12-14）**：条件变量那段的
  Windows `typedef struct VCond` 落在 `#if defined(_WIN32)` 外面，POSIX 版本才在
  `#else` 里；Windows 侧 `#else` 整段被预处理器丢掉，所以一直没暴露，Linux 上两个
  typedef 同时可见，gcc 直接报 `redefinition of 'struct VCond'`，自举
  `selfhost/codegen.v` 连编译都过不去。现在两个 typedef 各自待在分支内。v0.4.0 的
  代码同样有这个 bug（拿 231d346 打同一个补丁后编译才通过），属于 P3 引入、Linux
  侧当时没跑到并发段所致。
- **C-only 用例套件补单例超时（2026-12-14）**：`tests/run_c_only_tests.py` 原先对用例
  进程没有任何时限，`chan_ring` 在 TCC 32 位下偶发死锁时整轮回归会永远停在那里
  （CPU 0.02 s、纯阻塞，20 次单独重跑全过）。现在每个用例 120 s 上限
  （`VLANG_CASE_TIMEOUT` 可改），超时报 `FAIL(timeout)` 并继续跑后面的用例。
- **`strings.join` 由平方级改成 `O(n log n)`（2026-12-14）**：原实现逐个 `+` 累加，
  运行时不回收内存（还没有 GC），于是每个中间串都留在堆上。新加的 1000 条 JSON
  往返用例在 64 位 Linux 上因此把内存吃到 3.6 GB 被 OOM 杀掉；改成把区间对半切开
  再拼之后同一用例峰值 **38 MB**，输出逐字节不变。`Builder.str()` 走同一个 `join`，
  所以解析大文件、拼大响应的路径一起受益。
- **生成 C 的前三行加了 POSIX 声明（2026-12-14）**：`#if !defined(_WIN32) &&
  !defined(_POSIX_C_SOURCE)` / `#define _POSIX_C_SOURCE 200809L` / `#endif`。
  严格 `-std=c99`（测试套件就是这么编的）下 `clock_gettime`、`CLOCK_MONOTONIC`、
  `getaddrinfo`、`pthread_*` 都是隐藏的，`time`/`net` 相关用例在 Linux 上直接
  `CLOCK_MONOTONIC undeclared`。三行放在所有 `#include` 之前，FFI 头文件也覆盖到；
  `vtcc.py` 与 `selfhost/codegen.v` 逐字同步，C 生成差分不受影响。
- **两个 runner 的 TCC 路径按平台取（2026-12-14）**：`run_cgen_diff_tests.py` 与
  `run_ir_tests.py` 原先硬编码 `third/tcc/tcc.exe`，Linux 上一跑就 `FileNotFoundError`
  或退回 PATH 里的 `tcc`。现在 win32 取 `tcc.exe`、其它平台取 `tcc`。
- **监听 socket 在 POSIX 上设 `SO_REUSEADDR`（2026-12-14）**：`v_net_tcp_listen` 与
  `v_net_udp_bind` 的 `bind` 之前补上 `SO_REUSEADDR`（只对非 Windows 生效）。
  没有它时，同一个用例跑第二遍会撞上上一遍服务器端连接留下的 `TIME_WAIT`
  （本地端口正是监听端口），Linux 上直接 `EADDRINUSE` → 用例输出
  `listen_fail cannot bind socket`；Windows 的 `bind` 语义宽松，所以一直没暴露。
- **缓存命中恢复出来的可执行文件补可执行位（2026-12-14）**：`vcache` 恢复主产物用
  `copyfile`，它不带权限位，Linux 上 `run_cache_tests.py` 立刻
  `PermissionError: [Errno 13]`。现在非 Windows 恢复后 `chmod 0o755`。
- **`http_server` 用例把响应里的 CRLF 转义后再打印（2026-12-14）**：原来直接打印
  原始响应，Windows 的 stdout 文本模式会把 `\n` 再翻成 `\r\n`，golden 里因此混进
  真正的 CR；golden 一旦统一成 LF，Linux 对比就永远差一个 `\r`。现在响应里的
  `\r\n` 一律打成可见的 `\r\n` 两个字面字符，golden 与平台无关，HTTP 报文格式
  仍然被逐字节检查。
- **`sync_basics` 用例里的重复加锁（2026-12-14）**：`try_lock()` 成功后连着
  `lock()` 再 `unlock()`，同一个线程对非递归互斥量二次加锁。Windows 的
  `CRITICAL_SECTION` 是递归的，所以一直"过"；POSIX 默认互斥量非递归，Linux 上
  直接死锁（用例被新增的 120 s 超时判 `FAIL(timeout)`）。补上缺失的 `unlock()`，
  用例表面不变；Windows 递归、POSIX 非递归这条差异记进 `docs/threads.md`。

## [0.4.0] - 2026-12-10

自举闭环 + 编译缓存版本：把自举从“源码对拍”推到“编译器真的能编出自己并跑语料”，
给产物体积上闸，并让重复编译真正变快。运行时拆多翻译单元一项做了三个原型后
按实测否决，只留结论。

### Added

- **F4 自编译产物跑通语料**：`tests/run_selfhost_tests.py`（`make test-selfhost`）
  先用 Python 侧引导 `stage1`，由 stage1 生成 `stage2` 并编译成 `bin/vlang`，
  再用这个自举二进制把语料重编一遍：180 个成功用例的 C 与 `vtcc.py --no-opt`
  逐字节一致，0 failed、0 unsupported，208 个诊断夹具照旧跳过；另抽
  `hello`/`fib` 两个样例，两边编出的可执行文件运行输出与退出码完全相同。
- **F5 自举不动点**：同一驱动里的 `stage1.c == stage2.c == stage3.c` 逐字节比较，
  Windows TCC 0.9.27 实测达成，即编译器是自身的不动点。
- **产物体积门禁**：`tests/run_size_gate.py`（`make test-size`）把
  `examples/basics/hello.v`、`fib.v` 的可执行文件大小记进
  `tests/size_baseline.json`（Windows TCC：22,016 / 25,600 字节），超基线 2%
  或超硬上限（48 KB / 64 KB）即失败；Linux 无基线时按硬上限判定，`--update`
  才刷新基线。基线随提交走，等于跟上一提交比较。
- **编译缓存（内容寻址）**：新增 `vlib/compiler/vcache.py`。键覆盖编译器自身源码、
  `messages.inc`（或当前 `V001_MESSAGES` 指的目录）、`crt/` 运行时、入口文件字节
  与路径写法、cwd、构建标志与 C 编译器身份；条目另记本次读过的文件与所在目录摘要，
  命中前逐个校验，所以改模块、往模块目录加文件、删模块都会失效。`vcc` 缓存最终
  可执行文件（命中时不再启动 vtcc 与 C 编译器），`vtcc` 缓存生成的 C 与
  `funcs.c`/`messages.h`，告警文本随条目重放。新增 `--no-cache`、`vcc.ps1 -NoCache`、
  `VLANG_CACHE_DIR`、`VLANG_NO_CACHE`。实测 Windows TCC 0.9.27：`hello` 162 → 67 ms、
  `selfhost/codegen.v` 879 → 97 ms、40 个语料文件 102 → 93 ms/个。
- **缓存自检**：`tests/run_cache_tests.py`（`make test-cache`）21 项，覆盖冷/热命中、
  产物删除后命中复原、`touch` 不失效、改源/改模块/加文件/换标志/换 cwd/换路径写法
  全部失效、`--no-cache`、`--keep-c`、`VLANG_NO_CACHE`、告警重放、目录参与键、
  条目损坏按未命中、`vtcc` 层 C 缓存、`--stats`/`--clear`。

### Changed

- `scripts/ci_linux.sh` 补上此前没进 CI 的三条自举差分（lexer/AST/cgen）与
  新增的自举不动点、语料重跑、体积门禁，`make` 侧对应新增
  `test-selfhost` / `test-size` 目标；本轮再把缓存自检接进 CI 并新增 `test-cache`。
- `.gitignore` 忽略 `/.cache/`（默认缓存根）；`vcc.py` 的固定输出行在命中时追加
  `, cached`，`vtcc.py` 新增 `--deps-out` 供驱动层记录依赖。
- README / README.en / `docs/status.md` / `roadmap.md` / `selfhost/README.md`
  同步 F4、F5 与体积门禁的口径与实测数字。

### Not shipped (measured, rejected)

- **运行时拆多翻译单元 + 静态库缓存**：三个原型都试过，`hello` 分别得到 22,016
  （现方案，文本裁剪保留 41/129 个 helper）、23,552（裁剪后独立 TU + 对象缓存）、
  87,040（全量按函数拆 129+ 个对象 + `tcc -ar` 归档）字节。TCC 没有函数级 DCE、
  PE 按对象对齐，拆得越细越大；运行时全 `static`，`g_struct_str`/`g_enum_str`
  还与生成代码同名，跨 TU 需要 header 手术。结论与数据写进
  `docs/tcc-backend.md`，roadmap 该项标注为实测否决。

### Verified

Windows 11 / TinyCC 0.9.27（2026-12-10 实测；Linux 侧本轮未复跑，CI 会在
Ubuntu 22.04 上以 TCC 与 GCC 两档重跑）：

- `make test-selfhost`：`stage1.c == stage2.c == stage3.c` 逐字节相同；`bin/vlang.exe`
  4,193,280 字节；F4 语料 180 passed / 0 failed / 0 unsupported / 208 skipped；
  smoke `hello`/`fib` 2/2 输出与退出码一致；一轮 95.1 s。
- `make test-size`：`hello` 22,016、`fib` 25,600 字节，均与基线同值（+0.0%）。
- `make test-cache`：21/21。冷热实测 `vcc hello.v` 162 → 67 ms、
  `vtcc selfhost/codegen.v` 879 → 97 ms、40 个 c_only 语料 102 → 93 ms/个；
  整套 `run_cgen_diff_tests.py` 61.6 → 64.8 s（不省，时间是自举二进制在花）。
- 差分与回归：cgen 180/0/0/208、lexer 393/0、AST 368/0 + 25 双侧拒绝、
  conformance 19/19、IR 7/7、c_only 272/272、modules 83/83、module-lookup 5/5、
  version 4/4。

## [0.3.1] - 2026-12-10

自举前置收口版本：C 后端补齐多返回值、默认/可变参数、文件系统与容器辅助、
分配器抽象与最小 `unsafe`，并把词法器、语法分析器、C 代码生成器三件武器都用本
子集重写一遍，用逐字节差分锁住与 Python 参考实现的一致性；C 生成器差分从
45 个文件一路推进到 180 个文件全绿、0 个 `unsupported`，且生成的 C 与 Python
产物哈希相同。

### Added

- **C 代码生成对齐（自举前置批次 F3，起步）**：把 Parser 抽成模块
  `selfhost/vparse`（`pub struct Parser`/`Node` 与全部解析函数），
  `selfhost/parse.v` 退化为 30 行 CLI；新增 `selfhost/codegen.v`，用本子集重写
  `vlib/compiler/vtcc.py` 的 `CGen`：`program()` 骨架、`v_zero`/dispatch 表、
  函数原型与 `v_fnv_*` 适配器、`main` 包装器，以及标量字面量、`+ - * / %` 与
  比较/逻辑运算、`vardecl`/`set`/`inc`/`expr`/`if`/`for`/`return`/`break`/
  `continue`/块语句、函数调用与 `println/print/eprintln/str/int/bool/str()/
  exit/argc/arg/chr/read_file/write_file/append_file` 与 `i8..u64/f32/f64/
  byte/rune/voidptr` 转换。`tests/run_cgen_diff_tests.py` 对同一批语料用
  `--no-opt` 生成参考 C 源码再逐字节比对：45 个文件一致、0 差异；struct/enum/
  方法/容器/`match`/泛型/`import`/`const` 一律以 `codegen: unsupported ...`
  退出码 4 报告，驱动把它们单列为 unsupported（134 个）而不是混成通过，
  Python 拒绝的 206 个诊断夹具跳过。`make test-cgen` 接入 Makefile。

- **C 代码生成对齐 F3-3：结构体/枚举/常量/容器/方法/FFI/可选/匹配/求和类型**：
  `selfhost/codegen.v` 一次补齐上一段之外的全部生成能力，逐项用
  `python tests/run_cgen_diff_tests.py` 对拍到全绿（45 → **110 passed / 0 failed /
  69 unsupported**）：

  1. struct 全套：`typedef S_<sid>`、方法原型、两轮分离的 `v_auto_str_*`/
     `v_auto_del_*` 原型、`v_new_*`/`v_make_*`/条件性 `v_copy_*`、
     `generated_methods_code()`（逐字段 `v_add` 拼接与置零）、
     `struct_str_dispatch_code()`、`enum_str_dispatch_code()`。
  2. `zero_code` 补 struct（`v_new_<sid>()`）与 enum（`v_enum(tag, first)`）。
  3. const 全套：`const_in`/`const_refs_of`/`deps_ready`/`const_order` 复刻 Python
     “每轮取名字最小者”的拓扑贪心，生成 `static Value v_<NAME>` 与 `init_consts()`。
  4. 表达式：`float`、`zeroopt`/`none`、`is`/`as`、`enumval`、数组/定长数组/map/
     `slice`/`in`/`index`/`field`/`push`/`methodcall`/`structlit`/位置式字面量、
     `match`（含 `v_match_val_*` 表达式形式）、`propagate`/`orblock`/`orblockx`。
  5. 方法体与 bound-method 适配器 `v_bind_<sid>_<name>`；`field_get` 支持方法值
     （`v_fn_new(v_bind_..., v_copy_<sid>(recv))`），`f()` 形式走 `v_fn_call`。
  6. FFI 全套：`extern <cret> cname(...)` + boxed `Value` 包装器，`C.` 前缀不进
     `v_fnv_*`，命名统一 `.`→`__`。
  7. 语句：`forin`（array/map/string 三分派 + `v_map_order` + `free`）、`defer`
     （函数级逆序展开，`return` 前先落 `v_ret_*`）、`assert`、`matchstmt`。
  8. 可选类型：`return_value` 按 `?T`/`!T` 包 `v_opt_ok`/`v_opt_err`，缺失返回
     走 `VMSG_OPT_MISSING_RETURN`；`x != none`/`== none` → `v_opt_is_some/_none`；
     `if a != none` 的真分支把 `a` 收窄为 `((Opt *)(v_a).u.p)->val`。
  9. sum type：`v_sum_str_<sid>` 逐成员 `field_repr` 拼 `Name(Member{...})`、
     `is`/`as`（`v_sum_check`）、构造即成员值、`match` 分支按成员名判 tag 并收窄
     为成员 struct；`if x is Member` 同样收窄。
 10. Python 侧两处顺序改为“声明序”以保证逐字节稳定：`CGen.auto_str`/`auto_del`
     由 set 改为 list，`sum_ids` 由 `sorted(sum_types)` 改为声明序（此前 sum 全
     unsupported，无既有 golden 受影响），均加注释说明原因。

     仍未覆盖（退出码 4，69 个）：`import` 模块合并 35、泛型 15、闭包 lambda 5、
     interface 4、多返回值 2，以及数组内建 `sort`/`arr.sort()`、嵌入字段路径、
     `[3]int` 方法、`v.mod` 模块目录各 1。诊断夹具 206 个仍跳过。

- **C 代码生成对齐 F3-4：import 模块加载与名字解析**：把 `vlib/compiler/modules.py`
  的 `Loader`/`Resolver` 移植成 `selfhost/vmodules`，`codegen.v` 在存在 `import`
  或 `v.mod` 时改走 V 版合并，`python tests/run_cgen_diff_tests.py` 从
  **110 passed / 0 failed / 69 unsupported** 推进到
  **134 passed / 0 failed / 45 unsupported**（208 个诊断夹具仍由 Python 拒绝跳过）：

  1. `selfhost/vmodules/modules.v`：`ModFile`/`ModUnit`/`Program`/`Loader`/
     `Resolver`，含 `v.mod` 向上找项目根、七段候选目录顺序（`stdlib/`、cwd、
     项目根、入口目录各自 `<rel>` 与 `<modules>/<rel>` 回退）、
     `status` visiting/loaded 循环检测与 `stk` 栈链。
  2. 合并按模块插入序逐文件处理 consts→aliases→sums→enums→ifaces→funcs→
     generics→structs→generic structs→methods→generic methods，键为
     `module.name`（`main` 不加前缀），重复声明报 `msg_dup_decl`。
  3. `Resolver` 复刻 `type_name`/`call_name`/`expr`：别名与私有可见性
     （函数/结构体/枚举/类型/常量/接口各自 `msg_private_*`）、`C.` 前缀直通、
     sum 构造、`local_types` 收窄、导入常量与枚举字面量、导入函数当值。
  4. `selfhost/vmodules/messages.v`：18 条模块诊断文案全部集中成 `pub const`，
     用 `fill`/`fill2` 拼占位符，不在代码里内联错误串。
  5. `codegen.v`：`main` 按 `p.imports.len > 0 || os.exists(v.mod)` 选择
     `vmodules.load`，用 `Program` 重建 `G`；const 定义与引用统一走 `c_name`
     （`v_math2__BASE`）；变量分支补 `v_fn_new(v_fnv_<name>, v_void())`
     以对齐函数值。
  6. `vparse.str_int` 支持前导 `-`（`inc` 的 `-1` 步长依赖它），此前把 `i -= 1`
     生成成 `v_inc(v_i, 1)`。

  仍未覆盖（退出码 4，45 个）：泛型 18、闭包 lambda 5、interface 5、
  多返回值表达式与声明 8，以及 `[3]int` 的 `sort`、`fn(...)` 类型字段、
  嵌入字段路径、`sum`/`str` 方法、未知字段各 1。

- **C 代码生成对齐 F3-5：泛型单态化**：新增 `selfhost/vtypes`（`types.v`），把
  泛型所需的纯文本工具从 `front.py` 搬过来备用；`codegen.v` 接上预扫描登记与
  实例展开，`python tests/run_cgen_diff_tests.py` 从
  **134 passed / 0 failed / 45 unsupported** 推进到
  **152 passed / 0 failed / 27 unsupported**（209 个诊断夹具仍由 Python 拒绝跳过）：

  1. `selfhost/vtypes/types.v`：`Binds`/`Unifier`（形参↔实参绑定）、
     `mangle_type`/`mangle_instance`（C 名装饰）、`subst`/`rewrite`（类型替换）、
     `name_at`（从类型文本取标识符）。`mangle_type` 里下划线必须走“合并连续非词
     字符”分支，否则 `Pair__string` 不折叠成 `Pair_string`，嵌套实例名会多一层。
  2. `codegen.v` 预扫描：`collect_instances` 逐个函数隔离 `var_types`/`var_mut`
     作用域后扫 `vardecl`、调用点与结构体字面量，按 `decl.params`+`ptypes` /
     `m.recv`+`owner` 预声明参数，再交给 `generic_target` 推导实例。
  3. 泛型结构体：`inst_struct(base, args, want_label)` 用原文实参拼 mangled 名，
     内部递归登记内层实例，字段走 `inst_type_quiet`，并 `expand_gmethods` 克隆
     泛型方法；`labels` 表保存 `Box__int` → `Box[int]` 的展示名，`auto_str` 与
     结构体字面量统一走 `label_name`。只有非泛型 base 才递归展开实参，与 Python
     `GenericStructInstances` 的 fallback 行为一致。
  4. 泛型函数/方法：`inst_generic_fn` 的 `ptypes`/`ret` 改用 `inst_type`，`type_of`
     的 `gcall` 分支按目标实参登记实例并回读返回类型，`$if T is` 按绑定裁剪
     then/else 分支（`select_ctif`/`ctif_nested`）。
  5. 修 `vtcc.py` 一个跨函数类型污染 bug：`CGen.var_types` 原为全局字典，
     `function()`/`method_function()`/`lambda_value()` 进出时未快照恢复，编译
     `codegen.v` 这种大程序时同名局部变量会被前一个函数的类型污染（`v_c` 被当成
     `vparse.Node`，生成的 `v_auto_str_3(...)` 直接段错误）。三处补
     `saved_vars = dict(self.var_types)` 后恢复。

  仍未覆盖（退出码 4，27 个）：闭包 lambda 5、interface 5、
  多返回值表达式与声明 8，以及 `fn(...)` 类型字段 2、`[3]int` 的 `sort`、
  未知字段 2、`sum`/`str`/`area` 方法各 1。

- **C 代码生成对齐 F3-6：闭合最后的 unsupported**：`selfhost/codegen.v` 把剩余
  27 个覆盖缺口逐条补齐，`python tests/run_cgen_diff_tests.py` 从
  **152 passed / 0 failed / 27 unsupported** 推进到
  **180 passed / 0 failed / 0 unsupported**（208 个诊断夹具仍由 Python 拒绝跳过），
  并且 `selfhost/codegen.v` 在 `--no-opt` 下生成的 C 与 `vtcc.py` 产物 SHA256 相同：

  1. 多返回值（7 例）：`vparse.multi_return_types` 切类型串，`mret_parts`/
     `out_param_defs`/`out_param_types`/`mret_call`/`mret_stmt` 复刻出参调用与
     `a, b := f()` 拆分，`func_sig`/`proto_sig` 追加 `Value *rN`。
  2. `unsafe` 语句与表达式、定长数组 `sort`、`fn(...)` 类型字段 tag（`t_fn = 20`）。
  3. 闭包 lambda（5 例）：`G.lambda_defs`/`lambda_seq`/`lambda_proto_at`，
     `lambda_value` 生成 `v_lam_N` 定义与捕获表，`program()` 在
     `bound_methods_code()` 之后插原型、末尾追定义；`type_of`、`print_arg`、
     方法值字段调用各补分支。局部序号变量不能叫 `index`（会撞运行时 `v_index`，
     TCC 报 `function pointer expected`），改名 `lam_id`。
  4. 方法值/方法表达式（3 例）：`type_of` 新增 `call` 分支（按 sum tag → fn_method
     → 变量 fn → 函数返回 → 泛型 → 内建字典的顺序），新增 `G.fn_methods` 在
     `vardecl` 时登记“值是 struct 方法值”的变量，`method_index`/`c_bind` 等对
     `m.owner` 统一 `g.norm` 以支持别名。
  5. 内建与字段路径（2 例）：`new`/`str`/`string`/`read_file`/`write_file`/
     `append_file` 走 `value_for`；新增 `G.current_str_type`，生成 `str` 方法时
     避免 `field_repr` 自递归；新增 `field_path`/`method_path`/`field_get_path`/
     `field_lvalue_path` 承接嵌入字段与模块字段路径（V 子集方法不能多返回值，
     方法索引经 `G.last_method` 传回）。
  6. interface（5 例）：`G.ifaces` 表 + `iface_index`/`iface_known`/
     `iface_method_index`/`iface_c_name`/`implements_iface`/`interfaces_code`
     复刻 `fn_iface_<Name>_<m>` 的 switch 分派；`zeroiface` 零值走 `v_void()`；
     `$if T is <接口>` 改由 `g.ctif_hit` 按实现关系判定（`select_ctif`/
     `ctif_nested` 从自由函数改成 `G` 方法）；`structs_code()` 内顺序固定为
     `interfaces_code` → `generated_methods_code` → `struct_str_dispatch_code`。
  7. 两处 Python 侧为逐字节一致做的调整：`call` 增加 `plain` 判定避免同一个
     lambda 被生成两次；`fn_method` 分支的 `(Value[]){}` 统一成 `(Value *)0`。
  8. `vparse.join_str` 改二分递归：原线性累加在 codegen.v（4 万行输出）上占用
     约 31GB 内存后 `out of memory`，改后 53 秒 → 9 秒；`function()`/
     `method_function()` 进出快照恢复 `var_types`/`var_mut`，修掉跨函数类型污染。

- **示例项目去掉 `modules/` 子层**：`examples/multi_file/modules/` 里原本还套了一层
  `modules/`，与“模块目录直接放在项目根下”的约定不一致，现改成
  `main.v` / `v.mod` 与 `greet/`、`shapes/` 同级。同时修掉该示例自身的陈旧错误：
  `pub struct Rect` 的 `w`/`h` 是私有字段，`main.v` 却直接写
  `shapes.Rect{ w: 3, h: 4 }`，早已被 `sem` 拒绝（`field w of shapes.Rect is
  private to module shapes`），改为 `pub w int` / `pub h int` 后示例重新可编译运行
  （`hello, V` / `12`）。因该文件从“Python 拒绝”变成可编译，cgen 对拍计数从
  179 passed / 209 skipped 变为 **180 passed / 208 skipped**，仍 0 差异、0 unsupported。

- **多返回值（自举前置批次 E1）**：`fn f() (int, string)` 声明、`return a, b`、
  `a, b := f()`、`a, b = f()` 与 `_` 丢弃位。语法层新增 `parse_multi_return`
  与 `try_multi_assign`，类型文本统一为 `(int, string)`；`front.multi_return_types`
  负责切分（跳过 `map[k]v`、`[]T` 与嵌套括号里的逗号），`multi_return_text` 负责拼回。
  C 后端用出参传递而不是返回结构体：函数签名变成
  `Value fn_f(Value a, ..., Value *r0, Value *r1)`，`return a, b` 先求值到临时量、
  跑完 `defer` 再写 `*rN`，调用点先备临时量再逐个赋给目标变量，`_` 只丢弃不声明。
  `sem.py` 校验名字个数、`return` 个数与逐项类型、`main` 不得多返回值；方法、
  泛型函数、把多返回值函数当值、单值接收都有独立诊断（9 个新消息键，
  `msg_mret_*`）；Legacy AOT 与 IR 层分别给出明确拒绝与透传。新增
  `tests/c_only/returns/`（2 个成功用例 + 10 个诊断）与
  `tests/modules/multi_return/`（跨模块 `pub fn` 返回 `(Pair, int)`）。

- **文件系统、字符串构建器与排序（自举前置批次 E2）**：`vlib/os` 新增
  `exists`/`is_dir`/`is_file`/`getwd`、`mkdir`/`mkdir_all`/`rmdir`/`rm`/`rename`、
  `ls` 与路径辅助 `join_path`/`dir`/`base`/`ext`。C 侧在 `crt/funcs.c` 增加同名
  `v_ffi_*` shim：谓词统一返回 `int`（1 表示成立/成功），Windows 走 `direct.h`/`io.h`
  的 `_mkdir`/`_rmdir`/`_findfirst`，POSIX 走 `sys/stat.h`/`dirent.h`/`unistd.h`，
  避免引入 `windows.h` 拖慢每次 TCC 编译。FFI 不映射 `[]string`，`ls` 由 shim 返回
  换行拼接的名字串，V 侧 `split('\n')` 后排序，保证构建顺序确定。`vlib/strings`
  增加 `Builder`（`parts []string` + `total`、`new_builder`/`write_string`/`writeln`/`str`），
  `vlib/arrays` 增加 `sorted_strings`/`sorted_ints` 拷贝排序（就地排序仍用内建
  `sort()`；本子集调用点不支持 `mut` 实参）。新增 `tests/modules/vlib_os_fs`、
  `vlib_strings_builder`、`vlib_arrays_sort`（计数见下一条）。

- **默认参数与可变参数（自举前置批次 E1 剩余项）**：声明侧 `fn f(a int, b int = 3)`
  与 `fn f(prefix string, xs ...int)`，调用侧 `f('a', 1, 2)` 与展开 `f('a', arr...)`。
  `parse_params` 改为返回 `(params, param_types, defaults, variadic)`，默认值必须以
  常量或常量表达式尾随出现，可变参数必须是最后一个且类型必填、不能有默认值；参数类型
  对可变参数存成 `[]T`，函数体里可以直接 `for`/展开使用。默认值表达式记录在
  `Parser.func_defaults` / `MethodDecl.defaults`，模块合并时经 `resolver.expr` 限定
  跨模块常量名。`sem.FnSig` 增加 `defaults`/`variadic` 与派生属性 `required`，
  arity 检查改成区间（少传用 `msg_sem_arity_min`、多传仍用 `msg_sem_arity`，
  可变参数多出的实参按元素类型检查），`("spread", expr)` 只在可变调用末位合法且
  类型必须是 `[]T`；默认值在声明处校验类型并禁止引用其它参数。
  C 后端新增 `call_args`：缺省位在调用点用 `value_for` 求值，可变参数用
  `v_arr_pack(n, (Value[N]){...})` 打包（不用 C varargs——`Value` 是 16 字节结构体，
  TinyCC 0.9.27 的 Windows x64 结构体 varargs ABI 不可靠），`arr...` 直接透传数组。
  方法同样支持；泛型函数/方法、`fn C.*`、接口方法、函数字面量与「函数当值」明确
  拒绝，Legacy AOT 报 `msg_aot_params`。新增 `tests/c_only/defaults`、
  `tests/c_only/variadic`（2 个成功用例 + 8 个诊断）与
  `tests/modules/default_variadic`，合计 C-only 267、模块 81（总回归 579）。

- **分配器抽象与最小 `unsafe`（自举前置批次 E3）**：运行时引入 `VAllocator`
  vtable（`alloc`/`zalloc`/`realloc`/`free` 四个函数指针），默认后端仍走宿主 libc，
  `funcs.c` 里二十余处裸 `malloc`/`calloc`/`realloc`/`free` 统一改走
  `v_alloc`/`v_zalloc`/`v_realloc`/`v_free` 钩子；全局 `g_alloc` 可切到 arena
  （bump 分配，块头 8 字节记录大小供 `realloc` 拷贝，`free` 为 no-op），并暴露
  `v_alloc_calls`/`v_alloc_bytes`/`v_arena_bytes` 计数。语言层 `voidptr` 修正为
  独立运行期标签 22（此前与函数值 `T_FN = 20` 撞车，指针会被当成可调用值并打印成
  `<fn>`；21 已被闭包捕获环境占用），`v_to_str`/`v_print_value` 补十六进制分支。
  前端新增 `unsafe` 关键字、`Parser.uses_unsafe` 与语句/表达式两处入口；语义层加
  `unsafe_depth`，块内允许 `voidptr(expr)` 与把 `voidptr` 传给整数转换，块外报
  `msg_unsafe_ptr`，类型不符报 `msg_unsafe_operand`；C 后端把 `unsafe` 输出成普通
  `{ }` 块、表达式用临时量承接最后一条语句，FFI 返回值走 `v_obj(22, r)`，零值走
  `case 22`。刻意不做 `&lvalue` 取址与 `*p` 解引用——标签化 `Value` 的静态类型无法
  在 C 侧落地；裸内存访问改由新增的 `vlib/runtime`
  （`alloc`/`free`/`stats`/`use_arena`/`drop_arena`/`arena_bytes`/`load_i64`/
  `store_i64`/`load_u8`/`store_u8`/`copy`/`str_ptr`）提供，指针只来自
  `runtime.alloc` 与 `runtime.str_ptr`。Legacy AOT 报 `msg_aot_unsafe`。新增
  `tests/c_only/unsafe/`（1 个成功用例 + 3 个诊断）与
  `tests/modules/runtime_alloc/`，合计 C-only 272、模块 83（总回归 586）。
  代价是分配器多一层间接调用：Windows TCC 下 `hello.v` 19,968 → 22,016 字节
  （+2,048，未使用到的 `v_ptr_*` 仍被可达性裁剪掉）。

- **V 词法器差分（自举前置批次 F1）**：`selfhost/lex.v` 用本子集把
  `front.py` 的词法器重写了一遍，覆盖注释、单双引号字符串与插值、原始字符串、
  十进制/十六进制字面量、关键字与标识符、13 个多字符运算符、`eof` 与行号推导。
  `tests/dump_tokens.py` 把 Python 侧的 token 流打成规范行
  （`tok <n> kind=... line=... pos=... digits=... val=...`，`pos` 是字节偏移，
  `istr` 的段渲染成 `lit:`/`expr:`），`tests/run_lexer_diff_tests.py` 逐文件对拍
  `examples/`、`tests/`、`vlib/`、`selfhost/` 下全部 386 个 `.v`，新增
  `make test-lexer`。两侧统一按字节读入（不做 CRLF 归一，否则 `pos` 差一列）、
  统一转义 `\`、`\n`、`\r`、`\t`、`\0`、`;`。Python 词法器拒绝的文件（诊断夹具）
  记为 skip。实测 386/386，Windows TCC/GCC 与 Linux TCC/gcc 全绿。

- **V 语法分析器差分（自举前置批次 F2）**：`selfhost/parse.v` 用本子集把
  `front.py` 的 `Parser` 整体重写了一遍（`module`/`import`/`include`/`const`/
  别名/sum type/enum/struct/泛型结构体/interface/函数/方法/泛型函数，语句层的
  `if`/`for`/`for-in`/`match`/`defer`/`assert`/`unsafe`/`mut`/多返回值与表达式层的
  全部优先级层、lambda、泛型调用、结构体字面量、`map`/`[]`/`[N]` 字面量）。
  `tests/dump_ast.py` 把 Python 侧的结果打成缩进树（每行 `tag` 或
  `tag <转义文本>`，2 空格一级，声明按名字排序），`tests/run_ast_diff_tests.py`
  逐文件对拍同一批 388 个 `.v`：363 个逐行一致，25 个（`tests/diagnostics` 一类
  故意报错的夹具）两侧同时拒绝即算通过，新增 `make test-ast`；Windows
  TCC/GCC 与 Linux 全绿。词法器同时抽成模块 `selfhost/vlex`
  （`pub fn tokenize`、`pub fn escape_text`），`selfhost/lex.v` 退化成 CLI 包装。
  差分只比结构不比位置：Python 侧 span 以 `id(node)` 为键，V 侧无从复现同一序号。
  V 侧没有异常机制，`take()` 只把首个错误记进 `p.bad`，后续循环一律
  `for !p.bad && ...`，投机解析用 `save := p.pos` 与 `p.restore(save)` 回滚；
  方法不能多返回值，多值回传改走 `Parser` 的 `sc_*` scratch 字段。

### Changed

- C/TCC 后端写出 `funcs.c` 时按可达性裁剪：以生成 C 里的标识符为根，对运行时函数
  定义做名字闭包，未被触达的辅助函数不再写进输出；声明、typedef、宏与静态表照旧
  保留，表里指向的函数因此不会被误删。TinyCC 没有函数级死代码消除，此前每个程序
  都整份链接 95 个运行时辅助函数。实测 `examples/basics/hello.v` 45,056 → 19,968
  字节、闭包用例 49,152 → 26,624 字节，程序输出不变；`run_c_only_tests.py` 增加
  `check_runtime_trim` 自检（可达函数保留、不可达函数丢弃、计数一致）。

### Verified

- Windows TCC 0.9.27 本轮实测：解释器/AOT/token/AST/功能/负例/vgen/平台/消息/版本/
  模块查找共 182 项、`make test-tcc` 23、IR 7、C-only 272、模块 83、conformance 19
  （合计 586）；自举差分 `make test-lexer` 393/393、`make test-ast` 368 通过 +
  25 双侧拒绝、`make test-cgen` 180 passed / 0 failed / 0 unsupported。
- `selfhost/codegen.v` 在 `--no-opt` 下生成的 C 与 `vtcc.py` 产物 SHA256 相同
  （V 版生成器能生成自己）。
- 示例 `examples/multi_file/main.v`（`v.mod` 项目根 + `greet`/`shapes` 两个模块目录）
  经 C/TCC 编译运行输出 `hello, V` / `12`。
- 三个版本入口一致：`vlang -v`、`vlang --version`、`vcc -v`、`vcc.ps1 -v`
  均输出 `vlang 0.3.1`（`vcc.ps1` 本轮补 `-Version` 开关，`-v` 是其唯一前缀匹配）。
- Linux（TCC 0.9.28rc / gcc 13.3）的 C-only 与模块矩阵沿用 v0.3.0 的最后一轮复跑结论，
  本轮 Windows 侧改动只涉及自举源码与文档，未重跑 Linux。

## [0.3.0] - 2026-12-07

### Added

- **泛型约束的等价能力：`$if T is` 编译期类型分派（批次 D 第五项）**：官方 V 0.5.2 已
  移除 `[T: X]` 约束语法（`fn f[T: Shape]` 在 `:` 处报
  `unexpected token ':', expecting ','`），现行做法是 `$if T is Type { ... }` 编译期
  静态分派，因此本子集按官方语法实现约束效果，不再引入不可移植的超集语法。前端新增
  `parse_comptime_if()`，产出 `("ctif", param, ttype, then_list, other)`，支持
  `$else $if ...` 链与收尾 `$else { }`；单态化时由 `front.select_ctif` 按绑定类型选中
  一个分支并内联，**其余分支直接丢弃**，因此未选中分支里的运算符/方法无需对该类型合法
  ——这正是"约束"的实际效果。匹配支持内建与复合类型、struct/enum 名字，以及 interface
  实现（`$if T is Shape`）；`block`/`for`/`forin`/`if`/`match` 体内与泛型结构体方法
  （`expand_methods`）里的 `ctif` 都会被递归裁剪；`modules.py` 对 `ctif[2]` 走
  `type_name`，模块内的 `$if T is Point` 会限定成 `kit.Point`。新增诊断
  ``unexpected generic variable `T` in non-generic function `f` `` 与
  ``$if` compares unknown type parameter `U` of `f` ``。新增
  `tests/c_only/generics/ctif_*`（7 个成功用例 + 1 个诊断）、
  `tests/modules/module_ctif/`、conformance `comptime_if`，
  合计 C-only 241、模块 71、conformance 19（总回归 543）。
- **函数值与闭包（批次 D 第四项）**：函数类型 `fn (int) int` 可作参数、返回值、
  结构体字段、数组元素与 `type` 别名（`type IntFn = fn () int`），规范化文本
  `fn(int,string)bool` / `fn()` / `fn(int)` 与位置式打印 `fn (int, int) int` 已与官方
  V 对齐；具名函数可直接作值（`f := add`，跨模块 `f := shapes.double`），callee 支持
  任意表达式（`fns[0](x)`、`h.op(x)`、`(fn () int {...})()`）。匿名函数
  `fn (x int) int {...}`、无返回 `fn ()` 与显式捕获 `fn [a, b] (...)` 均已支持，捕获
  按值快照（建闭包后改原变量不影响闭包）；捕获列表漏写、未知名字、改写捕获变量各有
  独立诊断，另新增 `not callable`、函数值实参个数/类型诊断。运行时复用 `VFn{fn, recv}`，
  捕获环境以 tag 21 的 `Arr*` 放入 `recv` 槽，具名函数走 `v_fnv_<name>` 包装器。
  本子集还支持隐式捕获列表与 `fn` 类型零值声明（相对官方 V 的超集，已在文档标注）。
  新增 `tests/c_only/closures/`（6 个成功用例 + 6 个诊断）、
  `tests/modules/module_fn_value/`、conformance `closures`，
  合计 C-only 226、模块 69、conformance 18。泛型约束仍未实现。
- **泛型结构体（批次 D 第三项）**：`struct Name[T]` 声明，`Name[int]` 类型注解与
  字面量（字段名、位置式、零值 `Name[int]{}`），字段类型在实例化时替换；与函数泛型
  共用单态化路线，按 `(base, targs)` 生成普通具体结构体（`Pair__int`、
  `Box__Pair__string`），同一组合只生成一次并有递归占位保护。泛型方法
  `fn (s Stack[T]) push(v T)` 随实例化展开，`mut` 接收者、方法值与
  `fn new_stack[T]() Stack[T]` 返回泛型结构体均可；支持 `[]T` 元素、`map[K]V` 值、
  嵌套泛型与跨模块 `pub struct` / `pub fn (p Pair[T])`。新增诊断
  `struct `Pair` expects 1 type argument(s), got 2` 与 `unknown generic struct `Nope``，
  字段类型错误里的类型名还原成 `Pair[int]`。新增 `tests/c_only/generics/struct_generic*`
  与 3 个诊断用例、`tests/modules/module_generic_struct/`、conformance `generic_structs`，
  合计 C-only 208、模块 67、conformance 17。泛型约束仍未实现。
- **泛型函数（批次 D 第二项）**：`fn f[T](x T) T` 声明（同时接受旧写法
  `fn f<T>`），调用侧 `f[int](...)` / `f<T>(...)` 与按实参推断并存；`unify_type`
  匹配裸 `T`、`?T`/`!T`、`[]T`、`[N]T`、`map[K]V`，推断不出、实参个数不符、
  实参类型冲突、类型参数重复各有独立诊断。每个 `(函数, 类型实参)` 组合只生成一份
  特化函数（`mangle_instance`：`max_of__int`、`first_or__arr_string`），类型替换走
  `subst_node`，实例体在语义检查 worklist 中排队复查，泛型调泛型会继续展开；
  `pub fn` 泛型可跨模块使用。新增 `tests/c_only/generics/`（4 个成功用例 + 6 个诊断）、
  `tests/modules/module_generic/`、conformance `generics`，当时合计 C-only 201、模块 65、
  conformance 16。
- **sum type（批次 D 第一项）**：`type X = A | B` 声明（成员限 struct、enum 与内建
  标量，带 `?`/`!`/`&`/`[]`/`map`/固定数组的成员在解析期拒绝，单成员按别名处理）；
  构造 `X(V{...})` 必须显式，赋值/传参/返回/字段/容器初始化支持隐式转换；
  `is` 返回 `bool`，`as` 由运行期 `v_sum_check` 校验并在取错成员时 `v_die` 退出；
  `match` 分支按成员名收窄并做穷尽检查（`match: sum type ... is not exhaustive`），
  穷尽的 `match` 表达式同时满足“缺 return”检查；运行期无新表示（sum 值就是成员
  自身的 `Value`，`T_ANYSUM = -2` 只用于字段标签与零值透传）。跨模块支持
  `pub type`、库内 `match`/`if ... is` 收窄，以及调用方写限定模式 `shapes.Circle`。
  新增 `tests/c_only/sum_types/`（4 个成功用例 + 9 个诊断）、`tests/modules/module_sum/`、
  conformance `sum_types`。
- **共享前端 `front.py`**：把 lexer、parser、AST 元组、`Tok`/span、类型辅助与
  消息目录从 `vc.py` 抽为单一实现；`vtcc.py`、`modules.py`、`sem.py`、`viropt.py`
  全部改为 `from front import ...`，`vc.py` 只保留 Legacy AOT `Codegen`/CLI。
  解释器与 `vgen` 冻结在共享子集，不消费 Python AST，也不再扩展 C-only 语法。
- **可选类型控制流收窄**：`?T` 支持 `none` 字面量、`return none`、`x != none` /
  `x == none` 比较；`if x != none` 真分支与 `if x == none` 假分支把 `x` 收窄为 `T`，
  分支外恢复 `?T`。C 运行时新增 `v_opt_is_some` / `v_opt_is_none`；非法比较与
  `!T` 返回 `none` 各有独立诊断。
- **官方 V conformance 入口**：`tests/conformance/cases/` 14 个官方 V 0.5.2
  （`7647ce1`）对照用例（hello、算术、控制流、字符串、数组、结构体、方法、
  enum、defer、`!T` 结果、接口、嵌套容器、共享前端语法、类型检查/可选收窄）。
  `tests/run_conformance_tests.py` 比较 stdout 逻辑行与退出码；`--update` 从官方 V
  重新生成 golden，`--golden-only` 供无官方 V 的 CI 运行。官方 V 实时差分 14/14，
  golden-only 14/14。
- **C FFI MVP**：`#include <header>` / `#include "header"` 按模块聚合去重；`fn C.name(...)`
  只声明不写函数体，CGen 生成 `extern` 原型与 `Value` 包装器；支持
  `int/i8..u64/f32/f64/bool/string/voidptr` 参数与返回、`void` 返回；`C.` 前缀不经模块限定；
  Linux/macOS 链接追加 `-lm`。新增 `ffi_math` 与非法 FFI 类型/`#include` 诊断用例。
- **最小标准库 `vlib`**：`math`（`pi/abs/abs_int/min/max/sqrt/pow/floor/ceil`，浮点走 FFI）、
  `os`（`args/getenv/exit/temp_dir/read_file/write_file`）、`strings`（`repeat/join/contains/
  starts_with/ends_with/index_of/trim_space/to_upper/to_lower/split/replace`）、
  `arrays`（`sum/min/max/contains/index_of/reverse`，`[]int`）；四个 `vlib_*` 用例覆盖端到端
  `import`。
- **`make test-conformance`**：接入 `make test`，C-only 187 + 模块 63 + 其余 182 + TCC 23 +
  IR 7 + conformance 15 = 477 项；`tests/` 下 276 个 `.v` 文件。
- **conformance 可指定 C 编译器**：`--cc gcc` 透传给 `vlang.py`；Linux golden-only
  与 Windows 官方 V 差分均为 14/14。

### Changed

- **`vcc.py` 本地 GCC 探测按平台选择文件名**：Windows 只找 `gcc.exe`，Linux/macOS
  只找 `gcc`，避免 WSL 误用 `third/pygcc/.../gcc.exe` 导致 `cc1` 缺失。
- `roadmap.md` 批次 A 勾掉 conformance 入口，批次 B 勾掉 FFI 与最小标准库，
  批次 C 勾掉共享前端、冻结口径、类型收窄与 conformance，批次 D 勾掉 sum type；
  `docs/status.md` 测试表与总数更新到 477，并新增共享前端、可选收窄与 sum type 说明。

### Fixed

- **零值声明与 sum 类型的兼容判定**：`Analyzer.compatible` 在 sum 规则之前先放行
  未知类型（`mut x T` 的零值初始化），修复 `cannot initialize ... with unknown`。
- **跨模块 sum 模式**：`match` 分支里写 `mod.Member` 时被当作字段访问，报
  `requires a member name`；`sem` 与 CGen 统一改用成员名补全，支持限定模式。
- **Legacy AOT 恢复共享前端导入**：`vc.py` 从 `front.py` 导入 `FRAME_BYTES` 与
  `FRAME_SLOTS`，修复抽取后 `NameError`；`tests/run_aot_tests.sh` 25/25。
- **Linux 基础回归行尾兼容**：`tests/run_tests.sh` 在比较前统一去除 `\r`，避免
  Windows 检出产生的 CRLF golden 与 WSL 输出全部误判；WSL 20/20。
- **IR 测试选择平台编译器**：`run_ir_tests.py` 仅在 Windows 使用仓库内
  `third/tcc/tcc.exe`；Linux 回退到 `TCC` 环境变量或 `tcc`，`TCC=gcc` 下 7/7。

## [0.2.2] - 2026-11-26

### Added

- **Windows 本机自举**：`build_win.ps1` 直接调用 `third/pygcc/.../w64devkit/bin/as.exe`
  与 `ld.exe` 汇编十个模块，过滤 `.section .note.GNU-stack`，`ld -m i386pep`
  链接后由 `vlib/compiler/pewrap.py` 注入 KERNEL32 导入表；`Makefile` 增加 `win-ps`。
  `bin/v001.exe` 66,048 B，解释器 20/20、功能 11/11。
- **C-only interface**：`interface Name { method(params) Ret }`、值接收者方法集、
  显式接口变量（含 `mut`）、接口参数与返回值、运行期 `Value.tag == 100 + sid`
  标签派发、跨模块 `pub interface`；诊断覆盖缺实现、未知方法、接口零值、`mut`
  接口方法和私有接口。新增 `tests/c_only/interfaces/` 与
  `tests/modules/module_interface/`。
- **struct/方法审查**：重复 struct 名、struct 内重复字段、结构体字面量重复字段均在
  编译期报错；结构体 `==`/`!=`/`<`/`<=`/`>`/`>=` 显式拒绝，避免 boxed `Value`
  按指针身份比较产生静默错误；`&S` 指针接收者的方法值要求根变量可变。
- **struct 字段修饰与嵌入**：默认私有不可变，`mut:` 私有可变、`pub:` 公有只读、
  `pub mut:` 公有可变，支持内联写法；跨模块私有读取、只读字段写入分别报
  `private to module` 与 `cannot assign to immutable field`。裸类型名嵌入生成匿名字段，
  支持字段/方法提升、`mut`/`&S` 提升的路径可变性检查；拒绝 `&T` 嵌入、嵌入环与
  非 struct 嵌入。新增 C-only 成功/诊断夹具与跨模块 `module_fields`。
- **版本命令**：新增 `vlang.py`、`vlang.sh`、`vlang.cmd`、`vlang.ps1`，版本唯一来源为
  `vlib/compiler/version.py`；`vlang -v` 与 `vcc -v` 均输出 `vlang 0.2.2`，其余参数
  转发给 `vlib/compiler/vcc.py`。
- **模块查找路径**：`Loader` 按仓库标准库 `vlib/<module>`、进程当前目录
  `<cwd>/<module>`、项目根 `<project>/<module>` 的顺序查找；入口目录与
  `modules/` 保留为兼容回退，空目录继续向低优先级探测。`stdlib_root`/`cwd`
  可注入，新增 `tests/run_module_lookup_tests.py` 5 项。

### Changed

- C-only 166/166（43 成功 × 2 + 80 诊断/告警）、模块 49/49（16 × 2 + 17 诊断），
  Linux TCC/GCC 与 Windows TCC/GCC 全绿；总计 427 项（含版本命令 4 项、模块查找 5 项），`tests/` 下 236 个 `.v` 文件。
- 结构体比较列为未实现特性，需要逐字段比较；README、`docs/status.md`、
  `docs/tcc-backend.md` 与 roadmap 同步限制与计数。

## [0.2.1] - 2026-11-24

### Added

- **Linux CI**：新增 `scripts/ci_linux.sh`、GitHub Actions `.github/workflows/ci.yml`
  （Ubuntu 22.04，`tcc` / `gcc` 矩阵）与 Gitee Go `.gitee/workflows/ci.yml`
  （独立 `build@gcc` 的 GCC 8.4 与 TCC 0.9.27 两条流水线）。流程覆盖
  `make clean all`、`make test`、`make test-tcc`、`make test-ir`、C-only 与模块
  回归，并校验基准脚本；`.gitattributes` 强制脚本与 CI 配置使用 LF。
- **诊断位置**：解析器记录语句/声明起始偏移，语义检查与模块加载统一输出
  `file:line:col: vc: error: ...`。生成 C 前的类型/字段/导入错误也带位置，跨模块
  错误回退到入口文件。
- **未使用告警**：局部变量与导入未使用时输出 `vc: warning: ...`；函数参数、方法
  接收者和 `or` 的 `err` 不告警。新增 `unused_local`、`warn_unused_import` 夹具，
  测试运行器支持 `.warn` / `expect.warn`。
- **方法值**：`f := p.method` 生成绑定接收者的运行期函数值（`T_FN` +
  `VFn{fn, recv}`）。值接收者在绑定时复制，`&S` 接收者共享对象；`f(args)` 按方法
  签名检查，`str(f)` 输出 `<fn>`；`mut` 接收者方法值报
  `cannot take a method value from mutable receiver method`。方法值状态按作用域
  保存，块内同名变量不会污染外层绑定。新增单文件、作用域与跨模块夹具。
- **基准测试**：新增 `tests/run_benchmarks.py` 与 `tests/benchmarks/`（fib、字符串、
  数组、map、100 函数编译压力），记录编译耗时、运行中位数、C/可执行文件体积；
  `baseline.json` 保存一次 Windows TCC/GCC 快照，支持 `--update-baseline` 和回归提示。
  Makefile 增加 `bench` / `bench-gcc`。

### Changed

- C-only 回归达到 146 项，模块回归 43 项；Linux TCC/GCC 与 Windows TCC 均通过，
  Windows GCC 因宿主可用虚拟内存不足本轮未完成。
- README、`docs/status.md` 与方法/诊断章节同步到 v0.2.1。

## [0.2.0] - 2026-11-23

### Added

- **完整可选类型**（C-only）：`?T` / `!T` 扩展到函数/方法参数、结构体字段、可选局部
  变量与 `[]?T` / `map[K]?T` 容器元素；同基类型实参、字段写入和字面量元素自动
  `v_opt_ok` 包装。`or` 回退块支持多语句与 `err` 绑定，并可 `or { return ... }`
  提前返回；可选零值用空错误串表示 none。IR 优化器记录非字面量声明的变量并禁止
  后续常量传播，修复优化路径把可选值当裸整数解引用导致的崩溃。
- **方法补全（C-only 首批）**：新增 `fn (p &S)` 指针接收者（跳过值复制、允许修改
  共享结构体），并记录方法 `pub` 可见性；跨模块调用非 `pub` 方法报
  `method ... is private to module ...`。新增模块诊断夹具。
- **类型检查补强**：非 `void` 函数/方法要求所有路径返回，新增
  `missing return in function returning ...` 诊断；赋值、字段、索引、map、可选
  包装的兼容性检查沿用统一 `_compatible`。
- **用例补齐**：新增 22 个 C-only 语言夹具（方法、可选、返回路径、match 范围、
  嵌套容器、数组、字符串、声明、循环）与 1 个模块私有方法诊断；仓库 `.v` 用例
  达到 202 个，C-only 139 项、模块 39 项。
- **P1 收口**：解释器、Legacy AOT、`vgen` 继续冻结；方法值/方法表达式、未使用
  变量/导入告警与 span 行列登记为 known-diff，留待解冻批次。
- **嵌套容器与类型化 map 字面量**（C-only）：支持 `map[K]V{...}` 显式类型字面量（含非空
  键值对）、`[]map[K]V`、`map[K][]V`、`[N]map[K]V` 以及 `map[K]map[K]V` 深层嵌套；
  嵌套下标读写与链式赋值（`m['x'][0] = 7`、`a[0]['x'] = 9`）可用。类型化 map 字面量
  在 `sem.py` 校验键/值类型，`vtcc.py` 复用 `v_map_make`，IR 优化器保留 `maptyped` 节点。
  新增 `tests/c_only/containers/nested.v` 与键/值类型诊断夹具。
- **修复嵌套 `for-in` 的 map 指针作用域**：`MapKeyItem *v_mi_*` 与计数值改为在 tag 派发链
  之前声明、map 分支只赋值，派发链结束后统一释放。外层遍历 map、内层再遍历 map 不再
  生成 `'v_mi_*' undeclared` 的 C 编译错误。
- **测试与示例目录按类型重组**：`tests/` 分为 `language/{basics,diagnostics}`、
  `features/`、`c_only/{arrays,containers,strings,declarations,control_flow,methods,diagnostics}`、
  `modules/`、`ir/`、`negative/`；`examples/` 分为 `basics/`、`features/`、`advanced/`、
  `compiler/`，多文件示例统一放入 `multi_file/<name>/`。测试脚本、Makefile、构建入口与
  文档中的路径已同步，`run_c_only_tests.py` 改为递归发现分组用例。
- **C/TCC 成为默认后端**：新增 `vlib/compiler/vcc.py` 默认驱动，`vcc.sh` /
  `vcc.ps1` / `vcc.cmd` 统一入口；默认 TinyCC/C99，`--release` 优先 clang/gcc
  `-O2`，`--asm` 回退 legacy freestanding。
- **Legacy 汇编入口改名**：`vcc.sh` 保留为默认 C 入口，原 AOT 脚本改为
  `vcc-asm.sh`；Makefile 与 AOT/平台/负例测试同步更新。
- **TCC/C 后端**：`vlib/compiler/vtcc.py` 复用 `vc.py` 的 `lex()` / `Parser`，
  把同一 AST 降成单文件 C99；新增后端级包装与 `tests/run_tcc_tests.sh` / `.ps1`。
- 生成 C 使用 `(tag,data)` 值模型，支持标量窄化、字符串、动态数组、结构体构造/
  字段读写、文件 I/O、`argc/arg()` 与编译期不可变检查。
- **C 运行时改为无头文件布局**：通用运行时从 `vtcc.py` 的字符串常量搬到
  `vlib/compiler/crt/funcs.c`；生成 C 以 `#include "funcs.c"` 引入，程序特有的
  结构体/函数/`main` 继续写在生成 C 中。`vtcc.py -o` 自动把 `funcs.c` 与
  `crt/messages.h` 复制到产物目录，`vcc` 临时构建后清理副本。
- **C-only 诊断集中管理**：`sem.py` / `vtcc.py` 不再内联错误文案，统一引用
  `messages.inc` 的 `sem_prefix` / `msg_sem_*` / `msg_c_*`；C 运行时 `v_die()`
  文案集中到 `vlib/compiler/crt/messages.h` 的 `VMSG_*` 宏。`run_c_only_tests.py`
  新增目录完整性与“无内联文案”检查。
- **release 自动发现本地 GCC**：Windows 下 `vcc --release` 自动检查
  `third/pygcc` 与 `third/w64devkit` 内的 `gcc.exe`，并临时把其 `bin` 加入
  子进程 `PATH`；实测 `fib(32)` 从 TCC 的约 1.26 s 降到 GCC `-O2` 的约 95 ms。
- **IR 优化层**：新增 `vlib/compiler/viropt.py`，在生成 C 前把表达式降为三地址 IR，
  默认开启常量折叠（int/bool/str、字符串关系比较与 `len`）、语句级常量传播、
  常量条件分支删除和不可达代码删除；`vtcc.py` 新增 `--no-opt` / `--stats`，
  `vcc.py --verbose` 自动透传统计。
- **IR 测试**：新增 `tests/ir/` 与 `tests/run_ir_tests.py`，覆盖常量折叠、字符串
  折叠、常量分支、常量传播、循环常量环境清理、不可达删除和 `--no-opt` 输出一致；
  `make test-ir` 单独运行。
- **C-only 类型层**：新增 `vlib/compiler/sem.py`，在 C 生成前构建作用域符号表，
  检查重复声明、函数/字段/条件/参数数量、数组与 map 索引赋值和返回类型；
  `vc.Parser` 改为保留参数类型、返回类型和 `map[K]V` / `[]T` 注解。
- **C-only 容器**：`map` 字面量、`m[k]` 读写、`.len`、`k in m`、map `for-in`；
  切片 `a[start..end]` / `a[..end]` / `a[start..]`（副本语义）；数组、map、字符串
  `for-in`。运行时新增 `Map` 与 `v_map_*` / `v_slice` / `v_in`，`Value` 增加
  `T_MAP=4` 标签。
- **C-only 结构体方法**：`fn (p S) name(args) Ret` 值接收者与
  `fn (mut p S) name(args)` 可变接收者；`p.name(args)` 调用、链式返回、方法互调，
  接收者支持变量/结构体字段/数组或切片元素/map 值。值接收者生成 `v_copy_<id>`
  浅拷贝，`mut` 接收者要求根变量可写，临时值上的字段赋值会报
  `assignment target is not a variable, field or index`。Legacy AOT 对方法声明显式报
  `struct methods are C-only; use the C backend`。
- **自动结构体方法**：每个 struct 无需声明即可使用 `.str()`、`.new()`、`.del()`，
  显式同名方法优先。`.str()` 输出 `S{field: value, ...}`，嵌套字段优先调用只读零参数
  `str()`；`.new()` 显式优先，缺失时生成字段零值对象，类型级调用会把新建零值对象
  作为显式方法的接收者；`.del()` 要求 `mut` 接收者，把字段重置为零值，不释放底层
  C 分配。新增 `AUTO_STRUCT_METHODS`、`v_auto_str_<id>` / `v_auto_del_<id>` 生成器和
  3 个自动方法诊断。
- **自动 `.str()` 接入字符串上下文**：`println/print/eprintln` 的结构体参数、`str(p)` /
  `string(p)` 和带字符串操作数的 `+` 现在按静态类型调用 `p.str()`，显式 `str()` 优先。
  `CGen.type_of` 补上字面量/`+` 的字符串类型推断；`string_arg` / `print_arg` /
  `field_repr` 统一选择显式或自动 helper。`println(p)` 不再输出 `<struct>`。
- **静态字符串目标接受结构体**：`CGen.value_for` / `args_for` 在目标类型为 `string`
  时把结构体实参转成 `.str()`。覆盖函数与方法参数、`string` 返回值、`string` 变量/
  字段/数组元素/map 值赋值，以及结构体字面量的 `string` 字段；`sem` 的兼容检查同步
  放行 `string ← struct`。显式 `str()` 内部转换自身类型时强制自动 helper，避免递归。
- **map 键、`.push()` 与内建字符串参数接受结构体**：`map[string]V` 的键查找、键赋值
  和 `in`，`[]string` 的 `.push()`，以及 `read_file` / `write_file` / `append_file`
  的字符串参数都按目标类型调用 `.str()`；`sem` 的 map key / push 检查改用同一
  兼容规则。C-only 回归的运行目录改为临时目录，避免文件内建用例在仓库留下产物。
- **map 删除与键值视图**：新增 `m.delete(key)`、`m.keys()`、`m.values()`。
  `v_map_delete` 用线性探测的向后搬移删除，不引入墓碑；`delete` 要求可变 map，
  键不存在时静默返回。`keys()` / `values()` 返回 `[]K` / `[]V` 新数组，顺序与
  `for-in` 一致。`sem` 新增 map 方法参数/接收者/键类型检查，C-only 回归升至 24 项
  （4 个成功用例 × 优化开关 + 16 个诊断用例）。
- **数组增强**：支持 `[]T{}` / `[]T{...}` 类型化初始化与 `[N]T{}` / `[N]T{...}`
  固定长度数组；`<<` 对动态数组追加单元素、对整数左移，`>>` 右移；新增
  `.sort()`（原地）与 `.sorted()`（副本），元素限数值、`string`、`bool`。运行时新增
  `v_arr_fixed` / `v_arr_sort` / `v_arr_sorted` / `v_shl` / `v_shr`，固定数组零值按
  元素标签递归生成，避免嵌套容器共享指针。`sem` 检查追加可变性/元素类型、固定数组
  长度与禁止扩容、移位整数操作数、排序元素类型与接收者可变性；`vc` 的类型起始探测
  改为递归，避免把 `m[1][0] = x` 误判为固定数组声明。C-only 回归升至 35 项
  （5 个成功用例 × 优化开关 + 25 个诊断用例）。
- **C-only `defer` / `assert`**：Parser 新增 `defer`（块或单语句）与
  `assert cond[, message]`；`sem` 把 defer 限制在函数体顶层、禁止嵌套块和
  defer 内控制流，并检查 assert 条件为 `bool`、消息为 `string`。CGen 用
  `func_defers` 延迟生成，函数返回前倒序执行；显式 return 先把返回值存入
  `v_ret_<uid>` 再跑 defer，确保返回值先求值。运行时新增 `v_assert_fail`
  与 `VMSG_ASSERT_FAILED`，失败输出 `vlang: assert failed[: message]` 并退出 2；
  IR 在 defer 前后清空常量环境。新增 `defer_assert.v` 与 4 个诊断，
  C-only 回归升至 78 项（11 个成功用例 × 优化开关 + 56 个诊断用例）。
- **C-only `?T` / `!T` 首批**：函数/方法返回类型支持 `?T` / `!T`，`error('msg')`
  构造失败值，`expr?` / `expr!` 向匹配前缀的调用者传播，`expr or { fallback }`
  用单个表达式就地回退。`sem` 拆分可选前缀、拒绝可选参数/结构体字段、检查传播
  前缀与回退类型；CGen 用 `Opt { ok, val, err }`（`T_OPT=5`）与 `v_error`
  （`T_ERR=6`）统一运行期表示，可选函数普通 `return` 包 `v_opt_ok`、错误返回包
  `v_opt_err`，自然结束返回 `missing return in optional function`。修复 `println`
  等内建参数被提前求值导致 `or {}` 副作用重复执行的问题。新增
  `control_flow/optionals.v` 与 6 个诊断夹具，C-only 回归升至 86 项
  （12 个成功用例 × 优化开关 + 62 个诊断用例），TCC 与 GCC 均 86/86。
- **原始字符串与 `$obj.field` 插值简写**：新增 `r'...'` / `r"..."`，不做转义和
  插值；`$name` 后可跟 `.field` 链（如 `$p.x`、`$math.Color.red`），`$arr[i]` 仍需
  `${...}`。`tests/c_only/strings/strings.v` 已覆盖原始字符串保留 `\n`/`$` 字面与字段链输出。
- **字符串插值与常用方法**：字符串字面量支持 `$name`、`${expr}` 和 `\$` 转义；
  插值 token 为 `istr`，子表达式复用同一 `Parser`（共享结构体/函数/方法表）。新增
  `.contains()`、`.starts_with()`、`.ends_with()`、`.to_upper()`、`.to_lower()`、
  `.trim_space()`、`.replace()`、`.repeat()`、`.split()`、`.substr()`、`.index()`；
  `sem` 集中登记参数数量/类型与返回类型，`vtcc` 生成 `v_str_*` 运行时调用。运行时
  字符串方法按字节处理：ASCII 大小写、空分隔符逐字节切分、`substr` 夹取边界、
  `replace` 全替换、`index` 未找到返回 `-1`、`repeat` 非正次数返回空串。新增 3 个
  字符串方法诊断，C-only 回归升至 40 项（6 个成功用例 × 优化开关 + 28 个诊断用例）。
- **C-only `match` 语句与表达式**：Parser 新增 `match` 关键字、逗号多值、enum 成员与
  `...`/`..` 闭区间分支；语句可写任意语句块，表达式每个分支限单个表达式。`sem`
  校验主体/模式类型、重复模式、`else` 位置、enum 穷尽性、表达式必带 `else`、分支
  结果类型与表达式主体不得含调用。CGen 语句先求值到局部 `Value` 再生成 `if/else if`
  链，表达式生成局部 `Value` 与分支赋值，避免 TCC 在 `Value` 聚合类型上使用三目
  运算的 ABI 缺口；IR 分支分别优化并在 match 前后清空常量环境。新增 10 个诊断。
- **C-only 声明 `const` / `type` / `enum`**：Parser 新增顶层 `const`（单条与括号成组）、
  `type Name = Existing` 与 `enum Name { ... }`；`KEYWORDS`、`pub` 导出集合、
  字符串插值子 Parser 同步继承。`sem` 新增别名规范化 `norm()`、别名存在性/循环检查、
  常量普通变量/用户函数调用拦截、依赖拓扑排序、循环检测与类型推断，并把
  `const_types` 返回给 CGen。`vtcc` 生成 `static Value v_<name>` 与 `init_consts()`；
  结构体字段/参数/返回/方法与容器类型统一展开别名。运行期新增 enum 标签区
  `T_ENUM_BASE=200`、`v_enum(tag, value)`、`g_enum_str` 钩子与
  `v_enum_str_dispatch`，打印、`str()`、容器与 map 数值键均输出成员名，零值取首成员。
  新增 `msg_const_*`、`msg_type_*`、`msg_enum_*`、`msg_sem_unknown_enum` 与模块私有
  常量/类型/enum 诊断。
- **模块声明导出**：`LoadedProgram` 合并 `const_exprs` / `type_aliases` / `enums`；
  `Resolver` 支持 `pub const`、`pub type`、`pub enum`、`foo.CONST`、`foo.Type`、
  `foo.Color.member` 与私有声明诊断。模块成功用例增至 11 个、诊断 14 个。
- **C-only 模块系统**：新增 `vlib/compiler/modules.py`，支持 `module` / `import` /
  `import ... as` / `pub fn` / `pub struct` / 带点模块名 / `v.mod` 项目根 / 模块查找
  根 / 限定类型 / 跨模块结构体字面量与方法 / 自动 `.str()`。模块目录内混名、缺失或
  空模块、重复别名、私有函数/结构体、未导入类型、重复声明与循环导入均有独立诊断
  （`msg_module_*`），循环链路形如 `main -> a -> b -> a`。
- **模块 AST 合并**：`vtcc.generate()` 在 `source_path` 为真实文件时先走模块加载器；
  声明统一限定为 `<module>.<name>`，`Resolver` 改写调用、类型、字面量、方法接收者、
  常量引用与 enum 成员，再交给现有 `sem` / `viropt` / `CGen`。C 名字把 `.` 换成 `__`；
  结构体仍用 `S_<id>`，运行期 `sid` 分派不受影响。只有已导入别名后的 `alias.member(`
  才按模块调用解析。
- **模块测试与示例**：新增 `tests/modules/`（11 个成功用例 + 14 个诊断）、
  `tests/run_module_tests.py` 与 `make test-modules`；成功用例在优化开/关下用
  TCC/GCC 编译执行。新增 `examples/multi_file/modules/` 多文件示例项目。C-only 诊断目录检查
  同步覆盖 `modules.py`。
- **for-in 元素类型**：CGen 的 `for_in_stmt` 把数组元素类型写入循环变量，修复数组
  元素上调用结构体方法时接收者类型为空的问题。
- **map 键序统一到遍历**：新增 `v_map_key_cmp`，两个数值键按数值、其余按键渲染后的
  字符串、槽位兜底；`v_map_sorted`（格式化）与新增 `v_map_order`（`for-in`）共用。
  `for-in` 不再按哈希槽遍历，`println(map)` / `str(map)` 与遍历顺序一致；测试补了
  数值键格式化、字符串 map 遍历和 `{10, 2, 1}` 的键序。
- **map 输出稳定排序**：`v_to_str` 与 `v_print_value` 共用 `v_map_sorted`，先按
  键的字符串表示排序，同键再按值、哈希槽兜底；`println(map)` / `str(map)` 不再依赖
  插入顺序或哈希槽顺序。当时的 `for-in` 遍历仍是哈希序（后由“map 键序统一到遍历”
  收口），测试补了多键字符串 map 与多键结构体值 map。
- **容器内自动 `.str()`**：生成 `v_struct_str_dispatch(sid, Value)`，通过运行期
  `g_struct_str` 钩子供 `v_to_str` / `v_print_value` 查询。数组、map 和嵌套结构体
  字段中的结构体现在递归输出 `S{...}`，显式 `str()` 保持优先；`v_to_str` 的 map
  分支同时从 `<map>` 改为 `{key: value}`。
- **运行期修复**：`v_to_str` 的数组字符串化不再在每个元素后追加 `]`，多元素数组
  经 `v_add` 拼接时输出 `[1, 2]` 而不是 `[1], 2]`。
- **C-only 测试**：新增 `tests/c_only/` 与 `tests/run_c_only_tests.py`，成功用例在
  优化开/关两种模式下比对 `.out`，诊断用例比对 `.err`；`make test-c-only` 接入。
  `methods.v` 覆盖值/`mut` 接收者、链式调用、字段/数组元素/map 值接收者，
  `auto_methods.v` 覆盖自动 `str/new/del` 与显式覆盖，另有 9 个方法诊断用例。
- 新增 [docs/status.md](docs/status.md) 能力矩阵，明确 `c-only` 与共享子集的边界。
- 新增 [docs/tcc-backend.md](docs/tcc-backend.md)；`roadmap.md` 更新为“C/TCC 默认 +
  release 优化 + IR 优化层”的 P2 路线。

### Verified

- Linux TinyCC 0.9.28rc、Windows TinyCC 0.9.27、Linux gcc 11.4、Windows
  w64devkit GCC 15.2 各对比解释器一次，均为 23/23 通过（22 个成功用例 + `argc/arg()`）。
- **Windows x64 修复**：TinyCC 0.9.27 不支持结构体经 `...` 传递，`println/
  print/eprintln` 改为 `Value[]` 数组；Windows 端由此跑通。
- Windows `vcc.cmd hello.v` / `vcc.ps1 -Release -Cc tcc` 均能产出并运行；
  Windows 解释器 20/20、功能 11/11 保持通过。
- Windows `vcc --release` 自动使用 `third/pygcc` 的 GCC 15.2 编译，产物正确运行；
  `fib(32)` 五次平均：TCC `-O0` 1256.6 ms，GCC `-O2` 95.1 ms。
- IR 专项在 Windows TCC/GCC 与 Linux TCC/gcc 下均为 7/7；C 回归保持 23/23。
- C-only 专项在 Windows TCC 0.9.27 与 w64devkit GCC 15.2 下均为 72/72
  （10 个成功用例 × 优化开关 + 52 个诊断用例）；优化开/关输出一致。
- 模块专项在 Windows TCC 0.9.27 / w64devkit GCC 15.2、Linux TCC 0.9.28rc /
  gcc 11.4 下均为 38/38（12 个成功用例 × 优化开关 + 14 个诊断）；`examples/multi_file/modules`
  在 Windows 与 Linux 均产出 `hello, V` / `12`。
- Linux 侧同步本批后复验：`make test` 172/172、`make test-tcc` 23/23、
  `make test-ir` 7/7，C-only 72/72（TCC 0.9.28rc / gcc 11.4），模块 38/38
  （TCC / gcc），成功与诊断用例输出与 Windows 一致。
- Linux 侧在 `df58614` 上验证字符串批次：C-only 的 TCC 0.9.28rc / gcc 11.4
  均为 40/40，`make test` 172/172、`make test-tcc` 23/23、`make test-ir` 7/7；
  `$name` / `${expr}` / `\$`、11 个字符串方法及三类诊断在 Linux 与 Windows 上
  输出一致。
- Linux 侧在 `338d5f9` 上验证数组增强与 map 删除：C-only 的 TCC 0.9.28rc /
  gcc 11.4 均为 35/35，`make test` 172/172、`make test-tcc` 23/23、`make test-ir` 7/7；
  自动 `.str()` 的隐式字符串上下文、容器内结构体格式化、静态 `string` 目标转换、
  map 键/`.push()`/内建字符串参数转换，以及 map 格式化与 `for-in` 稳定遍历在 Linux
  与 Windows 上输出一致。
- Windows `tcc.exe` 放在本地 `third\tcc`，GCC 放在 `third\pygcc`，二进制不入库；
  C 后端是默认 beta 路径，IR 第一版已落地，P2 的类型检查、CFG/SSA、内联与
  循环不变量外提仍待完成。

## [0.1.8] - 2026-11-22

### Added

- **结构体数组字段**：支持 `arr []T` 声明。字段占 8 字节（数组头指针），三端
  按 `VT_ARR=3` 读写；`[]T` 的元素类型只作语法标注，运行期数组元素仍是
  `(tag, data)`，不强制元素类型。
- **数组字段零值**：省略的 `[]T` 字段不再是 NULL，而是 len=0 的空数组头。
  解释器 `rt_zero_struct` 对数组字段调用 `rt_arr_new`；AOT 与 `vgen` 在编译期
  展开偏移并生成同样的空数组初始化。嵌套结构体里的数组字段也递归处理。

### Added tests

- 新增 `tests/features/struct_array_zero.v`：顶层与嵌套数组字段的省略零值、
  显式 `[4, 5]` 初始化、`.len` 与下标读取。
- 解释器、AOT、`vgen`、Windows 功能测试均注册该用例。

### Verified

- Linux：`make clean && make test` 170/170；`vgen -> vgen2 -> vgen3`
  不动点保持。解释器 20、AOT 25、token 34、AST 31、功能 11、负例 9、
  vgen 24、平台 6、消息 12。

## [0.1.7] - 2026-11-22

### Fixed

- **结构体省略字段的 `string` 零值**：结构体字面量整块清零后，原先省略的
  `string` 字段仍是 NULL，读取、`.len`、字符串比较或打印会段错误。现在
  解释器在 `rep stosb` 后调用共享运行时 `rt_zero_struct`，按 schema 递归遍历
  字段，为每个 `string`（含嵌套结构体里的）分配 1 字节空串；AOT 与 `vgen`
  在编译期展开字段偏移，逐个调用 `rt_value_zero` 写入空串。
- 省略的整数、浮点、`bool` 字段原本已由整块清零得到 `0`/`0.0`/`false`，
  本次一并纳入测试锁定。

### Added

- 新增 `tests/features/struct_zero.v`：覆盖省略的 `i8`/`bool`/`f64`/`i32`、
  顶层与嵌套 `string`、空串 `.len`/比较，以及显式字段覆盖零值。
- 解释器、AOT、`vgen`、Windows 功能测试均注册该用例。

### Verified

- Linux：`make clean && make test` 169/169；`vgen -> vgen2 -> vgen3`
  不动点保持。解释器 20、AOT 24、token 34、AST 31、功能 10、负例 9、
  vgen 23、平台 6、消息 12。

## [0.1.6] - 2026-11-22

### Added

- **变量零值声明**：支持 `mut x i8` / `x i8` 形式的无初值声明。按类型生成
  `0`、`false`、`''`、`0.0`；共享运行时新增 `rt_value_zero`，解释器、AOT、
  `vgen` 三端语义一致。字符串零值分配空串，避免空指针进入 `.len`/比较。
- 新增 `tests/features/zero_values.v`，覆盖 15 个标量类型、不可变零值变量、
  空串比较与后续赋值；解释器/AOT/vgen 三端均通过。
- 项目采用 **MIT License**，新增根目录 `LICENSE`；README 增加许可章节。
- 修正 README 与 `docs/v-basic.md` 中“没有浮点数/细分整型”的过时限制说明。

### Verified

- Linux：`make clean && make test` 166/166；`vgen -> vgen2 -> vgen3`
  不动点保持。新增零值功能后：解释器 20、AOT 23、功能 9、vgen 22。
- Windows：重建 `bin/v001.exe`，解释器 20/20、功能 9/9，PS 5.1 与 PS 7
  均通过。

## [0.1.5] - 2026-11-21

### Added

- **基本数据类型**：新增 `i8/i16/i32/i64`、`u8/u16/u32/u64`、`f32/f64`
  值标签，以及 `byte`（`u8` 别名）、`rune`（`i32` 别名）；默认 `int` 保持标签 0。
- **共享数值运行时** `vlib/compiler/rt_num.inc`：范围检查、标签提升、类型转换、
  f64 构造/格式化、`rt_bin_op` 统一入口；解释器、AOT、`vgen` 三端调用同一套语义。
- **浮点字面量与输出**：支持 `1.5` 形式；`f64` 输出 6 位定点并裁尾 0；
  `nan/inf/-inf` 特殊输出。
- **结构体标量字段**：三端按 1/2/4/8 字节宽度与对齐读写，`f32` 字段 4 字节存储。
- 新增 `tests/language/basics/types.v`、`tests/features/struct_types.v`、
  `tests/features/float_types.v`；全量回归 154 → 163。

### Verified

- Linux：`make clean && make test` 163/163；`vgen -> vgen2 -> vgen3` 不动点仍通过。
- Windows：交叉编译 `bin/v001.exe`（52,224 B），PowerShell 解释器 20/20、
  功能 8/8（含 `struct_types`、`float_types`）。
- `f64(1.5) + 2`、`u64(-1)`、`i8(127)+i8(1)` 溢出、结构体 `i8..f64` 字段
  在解释器/AOT/vgen 输出一致。

## [0.1.4] - 2026-11-21

### Added

- **`vgen` 编译期文案接入同一目录**：`examples/compiler/vgen.v` 新增 `load_msgs()` /
  `msg_get()` / `die()` 族函数，启动时解析 `vlib/compiler/messages.inc`，
  把 key/value 存入 `g[700..1023]` 的 V 侧消息表；约 20 处 `die('...')`
  改为目录键，生成的 `.Lgmsg_type` 也取 `msg_type`。
- `vgen` 支持 `--messages <文件> <源文件>`，可在不覆盖默认目录的情况下
  用翻译版本生成程序；默认仍读取相对仓库根的
  `vlib/compiler/messages.inc`。
- `tests/run_message_tests.sh` 增加 4 项：`vgen` 源码目录键检查、无 `main`
  精确文案、中文参数上限、中文 `msg_type` 汇编输出；消息回归 8 → 12，
  全量 150 → 154。

### Verified

- Linux：`make test` 154/154；`vgen -> vgen2 -> vgen3` 汇编逐字节不动点
  与第三阶段编译仍通过。
- `./bin/vgen --messages <中文目录> four.v` 输出
  `vgen: 错误: 函数最多支持 3 个参数`；生成的 `hello.s` 含
  `.Lgmsg_type: .asciz "类型不匹配"`。

## [0.1.3] - 2026-11-21

### Added

- **AOT 编译期文案接入同一目录**：`vc.py` 启动时解析
  `vlib/compiler/messages.inc` 的 `.asciz`，替换 lexer/parser/codegen 中
  约 30 处硬编码；`V001_MESSAGES` 可在不改源码的情况下选择翻译目录。
  AOT 专用条目使用 `{name}` 占位，`undefined variable: x` 由
  `msg_suffix()` 拼接。
- `docs/i18n.md` 补充 AOT 目录结构、`V001_MESSAGES` 用法和 8 项验证；
  `tests/run_message_tests.sh` 增加 AOT 未定义变量、参数上限、usage、
  目录来源、中文目录切换和生成程序类型错误文案检查，回归 144 → 150。

### Fixed

- **AOT 字符串字面量丢弃非 ASCII 字符**：`escape_asm` 把大于 126 的码点
  全部替换成 `?`，AOT 程序里的中文/UTF-8 字符串会被破坏；改为保留 Unicode
  字符（只转义引号、反斜杠、NUL 与控制符）。新增中文 `println` 实测和
  翻译 `msg_type` 的汇编检查。

### Verified

- Linux：`make test` 150/150；`vgen` 自举不动点和第三阶段仍通过。
- `V001_MESSAGES` 指向临时中文目录时，AOT 精确输出
  `vc: error: 变量未定义: x`。

## [0.1.2] - 2026-11-21

### Added

- **诊断消息单一来源**：新增 `vlib/compiler/messages.inc`，把解释器/AOT 运行时
  所有面向用户的错误文本、`err_prefix`、`colon`、`msg_at_tok`、usage 集中；
  `rt.s` include 后随 `rt.o` 链接到全部目标，翻译只需替换这一个文件。
  新增 `docs/i18n.md` 和 `tests/run_message_tests.sh`（2 项），回归 142 → 144。

### Fixed

- **未闭合字符串诊断被拼接**：`msg_badstr` / `msg_bignum` 使用 `.ascii`，相邻
  字符串没有 NUL，`rt_strlen` 会读穿；改为 `.asciz` 并由消息目录统一管理。
- **Windows 测试在 PowerShell 5.1 下误报**：`2> file` 会把原生 stderr 包成
  `NativeCommandError` 记录，导致 8 个诊断用例假失败；改用 `Start-Process`
  重定向，并给脚本加 UTF-8 BOM（无 BOM 的中文注释会让 5.1 把下一条语句并入
  注释）。PS 5.1 与 PS 7 均为 25/25。

### Verified

- Linux：`make test` 144/144；`bin/v001` / AOT / `vgen` / Windows PE 均从
  `rt.o` 链接同一份消息目录。

## [0.1.1] - 2026-11-21

### Added

- **Unix / BSD / macOS 兼容层**：运行时拆成共享主体 `rt_posix.inc` 加薄平台配置
  `rt_linux.s` / `rt_bsd.s` / `rt_darwin.s`。BSD 使用 syscall 3/4/5/6/1 与
  `open` 标志 1537/521，Darwin 使用 `0x200000x` 与同样的 BSD 标志；错误判定
  分别使用 `jc`（BSD/Darwin）和 `test rax,rax; js`（Linux）。
- **BSD 构建链**：新增 `build_bsd.sh`、`start_bsd.s`；在 Linux 上用 GNU as/ld
  交叉汇编并静态链接 `bin/v001-bsd`。
- **macOS 实验构建链**：新增 `start_darwin.s`、`machofix.py`、`build_macos.sh`；
  将 ELF/GAS 文本转换为 Mach-O 段名，使用 `clang` + `ld -e _start` 链接，
  不依赖 libSystem。macOS 目标仅标记为实验性。
- **AOT 目标选择**：`vcc.sh` 读取 `V001_TARGET=linux|bsd|darwin`，BSD AOT 已
  实际链接为静态 ELF；Darwin AOT 走 Mach-O 转换后链接。
- **平台专项测试**：新增 `tests/run_platform_tests.sh` 6 项，覆盖脚本语法、
  BSD 静态 ELF、BSD syscall 编号与 CF 分支、BSD AOT、Mach-O 文本转换；已接入
  `make test`，回归总数 136 → 142。
- `docs/platforms.md`：记录 ABI/syscall/`open` 标志矩阵、构建命令、macOS
  未验证项与真机验证清单；README/DESIGN 同步平台说明。

### Fixed

- **Linux `CHECK_ERR` 误用裸 `js`**：`syscall` 返回后 RFLAGS 不会按 `rax`
  的负 errno 自动置 SF，导致成功的 `open`/`read` 仍跳错误分支，所有解释器用例
  报 `cannot read file`。改为 `test rax, rax; js` 后恢复 142 项全过。
- **1 MiB 文件读取越界**：`rt_read_file` 只申请 1 MiB 缓冲，读满后仍写 NUL
  终止符，恰好越界 1 字节；改为申请 1 MiB + 1，读取上限仍为 1 MiB。

### Verified

- Linux：`make clean && make` 成功，`make test` 142/142。
- BSD：`bin/v001-bsd`、`bin/hello-bsd` 均为静态 x86-64 ELF；`objdump` 确认
  BSD syscall 编号和 `jb`（CF）错误分支。
- macOS：仅完成文本转换和脚本静态检查；本仓库没有 clang/ld64/macOS 环境，
  Mach-O 汇编、链接、签名、运行均未验证。

### Planned

- 模块/`import`、`map`、进程执行、动态堆扩容。


## [0.1.0] - 2026-11-21

首个稳定审计版本：在里程碑 6 的基础上做了一次全量代码/示例/测试审计，
修正解释器、AOT、`vgen` 与构建脚本中的一致性缺陷。

### Fixed

- **干净构建**：`Makefile` 的模块列表漏掉 `structs.s`、`astdump.s`，导致
  `make clean && make` 在链接阶段失败；现已与 `build.sh` 对齐。
- **三段式 `for`**：解释器无法解析 post 的 `i++`/`i--`；`vgen` 把 post 当成
  循环体第一条语句，并在解析完循环体后才读 post；现在 post 在体前解析、体后发射，
  `continue` 跳到 post 标签。三个后端都把 `for i := ...` 的初始化变量设为可变。
- **`arg(n)` 一致性**：AOT 产物原先只有 program+用户参数，`arg(2)` 与解释器不一致；
  新增 `rt_argv_prepare`，在 index 1 插入编译期源路径，使解释器/AOT/`vgen`
  统一为 `arg(0)=程序`、`arg(1)=源文件`、`arg(2)+=用户参数`。
- **多维下标赋值**：`vgen` 原先只支持一层 `a[i] = v`，`m[0][1] = 9` 会被当作
  表达式并报语法错误；现在 `looks_index_assign` 与 `parse_index_assign` 支持
  任意深度的连续下标，并在运行期检查中间元素必须是数组。
- **`vgen` 三段式 `for` 的后置代码**：先解析 post 到临时输出数组，循环体结束后
  再发射，避免 post 静默丢失或重复执行。
- **诊断输出**：`rt_error/2/3` 改走 fd 2；新增 `rt_write_err`、`eprintln(s)`
  内置函数（解释器/AOT/`vgen` 均支持），`vgen` 的编译错误不再污染 stdout 汇编。
- **文件错误文案**：读失败统一 `cannot read file`，写失败统一 `cannot open file`。
- **容量保护**：`vgen` 对 64 局部变量、16 结构体、64 字段、1024 字符串、
  170 层循环、256 个函数返回类型、3 个参数给出明确编译期错误，避免越界覆盖
  字符串池/结构体表。
- **Windows 运行时**：新增 `g_stderr` 与 `rt_write_err`，错误输出与 Linux 对齐。

### Added

- `tests/features/for_c.v`：三段式 for、break/continue、嵌套循环。
- `tests/features/multi_index.v`：二维/多维数组读写、`a[i][j] = v`。
- `tests/language/basics/eprint.v`：stderr 行输出。
- `tests/run_negative_tests.sh`：7 项负例，断言诊断只进 stderr、stdout 不混入，
  并覆盖 vgen 无 `fn main`、65 局部变量、4 参数、AOT 4 参数的编译失败路径。
- AOT/vgen 回归加入 args、for_c、multi_index、eprint；解释器 19、AOT 20、
  token 33、AST 30、功能 6、负例 9、vgen 21 项。
- `examples/advanced/for_c.v`、`multi_index.v`、`args.v`、`string_ops.v`。
- Windows 测试脚本改为分离捕获 stdout/stderr，再按固定顺序比较，避免
  PowerShell `2>&1` 不保证原生写顺序导致 `eprint` 偶发失败；功能脚本扩到 6 项。

### 里程碑 5–6 详细记录

- **里程碑 5：AOT 后端支持数组与结构体**。
  - 动态数组：`[]` 字面量、`.len`、`a[i]` 读/写、`a.push()`，降成
    `rt_arr_new/push/get/set` 调用。
  - 结构体：`struct` 声明、命名初始化、字段读/写、嵌套结构体；布局在 Python
    端按 C 规则计算，字段访问降成固定偏移，生成物不依赖 schema 表。
  - 文件 IO：`write_file(path, data)`、`append_file(path, data)` 进入 AOT。
  - 新增 AOT 功能回归 `tests/features/array.v`、`struct_aot.v`、`fileio.v`，
    AOT 用例从 13 项增至 16 项。

- **里程碑 6：V 写的代码生成器与自举**。
  - `examples/compiler/vgen.v` 用纯 V 读取 `.v` 源码，生成与 `vc.py` 同 ABI 的 GAS
    Intel 汇编；链接 `rt.o + rt_linux.o + data.o` 后得到零 libc 独立 ELF。
  - 自带单遍递归下降解析器，覆盖里程碑 5 的数组、C 布局结构体、
    `write_file/append_file`；不依赖 `vparse.v --ast`。
  - 字符串参数类型、函数返回值类型进入代码生成器的类型表；未知类型下标与
    `.len` 在运行期按 tag 分派（字符串/数组），不再一律按数组处理。
  - 修复 `a[i] = v` 漏跳过基名、把整个 `a[i]` 当索引的 bug；修复后
    `a[0]=9` 才真正写到 0 号元素。
  - 修复函数参数类型被登记为空串、导致 `s[i]` 生成 `rt_arr_get` 的问题。
  - 自举达到不动点：`vgen` 生成 `vgen2`，`vgen2` 生成 `vgen3`，两份汇编
    逐字节相同；`vgen3` 可编译 `hello.v`。
  - 新增 `tests/run_vgen_tests.sh`（17 项，含 15 个源码用例、自举不动点、
    第三阶段编译），新增 `examples/features/string_fn.v` 与 `examples/README.md`。


## [0.0.1] - 2026-11-21

首个可运行的里程碑版本：tree-walking 解释器 + Python AOT 前端，Linux 静态 ELF
与 Windows PE32+ 双目标。

### Added

- **解释器骨架**：GNU as Intel 语法手写，freestanding，无 CRT/libc；Linux 走
  syscall，Windows 走 KERNEL32，内部统一 SysV 调用约定。
- **词法/语法**：`fn`、`mut`/不可变声明、`if/else`、`for`（条件式/三段式/无限）、
  `break/continue/return`、字符串/整数/布尔、`+ - * / %`、比较、`&& ||`、一元
  `- !`、`//` 注释、`--tokens` 与 `--ast` 调试输出。
- **运行时**：32 MiB bump 堆、字符串拼接与比较、整数转字符串、栈帧与递归、
  不可变变量检查、除零/类型/越界错误。
- **里程碑 1**：字符串下标 `s[i]`、`chr(n)`、`argc()/arg(n)`、`read_file(path)`。
- **里程碑 2**：纯 V 词法器 `examples/compiler/vlex.v`，与汇编 `--tokens` 逐字节一致；
  可被 AOT 编译成独立 `bin/vlex`。
- **里程碑 3**：纯 V 语法器 `examples/compiler/vparse.v`，输出后缀 AST 轨迹，与汇编
  `--ast` 逐字节一致；可解析自身。
- **里程碑 4**：
  - 动态数组：`[]` 字面量、`.len`、`a[i]` 读/写、`a.push()`；容量 0→4 后翻倍，
    元素 16 字节 `(tag,payload)`，越界报 `array index out of range`。
  - 结构体：命名初始化 `Point{x: 1, y: 2}`、字段读/写、嵌套结构体；字段按 C
    布局排列（自然对齐、无隐藏头），类型信息放在独立 schema 表。
  - 文件 IO：`write_file(path, data)` 覆盖写、`append_file(path, data)` 追加写，
    均返回 `bool`；Linux 用 `open/write/close`，Windows 用
    `CreateFileA/WriteFile/SetFilePointerEx`。
  - Windows argv：`start_win.s` 切分 `GetCommandLineA`，`argc()/arg(n)` 与 Linux
    同语义；Windows 同时支持 `--tokens/--ast`。
  - 调试内置 `sdump()`：打印全部结构体 schema、字段偏移与类型。
  - 功能回归 `tests/features/` 与 `tests/run_feature_tests.sh`、Windows PowerShell
    版本。

### Changed

- 目录重构：编译器源码集中到 `vlib/compiler/`，可执行文件到 `bin/`，语法文档到
  `docs/v-basic.md`，回归测试到 `tests/`。
- `N_INDEX` 从 19 调整为 21，避开 `N_INC=19`；新增 `N_NIL=22`。
- 结构体字段表项从 24 字节修正为 32 字节（4 个 qword），schema 项扩到 576 字节，
  修复首字段 `type` 与第二字段 `name` 重叠导致的类型读错/段错误。
- 结构体字面量改为先查 schema：只有已注册的结构体名后跟 `{` 才按字面量解析，
  避免 `if k < b { ... }` 被误吞。
- 字符串未知转义保留反斜杠（如 `\v`），已知转义 `\n \t \r \0 \\ \' \"` 不变。

### Fixed

- 嵌套结构体字段读取重复叠加 `VT_OBJ_BASE`，导致 `o.i.a` 段错误。
- 嵌套结构体初始化写入指针而非内联字节，改为按 schema 大小 `rep movsb`。
- Windows `write_file` 把 `GENERIC_WRITE` 覆盖成追加标志，导致文件创建成功但
  写入 0 字节；现保留访问权限并单独保存追加标志。
- Windows `append_file` 未实现追加语义，现用 `OPEN_ALWAYS + SetFilePointerEx`。
- 循环体内同名 `:=` 绑定被 `frame_lookup` 命中旧槽，改为同帧优先覆盖。

### Tests

- Linux：解释器 18/18、AOT 16/16、token 30/30、AST 28/28、功能 4/4。
- Windows：解释器 18/18、功能 4/4（`tests/run_win_tests.ps1`、
  `tests/run_win_feature_tests.ps1`）。

### Known limitations

- AOT 不支持 `sdump()`；结构体仍只支持命名初始化、静态类型可推断的字段访问。
- 结构体只支持命名初始化；无位置初始化、方法、数组字段、作为参数/返回值。
- 数组无类型化字面量 `[]int{}`、`<<`、切片、`for x in arr`。
- 无模块/`import`、`map`、浮点、全局变量、闭包。
- 单文件 1 MiB、8192 token、16384 AST 节点、32 MiB 堆为硬上限。
- Windows 源码中的路径建议用 `/`，避免 `\t`/`\n` 被当作转义。

