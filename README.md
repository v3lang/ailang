# v001 — V 语言 v0.0.1 的纯汇编实现

用 **GNU as（Intel 语法）** 手写的一套 **不依赖 libc** 的 Linux x86-64 静态 ELF，
实现 V 语言 v0.0.1 的最小可用子集。它不是一个把 V 编译成机器码的编译器，
而是一个 **tree-walking 解释器**：读源码 → 词法 → 递归下降建 AST → 遍历执行。

整个二进制只用 `write / read / open / close / exit` 五个系统调用，
没有 `printf`、没有 `malloc`、没有 `crt0`，入口是 `_start`，用 `ld` 直接链接。

## 构建

```sh
./build.sh            # 只需要 as + ld
# 或
make                  # 等价，另外提供 make test / make run / make tokens
```

产物：`bin/v001`（约 32 KB 的静态 ELF）——这是**解释器**，运行时需要 `.v` 源文件。

如果要把某个程序编译成**独立可执行文件**（不依赖解释器、不依赖 libc）：

```sh
vlib/compiler/vcc.sh examples/hello.v bin/hello   # 产物约 15 KB
./bin/hello
```

`bin/hello` 是静态 ELF（`ldd` 显示 `not a dynamic executable`），把 `.v` 和
`bin/v001` 都删掉也能照常运行。

## Windows 解释器

同一套词法/语法/求值代码也能编成原生 `v001.exe`：`ld` 用 `-m i386pep` 直接产出 PE，
再由 `pewrap.py` 补一张只含 7 个 KERNEL32 函数的导入表。

```sh
./build_win.sh                 # 在 Linux/WSL 上交叉构建
# 产物 bin/v001.exe，约 29 KB，无 CRT、无 libc
bin\v001.exe examples\hello.v
```

Windows 上跑完整回归：

```powershell
pwsh -File tests\run_win_tests.ps1     # 18/18
```

## 运行

```sh
./bin/v001 examples/hello.v
./bin/v001 examples/fib.v
./bin/v001 examples/hello.v --tokens   # 打印 token 流
./bin/v001 examples/hello.v --ast      # 打印后缀 AST 轨迹（里程碑 3 基准）
```

退出码：`0` 正常结束，`2` 运行期/语法错误（错误信息输出到 stdout），
用户代码 `exit(n)` 原样返回 `n`。

## 编译成独立可执行文件（AOT）

`vlib/compiler/vcc.sh <src.v> <out>` 会调用 `vlib/compiler/vc.py` 把源码降成 GAS 汇编，
再用 `as` + `ld` 链接 `vlib/compiler/rt.s` / `vlib/compiler/data.s`（手写、无 libc 的运行时），
得到只走系统调用的静态 ELF。

```sh
vlib/compiler/vcc.sh examples/fib.v bin/fib
./bin/fib              # fib(0)..fib(10)，无需源文件，无需 v001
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

## 支持的语法（v0.0.1 子集）

| 类别 | 形式 |
|------|------|
| 函数 | `fn name(a int, b int) int { ... }`（参数/返回类型仅为兼容语法，被跳过） |
| 变量 | `x = expr`（**声明为不可变**，重复赋值报错）、`mut x = expr`（可变）、`x := expr`（不可变，兼容写法）、`mut x := expr`（可变）、`x++` / `x--`（仅可变变量） |
| 条件 | `if cond { } else { }`，V 风格**不带括号**，单语句分支也接受 |
| 循环 | `for cond { }`（while 形式）、`for init; cond; post { }` |
| 跳转 | `break`、`continue`、`return expr` |
| 内建 | `println(...)`（空格分隔）、`print(...)`、`str(x)`、`exit(code)`、`s.len` |
| 运算 | `+ - * / %`、`== != < <= > >=`、`&& ||`（短路）、一元 `- !` |
| 字面量 | 十进制与 `0x` 十六进制整数、单/双引号字符串（`\n \t \r \0 \\` 转义） |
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

## 目录结构

```
vlib/compiler/v001.inc  全部常量：token 种类、关键字、节点种类、结构尺寸、值标签
vlib/compiler/data.s    .bss 全局状态与四块缓冲区（token / AST / 函数表 / 堆）
vlib/compiler/rt.s      运行时公共部分：bump 分配器、字符串、整数转字符串、错误输出
vlib/compiler/rt.s          运行时公共部分：bump 分配、字符串、动态数组、结构体对象
vlib/compiler/rt_linux.s    Linux 平台层：write / exit / read_file / write_file（syscall）
vlib/compiler/rt_win.s      Windows 平台层：KERNEL32 包装（含 CreateFileA/SetFilePointerEx）
vlib/compiler/pewrap.py     给 PE 注入 KERNEL32 导入表
vlib/compiler/winapi.txt    导入函数清单（顺序即 .winimp 槽位顺序）
vlib/compiler/lexer.s   词法分析（lex_all、dump_tokens）
vlib/compiler/parser.s  递归下降解析器 → AST
vlib/compiler/eval.s    求值器：表达式、语句、函数调用、栈帧、数组/结构体/文件 IO
vlib/compiler/structs.s 结构体 schema 表：查找、字段查找、sdump
vlib/compiler/main.s    公共驱动 run_source：读文件 → lex → parse → 调用 main
vlib/compiler/start_linux.s  Linux 入口：argv 解析
vlib/compiler/start_win.s    Windows 入口：GetCommandLineA → argv[]、--tokens/--ast
vlib/compiler/vc.py     AOT 代码生成器（AST → GAS 汇编）
vlib/compiler/vcc.sh    AOT 编译脚本（.v → 独立 ELF）
vlib/compiler/debug/    定位汇编 bug 的小工具（dbg1.s、segv.s）
bin/            可执行文件：v001（Linux）、v001.exe（Windows）、AOT 产物、bin/obj 中间文件
tests/          回归测试（18 个解释器用例 + 16 项 AOT + 30 项 token + 28 项 AST）
docs/           DESIGN.md 设计文档、v-basic.md 语法参考
```

## 自举进度

- 里程碑 1（补语言能力）：已完成字符串下标 `s[i]`、`argc()`/`arg(n)`、
  `read_file(path)`、`chr(n)`、动态数组（字面量/.len/下标/push/下标赋值）、
  结构体（C 布局、命名初始化、字段读写、嵌套）、文件写入
  `write_file`/`append_file`、Windows argv；AOT 后端也补上了数组/结构体/文件 IO。
  切片、位运算仍未做。
- 里程碑 2（V 写词法器）：`examples/vlex.v` 用纯 V 实现与汇编版一致的词法规则，
  `tests/compare_tokens.sh` 对 `examples/*.v` 与 `tests/cases/*.v` 逐字节比对
  `--tokens` 输出（当前 30 个文件全部一致）。
- 词法器已能通过 AOT 编译：`./vlib/compiler/vcc.sh examples/vlex.v bin/vlex`。

## 测试

```sh
make test        # 解释器 18 + AOT 16 + token 30 + AST 28 + 功能 4
./build_win.sh   # 交叉构建 bin/v001.exe
./tests/run_tests.sh
./tests/run_aot_tests.sh
```

18 个用例覆盖正常路径与 `undefined variable / undefined function / syntax error /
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

- 没有全局变量、没有闭包、没有浮点数、没有映射、没有模块。
- 数组只支持 `[]` 字面量、`.len`、下标读写、`.push`；没有类型化字面量、`<<`、切片、
  `for x in arr`。
- 结构体字段按 C 布局排列（无隐藏头），只支持命名初始化；没有位置初始化、方法、
  数组字段，也不能作为函数参数/返回值。
- 文件 IO 只有整文件 `read_file`、`write_file`、`append_file`；没有逐行读写、没有目录操作。
- Windows argv 已合成完整 `argv[]`：`arg(0)` 是 exe，`arg(1)` 是源文件，`arg(2)` 起是用户参数。
- Windows 路径建议用 `/`，因为字符串里的 `\t`、`\n` 会按转义处理。
- `x = 3` 在名字未定义时声明一个**不可变**变量；想后续修改必须写 `mut x = 3`。同名重复赋值会报 `cannot assign to immutable variable`。
- 函数参数默认不可变（与 V 一致），`a = 1` 会报错；需要修改时先 `mut t = a`。
- 函数参数超过 8 个不支持；每层调用占 3856 字节栈，实测递归约 1900 层后栈溢出（无检测，直接 SIGSEGV）。
- 单文件源码上限 1 MiB；token 上限 8192；AST 节点上限 16384；堆 32 MiB。
- 解释器有 Linux 静态 ELF 和 Windows PE 两个构建；AOT 目前只产出 Linux ELF。

语法说明见 [docs/v-basic.md](docs/v-basic.md)，实现细节见 [docs/DESIGN.md](docs/DESIGN.md)。
