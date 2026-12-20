# vlang 全栈路线图

> 当前基线：vlang `v0.6.0`（2026-12-20）——P5 生产可用收口：`vlib` 20 个模块（`veb` 路由、`tmpl`、`static`、`ops`、`sqlite`、`orm`、`auth`、`task`、`config`）、board 与 contacts 两个 E2E 示例、`v new`/`v run`/`v build`、目录打包 + Dockerfile + systemd、运行时请求级 arena + 结构体 `v_zalloc` + 连接级作用域；soak 门槛达标（Linux 1,800 s / 12,000 请求 0.00%，Windows 1,200 s / 24,000 请求 −24%）。回归：c-only 354 + module 83 + selfhost 37 + cache 21 + vcmd 15 + version 4 + web E2E 2 + AST 495 + cgen 236 + sem 354 + lexer 520
> 历史基线：vlang `v0.4.0`（2026-12-10）+ C/TCC 默认后端、IR 第一版、C-only 容器/数组/字符串插值与方法、接口（值接收者、跨模块 `pub interface`）、`const`/`type`/`enum`、`match`、`defer`/`assert`、完整可选类型、嵌套容器与类型化 map 字面量、C-only 模块与 `v.mod`、结构体字段修饰/嵌入、`vlang -v`、模块查找、`file:line:col` 诊断、共享 `front.py`、C FFI MVP 与 `vlib/math|os|strings|arrays`、sum type、泛型函数与结构体、`$if T is` 编译期类型分派、函数值与闭包、多返回值、默认参数与可变参数、文件系统 API/`strings.Builder`/排序、分配器抽象与最小 `unsafe`（`vlib/runtime`）、运行时按可达性裁剪、`tests/conformance/` 官方对照 19 例，以及 F1/F2/F3 自举差分（词法器 393 个 `.v`、AST 368 个 `.v`、C 代码生成 180 个 `.v`，全部与 Python 侧逐字节一致，`selfhost/codegen.v` 已能生成自己；F4 自编译 180 个语料 + F5 三阶段不动点；产物体积门禁 `hello` 22,016 / `fib` 25,600 字节；编译缓存 `hello` 162→67 ms、`codegen.v` 879→97 ms）（2026-12-10，182 项 + C 23 项 + IR 7 项 + C-only 272 项 + 模块 83 项 + conformance 19 项 = 586）
> 对齐目标：V `0.5.2`（2026-07-12，commit `7647ce1`）
> 文档状态：执行中 + 可勾选检查清单，2026-12-20
> 设计原则：One Policy Principle（唯一做法原则）——同一语义只允许一种行为，同一能力只保留一种对外写法，任何语义变更必须通过同一套四端回归。
> 当前执行口径：**只推进 C/TCC 后端；解释器、Legacy AOT、`vgen` 冻结在共享子集**。清单中的“四端一致”项在解冻前只按 C-only 验收，解冻后补跑另外三端。

## 0. 当前执行计划（2026-12-20）

> 目标：批次 A–F、S1–S7、P3–P5 均已完成，v0.6.0 收口（生产可用：web 栈、数据层、部署、soak 门槛）。运行时拆多翻译单元经实测否决（数据见 `docs/tcc-backend.md`）；下一步按 5.3 的顺延清单推进 `comptime` 基础、attributes、共享 AST→HIR 与 1,000 行 CLI 目标。
> 本节只记录批次门禁，细项仍在 5.3 对应版本清单；销项必须同时有代码、测试、文档和 commit/平台证据。

### 批次 A：v0.2.2 收口（已完成）

- [x] Linux TCC/GCC 全矩阵重跑：C-only、模块、TCC、IR、功能 — Linux TCC 0.9.27 / GCC 13.3：C-only 166/166、模块 49/49、IR 7/7、TCC 23/23、功能 11/11（`2fc977d`）
- [x] 打 `v0.2.2` annotated tag；release notes 记录 427 项与 commit `50d33e3`
- [x] 建 `tests/conformance/` 最小入口：12 个官方 V 0.5.2（`7647ce1`）样例，差分 stdout 与退出码；golden 已提交，可 `--golden-only` 无官方 V 运行
- [x] 提交本计划与基线更新（`b2912a7`）

### 批次 B：最小标准库 + C FFI（v0.3 前置）

- [x] C FFI MVP：`#include`、`fn C.xxx`（无函数体声明 + `Value` 包装器）、`int/i8..u64/f32/f64/bool/string/voidptr/void` 映射、`-lm` 链接参数
- [x] `vlib/math`：`pi/abs/abs_int/min/max/sqrt/pow/floor/ceil` + `vlib_math` 用例（`sqrt/pow/floor/ceil` 走 `C.*`）
- [x] `vlib/os`：`args/getenv/exit/temp_dir/read_file/write_file` + `vlib_os` 用例
- [x] `vlib/strings`、`vlib/arrays`：不依赖泛型的常用函数 + `vlib_strings` / `vlib_arrays` 用例
- [x] 端到端：`import math` / `import os` 经 vlib 查找并编译运行；`ffi_math` 直接 `C.sqrt` 用例
- [x] 回归：模块 61/61（Windows TCC/GCC、Linux gcc 13.3）、C-only 166/166、IR 7/7、conformance 12/12；Linux TCC 待复跑

### 批次 C：共享前端与类型检查（v0.3）

- [x] 抽 `front.py`：统一 lexer/parser/AST/span/类型辅助，C 后端、`sem`、`modules`、`viropt` 与 `vc.py` 均改为消费同一实现
- [x] 解释器与 `vgen` 冻结在共享子集；`vc.py` 删除重复解析器，仅保留 Legacy AOT Codegen；`vgen` 不再扩展
- [x] 类型检查器：表达式/函数签名/赋值兼容/接口实现；新增 `?T` 的 `none` 比较、`return none` 与 `if x != none` / `if x == none` 分支收窄
- [x] `tests/conformance/` 覆盖共享前端与类型检查：新增 `front_syntax`、`typecheck_flow`（当时合计 14 例）

### 批次 D：语言核心（v0.3，主体随 v0.3.0、剩余项随 v0.3.1 发布）

- [x] sum type：声明（`type X = A | B`，成员可为 struct/enum/内建标量）、构造 `X(V{...})`、`is`/`as`、`match` 分支收窄与穷尽检查、跨模块 `pub type` + 限定模式 `mod.V`
- [x] 泛型函数：`fn f[T](x T) T` 声明、按实参推断与显式 `f[int](...)`、单态化（`mangle_instance`）、`?T`/`[]T`/`[N]T`/`map[K]V` 复合类型、泛型调泛型、跨模块 `pub fn`
- [x] 泛型结构体与方法：`struct Pair[T]` 声明、`Pair[int]` 标注/字面量（含位置式与零值）、字段类型替换、泛型方法 `fn (s Stack[T]) push(v T)`、嵌套/数组/map 组合、跨模块 `pub struct`
- [x] 泛型约束：官方 V 0.5.2 已移除 `[T: X]` 语法，改用编译期类型分派 `$if T is Type { } $else $if ... $else { }` 达成同等能力——单态化时按绑定类型裁剪分支，未选中的分支不参与类型检查（因此可在分支内写只对该类型合法的方法/运算符）；支持内建类型、`[]T` 复合类型、同名 struct/enum 与 interface 实现匹配、泛型结构体方法内使用、跨模块限定
- [x] 闭包与函数值：函数类型 `fn (int) int` 作参数/返回值/结构体字段/数组元素/`type` 别名、具名函数作值 `f := add`、任意表达式作 callee（`fns[0](x)`、`h.op(x)`）、匿名函数 `fn (x int) int {...}`（含立即调用与 `fn ()` 无返回）、显式捕获 `fn [a, b] (...)`、按值捕获快照、跨模块 `pub fn` 作值；隐式捕获列表与 `fn` 类型零值声明属本子集超集
- [ ] `comptime` 基础、attributes（顺延；`unsafe` 已在 v0.3.1 完成）
- [x] 多返回值、默认参数、可变参数（v0.3.1 完成）
- [ ] 1,000 行、10 模块、泛型容器 CLI 可编译（顺延）

## 1. 结论先行

1. **当前 vlang 不是“只差几个库”的 V**。它是一个能跑最小子集的 tree-walking 解释器，加上一个 Python AOT 前端和一个自举代码生成器；距离“全栈开发”缺的是语言核心、类型系统、运行时、标准库、工具链、生态六层能力。
2. **不能把“达到 V 0.5.2”理解成一次性补齐所有语法**。V 0.5.2 已经是带 GC、ownership、V2 后端、veb、ORM、模块、泛型、接口、sum type、C 互操作的完整工具链；vlang 目前已有 C-only 模块、接口、sum type 与泛型函数首版，但仍无 GC、网络、数据库。
3. **推荐路线是“先全栈 MVP，再兼容收敛”**：先用一个可部署的 Web 应用倒逼语言、运行时和标准库，再做 V 0.5.2 兼容性加固。这样每一步都有可运行产物，不会陷入“先补三年语法再写第一个页面”。
4. **全栈目标建议采用 hosted 运行时**：保留纯汇编 freestanding 模式作为项目特色，同时新增 hosted 后端（生成 C，或生成汇编并链接 libc）承接 TLS、SQLite、DNS、线程等能力。继续用纯汇编从零实现这些基础设施，工期至少乘以 2–2.5。
5. **粗估**：做到“可部署全栈 MVP”约 55–75 人月；3 人核心约 18–25 个月，5 人约 11–15 个月，单人约 4.5–6 年。做到“V 0.5.2 常用面兼容”约 85–120 人月；3 人约 30–40 个月，5 人约 18–24 个月，单人约 7.5–10 年。以上含约 25% 缓冲，不含 GUI/移动端/Wasm/内核等非全栈目标。

## 2. 基线、目标与“达到”的定义

### 2.1 当前基线 v0.4.0 + C/TCC

| 层面 | 已具备 | 关键限制 |
|---|---|---|
| 语言 | 函数、变量、`if/else`、三种 `for`、`break/continue/return`、字符串、动态数组、结构体、结构体数组字段、基本数值类型、零值、文件 IO；C-only：`map`、切片、数组/map/字符串 `for-in`、字符串插值（含原始字符串与 `$obj.field`）/11 个字符串方法、结构体方法（值/`mut`/`&S` 接收者、可见性、方法值、自动 `str/new/del`）、结构体字段修饰/嵌入、接口（值接收者、跨模块 `pub interface`）、`const`、`type` 别名、`enum`、`match`、`defer`、`assert`、完整 `?T`/`!T` 可选类型与 `or {}`、模块 `module`/`import`/`pub`/`v.mod`/别名/循环检测/三级查找、`vlang -v` | 接口为首版（值接收者、不能作字段/数组/map 值静态类型、无下转）；sum type 首版（成员限 struct/enum/内建标量，收窄仅裸变量 subject）；泛型首版（函数与结构体单态化，约束用 `$if T is` 静态分派而非 `[T: X]`）；闭包首版（显式/隐式捕获列表、按值快照，捕获结构体为浅拷贝，捕获环境不参与回收，闭包内不能 `break`/`continue` 外层循环）；`defer` 仅函数体顶层；`assert` 无源位置；方法无同名多签名重载、方法表达式、`mut` 接收者方法值；类型别名无前向声明；enum 无基类型/重复数值检查/整数互转；结构体比较显式拒绝、字段级 `__global` 未实现；模块无依赖字段/锁文件 |
| 类型系统 | 运行期 `(tag,data)` 值模型；结构体静态布局；数值宽度与零值；C-only `sem.py` 作用域符号表、字段可见性/可变性、泛型推断与单态化、`$if T is` 分支裁剪 | 无完整类型推导；C-only 检查未回填解释器/AOT/vgen；泛型约束只在单态化期生效（`$if` 之外无约束语法）；sum type 分支收窄仅裸变量 |
| 后端 | 解释器、C/TCC 默认后端 `vtcc.py`、Python AOT `vc.py`、自举 `vgen`；共享前端 `front.py`，C 后端与 `vc.py` 共用 lexer/parser/AST；C/TCC 模块先合并 AST 再生成 C | C 后端仍是单翻译单元；IR 为第一版（表达式三地址 + 常量传播/死分支），无 CFG/SSA/内联；`vgen` 仍自己解析源码并冻结在共享子集；模块无跨进程增量编译，重复编译靠内容寻址编译缓存（`vcache.py`）加速 |
| 运行时 | C 模式 libc + `Value/Arr`；freestanding 模式零 libc + syscall；C FFI 首批（整数/浮点/字符串/`voidptr`）与 `vlib/math|os|strings|arrays` | C 模式字符串/数组/结构体不回收；无 GC/ownership；无线程/通道；无网络；无 TLS；FFI 无变参/回调/结构体按值；标准库函数无泛型 |
| 平台 | Linux x86-64（TCC 0.9.28rc / gcc）；Windows PE（TCC 0.9.27）；BSD ELF 与 macOS Mach-O 实验目标 | macOS 未实测；无 ARM64；hosted 动态链接未接 C 库 |
| 工具链 | `vcc` 默认驱动（TCC、`--release`、`--asm`）、`vlang` 版本入口、`build.sh`、`build_win.sh`、`make test`、182 项 + C 23 项 + IR 7 项 + C-only 272 项 + 模块 83 项 + conformance 19 项 + 缓存 21 项 + 体积门禁 2 项 + 自举不动点/语料重跑 | 只有 `vlang -v` 与 `vcc` 驱动，无 `v`/`vpm`/`fmt`/`vet`/`doc`/LSP；`v.mod` 只解析项目名 |
| 工程 | One Policy 文档、四端回归、单一诊断目录、官方 conformance 19 例 | C 后端类型检查仍有边界；conformance 仅覆盖最小交集；缺长跑、模糊、性能、安全测试 |

### 2.2 目标基线 V 0.5.2

V 0.5.2 的关键面包括：模块与 `v.mod`、泛型、接口、sum type、Option/Result、`comptime`、GC 与 ownership、C 互操作、veb Web 框架、内置 ORM、`json2`、`net.http`、i18n、并发、`v` CLI、`vpm`、`vfmt`、`v vet`、`v test`、LSP 等。全栈开发真正依赖的是其中“语言核心 + hosted 运行时 + Web/DB/JSON/网络 + 工具链”这一条纵切面，而不是全部语法特性。

### 2.3 建议把“达到”拆成三层

| 层级 | 定义 | 目标 |
|---|---|---|
| T1 语言兼容 | 选定 V 0.5.2 常用语法/语义语料，vlang 与官方 V 输出一致 | 首期 100% 通过精选语料；长期覆盖 90% 以上常用面 |
| T2 全栈可用 | 能独立开发、测试、部署一个带数据库和登录的 Web 应用 | 本文第 6 节 DoD 全部通过 |
| T3 工具链/生态 | `v` CLI、模块、包管理、格式化、检查、文档、LSP、发布 | 首期覆盖开发闭环；不追求与官方 V 完全同构 |

**不承诺**：与 V 0.5.2 的 GUI、移动端、Wasm、操作系统/内核、全部标准库 1:1 对齐。把这些放进长期池，不阻塞全栈 MVP。

## 3. 全栈硬缺口

优先级：P0 = 不做就无法全栈；P1 = 能做但不可维护/不安全；P2 = 体验与生态。

| 能力 | 现状 | 目标 | 阻塞场景 | 优先级 |
|---|---|---|---|---|
| 模块/导入/`v.mod` | `import`、多文件模块、`pub`、`pub const/type/enum`、模块查找根、循环导入报错（C/TCC 首版） | 回填旧端、`pub` 字段/方法、依赖/锁文件 | 任何真实项目 | P0 |
| 静态类型检查 | 运行期 tag 分派 | 类型推导、参数/返回检查、可见性、未使用变量/导入告警 | 可靠重构、错误前移 | P0 |
| 结构体方法/枚举/`match` | 方法（C-only，值/`mut` 接收者）；enum（C-only） | 完整方法集、可见性、穷尽 `match` | 领域模型、ORM、路由 | P0 |
| 集合 | 动态数组、结构体数组字段；C-only `map`/切片/固定数组/排序/嵌套集合 | 过滤/映射、回填旧端 | 请求参数、JSON、ORM | P0 |
| 错误模型 | `exit`/诊断文本 | `?T`、`!T`、`or {}`、`?`/`!` 传播、强制错误处理 | 文件/网络/DB 错误 | P0 |
| 内存管理 | bump 分配，不释放 | 精确 GC 或 ownership/autofree；请求级 arena；长跑不漏 | Web 服务长期运行 | P0 |
| C FFI/libc | 零 libc | `#include`/`fn C`、链接库、回调、结构体 ABI | SQLite、TLS、系统 API | P0 |
| 并发 | 无 | `spawn`、`chan`、`select`、`sync.Mutex/WaitGroup`、原子操作 | 请求并发、后台任务 | P0 |
| 网络/HTTP/TLS | 无 | TCP/UDP、HTTP 客户端/服务端、header/cookie、TLS | Web 全栈 | P0 |
| JSON | 无 | `json2` 编解码、结构体映射、编译期代码生成 | API、配置、ORM 序列化 | P0 |
| 模板/静态资源 | 无 | 编译期模板、转义、布局、静态文件、gzip | 页面渲染 | P0 |
| 数据库/ORM | 无 | SQLite 驱动、CRUD、事务、迁移、连接池 | 业务数据 | P0 |
| 会话/认证/安全 | 无 | Cookie session、密码哈希、CSRF、CORS、安全头 | 登录后台 | P0 |
| i18n | 消息目录 | 翻译表、复数、模板内插值、locale 切换 | 中英双语 | P1 |
| 工具链 | shell 脚本 | `v run/build/test/fmt/vet/doc`、`v new` | 日常开发 | P0 |
| 包管理 | 无 | `v.mod`、本地/远程依赖、锁文件、semver | 复用生态 | P1 |
| 诊断/LSP/调试 | 文本错误 | 带 span 的诊断、JSON 诊断、LSP、DWARF/gdb | 开发效率 | P1 |
| 测试/CI | 182 项小用例 + C 23 + IR 7 + C-only 166 + 模块 49；GitHub/Gitee CI 矩阵 | 单元/集成/E2E、长跑、模糊、性能门禁、更广 CI 矩阵 | 发布质量 | P0 |
| 部署 | 单文件 ELF/PE | 单二进制、graceful shutdown、日志、健康检查、Docker | 上线 | P0 |
| 安全/性能 | 未系统化 | 边界检查、SQL 注入/XSS/CSRF 防护、压测、soak | 生产可用 | P0 |

## 4. 架构决策

### 4.1 一个前端，多个后端

当前解释器、`vc.py`、`vgen` 各有一套解析逻辑。全栈阶段必须先收敛：

```
源码
  -> 词法/语法（唯一实现，带 span）
  -> 类型检查 / 模块图 / 脱糖
  -> 类型化 IR
      -> 解释器（开发/测试）
      -> C/TCC 后端（默认，hosted）
      -> asm 后端（legacy freestanding）
      -> vgen（自举对照，最终消费共享 IR）
  -> 统一运行时接口 + 标准库
```

约束：

- 同一段源码在四个消费者上必须同语义；用 `tests/conformance/` 统一跑。
- **默认后端固定为 C/TCC**：日常开发、测试和发布候选都先走 `vcc`；asm 后端只作为 freestanding 特色与回归对照。
- `vgen` 不再自带独立解析器；改为消费共享 IR。`vc.py` 降级为 bootstrap/对照工具，最终冻结。
- 任何新语法先写语义规范 + 四端用例，再写实现。

### 4.2 freestanding 与 hosted 双模式

| 模式 | 用途 | 运行时 | 约束 |
|---|---|---|---|
| freestanding | 保留项目特色、教学、内核/嵌入式探索 | 现有零 libc + syscall | legacy `vcc-asm.sh`，不承担全栈主目标 |
| hosted | 全栈开发、服务器、桌面工具 | libc + C 库（SQLite/TLS 等） | 默认 `vcc`（TCC），release 用 clang/gcc |

默认 hosted 后端生成 C99，再交给 **TinyCC** 编译，保证开发迭代速度；`--release`
优先 clang/gcc `-O2`，因为 TCC 的优化能力有限。TLS、DNS、SQLite、线程、系统 API
的 ABI 和平台差异极大，用汇编直接维护成本不可控，因此不再把 hosted 能力压在汇编上。
**One Policy 约束的是语义，不是后端数量。**

如果坚持纯汇编全栈，把 P3–P5 的工期按 2–2.5 倍计算，并把 TLS/SQLite 列为高风险专项。

### 4.3 内存策略

全栈服务不能继续用“只分配不释放”的 bump allocator。建议分两步：

1. **请求级 arena**：HTTP 请求内分配统一走 arena，响应结束整体释放；先保证 Web 不漏。
2. **全局 GC/ownership**：实现精确 mark-sweep（先 stop-the-world，再并发），或引入 ownership/autofree。启动前必须明确：
   - 栈/寄存器根扫描；
   - 全局/静态根；
   - 线程本地根；
   - finalizer/弱引用是否支持；
   - `-gc none` 与手动释放的边界。

没有第 2 步，不允许把服务称为“可长期运行”。

### 4.4 以官方 V 0.5.2 为对照，不做静默分叉

- 固定 `7647ce1` 为对照版本，升级需单独评审。
- 建 `tests/conformance/`：同一 `.v` 输入，分别跑官方 V 与 vlang，比较 stdout/stderr/退出码/编译结果。
- 差异分三类：`must-fix`（语义错误）、`known-diff`（文档记录）、`out-of-scope`（非目标）。
- 禁止“文档写支持、实现不支持”或“解释器能跑、AOT 另算”。

## 5. 分阶段路线图

> 周期按“3 人核心（编译器/运行时/标准库+Web）+ 1 人 QA/文档兼职”估算；5 人团队可压缩约 35%，单人按人月直接换算。

### P0：基线与架构（第 0–1 月）

**目标**：把“往哪走”定死，避免边写边改架构。

工作包：

- 固定 V 0.5.2 `7647ce1` 为对照基线，记录官方编译器安装与运行方式。
- 建 `tests/conformance/`：语言、运行时、标准库、工具链四类语料；先收录当前 173 项。
- 写 ADR：hosted 后端、共享前端、GC 方案、平台优先级、非目标。
- 重构前端目录：抽出 `front/`（lexer/parser/AST/span），解释器先接入。
- CI：Linux x86-64 必跑；Windows 必跑；BSD/macOS 先做构建冒烟。
- 建立 `docs/status.md`：每项能力标 `todo/partial/done`，与 roadmap 对齐。

验收：

- `make test` 仍为 182/182。
- 同一份 AST 能被解释器消费；`vc.py`/`vgen` 至少共用词法层。
- CI 能在 PR 上跑 Linux+Windows。

### P1：语言核心与模块（v0.2，第 1–4 月）

**目标**：从“单文件玩具”变成“能组织真实项目”。

工作包：

- 模块系统：`module`、`import`、`pub`、`v.mod`、模块查找根、别名、循环导入检测
  （C/TCC 首版已完成，见 `modules.py` 与 `make test-modules`；旧端未解冻）。
- 语言声明：`const`、`type` 透明别名、`enum`（C/TCC 首版已完成，见 `sem.py` / `vtcc.py`
  与 `make test-c-only`；别名前向声明、enum 基类型留在后续）。
- 类型化 AST：变量/函数/结构体符号表，参数与返回类型真正参与检查。
- 扩展结构体方法：指针接收者 `&S`、方法可见性、方法表达式与接口方法；值/`mut`
  接收者与自动 `str/new/del` 已作为 C-only 第一版落地。
- 枚举与 `match`：穷尽检查、枚举值/字符串转换。
- 集合：`map`、切片 `a[start..end]`、固定数组、`for x in`、嵌套数组/映射（C-only 已支持 `[]map`、`map[]`、固定数组嵌套 map 与 `map[K]map[K]V`）。
- 错误模型：`?T`、`!T`、`or {}`、`?`/`!` 传播、`or { panic(...) }`。
- `defer`、常量、`pub`/`mut` 语义、字符串插值。
- 诊断：错误带文件/行/列/span；统一消息目录。

验收：

- 多文件示例项目可编译运行；模块间循环导入明确报错。
- 新增至少 200 个语言用例；总回归 ≥ 370。
- 解释器、C/TCC 默认后端、asm 后端对 P1 语法 100% 一致；差异只能来自已登记的非目标。

### P2：类型系统与 hosted 后端（v0.3，第 4–7 月）

**目标**：让“真实项目”能被静态检查，并生成可部署、可优化的二进制。C/TCC 默认后端已先行落地，P2 负责把它从“能编译”推到“可信 + 优化”。

工作包：

- 接口、sum type、泛型（先单态化）、`comptime` 基础、attributes、`unsafe`。
- 类型检查器：赋值兼容、泛型约束、接口实现、sum type 分支收窄。
- 共享 IR：AST -> HIR -> IR；删除 `vgen` 的重复解析器。
- C 后端补齐：>3 参数、结构体按值、数组/映射、字符串、闭包。
- **IR 优化层**：第一版已完成表达式三地址 IR、常量折叠、常量传播、死分支和不可达删除；CFG/SSA、内联、循环不变量外提仍待做。C 编译器继续做寄存器分配。
- **release 链路**：`vcc --release` 固定 clang/gcc `-O2`；Windows 提供 w64devkit/LLVM 的可复现安装。
- **性能基准进 CI**：编译耗时、产物体积、fib/字符串/数组基准，防止“默认 TCC”掩盖性能退化。
- AOT 运行时：启动/退出、异常/错误路径、栈展开、调试信息。
- 编译缓存与增量构建的最小版本（按文件哈希）。

验收：

- 同一份 P1/P2 语料在解释器、C/TCC、asm、`vgen` 四端输出一致。
- 能编译一个 1,000 行以上、含 10 个模块和泛型容器的 CLI 程序。
- `vcc --release` 产物在 Linux/Windows 均通过性能基准，且不依赖解释器/源文件。
- 编译错误全部带 span，退出码/诊断格式稳定。

### P3：运行时、内存与并发（v0.4，第 7–11 月）

**目标**：从“能跑”到“能长期跑”。

工作包：

- GC：精确 mark-sweep v1（stop-the-world）；栈根、全局根、线程根；压力测试与泄漏检测。
- 或 ownership/autofree 专项：先做 RFC，不與 GC 并行硬推。
- 并发：`spawn`、`chan`、`select`、`sync.Mutex/WaitGroup`、原子操作；线程安全分配器。
- OS 层：文件/目录、进程、环境变量、时间、信号、socket、DNS。
- C FFI：`#include`、`fn C`、链接静态/动态库、回调、C 结构体布局。
- hosted 运行时：libc 初始化、动态链接、跨平台启动、单二进制打包。
- 安全基线：数组/字符串边界检查、空值规则、整数溢出策略。

验收：

- 24 小时 soak：常驻内存增长 < 5%，无崩溃、无句柄泄漏。
- 100 并发连接 echo 服务稳定；竞态检测/压力测试通过。
- 能通过 C FFI 调用 SQLite 的打开/查询/关闭。

### P4：数据、网络与标准库（v0.5，第 11–14 月）

**目标**：具备全栈应用的 I/O 与数据能力。

工作包：

- `json2`：结构体 <-> JSON，编译期字段映射，错误定位；不依赖运行期反射。
- `net`：TCP（已落地）+ UDP（已落地）；连接池、超时、取消；`net.http` 客户端/服务端。
- TLS：mbedTLS 或 OpenSSL 绑定；证书加载、SNI、ALPN 基础。
- 基础库：`os`、`time`、`strings`、`arrays`、`maps`、`flag`、`log`、`crypto`（哈希/HMAC/随机；
  已落地 `crypto.sha256.hexhash`、`crypto.hmac.hex/verify`、`crypto.rand.hex`，轮函数在
  `crt/funcs.c`，随机源走系统 API 且不新增链接依赖）。
- i18n：翻译表、复数、模板插值、locale 协商；已落地 `vlib/i18n`——一份 CSV 让
  各语种并排（`key,en,zh,...`），`tr/tr_args/trn` 走 locale→基名→en→首个非空→key
  的回退链，`missing/coverage/table` 负责查漏翻与人工对照，`negotiate` 读
  `Accept-Language`；模板内插值仍由调用方在 `tr_args` 之后自己做。
- 压缩：gzip/zstd（可先只做 gzip）。
- 诊断与可观测：结构化日志、请求 ID、panic 捕获/堆栈。

验收：

- HTTP 客户端可访问 HTTPS 站点；HTTP 服务端可处理 JSON API、静态文件、gzip。
- JSON 往返 1,000 条记录无字段错位；TLS 握手失败有明确诊断。
- 标准库公开 API 全部有文档注释和示例。

### P5：Web 栈与全栈 MVP（v0.6，第 14–19 月）

**目标**：交付第一个“可以上线”的全栈应用。

工作包：

- veb 类框架：路由（GET/POST/…）、路径参数、查询参数、中间件、Context、分组、404/405。
- 模板：编译期解析、`@if/@for/@raw`、HTML 转义、布局/局部模板、静态资源。
- 静态与运维：静态文件、ETag/压缩、健康检查、graceful shutdown、超时、限流。
- ORM/DB：SQLite 驱动、结构体映射、CRUD、事务、迁移、连接池、SQL 注入防护。
- 认证/会话：Cookie session、密码哈希（Argon2/bcrypt 绑定）、CSRF、CORS、安全头。
- 后台任务：`spawn` + `chan` 工作池；任务重试、优雅停止。
- 配置：环境变量/配置文件、密钥管理、开发/生产分环境。
- 参考应用 `vlang-board`：用户、登录、文章、评论、分页、搜索、i18n、管理页。
- 部署：Linux 单二进制、Windows 单 exe、Dockerfile、启动脚本。

验收（全栈 MVP DoD）：

- `v new` 创建项目，`v run` 一条命令启动。
- 页面/JSON API/静态资源/健康检查全部可用。
- SQLite CRUD、事务、迁移、种子数据可重复执行。
- 登录、会话、CSRF、权限校验通过安全清单。
- 中英双语可切换；模板无 XSS。
- E2E 测试覆盖注册/登录/发文/评论/删除；CI 全绿。
- 24 小时 soak + 压测报告；单二进制可在干净 Linux/Windows 运行。

### P6：工具链与生态（v0.7，第 19–25 月）

**目标**：让第三方能不用读源码就开发。

工作包：

- `v` CLI：`new/run/build/test/fmt/vet/doc/ast/search`。
- `v.mod` 与依赖：本地模块、远程 git 依赖、锁文件、semver、离线缓存。
- `vfmt`：唯一格式（One Policy），可自动修复大部分差异。
- `v vet`：未使用变量/导入、pub 文档、危险模式。
- `v doc`：从注释生成 HTML/JSON；`v ast` 输出稳定 JSON。
- LSP：补全、跳转、诊断、格式化；先做最小可用。
- 调试：DWARF 行号、gdb/lldb 集成、panic 堆栈还原。
- 发布：交叉编译、可复现构建、校验和、版本元数据。
- 包注册：本地索引 + 静态文件托管；先不建中心化服务。

验收：

- 新用户按 README 在 10 分钟内跑起示例应用。
- `v fmt` 对全仓库幂等；`v vet` 零告警。
- 第三方模块可安装、锁定、离线重建。

### P7：V 0.5.2 兼容收敛与硬化（v0.9–v1.0，第 25–36 月）

**目标**：把“可用”变成“可信”，并明确兼容边界。

工作包：

- 扩充 conformance：语言/标准库/工具链三层；与官方 V 0.5.2 差分。
- GC/ownership 生产化：并发标记、压缩/碎片治理、低延迟模式。
- 性能：编译速度、运行时、HTTP 吞吐、内存占用基准；回归门槛。
- 安全：模糊测试、依赖审计、TLS 配置、认证/授权渗透测试。
- 平台：Linux x86-64/ARM64、Windows x86-64；macOS 视资源决定。
- 文档：语言规范、标准库手册、迁移指南、贡献指南。
- 生态：示例库、模板、CI 模板、包索引。

验收：

- T1 精选语料 100% 通过；T2 全栈 DoD 在 Linux/Windows 通过；T3 工具链覆盖日常闭环。
- 10k 行项目可编译、可测试、可部署；性能基准连续 3 个版本不回退。
- 兼容差异清单公开，`known-diff` 有 issue 编号和替代写法。

## 5.1 完整语言能力对照

“完整语言”按 V 0.5.2 的常用面拆成 10 个维度。每项只在有实现、测试和文档后才打勾；
未打勾项必须归入某个版本，不能长期停留在“以后再说”。

| 维度 | 完整语言所需 | 当前状态 | 首个版本 |
|---|---|---|---|
| 词法/语法 | 注释、原始字符串、字符串插值、`$if`、attributes、`asm`、`unsafe`、span | 基础 token/AST；C-only 已有 `$name`/`$obj.field`/`${expr}`/转义/原始字符串与 `file:line:col`；无 `$if`、attributes | v0.2–v0.3 |
| 声明/模块 | `module`、`import`、`pub`、`v.mod`、`const`、`type`、`enum` | 模块与 `const`/`type`/`enum` C-only 首版；前向别名、enum 基类型未实现 | v0.2 |
| 类型系统 | 推导、函数类型、泛型、接口、sum type、`?T`/`!T`、可见性 | 基础标注 + C-only 符号表 | v0.2–v0.3 |
| 表达式 | `match`、`if` 表达式、`is/as`、闭包、`or`、`?`/`!`、插值 | 算术/比较/逻辑/下标/调用；`<<`/`>>` 与字符串插值已补；`match` 表达式仅 C-only | v0.2–v0.3 |
| 语句/控制流 | `defer`、`assert`、标签跳转、完整 `for` 形态 | 三种 `for`、`break/continue/return`；C-only `defer`（函数体顶层）/`assert` | v0.2 |
| 容器/迭代 | 动态/固定数组、map、切片、排序、嵌套容器、range | 已有动态/固定数组、map、切片、`for-in`、`sort`/`sorted`、嵌套 map/数组组合 | v0.2 |
| 函数/方法 | 多返回值、默认参数、可变参数、`&S` 接收者、重载、方法值 | 固定参数、值/`mut`/`&S` 接收者、自动 `str/new/del`、方法值（非 `mut`）、可见性 | v0.2–v0.3 |
| 运行时/内存 | GC 或 ownership、arena、panic/栈展开、线程、原子、C FFI | bump/不回收；无 GC、线程、FFI | v0.3–v0.4 |
| 标准库/生态 | `os/time/strings/arrays/maps/json2/net/http/tls/crypto/log/flag`、SQLite | 仅少量内建 IO；无模块化标准库 | v0.4–v0.5 |
| 工具链/质量 | `v` CLI、`fmt/vet/doc/test`、LSP、调试、包管理、conformance、soak | `vcc` 驱动、四套回归、消息目录 | v0.6–v1.0 |

## 5.2 v0.2.1 基线已验收（历史）

以下项已经落地并有回归/文档证据；新增能力继续往本清单追加，不覆盖历史。

- [x] C/TCC 默认后端：`vcc` 驱动、TCC 默认、`--release` 优先 GCC、`--asm` 回退
- [x] 基础语言：函数、变量、`if/else`、三种 `for`、`break/continue/return`
- [x] 标量类型与零值：`int/i8/i16/i32/i64/u8/u16/u32/u64/f32/f64/bool/byte/rune`
- [x] 字符串：字面量、`+`、比较、`.len`、下标、切片、`for-in`
- [x] 字符串插值：`$name`、`${expr}`、`\$` 转义；子表达式共享完整解析器
- [x] 字符串方法：`contains`、`starts_with`、`ends_with`、`to_upper`、`to_lower`、
  `trim_space`、`replace`、`repeat`、`split`、`substr`、`index`
- [x] 动态数组：字面量、下标读写、`.len`、`.push()`、切片、`for-in`
- [x] 类型化/固定数组：`[]T{}`、`[]T{...}`、`[N]T{}`、`[N]T{...}`、嵌套固定数组
- [x] 数组追加与移位：`<<` 单元素追加、整数 `<<`/`>>`
- [x] 数组排序：`.sort()` 原地、`.sorted()` 副本
- [x] `map`：字面量、读写、`.len`、`in`、`for-in`、确定性键序
- [x] `map` 视图：`.delete()`、`.keys()`、`.values()`
- [x] 嵌套容器：`[]map[K]V`、`map[K][]V`、`[N]map[K]V`、`map[K]map[K]V`、`map[K]V{...}` 字面量
- [x] 结构体：字段、嵌套、结构体数组字段、字面量、字段读写
- [x] 结构体方法：值接收者、`mut` 接收者、`&S` 指针接收者、可见性、链式调用、方法值
- [x] 自动结构体方法：`.str()`、`.new()`、`.del()`，显式同名优先
- [x] C-only 语义层：作用域、重复声明、调用参数、条件 bool、索引/赋值类型
- [x] 诊断目录：`messages.inc` + `crt/messages.h`，无内联错误文案
- [x] 诊断位置：语法/语义/模块错误统一 `file:line:col`；未使用局部变量/导入告警
- [x] Linux CI：GitHub Actions `tcc`/`gcc` 矩阵与 Gitee Go `build@gcc`
- [x] 基准脚本：编译耗时、fib/字符串/数组/map、C/可执行体积与 `baseline.json`
- [x] IR 第一版：表达式三地址、常量折叠/传播、死分支、不可达删除
- [x] 回归：解释器 20、功能 11、C 23、IR 7、C-only 146、模块 43
- [x] 平台验证：Windows TCC 0.9.27 / GCC 15.2；Linux TCC 0.9.28rc / gcc 11.4
- [x] 文档：README、CHANGELOG、DESIGN、status、tcc-backend、platforms、i18n

证据：`d7b0166` map 键序、`06c48d1` map 删除/视图、`338d5f9` 数组批次、
`05be280` Linux 复验、`df58614` 字符串插值/方法、`6f40a50` 顶层声明、`df5327f` `match`、
`16d1a50` 原始字符串与 `$obj.field`、`4a86946` `defer`/`assert`、
`bec48d6` 嵌套容器/类型化 map 字面量；
Linux TCC/gcc 与 Windows TCC 的 C-only 均为 146/146，模块均为 43/43；Windows GCC
的 C 回归与 IR 已通过，C-only 与模块因宿主内存本轮未完成。

### v0.2.2 增量已验收（2026-11-29，`50d33e3`）

- [x] 结构体字段修饰与嵌入：默认私有不可变、`mut:`、`pub:`、`pub mut:`、内联修饰；字段/方法提升；`&T` 嵌入、嵌入环、非 struct 嵌入诊断
- [x] 版本命令：`version.py` 单一来源，`vlang -v` / `--version` / `vcc -v` 输出 `vlang 0.2.2`，多余参数拒绝
- [x] 模块查找：`vlib/<module>` → 当前目录 → 项目根；入口目录与 `modules/` 兼容回退；空目录继续低优先级
- [x] 回归：C-only 166/166（TCC/GCC）、模块 49/49（TCC/GCC）、TCC 23/23、IR 7/7、Windows 20/20、功能 11/11，总计 427
- [x] 文档与技能同步：README/EN、CHANGELOG、status、tcc-backend、DESIGN、v-basic、platforms、i18n、`v-fullstack-dev` 2.0.54
- [x] Linux 全矩阵在 `50d33e3` 上重跑（Linux TCC 0.9.27 / GCC 13.3：C-only 166/166、模块 49/49、IR 7/7、TCC 23/23、功能 11/11，`2fc977d`）
- [x] 创建 `v0.2.2` annotated tag 与 release notes
- [x] `tests/conformance/` 最小官方对照入口（12 例；golden-only 12/12，官方 V 0.5.2 实时差分 12/12）
- [x] `make test` 接入 conformance：182 + 23 + 7 + 166 + 49 + 12 = 439 项

## 5.3 版本检查清单

勾选规则：**没有测试、文档和明确 commit 证据的项不得打勾**。每完成一个工作包，勾选对应
条目并补一行证据（commit / 用例数 / 平台）；未完成项留在原版本或显式移到下一版本。

### v0.2.0 — 语言核心与模块（P1）

- [x] `module` / `import` / `pub` / `v.mod` / 模块查找根 / 循环导入诊断（C-only，`4900e06`，模块 39/39）
- [x] 多文件项目：至少 2 文件、1 个 `pub` 函数可编译运行（`examples/multi_file/`）
- [x] `const`、`type` 别名、`enum`（C-only，`6f40a50`，C-only 78/78、模块 38/38）
- [x] `match`：表达式/语句、穷尽检查、枚举分支（C-only，`df5327f`，C-only 78/78、模块 38/38）
- [x] 字符串插值 `${}` / `$var` / `\$`（C-only，`df58614`）
- [x] 原始字符串、`$obj.field` 插值简写（C/TCC，`16d1a50`，`tests/c_only/strings/strings.v`）
- [x] `defer`、`assert`（C-only，`4a86946`，顶层 defer LIFO/返回值先求值、assert 退出码 2，C-only 78/78）
- [x] `?T` / `!T` 首批（C-only，`4b49de1`）：可选返回类型、`error('msg')`、`expr?` / `expr!` 传播、单表达式 `or {}` 回退；6 个诊断夹具，C-only 86/86
- [x] 完整可选类型：可选参数/字段、`err` 绑定、多语句 `or` 块、可选局部变量与容器元素（C-only，`tests/c_only/control_flow/optionals_full.v`，C-only 139/139）
- [x] 完整类型检查：赋值兼容、返回路径（C-only，`diag_missing_return.v`）；未使用变量/导入告警与 span 行列登记 known-diff
- [x] 方法补全：`&S` 指针接收者、方法可见性（C-only，`tests/c_only/methods/pointer_receiver.v`、`tests/modules/module_private_method`）；方法值/方法表达式登记 known-diff
- [x] 嵌套容器：`[]map[K]V`、`map[K][]V`、固定数组嵌套 map、`map[K]map[K]V` 与类型化 map 字面量（C-only）：新增 `tests/c_only/containers/nested.v`、2 个键/值诊断夹具，C-only 90/90
- [x] 新增 ≥ 200 个语言用例，总回归 ≥ 370（202 个 `.v` 用例；173 + 23 + 7 + 139 + 39 = 381）
- [x] 解释器/AOT/`vgen` 继续冻结，P1 语法登记 `known-diff`（方法值/方法表达式、未使用变量/导入告警、span 行列）
- [x] 更新 `docs/v-basic.md`、`docs/types.md`、`docs/status.md`（`const`/`type`/`enum` 与模块声明）

### v0.2.1 — 质量收口（CI / 诊断 / 告警 / 方法值 / 基准）

- [x] Linux CI：`scripts/ci_linux.sh`、GitHub Actions TCC/GCC 矩阵、Gitee Go `build@gcc`
- [x] 诊断带文件/行/列：语法、语义、模块加载错误统一 `file:line:col:`
- [x] 未使用局部变量与导入告警；参数、接收者、`err` 不告警
- [x] 方法值 `f := p.method`：值复制、`&S` 共享、签名检查；`mut` 接收者报错
- [x] C-only 157/157、模块 45/45（Linux TCC/GCC 与 Windows TCC/GCC 全绿）
- [x] 基准脚本与 `baseline.json`：编译耗时、fib/字符串/数组/map、C/可执行体积
- [x] README、CHANGELOG、status、tcc-backend 与 roadmap 同步到 v0.2.1

### v0.2.2 — Windows 自举 / 接口 / 字段修饰 / 版本 / 模块查找（2026-11-29）

- [x] Windows 本机自举 `build_win.ps1`（w64devkit `as`/`ld` + `pewrap.py`），`make win-ps`
- [x] 接口：声明、实现检查、接口方法调用、跨模块 `pub interface`；C-only 152/152、模块 45/45
- [x] struct 审查：重复结构体/字段、字面量重复字段诊断；结构体比较显式拒绝；`&S` 方法值不可变接收者诊断；C-only 157/157
- [x] 结构体字段修饰与嵌入：默认私有不可变、`mut:`/`pub:`/`pub mut:`/内联；字段与方法提升；`&T` 嵌入、嵌入环、非 struct 嵌入诊断；C-only 166/166、模块 49/49
- [x] 版本命令：`version.py` 单一来源，`vlang -v` / `--version` / `vcc -v` 输出 `vlang 0.2.2`，多余参数拒绝（4/4）
- [x] 模块查找：vlib → 当前目录 → 项目根，入口目录与 `modules/` 兼容回退；`run_module_lookup_tests.py` 5/5
- [x] 回归总计 427；TCC 23/23、IR 7/7、Windows 20/20、功能 11/11
- [x] Linux TCC/GCC 全矩阵在 `50d33e3` 上重跑（C-only 166/166、模块 49/49、IR 7/7、TCC 23/23、功能 11/11，`2fc977d`）
- [x] 创建 `v0.2.2` annotated tag 与 release notes

### v0.3.0 — 语言核心（批次 D，已发布 2026-12-07）

- [x] 接口：声明、实现检查、接口方法调用（首版，值接收者）
- [x] 最小 C FFI：`#include`、`fn C.xxx`、整数/浮点/字符串/`voidptr` 映射、`-lm` 链接参数（v0.3 前置批次 B）
- [x] 最小标准库：`vlib/math`、`vlib/os`、`vlib/strings`、`vlib/arrays` 与端到端 `import` 用例（v0.3 前置批次 B）
- [x] `tests/conformance/`：官方 V 0.5.2 样例差分 stdout/退出码（前置批次 A 建入口，批次 D 扩到 19 例）
- [x] sum type：声明、构造、`match` 收窄与穷尽检查、`is`/`as`（跨模块 `pub type` + 限定模式）
- [x] 泛型函数：`fn f[T](x T) T` 声明、推断与显式实参、单态化、`?T`/`[]T`/`[N]T`/`map[K]V`、泛型调泛型、跨模块 `pub fn`
- [x] 泛型结构体与方法：`struct Pair[T]`、`Name[int]` 标注/字面量、字段替换、泛型方法、跨模块 `pub struct`
- [x] 泛型约束：以官方现行语法 `$if T is Type` 实现（`[T: X]` 已被官方 0.5.2 移除），单态化时裁剪分支、未选中分支不参与类型检查；支持内建/容器/struct/enum/interface、泛型结构体方法、跨模块限定
- [x] 闭包与函数值：函数类型注解/字段/数组元素/类型别名、函数值调用、匿名函数、显式捕获与按值快照、跨模块 `pub fn` 作值

顺延到后续版本（v0.3.0 检查清单里未完成，按“没有证据不得打勾”保留未勾选）：

- [ ] `comptime` 基础、attributes（`unsafe` 已在 v0.3.1 完成）
- [x] 多返回值（v0.3.1 完成）
- [x] 默认参数、可变参数（v0.3.1 完成）
- [x] 自举差分：词法器 / AST / C 代码生成三件与 Python 侧逐字节对齐（v0.3.1 完成）
- [ ] 共享 AST → HIR → IR；`vgen` 删除重复解析器
- [ ] C 后端补齐 >3 参数、结构体按值、数组/map 嵌套
- [ ] IR 第二版：CFG/SSA、内联、循环不变量外提
- [x] 编译缓存/增量构建最小版（文件哈希；v0.4.0 完成，见该段）
- [ ] release 链路固定 clang/gcc `-O2`，Windows 可复现安装
- [ ] 编译耗时/产物体积/fib/字符串/数组基准进 CI
- [ ] 1,000 行、10 模块、泛型容器 CLI 可编译
- [ ] 编译错误全部带 span；诊断 JSON 可选输出

### v0.3.0 已验收（2026-12-07）

- [x] 语言核心四件套与 `$if` 约束：sum type（`d779800`）、泛型函数（`12359b8`+`0f8ef42`）、泛型结构体（`e15d1a4`+`a29be88`）、函数值与闭包（`4ad4259`）、`$if T is` 编译期分派（`81c5f84`）
- [x] 回归：解释器 20、AOT 25、token 35、AST 31、功能 11、负例 9、vgen 24、平台 6、消息 12、版本 4、模块查找 5、conformance golden 19；C 23、IR 7；C-only 241、模块 71；`tests/` 322 个 `.v`，总回归 543
- [x] 平台验证：Windows TCC 0.9.27 / w64devkit GCC 15.2、Linux TCC 0.9.28rc / gcc 13.3 的 C-only 与模块均全绿；Linux TCC/gcc 的 TCC 23/23、IR 7/7、AOT 25/25、`make test` 全绿（2026-12-07 本轮复跑）
- [x] 版本：`version.py` 升到 `0.3.0`，`vlang -v` / `--version` / `vcc -v` 一致（4/4）
- [x] 文档与技能同步：README/EN、CHANGELOG、status、roadmap、platforms、tcc-backend、conformance README、`v-fullstack-dev` 2.0.63
- [x] 创建 `v0.3.0` annotated tag（本地，未 push）

### v0.3.1 增量（已发布 2026-12-10）

- [x] 运行时按可达性裁剪：`rt_trim.py` 以生成 C 的标识符为根对 `funcs.c` 的函数定义做名字闭包，未被触达的辅助函数不再写出；声明/typedef/宏/静态表照旧保留并计入根。`hello.v` 45,056 → 19,968 字节、闭包用例 49,152 → 26,624 字节，输出不变；`run_c_only_tests.py` 增 `check_runtime_trim` 自检
- [x] 多返回值：`fn f() (int, string)`、`return a, b`、`a, b := f()`、`a, b = f()`、`_` 丢弃位；C 后端用出参（`Value *r0, ...`）传递，方法/泛型函数/`main`/函数值明确拒绝（各有诊断键）
- [x] 标准库补齐（E2）：`os` 的 `exists`/`is_dir`/`is_file`/`mkdir`/`mkdir_all`/`rmdir`/`rm`/`rename`/`ls`/`getwd` 与 `join_path`/`dir`/`base`/`ext`，`strings.Builder`，`arrays.sorted_strings`/`sorted_ints`；C 侧新增 `v_ffi_*` shim（`_mkdir`/`_findfirst` 与 `dirent`），`ls` 用换行拼接串绕过 FFI 无 `[]string` 映射
- [x] 默认参数与可变参数（E1 剩余项）：默认值尾随且可为常量表达式，`xs ...int` 打包成 `[]T`，调用侧支持 `f('a', arr...)`；不用 C varargs（TinyCC 0.9.27 在 Windows x64 的 16 字节结构体 varargs ABI 不可靠）
- [x] 分配器抽象与最小 `unsafe`（E3）：`VAllocator` vtable（libc/arena 两套后端）、分配计数、`voidptr` 独立标签、`unsafe { }` 语句与表达式、`vlib/runtime` 的 `alloc/load_i64/store_i64/str_ptr` 等
- [x] F1/F2/F3 自举差分：`selfhost/lex.v`（393 个 `.v` token 流一致）、`selfhost/parse.v`（368 个一致 + 25 双侧拒绝）、`selfhost/codegen.v`（180 个 C 源码逐字节一致、0 unsupported，且能生成自己的 C）
- [x] 示例目录重整：`examples/multi_file/` 自己就是 `v.mod` 项目根，`greet/`、`shapes/`、`main.v` 同级，不再有 `modules/` 子层
- [x] 版本：`version.py` 升到 `0.3.1`，`vlang -v` / `--version` / `vcc -v` 一致（4/4）
- [x] 文档与技能同步：README/EN、CHANGELOG、status、roadmap、tcc-backend、v-basic、examples/README、selfhost/README、`v-fullstack-dev`
- [x] 创建 `v0.3.1` annotated tag（本地，未 push）

### v0.4.0 增量（已发布 2026-12-10）

- [x] F4 自编译跑通语料：`tests/run_selfhost_tests.py` 用 Python 侧引导 stage1，
  stage1 编出 stage2 并落成 `bin/vlang`，再用它把 180 个成功用例重新编一遍，
  C 与 `vtcc.py --no-opt` 逐字节一致（0 failed / 0 unsupported / 208 诊断跳过）；
  `hello`、`fib` 两个可执行文件运行输出也与 Python 路径相同
- [x] F5 自举不动点：`stage1.c == stage2.c == stage3.c` 逐字节相同（Windows TCC
  0.9.27，2026-12-10），即编译器已是自身的不动点；`make test-selfhost` 一次跑完
  引导、两代不动点与语料重跑
- [x] 产物体积进 CI 门禁：`tests/run_size_gate.py` + `tests/size_baseline.json`，
  `hello` 22,016 / `fib` 25,600 字节（Windows TCC），超基线 2% 或超硬上限
  （48 KB / 64 KB）即失败；基线随提交走，等于和上一提交对比；`scripts/ci_linux.sh`
  已把体积门禁、三条差分与自举一起接进 CI
- [ ] 运行时拆多翻译单元 + 静态库缓存，把单二进制压到 per-function 粒度（依赖编译缓存）
  —— **2026-12-10 实测否决，按原样不做**：三种原型分别得到 `hello` 22,016（现方案，
  文本裁剪 41/129 helper）、23,552（裁剪后独立 TU + 对象缓存）、87,040（全量按函数拆
  129+ 对象 + `tcc -ar` 归档）字节；TCC 没有函数级 DCE，PE 按对象对齐，拆得越细越大；
  运行时全 `static`，`g_struct_str`/`g_enum_str` 还与生成代码同名，跨 TU 需要 header
  手术。数据与结论见 `docs/tcc-backend.md` 的“运行时拆分与静态库缓存：实测结论”，
  体积继续由 `rt_trim` + `make test-size` 兜住
- [x] 编译缓存/增量构建最小版：`vlib/compiler/vcache.py` 做内容寻址缓存，键覆盖
  编译器自身源码、`messages.inc`（或当前 `V001_MESSAGES` 指的目录）、`crt/` 运行时、
  入口文件字节与路径写法、cwd、构建标志、C 编译器身份；条目另记本次真正读过的文件
  与所在目录清单，命中前逐个校验，所以“改模块 / 往模块目录加文件 / 删模块”都会失效。
  `vcc` 缓存最终可执行文件（`--no-cache`、`VLANG_CACHE_DIR`、`VLANG_NO_CACHE=1`），
  `vtcc` 缓存生成的 C 与 `funcs.c`/`messages.h`，告警文本随条目一起重放；
  `make test-cache` 21 项（命中/失效矩阵、告警重放、条目损坏、目录覆盖、`--clear`）。
  实测（Windows TCC 0.9.27）：`hello` 162 → 67 ms、`selfhost/codegen.v` 879 → 97 ms；
  40 个语料文件平均 102 → 93 ms（小文件被 Python 启动时间主导，收益集中在大文件）
- [x] 回归：cgen 180/0/0/208、lexer 393/0、AST 368/0 + 25 双侧拒绝、conformance 19/19、
  IR 7/7、c_only 272/272、modules 83/83、module-lookup 5/5、version 4/4、缓存 21/21、
  体积门禁 2/2、自举 95.1 s 内三段不动点 + F4 语料
- [x] 版本：`version.py` 升到 `0.4.0`，`vlang -v` / `--version` / `vcc -v` 一致（4/4）
- [x] 文档与技能同步：README/EN、CHANGELOG、status、roadmap、tcc-backend、build-cache、
  selfhost/README、`v-fullstack-dev` 2.0.82
- [x] 创建 `v0.4.0` annotated tag（本地，未 push）

### 未发布增量：自举件一步编译（2026-12-10）

- [x] `bin/vlang` 从“只出 C”升级为可用编译器：`vlang hello.v` 直接出可执行文件，
  `-o` / `-c` / `-k` / `--cc tcc|gcc|clang|<path>` / `-v` / `-h`；仓库根由 exe 位置
  反推，任意目录可调用；退出码 2（参数）/3（解析）/5（找不到运行时）/6（C 编译器失败）
- [x] `selfhost/vdriver`（命令行、产物命名、仓库定位、编译器发现与命令拼装，
  文案集中在 `messages.v`）与 `selfhost/vtrim`（`rt_trim.py` 的可达性裁剪重写，
  与 Python 逐字节相同）——所以自举产物与 `vcc.py` 路径字节数一致（`hello` 22,016）
- [x] 运行时补 `v_exe_path()` 与 `vlib/os` 的 `executable()`/`system(cmd)`
- [x] 编译产物 `argv` 语义修回与 V 一致：`os.args()` 从 `[exe, 源文件, 参数...]`
  改成 `[exe, 参数...]`（`lex.v`/`parse.v`/`codegen.v`/`tests/modules/vlib_os` 已同步）
- [x] `make test-compile`（`tests/run_selfhost_compile_tests.py`）19 项：默认命名、
  `-o` 带空格、`-c`/`-k`、中间文件清理、C 与裁剪 `funcs.c` 逐字节对拍、产物字节数、
  模块工程、错误退出码、`-v`；`scripts/ci_linux.sh` 已接线
- [x] vtrim 性能：运行时没有字符串长度缓存，逐字符扫 MB 级文本是平方级
  （437 KB 15 s、2.9 MB 跑不完）；改用 C 层 `split('\n')` 切行后 2.9 MB 约 12 s，
  自举三段恢复可跑
- [x] 回归：cgen 180/0/0/211、lexer 396/0、AST 371/0 + 25 双侧拒绝、conformance 19/19、
  IR 7/7、c_only 272/272、modules 83/83、module-lookup 5/5、version 4/4、缓存 21/21、
  体积门禁 2/2（`fib` 实测 25,088，仍在基线容差内）、自举三段不动点 + F4 语料 181 + 2

### 自举前置批次 E（已完成 2026-12-10）

- [x] E1 多返回值（见 v0.3.1 增量第二条）
- [x] 默认参数、可变参数：`b int = 3`（默认值必须尾随、可为常量表达式）、`xs ...int`（body 内即 `[]int`）、调用侧 `f('a', 1, 2)` 与展开 `f('a', arr...)`；缺省位在调用点求值，多余实参由 `v_arr_pack` 打包成 `[]T`；方法同样支持，泛型函数/`fn C.*`/接口/函数字面量与「函数当值」明确拒绝；AOT 报 `msg_aot_params`
  - 不用 C varargs：`Value` 是 16 字节结构体，TinyCC 0.9.27 在 Windows x64 下结构体 varargs ABI 不可靠，改传 `(Value[N]){...}` 数组
  - `println` 等内建保持固定 arity；默认值禁止引用其它参数（`msg_default_param`），避免调用点作用域里找不到名字
- [x] E2 文件系统 API（`mkdir`/`exists`/`rename`/列目录）、字符串构建器、排序
  - 返回 `bool` 而不是 `!`：文件操作失败在编译器场景里按“没有就跳过”处理，省掉错误传播语法
  - `os.ls` 返回已排序的名字（跨文件系统构建顺序确定）；`join_path` 把分隔符归一到 `/`
  - 调用点不支持 `mut` 实参，所以 `arrays` 只提供拷贝排序 `sorted_strings`/`sorted_ints`，就地排序仍走内建 `sort()`
- [x] E3 分配器抽象与最小 `unsafe`：`crt/funcs.c` 引入 `VAllocator` vtable（`alloc/zalloc/realloc/free`），默认后端是宿主 libc，现有二十余处裸 `malloc/calloc/realloc/free` 统一改走 `v_alloc/v_zalloc/v_realloc/v_free`；可切到 arena（bump 分配、8 字节块头记录大小以便 `realloc` 拷贝、`free` 为 no-op），并暴露分配次数/字节数与 arena 用量计数；`voidptr` 拿到独立运行期标签 22（原来与函数值 `T_FN=20` 撞车，指针会被打印成 `<fn>`），`v_to_str`/`v_print_value` 补十六进制分支；语言层加 `unsafe { ... }`（语句与表达式两用）与块内指针↔整数转换，块外报 `msg_unsafe_ptr`；新增 `vlib/runtime`（`alloc/free/stats/use_arena/drop_arena/arena_bytes/load_i64/store_i64/load_u8/store_u8/copy/str_ptr`）；C-only 272、模块 83
  - 不做 `&lvalue` 取址与 `*p` 解引用：标签化 `Value` 的静态类型无法在 C 侧落地，裸内存访问改由 `vlib/runtime` 的 `load_*/store_*` 提供，指针只来自 `runtime.alloc` 与 `runtime.str_ptr`
  - arena 只服务于“一次编译一趟、结束整体释放”的场景，`drop_arena` 之后先前拿到的指针即失效；`stats()` 统计的是请求字节累计，不区分 live/freed
- [x] F1 词法器差分：`selfhost/lex.v` 用本子集重写 `front.py` 的词法器，`tests/dump_tokens.py` 把 Python 侧 token 流打成规范行（`tok <n> kind line pos digits val`，`pos` 为字节偏移，`istr` 的段渲染成 `lit:`/`expr:`），`tests/run_lexer_diff_tests.py` 对 `examples/`、`tests/`、`vlib/`、`selfhost/` 下全部 393 个 `.v` 逐文件对拍；Windows TCC/GCC 与 Linux TCC/gcc 全绿（`make test-lexer`）
  - Python 侧按字节解码、不做 CRLF 归一，否则 `pos` 差一列；`istr` 段里的 `;` 与 `\` 两侧用同一套转义
  - 子集限制落到写法上：`s[i]` 是 1 字符字符串而非字节、结构体字段必须放在 `mut:` 段才能赋值、方法不能多返回值（`read_interp` 因此写成自由函数）、`push` 是内建名不能作方法名
- [x] F2 AST dump 差分：`selfhost/parse.v` 用本子集重写 `front.py` 的 Parser（含泛型声明/调用、interface、`$if`、闭包、`match`、`unsafe`），`tests/dump_ast.py` 把 Python 侧 AST 打成缩进树（`tag` 或 `tag <escaped text>`，2 空格一级），`tests/run_ast_diff_tests.py` 对同一批 393 个 `.v` 逐文件对拍：368 个逐行一致、25 个两侧同时拒绝（`tests/diagnostics` 那类故意报错的输入），Windows TCC/GCC 与 Linux 全绿（`make test-ast`）；词法器同时抽成 `selfhost/vlex` 供两个工具复用
  - 只对拍结构不对拍位置：Python 侧 span 用 `id(node)` 做键，V 侧无法复现同一序号，位置信息留待有稳定 span 模型之后再进差分（代码生成对齐归 F3）
  - V 侧没有异常：`take()` 失败把首个错误写进 `p.bad`，之后所有遍历循环写成 `for !p.bad && ...`，投机解析（泛型结构体字面量、`map[K]V{}`、`[]T{}`、`[N]T{}`、`a, b := f()`）用 `save := p.pos` + `p.restore(save)` 回滚
  - 方法不能多返回值，多值传递改走 `Parser` 的 scratch 字段（`sc_params / sc_types / sc_idx / sc_val / sc_variadic / sc_ok`），`parse_params`、`parse_type_params`、`try_multi_assign`、`generic_call` 共用这套约定
- [x] F3（完成）C 代码生成对齐：Parser 抽成 `selfhost/vparse` 供 Codegen 复用，`selfhost/codegen.v` 用本子集重写 `vtcc.py` 的 `CGen`，`tests/run_cgen_diff_tests.py` 用 `--no-opt` 逐字节对拍 C 源码（`make test-cgen`）；已覆盖标量/算术/条件/循环/函数调用/内建 print 族、struct/enum/sum type/const/容器/方法/方法值/FFI/默认与可变参数/可选类型与收窄/match/defer/assert/for-in，F3-4 又把 `modules.py` 的 `Loader`/`Resolver` 移植成 `selfhost/vmodules`（`modules.v` + `messages.v`），import 合并与名字解析全部对齐；F3-5 再把泛型单态化补上——新增 `selfhost/vtypes`（`types.v`：`mangle_type`/`mangle_instance`/`subst`/`Binds`/`Unifier`/`name_at`），`codegen.v` 预扫描登记实例（泛型函数按显式实参或按形参推导，泛型结构体递归实例化字段、克隆泛型方法，`$if T is` 按绑定裁剪 then/else）；F3-6 补齐剩余构造——多返回值（`mtuple` 展开成出参 + `a, b := f()` 拆分）、`unsafe` 语句与表达式、定长数组 `sort`、fn 类型字段与 tag、闭包 lambda（原型/定义/捕获表/`v_lam_N` 命名、局部名避开运行时符号）、方法值与方法表达式（`type_of` 的 `call` 分支 + `fn_methods` 登记）、内建 `new`/`str`/`string`/`read_file`/`write_file`/`append_file` 与别名归一、嵌入字段与模块字段路径（`field_path`/`method_path`）、interface（`ifaces` 表、`implements_iface` 实现判定、`fn_iface_*` switch 分派、`zeroiface` 零值、`$if T is <接口>` 按实现关系命中），实测 **180 passed / 0 failed / 0 unsupported**，且 `selfhost/codegen.v` 在 `--no-opt` 下生成的 C 与 Python 产物哈希相同（V 版生成器已能生成自己）
- 顺延项（F4 自编译跑语料、F5 不动点、产物体积门禁、运行时拆多翻译单元）的现状见
  `### v0.4.0 增量（已发布 2026-12-10）`：前三项已完成，第四项经实测否决

### P3 运行时、内存与并发（进行中）

- [x] 请求级 arena：`runtime.scope_begin(n)` / `scope_end()` 开一层作用域，作用域内的
  分配走 bump 块，`scope_end` 回退块链表并返回释放字节数；嵌套 LIFO，最外层结束时
  自动关掉 arena（显式 `use_arena` 开的不受影响）。用例 `tests/c_only/runtime/arena_scope.v`
- [ ] GC v1：精确 mark-sweep、stop-the-world、栈/全局/线程根（**未开工**；改代码生成要
  同步 `selfhost/codegen.v`，留待专门一批）
- [ ] 或 ownership/autofree RFC + 最小实现（与 GC 二选一，未开工）
- [x] `sync.Chan`：有界环形缓冲 + 互斥量 + 条件变量，`send/try_send/recv/try_recv/last/len/closed/close`；
  载荷是 64 位比特（整数/布尔/指针），字符串与容器不过通道；容量至少为 1（没有无缓冲会合）。
  用例 `tests/c_only/runtime/chan_ring.v`（4 生产者 × 250 值）
- [ ] `spawn`、`chan`、`select` 语法糖（要同时改 `front.py`、`vtcc.py`、`selfhost/vparse`、
  `selfhost/codegen.v`；当前用 `thread.spawn(fn () { ... })` + 闭包捕获 + `sync.Chan` 代替）
- [x] `sync.Mutex` / `WaitGroup` / 原子操作：`vlib/sync` 提供 `Mutex`（`CRITICAL_SECTION`/pthread）、`Cond`（事件对象/pthread）、`WaitGroup`、`Counter`。**原子操作是锁实现的**，不是无锁：TCC 在 Windows 上既没有 `__sync_*`/`__atomic_*` 内建，`InterlockedExchange*` 也导入不了（加载即 `0xC0000139`），详见 `docs/threads.md`
- [x] 线程安全分配器：`runtime.use_threadsafe_alloc()` 把 `v_alloc` 一族切到一把锁后面（arena 分配器不变，它本来就是单线程快速路径）
- [x] OS 层（已完成：文件/目录、环境变量、时间、socket、DNS）：`vlib/time`（`now_ms`/`unix`/`mono_ms`/`elapsed_ms`/`sleep_ms`，Windows 用 QPC）、`vlib/net`（`TcpListener`/`TcpConn`，按行/按块读，`set_timeout`）
- [ ] OS 层（未做：进程创建/等待、信号）
- [x] C FFI 动态库：运行时 `LoadLibraryA`/`dlopen` 加载，`GetProcAddress`/`dlsym` 取符号，按需调用——不用的程序零导入
- [ ] C FFI（未做：`#include` 头文件解析、回调、C 结构体 ABI）
- [ ] hosted 运行时：libc 初始化、动态链接、跨平台启动、单二进制
- [x] 安全基线：数组/字符串下标、切片越界、除零都在运行期 abort（`array index out of bounds`、`slice bounds out of range`、`division by zero`，退出码 2）；map 缺键读零值；整数是 64 位、溢出按补码回绕。用例 `tests/safety/` 与 `tests/run_safety_tests.py`
- [x] 短时 soak：`tests/c_only/runtime/soak_short.v` 跑 20,000 轮“请求循环”（作用域内建
  切片与 map，结束时整块回收），收尾时存活字节必须回到 0
- [x] 请求级回收：作用域 arena 接到 HTTP 请求边界（0.6.0 收口，见上一条），
      无 GC 也能把每请求的 V 堆分配整块回收；跨请求对象（会话表、模板集合、配置快照）
      仍在系统堆上，由启动期分配、永不释放，不需要白名单
- [x] 100 并发连接 echo 服务稳定：`tests/c_only/net/tcp_echo100.v`（100 客户端 × 1 往返，`ok=100 handled=100`）
- [x] 通过 FFI 调用 SQLite 打开/查询/关闭：`vlib/sqlite`（`open_lib`/`exec`/`query_int`/`query_text`/`close`），用例 `tests/c_only/ffi/sqlite_basic.v`（库缺失时打印 `SKIP:`，由 `run_c_only_tests.py` 记跳过）

### v0.5.0 — 数据、网络与标准库（P4，已发布 2026-12-14）

- [x] `json` 值树 + 解析 + 编码（P4-1，2026-12-13）：`vlib/json` 的 `parse`/`encode`、
  `Value`（`get/has/keys/len/at/push/set`）与构造器；对象用“键数组 + 值数组”保住插入顺序，
  数字区分 int/float，`\uXXXX` 含代理对，深度上限 64，错误文案进 `vlib/json/messages.v`。
  用例 `tests/c_only/json/json_basic.v`（27 行输出）。顺带修掉两个编译器缺陷：单段插值
  `'${f}'` 不转字符串（`vtcc.py`/`selfhost/codegen.v` 同步）、多返回值调用实参被误报未使用
- [ ] `json2`：结构体双向映射、编译期字段、错误定位
- [x] `net`：TCP + UDP（2026-12-14）。TCP 在 P3-2 落地；UDP 本次补齐：
  `UdpSocket`（`udp_bind`/`local_port`/`send_to`/`recv_from`/`peer`/`set_timeout`/`close`），
  运行时 `v_net_udp_*` 用“套接字 + 末个数据报发送方”的小记录（指针当 i64 传），
  `recv_from` 先收进 64 KB 暂存再截断，避免 Windows 丢包与 POSIX 截断的语义分叉。
  用例 `tests/c_only/net/udp_roundtrip.v`（25 行输出）
- [ ] `net` 余项：连接池、取消（`context`）
- [x] `net.http` 服务端（2026-12-14，gzip 未做）：同模块 `server.v`，`serve(host,port)` 只持监听器，
  handler 作为 `run(handler)`/`serve_one(handler)` 的入参（实现 `pub interface Handler`，
  因为结构体字段既不能存 interface 值也不能存本模块函数类型）；
  `parse_request`/`read_body` 与 `path`/`query_param`/`form_param`/`cookie` 取值，
  `text`/`html`/`json`/`redirect`/`not_found`/`cookie` 回写，`static_response`
  按扩展名给类型并过滤 `..`，`response_text` 补 `Content-Length`/`Content-Type`；
  HTTP/1.1 默认 keep-alive。解析与拼装是纯函数，用例
  `tests/c_only/stdlib/http_server.v` 不需要回环；示例 `examples/features/http_server.v`
  起在 19420 端口，用 Python `http.client` 走局域网实测 200/404、类型、长度、Cookie、
  查询串与表单全部正确（本机 127.0.0.1 入站被系统层拦截，见 Known issues）
- [x] `net.http` 客户端（2026-12-14）：`import net.http`（模块目录 `vlib/net/http/`），
  `parse_url` + `Request`/`Response` + `get/post/send`；请求带 `Host`/`User-Agent`/
  `Accept`/`Connection: close`（有正文才发 `Content-Length`），响应按
  `Content-Length` / `chunked` / 关连接三种定界读正文；头保序（`[]Header`），
  `header()` 大小写不敏感，`set_cookies()` 取全部 `Set-Cookie`，`ok()`/`reached()`
  区分"2xx"与"有响应"；`https://` 明确报没有 TLS，错误文案进
  `vlib/net/http/messages.v`。用例 `tests/c_only/net/{http_url,http_client}.v`
- [ ] TLS：证书加载、SNI、ALPN 基础（C 库绑定）
- [x] 基础库：`os`、`time`、`strings`、`arrays`、`maps`、`flag`、`log`
  （前四个在 P1/P3 已落地；`maps`/`flag`/`log` 在 2026-12-14 补齐：map 的合并/克隆/
  `key=value` 往返、Go 风格的 flag 解析（含 `-h`/`--`/`=`/空格分隔）、带级别的日志与
  UTC 时间戳（Hinnant `civil_from_days`，`set_utc_offset` 调本地时区）。
  用例 `tests/c_only/stdlib/{maps_helpers,flag_parse,log_format}.v`）
- [x] `crypto`：哈希、HMAC、安全随机（2026-12-14，`vlib/crypto/{sha256,hmac,rand}`；轮函数在
  `crt/funcs.c`——语言还没有位运算；随机源 Windows 走动态加载的 `BCryptGenRandom`，
  其它平台读 `/dev/urandom`，均无新增链接依赖。用例 `tests/c_only/stdlib/crypto_hash.v`）
- [x] i18n：翻译表、复数、模板插值、locale 协商（2026-12-14，`vlib/i18n`；CSV 单表多语并排，
  `tr`/`tr_args`/`trn` 回退链 locale→语言基名→`en`→首个非空→key，`missing`/`coverage`/`table`
  查漏翻，`negotiate` 取 `Accept-Language`。用例 `tests/c_only/stdlib/i18n_messages.v`、
  示例 `examples/features/{i18n_csv.v,messages.csv}`）
- [ ] gzip（zstd 可延后）
- [x] 结构化日志、请求 ID、panic 捕获/堆栈（2026-12-14，`vlib/log/structured.v`：`Field` 有序字段、
  `key=value` 文本行与 JSON 行共用同一份字段、`set_request_id` 每条自动带；内建 `panic(msg)`
  打印 `vlang: panic: msg` + `  at <函数名>` 并退出码 2，`VLANG_PANIC_TRACE=1` 加打印原始返回
  地址（未符号化；TCC 无该能力打印说明）。用例 `tests/c_only/stdlib/log_structured.v`、
  `tests/c_only/panics/panic_exit.v`）
- [ ] HTTP 客户端访问 HTTPS；服务端 JSON API/静态文件/gzip
- [x] JSON 1,000 条往返无字段错位（2026-12-14，`tests/c_only/json/json_roundtrip1000.v`：
  1000 条嵌套记录编码 114 KB、解析回树后逐字段核对 0 处错位，重编码长度一致；TCC 与 GCC 输出一致）
- [x] 标准库公开 API 文档 + 示例（2026-12-14，`docs/stdlib.md`：17 个模块的公开签名、语义坑、
  可跑用例指路，外加语言内建表；README/README.en 已挂链接）

本版明确顺延（保持未勾选，按“没有证据不得打勾”）：

- `json2` 结构体双向映射（其实测结论见 P4-1：纯 V 做不通，要先有编译期反射）
- `net` 余项：连接池、取消（`context`）
- TLS：证书加载、SNI、ALPN 基础
- gzip（zstd 可延后）
- HTTP 客户端访问 HTTPS；服务端 JSON API/静态文件/gzip

另有两项已知限制，随 v0.5.0 一起记录但不阻塞发布：`chan_ring` 在套件内偶发 120 s 超时
（单跑不复现），64 位自举 `selfhost/codegen.v` 峰值内存过高（v0.5.0 约 3.7 GB，S2 接入
完整语义检查后为 7.2 GB，4 GB 机器 OOM；vtrim 曾因数组切片深拷贝多烧 16 GB，已修），
后者由 P5 的 GC v1 解决。

### 未发布增量：C 种子起步，构建链摆脱 Python（2026-12-14）

- [x] 提交 `bootstrap/stage1.c`：`vtcc.py --no-opt selfhost/codegen.v` 的输出
  （S1 前 3,124,129 字节，接入 `vsem` 后 3,592,559 字节）。有了它，“种子 C → vlang → vlang 编自己”不再需要 Python
- [x] `build_selfhost.sh`（POSIX）/ `build_selfhost.ps1`（Windows）+ `make bootstrap` /
  `make bootstrap-check`：种子编成 `bin/vlang-stage1`，它编自己出 `bin/vlang`，
  每一步用 `-c` 重算 C 并与种子逐字节比较；`--cc` 指定 C 编译器，
  默认 `third\tcc` → w64devkit gcc → PATH
- [x] 种子平台中立：同一份 `stage1.c` 在 Windows 与 Linux 上由 `vtcc.py` 复算都是同一串
  字节，仓库只存一份；`.gitattributes` 用 `bootstrap/*.c -text` 禁止换行转换
- [x] CI 接线：`scripts/ci_linux.sh` 增加 "C seed drift check"（`vtcc.py` 复算 + `cmp`）
  与一次免 Python 构建（种子 → `bin/vlang` → `hello` 冒烟）
- [x] 实测：Windows TCC 0.9.27 与 w64devkit GCC 15.2 全链通过（不动点成立、`hello`
  输出 `hello, world`）；Linux 上种子可编、其生成的 `hello.v` C 与 `vtcc.py` 逐字节一致。
  4 GB 云主机在“编 `selfhost/codegen.v`”这一步仍被 OOM kill（与 Python 驱动路径同一已知限制）

### 未发布增量：第二步 S1，语义检查移植进自举件（2026-12-14）

- [x] `selfhost/vsem`：`sem.py` 的 `Analyzer` 重写成 V（声明表、作用域栈、
  arity/类型检查、不可变赋值、missing return、方法调用与自动构造器、
  interface/struct 接收者判定），诊断文案全部走 `selfhost/vsem/messages.v`
- [x] `selfhost/sem.v`：同一套检查的 CLI（诊断 2 / parse 3 / 未覆盖 4 / 读文件 5）
- [x] 接进 `selfhost/codegen.v`：parse 之后跑一遍检查，`x int = 'abc'`、未知函数等
  由自举件自己报 `vc: error: sem: ...` 并以 2 退出；覆盖不到的构造返回 unsupported
  时按“不检查”继续，绝不误拒合法程序
- [x] 差分门禁 `tests/run_sem_diff_tests.py`（`make test-sem`，已进 CI）：331 个语料，
  **accept=203 / reject=18 / unsupported=20 / mismatch=90 / skipped=95，误拒为 0**；
  mismatch 全是“参照拒绝我们放行”的欠检，属 S2
- [x] 种子随之重生成（3,592,559 字节，SHA-256 `318D2DFE090A…`），不动点复验通过；
  `bin/vlang` 由 4,496,896 涨到 5,254,144 字节
- [x] `tests/run_selfhost_compile_tests.py` 增加三项语义用例（19 → 24 项）
- [ ] 位置信息要先给 AST 加 span 模型（S2 已完成欠检补齐，见下一节）





### 未发布增量：第二步 S2，语义检查追平 Python（2026-12-15）

- [x] `selfhost/vsem` 补齐 S1 欠检的 90 项：类型相容/和类型转换、`match` 重复模式与
  enum/sum 穷尽、泛型函数与泛型结构体字面量的形参绑定、闭包捕获、函数值调用、
  `const` 表达式、default 参数、`defer` 嵌套与作用域、enum 运算与 `str`、
  interface 实现、多返回值、容器/方法可变性、`$if T is` 上下文、`voidptr`/unsafe、
  `C.*` 参数类型白名单，以及跨模块 pub/private 字段与方法、跨文件类型限定
- [x] 差分门禁结果：331 个语料 **accept=213 / reject=116 / unsupported=0 /
  mismatch=2 / skipped=95，误拒 0**；2 条 mismatch 都是「同样拒绝、文案优先级不同」
  （AST dump 的 `fns` 按名字排序，Python 按声明序检查）
- [x] `tests/run_selfhost_compile_tests.py` 24 项全过；`hello`/`fib` 体积门禁 +0.0%
- [x] 修 `selfhost/vtrim` 的平方级队列弹出（数组切片深拷贝导致 23 GB 峰值），
  种子重生成 5,060,904 字节 / SHA-256 `0AE808E54009…`，免 Python 链三步全绿
- [x] 运行时 `v_map_new_t`：空类型化 map 字面量的默认值标签不再退化成 int
- [x] 下一步（第三步）：`viropt`/`vcache` 的 V 版，让自举件出 GCC 优化产物并复用缓存
  （已完成，见下一节 S3）



### 未发布增量：第三步 S3，`viropt`/`vcache` 的 V 版（2026-12-15）

- [x] `selfhost/viropt`：`-O`/`--opt` 中端常量折叠（整数字面量四则/六比较、布尔
  `&& || == !=`、一元 `-`/`!`；`if` 常量条件剪枝、`return/break/continue` 之后删不可达），
  口径比 Python 侧保守：字符串拼接与 `len("abc")` 不折，只在 32 位安全范围内折
- [x] `selfhost/vcache`：SHA-256 内容寻址缓存（编译指纹 + 源正文 + 路径 + cwd + flags），
  条目 `<root>/exe/<两位>/<key>/`、先写 `.stage` 再 rename、命中逐项复核依赖摘要；
  `--no-cache` / `--cache-dir` / `--cache-stats` / `--cache-clear` 与
  `VLANG_CACHE_DIR` / `VLANG_NO_CACHE`
- [x] `vlib/os` 新增 `copy_file`/`file_hash`/`file_size` 与三个 C shim（`read_file` 遇 NUL
  截断，搬不了 exe）
- [x] `-O` 默认关：种子与 F5 不动点比对都走默认路径，默认路径 C 与旧 `bin/vlang` 逐字节相同
- [x] 实测切分：`-O` 自编译 C 5,241,791 → 5,241,222 字节（−569 B）、TCC 产物
  7,573,504 → 7,569,920（−3,584 B）；`6*7`/`if true`/`7/2` 这类小样例 3,460 → 3,083 字节。
  **收益千分之一量级**
  ——编译器自身条件基本不是字面量，`-O` 不是瘦身手段，后续不要再指望它
- [x] 种子重生成 5,241,791 字节 / SHA-256 `80B24D359DF3…`，`build_selfhost.ps1` 三步全绿、
  `hello` 22,016 / `fib` 25,600 门禁 +0.0%、`run_selfhost_compile_tests.py` 33 项全过




### 未发布增量：第四步 S4，AST span 与诊断位置（2026-12-15）

目标：把 `line:col` 补进自举件的语义诊断，格式与 Python 侧 `sem.py` 对齐
（`<file>:<line>:<col>: vc: error: sem: ...`）。

- [x] `vparse.Node` 加 `pos int`（源文件字节偏移，`-1` 未知）；九个构造器补 `pos: -1`，
  新增 `stamp(n, pos)`、`line_col(src, offset)`（逐字节扫 `\n`，返回 1 起的行/列）
- [x] 打点走"入口"而不是全量 span：`parse_stmt()`/`parse_expr()` 先记
  `token_pos()` 再 `stamp()` 内层结果，节点位置 = 该语句/表达式的第一个 token；
  声明另记 `Parser.dpos`（键 `struct:/fn:/method:/const:/alias:/enum:/iface:/gstruct:/gfn:`），
  `dump_program` 造节点时打点
- [x] 节点字面量的位置透传：`codegen`（`subst`/`select_ctif`/ctif 展开/list 重建）、
  `vmodules.ex`、`viropt.rebuild` 共 8 处补 `pos: 原节点.pos`，AST 差分不受影响
  （`dump` 不输出 `pos`）
- [x] `vsem.Checker` 加 `pos`/`err_pos`/`sdpos`：`stmt()`、`fn_body()`、常量/别名/函数/FFI/
  结构体循环入口快照位置，`fail_fe`/`fail_sem` 把快照写进 `err_pos`（`-1` 时退回无位置）；
  `check()` 返回三元 `(diag, unsup, pos)`，新增 `vsem.diag_line()` 统一拼诊断行
- [x] `selfhost/codegen.v` 与 `selfhost/sem.v` 改用 `diag_line` 输出
- [x] 差分门禁加 `--check-pos`：比 `line:col`，116 条拒绝 **same=115 / diff=0 / quirk=1**
  （唯一 quirk 是 `p := unsafe { voidptr('x') }`，Python 侧的语句 span 落在 unsafe
  操作数上，自举报真正的语句起点；已在脚本里列 `POS_QUIRKS` 并写明原因）
- [x] 门禁补 `--max-mismatch N`：`make test-sem` 与 `scripts/ci_linux.sh` 改走
  `--check-pos --max-mismatch 2`，把两条历史文案差异钉成基线（第三条即失败），
  位置差异零容忍，脚本退出码从「恒 1」变成真正的绿灯
- [x] 种子重生成 5,276,072 字节 / SHA-256 `1B1F4C3AB1B9…`（前缀）；
  `build_selfhost.ps1` 三步全绿，`run_selfhost_compile_tests.py` 33 项全过，
  `hello` 22,016 / `fib` 25,600 门禁 +0.0%
- [x] 下一步（第五步）：`-O` 与 GCC 组合的产物基准（已完成，见下一节 S5）


### 未发布增量：第五步 S5，`-O` 与 GCC 组合的产物基准（2026-12-15）

目标：给自举件的产物选型一个可复现的答案——`-O`（中端常量折叠）与 C 编译器的优化
开关各值多少，编译器自己该用哪种编法。

- [x] `vdriver` 新增 `--cc-opt <-O0|-O1|-O2|-O3|-Os|-g|-g0>`：开关转发给 C 编译器，
  值走 `check_cc_opt` 白名单（命令最后是拼成一条 shell 串交给 `os.system`，
  自由文本等于放行第二条命令），非法值报错并以 2 退出
- [x] `--release`：未显式给 `--cc` 时改用 gcc，并补 `-O2`；显式参数优先
- [x] 缓存键补 `ccopt=` 段，`-O0`/`-O2` 两个产物不会互相命中
- [x] `tests/run_selfhost_opt_bench.py`（`make bench-selfhost`）：`{tcc, gcc
  -O0/-O1/-O2/-Os} × {-O 关/开}` 四组负载，量构建时间、体积、运行时间；
  `--json` 写快照到 `tests/benchmarks/selfhost_opt.json`
- [x] `run_selfhost_compile_tests.py` 33 → 37 项：注入式 `--cc-opt` 被拒、开关确实
  到达 C 编译器（记录 argv 的包装器）、产物可运行、`-O0`/`-O2` 缓存不串味
- [x] 实测（Windows 11 / w64devkit GCC / TCC 0.9.27）：fib gcc -O2 25.6 ms vs tcc
  409 ms（**快 16 倍**），体积 ×3.92；arrays ×0.55、maps ×0.75、strings ×0.89；
  gcc 构建比 tcc 慢约 3 倍；`-O` 在任何一格都无可测变化（与 S3 结论一致）
- [x] 编译器自身用 gcc -O2 编：3,458,090 B（tcc 7,649,280 B，小 2.2 倍），
  编 `selfhost/codegen.v` 24.87 s → 16.74 s（快 1.49 倍），一次性构建 90.9 s
- [x] 种子重生成 5,280,729 字节 / SHA-256 `B7AF3551C1BE…`，`build_selfhost.ps1` 三步
  全绿、体积门禁 +0.0%、F4 213 passed、sem diff 与位置全绿


### 未发布增量：第六步 S6，发布构建开关（2026-12-15）

目标：把 S5 里“编译器自身用 gcc -O2 编”从手拼命令变成可复现的一条命令，并进 CI。

- [x] `build_selfhost.ps1 -Release`：默认改用 gcc（有 gcc 就不选 tcc）、种子 C 编译
  `-O1` → `-O2`、自编译补 `--cc-opt -O2`；三阶段逐字节 C 比较不变（判据是 C，
  不是可执行文件），末尾打印模式与产物体积
- [x] `build_selfhost.sh --release`：同口径（`CFLAGS` 仍可覆盖种子编译开关）；
  本机只有 Windows，`.sh` 用 `sh -n` 做了语法校验，未实际执行
- [x] `make bootstrap-release`（`Makefile`）与 `scripts/ci_linux.sh` 的发布构建段：
  免 Python 构建之后再跑一次 `--release` 并冒烟 hello，`SKIP_RELEASE=1` 可跳过
- [x] Windows 实测：三步全绿、`seed OK: B7AF3551C1BE · 5280729 bytes`、产物
  **3,458,090 字节**（tcc 版 7,649,280，小 2.2 倍）、`hello` 冒烟正常
- [x] 发布构建就位后照样跑门禁：`run_size_gate.py` hello 22,016 / fib 25,600（+0.0%）、
  `run_selfhost_compile_tests.py` 37 passed / 0 failed


### 未发布增量：第七步 S7，全平台矩阵复跑与 0.5.1（2026-12-15）

目标：S1–S6 都是"在一台机器上跑通"，这一步要回答"换编译器、换平台还成立吗"，
并据此决定版本落点。结论：**判定一致，四条真问题出在测试基建而非语言实现**。

- [x] 用 git bundle 把仓库搬到 Linux 云主机（2 核 / 4 GB），`scripts/setup_tools.py
  --tcc-only` 从源码自建 TCC 0.9.27，凑齐 Windows × {tcc, gcc} × Linux × {tcc, gcc}
- [x] 四格实测（同一份代码、同一套命令）：

  | 套件 | Win tcc | Win gcc | Lin tcc | Lin gcc |
  | --- | --- | --- | --- | --- |
  | c_only | 316 通 / 4 跳 | 316 / 4 | 318 / 2 | 318 / 2 |
  | module | 83 / 83 | 83 / 83 | 83 / 83 | 83 / 83 |
  | sem diff（331 例） | mismatch 2、pos diff 0 | 同 | 同 | 同 |
  | selfhost F4/F5 | 213 通、不动点成立 | 同 | **OOM** | **OOM** |
  | compile tests | 37 / 37 | 37 / 37 | 37 / 37 | 37 / 37 |
  | 体积门禁 | 22,016 / 25,600（+0.0%） | 跳过 | 22,532 / 31,800 | 跳过 |
  | cache | 21 / 21 | 21 / 21 | 21 / 21 | 21 / 21 |

- [x] 修 `examples/compiler/vlex.v` 关键词表缺 `struct`（Linux `make test` 37 个
  token 对比里唯一红项，P5 新增语料才踩到）
- [x] 修 `run_size_gate.py`：门禁只跟踪 tcc 产物，选中别的 C 编译器时打印 skip 并
  以 0 退出（原来会拿 gcc 的 106 KB 去比 tcc 的 22 KB 基线）
- [x] 修 `run_selfhost_compile_tests.py` 的 `size_matches_vcc`：tcc 严格等值，其它
  编译器 2% 容差（gcc 会写 PE 时间戳，差 23 字节就判红）
- [x] 修 `run_cache_tests.py`：fixture 改建在仓库 `.cache/`（系统临时目录上层的
  `v.mod` 会把每个 fixture 变成多文件 main 工程，触发 `duplicate declaration main`）
- [x] `scripts/ci_linux.sh` 增加 `SKIP_HEAVY=1`（跳过三组会编 `selfhost/codegen.v`
  的步骤）与 `SKIP_RELEASE=1`
- [x] 版本落点 **0.5.1**（补丁号：S1–S6 是自举基建，不是 P5 功能），本地 commit、
  不打 tag

**已知限制（写进 `docs/status.md`）**：Linux 侧只有 4 GB 内存，编译 `selfhost/codegen.v`
时 `vlang-stage1` RSS 到 3.65 GB 即被 OOM-kill（`exit -9`），因此 Linux 那两格的
F4/F5、种子漂移、免 Python 自举三项跑不完；`swapon` 在该容器被拒、cgroup
`memory.max` 只读。要覆盖这两项，需要 ≥8 GB 的 Linux 机器。


### v0.6.0 — Web 栈与全栈 MVP（P5）

- [x] veb 类框架：路由、路径/查询参数、中间件、Context、分组、404/405
      （`vlib/veb`：`Handler = fn (Ctx) http.Response`、`Middleware = fn (Handler) Handler`、
      `:name`/`*rest`、`HEAD` 回落 `GET`、`Allow` 自动补全、`dispatch` 是纯函数可脱网单测；
      用例 `tests/c_only/stdlib/veb_routes.v`。顺带修了三处编译器缺陷，见 CHANGELOG）
- [x] 模板：解析一次渲染多次、`@if/@for/@raw/@include/@content`、HTML 转义、布局/局部模板
      （`vlib/tmpl`：数据是 `json.Value` 不用反射，`@include` 渲染期查 `Set`（深度 16），
      缺键渲染空串；入口全为自由函数——方法不支持多返回值；
      用例 `tests/c_only/stdlib/tmpl_render.v`）
- [~] 静态资源：ETag、gzip、缓存头
      已完成（`vlib/static`）：强 ETag（文件 sha256 前 16 位）、`If-None-Match`→304、
      `Cache-Control`、按扩展名给类型、`..`/含 `:` 段一律 404、405 + `Allow`；
      二进制正文按 `len != file_size` 显式 500。用例 `tests/c_only/stdlib/static_files.v`。
      **gzip 未做**：响应正文是 NUL 结尾的 `char *`（`strlen` 定长），deflate 输出含 `\x00`
      会被截断（实测 4 字节 `A\0BC` 读成 1 字节）；要等运行时能搬二进制，再回来做 gzip + Range。
- [x] 运维：健康检查、graceful shutdown、超时、限流
      （`vlib/ops`：`health()`/`ready(ok)` 探针、`allow()` 纯函数令牌桶 + `client_key` 分桶 +
      `too_many` 429/`Retry-After`、`uptime_text`；`net.http.Server.set_timeout/timeout_ms/stopped`、
      `stop()` 可写、`Request.peer`（`getpeername`）、`veb.serve_app(app,host,port,timeout_ms)`；
      `run` 的 accept 失败由 `continue` 改 `break`，不再满 CPU 空转。
      限流状态由调用方保存——闭包按值捕获、模块内无可变全局；handler 级抢占式超时做不到，
      超时只在 socket 层。用例 `tests/c_only/stdlib/ops_health.v` + `tests/c_only/net/http_ops.v`）
- [x] SQLite 驱动 + ORM：结构体映射、CRUD、事务、迁移、连接池
      （本子集没有反射，所以映射是**显式列声明**而非 `@[table]` 自动推导：
      `vlib/sqlite` 补预编译语句（`prepare`/`bind_*`/`step`/`col_*`/`finalize`、`changes`/`last_id`），
      `vlib/orm` 提供 `Model`/`Row`/`Cell`、`create_table/insert/update/delete/find/all/
      find_eq_text/count/exists/search/search_page/count_search`、`begin/commit/rollback`、
      `Migration`+`migrate`（`schema_migrations` 记版本、每条一个事务）、`Pool`（固定大小句柄池）；
      值一律 `?` 绑定（注入免疫，用例里真插了一条 `x'); DROP TABLE contacts; --`），
      `insert/update` 只写 `Row` 里给了的列所以 `DEFAULT` 生效；
      `LIKE` 搜索转义 `%`/`_`/`\` 并配 `ESCAPE '\'`。
      用例 `tests/c_only/stdlib/orm_crud.v`；端到端示例 `examples/web/contacts`（Web 版通讯录，
      `tests/run_web_example.py` 与 `selftest/main.out` 对拍））
- [x] 认证/会话：Cookie session、密码哈希、CSRF、CORS、安全头
      （`vlib/auth`：口令 `sha256$<iter>$<salt>$<hash>` 摘要链 + 恒定工作量校验；
      会话存 `auth_sessions` 表（`create/find/destroy/sweep/count`、`from_request`），
      TTL 毫秒、过期即删；CSRF 令牌跟会话走（头或 `_csrf` 字段）；
      Cookie `HttpOnly; SameSite=Lax` + `with_cookie` 追加下发；CORS 白名单 + 预检 204
      （`*` 与凭据回显 Origin）；安全头 nosniff/DENY/Referrer/Permissions/CSP/HSTS。
      不 import `veb`（避免成环），守卫在应用侧 `app.Guard`；本子集无 `mut` 形参，
      补头函数都是「Response 进出」。
      用例 `tests/c_only/stdlib/auth_password.v`、`auth_session.v`、`auth_http.v`；
      示例 `examples/web/contacts` 接入登录/退出/CSRF，`selftest` 覆盖未登录跳转、
      错误口令 401、无 CSRF 403、退出后会话失效）
- [x] 后台任务：`spawn` + `chan` 工作池、重试、优雅停止
      （`vlib/task`：`Job = fn () bool`、固定大小 `Pool`（`sync.Chan` 当队列，搬的是函数值
      位模式，worker 侧由运行时 `v_fn_bits_call0` 还原调用）、`RetryPolicy` 指数退避
      （`attempts`/`delay_ms` 翻倍/封顶 60s，`delay_for` 是纯函数）、`run_once`/
      `run_with_retry` 同步版本；统计在 `sync.Counter` 里，`drain` 等排空，
      `stop` 只拒收新任务、已入队照跑完，`close(settle_ms)` 排空→关队列→join→释放。
      不 import `veb`/`sqlite`，任务要写库就捕获 `sqlite.Db` 句柄。
      用例 `tests/c_only/stdlib/task_retry.v`、`task_pool.v`、`task_shutdown.v`；
      示例 `examples/bgjob`）
- [x] 配置：环境变量/配置文件、密钥管理、开发/生产分环境
      （`vlib/config`：`Settings` 是启动时装配的只读快照，`with_default`/`set`/
      `load_file` 都返回新对象 —— 靠结构体字面量 `rebuild` 复制，`mut out := s`
      只复制引用会改到原件；四层优先级 `set`(CLI) > 环境变量 `<PREFIX>_<KEY>` >
      `.env` > 默认值，`origin` 报来源。`.env` 支持 `export `、同种引号、` #` 行内
      注释、CRLF/BOM、重复键后者胜、错误带行号。分环境 `load_profile(dir)` 叠
      `app.env` + `app.<env>.env`，目录或底稿缺失直接报错。密钥 `gen_secret`/
      `load_or_create_secret`（幂等）/`secret_ok`/`redact`/`summary` 脱敏。
      `validate` 校验环境名与 prod 密钥长度。用例 `config_{layers,parse,profile,
      secret}.v`；示例 `examples/config`）
- [x] 参考应用 `vlang-board`：用户、登录、文章、评论、分页、搜索、i18n、管理页
      （`examples/web/board`：模块 `app` 直接放示例目录下（无 `modules/` 层），
      `users`/`posts`/`comments` 三表三条迁移，`-seed` 灌 2 篇 + 3 条评论；
      路由 `/`（`?q=` 搜索 + `?page=` 分页）、`/posts/new`、`/posts/:id`、`/posts/:id/edit`、
      评论增删、`/register`、`/login`、`/logout`、`/admin`、`/healthz`、`/static/*`；
      权限 `can_touch`：管理员动一切、普通用户只动自己的，越权 403；所有 POST 校验 CSRF。
      i18n 用 `i18n/messages.csv`（`key,zh,en` 三列并排，61 key、2 语言、空格 0），
      语言顺序 `?lang=` > cookie > `Accept-Language` > `zh`。模板无 `else`/`!`，
      页面数据带互补布尔字段。脱网 E2E 在 `selftest/`（真 socket + 真 SQLite，
      覆盖登录/发帖/评论/编辑/删除/越权/搜索/双语/404/400/优雅停止），
      由 `tests/run_web_example.py` 对拍 `main.out`；README 记了路由表与限制。）
- [x] 部署：Linux 单二进制、Windows exe、Dockerfile、启动脚本
      （`scripts/package.py` 出 `dist/<app>-<platform>/` + zip/tar.gz，含 `run.cmd`/`run.sh`、
      `SHA256SUMS`、`README.md`；Windows 实测 board.exe 693,248 / contacts.exe 595,456 字节，
      Linux 实测 board 481,608 字节 ELF，`ldd` 只有 libm/libc，sqlite 走 `dlopen libsqlite3.so.0`；
      `deploy/Dockerfile` 多阶段 + `deploy/vlang-board.service` + `docs/deploy.md`，
      Docker 与 systemd **未实测**，文档已如实标注。POSIX 上 `sqlite3.dll` 默认名在 C 运行时
      回退到 `libsqlite3.so.0/.so/.dylib`；`-db` 父目录不在时 `open_db` 自动建。）
- [x] `v new` 创建项目，`v run` 一条命令启动
      （`vlib/compiler/vcmd.py`：`new/run/build/version`，文案在 `vcmd_msgs.py`；
      `v run` 编到 `.build/` 再启动、`--` 之后透传；回归 `make test-vcmd` 15 项）
- [x] E2E 覆盖注册/登录/发文/评论/删除
      （`examples/web/board/selftest/main.v` 真 socket + 真 SQLite 全跑一遍：注册（含重名
      409 与弱口令 400）、登录（错口令 401）、发帖（CSRF 403/成功）、评论、编辑、删除、
      越权 403、搜索（中英）、双语、404/400、优雅停止；`tests/run_web_example.py`
      对拍 `main.out`，2/2 通过。contacts 同构。）
- [x] 压测与 soak 脚本 + 短跑报告
      （`tests/bench_http.py` / `tests/soak_http.py`，共用 `tests/loadlib.py`；
      `make bench-http` / `make soak`。board release 8 并发 2,000 请求：2,083 QPS、
      p50 1.87 ms、p99 12.14 ms、0 失败；contacts 2,944 QPS。Linux（Ubuntu 22.04 /
      gcc 11.4）同参数 2,285 QPS、p99 6.53 ms、0 失败。报告 `docs/perf.md`。
      顺带修 `v_net_recv_line`/`v_net_recv_upto` 的整块缓冲：探针路由 36.8 → 12.9 KiB/请求。）
- [x] soak 内存门槛（2026-12-19 / 12-20）：请求级 arena 接到 HTTP 请求边界 + 结构体实例改走
      `v_zalloc`（修前每个 `json.Value` 144 字节绕开 arena），再加一层**连接级作用域**
      （修前每个新连接在系统堆上留约 100 字节，Linux 1,800 s 才暴露 +27%）。board 修后：
      WSL2 Linux 1,800 s / 12,000 请求 7.9 → 7.9 MiB（0.00%，峰值同）、Windows 1,200 s /
      24,000 请求 14.4 → 10.9 MiB（−24%，修复前同参数 14.6 → 72.5 MiB）、Windows 600 s
      14.7 → 12.7 MiB（−13.48%）；指针级 `--wrap` 的 `live_bytes` 在 50 与 450 请求上完全
      相同。per-route 探针 `/healthz` −0.9 KiB/请求、`/static/style.css` 0.2、`/login` 0.0。
      **24h 真机长跑尚未执行**，验收命令与全部数字见 `docs/perf.md`
- [x] 干净 Linux/Windows 可运行（`dist/board-linux-x64` 在 Ubuntu 22.04 起服务
      `/healthz`=ok；`dist/board-win64` 在本机起服务 ok，两边都不需要源码/Python/编译器）



### v0.7.0 — 工具链与生态（P6）

- [ ] `v` CLI：`new/run/build/test/fmt/vet/doc/ast/search`
- [ ] `v.mod` 依赖：本地/远程 git、锁文件、semver、离线缓存
- [ ] `v fmt`：唯一格式，全仓库幂等
- [ ] `v vet`：未使用变量/导入、pub 文档、危险模式，零告警
- [ ] `v doc`：注释生成 HTML/JSON
- [ ] `v ast`：稳定 JSON
- [ ] LSP：补全、跳转、诊断、格式化
- [ ] 调试：DWARF 行号、gdb/lldb、panic 堆栈还原
- [ ] 发布：交叉编译、可复现构建、校验和、版本元数据
- [ ] 包索引：本地索引 + 静态托管
- [ ] 10 个高质量模板/示例
- [ ] 新用户 10 分钟跑起示例

### v1.0 — 兼容收敛与硬化（P7）

- [ ] conformance：语言/标准库/工具链三层，官方 V 0.5.2 差分
- [ ] T1 精选语料 100% 通过
- [ ] T2 全栈 DoD 在 Linux/Windows 通过
- [ ] T3 工具链覆盖日常闭环
- [ ] GC/ownership 生产化：并发标记、碎片治理、低延迟
- [ ] 编译速度/运行时/HTTP 吞吐/内存基准门槛
- [ ] 模糊测试、依赖审计、TLS 配置、认证授权渗透测试
- [ ] Linux x86-64/ARM64、Windows x86-64；macOS 视资源
- [ ] 10k 行、50 模块项目可编译/测试/部署
- [ ] 性能基准连续 3 个版本不回退
- [ ] 语言规范、标准库手册、迁移指南、贡献指南
- [ ] `known-diff` 全部有 issue 编号和替代写法
- [ ] 发布节奏：每月 + 每季 LTS

## 5.4 勾选与版本推进规则

1. **一个工作包一次勾选**：实现、测试、文档、平台验证齐全才勾；只写代码不勾。
2. **证据随勾选记录**：`- [x] 项 — commit / 用例数 / 平台`，不写“已完成”这类无证据表述。
3. **未勾选项不消失**：版本发布时未完成项显式移到下一版本，并在 CHANGELOG 说明。
4. **语义变更先改规范**：先改 `docs/status.md`/`docs/DESIGN.md`，再加 conformance 用例，最后改实现。
5. **C-only 优先**：三端冻结期间，新语法只要求 C/TCC 通过；解冻后再补四端一致项。
6. **每轮收尾**：更新本清单、`CHANGELOG.md`、`docs/status.md` 和 `v-fullstack-dev` 技能版本。


参考应用 `vlang-board` 必须包含：

1. 账号：注册、登录、退出、会话、密码哈希、CSRF。
2. 内容：文章/评论 CRUD、分页、搜索、权限。
3. 数据：SQLite 迁移、事务、连接池、种子数据。
4. 接口：HTML 页面 + JSON API + 统一错误格式。
5. 前端：模板继承、静态资源、gzip、缓存头。
6. 国际化：中英切换、日期/数字格式。
7. 后台：异步任务/队列、优雅停止、健康检查。
8. 质量：单元/集成/E2E、压测、24h soak、安全清单。
9. 交付：Linux 单二进制、Windows exe、Dockerfile、部署文档。
10. 文档：10 分钟 quickstart、架构说明、API 文档。

只有 1–10 全部通过，才把版本标记为“全栈可用”，而不是“能跑一个 hello server”。

## 7. 工期与人力

| 范围 | 人月（含 25% 缓冲） | 3 人 | 5 人 | 单人 |
|---|---:|---:|---:|---:|
| P0–P1 语言核心/模块 | 12–16 | 4–6 月 | 3–4 月 | 1–1.5 年 |
| P2 类型系统/hosted 后端 | 10–14 | 3–5 月 | 2–3 月 | 1 年 |
| P3 运行时/GC/并发 | 12–16 | 4–6 月 | 3–4 月 | 1–1.5 年 |
| P4 数据/网络/标准库 | 9–12 | 3–4 月 | 2–3 月 | 1 年 |
| P5 Web/DB/全栈 MVP | 12–16 | 4–6 月 | 3–4 月 | 1–1.5 年 |
| **全栈 MVP（P0–P5）** | **55–75** | **18–25 月** | **11–15 月** | **4.5–6 年** |
| P6 工具链/生态 | 12–16 | 4–6 月 | 3–4 月 | 1–1.5 年 |
| P7 兼容/硬化 | 20–28 | 7–10 月 | 5–7 月 | 2–2.5 年 |
| **V 0.5.2 常用面兼容** | **85–120** | **30–40 月** | **18–24 月** | **7.5–10 年** |

说明：

- 这是“从 v0.1.8 现有代码继续做”的估算，不含从零重写。
- 若坚持纯汇编实现 TLS/SQLite/HTTP，P3–P5 按 2–2.5 倍计。
- 单人路线建议把 P5 的参考应用缩到“登录 + 一个 CRUD + JSON API”，否则周期不可控。
- 关键路径是 P2（hosted 后端）和 P3（GC）；这两项延期会整体顺延。

## 8. 主要风险与对策

| 风险 | 表现 | 对策 |
|---|---|---|
| 范围爆炸 | 想一次对齐 V 0.5.2 全部语法，三年没有可运行产品 | 以 P5 全栈 DoD 为硬门槛；GUI/移动/Wasm/内核列入非目标 |
| 四端继续分叉 | 解释器能跑、C 后端报错、AOT/vgen 又不同 | 共享前端 + 共享 IR；conformance 不过不许合并 |
| 内存不可控 | 服务跑几小时 OOM | P3 先做请求 arena，再做精确 GC；soak 门槛 |
| TLS/SQLite 自研陷阱 | 协议/加密/数据库细节吞掉全部工期 | hosted 模式 + C 库绑定；不自研 TLS/SQLite |
| 性能不达标 | 解释器跑 Web 太慢 | P2 完成 hosted AOT；性能基准进 CI |
| 安全缺口 | XSS/CSRF/SQL 注入/会话固定 | P5 安全清单 + 渗透测试；模板默认转义 |
| 官方 V 漂移 | 对照版本升级导致大量差异 | 固定 0.5.2；升级单独立项，不随时跟进 |
| 单人/小团队 | 关键路径无人替补 | 先做 P0–P2 的文档化；每个模块至少两人可读 |
| 平台差异 | Windows 路径/编码/信号/文件锁 | Linux 主目标；Windows CI 常跑；平台层接口化 |
| 生态空白 | 没有包、没有示例，外部不用 | P6 先做 10 个高质量模板/示例，再谈注册中心 |

## 9. 最近 30 天的可执行清单

> 本节是 2026-11-24 的历史清单，已被第 0 节“当前执行计划（2026-11-29）”取代；未完成项以第 0 节为准。

**第 1 周：冻结基线**

- 建 `tests/conformance/`，把现有 182 项 + C/TCC 23 项纳入；记录官方 V 0.5.2 的安装/运行命令。
- 写 `docs/status.md`：按第 3 节表格标 `todo/partial/done`，明确 C/TCC 是默认后端。
- 记录当前四端差异清单（解释器/C-TCC/AOT/vgen）。
- 固化 `vcc --release` 的 clang/gcc 优先策略，并把 Windows `third/tcc` 的获取步骤写进脚本/README。

**第 2 周：架构定稿**

- ADR-001：C/TCC 默认与 freestanding legacy 双模式。
- ADR-002：共享前端/IR，`vgen` 去重复解析器的时间表。
- ADR-003：GC 方案（请求 arena -> 精确 mark-sweep）。
- ADR-004：IR 优化层与 release 性能基准。

**第 3 周：前端重构**

- 抽出 `front/`：lexer/parser/AST/span；解释器接入。
- 为错误加文件/行/列；保持 182 项 + C 23 项全绿。
- 加一个“同一 AST 两种消费者”的冒烟测试。

**第 4 周：第一个纵切**

- 实现 `module`/`import`/`v.mod` 的最小闭环（两个文件、一个 pub 函数）。
- 用该闭环写一个 20 行示例，进入 conformance。
- CI 加 Windows 任务；输出第一份周报。
- 用 `vcc --release` 构建同一示例，记录产物体积与运行时间。

30 天验收：

- 182 项 + C/TCC 23 项仍全绿；
- 出现第一个多文件示例；
- 四份 ADR 定稿；
- `tests/conformance/` 有可执行入口；
- `docs/status.md` 能一眼看出 P0 缺口；
- release 构建有基线数据。

## 10. 跟踪指标

| 指标 | 起点 | v0.4 目标 | v1.0 目标 |
|---|---:|---:|---:|
| 总回归用例 | 182 + 23 C/TCC + 7 IR + 166 C-only + 49 模块 | ≥ 1,000 | ≥ 3,000 |
| C/TCC 默认后端通过率 | 23/23 | 100% 常用面 | 100% 常用面 |
| release 产物体积（fib） | 46,080 B（fib32，Windows GCC 15.2） | 基准化 | 持续下降 |
| fib release 运行时间 | 95 ms（解释器 1,331 ms，约 14×） | 基准化 | 优于解释器 10× |
| 语言 conformance 通过率 | 未建 | 70% | 90%+ 常用面 |
| 多文件项目最大规模 | 单文件 | 1k 行/10 模块 | 10k 行/50 模块 |
| 24h soak 内存增长 | Linux 1,800 s 0.00%（11,664 s 未跑） | < 10% | < 5% |
| HTTP 并发连接 | 0 | 100 | 1,000 |
| 编译 1k 行耗时 | 未测 | < 2s | < 0.5s |
| `v fmt` 幂等 | 无 | 全仓库 | 全仓库 |
| `v vet` 告警 | 无 | 0 | 0 |
| 文档覆盖 pub API | 无 | 80% | 100% |
| 发布节奏 | 不定期 | 每月 | 每月/每季 LTS |

## 11. 非目标（首期不做）

- V 0.5.2 的 GUI/`ui`/`ui2`、移动端、Wasm、操作系统/内核、全部实验特性。
- 与官方 V 完全相同的目录结构、编译器内部实现、全部标准库 API。
- 从零实现 TLS、SQLite、DNS、HTTP/2/3；这些通过 C 库绑定解决。
- 在 P5 之前承诺“生产级”；没有 GC/soak/安全清单的版本只算开发预览。
- 多后端语义“差不多”：One Policy 要求一致，差异必须显式登记。

## 12. 参考基线

- V 官网：<https://vlang.io/>
- V 0.5.2 release：<https://github.com/vlang/v/releases/tag/0.5.2>
- V 文档：<https://docs.vlang.io/>
- veb 文档：<https://modules.vlang.io/veb.html>
- 本项目语言现状：`docs/v-basic.md`
- 本项目设计约束：`docs/DESIGN.md`
- 本项目类型/零值：`docs/types.md`

---

**一句话版本**：先把“一个前端 + C/TCC 默认后端 + release 优化 + GC + 网络/JSON/SQLite + veb 类框架 + 工具链”做成可部署的全栈 MVP，再用 V 0.5.2 差分测试逐项收敛；不要试图先补齐所有语法再写第一个页面。

