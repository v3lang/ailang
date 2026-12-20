# 平台支持与 ABI 说明

vlang 的默认编译路径是 **C/TCC（hosted）**：`vcc.py` 生成 C99，TinyCC 或
clang/gcc 链接宿主 libc。本文第 1–7 节描述的是 **Legacy 汇编路径**（解释器与
`vc.py`/`vgen` 的 AOT 产物）：x86-64、零 libc、直接系统调用，平台差异只允许
出现在运行时最外层的几个文件里。

C/TCC 默认后端在 0.6.0 的验证（2026-12-20）：Windows TCC 0.9.27 与 w64devkit
GCC 15.2.0 上 c-only 354/354、模块 83/83、自举驱动 37/37、缓存 21/21、版本 4/4、
`v new`/`v run`/`v build` 15/15、web E2E 2/2、AST 495（另 25 个诊断夹具两侧同时
拒绝）、C 代码生成 236、语义 354（与 Python 侧仅 2 例措辞差异）、词法器 520；
Linux 侧在云主机（Ubuntu 22.04 / gcc 11.4 与 TCC）与 WSL2（Ubuntu 24.04 / gcc 13 /
TCC 0.9.27）上完成 board 编译与 1,800 s soak（常驻内存 0.00%）。0.3.x 时代的旧矩阵：
Linux TCC 0.9.28rc 与 gcc 13.3 各 23/23，Windows
TCC 0.9.27 与 w64devkit GCC 15.2 各 23/23；IR 专项在 Linux/Windows、TCC/GCC
下均为 7/7；词法器差分 392/392、AST 差分 367/367（另 25 个诊断夹具两侧同时拒绝）、C-only 专项 272/272、模块专项 83/83 在全部四条工具链（Windows
TCC/GCC、Linux TCC 0.9.28rc、Linux gcc 13.3）与 Linux AOT 25/25、`make test`
全绿；官方 conformance 在 Windows 官方 V 实时差分 19/19、Linux golden-only
19/19；macOS 尚未验证。`vcc --release` 优先 clang/gcc `-O2`，仅 TCC 时退回 `-O2`
并警告优化有限。容器/类型/`const`/`type`/`enum`/模块的 C-only 边界见 [status.md](status.md)。

## 1. 支持状态

| 目标 | 格式 | 构建入口 | 运行验证 |
|------|------|----------|----------|
| Linux x86_64 | ELF64 | `./build.sh` / `make` | 完整：基础 182 项 + conformance golden 19 项 |
| FreeBSD / OpenBSD / NetBSD x86_64 | ELF64 | `./build_bsd.sh` | 仅 Linux 上交叉汇编 + 静态链接；未在 BSD 真机运行 |
| macOS x86_64 | Mach-O | `./build_macos.sh` | 未验证：本仓库没有 macOS/clang/ld64 环境 |
| Windows x86_64 | PE32+ | `./build_win.sh` | 解释器 20/20、功能 11/11；C 后端 0.6.0：c-only 354/354、模块 83/83、自举驱动 37/37、缓存 21/21、AST 495、cgen 236、语义 354、词法器 520、conformance 19/19（TCC 与 GCC，含 sum type、泛型、`$if T is` 分派、闭包、多返回值、默认参数与可变参数、文件系统/`Builder`、`unsafe`/`vlib/runtime`）；PS 5.1 与 PS 7 均通过 |

**结论先说清楚**：在 Legacy 汇编路径上，Linux 是唯一端到端验证过的目标；BSD 的 ELF
与系统调用编号已经静态核对，但"能链接"不等于"能运行"；macOS 是实验性移植，不能按稳定
平台对外承诺（Apple 官方不保证 raw syscall 层跨系统版本稳定）。C/TCC 默认后端则是另一
回事：它在 Windows 与 Linux（含 WSL2）上都有端到端验证，macOS 尚未验证。

## 2. 为什么可以共享主体

Linux 与 BSD 都是 ELF64、x86-64、SysV 调用约定：参数在 `rdi/rsi/rdx/r10/r8/r9`，
返回值在 `rax`，`syscall` 指令进入内核。因此文件读写、字符串输出、退出这些逻辑
可以共用一份汇编，只把下面三件平台相关的事抽成配置：

1. 系统调用编号；
2. `open(2)` 的 `O_*` 标志常量；
3. 错误返回的判定方式。

macOS 也是 x86-64 + SysV，但二进制是 Mach-O，且 syscall 编号带
`0x2000000` 的 Unix class 前缀。它还需要不同的段名、入口符号和链接参数。

## 3. syscall / ABI 矩阵

| 项目 | Linux x86_64 | FreeBSD/OpenBSD/NetBSD x86_64 | macOS x86_64 |
|------|--------------|-------------------------------|--------------|
| 二进制格式 | ELF64 | ELF64 | Mach-O |
| `read` | `0` | `3` | `0x2000003` |
| `write` | `1` | `4` | `0x2000004` |
| `open` | `2` | `5` | `0x2000005` |
| `close` | `3` | `6` | `0x2000006` |
| `exit` | `60` | `1` | `0x2000001` |
| 参数寄存器 | `rdi/rsi/rdx/r10/r8/r9` | 同左 | 同左 |
| 错误判定 | `rax` 为负 errno，`test rax,rax; js` | CF 置位，`jc` | CF 置位，`jc` |
| `O_WRONLY\|O_CREAT\|O_TRUNC` | `577` (`0x241`) | `1537` (`0x601`) | `1537` (`0x601`) |
| `O_WRONLY\|O_CREAT\|O_APPEND` | `1089` (`0x441`) | `521` (`0x209`) | `521` (`0x209`) |

`open` 的标志值不同，是 Linux 与 BSD/macOS 最容易踩的差异：Linux 的
`O_CREAT=0x40`、`O_TRUNC=0x200`、`O_APPEND=0x400`；BSD/macOS 的
`O_CREAT=0x200`、`O_TRUNC=0x400`、`O_APPEND=0x8`。用错会“创建成功但截断/追加
行为不对”，甚至打开失败。

## 4. 运行时文件布局

```asm
vlib/compiler/
  rt_posix.inc       共享主体：rt_write / rt_write_err / rt_write_file /
                     rt_exit / rt_read_file，使用平台宏 CHECK_ERR
  rt_linux.s         Linux 配置：syscall 0/1/2/3/60，flags 577/1089，
                     CHECK_ERR = test rax, rax; js
  rt_bsd.s           BSD 配置：syscall 3/4/5/6/1，flags 1537/521，
                     CHECK_ERR = jc
  rt_darwin.s        Darwin 配置：0x2000003/4/5/6/1，flags 1537/521，
                     CHECK_ERR = jc
  start_linux.s      Linux/BSD ELF 启动：解析 [rsp]=argc、[rsp+8]=argv[]
  start_bsd.s        BSD 入口：include start_linux.s
  start_darwin.s     Mach-O 入口：_start、同一套 argv 解析
  machofix.py        ELF/GAS 文本 → Mach-O/GAS 文本转换器
```

`rt_linux.s`、`rt_bsd.s`、`rt_darwin.s` 只定义常量和 `CHECK_ERR`，随后都
`.include "rt_posix.inc"`。这样文件 IO、错误文案、`arg(n)` 语义只有一份实现，
不会出现三份代码各自漂移。

### Linux 的 RFLAGS 陷阱

Linux 的 `syscall` 返回后，**RFLAGS 仍是用户态调用前的值**；内核不会根据
`rax` 的负 errno 自动设置符号标志。因此：

```asm
syscall
test rax, rax
js   .Lerror
```

不能只写 `js`。本仓库在重构时曾只保留裸 `js`，结果 `open` 成功返回 fd 3、
`read` 成功返回 71 字节，却仍然跳进错误分支，所有解释器用例报
`cannot read file`。BSD/Darwin 用 CF 表示错误，汇编器会把 `jc` 编成 `jb`，
这条路径不受影响。

## 5. 构建

### Linux

```sh
make clean && make
make test                 # 198 项
make test-c-only          # C-only 166 项
make test-modules         # 模块 49 项
```

### BSD

在 Linux 上即可交叉汇编、链接：

```sh
./build_bsd.sh            # 产物 bin/v001-bsd、对象 bin/obj-bsd/
file bin/v001-bsd         # ELF 64-bit LSB executable, x86-64, statically linked
```

`build_bsd.sh` 只使用 GNU `as --64` 与 `ld`，不依赖 BSD 的 libc 或 crt。
它产出的是“BSD ABI 的静态 ELF”，不是 Linux 可执行文件；在 Linux 上运行会在
第一次系统调用时走进 Linux 的错误编号（例如 BSD 的 `write=4` 在 Linux 是
`stat`），结果不可预期，绝不能把“链接成功”当作“可运行”。

在 BSD 真机上应改为用本机的 `as`/`ld` 重跑同一组对象；当前脚本假设
`as` 和 `ld` 在 `PATH` 中。真机验证至少需要：

```sh
./build_bsd.sh
./bin/v001-bsd examples/basics/hello.v
./bin/v001-bsd tests/language/diagnostics/hello.v
V001_TARGET=bsd vlib/compiler/vcc-asm.sh examples/basics/hello.v bin/hello-bsd
./bin/hello-bsd
```

### macOS（实验性）

必须在真实 macOS + Xcode Command Line Tools 上构建：

```sh
./build_macos.sh
```

脚本做三件事：

1. 用 `machofix.py` 展开 `.include`、删除仅供 ELF 的 `.note.GNU-stack`、
   把 `.section .text/.rodata/.data/.bss` 改成
   `__TEXT,__text`、`__TEXT,__const`、`__DATA,__data`、`__DATA,__bss`；
2. 用 `clang -arch x86_64 -c` 汇编每个模块；
3. 用 `ld -arch x86_64 -e _start -no_pie` 链接，不传 `-lSystem`。

链接器参数在不同 Xcode 版本上不完全一致：新工具链需要
`-platform_version macos <min> <sdk>`，旧工具链只接受 `-macosx_version_min`。
脚本先试前者，失败再回退。`codesign` 是可选步骤；Apple Silicon 上未签名或
未公证的 x86_64 二进制可能被 Gatekeeper 拒绝，需要 Rosetta 2 与 ad-hoc 签名。

macOS 的未验证项（按风险排序）：

- `__DATA,__bss` 段对 `.zero` 大缓冲的接受度；
- `ld` 生成的无 libSystem 依赖的 `MH_EXECUTE` 是否能被当前系统加载；
- `-no_pie` 与 `-platform_version` 在目标 Xcode 上的组合；
- ad-hoc 签名后 Gatekeeper 的行为；
- AOT/`vgen` 产物经过同一套 Mach-O 转换后的入口与重定位。

因此 macOS 只能标为“实验性”，不能宣称与 Linux 同等支持。

## 6. Legacy AOT 与 vgen 的目标选择

`vlib/compiler/vcc-asm.sh` 读取 `V001_TARGET`，默认用 `uname -s`：

```sh
vlib/compiler/vcc-asm.sh examples/basics/hello.v bin/hello             # Linux
V001_TARGET=bsd    vlib/compiler/vcc-asm.sh examples/basics/hello.v bin/hello-bsd
V001_TARGET=darwin vlib/compiler/vcc-asm.sh examples/basics/hello.v bin/hello-macos
```

BSD 分支链接 `bin/obj-bsd/re.o`、`rt_bsd.o`、`data.o`；Darwin 分支先转换
AOT 生成的 `.s`，再 `clang` + `ld -e _start`。`vgen` 自己输出的是 Linux 风格
GAS 文本；BSD 可直接用，macOS 需要先经过 `machofix.py`。

`arg(n)` 在解释器、C/TCC、Legacy AOT、`vgen` 保持同一语义：`arg(0)` 是程序名，`arg(1)` 是源文件路径，
`arg(2)` 起是用户参数。BSD/Darwin 的 `_start` 复用同一套启动栈解析，AOT
产物由 `rt_argv_prepare` 插入源路径。

## 7. 平台专项测试

```sh
./tests/run_platform_tests.sh
```

当前 6 项，均已加入 `make test`：

1. 四个构建/编译脚本通过 `sh -n`；
2. `build_bsd.sh` 产出静态 x86-64 ELF；
3. `rt_bsd.o` 含 BSD syscall 编号（4/5/6/1）与 CF 分支；
4. `V001_TARGET=bsd` 的 AOT 产物是静态 ELF；
5. `machofix.py` 输出 `__DATA,__bss` / `__TEXT,__text`、Darwin syscall class，
   且不残留 `.include` 或 `.note.GNU-stack`。

这些检查只能证明“文本与链接层面正确”，不能替代 BSD/macOS 真机运行。

## 8. 边界

- Legacy 路径只支持 x86-64；C/TCC hosted 跟随宿主编译器/架构，目前只验证
  x86-64 Windows/Linux。原生 arm64、iOS、Linux arm64 均未支持；Apple Silicon
  的 Legacy 路径依赖 Rosetta 2。
- Legacy 路径只使用 `read/write/open/close/exit` 五个系统调用；没有 `mmap`、
  `brk`、`sigaction`、动态加载。C/TCC 默认路径使用 libc 文件/内存 API，不属于
  freestanding。
- Legacy 路径没有 libc/libSystem、没有 CRT；调试符号与栈展开能力有限。
- macOS 的 raw syscall ABI 可能随系统版本变化；升级系统后必须重新验证。
- BSD 的 `open` 标志与 Linux 不同，新增文件操作时必须使用平台常量，不能
  直接把 Linux 的 `577`/`1089` 复制过去。

