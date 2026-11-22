# C / TCC 后端（默认）

状态：**默认后端；已接入最小可用子集与 IR 优化层；Linux TinyCC 0.9.28rc、Windows TinyCC 0.9.27、Linux gcc 11.4、Windows w64devkit GCC 15.2 均验证 C 回归 23/23，IR 专项 7/7**。  
目标：让 vlang 先具备“共享前端 → 生成 C → 由 hosted C 编译器编译”的能力，作为
[`roadmap.md`](../roadmap.md) 中 **P2 hosted 后端** 的第一步。它现在是默认编译路径；
零 libc 汇编 AOT 保留为 `vcc-asm.sh` 的 legacy 路径，用于极小体积和 freestanding 场景。

## 为什么先做 C，而不是继续写汇编

纯汇编 AOT 已经能产出很小的静态 ELF/PE，但全栈需要 HTTP/TLS、SQLite、JSON、
正则、压缩等大量库。把这些库全部用汇编重写，成本远高于“生成 C，再链接成熟 C 库”。
因此后端策略是：

- **C/TCC 默认**：`vcc` 生成 C99，默认 TinyCC 编译；日常开发和测试都走这条路径。
- **release 优化**：`vcc --release` 优先 clang/gcc `-O2`；Windows 自动识别
  `third/pygcc` 或 `third/w64devkit` 内的 GCC；只有 TCC 时退回 `-O2` 并警告，因为 TCC 优化能力有限。
- **freestanding 汇编保留**：`vcc-asm.sh` 继续服务 `hello`、`fib`、单文件小工具和零依赖场景。
- 所有后端共用 `vlib/compiler/vc.py` 的 `lex()` 与 `Parser`，禁止再复制一套语法解析。

这也是 One Policy Principle 的延伸：前端只有一套，后端可以多种；同一条语义在
解释器、C 后端、汇编 AOT、`vgen` 四处必须用同一组回归验证。

## 当前实现

新增文件：

| 文件 | 作用 |
|------|------|
| `vlib/compiler/vcc.py` | 默认编译驱动：TCC/C 默认、`--release` 优化、`--asm` 回退 |
| `vcc.sh` / `vcc.ps1` / `vcc.cmd`（根目录） | 默认入口包装，转调 `vlib/compiler/vcc.py` |
| `vlib/compiler/vtcc.py` | 复用 `vc.Parser`，把 AST 降成单文件 C99 |
| `vlib/compiler/viropt.py` | IR 优化：表达式三地址 IR、常量折叠、常量传播、死分支与不可达删除 |
| `vlib/compiler/crt/funcs.c` | 通用 C 运行时；生成 C 以 `#include "funcs.c"` 引入，不使用头文件 |
| `vlib/compiler/vcc-asm.sh` | Legacy freestanding AOT 入口 |
| `vlib/compiler/vcc_tcc.sh` | Linux/Unix 后端级包装：生成 C + 调 `tcc` |
| `vlib/compiler/vcc_tcc.ps1` | Windows 后端级包装：生成 C + 调 `tcc.exe` |
| `tests/run_tcc_tests.sh` | Linux 回归：C 产物与解释器逐项对比 |
| `tests/run_tcc_tests.ps1` | Windows 回归：同上 |
| `tests/run_ir_tests.py` | IR 专项：统计断言、输出比对、`--no-opt` 一致性 |

生成代码的运行时模型：

- `Value { long long tag; union { long long i; double f; void *p; } u; }`，
  与解释器/AOT 的 `(tag,data)` 值模型一致。
- 标量按 `int/i8/i16/i32/i64/u8/u16/u32/u64/f32/f64/bool` 的标签做窄化转换。
- 字符串是 `char*`，数组是 `Arr { len, cap, data }`。
- 结构体在 C 里生成 `S_<id>`，字段全部是 `Value`；生成 `v_new_<id>()` 与
  `v_make_<id>(...)`，省略字段用 `v_zero(tag)` 初始化。
- `main` 包装负责把 `argv[0]`、源文件路径、用户参数拼成与解释器一致的 `argc/arg()` 视图。

### 源文件布局：include `.c`，不建头文件

生成 C 的第一行固定是：

```c
#include "funcs.c"
```

`funcs.c` 是 `vlib/compiler/crt/funcs.c` 的副本，包含 `Value`/`Arr` 类型和全部
通用运行时；程序特有的结构体、`v_zero`、`fn_*` 与 `main` 仍写在生成 C 的后面。
两者在同一个翻译单元里，静态函数和全局变量不需要 `extern` 声明，也不需要
`.h`。`vtcc.py -o out.c` 会同时把 `funcs.c` 复制到 `out.c` 旁边，因此
`gcc out.c` / `tcc out.c` 直接可用；stdout 模式只输出 C 文本，调用方需自行
提供 `funcs.c`。

这种 unity build 布局适合当前单文件、小规模后端：避免维护头文件与声明同步，
也让 `-O2` 能看到运行时和业务代码的全部调用关系。等模块化/增量编译落地后，
再把 `funcs.c` 拆成多个 `.c` 片段并保持同样的直接 include 方式。

## 用法

Linux/Unix：

```sh
# 默认：TCC / C99
./vcc.sh examples/hello.v
./vcc.sh examples/fib.v -o bin/fib

# release：优先 clang/gcc -O2
./vcc.sh examples/fib.v -o bin/fib-release --release

# 显式选择编译器或回退 legacy
./vcc.sh examples/hello.v --cc tcc
./vcc.sh examples/hello.v --asm -o bin/hello-asm
```

Windows：

```powershell
# GNU 风格参数
.\vcc.cmd examples\hello.v -o bin\hello.exe
.\vcc.cmd examples\fib.v -o bin\fib.exe --release

# PowerShell 原生参数
.\vcc.ps1 examples\fib.v -Out bin\fib.exe -Release
```

TCC 位置：Windows 默认 `third\tcc\tcc.exe`；也可用 `TCC` 环境变量或 PATH。
`--release` 找不到 clang/gcc 时退回 TCC `-O2` 并给出警告。

后端级入口仍保留，便于只生成 C 或调试：

```sh
TCC=/path/to/tcc vlib/compiler/vcc_tcc.sh examples/hello.v bin/hello-tcc
python3 vlib/compiler/vtcc.py examples/hello.v -o bin/hello.c
python3 vlib/compiler/vtcc.py tests/cases/err_immut.v --check
```

## IR 优化层（默认开启）

`vlib/compiler/viropt.py` 位于 `Parser` 与 `CGen` 之间：它不直接改写 C 文本，而是
先把表达式降成带临时寄存器的三地址 IR，优化后重建 AST，再交给现有 CGen。当前
是保守的第一版，不是完整的 CFG/SSA 优化器：

1. **表达式三地址 IR**：`bin`、`un`、`len`、`index`、`field`、`push`、`call`、
   `array`、`structlit` 各自产生临时值；只对 `int` / `bool` / `str` 字面量折叠。
2. **常量折叠**：整数 `+ - * / %`、比较、一元 `- !`；字符串 `+ == !=`、关系比较、
   `len`。除零、64 位有符号溢出、非布尔 `&&`/`||` 一律不折叠，留给运行期。
3. **语句级常量传播**：`vardecl` / `assign` / `set` 记录字面量；`inc`、字段/下标写、
   循环体、嵌套 block 交叉赋值会使事实失效。`if` 条件为常量时只保留实际分支。
4. **不可达删除**：同一 block 内 `return` / `break` / `continue` 之后的语句被删除。

循环是重点防护对象：`i := 0; for i < 5 { i++ }` 中的 `i` 在循环里会变，因此循环
条件和循环体都不使用外层常量环境，循环结束后清空全部常量事实。嵌套 block 也只
保留前后一致的常量，避免内层同名变量泄漏到外层。

```sh
# 默认开启；--stats 输出到 stderr
python3 vlib/compiler/vtcc.py tests/ir/propagate.v -o /tmp/propagate.c --stats
# vtcc: ir folded=2 propagated=2 branches=2 unreachable=0 dropped=0

# 关闭优化，用于 A/B 对照
python3 vlib/compiler/vtcc.py tests/ir/propagate.v -o /tmp/propagate.c --no-opt
```

`vcc.py --verbose` 会自动追加 `--stats`，因此默认驱动的构建日志里也能看到 IR
统计。当前专项回归为 7 项：常量折叠、字符串折叠、常量分支、常量传播、循环不折叠、
不可达删除、`--no-opt` 输出一致。

## 优化策略：TCC 默认，release 换优化器

TCC 的价值是**编译快、依赖少、跨平台**，不是深度优化。实测 Windows TCC 0.9.27
对 `fib` 加 `-O2 -s` 后产物仍是 23,040 字节，和 `-O0` 相同，说明它的 `-O2`
基本不改变代码质量。因此采用两级策略：

| 模式 | 编译器 | 参数 | 用途 |
|------|--------|------|------|
| 默认 / debug | TCC | `-std=c99 -w -O0` | 日常开发、快速回归 |
| release（有 clang/gcc/w64devkit） | clang/gcc | `-std=c99 -w -O2 -s` | 可交付优化二进制 |
| release（仅 TCC） | TCC | `-std=c99 -w -O2 -s` + 警告 | 临时产物，不宣称优化 |

真正“以优化可执行文件为目标”的路线有三步：

1. **短期**：release 统一走 clang/gcc；Windows 已提供 `third/pygcc` 的 w64devkit
   GCC 自动检测，无需修改系统 PATH。
2. **中期（已起步）**：在生成 C 之前加一层 vlang IR。当前 `viropt.py` 已完成常量折叠、
   常量传播、死分支与不可达删除；内联、循环不变量外提、CFG/SSA 仍待做。C 编译器
   继续负责寄存器分配和指令选择。
3. **长期**：针对 `Value` 装箱做逃逸分析/标量替换，减少 `(tag,data)` 带来的间接访问；
   这是比换 `-O2` 更有效的性能来源。

在没有第 2/3 步之前，不要把 TCC `-O2` 当成性能优化。

当前 Windows 实测（`fib(32)`，同一台机器，五次平均）：

| 产物 | 编译器/参数 | 时间 | 体积 |
|------|-------------|------|------|
| `fib32-tcc.exe` | TCC 0.9.27 `-O0` | 1256.6 ms | 22,016 B |
| `fib32-gcc.exe` | w64devkit GCC 15.2 `-O2 -s` | 95.1 ms | 46,080 B |

release 产物更大（带 CRT），但运行时间约为 debug 的 1/13。这个差距主要来自
GCC 对 `Value` 装箱、递归调用和分支的优化，说明 `--release` 换优化器是当前
最有性价比的一步；IR 层仍应继续做，以进一步减少装箱开销。

## 验证状态

截至本次提交，四套编译器各完成 23 项对比：

```sh
# Linux：从源码构建 TinyCC 0.9.28rc
git clone --depth 1 https://github.com/TinyCC/tinycc /tmp/tinycc-src
cd /tmp/tinycc-src && ./configure --prefix=/tmp/tcc-install && make -j2 && make install

TCC=/tmp/tcc-install/bin/tcc tests/run_tcc_tests.sh
# 23 passed, 0 failed (compiler: /tmp/tcc-install/bin/tcc)

TCC=gcc tests/run_tcc_tests.sh
# 23 passed, 0 failed (compiler: gcc)

TCC=/tmp/tcc-install/bin/tcc python3 tests/run_ir_tests.py
# 7 passed, 0 failed (IR optimizer, compiler: /tmp/tcc-install/bin/tcc)
```

```powershell
# Windows：官方 tcc-0.9.27-win64-bin.zip，解压到 third\tcc
$env:TCC = 'D:\vlang\third\tcc\tcc.exe'
.\tests\run_tcc_tests.ps1
# 23 passed, 0 failed (compiler: D:\vlang\third\tcc\tcc.exe)

# Windows：third\pygcc 内的 w64devkit GCC 15.2
$bin = 'D:\vlang\third\pygcc\py_win_x86_64_gcc\data_pack\w64devkit\bin'
$env:PATH = "$bin;$env:PATH"
$env:TCC = "$bin\gcc.exe"
.\tests\run_tcc_tests.ps1
# 23 passed, 0 failed (compiler: ...\w64devkit\bin\gcc.exe)

python tests\run_ir_tests.py
# 7 passed, 0 failed (IR optimizer, compiler: third\tcc\tcc.exe)
```

覆盖：

- 基础：`hello`、`t1`、`t2`、`t3`、`fib`、`fizzbuzz`、`strings`、`loopctl`、`decl`、`core`、`exit42`、`eprint`；
- 数组与结构体：`array`、`struct_aot`、`struct_types`、`struct_zero`、`struct_array_zero`、`multi_index`；
- 数值/零值：`float_types`、`zero_values`；
- 文件与循环：`fileio`、`for_c`；
- 参数：`args`（`argc/arg()` 与解释器一致）。

**已验证**：Linux TinyCC 0.9.28rc（commit `fc1fc50`）、Windows TinyCC 0.9.27、
Linux gcc 11.4、Windows w64devkit GCC 15.2 均实际编译并运行 23/23；IR 专项在
Linux 与 Windows、TCC 与 GCC 下均为 7/7。
**尚未完成**：Linux 上的 TinyCC 0.9.27 稳定版未单独回归；Windows 的两套工具链
都是本地工具链，二进制未纳入仓库。

## 已知限制

1. **内存不回收**：字符串、数组、结构体全部 `malloc/calloc`，没有 arena/GC；长驻进程会泄漏。这是 P3 运行时的工作，不是当前后端的验收项。
2. **类型检查弱**：参数/返回类型仍被解析器跳过；函数调用参数数量不做静态校验；错误主要依赖运行期 `v_die()`。
3. **结构体 ABI 不是 C ABI**：字段是 `Value` 盒子，不是按 V 类型布局；因此暂时不能把结构体直接传给 C 库。后续 hosted ABI 需要区分“V 内部布局”和“C FFI 布局”。
4. **`sdump()` 是空操作**：C 后端不生成 schema 表；当前只保证不报错，不保证输出。
5. **诊断文本比解释器少**：运行期错误统一走 `v_die()`，没有解释器的细分消息。
6. **未接模块/多文件**：仍是单文件编译；`import`、模块、包管理属于 P1/P4。
7. **Windows x64 可变参数 ABI**：TinyCC 0.9.27 对“结构体经 `...` 传递”支持不完整，
   `println/print/eprintln` 已改为传 `Value[]` 数组，避开该缺口；这是 Windows
   能通过 23/23 的关键修复。
8. **C99 边界**：Linux 0.9.28rc 与 Windows 0.9.27 已通过当前 23 项；更多 C99
   语法仍需随用例扩展继续验证。
9. **IR 是保守第一版**：只有表达式三地址 IR + 语句级常量环境，没有 CFG/SSA、
   完整 DCE、内联、循环不变量外提；不推断非字面量类型，也不改写 `x + 0`。

## 下一步

按优先级：

1. **release 优化链路进 CI**：Linux 用 clang/gcc `-O2`，Windows 用
   `third/pygcc` 的 w64devkit GCC；把 `vcc --release` 的产物体积与运行时间纳入基准。
2. **把 TCC 纳入 CI 矩阵**：Linux `tcc` 与 Windows `tcc.exe` 各一条，避免只靠 gcc 验证。
3. **扩展 vlang IR 优化层**：在现有常量折叠/传播/死代码删除之上，加 CFG/SSA、内联、
   循环不变量外提；TCC 仍做最后的代码生成。
4. **补齐 C 后端测试注册**：把 22 个成功用例 + `args` 纳入统一测试入口；负例至少覆盖不可变赋值、除零、越界。
5. **运行时分层**：先把 `Value`/`Arr`/字符串提取成独立 C 运行时文件，再引入请求级 arena；为 P3 GC 留接口。
6. **接 C FFI 的第一块**：用 `sqlite3` 或 `getaddrinfo` 做一个最小 hosted 示例，验证“生成 C + 链接系统库”这条链路。
7. **与 roadmap P2 对齐**：模块、类型系统、hosted ABI 进入 P2；在完成前不要宣称“全栈可用”。

## 与 roadmap 的关系

`roadmap.md` 的 P2 把 hosted 后端列为“类型系统 + 后端”阶段。当前完成的是
“共享前端 → C99 → TCC 默认”的最小闭环，属于 P2 的入口，不是 P2 完成。P2 仍需要：

- 模块化前端与符号表；
- 真正的类型检查（参数、返回、字段、数组元素）；
- hosted ABI 与 C FFI；
- 运行时 arena/GC 接口；
- 官方 V 0.5.2 的 conformance 对照。

在这些完成之前，C 后端是默认的 beta 路径，但不是“全栈可用”的完成状态。
