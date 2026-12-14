# C / TCC 后端（默认）

状态：**默认后端；已接入最小可用子集、IR 优化层、C-only 类型/容器、数组增强、字符串插值/方法与结构体方法（含自动 `str/new/del`、`&S` 指针接收者、可见性与方法值）、结构体字段修饰与嵌入、接口（值接收者、运行期标签分派、跨模块 `pub interface`）、`const`/`type` 别名/`enum`、`match`、`defer`/`assert`、完整 `?T`/`!T` 可选类型（含 `none` 比较与分支收窄）、sum type（声明/构造/`is`/`as`/`match` 收窄与穷尽检查、跨模块 `pub type`）、泛型函数（`fn f[T]`、推断与显式实参、单态化、跨模块 `pub fn`）、泛型结构体（`struct Name[T]`、`Name[int]` 注解/字面量、泛型方法、跨模块 `pub struct`）、函数类型与函数值（`fn (int) int` 作参数/返回/字段/数组元素/`type` 别名、具名函数作值、任意表达式作 callee）与闭包（显式 `fn [a, b]` 捕获、按值快照、返回/嵌套闭包、跨模块 `pub fn` 作值）、多返回值（`fn f() (int, string)`、`return a, b`、`a, b := f()`，C 层用出参）、默认参数与可变参数（`b int = 3`、`xs ...int`、`arr...` 展开，C 侧 `v_arr_pack` 打包）、`$if T is` 编译期类型分派（泛型约束的官方等价写法，单态化时裁剪分支）、文件系统 API（`os.exists/is_dir/mkdir/mkdir_all/rmdir/rm/rename/ls/getwd` 与 `join_path/dir/base/ext`，C 侧 `v_ffi_*` shim）、`strings.Builder` 与 `arrays` 拷贝排序、嵌套容器与类型化 map 字面量、C FFI 首批（`#include`/`fn C.*` 包装器/`-lm`）与 `vlib/math|os|strings|arrays`、`file:line:col` 诊断与未使用告警、共享 `front.py`；Linux TinyCC 0.9.27（由 `scripts/setup_tools.py --tcc-only` 从源码自建）、Windows TinyCC 0.9.27、Linux gcc 13.3 与 Windows w64devkit GCC 15.2 均验证 C 回归 23/23、IR 专项 7/7、C-only 216 个成功用例 + 128 个诊断用例（Windows 320 项检查里 316 通过、4 项自证跳过；Linux 318 通过、2 项跳过；四个编译器组合均 0 失败），模块专项 83/83（Windows TCC/GCC、Linux TCC 0.9.27 与 Linux gcc 13.3）；`voidptr` 走独立运行期标签 22，`unsafe { }` 负责指针↔整数转换，裸内存访问由 `vlib/runtime` 的 `load_*/store_*` 提供，官方 conformance 19/19（Windows 实时差分，Linux golden-only；两侧一致）；Windows 可用 `build_win.ps1` 本机自举解释器**。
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
- 所有后端共用 `vlib/compiler/front.py` 的 `lex()`、`Parser` 与 AST；`vc.py` 只保留
  Legacy AOT Codegen，禁止再复制一套语法解析。

这也是 One Policy Principle 的延伸：前端只有一套，后端可以多种；同一条语义在
解释器、C 后端、汇编 AOT、`vgen` 四处必须用同一组回归验证。

## 当前实现

新增文件：

| 文件 | 作用 |
|------|------|
| `vlib/compiler/vcc.py` | 默认编译驱动：TCC/C 默认、`--release` 优化、`--asm` 回退 |
| `vcc.sh` / `vcc.ps1` / `vcc.cmd`（根目录） | 默认入口包装，转调 `vlib/compiler/vcc.py` |
| `vlib/compiler/vtcc.py` | 复用 `vc.Parser`，把 AST 降成单文件 C99 |
| `vlib/compiler/modules.py` | 模块发现、`v.mod`、递归加载、循环检测、可见性、限定名解析与 AST 合并 |
| `vlib/compiler/sem.py` | C-only 类型层：作用域符号表、函数/字段/条件/参数与容器检查 |
| `vlib/compiler/viropt.py` | IR 优化：表达式三地址 IR、常量折叠、常量传播、死分支与不可达删除 |
| `vlib/compiler/crt/funcs.c` | 通用 C 运行时；含 `Value/Arr/Map`、切片、`in`、map 操作 |
| `vlib/compiler/vcc-asm.sh` | Legacy freestanding AOT 入口 |
| `vlib/compiler/vcc_tcc.sh` | Linux/Unix 后端级包装：生成 C + 调 `tcc` |
| `vlib/compiler/vcc_tcc.ps1` | Windows 后端级包装：生成 C + 调 `tcc.exe` |
| `tests/run_tcc_tests.sh` | Linux 回归：C 产物与解释器逐项对比 |
| `tests/run_tcc_tests.ps1` | Windows 回归：同上 |
| `tests/run_ir_tests.py` | IR 专项：统计断言、输出比对、`--no-opt` 一致性 |
| `tests/run_c_only_tests.py` | C-only 专项：成功用例在优化开/关下比对 `.out`，诊断用例比对 `.err`；先检查诊断目录无内联文案 |
| `tests/run_module_tests.py` | 模块专项：`tests/modules/<case>/` 成功用例跑优化开/关并执行，诊断用例比对 `expect.err` |

生成代码的运行时模型：

- `Value { long long tag; union { long long i; double f; void *p; } u; }`，
  与解释器/AOT 的 `(tag,data)` 值模型一致。
- 标量按 `int/i8/i16/i32/i64/u8/u16/u32/u64/f32/f64/bool` 的标签做窄化转换。
- 字符串是 `char*`，数组是 `Arr { len, cap, data }`。固定数组也用 `Arr`，但
  `len == cap == N`；`v_arr_fixed(N, tag)` 用 `v_zero(tag)` 初始化每个槽。
- 数组排序由 `v_arr_sort`（`qsort`）与 `v_arr_sorted`（复制后排序）提供；元素限
  数值、`string`、`bool`，`string` 按 `strcmp`，数值按 double/int 比较。
- 整数移位由 `v_shl` / `v_shr` 提供，移位数按 63 截断，对齐 C 的未定义行为边界。
- **字符串插值与方法**：词法器把含插值的字符串转成 `istr` token，AST 为
  `("istr", [节点...])`；静态片段与子表达式都经 `value_for("string", ...)` 转成
  `Value`，再用 `v_add` 左结合拼接。`sem.STRING_METHODS` 登记 11 个方法的参数
  数量/类型与返回类型，`vtcc.method_call` 生成 `v_str_<name>(receiver, ...)`。
  运行时 `v_str_*` 按字节处理：ASCII 大小写、空分隔符逐字节 `split`、`substr`
  夹取边界、`replace` 全替换、`index` 用 `strstr` 返回 `-1`。
- **模块与 `v.mod`**：`modules.load(entry)` 在 `vtcc.generate()` 的单文件分支前运行：
  `Parser` 读头部 `module` / `import`，按 `vlib/<module>/*.v`、当前目录
  `<cwd>/<module>/*.v`、项目根 `<root>/<module>/*.v` 的顺序递归加载，
  `modules/` 与入口目录作为兼容回退；`visiting` 栈检测循环；`v.mod`
  从入口向上找最近祖先并作为项目根，有 `v.mod` 时聚合根目录 `.v` 为 `main`。
  合并时把声明限定为 `module.name`，`Resolver` 改写调用、类型、结构体字面量和方法
  接收者；`pub` 函数/结构体进入导出表，未导入、私有与重复声明在加载期报错。
  C 名字由 `c_func` / `c_name` 把 `.` 换成 `__`；`for-in` 现在把元素类型写入循环
  变量，数组元素上的结构体方法才能正确分派。解释器、AOT、`vgen` 不走该路径。
- map 是独立标签 `T_MAP=4`，`Map { len, cap, entries, default_tag }`；开放寻址、
  容量为 2 的幂，字符串键按 `strcmp` 比较。格式化输出（`println` / `str`）与
  `for-in` 遍历都按键的确定顺序，见运行期 map 分支。
- 嵌套容器直接复用 `Value` 模型：`[]map[K]V` 的元素、`map[K][]V` 的值、`[N]map[K]V`
  的槽位都存 map 值；`map[K]map[K]V` 的值是另一个 map。`map[K]V{...}` 显式类型字面量
  在解析阶段生成 `maptyped`，语义阶段检查键/值类型，C 生成复用 `v_map_make`。
- 嵌套 `for-in` 的 map 迭代指针在 tag 派发链之前声明、map 分支只赋值，派发链结束后
  统一 `free`；这使外层数组/map 的内层 map 遍历不会落入分支局部作用域。
- 切片是数组/字符串的副本；`for-in` 在运行期按 tag 分派数组、map、字符串。
- 结构体在 C 里生成 `S_<id>`，字段全部是 `Value`；生成 `v_new_<id>()` 与
  `v_make_<id>(...)`，省略字段用 `v_zero(tag)` 初始化（`map` 字段为空 map，
  `[]T` 为空数组，`[N]T` 为长度 N 的固定数组，嵌套固定数组逐槽递归）。
- 字段元数据由 Parser 按 `(struct, field)` 记录 `FieldMeta(public, mutable,
  embed, module)`，模块合并时按限定名复制；`sem` 用 `field_path` 把 `u.name`
  解析为 `u.Person.name`，`CGen.field_lvalue` 生成嵌套 `S_x` 指针链，字段赋值和
  方法提升都复用这条路径。嵌入字段在 C 里就是名为 `Person` 的普通字段，不额外
  改布局；`&T` 嵌入、嵌入环与非 struct 嵌入在解析或语义阶段拒绝。
- 方法按 `fn_m_<id>_<name>` 生成，接收者是第一个 `Value` 参数；值接收者额外生成
  `v_copy_<id>(Value)` 做浅拷贝，`mut` 接收者直接传原结构体。
- 每个结构体额外生成内部 `v_auto_str_<id>`（默认 `S{field: value, ...}`）；没有显式
  `del` 的结构体生成 `v_auto_del_<id>`（字段重置为零值）。显式 `str`/`del` 在调用点
  优先；`S.new()` 有显式 `new` 时用新零值对象作为接收者调用显式方法，否则直接调用
  已有的 `v_new_<id>()`。
- `main` 包装把 OS 的 `argv` 原样搬进 `g_argc/g_argv`：`arg(0)` 是 exe，`arg(1)` 起
  就是用户参数，与 V 一致（v0.4.0 之前会先把源文件路径插进 `argv[1]`，为了对齐解释器
  的 `arg(1)` 视图，现已取消；需要旧视图的调用方自己把源路径当第一个参数传进去）。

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

复制过去的 `funcs.c` 不是整份目录，而是**按可达性裁剪过的子集**（`rt_trim.py`）：
以生成 C 中出现的标识符为根，对运行时函数定义做名字闭包，未被程序触达的辅助函数
不再写出。声明、typedef、宏、静态表和其它非函数片段永远保留，它们提到的符号也算
根，因此格式化表、接口分派表指向的函数不会被误删。TinyCC 没有函数级死代码消除，
unity build 又要求整份运行时同处一个翻译单元，所以这一步只能由生成器完成。
实测 `examples/basics/hello.v` 45,056 → 19,968 字节（95 个辅助函数保留 27 个），
闭包用例 49,152 → 26,624 字节，输出逐字节不变。

这种 unity build 布局适合当前单翻译单元的后端：避免维护头文件与声明同步，
也让 `-O2` 能看到运行时和业务代码的全部调用关系。模块加载发生在生成 C 之前，
多个 `.v` 会先合并成一个 AST，仍只产出一份 C。等增量编译落地后，再把
`funcs.c` 拆成多个 `.c` 片段并保持同样的直接 include 方式。

### 求值顺序：有副作用的操作数落临时变量

C 只保证 `&&`/`||`/`?:`/逗号这些运算符内部的顺序，**函数实参的求值顺序是未指定的**：
TinyCC 从左到右，GCC（x86-64，`-O0` 也一样）从右到左。直接照抄源码结构会踩坑：

```v
println('e1=${fs.parse(argv)} ${fs.error()}')   // 展开成 v_add(v_add(...), ...)
```

GCC 会先算 `fs.error()` 再算 `fs.parse(argv)`，读到的是解析前的旧状态。

因此 `CGen` 对每个操作数做一次判定：**不纯**（可能调用函数、可能读写全局）就落成
`Value v_seq_N = <expr>;` 语句，按源码顺序插在它本该被求值的位置，表达式里只用临时
变量名；**纯**操作数（字面量、变量、enum 值、字段读取、`len`）保持内联，不为它们
付临时变量的代价。语句是追加写出的，所以"生成表达式时顺带吐出的语句"天然就是源码
顺序。

覆盖面：多段插值的每个 part、二元运算两侧、定参/变参实参、`args_for`、`call_values`。
两处必须留神：

- `&&`/`||` 的右操作数**不能**提前求值（会破短路语义），用 `no_hoist` 计数在生成右
  操作数期间临时关掉。
- `arr << f()` 的值走 `value_for`（数组元素类型转换），若右操作数再 hoist 一次就会
  调两遍；生成器先判 `<<` 的类型再决定要不要 hoist。这个坑代价最高：自举件自己编译
  时 `arr << expr` 遍地都是，`bin/vlang` 编任何输入都会挂成 `parse error`。

`selfhost/codegen.v` 必须逐字镜像（`seq_id`/`no_hoist` 字段、`istr_pure`、`hoist_expr`、
`method_args` 与 struct `push`、函数字段调用、接口方法调用四处实参循环），否则
`run_cgen_diff_tests.py` 会红。用例 `tests/c_only/control_flow/eval_order.v` 用"调用
轨迹"钉住左到右顺序，TCC 与 GCC 输出必须逐字相同。

## 用法

Linux/Unix：

```sh
# 默认：TCC / C99
./vcc.sh examples/basics/hello.v
./vcc.sh examples/basics/fib.v -o bin/fib

# release：优先 clang/gcc -O2
./vcc.sh examples/basics/fib.v -o bin/fib-release --release

# 显式选择编译器或回退 legacy
./vcc.sh examples/basics/hello.v --cc tcc
./vcc.sh examples/basics/hello.v --asm -o bin/hello-asm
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

新机器先准备本地工具链（`third/` 不入库）：

```powershell
python scripts\setup_tools.py --check
python scripts\setup_tools.py
```

```sh
python3 scripts/setup_tools.py --check
python3 scripts/setup_tools.py
```

后端级入口仍保留，便于只生成 C 或调试：

```sh
TCC=/path/to/tcc vlib/compiler/vcc_tcc.sh examples/basics/hello.v bin/hello-tcc
python3 vlib/compiler/vtcc.py examples/basics/hello.v -o bin/hello.c
python3 vlib/compiler/vtcc.py tests/language/diagnostics/err_immut.v --check

# 模块项目：入口文件所在项目根 + modules/<name>/ 或 <name>/
./vcc.sh examples/multi_file/main.v -o bin/modules-demo
python3 vlib/compiler/vtcc.py examples/multi_file/main.v --check

# 模块专项
python3 tests/run_module_tests.py
python3 tests/run_module_tests.py --cc gcc
```

## IR 优化层（默认开启）

`vlib/compiler/viropt.py` 位于 `Parser` 与 `CGen` 之间：它不直接改写 C 文本，而是
先把表达式降成带临时寄存器的三地址 IR，优化后重建 AST，再交给现有 CGen。当前
是保守的第一版，不是完整的 CFG/SSA 优化器：

1. **表达式三地址 IR**：`bin`、`un`、`len`、`index`、`field`、`push`、`call`、
   `methodcall`、`array`、`map`、`slice`、`in`、`structlit` 各自产生临时值；只对
   `int` / `bool` / `str` 字面量折叠。
2. **常量折叠**：整数 `+ - * / %`、比较、一元 `- !`；字符串 `+ == !=`、关系比较、
   `len`。除零、64 位有符号溢出、非布尔 `&&`/`||` 一律不折叠，留给运行期。
3. **语句级常量传播**：`vardecl` / `assign` / `set` 记录字面量；`inc`、字段/下标写、
   循环体、`for-in` 循环体、嵌套 block 交叉赋值会使事实失效。`if` 条件为常量时只保留实际分支。
   函数体与方法体走同一套 `StmtOpt`，`methodcall` 在 IR 中显式保留并递归优化接收者/参数。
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

## C-only 类型层与容器

`sem.py` 在 `Parser` 之后、`viropt` 之前运行，构建作用域符号表并检查：重复声明、
函数/字段/条件/参数数量、数组与 map 索引赋值、返回类型和循环控制。它只拒绝
“类型已知且冲突”的情况；未知类型不报错，因此不会阻断后续渐进式类型推导。

```v
mut m := {'a': 1, 'b': 2}
m['c'] = 3
println(m['a'])
println('b' in m)

a := [10, 20, 30, 40]
s := a[1..3]
for i, x in s {
	println(i)
	println(x)
}
```

语义约定：

- `map` 键先支持 `string` / 整数 / `bool`；缺失键返回该 map 首次写入值类型的零值，
  空 map 默认 `int` 零值。`println` / `str` 按键序并在同键时按值、槽位兜底；
  `for-in`、`keys()` / `values()` 使用同一键序（同键按槽位）。`m.delete(key)` 要求
  可变 map，键不存在时静默返回；遍历期间仍不要修改 map。
- 切片是副本；字符串切片按 UTF-8 字节下标，越界是运行期错误。
- `for-in`：单变量在数组/字符串给元素，在 map 给键；双变量在数组/字符串给
  `(index, value)`，在 map 给 `(key, value)`。
- 字符串插值：`$name`、`${expr}` 与 `\$`；`${}` 可包含完整表达式和嵌套花括号，
  结果统一为 `string`，非字符串子表达式走自动 `.str()`。`$obj.field` 简写尚未支持。
- 字符串方法：`.contains/starts_with/ends_with` 返回 `bool`；
  `.to_upper/to_lower/trim_space/replace/repeat/substr` 返回 `string`；
  `.split` 返回 `[]string`，`.index` 返回 `int`。方法按字节处理，ASCII 大小写转换，
  `substr` 夹取边界，`replace` 全替换，`index` 未找到 `-1`；参数数量/类型由
  `sem` 检查。
- 结构体方法：`fn (p S) name(...)` 为值接收者，方法内不可变，调用时复制结构体；
  `fn (mut p S) name(...)` 直接修改调用方，调用点必须是 `mut` 根变量下的变量、
  字段或下标。方法可链式调用，也可在数组/切片元素、map 值上调用。
- 字段修饰：默认私有不可变；`mut:` 私有可变、`pub:` 公有只读、`pub mut:` 公有可变，
  内联修饰只覆盖当前字段。同模块可读写私有字段，跨模块读私有字段报
  `private to module`，写只读字段报 `cannot assign to immutable field`。结构体
  字面量可按名初始化任意字段，写入才检查可变性。
- 方法提升：`u.label()` 在 `User` 无 `label` 时沿嵌入字段递归查找；值方法复制叶子
  结构体，`mut`/`&S` 方法要求根变量与路径字段均可变。方法值提升通过 `v_bind_*`
  绑定嵌入接收者。
- 接口：`interface Name { method(params) Ret ... }` 在 Parser 中生成
  `InterfaceDecl`/`InterfaceMethod`；方法签名不需要接收者，解析时分号可省。`sem`
  校验接口方法类型、实参数量/类型，并在赋值、函数实参和 `return` 时用
  `implements_interface` 检查具体结构体是否具备同名、同参数类型、同返回类型且
  非 `mut`/非 `&S` 的方法；缺失实现报 `struct S does not implement interface I`，
  未初始化接口值报错。`CGen.interfaces_code` 为每个接口方法生成
  `fn_iface_<interface>_<method>(Value recv, ...)`，按 `recv.tag == 100 + sid`
  分派到具体 `fn_m_<sid>_<method>`；值接收者在分派前用 `v_copy_<sid>` 复制。
  接口方法调用按静态类型识别，因此 `mut s Speaker = Dog{}`、接口参数和接口返回
  都能得到动态派发。跨模块 `pub interface` 由 `modules.py` 限定为
  `module.Name` 并合并。首批限制：接口方法只能是值接收者；接口暂不能作为结构体
  字段、数组元素或 map 值的静态类型；不支持接口到具体类型的下转。
- 自动方法：每个 struct 都可调用 `.str()` / `.new()` / `.del()`，显式同名方法优先。
  `.str()` 零参数返回 `string`，嵌套结构体优先用其只读零参数 `str()`；它是唯一隐式
  触发的自动方法：`println/print/eprintln` 的结构体参数、`str(p)` / `string(p)`、带
  字符串操作数的 `+`、声明为 `string` 的函数/方法实参、`string` 返回值，以及写入
  `string` 变量/字段/数组元素/map 键/map 值和结构体字面量 `string` 字段的赋值，都按
  静态类型生成 `p.str()`；`map[string]V` 的键查找与 `in`、`[]string` 的 `.push()`、
  `read_file`/`write_file`/`append_file` 的字符串参数同样转换（仅使用值接收者、零参数、
  返回 `string` 的显式 `str()`，否则自动 helper）。`CGen.type_of` 负责字符串表达式
  推断，`field_repr` / `string_arg` / `print_arg` / `value_for` 负责结构体转换；
  `sem.Analyzer.compatible` 在目标为 `string` 时接受结构体实参。运行期通过
  `g_struct_str` 钩子与 `v_struct_str_dispatch` 按 `sid` 分派，数组、map（输出
  `{key: value}`）和嵌套字段中的结构体同样输出 `S{...}`，无注册时仍回退 `<struct>`。
  显式 `str()` 内转换自身类型时强制自动 helper，防止递归。
  `.new()` 有显式版本时调用显式方法（类型级调用传入新建零值对象），否则零参数生成
  零值对象；`.del()` 只接受 `mut` 接收者，把字段重置为零值，不释放 C 分配、不递归
  清理嵌套对象。`.new()` / `.del()` 不会被隐式触发。
- 声明：`const` 进入 `const_exprs`，`sem` 拒绝用户函数调用/普通变量引用并按依赖拓扑
  排序、推断类型；`CGen` 生成 `static Value` 与 `init_consts()`。`type Name = Existing`
  由 `resolve_type()` 递归展开数组/固定数组/map/别名链，`sem.norm()` 与 CGen 统一
  规范化字段、参数、返回和方法接收者；别名不产生新 C 类型。`enum` 用
  `200 + enum_id` 标签区，`v_enum` 保存成员整数，`g_enum_str` 分派成员名；打印、
  `str`、容器元素与 map 数值键均输出成员名，零值取首成员，只允许同类型比较和
  `.str()`。前向别名、enum 基类型、重复数值检查与 enum/整数互转尚未实现。
- `match`：Parser 识别 `match` 语句/表达式、逗号多值与 `...`/`..` 区间；`sem.check_match`
  校验模式类型、重复模式、`else` 位置、enum 穷尽性、表达式分支单表达式与结果类型。
  语句主体先存局部 `Value`，再生成 `if/else if` 链；表达式生成局部 `Value` 与分支
  赋值，避免 TCC 对 `Value` 聚合类型的三目运算 ABI 缺口。表达式主体限变量、字段/
  下标、字面量或 enum 值，防止重复求值；常量变量/绑定模式/struct 解构/guard 尚未实现。
- `defer`/`assert`：`defer` 限函数体顶层，函数返回前倒序执行；显式 return 先把返回值
  存入 `v_ret_<uid>`，跑完 defer 再返回。`assert` 生成 `v_truth` 检查与
  `v_assert_fail` 调用，失败退出码 2；defer 内控制流由 `sem.in_defer` 拒绝。
  块级 defer、条件 defer、assert 源位置尚未实现。
- `?T` / `!T`：类型注解保留前缀并递归解析基类型；首版只允许函数/方法返回，
  `sem` 拒绝可选参数与结构体字段。`error('msg')` 生成 `v_error`（`T_ERR=6`），
  可选值用 `Opt { ok, val, err }`（`T_OPT=5`），成功/失败分别由 `v_opt_ok` /
  `v_opt_err` 包装。`expr?` / `expr!` 由 `propagate` 先检查 `ok`，失败时原样返回，
  成功时取出 `val`；`expr or { fallback }` 生成 `opt_val` / `opt_item` 局部值并按
  `ok` 选择，首版回退块仅支持单表达式。可选函数中的普通 `return` 包成
  `v_opt_ok`，`return error(...)` 包成 `v_opt_err`，自然结束返回
  `VMSG_OPT_MISSING_RETURN`。`?` 与 `!` 共用运行期表示，`err` 绑定、多语句 `or`
  块、可选局部变量/容器元素尚未实现。
- 模块：每个文件可声明 `module foo`；`import foo` 默认别名 `foo`，`import foo.bar`
  默认别名 `bar`，`as` 可覆盖。查找顺序为标准库 `vlib/<module>/*.v`、当前目录
  `<cwd>/<module>/*.v`、项目根 `<root>/<module>/*.v`，入口目录与
  `modules/<module>/*.v` 作为兼容回退；也支持单文件 `<module>.v`。`v.mod` 最近祖先目录为项目根，
  存在时聚合根目录 `.v` 为 `main`。模块目录必须同名，循环导入输出完整链路；
  跨模块导出 `pub fn` / `pub struct` / `pub const` / `pub type` / `pub enum`。
  限定名在合并 AST 中统一为 `foo.name`，C 侧把点号替换为 `__`。字段按
  `FieldMeta` 的模块名检查跨模块可见性，`pub mut` 可跨模块写；方法按 `pub`
  检查。`v.mod` 依赖字段尚未实现。
- 这些语法是 `c-only`；解释器、Legacy AOT、`vgen` 未实现，能力矩阵见
  [status.md](status.md)。Legacy AOT 对方法声明显式报
  `struct methods are C-only; use the C backend`。

## C FFI 与 `vlib`

`fn C.name(args) ret` 是声明而非 V 函数：parser 接受点号函数名，`C.*` 不解析函数体，
sem 只检查参数/返回类型并跳过返回路径检查，modules 合并时保持规范名 `C.name`，
`Resolver.call_name` 对 `C.` 前缀直接放行。CGen 生成两层：

```c
extern double sqrt(double);
Value fn_C__sqrt(Value a0) {
    double r = (double)sqrt((double)v_to_d(a0));
    return v_float(r);
}
```

- `#include <header>` / `#include "header"` 由 parser 收集，模块合并时按加载顺序去重，
  生成在 `#include "funcs.c"` 之前，因此头文件声明可先于 `Value` 运行时。
- 类型映射：`int`→`int`、`i8..u64`→对应 C 整型、`f32/f64`→`float/double`、
  `bool`→`int`、`string` 参数→`const char*`、`string` 返回→`char*`（空指针转空串）、
  `voidptr`→`void*`、`void` 仅作返回。整数/浮点从 `Value` 拆箱，返回值重新装箱。
- `vcc.py` 在非 Windows 链接阶段追加 `-lm`；Windows TCC/GCC 由 CRT 直接解析数学符号。
- `vlib/math` 的 `sqrt/pow/floor/ceil` 走 FFI，`abs/min/max/pi` 用纯 V；`vlib/os` 的
  `read_file/write_file` 通过 `crt/funcs.c` 的 `v_ffi_read_file` / `v_ffi_write_file`
  普通 C 字符串 shim 复用核心 IO，避免模块内同名递归。
- 限制：无变参、回调、C 结构体按值/指针字段、`#flag` 自定义链接参数；`string` 返回
  的生命周期由运行时分配，暂不回收。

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

## 运行时拆分与静态库缓存：实测结论（2026-12-10，不采纳）

roadmap 里原计划把 `crt/funcs.c` 拆成多翻译单元 + 静态库缓存，把单二进制压到
per-function 粒度。三种原型都试过了，结论是**在现有工具链上不划算**，按原样不做。

| 方案 | `hello` 体积 | 说明 |
|------|--------------|------|
| 当前：文本裁剪 + 单 TU | **22,016 B** | `rt_trim` 只保留可达 helper，41/129 |
| 裁剪后运行时独立 TU + 对象缓存 | 23,552 B | +7%，多一个 TU 就多一份 PE 对齐填充 |
| 全量运行时按函数拆 129+ 个对象 + `tcc -ar` 归档 | 87,040 B | 表被 globals TU 牵出，且每对象都带对齐 |
| GCC `-O2` 单 TU（对照） | 95,226 B | 与拆分无关，是 CRT/库差异 |

三个原因：

1. **TCC 没有函数级 DCE**：没有 `-ffunction-sections` / `--gc-sections`，想做到
   函数粒度只能物理拆分，而 PE 输出按对象对齐，拆得越细 padding 越多——体积反而涨。
2. **运行时全是 `static`**：`g_struct_str`、`g_enum_str` 这类函数指针变量还与生成代码
   同名，跨 TU 必须做 header 手术（extern 化、per-program 过滤、tentative definition
   处理），风险远大于收益。
3. **文本裁剪已经等价于 per-function 粒度**：`hello` 只留 41/129 个 helper，
   `fib` 留 44/129，二进制里没有任何未用运行时。

所以体积这条线由两件事兜住：`rt_trim.py` 的可达性裁剪（按函数）+ `make test-size`
的门禁（基线 22,016 / 25,600，超 2% 或超硬上限即红）。真正还值得做的缓存是
“源文件哈希 → 跳过重编”，那是 roadmap 里单独的一条（编译缓存/增量构建），
与本项无关——它已在 v0.4.0 落地为 `vlib/compiler/vcache.py`，说明见
[docs/build-cache.md](build-cache.md)（`hello` 162 → 67 ms、`codegen.v` 879 → 97 ms）。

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

TCC=/tmp/tcc-install/bin/tcc python3 tests/run_c_only_tests.py
# 60 passed, 0 failed (compiler: /tmp/tcc-install/bin/tcc)

python3 tests/run_c_only_tests.py --cc gcc
# 60 passed, 0 failed (compiler: gcc)

PATH=/tmp/tcc-install/bin:$PATH python3 tests/run_module_tests.py
# 36 passed, 0 failed (compiler: /tmp/tcc-install/bin/tcc)

python3 tests/run_module_tests.py --cc gcc
# 36 passed, 0 failed (compiler: gcc)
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

python tests\run_c_only_tests.py
# 272 passed, 0 failed (compiler: third\tcc\tcc.exe)

python tests\run_c_only_tests.py --cc gcc
# 272 passed, 0 failed (compiler: ...\w64devkit\bin\gcc.exe)

python tests\run_module_tests.py
# 83 passed, 0 failed (compiler: third\tcc\tcc.exe)

python tests\run_module_tests.py --cc gcc
# 83 passed, 0 failed (compiler: ...\w64devkit\bin\gcc.exe)
```

覆盖：

- 基础：`hello`、`t1`、`t2`、`t3`、`fib`、`fizzbuzz`、`strings`、`loopctl`、`decl`、`core`、`exit42`、`eprint`；
- 数组与结构体：`array`、`struct_aot`、`struct_types`、`struct_zero`、`struct_array_zero`、`multi_index`；
- 数值/零值：`float_types`、`zero_values`；
- 文件与循环：`fileio`、`for_c`；
- 参数：`args`（`argc/arg()` 与解释器一致）。

**已验证**：Linux TinyCC 0.9.28rc、Windows TinyCC 0.9.27、Linux gcc 11.4、
Windows w64devkit GCC 15.2 均实际编译并运行 23/23；IR 专项在 Linux 与 Windows、
TCC 与 GCC 下均为 7/7；C-only 在 Linux TCC 0.9.28rc、Linux gcc 11.4、Windows
TinyCC 0.9.27 与 Windows w64devkit GCC 15.2 上均为 272/272（含字符串插值、11 个
字符串方法及 `const`/`type`/`enum`/`match`/`defer`/`assert`、完整可选类型与
`none` 分支收窄、嵌套容器、方法值、字段修饰与嵌入、接口、sum type、泛型函数与
泛型结构体、`$if T is` 编译期类型分派、函数值与闭包、默认参数与可变参数、`unsafe`/`voidptr` 与 `vlib/runtime` 的裸内存访问，以及诊断位置）；模块专项
Windows TCC/GCC 为 83/83，Linux TCC 0.9.28rc 与 Linux gcc 13.3 为 83/83（32 个成功用例 × 优化开关 + 19 个诊断，
含 FFI、七个 `vlib` 用例（含文件系统、`strings.Builder`、拷贝排序、`runtime` 分配器）、跨模块 `pub fn` 作值与跨模块 `$if T is`），官方 conformance 19/19（Windows 实时差分与 Linux golden-only 一致），
Linux AOT 25/25 与 `make test` 全绿；`selfhost/lex.v`（本子集重写的词法器）与
Python 版逐 token 差分，全仓库 393 个 `.v` 一致；`selfhost/parse.v`（本子集重写的
语法分析器）与 `tests/dump_ast.py` 的 AST 树逐行差分，同一批文件 368 例一致、
25 例诊断夹具两侧同时拒绝；`selfhost/codegen.v`（本子集重写的 C 生成器）与
`vtcc.py --no-opt` 的产物逐字节比对，F3-6 收官后 180 个文件全部一致、0 差异、
0 个 `unsupported`（原先是剩余 27 个构造：lambda 5、interface 5、多返回值 8、
内建方法与嵌入字段 9，现已全部补齐），且 `selfhost/codegen.v` 生成的 C 与
Python 侧产物哈希相同，即 V 版生成器能生成自己；import 模块合并已由 `selfhost/vmodules`（`modules.v` +
`messages.v`）承接，覆盖 `v.mod` 校验、七段模块查找、声明合并与名字限定；
泛型单态化（泛型函数/结构体/方法、`$if T is` 分派、嵌套实例化）由
`selfhost/vtypes`（`types.v`）承接。
Windows 本机自举的 `bin\v001.exe` 已通过解释器 20/20
与功能 11/11。
**尚未完成**：Linux 上的 TinyCC 0.9.27 稳定版未单独回归；Windows 的两套工具链
都是本地工具链，二进制未纳入仓库。

## 已知限制

1. **内存不回收**：字符串、数组、结构体全部 `malloc/calloc`，没有 arena/GC；长驻进程会泄漏。这是 P3 运行时的工作，不是当前后端的验收项。
2. **类型检查仍是最小层**：`sem.py` 已检查作用域、函数签名、字段、条件、容器下标/赋值、赋值兼容、接口实现与返回路径，并输出 `file:line:col` 诊断和未使用局部变量/导入告警；没有完整推导，泛型只做单态化（函数与结构体，约束靠 `$if T is` 静态分派裁剪分支），sum type 只检查声明/构造/`is`/`as`/收窄/穷尽，未知类型会被放行。解释器/AOT/vgen 尚未回填这套检查。
3. **容器、方法、字符串与模块扩展是 C-only**：`map`、切片、`for-in`、结构体方法、字符串
   插值/方法、模块导入没有回填旧端；map 已支持 `delete`/`keys()`/`values()`，格式化与遍历按
   确定键序；切片是副本而不是共享视图，字符串按字节下标。字符串方法同样按字节：
   大小写只转换 ASCII，`substr`/`split` 不按 Unicode 字符切分。方法已支持 `&S`
   指针接收者、`pub` 可见性与非 `mut` 接收者的方法值（`f := p.method`），接口只支持
   值接收者且暂不能作为字段/数组元素/map 值的静态类型，仍不支持同名多签名重载和
   `mut` 接收者方法值；`push`/`len` 方法名与内建成员
   语法冲突。结构体比较仍未实现：`==`/`!=`/`<`/`<=`/`>`/`>=` 在语义阶段报错，需逐字段
   比较；不支持字段级 `mut`/`pub` 块与结构体嵌入。自动 `.del()` 只做字段清零，不是析构函数；
   自动 `.new()` 只生成零值对象，显式 `new` 才可接参数。模块首版无 `pub` 字段、
   `v.mod` 依赖字段与增量编译。
4. **结构体 ABI 不是 C ABI**：字段是 `Value` 盒子，不是按 V 类型布局；因此暂时不能把结构体直接传给 C 库。后续 hosted ABI 需要区分“V 内部布局”和“C FFI 布局”。
5. **`sdump()` 是空操作**：C 后端不生成 schema 表；当前只保证不报错，不保证输出。
6. **诊断文本比解释器少**：运行期错误统一走 `v_die()`，按 `crt/messages.h` 的
   `VMSG_*` 输出；编译期错误走 `messages.inc`。消息数量仍比解释器少。
7. **模块只覆盖 C/TCC 首版**：支持模块查找根、`module`/`import`/`pub`/`v.mod`、
   别名、循环检测与限定名改写，并导出 `pub const/type/enum/interface` 与 `pub` 方法；尚无 `pub` 字段、
   `v.mod` 依赖/锁文件、增量编译和跨模块常量折叠。解释器、AOT、`vgen` 不跟随模块语法。
8. **Windows x64 可变参数 ABI**：TinyCC 0.9.27 对“结构体经 `...` 传递”支持不完整，
   `println/print/eprintln` 已改为传 `Value[]` 数组，避开该缺口；这是 Windows
   能通过 23/23 的关键修复。
9. **C99 边界**：Linux 0.9.28rc 与 Windows 0.9.27 已通过当前回归；更多 C99
   语法仍需随用例扩展继续验证。
10. **IR 是保守第一版**：只有表达式三地址 IR + 语句级常量环境，没有 CFG/SSA、
    完整 DCE、内联、循环不变量外提；不推断非字面量类型，也不改写 `x + 0`。
11. **`match` 是首版**：模式只支持字面量、enum 成员、整数闭区间与多值；不支持
    常量变量、绑定模式、struct 解构、guard 和范围重叠检测。表达式主体禁止调用，
    表达式分支只能写单个表达式；非 enum 表达式必须写 `else`。
12. **闭包是首版**：捕获按值快照，捕获结构体是浅拷贝（与 V 深拷贝语义有差）；
    捕获环境用 `malloc` 分配且不回收；闭包内不能 `break`/`continue` 外层循环；
    隐式捕获列表（不写 `[...]`）与 `fn` 类型零值声明是本子集的超集，官方 V 分别报
    “must be explicitly listed as inherited variable” 与语法错误；泛型函数仍不能
    取为函数值。
13. **`$if` 只做类型分派**：`$if T is Type` 在单态化时选出分支，未选中分支不参与
    类型检查，因此可以当“约束”用；但 `$if x > 3`、`$if T is $int`（comptime 常量/
    字段/别名）都还不支持，`$if` 也不能出现在非泛型函数里（报
    “unexpected generic variable in non-generic function”）。分支裁剪后若循环变量
    只被丢弃的分支使用，会报未使用变量告警（官方发 notice，不报 error）。

## 下一步

按优先级：

1. **release 优化链路进 CI**：Linux 用 clang/gcc `-O2`，Windows 用
   `third/pygcc` 的 w64devkit GCC；把 `vcc --release` 的产物体积与运行时间纳入基准。
2. **把 TCC 纳入 CI 矩阵**：Linux `tcc` 与 Windows `tcc.exe` 各一条，避免只靠 gcc 验证。
3. **扩展 vlang IR 优化层**：在现有常量折叠/传播/死代码删除之上，加 CFG/SSA、内联、
   循环不变量外提；TCC 仍做最后的代码生成。
4. **C-only 能力继续收口**：字符串补 `$obj.field` 简写、`last_index`/`trim_left`/`trim_right` 等常用方法；声明侧补前向别名、enum 基类型与重复数值检查；`match` 补常量变量/绑定模式、struct 解构与 guard；模块补 `pub` 字段/方法与 `v.mod` 依赖；再把 `sem.py` 的检查回填解释器/AOT/vgen，最后晋级共享子集。
5. **运行时分层**：先把 `Value`/`Arr`/字符串提取成独立 C 运行时文件，再引入请求级 arena；为 P3 GC 留接口。
6. **接 C FFI 的第一块**：用 `sqlite3` 或 `getaddrinfo` 做一个最小 hosted 示例，验证“生成 C + 链接系统库”这条链路。
7. **与 roadmap P2 对齐**：模块、类型系统、hosted ABI 进入 P2；在完成前不要宣称“全栈可用”。

## 与 roadmap 的关系

`roadmap.md` 的 P2 把 hosted 后端列为“类型系统 + 后端”阶段。当前完成的是
“共享前端 → C99 → TCC 默认”的最小闭环，属于 P2 的入口，不是 P2 完成。P2 仍需要：

- 模块化前端与符号表：C/TCC 首版已完成模块发现、`v.mod`、可见性与 AST 合并，并导出 `pub const/type/enum`；P2 继续补 `pub` 字段/方法与依赖；
- 真正的类型检查（参数、返回、字段、数组元素）；
- hosted ABI 与 C FFI；
- 运行时 arena/GC 接口；
- 官方 V 0.5.2 的 conformance 对照。

在这些完成之前，C 后端是默认的 beta 路径，但不是“全栈可用”的完成状态。


