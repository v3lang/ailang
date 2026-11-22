# TCC / C 后端（实验）

状态：**实验性，已接入最小可用子集；Linux TinyCC 0.9.28rc、Windows TinyCC 0.9.27、gcc 11.4 均验证 23/23**。  
目标：让 vlang 先具备“共享前端 → 生成 C → 由 hosted C 编译器编译”的能力，作为
[`roadmap.md`](../roadmap.md) 中 **P2 hosted 后端** 的第一步。它不是要替代现有的
零 libc 汇编 AOT，而是补上一条能使用 libc、SQLite、TLS 等 C 生态的路径。

## 为什么先做 C，而不是继续写汇编

纯汇编 AOT 已经能产出很小的静态 ELF/PE，但全栈需要 HTTP/TLS、SQLite、JSON、
正则、压缩等大量库。把这些库全部用汇编重写，成本远高于“生成 C，再链接成熟 C 库”。
因此后端策略是：

- **freestanding 汇编模式保留**：继续服务 `hello`、`fib`、单文件小工具和零依赖场景。
- **hosted C 模式新增**：`vtcc.py` 生成 C99，由 TinyCC / gcc / clang 编译，后续可链接 libc 与第三方 C 库。
- 两者共用 `vlib/compiler/vc.py` 的 `lex()` 与 `Parser`，禁止再复制一套语法解析。

这也是 One Policy Principle 的延伸：前端只有一套，后端可以多种；同一条语义在
解释器、汇编 AOT、C 后端三处必须用同一组回归验证。

## 当前实现

新增文件：

| 文件 | 作用 |
|------|------|
| `vlib/compiler/vtcc.py` | 复用 `vc.Parser`，把 AST 降成单文件 C99 |
| `vlib/compiler/vcc_tcc.sh` | Linux/Unix 包装：生成 C + 调 `tcc` |
| `vlib/compiler/vcc_tcc.ps1` | Windows 包装：生成 C + 调 `tcc.exe` |
| `tests/run_tcc_tests.sh` | Linux 回归：C 产物与解释器逐项对比 |
| `tests/run_tcc_tests.ps1` | Windows 回归：同上 |

生成代码的运行时模型：

- `Value { long long tag; union { long long i; double f; void *p; } u; }`，
  与解释器/AOT 的 `(tag,data)` 值模型一致。
- 标量按 `int/i8/i16/i32/i64/u8/u16/u32/u64/f32/f64/bool` 的标签做窄化转换。
- 字符串是 `char*`，数组是 `Arr { len, cap, data }`。
- 结构体在 C 里生成 `S_<id>`，字段全部是 `Value`；生成 `v_new_<id>()` 与
  `v_make_<id>(...)`，省略字段用 `v_zero(tag)` 初始化。
- `main` 包装负责把 `argv[0]`、源文件路径、用户参数拼成与解释器一致的 `argc/arg()` 视图。

## 用法

Linux/Unix：

```sh
# 需要 tcc 在 PATH，或显式指定
TCC=/path/to/tcc vlib/compiler/vcc_tcc.sh examples/hello.v bin/hello-tcc
./bin/hello-tcc

# 只生成 C，不编译
python3 vlib/compiler/vtcc.py examples/hello.v -o bin/hello.c
```

Windows：

```powershell
# tcc.exe 可放在 third\tcc\tcc.exe，或设置 TCC
$env:TCC = 'C:\path\to\tcc.exe'
.\vlib\compiler\vcc_tcc.ps1 examples\hello.v bin\hello-tcc.exe
.\bin\hello-tcc.exe
```

`vtcc.py` 也可直接作为“生成 C”的调试入口：

```sh
python3 vlib/compiler/vtcc.py tests/features/struct_types.v -o /tmp/struct_types.c
python3 vlib/compiler/vtcc.py tests/cases/err_immut.v --check   # 只做前端检查
```

## 验证状态

截至本次提交，三套编译器各完成 23 项对比：

```sh
# Linux：从源码构建 TinyCC 0.9.28rc
git clone --depth 1 https://github.com/TinyCC/tinycc /tmp/tinycc-src
cd /tmp/tinycc-src && ./configure --prefix=/tmp/tcc-install && make -j2 && make install

TCC=/tmp/tcc-install/bin/tcc tests/run_tcc_tests.sh
# 23 passed, 0 failed (compiler: /tmp/tcc-install/bin/tcc)

TCC=gcc tests/run_tcc_tests.sh
# 23 passed, 0 failed (compiler: gcc)
```

```powershell
# Windows：官方 tcc-0.9.27-win64-bin.zip，解压到 third\tcc
$env:TCC = 'D:\vlang\third\tcc\tcc.exe'
.\tests\run_tcc_tests.ps1
# 23 passed, 0 failed (compiler: D:\vlang\third\tcc\tcc.exe)
```

覆盖：

- 基础：`hello`、`t1`、`t2`、`t3`、`fib`、`fizzbuzz`、`strings`、`loopctl`、`decl`、`core`、`exit42`、`eprint`；
- 数组与结构体：`array`、`struct_aot`、`struct_types`、`struct_zero`、`struct_array_zero`、`multi_index`；
- 数值/零值：`float_types`、`zero_values`；
- 文件与循环：`fileio`、`for_c`；
- 参数：`args`（`argc/arg()` 与解释器一致）。

**已验证**：Linux TinyCC 0.9.28rc（commit `fc1fc50`）与 Windows TinyCC 0.9.27
均实际编译并运行 23/23；`gcc 11.4` 也通过 23/23。
**尚未完成**：Linux 上的 TinyCC 0.9.27 稳定版未单独回归；Windows TCC 目前是
本地 `third/tcc`，未纳入仓库二进制。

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

## 下一步

按优先级：

1. **把 `third/tcc` 纳入可复现安装**：当前 Windows 已放好 0.9.27 并跑通，但二进制不入库；需要提供下载/校验步骤或 CI 缓存。
2. **把 TCC 纳入 CI 矩阵**：至少 Linux `tcc` 与 Windows `tcc.exe` 各一条，避免只靠 gcc 验证。
3. **补齐 C 后端测试注册**：把 22 个成功用例 + `args` 纳入统一测试入口；负例至少覆盖不可变赋值、除零、越界。
4. **运行时分层**：先把 `Value`/`Arr`/字符串提取成独立 C 运行时文件，再引入请求级 arena；为 P3 GC 留接口。
5. **接 C FFI 的第一块**：用 `sqlite3` 或 `getaddrinfo` 做一个最小 hosted 示例，验证“生成 C + 链接系统库”这条链路。
6. **与 roadmap P2 对齐**：模块、类型系统、hosted ABI 进入 P2；在完成前不要宣称“全栈可用”。

## 与 roadmap 的关系

`roadmap.md` 的 P2 把 hosted 后端列为“类型系统 + 后端”阶段。本次提交只完成
“共享前端 → C99”的最小闭环，属于 P2 的入口，不是 P2 完成。P2 仍需要：

- 模块化前端与符号表；
- 真正的类型检查（参数、返回、字段、数组元素）；
- hosted ABI 与 C FFI；
- 运行时 arena/GC 接口；
- 官方 V 0.5.2 的 conformance 对照。

在这些完成之前，TCC/C 后端应保持“实验性”标签。
