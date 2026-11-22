# vlang — V 语言的纯汇编实现（当前开发版 v0.1.8）

用 **GNU as（Intel 语法）** 手写的一套 **不依赖 libc** 的 x86-64 运行时：Linux 为静态 ELF，Windows 为 PE32+，并由同一套 POSIX 运行时派生出 BSD 与 macOS 实验性目标，
实现 V 语言的最小可用子集。当前开发版本为 **v0.1.8**，文档随每次发布更新，不使用固定的早期版本号描述项目。
它不是一个把 V 编译成机器码的编译器，而是一个 **tree-walking 解释器**：读源码 → 词法 → 递归下降建 AST → 遍历执行。

整个二进制只用 `write / read / open / close / exit` 五个系统调用，
没有 `printf`、没有 `malloc`、没有 `crt0`，入口是 `_start`，用 `ld` 直接链接。

> 项目名是 **vlang**。解释器产物沿用历史文件名 `bin/v001` / `bin/v001.exe` / `bin/v001-bsd`；这些是构建产物名，不是项目名，改名工作单独跟踪。

## 设计原则：One Policy Principle

V 语言强调“同一件事只有一种做法”（there's only one way of doing things）。vlang 把这一原则称为 **One Policy Principle（唯一做法原则）**，并把它落成三条硬约束：

- **一种语义**：同一段 V 代码在解释器、AOT `vc.py`、`vgen` 三端必须得到相同结果，不允许某一端有特例。
- **一种写法**：文档只记录已实现且推荐的一种写法，不并列“等价但不同”的备选写法。
- **一套基线**：任何语义变更必须三端同时实现，并通过同一组回归；新增能力先确定唯一行为，再写代码和测试。

## 构建

```sh
./build.sh            # 只需要 as + ld
# 或
make                  # 等价，另外提供 make test / make run / make tokens
```

产物：`bin/v001`（约 50 KB 的静态 ELF，历史产物名）——这是**解释器**，运行时需要 `.v` 源文件。

如果要把某个程序编译成**独立可执行文件**（不依赖解释器、不依赖 libc）：

```sh
vlib/compiler/vcc.sh examples/hello.v bin/hello   # 产物约 15 KB
./bin/hello
```

`bin/hello` 是静态 ELF（`ldd` 显示 `not a dynamic executable`），把 `.v` 和
`bin/v001` 都删掉也能照常运行。

## 平台支持

| 平台 | 解释器 | AOT | 状态 |
|------|--------|-----|------|
| Linux x86_64 | `bin/v001` 静态 ELF | `bin/hello` 静态 ELF | 完整构建并跑 170 项回归 |
| FreeBSD / OpenBSD / NetBSD x86_64 | `bin/v001-bsd` 静态 ELF | `bin/hello-bsd` 静态 ELF | Linux 上交叉汇编/链接通过，尚未在 BSD 真机运行 |
| macOS x86_64 | 实验性 Mach-O | 实验性 Mach-O | 文本转换与脚本已就位，本仓库未在 macOS 上实测 |
| Windows x86_64 | `bin/v001.exe` PE32+ | 不支持 | 解释器 20/20、功能 11/11 通过 |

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
pwsh -File tests\run_win_feature_tests.ps1  # 9/9
```

## 运行

```sh
./bin/v001 examples/hello.v
./bin/v001 examples/fib.v
./bin/v001 examples/hello.v --tokens   # 打印 token 流
./bin/v001 examples/hello.v --ast      # 打印后缀 AST 轨迹（里程碑 3 基准）
```

退出码：`0` 正常结束，`2` 运行期/语法错误（诊断信息输出到 stderr），
用户代码 `exit(n)` 原样返回 `n`。

## 编译成独立可执行文件（AOT）

`vlib/compiler/vcc.sh <src.v> <out>` 会调用 `vlib/compiler/vc.py` 把源码降成 GAS 汇编，
再用 `as` + `ld` 链接 `vlib/compiler/rt_posix.inc`（由 `rt_linux.s` / `rt_bsd.s` /
`rt_darwin.s` 配置）与 `data.s`（手写、无 libc 的运行时），得到只走系统调用的静态可执行文件。
BSD/macOS 用 `V001_TARGET` 选择目标：

```sh
V001_TARGET=bsd vlib/compiler/vcc.sh examples/hello.v bin/hello-bsd
# macOS 需在真实 macOS 上先 ./build_macos.sh
```

```sh
vlib/compiler/vcc.sh examples/fib.v bin/fib
./bin/fib              # fib(0)..fib(10)，无需源文件，无需解释器
ldd bin/fib            # not a dynamic executable
```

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

## TCC / C 后端（实验）

除了零 libc 的汇编 AOT，仓库新增一条 **hosted C 后端**：复用 `vc.py` 的同一套
词法/语法前端，由 `vlib/compiler/vtcc.py` 生成单文件 C99，再交给 TinyCC / gcc
编译。它的目标不是替代汇编 AOT，而是为后续链接 libc、SQLite、TLS 等 C 库铺路。

```sh
# 需要 tcc 在 PATH，或设置 TCC=/path/to/tcc
TCC=/path/to/tcc vlib/compiler/vcc_tcc.sh examples/hello.v bin/hello-tcc
./bin/hello-tcc

# 只生成 C
python3 vlib/compiler/vtcc.py examples/hello.v -o bin/hello.c
```

```powershell
$env:TCC = 'C:\path\to\tcc.exe'
.\vlib\compiler\vcc_tcc.ps1 examples\hello.v bin\hello-tcc.exe
```

已在 Linux TinyCC 0.9.28rc、Windows TinyCC 0.9.27 与 gcc 11.4 上各验证 23 项
（22 个成功用例 + `argc/arg()`），全部与解释器一致。Windows 版 `tcc.exe` 放在
`third\tcc` 下，二进制不入库；限制、验证清单和 P2 对齐详见
[docs/tcc-backend.md](docs/tcc-backend.md)。

## 支持的语法（V 语言最小可用子集）

| 类别 | 形式 |
|------|------|
| 函数 | `fn name(a int, b int) int { ... }`（参数/返回类型仅为兼容语法，被跳过） |
| 变量 | `x = expr`（**声明为不可变**，重复赋值报错）、`mut x = expr`（可变）、`x := expr`（不可变，兼容写法）、`mut x := expr`（可变）、`x i8` / `mut x i8`（无初值声明，按类型取零值）、`x++` / `x--`（仅可变变量） |
| 条件 | `if cond { } else { }`，V 风格**不带括号**，单语句分支也接受 |
| 循环 | `for cond { }`（while 形式）、`for init; cond; post { }` |
| 跳转 | `break`、`continue`、`return expr` |
| 内建 | `println(...)`（空格分隔）、`print(...)`、`eprintln(s)`、`str(x)`、`exit(code)`、`argc()`、`arg(n)`、`s.len`、类型转换 `i8()/i16()/i32()/i64()/u8()/u16()/u32()/u64()/f32()/f64()/int()/byte()/rune()/bool()/string()` |
| 运算 | `+ - * / %`、`== != < <= > >=`、`&& ||`（短路）、一元 `- !` |
| 字面量 | 十进制与 `0x` 十六进制整数、`1.5` 形式浮点字面量、单/双引号字符串（`\n \t \r \0 \\` 转义） |
| 其他 | `//` 行注释 |

`+` 在两侧都是字符串时做拼接；`==` / `!=` 支持字符串比较。

## 示例

| 文件 | 演示内容 |
|------|----------|
| `examples/hello.v` | 最小程序 |
| `examples/fib.v` | 递归、字符串拼接、`str()`、`for` |
| `examples/t1.v` | 双参数函数调用 |
| `examples/t2.v` | 字符串拼接与 `.len` |
| `examples/t3.v` | `for` + `i++` |
| `examples/fizzbuzz.v` | 嵌套 `if/else`、取模 |
| `examples/strings.v` | 字符串比较、转义、`.len` |
| `examples/loopctl.v` | `break` / `continue` |
| `examples/decl.v` | `x = 3` 不可变声明、`mut z = 10` 可变并自增 |
| `bin/aot/*` | 上面各示例的 AOT 版本，可直接脱离源文件运行 |
| `examples/exit42.v` | `exit(42)` 进程状态码 |
| `examples/advanced/for_c.v` | 三段式 `for`、`break` / `continue`、嵌套循环 |
| `examples/advanced/multi_index.v` | 多维数组读写与 `a[i][j] = v` |
| `examples/advanced/args.v` | `argc()` / `arg(n)` 的统一参数语义 |
| `examples/advanced/string_ops.v` | 字符串比较、拼接、转义与 `eprintln` |

## 目录结构

```
vlib/compiler/v001.inc  全部常量：token 种类、关键字、节点种类、结构尺寸、值标签
vlib/compiler/data.s    .bss 全局状态与四块缓冲区（token / AST / 函数表 / 堆）
vlib/compiler/rt.s          运行时公共部分：bump 分配、字符串、动态数组、结构体对象
vlib/compiler/messages.inc  全部面向用户的诊断文本（汇编运行时 + AOT vc.py 共同读取）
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
vlib/compiler/vc.py     AOT 代码生成器（AST → GAS 汇编）
vlib/compiler/vcc.sh    AOT 编译脚本（.v → 独立 ELF）
vlib/compiler/debug/    定位汇编 bug 的小工具（dbg1.s、segv.s）
bin/            可执行文件：v001（历史产物名，Linux）、v001-bsd、v001.exe、vgen、AOT 产物、bin/obj* 中间文件
tests/          回归测试（20 解释器 + 23 AOT + 34 token + 31 AST + 9 功能 + 9 负例 + 22 vgen + 6 平台 + 12 消息）
docs/           DESIGN.md、v-basic.md、types.md、platforms.md、i18n.md（消息目录/翻译）
```

## 自举进度

- 里程碑 1（补语言能力）：已完成字符串下标 `s[i]`、`argc()`/`arg(n)`、
  `read_file(path)`、`chr(n)`、动态数组（字面量/.len/下标/push/下标赋值）、
  结构体（C 布局、命名初始化、字段读写、嵌套）、文件写入
  `write_file`/`append_file`、Windows argv；AOT 后端也补上了数组/结构体/文件 IO。
  切片、位运算仍未做。
- 里程碑 2（V 写词法器）：`examples/vlex.v` 用纯 V 实现与汇编版一致的词法规则，
  `tests/compare_tokens.sh` 对 `examples/*.v` 与 `tests/cases/*.v` 逐字节比对
  `--tokens` 输出（当前 34 个文件全部一致）。
- 词法器已能通过 AOT 编译：`./vlib/compiler/vcc.sh examples/vlex.v bin/vlex`。
- 里程碑 3（V 写语法器）：`examples/vparse.v` 输出与汇编 `--ast` 逐字节一致，
  `tests/compare_ast.sh` 当前 31 个文件全部通过。
- 里程碑 4/5（数组、结构体、文件 IO、Windows argv）：解释器与 Python AOT
  都已覆盖；AOT 23/23、功能回归 9/9。
- 里程碑 6（V 写代码生成器）：`examples/vgen.v` 直接读源码生成 GAS 汇编，
  链接现有零 libc 运行时即可运行；`tests/run_vgen_tests.sh` 21 个源码用例全部
  与解释器一致。自举达到不动点：`vgen -> vgen2 -> vgen3` 的汇编逐字节相同，
  `vgen3` 能编译 `hello.v`。构建目标为 `make vgen`。`vgen` 的诊断文案也从
  `vlib/compiler/messages.inc` 读取，可用 `--messages <目录>` 选择翻译版本。
- 类型传播：字符串函数参数、函数返回值类型会进入 `vgen` 的类型表；未知类型
  的 `x[i]`/`.len` 在运行期按 tag 分派。示例见 `examples/string_fn.v`。

## 测试

```sh
make test        # 解释器 20 + AOT 25 + token 34 + AST 31 + 功能 11 + 负例 9 + vgen 24 + 平台 6 + 消息 12 = 170
./build_win.sh   # 交叉构建 bin/v001.exe
./tests/run_tests.sh
./tests/run_aot_tests.sh
./tests/run_negative_tests.sh   # stderr 通道 / vgen 容量上限
./tests/run_platform_tests.sh   # BSD 静态 ELF、BSD syscall、Mach-O 转换
./tests/run_message_tests.sh    # 诊断目录单一来源、未闭合字符串精确文本
```

19 个用例覆盖正常路径与 `undefined variable / undefined function / syntax error /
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

- 没有全局变量、没有闭包、没有映射、没有模块；浮点支持 `f32/f64` 的基本转换、算术与输出，尚无超越/科学函数。
- 数组只支持 `[]` 字面量、`.len`、下标读写、`.push`；没有类型化字面量、`<<`、切片、
  `for x in arr`。
- 结构体字段按 C 布局排列（无隐藏头），只支持命名初始化；没有位置初始化、方法，
  也不能作为函数参数/返回值。字段支持标量、`[]T` 数组和嵌套结构体。
- 文件 IO 只有整文件 `read_file`、`write_file`、`append_file`；没有逐行读写、没有目录操作。
- Windows argv 已合成完整 `argv[]`：`arg(0)` 是 exe，`arg(1)` 是源文件，`arg(2)` 起是用户参数。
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

语法说明见 [docs/v-basic.md](docs/v-basic.md)，实现细节见 [docs/DESIGN.md](docs/DESIGN.md)，
平台矩阵与验证边界见 [docs/platforms.md](docs/platforms.md)。

## 许可

本项目采用 [MIT License](LICENSE)。Copyright (c) 2026 VioceWang。
