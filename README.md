简体中文 | [English](README.en.md)

# vlang — V 语言最小实现（v0.6.0，C/TCC 默认）

默认编译路径是 **共享前端 → C99 → TinyCC**：`vc.py` 的词法/语法器建 AST，
`vtcc.py` 降成 C，`vcc` 驱动 TinyCC 编译；`--release` 优先 clang/gcc 做优化，
Windows 会自动识别仓库内的 w64devkit GCC。同时保留一套 **GNU as（Intel 语法）手写、不依赖 libc** 的 x86-64 运行时：
Linux 静态 ELF、Windows PE32+，以及 BSD / macOS 实验目标，供解释器和
freestanding legacy 模式使用。

当前开发版本为 **v0.6.0**（P5 生产可用收口：`vlib` 20 个模块——`veb` 路由、`tmpl`、
`static`、`ops`、`sqlite`、`orm`、`auth`、`task`、`config`，board/contacts 两个 E2E
示例，`v new`/`v run`/`v build`，目录打包与 Docker 部署；运行时把**请求级 arena 接到
HTTP 请求边界**，并让结构体实例走 `v_zalloc` 而不是裸 `calloc`——此前每个 `json.Value`
144 字节绕开 arena，soak 180 s 涨 398%；之后又补了一层**连接级作用域**（此前每个新连接
在系统堆上留约 100 字节，只有 Linux 1,800 s 才暴露 +27%）。现在 Linux 1,800 s / 12,000
请求常驻内存 7.9 → 7.9 MiB（0.00%），Windows 1,200 s / 24,000 请求 −24%，数字与验收命令
见 `docs/perf.md`。再往前 v0.5.1 是自举基建的全平台矩阵复跑，v0.5.0 是
P4 数据与网络收口（JSON 值树、TCP/UDP、HTTP 客户端与服务端、`json`/`maps`/`flag`/
`log`/`crypto`/`i18n`、结构化日志与请求 ID、`panic` 内建），v0.4.0 是自举闭环 +
编译缓存，v0.3.1 是自举前置的多返回值、默认/可变参数与分配器抽象，批次 D 收口了
sum type、泛型函数/结构体、`$if T is` 编译期分派、函数值与闭包）。
自举件已是可用编译器：`bin/vlang hello.v` 一步出可执行文件，产物与 `vcc.py`
路径字节数相同；`-Release`/`--release` 用 gcc `-O2` 产出 3,458,090 字节的优化版。
解释器仍是 tree-walking：读源码 → 词法 →
递归下降建 AST → 遍历执行；C 后端直接复用同一 AST。

命令行入口统一为 `vlang`，版本只有一个来源 `vlib/compiler/version.py`：

```sh
./vlang.sh -v          # vlang 0.6.0
./vlang.sh examples/basics/hello.v
```

Windows 对应 `vlang.cmd -v` / `pwsh -File vlang.ps1 -v`。

解释器二进制只用 `write / read / open / close / exit` 五个系统调用，
没有 `printf`、没有 `malloc`、没有 `crt0`，入口是 `_start`，用 `ld` 直接链接。

> 项目名是 **vlang**。解释器产物沿用历史文件名 `bin/v001` / `bin/v001.exe` / `bin/v001-bsd`；这些是构建产物名，不是项目名，改名工作单独跟踪。

## 设计原则：One Policy Principle

V 语言强调“同一件事只有一种做法”（there's only one way of doing things）。vlang 把这一原则称为 **One Policy Principle（唯一做法原则）**，并把它落成三条硬约束：

- **一种语义**：共享子集在解释器、默认 C/TCC 后端、Legacy 汇编 AOT、`vgen` 四端必须得到相同结果。实验特性必须显式标为 **`c-only`**，其他端明确报不支持；成熟后再晋级共享子集，不能静默分叉。
- **一种写法**：文档只记录已实现且推荐的一种写法，不并列“等价但不同”的备选写法。
- **一套基线**：共享语义变更必须四端同时实现并通过同一组回归；`c-only` 特性必须有独立测试与能力矩阵，晋级时再补齐全套回归。

## 构建

```sh
./build.sh            # 只需要 as + ld
# 或
make                  # 等价，另外提供 make test / make run / make tokens
```

产物：`bin/v001`（约 50 KB 的静态 ELF，历史产物名）——这是**解释器**，运行时需要 `.v` 源文件。

Windows 不再依赖 Linux 交叉构建，可直接用仓库内 w64devkit 的 `as.exe` / `ld.exe`
自举 PE 解释器：

```powershell
pwsh -NoProfile -File build_win.ps1
pwsh -NoProfile -File build_win.ps1 -Out bin\v001.exe -NoSmoke
```

脚本会过滤 `as` 不接受的 `.note.GNU-stack` 段、按 `--64` 汇编十个 freestanding 模块，
再用 `ld -m i386pep` 链接并由 `vlib/compiler/pewrap.py` 注入 KERNEL32 导入表。
默认构建后运行 `examples/basics/hello.v` 做冒烟检查；`-KeepRaw` 保留未注入的
`bin/obj/v001.raw.exe`，便于排查链接问题。前提是 `python` 可用且已执行
`python scripts\setup_tools.py`。

## C 种子起步（无 Python）

`bootstrap/stage1.c` 是 `selfhost/codegen.v` 的 C 输出，已经随仓库提交。只要机器上有
C 编译器，就能从它一路编出 `bin/vlang`，全程不碰 Python：

```sh
make bootstrap          # 或 ./build_selfhost.sh
make bootstrap-check    # 只校对种子，不产出 bin/vlang
make bootstrap-release  # 发布构建：优先 gcc，种子与自身都用 -O2
```

```powershell
pwsh -NoProfile -File build_selfhost.ps1
pwsh -NoProfile -File build_selfhost.ps1 -Check
pwsh -NoProfile -File build_selfhost.ps1 -Release   # 同上，产物约 3.5 MB、编译快约 1.5 倍
```

三步：种子 C → `bin/vlang-stage1` → 它编自己出 `bin/vlang`；每一步都把重生成的 C 与
种子逐字节比较，所以种子一旦过期（改了 `selfhost/` 却没重生成）立刻显形。CI 同样会
用 `vtcc.py --no-opt` 复算一次做防漂移校验。

种子也带着检查器：`selfhost/vsem`（`sem.py` 的 V 移植）已经接进 `selfhost/codegen.v`，
所以自举件对 `x int = 'abc'`、未知函数、私有字段、泛型实参不匹配等自己就能报
`vc: error: sem: ...` 并以 2 退出。`make test-sem` 把它和 `sem.py` 在语料上对拍
（331 个文件：213 accept / 116 reject / 0 unsupported / 2 条「同样拒绝、文案优先级
不同」/ 95 skipped，误拒为 0）；加 `--check-pos` 还比 `line:col`，
116 条拒绝里 115 条位置逐字相同、1 条是 Python 侧的已知怪癖。

自举件自己也有中端与缓存：`-O`/`--opt` 打开常量折叠（默认关，种子与不动点比对都走
默认路径），构建缓存默认开（`--no-cache`、`--cache-dir`、`--cache-stats`、
`--cache-clear`，默认根 `<repo>/.cache/build`）。`-O` 对编译器自身只省千分之一量级
（C 少 569 字节），别指望它瘦身；缓存对「重复编同一个大文件」有效。

出成品换 C 编译器的优化开关：`--release`（= `--cc gcc --cc-opt -O2`）或单独用
`--cc-opt -O1/-O2/-O3/-Os`。同一份 `fib(32)`：tcc 24,576 B / 409 ms，gcc `-O2`
96,334 B / 25.6 ms——**快 16 倍、体积 3.9 倍**；`make bench-selfhost` 复跑整套矩阵。
迭代仍用 tcc（构建快 3 倍、产物小），发布用 `--release`。
边界、缺点与重生成办法见 [`bootstrap/README.md`](bootstrap/README.md)。

## 工具链准备（新机器）

`third/` 是本地工具链目录，已被 `.gitignore` 排除，所以新克隆的仓库只有源码。
`scripts/setup_tools.py` 会把缺失的工具按固定版本和 SHA-256 下载到 `third/`：

```sh
python3 scripts/setup_tools.py --check   # 只检查，不联网
python3 scripts/setup_tools.py           # 缺什么装什么
python3 scripts/setup_tools.py --force   # 全部重装
```

Windows 用 `python scripts\setup_tools.py`（同上参数）；Linux/macOS 也可用
`make tools` / `make tools-check`。安装内容：

- Windows：TinyCC 0.9.27 win64 → `third\tcc`；pygcc 0.1.2 内的 w64devkit GCC 15.2 → `third\pygcc`。
- Linux：PATH 中没有 `tcc` 时，从源码构建 TinyCC 0.9.27 到 `third/tcc`，其中 `third/tcc/tcc` 是转调 `third/tcc/bin/tcc` 的 wrapper；GCC 使用系统 `gcc`，缺失时提示安装。

常用选项：`--tcc-only`、`--gcc-only`、`--prefix`、`--jobs`、`--tcc-url`、`--tcc-src-url`。
下载会依次尝试 Savannah 官方、镜像和备用地址；都不通时可用 URL 选项指向自建镜像。
TinyCC 采用 LGPL 2.1，仓库不重新分发其二进制。

## CI

`.github/workflows/ci.yml` 在 Ubuntu 22.04 上用 `tcc` 与 `gcc` 两个矩阵项执行
`scripts/ci_linux.sh`；`.gitee/workflows/ci.yml` 是独立的 Gitee Go 流水线，包含
GCC 8.4 与 TCC 0.9.27 两条 stage，TCC 从源码构建（现代 glibc 下省略 `bcheck`）。
脚本依次构建解释器、跑共享语言与平台回归、`test-tcc`、`test-ir`、C-only、模块
回归，并校验基准脚本可导入。本地可用 `CC_KIND=tcc bash scripts/ci_linux.sh` 复现。

## 新项目：`v new` / `v run`

```sh
python vlib/compiler/vcmd.py new blog   # 生成 blog/：v.mod、main.v、README、.gitignore、v.bat、v.sh
cd blog
./v.sh run                              # Windows: v.bat run
# 打开 http://127.0.0.1:3000/ ，/healthz 返回 ok
```

- `v run [dir]` 编译到 `<dir>/.build/` 再启动，`--` 之后的参数原样交给程序
  （`v run -- -host 0.0.0.0 -port 8080`）。
- `v build [dir] [-o out]` 编译到 `<dir>/bin/`；`--release` / `--cc tcc|gcc|clang` /
  `--no-cache` 直接转发给 `vcc`。
- 项目根 = 最近的 `v.mod`（没有则用含 `main.v` 的目录），项目名 = `v.mod` 的 `name`，
  入口固定 `main.v`。
- `python vlib/compiler/vcc.py new|run|build|version` 是同一入口，只用记一个脚本路径；
  文案在 `vlib/compiler/vcmd_msgs.py`。回归 `make test-vcmd`（15 项，含真实起服务探活）。

## 部署：`scripts/package.py`

```sh
python scripts/package.py --app board                      # Windows: TCC 调试产物
python scripts/package.py --app board --release --cc gcc    # 发布：gcc -O2
python scripts/package.py --app contacts
```

产出 `dist/<app>-<platform>/`（exe + 模板/静态/i18n + `sqlite3.dll`（Windows）+
`run.cmd`/`run.sh` + `README.md` + `SHA256SUMS`）并打成 zip / tar.gz。整目录拷到
目标机就能跑，不需要源码、Python 或编译器：`run.cmd` / `./run.sh` 起服务，
`/healthz` 返回 `ok`，数据落在 `data/`。

- `-db` 的父目录不存在时会自动建（`open_db` 里做的），空目录直接起也行。
- Linux 的包要在 Linux 上打（`dist/board-linux-x64`）：实测 481,608 字节的 ELF，
  `ldd` 只依赖 `libm`/`libc`，sqlite3 运行时 `dlopen` `libsqlite3.so.0`。
- Docker（多阶段 `deploy/Dockerfile`）与 systemd（`deploy/vlang-board.service`）
  见 `docs/deploy.md`；这两条路径**未实测**，文档里如实标注了。

## 编译可执行文件（默认：C / TCC）

新的默认编译入口是 `vcc`：复用 `vc.py` 的词法/语法前端，由 `vtcc.py` 生成 C99，
默认交给 **TinyCC** 编译。TCC 启动快、依赖少，适合日常开发；`--release` 优先使用
clang/gcc 的 `-O2` 产出优化版本，Windows 下会自动使用 `third/pygcc` 中解压的
w64devkit GCC 15.2。生成的 C 以 `#include "funcs.c"` 直接引入运行时；`funcs.c`
再引入只含 `VMSG_*` 文案的 `crt/messages.h`。`vtcc.py -o` 会把 `funcs.c` 与
`messages.h` 一起复制到产物目录。

生成 C 之前还有一层默认开启的 **IR 优化**（`vlib/compiler/viropt.py`）：表达式降为
三地址 IR 后做常量折叠，语句层做常量传播、常量条件分支删除和不可达代码删除。
用 `--no-opt` 关闭，用 `--stats` 查看统计；`vcc --verbose` 会自动透传 `--stats`。

默认还开启 **编译缓存**（`vlib/compiler/vcache.py`）：键覆盖编译器源码、消息目录、
C 运行时、入口文件字节与路径写法、cwd、构建标志与 C 编译器身份；条目另记本次读过的
文件和所在目录，命中前逐个校验，所以改模块、往模块目录加文件、删模块都会失效。
`vcc` 缓存最终可执行文件，`vtcc` 缓存生成的 C，告警文本随条目一起重放。实测
`hello` 162 → 67 ms、`selfhost/codegen.v` 879 → 97 ms。关掉用 `--no-cache` 或
`VLANG_NO_CACHE=1`，换目录用 `VLANG_CACHE_DIR`，细节见
[docs/build-cache.md](docs/build-cache.md)。

```sh
# Linux / macOS / WSL
./vcc.sh examples/basics/hello.v                      # 默认 TCC，输出 bin/hello
./vcc.sh examples/basics/fib.v -o bin/fib --release   # 优化版本，优先 clang/gcc
./vcc.sh examples/basics/hello.v --asm -o bin/hello-asm  # 回退到零 libc 汇编 AOT
```

```powershell
# Windows
.\vcc.cmd examples\hello.v -o bin\hello.exe
.\vcc.ps1 examples\fib.v -Out bin\fib.exe -Release
```

TCC 位置：Windows 优先 `third\tcc\tcc.exe`，也可用 `TCC` 环境变量或 PATH；
Linux 用 `TCC=/path/to/tcc` 或 PATH。`--release` 依次寻找 clang → gcc → cc，
Windows 还会检查 `third\pygcc` / `third\w64devkit` 内的 GCC；都没有时退回
TCC `-O2` 并给出警告——TCC 的优化能力有限。Windows `fib(32)` 实测：TCC
`-O0` 约 1257 ms，w64devkit GCC 15.2 `-O2` 约 95 ms（约 14×），产物 46 KB。
编译细节和验证矩阵见 [docs/tcc-backend.md](docs/tcc-backend.md)。

## C-only 语言阶段（自 v0.2.1 起）

当前先把语言核心放在 C/TCC 后端做参考实现，解释器、Legacy 汇编 AOT 和 `vgen`
暂时冻结。下面是 0.2.1 时落地的最小类型层与容器能力；此后 sum type、泛型函数与
结构体、`$if T is`、函数值与闭包、多返回值、默认/可变参数等已随批次 D/E 补齐，
完整矩阵见 [docs/status.md](docs/status.md)。

- `vlib/compiler/sem.py`：作用域符号表、函数签名、结构体字段、重复声明、调用参数
  数量、`if`/`for` 条件 bool、数组/map 索引与赋值类型检查。
- 类型化声明：`mut m map[string]int`、`mut xs []int`、结构体字段 `map[K]V` / `[]T`。
- `map`：字面量、`m[k]` 读写、`.len`、`k in m`；键支持 string / 整数 / bool。
- 数组字面量：`[]T{}` / `[]T{1, 2}` 类型化初始化，`[N]T{}` / `[N]T{...}` 固定长度数组；
  `<<` 对动态数组是追加单元素（要求根变量可变，固定数组禁止），对整数是左移，`>>`
  是右移。固定数组长度与元素类型在编译期检查。
- 排序：`.sort()` 原地排序、`.sorted()` 返回新数组；元素限数值、`string`、`bool`。
- 字符串插值：`'hello $name'`、`'$p.x'`、`'${expr}'`，`$` 字面量写作 `\$`；`$name`
  后可跟字段链，`${}` 内可放完整表达式（含嵌套花括号与引号）。插值结果是 `string`，
  非字符串值走自动 `.str()`。
- 原始字符串：`r'...'` / `r"..."` 不处理 `\n` 等转义、不做 `$` 插值，内容原样保留。
- `defer`：只允许写在函数体顶层，可写 `defer { ... }` 或单条语句；函数返回前按
  后进先出执行，返回表达式先求值再执行 defer。`return`/`break`/`continue` 禁止写在
  defer 内，嵌套块中的 defer 会报错。
- `assert cond` / `assert cond, 'message'`：条件必须是 `bool`，消息必须是 `string`；
  失败时输出 `vlang: assert failed[: message]` 并以退出码 2 结束。
- 可选类型：`?T` / `!T` 可用于返回类型、函数/方法参数、结构体字段、局部变量和
  容器元素。`return error('msg')` 构造失败，`expr?` / `expr!` 把失败传给调用者；
  `expr or { ... }` 支持单表达式、多语句与 `err` 绑定，`or { return ... }` 可从
  外层函数提前返回。可选参数和字段接受同基类型值并自动包装，读取时仍需 `or` / `?`
  解包；零值用空错误串表示 none。
- 字符串方法：`.contains()`、`.starts_with()`、`.ends_with()`、`.to_upper()`、
  `.to_lower()`、`.trim_space()`、`.replace()`、`.repeat()`、`.split()`、`.substr()`、
  `.index()`；参数数量/类型在编译期检查，运行期按字节处理。
- 模块系统：`.v` 文件可声明 `module foo`，用 `import foo` / `import foo as alias`
  引入；顶层 `pub fn`、`pub struct`、`pub interface`、`pub const`、`pub type`、`pub enum`
  才能跨模块使用。查找顺序为仓库标准库 `vlib/<module>`、当前目录
  `<cwd>/<module>`、项目根 `<project>/<module>`；入口目录与 `modules/<module>`
  作为兼容回退。支持带点模块名 `foo.bar`（默认别名
  `bar`）。`v.mod` 的最近祖先目录是项目根；有 `v.mod` 时主模块聚合根目录所有
  `.v`。循环导入、缺失/空模块、同目录模块名混杂、重复别名和重复声明在加载期
  报错。模块内名称统一限定为 `foo.name`，C 标识符把 `.` 转成 `__`。
- C FFI：`#include <math.h>` / `#include "foo.h"` 按模块聚合去重；`fn C.sqrt(x f64) f64`
  只声明不写函数体，C 后端生成 `extern` 原型与 `Value` 包装器。参数/返回支持
  `int/i8..u64/f32/f64/bool/string/voidptr`，返回可为 `void`；字符串映射为
  `const char*`，空指针按空串处理。Linux/macOS 链接自动加 `-lm`；变参、回调与
  C 结构体按值尚未支持。
- 标准库 `vlib`：`math`（`pi/abs/min/max/sqrt/pow/floor/ceil`）、`os`（`args/getenv/
  exit/temp_dir/read_file/write_file`、`exists/is_dir/is_file/mkdir/mkdir_all/rmdir/rm/rename/
  ls/getwd`、`join_path/dir/base/ext`）、`strings`（`repeat/join/contains/trim_space/
  split/replace` 等，外加 `Builder`）、`arrays`（`sum/min/max/contains/index_of/reverse`，
  `[]int`；`sorted_strings/sorted_ints` 拷贝排序）、`runtime`（`alloc/use_arena/
  use_threadsafe_alloc` 等分配器原语）、`sync`（`Mutex/Cond/WaitGroup/Counter`）、
  `thread`（`spawn(fn ())/join/id/sleep`）。
  `vlib/<module>` 优先于当前目录，因此本地同名模块需改名。并发的口径与平台限制见
  `docs/threads.md`：`Counter` 是锁实现的、`Cond.wait` 可能虚假唤醒、起线程前先调
  `runtime.use_threadsafe_alloc()`。
- 声明：`const NAME = expr` / `const ( A = 1 B = 2 )` 生成只读全局常量，类型由表达式
  推断，允许字面量、数组/map、结构体字面量、enum 成员、其他常量参与算术/比较/
  逻辑/字符串拼接及内建转换，不允许调用用户函数或引用普通变量；常量依赖按拓扑序
  初始化并检测循环。`type Name = Existing` 是透明别名，可指向标量、struct、enum、
  容器或其他别名，支持容器嵌套与别名链；别名必须在使用前声明。`enum Name { a, b = 5,
  c }` 的成员默认从 0 递增，可显式整数赋值，运行期标签区为 `200 + enum_id`，打印、
  `str()`、容器元素与 map 数值键都输出成员名，零值取首个成员，enum 之间只允许
  同类型比较，不允许算术。
- 切片：`a[start..end]`、`a[..end]`、`a[start..]`；字符串与数组均按副本返回。
- `for-in`：`for x in arr`、`for i, x in arr`、`for k in m`、`for k, v in m`、
  `for c in 'abc'`。
- 结构体方法：`fn (p S) name(...)` 值接收者、`fn (mut p S) name(...)` 修改原结构体、
  `fn (p &S) name(...)` 指针接收者（不复制接收者，可修改共享结构体）；支持 `p.name(args)`、
  链式调用、字段/数组元素/map 值接收者。方法可见性按模块检查：非 `pub` 方法只能在本
  模块调用，跨模块调用报 `private to module`。方法值 `f := p.name` 生成绑定接收者的
  可调用值：值接收者在绑定时复制，`&S` 接收者共享原对象；调用 `f(args)` 按方法签名
  检查参数与返回类型，`println(f)` 输出 `<fn>`。`mut` 接收者的方法值会报错，避免写出
  无法反映修改的假绑定；`&S` 接收者的方法值要求接收者根变量可变。同名多签名重载仍
  未实现；自动 `str/new/del` 可被同名显式方法覆盖。
- 结构体比较：不支持 `==` / `!=` / `<` / `<=` / `>` / `>=`，编译期报
  `struct ... does not support ... comparison`，需要逐字段比较。
- 结构体声明检查重复结构体名和重复字段名；字面量重复字段在语义阶段报错，不再静默覆盖。
- 结构体字段修饰：字段默认私有且不可变；`mut:` 块声明私有可变字段，`pub:` 块声明
  公有只读字段，`pub mut:` 块声明公有可变字段；也可内联写作 `mut b int`、`pub c int`、
  `pub mut d int`。同一模块内可读写私有字段；跨模块读私有字段报
  `field ... is private to module ...`，写 `pub` 只读字段报
  `cannot assign to immutable field ...`，`pub mut` 字段可写。结构体字面量可按字段名
  初始化任意字段，赋值才受可变性检查约束。未实现 `__global` 字段。
- 结构体嵌入：单独占一行的裸类型名（如 `Person`）是匿名字段，存储为名为 `Person`
  的普通字段；`u.name` 在 `User` 没有直接 `name` 时递归进入嵌入字段，生成
  `u.Person.name`。嵌入字段同样受上面的可见性/可变性约束，字面量仍写作
  `Person: Person{...}`，不会把 `name:` 自动展开进外层字面量。方法提升支持值、`mut`
  与 `&S` 接收者：`u.label()` 会在嵌入路径上找到 `Person.label()`；`mut`/`&S` 提升
  要求根变量和路径字段均可变。`&T` 嵌入、嵌入环、嵌入非 struct 类型在解析或语义阶段
  报错；普通值递归字段（如 `next Node`）仍按指针链处理，不当作嵌入。
- 接口：`interface Speaker { speak() string }` 声明方法集合；`mut s Speaker = Dog{}`
  把实现该集合的结构体赋给接口（也支持显式 `s Speaker = Dog{}`、函数参数和返回值）。
  实参必须为值接收者、非 `mut`/非 `&S`，且方法名、参数类型和返回类型完全一致；
  接口方法调用在生成 C 时按运行期结构体标签分派到具体方法，未实现或未初始化直接报编译
  错误。首批限制：接口方法只能用值接收者；接口暂不支持作为结构体字段、数组元素或 map
  值的静态类型；不支持接口到具体类型的下转。
- sum type：`type Expr = Num | Add` 声明成员（struct、enum 或内建标量），构造写作
  `Expr(Num{7})`，赋值/传参/返回/字段/容器初始化可省略包装（`e = Num{9}`）。`is` 返回
  `bool`；`as` 在运行期校验成员，取错成员以非零码退出。`match` 分支写成员名并自动收窄，
  成员穷尽即可省 `else`，缺失成员在编译期报 `match: sum type ... is not exhaustive`。
  跨模块用 `pub type` 导出，调用方模式写 `shapes.Circle`。限制：成员不能是
  `?T`/`!T`/`&T`/`[]T`/`map`/固定数组；分支收窄只对裸变量主体生效（`t.first is Num`
  可判断，但分支内不能直接写 `t.first.v`）；sum 值打印为单行 `Name(...)`，与官方多行
  格式不同，conformance 只比较判定结果。
- 泛型函数：`fn max_of[T](a T, b T) T` 声明（旧写法 `fn max_of<T>` 也接受），调用可
  省略类型实参交给推断（`max_of(3, 7)`），也可显式写出（`max_of[int](10, 2)` 或
  `max_of<int>(10, 2)`）。推断按实参顺序做结构匹配，支持裸 `T`、`?T`/`!T`、`[]T`、
  `[N]T`、`map[K]V`；每个 `(函数, 类型实参)` 只编译一份特化函数（符号名如
  `max_of__int`、`first_or__arr_string`），泛型调泛型、返回 `?T`、字符串插值都可正常
  展开。`pub fn` 泛型可跨模块使用。
- 泛型结构体：`struct Pair[T] { a T b T }`，类型注解与字面量写 `Pair[int]` /
  `Pair[int]{a: 1, b: 2}`（也支持位置式 `Pair[int]{1, 2}` 与零值 `Pair[int]{}`），
  **只接受方括号**。与函数泛型共用单态化：按 `(base, targs)` 生成普通具体结构体
  （`Pair__int`、`Box__Pair__string`），每种组合只生成一次。泛型方法
  `fn (mut s Stack[T]) push(v T)` 随实例化展开，可用于 `[]T` 元素、`map[K]V` 值、
  嵌套泛型、返回值与跨模块 `pub struct`。限制：结构体打印为单行
  `Pair[int]{a: 1}`（官方多行）；泛型体内不能用类型参数做零值声明（`mut x T`）。
- 泛型约束用官方的编译期类型分派表达：官方 V 0.5.2 已移除 `[T: X]` 语法，改为
  `$if T is Type { ... } $else $if ... { ... } $else { ... }`。单态化时按绑定类型
  选中一个分支，其余分支直接丢弃，所以未选中分支里可以写只对该类型合法的运算符或方法
  （`add_twice[T]` 在 int 分支用 `+`、string 分支用拼接）。支持内建/复合类型、
  struct/enum 名字与 interface 实现匹配（`$if T is Shape`），也支持泛型结构体方法内
  与跨模块（模块内的 `$if T is Point` 自动限定成 `kit.Point`）。
- 函数值与闭包：函数类型写 `fn (int) int`（无返回写 `fn ()`），可作参数、返回值、
  结构体字段、数组元素与 `type IntFn = fn () int` 别名。具名函数可直接作值
  （`f := add`、跨模块 `f := shapes.double`），调用写 `f(2, 3)`，任意表达式都能做 callee
  （`fns[0](x)`、`h.op(x)`）。匿名函数 `fn (x int) int { return x * x }` 可直接声明、
  传参或立即调用；闭包用显式捕获列表 `fn [base] (x int) int { ... }`，捕获按值快照
  （建闭包后改原变量不影响闭包），嵌套闭包与返回闭包都可。`println(f)` 打印
  `fn (int, int) int`，与官方一致。限制：捕获结构体是浅拷贝；捕获环境不回收；
  隐式捕获列表（不写 `[...]`）与 `fn` 类型零值声明是本子集的超集（官方 V 分别报
  “must be explicitly listed as inherited variable” 与语法错误）。
- 多返回值：函数可声明多个返回类型 `fn divmod(a int, b int) (int, int)`，返回写
  `return a / b, a % b`，接收写 `q, r := divmod(7, 2)`；已有变量用 `q, r = divmod(9, 4)`
  重赋值，不需要的那一位写 `_`。C 后端用出参实现（`Value *r0, ...`），因此
  `defer` 与多返回值可以共存（返回值先求值，defer 先跑，再写出参）。限制：方法、
  泛型函数暂不支持多返回值；多返回值函数不能作函数值；`main` 不能多返回值。
- 参数默认值与可变参数：`fn greet(name string, greeting string = 'hi')` 省略尾部实参，
  默认值可以是常量或常量表达式；`fn sum(prefix string, xs ...int)` 在函数体内就是
  `[]int`，调用侧写 `sum('a', 1, 2)`，已有数组用 `sum('a', nums...)` 展开。方法同样
  支持（`fn (mut c Counter) add(delta int = 1)`）。限制：默认值必须尾随、不能引用其它
  参数；泛型函数/方法、`fn C.*`、接口方法与函数字面量不支持；带默认值或可变参数的
  函数不能当函数值；Legacy AOT 报 `msg_aot_params`。
- 诊断位置：语法与语义错误统一输出 `file:line:col: vc: error: ...`，模块加载错误回退到
  入口文件；未使用局部变量/未使用导入在 `--check` 和正常编译时输出
  `file:line:col: vc: warning: ...`。函数参数、方法接收者与 `or` 的 `err` 不告警。
- 自动结构体方法：每个 `struct` 无需声明即可使用 `.str()`、`.new()`、`.del()`；显式同名
  方法优先。`.str()` 在需要字符串的位置自动生效：`println/print/eprintln` 的结构体参数、
  `str(p)` / `string(p)`、带字符串操作数的 `+`、声明为 `string` 的函数/方法实参、返回
  `string` 的 `return`，以及写入 `string` 变量、字段、数组元素、map 键或 map 值的赋值
  （含结构体字面量的 `string` 字段）；`map[string]V` 的键查找与 `in`、`[]string` 的
  `.push()`、`read_file`/`write_file`/`append_file` 的字符串参数也按目标类型转换。输出
  `S{field: value, ...}`，嵌套结构体优先调用其显式 `str()`。数组、map 和结构体字段里的
  容器通过运行期 `sid → formatter` 分派表递归格式化，例如 `[P:Ann, S{...}]`、
  `{k: P:Ann}`；map 输出按键稳定排序（数值键按数值，其余按键的字符串表示），
  `for-in` 遍历也使用同一键序。隐式转换只使用
  值接收者、零参数且返回 `string` 的显式 `str()`，其他签名回退自动 helper；在显式
  `str()` 内把自身结构体转成字符串时也强制走自动 helper，避免递归。
  `.new()` 有显式版本时调用显式方法，否则生成字段全为零值的新实例；`.del()` 要求
  `mut` 接收者，把字段重置为零值，不释放底层 C 分配，也不递归清理嵌套对象。`.new()`、
  `.del()` 不会被隐式触发。

```v
mut m := {'a': 1, 'b': 2}
m['c'] = 3
m.delete('b')
println(m.keys())      // [a, c]
println(m.values())    // [1, 3]

mut a := []int{}
a << 3
a << 1
a.sort()
b := a.sorted()

mut fixed := [3]int{}
fixed[1] = 7
println(1 << 3)

s := a[0..2]
for i, x in s {
	println(i)
	println(x)
}

name := 'world'
println('hello $name')
println('sum=${3 + 4}')
println('  pad  '.trim_space().to_upper())

interface Speaker {
	speak() string
}

struct Dog {
	name string
}

fn (d Dog) speak() string {
	return d.name
}

mut s Speaker = Dog{name: 'dog'}
println(s.speak())      // dog
```

语义约定写在 [docs/status.md](docs/status.md)：切片是副本；map 的 `println` / `str`
输出、`for-in` 遍历以及 `keys()` / `values()` 都使用同一稳定键序，但遍历期间仍不要
修改 map。缺失 map 键返回该 map 首次写入值类型的零值。

模块项目的最小示例在 `examples/multi_file/`：

```v
// main.v
module main
import greet
import shapes

fn main() {
	println(greet.hello("V"))
	s := shapes.Rect{ w: 3, h: 4 }
	println(s.area())
}
```

```sh
./vcc.sh examples/multi_file/main.v -o bin/modules-demo
./bin/modules-demo
# hello, V
# 12
```

`import foo.bar` 的默认别名是最后一段 `bar`；调用写 `bar.fn()`。只有已导入的别名
才会把 `alias.member(` 解析为模块调用，因此不会劫持普通 `obj.method()`。模块函数、
结构体字面量、限定类型（`[]foo.Point`）、结构体方法、自动 `.str()`、`foo.CONST`、
`foo.Type` 与 `foo.Color.member` 都可跨模块使用。当前 `pub` 控制跨模块函数、结构体、
常量、类型别名和 enum；字段与方法仍随结构体可见。模块目录直接放在项目根下
（示例里的 `greet/`、`shapes/` 就与 `v.mod` 同级），不再有 `modules/` 这一层。
`v.mod` 依赖字段、增量编译和别名前向引用尚未实现。

## 平台支持

| 平台 | 解释器 | 默认 C/TCC | Legacy 汇编 AOT | 状态 |
|------|--------|------------|-----------------|------|
| Linux x86_64 | `bin/v001` 静态 ELF | `bin/hello`（TCC） | `bin/hello-asm` 静态 ELF | 完整构建并跑 182 项回归；C 后端 23/23；IR 7/7；C-only 272/272；模块 83/83；`make test` 全绿（TCC 0.9.28rc 与 gcc 13.3） |
| FreeBSD / OpenBSD / NetBSD x86_64 | `bin/v001-bsd` 静态 ELF | 未实测 | `bin/hello-bsd` 静态 ELF | 汇编 AOT 交叉链接通过，BSD 真机未跑 |
| macOS x86_64 | 实验性 Mach-O | 未实测 | 实验性 Mach-O | 文本转换与脚本已就位，未在 macOS 实测 |
| Windows x86_64 | `bin/v001.exe` PE32+ | `bin\hello.exe`（TCC 0.9.27；release 用 w64devkit GCC 15.2） | 不支持 | 解释器 20/20、功能 11/11、C 后端 23/23（TCC 与 GCC）、IR 7/7、C-only 272/272、模块 83/83（TCC 与 GCC）、conformance 19/19 |

BSD 使用 ELF + SysV 调用约定，与 Linux 的差异集中在 syscall 编号、`open` 标志和
错误返回约定；macOS 还额外涉及 Mach-O 段名、入口符号与链接参数。详细矩阵、
构建命令和未验证项见 [docs/platforms.md](docs/platforms.md)。

## Windows 解释器

同一套词法/语法/求值代码也能编成原生 `v001.exe`：`ld` 用 `-m i386pep` 直接产出 PE，
再由 `pewrap.py` 补一张只含 8 个 KERNEL32 函数的导入表。

```sh
./build_win.sh                 # 在 Linux/WSL 上交叉构建
# 产物 bin/v001.exe，约 42 KB，无 CRT、无 libc
bin\v001.exe examples\hello.v
```

Windows 上跑完整回归：

```powershell
pwsh -File tests\run_win_tests.ps1     # 20/20
pwsh -File tests\run_win_feature_tests.ps1  # 11/11
```

## 运行

```sh
./bin/v001 examples/basics/hello.v
./bin/v001 examples/basics/fib.v
./bin/v001 examples/basics/hello.v --tokens   # 打印 token 流
./bin/v001 examples/basics/hello.v --ast      # 打印后缀 AST 轨迹（里程碑 3 基准）
```

退出码：`0` 正常结束，`2` 运行期/语法错误（诊断信息输出到 stderr），
用户代码 `exit(n)` 原样返回 `n`。

## Legacy：零 libc 汇编 AOT（`vcc-asm.sh`）

默认 C 后端之外的保留路径。`vlib/compiler/vcc-asm.sh <src.v> <out>` 会调用
`vlib/compiler/vc.py` 把源码降成 GAS 汇编，再用 `as` + `ld` 链接
`vlib/compiler/rt_posix.inc`（由 `rt_linux.s` / `rt_bsd.s` / `rt_darwin.s` 配置）
与 `data.s`（手写、无 libc 的运行时），得到只走系统调用的静态可执行文件。
BSD/macOS 用 `V001_TARGET` 选择目标：

```sh
V001_TARGET=bsd vlib/compiler/vcc-asm.sh examples/basics/hello.v bin/hello-bsd
# macOS 需在真实 macOS 上先 ./build_macos.sh
```

```sh
vlib/compiler/vcc-asm.sh examples/basics/fib.v bin/fib
./bin/fib              # fib(0)..fib(10)，无需源文件，无需解释器
ldd bin/fib            # not a dynamic executable
```

这条路径保留的是“零依赖、极小体积”的项目特色；新功能和全栈库优先走 C 后端。

AOT 覆盖的范围与解释器基本一致：函数（最多 3 个参数）、递归、`mut` 不可变检查、
`if/else`、`for`、`break/continue`、`println/print/str/exit`、字符串拼接与比较、
`.len`、动态数组、结构体（静态布局、字段读写、嵌套）、`write_file/append_file`。
区别主要有三点：

- 不可变变量在**编译期**就报 `cannot assign to immutable variable`；
- 运行期类型错误统一报 `type mismatch`（解释器会区分 `condition must be bool` 等）。
- `sdump()` 只有解释器有，AOT 不生成 schema 表；结构体字段偏移在编译期就算好。

实现说明：`vlib/compiler/vc.py` 是构建工具（Python 3，只生成 `.s`，不参与运行），
生成的代码用 `(tag,data)` 值模型、每个函数 2048 字节栈帧（64 局部槽 + 64 临时槽），
函数参数走 `rdi/rsi`、`rdx/rcx`、`r8/r9` 寄存器对，返回值在 `rax/rdx`。

## C 后端实现说明

`vtcc.py` 不另写解析器：它直接消费 `vc.py` 的 `lex()` / `Parser`，把同一 AST 降成
单文件 C99。运行时使用 `Value { tag; union { i; f; p } }`、`Arr`、`char*` 和
`S_<id>` 结构体；`println/print/eprintln` 在 Windows 上传 `Value[]` 数组，避开
TinyCC 0.9.27 的 x64 结构体 varargs 缺口。

后端级入口仍然保留，便于调试生成代码：

```sh
TCC=/path/to/tcc vlib/compiler/vcc_tcc.sh examples/basics/hello.v bin/hello-tcc
python3 vlib/compiler/vtcc.py examples/basics/hello.v -o bin/hello.c   # 只生成 C
python3 vlib/compiler/vtcc.py bin/opt-demo.v -o bin/opt-demo.c --stats    # IR 统计
python3 vlib/compiler/vtcc.py bin/opt-demo.v -o bin/opt-demo.c --no-opt   # 关闭 IR
```

```powershell
$env:TCC = 'D:\vlang\third\tcc\tcc.exe'
.\vlib\compiler\vcc_tcc.ps1 examples\hello.v bin\hello-tcc.exe
```

验证：Linux TinyCC 0.9.28rc、Windows TinyCC 0.9.27、Linux gcc 13.3 与 Windows
w64devkit GCC 15.2 各 23/23；Windows 解释器 20/20、功能 11/11；IR 优化专项
7/7（Linux 与 Windows，TCC/GCC）；C-only 专项 310 通过、4 跳过（Windows TCC 与 GCC 同结果；跳过的是缺 sqlite3 库与 UDP 入站被丢两项，用例自打印 `SKIP:`，`net` 组用 `VLANG_TEST_HOST` 连局域网地址复跑）、模块专项 83/83 在四条
工具链上均全绿；官方 conformance 19/19（Windows 实时差分，Linux golden-only）；
Linux AOT 25/25，两侧基础 `make test` 全绿；`selfhost/lex.v` 用本子集重写的词法器
对拍 Python 版，全仓库 445 个 `.v` 的 token 流逐行一致（`make test-lexer`）；
`selfhost/parse.v` 重写的语法分析器对拍 Python 版 AST 树，同一批 445 个文件里
420 个逐行一致、25 个诊断夹具两侧同时拒绝（`make test-ast`）；`selfhost/codegen.v`
重写的 C 生成器与 `vtcc.py --no-opt` 的产物逐字节比对，209 个文件全部一致、0 差异、
0 个 unsupported（`make test-cgen`），并且 `selfhost/codegen.v` 生成的 C 与 Python 侧
产物完全相同，即 V 版生成器已能生成自己。`make test-selfhost` 再往下一层：用 Python
侧引导出 stage1，stage1 生成 stage2 并编译成 `bin/vlang`，stage2 再生成 stage3，
三段 C 逐字节相同（不动点，2026-12-10 验过），`bin/vlang` 对全语料的 202 个成功用例
产出与 `vtcc.py --no-opt` 完全一致，`hello`/`fib` 编出的可执行文件运行输出也一致；
这个自举出来的编译器已经是可用编译器：`bin/vlang hello.v` 一步出可执行文件
（`-o`/`-c`/`-k`/`--cc`/`--cc-opt`，产物与 `vcc.py` 路径字节数相同），`make test-compile` 37 项看住
它的命令行契约；
`make test-size` 把 `hello`/`fib` 的可执行文件体积记进 `tests/size_baseline.json`
（Windows TCC：22,016 / 25,600 字节），超基线 2% 或超硬上限即红。C/TCC、`sem`、`modules`、`viropt` 与 Legacy AOT 共用
`vlib/compiler/front.py` 的 lexer/parser；解释器与 `vgen` 仍冻结在共享子集。
限制（无 GC、模块仅 C/TCC 首版、无同名重载、接口方法仅值接收者、方法值仅支持非 `mut` 接收者、
结构体不支持 `==` 比较需逐字段比较）和 P2 对齐见 [docs/tcc-backend.md](docs/tcc-backend.md)。

## 支持的语法（V 语言最小可用子集）

| 类别 | 形式 |
|------|------|
| 函数 | `fn name(a int, b int) int { ... }`（参数/返回类型仅为兼容语法，被跳过）；泛型 `fn name[T](a T) T { ... }`，调用写 `name[int](...)` 或交给推断 |
| 多返回值 | `fn f(a int) (int, string)`、`return 1, "a"`、`x, s := f(1)`、`x, s = f(1)`、`_` 丢弃位（C/TCC 后端） |
| 裸内存与 `unsafe` | `voidptr` 作变量/参数/字段类型；`unsafe { ... }` 块（语句或表达式）内 `voidptr(expr)` 与 `i64(p)` 互转，块外报错；`import runtime` 提供 `alloc`/`free`/`stats`/`use_arena`/`drop_arena`/`arena_bytes`/`load_i64`/`store_i64`/`load_u8`/`store_u8`/`copy`/`str_ptr`（C/TCC 后端） |
| 泛型结构体 | `struct Pair[T] { a T }`，标注/字面量 `Pair[int]`、`Pair[int]{a: 1}`、`Pair[int]{}`，方法 `fn (p Pair[T]) first() T`；只支持 `[]` |
| 函数值与闭包 | 类型 `fn (int) int`（参数/返回/结构体字段/数组元素/`type IntFn = fn () int`）；具名函数作值 `f := add`、任意 callee `fns[0](x)` / `h.op(x)` / `(fn () int {...})()`；匿名函数 `fn (x int) int {...}`、`fn ()`；显式捕获 `fn [a, b] (x int) int {...}`（按值快照），不写列表为超集隐式捕获 |
| 泛型约束 | 官方语法 `$if T is Type { } $else $if ... { } $else { }`，单态化时按绑定类型裁剪分支（`[T: X]` 已被官方 0.5.2 移除） |
| 声明 | `const NAME = expr`、`const ( A = 1 B = 2 )`；`type Name = Existing`；`type Name = A \| B`（sum type）；`enum Name { a, b = 5, c }`，可加 `pub` 跨模块导出 |
| 变量 | `x = expr`（**声明为不可变**，重复赋值报错）、`mut x = expr`（可变）、`x := expr`（不可变，兼容写法）、`mut x := expr`（可变）、`x i8` / `mut x i8`（无初值声明，按类型取零值）、`x++` / `x--`（仅可变变量） |
| 条件 | `if cond { } else { }`，V 风格**不带括号**，单语句分支也接受 |
| 分支 | `match x { 1, 2 { } 3...5 { } else { } }`；语句与表达式两种形式，enum 与 sum type 分支可省略 `else` 但必须穷尽；sum type 分支按成员自动收窄，可写 `mod.Member` |
| 循环 | `for cond { }`（while 形式）、`for init; cond; post { }` |
| 跳转 | `break`、`continue`、`return expr` |
| 内建 | `println(...)`（空格分隔）、`print(...)`、`eprintln(s)`、`str(x)`、`exit(code)`、`argc()`、`arg(n)`、`s.len`、类型转换 `i8()/i16()/i32()/i64()/u8()/u16()/u32()/u64()/f32()/f64()/int()/byte()/rune()/bool()/string()` |
| 运算 | `+ - * / %`、`== != < <= > >=`、`&& ||`（短路）、一元 `- !` |
| 字面量 | 十进制与 `0x` 十六进制整数、`1.5` 形式浮点字面量、单/双引号字符串（`\n \t \r \0 \\` 转义）、原始字符串 `r'...'` / `r"..."` |
| 其他 | `//` 行注释 |

`+` 在两侧都是字符串时做拼接；`==` / `!=` 支持字符串比较。

## 示例

| 文件 | 演示内容 |
|------|----------|
| `examples/basics/hello.v` | 最小程序 |
| `examples/basics/fib.v` | 递归、字符串拼接、`str()`、`for` |
| `examples/basics/t1.v` | 双参数函数调用 |
| `examples/basics/t2.v` | 字符串拼接与 `.len` |
| `examples/basics/t3.v` | `for` + `i++` |
| `examples/basics/fizzbuzz.v` | 嵌套 `if/else`、取模 |
| `examples/basics/strings.v` | 字符串比较、转义、`.len` |
| `examples/basics/loopctl.v` | `break` / `continue` |
| `examples/basics/decl.v` | `x = 3` 不可变声明、`mut z = 10` 可变并自增 |
| `bin/aot/*` | 上面各示例的 AOT 版本，可直接脱离源文件运行 |
| `examples/basics/exit42.v` | `exit(42)` 进程状态码 |
| `examples/features/declarations.v` | `const` 分组、`type` 别名、`enum` 打印/`str`/`int` 与零值 |
| `examples/features/match_basics.v` | `match` 语句/表达式、多值与范围、enum 穷尽分支 |
| `examples/advanced/for_c.v` | 三段式 `for`、`break` / `continue`、嵌套循环 |
| `examples/advanced/multi_index.v` | 多维数组读写与 `a[i][j] = v` |
| `examples/advanced/args.v` | `argc()` / `arg(n)` 的统一参数语义 |
| `examples/advanced/string_ops.v` | 字符串比较、拼接、转义与 `eprintln` |

## 目录结构

```
vlib/compiler/v001.inc  全部常量：token 种类、关键字、节点种类、结构尺寸、值标签
vlib/compiler/data.s    .bss 全局状态与四块缓冲区（token / AST / 函数表 / 堆）
vlib/compiler/rt.s          运行时公共部分：bump 分配、字符串、动态数组、结构体对象
vlib/compiler/messages.inc  面向用户的诊断文本（汇编运行时、AOT vc.py、C-only sem.py/vtcc.py）
vlib/compiler/crt/messages.h C 运行时 v_die() 的 VMSG_* 诊断文本
vlib/compiler/rt_posix.inc  共享 POSIX 文件/输出/退出实现（Linux、BSD、Darwin 复用）
vlib/compiler/rt_linux.s    Linux 配置：syscall 编号、open 标志、test/js 错误判定
vlib/compiler/rt_bsd.s      BSD 配置：3/4/5/6/1、1537/521、jc 错误判定
vlib/compiler/rt_darwin.s   Darwin 配置：0x200000x、BSD open 标志、jc
vlib/compiler/rt_win.s      Windows 平台层：KERNEL32 包装（含 CreateFileA/SetFilePointerEx）
vlib/compiler/pewrap.py     给 PE 注入 KERNEL32 导入表
vlib/compiler/winapi.txt    导入函数清单（顺序即 .winimp 槽位顺序）
vlib/compiler/lexer.s   词法分析（lex_all、dump_tokens）
vlib/compiler/parser.s  递归下降解析器 → AST
vlib/compiler/eval.s    求值器：表达式、语句、函数调用、栈帧、数组/结构体/文件 IO
vlib/compiler/structs.s 结构体 schema 表：查找、字段查找、sdump
vlib/compiler/main.s    公共驱动 run_source：读文件 → lex → parse → 调用 main
vlib/compiler/start_linux.s  Linux 入口：argv 解析
vlib/compiler/start_bsd.s    BSD 入口：复用 start_linux.s 的启动栈解析
vlib/compiler/start_darwin.s macOS 入口：Mach-O 段名、`_start`、同一套 argv 解析
vlib/compiler/start_win.s    Windows 入口：GetCommandLineA → argv[]、--tokens/--ast
vlib/compiler/machofix.py    Mach-O 转换：展开 include、改写段名、删除 GNU-stack note
build_bsd.sh    BSD 交叉构建（Linux 上 as/ld 即可）
build_macos.sh  macOS 构建（需真实 macOS 的 clang/ld）
vlib/compiler/vc.py     Legacy AOT 代码生成器（AST → GAS 汇编）
vlib/compiler/vcc.py    默认编译驱动（TCC/C，--release 优化，--asm 回退）
vlib/compiler/vtcc.py   C99 后端（复用 vc.py 的 lex/Parser）
vlib/compiler/modules.py 模块发现、v.mod、递归加载、循环检测、限定名解析与 AST 合并
vlib/compiler/viropt.py 表达式三地址 IR + 语句级常量传播/死分支/不可达删除
vlib/compiler/crt/funcs.c  C 运行时（生成 C 以 `#include "funcs.c"` 引入）
vlib/math/os/strings/arrays  最小标准库（首批 API，FFI/内建/纯 V 组合）
vlib/runtime/sync/thread     分配器钩子（arena、加锁）、锁与线程
vlib/README.md   标准库 API、约束与新增模块流程
vcc.sh          默认 POSIX 入口，转调 vlib/compiler/vcc.py
vcc.ps1         默认 PowerShell 入口（-Src/-Out/-Release/-Cc/-Asm/-KeepC/-ShowCommands）
vcc.cmd         默认 Windows GNU 风格入口（-o / --release）
scripts/setup_tools.py 工具链下载/安装（TCC 0.9.27、pygcc w64devkit GCC 15.2；--check 离线）
third/          本地工具链（不入库）：tcc/、pygcc/、w64devkit/
vlib/compiler/vcc-asm.sh Legacy AOT 编译脚本（.v → 独立 ELF）
vlib/compiler/debug/    定位汇编 bug 的小工具（dbg1.s、segv.s）
bin/            可执行文件：v001（历史产物名，Linux）、v001-bsd、v001.exe、vgen、C/AOT 产物、bin/obj* 中间文件
tests/          回归测试，按类型分组：
                language/basics/（核心语法与成功用例）、language/diagnostics/（解释器诊断）
                features/（数组/结构体/文件 IO/类型）、c_only/{arrays,containers,strings,
                declarations,control_flow,methods,diagnostics}/、modules/<case>/、ir/、negative/
examples/       示例按用途分组：basics/、features/、advanced/、compiler/，
                multi_file/ 是需要多个文件的模块项目（v.mod 项目根）
docs/           DESIGN.md、v-basic.md、types.md、platforms.md、i18n.md（消息目录/翻译）、
                stdlib.md（标准库公开 API 与示例）
```

## 自举进度

- 里程碑 1（补语言能力）：已完成字符串下标 `s[i]`、`argc()`/`arg(n)`、
  `read_file(path)`、`chr(n)`、动态数组（字面量/.len/下标/push/下标赋值）、
  结构体（C 布局、命名初始化、字段读写、嵌套）、文件写入
  `write_file`/`append_file`、Windows argv；AOT 后端也补上了数组/结构体/文件 IO。
  `map`、数组增强、切片、`for-in`、结构体方法、模块系统目前是 C-only 阶段，旧端未实现。
- 里程碑 2（V 写词法器）：`examples/compiler/vlex.v` 用纯 V 实现与汇编版一致的词法规则，
  `tests/compare_tokens.sh` 对 `examples/basics`、`examples/features`、
  `examples/compiler` 与 `tests/language` 下的全部源码逐字节比对 `--tokens` 输出（当前 35 个文件全部一致）。
- 词法器已能通过 Legacy AOT 编译：`./vlib/compiler/vcc-asm.sh examples/compiler/vlex.v bin/vlex`。
- 里程碑 3（V 写语法器）：`examples/compiler/vparse.v` 输出与汇编 `--ast` 逐字节一致，
  `tests/compare_ast.sh` 当前 31 个文件全部通过。
- 里程碑 4/5（数组、结构体、文件 IO、Windows argv）：解释器与 Python AOT
  都已覆盖；AOT 23/23、Windows 功能回归 11/11、C/TCC 23/23、IR 7/7、C-only 272/272、模块 83/83。
  共享前端 `front.py` 统一了 lexer/parser/AST；`vc.py` 只保留 Legacy AOT 代码生成。
- 里程碑 6（V 写代码生成器）：`examples/compiler/vgen.v` 直接读源码生成 GAS 汇编，
  链接现有零 libc 运行时即可运行；`tests/run_vgen_tests.sh` 21 个源码用例全部
  与解释器一致。自举达到不动点：`vgen -> vgen2 -> vgen3` 的汇编逐字节相同，
  `vgen3` 能编译 `hello.v`。构建目标为 `make vgen`。`vgen` 的诊断文案也从
  `vlib/compiler/messages.inc` 读取，可用 `--messages <目录>` 选择翻译版本。
- 类型传播：字符串函数参数、函数返回值类型会进入 `vgen` 的类型表；未知类型
  的 `x[i]`/`.len` 在运行期按 tag 分派。示例见 `examples/features/string_fn.v`。

## 测试

```sh
make test        # 解释器 20 + AOT 25 + token 35 + AST 31 + 功能 11 + 负例 9 + vgen 24 + 平台 6 + 消息 12 + 版本 4 + 模块查找 5 = 182
make test-tcc    # C/TCC 23 项（需要 tcc；TCC=gcc 可先用 gcc 验证生成 C）
make test-ir     # IR 优化 7 项（6 个语义用例 + --no-opt 一致性；需要 tcc）
make test-c-only # C-only 314 项（93 个成功用例 × 优化开关 + 128 个诊断用例；缺平台库或本机丢 UDP 入站时记跳过）
make test-modules # 模块 83 项（32 个成功用例 × 优化开关 + 19 个加载/可见性诊断）
make test-conformance # 官方 V 0.5.2 对照 19 例（--golden-only 供无官方 V 的 CI）
make test-lexer  # 词法器差分：全仓库 428 个 .v 的 token 流与 Python 侧一致
make test-ast    # AST 差分：420 个 .v 的语法树一致，25 个诊断夹具两侧同时拒绝
make test-cgen   # C 生成器差分：209 个 .v 与 vtcc.py --no-opt 逐字节一致
make test-selfhost # 自举：三阶段不动点 + 用 bin/vlang 重跑 202 个语料（约 3 分钟）
make test-compile  # 自举件的命令行：一步出 exe、-o/-c/-k、C 与裁剪 funcs.c 对拍 37 项
make test-size   # 产物体积门禁：hello/fib 对比 tests/size_baseline.json
make test-safety # 安全基线 6 项：越界/切片/除零报错退出码 2，整数 64 位回绕、map 缺键读 0
make test-vcmd   # v new / v run / v build 15 项（脚手架、错误路径、真实起服务探活）
make bench-http  # HTTP 压测：board release、8 并发、2000 请求（见 docs/perf.md）
make soak        # 60 秒 soak：失败率与常驻内存增长（24h 用 tests/soak_http.py --duration 86400）
pwsh -File build_win.ps1   # Windows 本机自举 bin\v001.exe
./build_win.sh   # POSIX 上交叉构建 bin/v001.exe
./tests/run_tests.sh
./tests/run_aot_tests.sh
./tests/run_negative_tests.sh   # stderr 通道 / vgen 容量上限
./tests/run_platform_tests.sh   # BSD 静态 ELF、BSD syscall、Mach-O 转换
./tests/run_message_tests.sh    # 诊断目录单一来源、未闭合字符串精确文本
```

C/TCC 后端在 Windows 上单独跑：

```powershell
pwsh -File tests\run_tcc_tests.ps1
# 23 passed；默认使用 third\tcc\tcc.exe

python tests\run_ir_tests.py
# 7 passed；IR 统计逐项断言，并用 --no-opt 做输出一致性对照

python tests\run_c_only_tests.py
# 166 passed；43 个成功用例 × 优化开关 + 80 个诊断/告警用例

python tests\run_module_tests.py
# 49 passed；16 个成功用例 × 优化开关 + 17 个模块诊断
python tests\run_module_tests.py --cc gcc
# 49 passed；w64devkit GCC 15.2

python tests\run_version_tests.py
# 4 passed；vlang -v / --version、vcc -v 与多余参数拒绝

python tests\run_module_lookup_tests.py
# 5 passed；vlib、当前目录、项目根优先级与 modules/ 兼容回退

python tests\run_benchmarks.py
# TCC 与 GCC 的编译耗时、fib/字符串/数组/map 运行时间、产物体积
```

解释器 20 个用例覆盖正常路径与 `undefined variable / undefined function / syntax error /
division by zero / condition must be bool / cannot assign to immutable variable /
break outside loop` 七类错误，逐字节比对 stdout 与退出码。Windows 同一套用例
另外走 `pwsh -File tests\run_win_tests.ps1`。

数组、结构体、文件 IO 与 Windows argv 的手工验证：

```sh
# Linux
./bin/v001 /tmp/ar2.v      # 50/100 元素扩容、字符串数组、嵌套下标
./bin/v001 /tmp/sn.v       # 嵌套结构体、字段写、sdump
./bin/v001 /tmp/fi.v       # write_file + append_file + read_file
./bin/v001 /tmp/as.v two   # argc()/arg(n)
```

## 限制

- 共享子集（解释器 / Legacy AOT / `vgen`）没有全局变量、闭包（函数值与闭包仅 C/TCC 后端）、模块（模块仅 C/TCC 首版，`map` 也仅在 C 后端）；浮点支持 `f32/f64` 的基本转换、算术与输出，尚无超越/科学函数。
- 共享子集数组只支持 `[]` 字面量、`.len`、下标读写、`.push`；类型化/固定数组、`<<`、
  切片与 `for x in arr` 仅在 C 后端可用。字符串插值（含 `$obj.field` 简写）与字符串
  方法同样仅 C 后端可用，旧端遇到会报不支持；原始字符串属于共享 lexer 的词法层，
  C/TCC 已验收，旧端未单独验收。
- 字符串方法按字节处理，不按字符/字素簇：`to_upper` / `to_lower` 只转换 ASCII，
  `split('')` 按字节切分，`substr` 的 `start` / `len` 是字节偏移；越界夹取。`.` 开头
  的链式调用可以继续接 `.len` 等方法。
- 结构体字段按 C 布局排列（无隐藏头），只支持命名初始化；没有位置初始化。结构体
  方法仅 C 后端支持，见 `docs/status.md`；共享子集仍不能把结构体作为函数参数/返回值，
  C-only 仅在目标类型为 `string` 时允许并自动调用 `.str()`。
  字段支持标量、`[]T` 数组和嵌套结构体。
- 文件 IO 只有整文件 `read_file`、`write_file`、`append_file`；没有逐行读写、没有目录操作。
- Windows argv 已合成完整 `argv[]`：解释器里 `arg(0)` 是 exe，`arg(1)` 是源文件，`arg(2)` 起是用户参数。
- C 后端产物的 `argv` 与 V 一致（v0.4.0 起）：`arg(0)` 是 exe，`arg(1)` 起就是用户参数，
  不再把源文件路径塞进 `argv[1]`；`os.args()` 在两种路径下都是 `[exe, 参数...]`。
- Windows 路径建议用 `/`，因为字符串里的 `\t`、`\n` 会按转义处理。
- `x = 3` 在名字未定义时声明一个**不可变**变量；想后续修改必须写 `mut x = 3`。同名重复赋值会报 `cannot assign to immutable variable`。
- 函数参数默认不可变（与 V 一致），`a = 1` 会报错；需要修改时先 `mut t = a`。
- 函数参数超过 8 个不支持；每层调用占 3856 字节栈，实测递归约 1900 层后栈溢出（无检测，直接 SIGSEGV）。
- 单文件源码上限 1 MiB；token 上限 8192；AST 节点上限 16384；堆 32 MiB。
- 解释器有 Linux ELF、BSD ELF（交叉链接）、Windows PE 与实验性 macOS Mach-O 构建；
  AOT/vgen 在 Linux 与 BSD 上可用，macOS AOT 需真实 macOS 链接且未实测。
- macOS 依赖 raw syscall（`0x200000x`），Apple 不保证该 ABI 跨系统版本稳定；
  Apple Silicon 需 Rosetta 2，原生 arm64/iOS 未支持。

诊断消息目录与国际化见 [docs/i18n.md](docs/i18n.md)。
标准库各模块的公开 API、语义坑与可跑用例见 [docs/stdlib.md](docs/stdlib.md)。

语法说明见 [docs/v-basic.md](docs/v-basic.md)，实现细节见 [docs/DESIGN.md](docs/DESIGN.md)，
平台矩阵与验证边界见 [docs/platforms.md](docs/platforms.md)。

## 许可

本项目采用 [MIT License](LICENSE)。Copyright (c) 2026 VioceWang。






