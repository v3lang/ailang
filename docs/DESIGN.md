# vlang 设计说明

## 设计原则：One Policy Principle

V 语言主张“同一件事只有一种做法”（there's only one way of doing things）。vlang 用 **One Policy Principle（唯一做法原则）** 约束设计：

- **共享子集**在解释器、C/TCC 默认后端、Legacy AOT `vc.py`、`vgen` 四端给出同一种语义，不设静默特例。
- **实验特性**必须记为 `c-only`，在能力矩阵中列出，其他端明确报不支持；成熟后晋级共享子集，而不是长期偷偷分叉。
- 同一种能力只保留一条实现路径和一个对外写法，不为兼容性堆叠等价分支。
- 共享语义变更必须四端同步、同一组回归同时通过；`c-only` 变更必须通过独立测试，晋级时补齐全套回归。

这条原则体现在后文的零值规则、结构体布局、数组头和错误消息目录：规则只有一份，后端只做各自的机械展开。

## 1. 为什么是解释器

vlang 的目标是"能被读懂的最小实现"，而不是极致性能（v0.6.0；本节保留 0.1.x 时代的
设计动机，当前主线是 C 后端，见 `tcc-backend.md`）。解释器省掉了寄存器分配、
代码生成、重定位、ELF 写出等一整层工作，却仍然完整覆盖"源码进、程序跑"的闭环。
因此数据流是：

```
源码字节 → token 数组 → AST → 遍历执行 → 系统调用输出
```

## 2. 内存布局（全部在 .bss，静态分配）

| 区域 | 大小 | 说明 |
|------|------|------|
| `tok_buf` | 8192 × 24 B = 192 KB | 每条 token：kind / value / len |
| `node_buf` | 16384 × 40 B = 640 KB | AST arena，节点 5 个 qword：kind,a,b,c,d |
| `fn_buf` | 128 × 160 B = 20 KB | 函数描述符：name,len,nparams,body,params[8] |
| `heap_buf` | 32 MiB | 字符串与 `str()` 结果的 bump 分配器 |

字符串一旦生成就不再释放：解释器生命周期短，bump 分配比任何回收策略都简单可靠。
`rt_alloc` 把请求按 16 字节对齐后推进 `g_heap_cur`，越过 `g_heap_end` 就报
`out of memory` 并以退出码 2 终止。

## 3. 栈帧模型

每个函数调用分配一个 3856 字节的栈帧（在真实栈上 `sub rsp, FRAMESZ`）：

```
+0   parent frame 指针（当前实现固定为 0：无闭包、无全局作用域）
+8   槽位数
+16  96 个槽，每槽 40 B：name 指针 / name 长度 / 值标签 / 值 / 可变标记
```

变量查找沿 `g_cur_frame` 链走，先比长度再逐字节比较名字。
赋值语句 `x = e` 先做查找：找到就检查槽位的"可变标记"，为 0 则报
`cannot assign to immutable variable`；找不到就在当前帧尾部 `frame_bind` 一个新槽，
但标记为不可变。因此 `x = 3` 只声明一次，后续修改必须用 `mut x = 3`（或 `mut x := 3`）。
`x++` / `x--` 走同一条检查，函数参数也按不可变绑定（与 V 语义一致）。
值统一表示为 `(tag, data)` 二元组：

| tag | 含义 | data |
|-----|------|------|
| 0 | int | 整数本身 |
| 1 | string | 指向 NUL 结尾字符串 |
| 2 | bool | 0 / 1 |

执行状态用整数返回：`0 OK`、`1 BREAK`、`2 CONTINUE`、`3 RETURN`，
返回值放在 `g_ret_tag / g_ret_data / g_have_ret`。

## 4. 词法与语法

词法器逐字节扫描，跳过空白与 `//` 注释，识别标识符/关键字（关键字表用
`(ptr,len,id)` 三元组做线性比较）、整数（十进制与 `0x`）、字符串（转义在
拷贝时展开）、多字符运算符（`:= == != <= >= && || ++ --`），其余单字符按 ASCII
直接作为 token kind。

解析器是经典优先级爬升的递归下降：`|| → && → 相等 → 比较 → 加减 → 乘除模 → 一元 → 后缀(.len) → 原子`。
AST 节点直接写在 `node_buf` 里，用整数下标当指针用，因此不需要回收器。

V 的 `if` 不带括号，解析器同时兼容 `if cond {` 与 `if (cond) {` 两种写法。

## 5. 运行时

- `rt_write` 走平台 `SYS_WRITE`；`rt_read_file` 用平台 `SYS_OPEN/SYS_READ` 把整个文件
  读进 1 MiB 缓冲，读满后 NUL 终止（超过 1 MiB 会截断）。
- 所有面向用户的诊断文本集中在 `messages.inc`，由 `rt.s` include；模块只引用
  `msg_*` 符号。AOT 前端 `vc.py`、C-only 的 `sem.py` / `vtcc.py` 启动时解析
  同一个文件的 `.asciz`，通过 `V001_MESSAGES` 可切换到翻译目录。C 运行时的
  `v_die()` 文案单独集中在 `crt/messages.h` 的 `VMSG_*` 宏。翻译时替换字符串
  内容而不改符号/宏名，详见 `i18n.md`。
- `rt_itoa` / `rt_str_concat` 用 bump 分配器申请结果字符串，`rep movsb` 拷贝。
- `rt_print_int` / `rt_print_val` 负责按值标签分派输出。
- 错误统一走 `rt_error`（NUL 结尾消息 + 退出码 2）、`rt_error2`（消息 + `": "` + 片段）、
  `rt_error3`（消息 + `" at token "` + 序号）。

## 6. 踩过的坑（改代码前请先读）

**a) GAS Intel 语法里 `mov reg, 符号常量` 是"读绝对地址的内存"。**
`.equ TK_STR, 3` 之后写 `mov rsi, TK_STR`，汇编出来是 `mov 0x3,%rsi`，
一执行就 SIGSEGV（`si_addr` 恰好等于常量值）。修法：常量后面加 `+0`
（`mov rsi, TK_STR+0`），或写 `offset TK_STR`，强制走立即数路径。
本工程对 `vlib/compiler/*.s` 里所有常量操作数统一加了 `+0`。

**b) `+0` 会破坏乘法表达式的运算符优先级。**
`NODEMAX+0 * NODESZ+0` 实际等于 `NODEMAX + (0*NODESZ) + 0`，于是
`.zero NODEBYTES` 只分配了 16384 字节，函数表写穿到堆指针上，
表现为 `t1.v` 报 `undefined function: add`、`fib.v` 报 `out of memory`。
修法：在 `v001.inc` 里预先算好 `TOKBYTES / NODEBYTES / FNBYTES` 三个常量，
不再在指令或 `.zero` 里写乘法。

**c) 字符串必须用 `.asciz`，长度要减一。**
`.ascii` 不会补 NUL，`rt_strlen` 会读穿；`.equ X_len, . - X` 会把结尾 NUL 算进去。

**d) 标签不能和寄存器同名。** 曾用 `sp:` 当标签，和 `sp` 冲突。

**e) `.section .note.GNU-stack` 只能出现在文件末尾。**
中途插入会把后续代码归到 note 段，链接报 `defined in discarded section`。

**f) `ld` 链接的 freestanding 程序没有 crt0。**
`_start` 拿到的 `rsp` 就是 argc/argv；不要调用任何 libc 符号。

## 7. 默认 C/TCC 后端（vtcc.py）

`vlib/compiler/vcc.py` 是默认驱动：它调用 `vtcc.py` 把 `vc.py` 产出的同一 AST
降成单文件 C99，再交给 TinyCC 编译。默认模式用 `-O0` 换取快速迭代；`--release`
优先 clang/gcc 的 `-O2`，只有 TCC 时退回 TCC `-O2` 并明确警告其优化能力有限。

- **不复制前端**：`vtcc.py` 直接 `import vc`，使用 `lex()`、`Parser`、`parse_program()`。
- **运行时模型**：`Value` 保留 `(tag,data)` 语义；字符串 `char*`、数组 `Arr`、
  结构体 `S_<id>` 全部由生成代码自带，不依赖 `vc.py` 的汇编运行时。
- **自动结构体方法**：CGen 为每个 `S_<id>` 生成内部 `v_auto_str_<id>` 和（无显式
  `del` 时）`v_auto_del_<id>`；显式方法 `fn_m_<id>_<name>` 在调用点优先。`S.new()`
  有显式 `new` 时以新零值对象为接收者调用显式方法，否则复用 `v_new_<id>()`。
  `.del()` 只把字段重置为零值，不释放对象，因为当前 `Value` 没有所有权信息且可能
  别名共享。自动 `str` 是唯一隐式触发的自动方法：`println/print/eprintln`、`str/string`
  内建、字符串 `+`，以及声明为 `string` 的函数/方法实参、`string` 返回值、`string`
  变量/字段/数组元素/map 键/map 值赋值和结构体字面量的 `string` 字段，在静态类型为
  结构体时生成 `.str()` 调用；`map[string]V` 的键查找与 `in`、`[]string` 的 `.push()`、
  `read_file`/`write_file`/`append_file` 的字符串参数同样按目标类型转换。`CGen` 通过
  `type_of` 判定上下文，`string_arg` / `print_arg` / `field_repr` / `value_for`
  选择显式或自动 helper。`sem.Analyzer.compatible` 允许
  `expected == "string"` 时接受已知结构体类型。运行期由
  `v_struct_str_dispatch(sid, Value)` 按 `sid` 分派到同一个选择逻辑，`v_to_str` 与
  `v_print_value` 通过 `g_struct_str` 钩子调用它，因此数组、map 和嵌套字段中的结构体
  也输出 `S{...}`，而不再回退 `<struct>`。显式 `str()` 内部转换自身类型时强制自动
  helper，避免无限递归。
- **map 键序**：`v_map_key_cmp` 统一键的比较规则：两个数值键先按数值，否则按键
  渲染后的字符串，最后按原槽位兜底。`v_to_str` / `v_print_value` 的 map 分支用
  `v_map_sorted`（同键再按渲染后的值），`for-in` 用 `v_map_order` 只排键；两者都只
  收集 `used` 槽位，所以格式化与遍历顺序一致且稳定，不再依赖哈希槽。
- **map 删除与视图**：`v_map_delete` 采用线性探测的向后搬移删除，避免墓碑破坏
  `v_map_find` 的“遇到空槽即未命中”约定；`v_map_keys` / `v_map_values` 复用
  `v_map_order` 生成新数组，顺序与 `for-in` 一致。
- **数组与固定数组**：`[]T{}` / `[]T{...}` 生成 `v_arr_new` / `v_arr_make`；`[N]T{}`
  生成 `v_arr_fixed(N, elem_tag)`，`[N]T{...}` 生成 `v_arr_make(N, ...)`。固定数组
  仍用 `Arr`（`T_ARR=3`），但 `len == cap == N`，`sem` 禁止 `<<` / `.push()`。零值
  字段按元素类型递归：固定数组的固定数组用 `v_arr_make` 包 N 个独立的内层
  `v_arr_fixed`，避免共享同一数组头。
- **`<<` 双语义**：`sem` 按左值类型分流；动态数组要求根变量 `mut` 且元素兼容，
  生成 `v_arr_pushv`；整数生成 `v_shl`。`>>` 只做整数右移，生成 `v_shr`。`vc.py` 的
  `parse_shift` 插在比较与加减之间，`MULTI_OPS` 加入 `<<` / `>>`。
- **排序**：`.sort()` 生成 `v_arr_sort`（原地 `qsort`），`.sorted()` 生成
  `v_arr_sorted`（复制到新数组后排序）。运行期标量比较：字符串 `strcmp`，浮点
  按 `double`，其余按 `long long`；`sem` 只允许数值、`string`、`bool` 元素，
  `.sort()` 还要求根变量 `mut`。
- **字符串插值**：`vc.lex_string` 在字符串字面量里识别 `$name`、`$obj.field` 字段链、
  `${expr}` 和 `\$`，含插值时返回 `istr` token，载荷是 `lit` / `expr` 片段；
  `Parser.parse_primary` 用独立 `Parser(lex(raw))` 解析子表达式，并共享 `structs` /
  `func_params` / `func_returns` / `methods`，因此 `${p.x + f(a)}` 与方法调用都可用。
  CGen 对每个片段调用 `value_for("string", ...)` 再 `v_add`，静态文本与子表达式
  统一成 `Value`。
- **原始字符串**：`r'...'` / `r"..."` 由 `lex_raw_string` 直接返回 `str` token，
  不处理转义、不产生 `istr`；识别条件是 `r` 紧邻引号，普通标识符不受影响。
- **字符串方法**：`sem.STRING_METHODS` 是唯一注册表，登记参数类型、参数数量和返回
  类型；`sem` 与 `vtcc.method_call` 都从它出发，避免生成阶段另写一套白名单。运行时
  `v_str_*` 以 `char*` 为输入，按字节实现；`split` 返回 `[]string`，`index` 用
  `strstr`，`substr` 夹取边界，ASCII 大小写不触碰非 ASCII 字节。
- **hosted 入口**：用 libc 的 `printf`/`malloc`/文件 API；Windows 端 `main` 包装
  负责重建与解释器一致的 `argc/arg()`。
- **运行时布局**：通用运行时放在 `vlib/compiler/crt/funcs.c`，生成 C 以
  `#include "funcs.c"` 引入，与程序代码组成同一个翻译单元；`funcs.c` 的诊断
  文案来自相邻的 `messages.h`，`vtcc.py -o` 会把两个文件一起复制到产物目录。
- **兼容性缺口**：TinyCC 0.9.27 在 Windows x64 不能正确传递结构体 varargs，
  因此 `println/print/eprintln` 生成 `(Value[]){...}` 数组调用。
- **IR 优化**：`vlib/compiler/viropt.py` 在 CGen 前运行，表达式降为三地址 IR，
  做常量折叠；语句层做常量传播、常量条件分支删除和不可达删除。默认开启，
  `--no-opt` 关闭，`--stats` 打印统计。循环与嵌套 block 保守失效常量环境。
- **后续优化**：CFG/SSA、内联、循环不变量外提在 P2 继续加入；C 编译器
  继续负责寄存器分配与指令选择。

### 模块加载与 AST 合并

`vlib/compiler/modules.py` 是 C/TCC 后端的多文件入口，位于 `vtcc.generate()` 的单文件
解析分支之前：

```text
entry.v
  -> 向上查找最近 v.mod（项目根）
  -> Parser 解析头部 module/import
  -> 按查找根递归加载依赖，visiting/loaded 状态检测环
  -> 合并 funcs/structs/methods/consts/type aliases/enums，限定名为 <module>.<name>
  -> Resolver 改写调用、类型、结构体字面量、方法接收者、常量引用与 enum 成员
  -> 同一个 sem / viropt / CGen
```

- **查找顺序**：标准库 `vlib/<module>/*.v`、当前目录 `<cwd>/<module>/*.v`、
  项目根 `<root>/<module>/*.v`；入口目录与 `modules/<module>/*.v` 作为兼容回退。
  也接受对应根下的 `<module>.v` 单文件模块。目录存在但没有 `.v` 报 empty，
  找不到报 missing。
- **`v.mod`**：只解析 `Module { name: '...' }` 的 `name`；最近祖先目录即项目根。
  有 `v.mod` 时，根目录所有 `.v` 聚合为 `main`；没有时只编译入口文件。
- **可见性**：`pub fn` / `pub struct` / `pub const` / `pub type` / `pub enum` 才进入
  跨模块导出表；未导入别名、私有声明、重复声明与 mixed-module 目录都在合并阶段
  报错。`pub` 字段/方法与依赖字段不在首版范围。
- **命名**：`main` 保持裸名，其余声明加 `module.` 前缀。`CGen.c_func` / `c_name`
  把 `.` 替换为 `__`，避免生成非法 C 标识符；结构体仍按 `S_<id>` 布局，运行期
  `sid` 分发表不受点号影响。
- **调用消歧**：解析器只在标识符属于当前文件 `import_aliases` 且形如
  `alias.member(` 时生成限定调用；其他 `obj.method()` 仍是方法调用。`import foo.bar`
  默认别名 `bar`，`as` 可覆盖。
- **限定类型**：`parse_type` / `is_type_start` 接受 `foo.Point`；`Resolver.type_name`
  递归处理 `[]T`、`[N]T`、`map[K]V`，并在 `Point.new()`、`Point{}`、方法接收者中
  改写为限定名。跨文件结构体字面量不再要求结构体已在当前 `Parser.structs` 登记。
- **for-in 类型**：CGen 的 `for_in_stmt` 把数组元素类型写入循环变量，修复了
  “数组元素上调用结构体方法时接收者类型为空”的缺口；这也是模块内方法调用的
  必要前提。
- **冻结边界**：加载器只被 `vtcc.generate()` 使用。解释器、Legacy AOT、`vgen`
  继续走各自的单文件解析，遇到 `module` / `import` 不会静默改变语义。

### 常量、类型别名与 enum 表示

- **enum 标签**：`enum T_ENUM_BASE=200`，`enum id` 映射到 `200+id`，与 struct 的
  `100+sid` 分离；payload 存成员整数。`v_enum(tag, value)` 构造值，CGen 生成
  `v_enum_str_dispatch(eid, v)` 并由 `main` 安装到 `g_enum_str`，`v_to_str` /
  `v_print_value` / map 数值键与容器格式化统一走该钩子。
- **常量**：Parser 收集 `const_exprs`；`sem.check_consts()` 先拒绝普通变量与用户函数
  调用，再用依赖图做拓扑排序、检测循环并推断类型，返回 `const_types`。CGen 生成
  `static Value v_<name>` 与 `init_consts()`，按同一拓扑序赋值，`main` 在
  `fn_main()` 前调用。常量只读，赋值或自增由 sem 拦截。
- **别名**：`resolve_type(t, aliases)` 递归展开容器与别名链，`seen` 列表检测环。
  `sem.norm()` 与 CGen 对所有字段/参数/返回/接收者类型统一规范化；别名不引入新
  C 类型，方法仍归属底层 struct。
- **解析顺序**：Parser 顺序解析，`is_type_start` 依赖已登记的 `type_aliases` /
  `enums`，因此别名必须在使用前声明；前向别名列入后续批次。

### `match` 表示

- **AST**：语句为 `("matchstmt", subject, branches)`，表达式为
  `("match", subject, branches)`；分支为 `("branch", patterns, body)`，`else` 的
  `patterns` 为 `None`，范围模式为 `("range", low, high)`。
- **解析**：`match` 进入 `KEYWORDS`；模式先用一元/逻辑表达式解析，再识别
  `...`/`..` 闭区间。`match` 同时可作为 primary 表达式，所以可出现在赋值、返回与
  实参中。
- **语义**：`sem.check_match()` 校验模式类型、重复模式、`else` 位置、enum 穷尽和
  表达式分支单表达式/结果类型。enum 主体按成员名集合判覆盖；非 enum 表达式必须有
  `else`。表达式主体禁止函数调用/方法调用等可能重复求值的节点。
- **生成**：语句先求值到局部 `Value`，再生成 `if/else if` 链；表达式生成局部
  `Value` 与分支赋值，返回该局部名。两者都避免在 `Value` 聚合类型上使用 C 三目
  运算，绕开 TinyCC 0.9.27 的聚合返回值 ABI 缺口。
- **IR**：语句分支分别优化，并在 match 前后清空常量环境；任何分支都可能修改外部
  变量，因此不从 match 传播常量。

### `defer` 与 `assert` 表示

- **AST**：`defer` 为 `("defer", body)`，body 总是语句列表；块形式直接取
  `parse_block()`，单语句形式用 `[parse_stmt()]`。`assert` 为
  `("assert", cond, message)`，无消息时 message 为 `None`。
- **解析**：两者进入 `KEYWORDS`；`defer` 后若遇 `{` 走块解析，否则按单条语句解析。
  `assert` 的条件走表达式解析，逗号后可选消息表达式。
- **语义**：`defer` 要求当前作用域深度为 1 且不在另一个 defer 内，借此把首版语义
  限定为“函数体顶层、返回前 LIFO 执行”；进入 defer 体时置 `in_defer`，其中
  `return`/`break`/`continue` 报错。`assert` 条件须为 `bool`（未知类型放行），消息
  须兼容 `string`。
- **C 生成**：`func_defers` 暂存 defer body，不立即生成；函数体末尾和显式 `return`
  前调用 `emit_defers()` 倒序生成独立 C 块。带返回值的 return 先把结果存入
  `v_ret_<uid>`，跑完 defer 再返回该临时值，保证返回值在 defer 前已求值。`assert`
  生成 `if (!v_truth(cond)) v_assert_fail(msg);`，无消息传 `v_str("")`。
- **IR**：defer 前后清空常量环境，避免 defer 对变量的写入被向外传播；assert 的条件
  与消息正常优化，但节点本身不删除。
- **运行期**：`crt/funcs.c` 的 `v_assert_fail` 输出 `vlang: assert failed`（有消息加
  `: <msg>`），退出码 2；失败路径不执行 defer。

## 7.1 Legacy 汇编 AOT 后端（vc.py）

`vlib/compiler/vc.py` 把同一套语法降成 GAS 汇编，输出静态可执行文件；运行时复用
平台运行时（Linux/BSD 为 `rt_posix.inc` + 平台配置头），因此生成物同样没有 libc、
没有解释器。选择 Python 作为构建工具是为了让
代码生成逻辑可读可改，它只在编译期运行，不进入产物。

关键约定：

- **值模型**和解释器一致：`(tag,data)`，`tag` 放 `rax`，`data` 放 `rdx`。
- **栈帧**：`push rbp; mov rbp,rsp; sub rsp,2048`；局部变量占前 64 个 16 字节槽，
  表达式临时值占后 64 个槽，偏移 `-(16*(slot+1))`，`data` 在高 8 字节。
- **调用约定**：参数按 `(tag,data)` 放进 `rdi/rsi`、`rdx/rcx`、`r8/r9`，
  返回值在 `rax/rdx`，所以递归（fib、Ackermann）可以原生跑。
- **控制流**：`if` / `for` 直接降成 `cmp + jcc`；`break/continue` 用编译期标签栈。
- **类型检查**：整数运算前显式比较 tag，失败跳统一 `.Ltyperr`（`rt_error`）。
- **不可变**：编译期查符号表的 `mut` 位，比解释器的运行期检查更早报错。
- **限制**：最多 3 个参数、每函数 64 个局部变量；超过就报编译错误。
- **数组/结构体（里程碑 5）**：数组直接调用运行时 `rt_arr_new/push/get/set`；
  结构体布局在 Python 端按 C 规则算好，字段访问编译成固定偏移，不链接
  `structs.s`，也不需要 schema 表。嵌套结构体初始化/赋值用 `rep movsb` 内联复制。
  `write_file/append_file` 直接调 `rt_write_file`。

## 8. POSIX 平台层：Linux / BSD / macOS

原先 Linux 的 `rt_linux.s` 同时承担“共享文件 IO”和“Linux 常量”，BSD/macOS 若复制
一份就会产生三套会漂移的实现。现在拆成：

```text
rt_posix.inc     共享逻辑：rt_write / rt_write_err / rt_write_file /
                 rt_exit / rt_read_file，错误分支调用 CHECK_ERR
rt_linux.s       常量 + CHECK_ERR = test rax,rax; js
rt_bsd.s         常量 + CHECK_ERR = jc
rt_darwin.s      常量 + CHECK_ERR = jc
```

平台头只定义 `SYS_READ/SYS_WRITE/SYS_OPEN/SYS_CLOSE/SYS_EXIT`、
`OPEN_TRUNC_FLAGS/OPEN_APPEND_FLAGS` 和 `CHECK_ERR`，然后 include 主体。

**Linux 错误判定必须显式 `test rax, rax`。** `syscall` 返回后 RFLAGS 仍是用户态
调用前的值，内核不会因为 `rax` 是负 errno 就设置 SF。曾只写 `js`，导致 `open`
成功返回 fd、`read` 成功返回字节数后仍跳错误分支，19 个解释器用例全报
`cannot read file`。BSD/Darwin 用 CF 表示错误，`jc` 不受影响。

**BSD** 与 Linux 同为 ELF64 + SysV，差异是 syscall 编号（read/write/open/close/exit
= 3/4/5/6/1）和 `open` 标志（1537/521）。`start_bsd.s` 直接 include
`start_linux.s`，因为两者的启动栈都是 `[rsp]=argc`、`[rsp+8]=argv[]`。

**macOS** 也是 x86-64 + SysV，但格式是 Mach-O，syscall 带 `0x2000000` 前缀，
段名为 `__TEXT,__text` / `__TEXT,__const` / `__DATA,__data` / `__DATA,__bss`。
`machofix.py` 在链接前展开 `.include`、删除 `.note.GNU-stack`、改段名；
`start_darwin.s` 提供 `_start`。链接用 `ld -arch x86_64 -e _start -no_pie`，
不链接 libSystem。详见 [platforms.md](platforms.md)。

## 9. Windows 端口

解释器的 90% 是纯计算（词法、语法、求值、字符串、整数格式化），只有 I/O 与退出
和平台相关。因此 `rt.s` 拆成公共运行时 + `rt_linux.s`（POSIX 主体）/ `rt_win.s` 两个平台层，
入口拆成 `start_linux.s`（读 argv）与 `start_win.s`（`GetCommandLineA` 解析）。

设计要点：

- **内部仍用 SysV 约定**：所有模块之间 `rdi/rsi/rdx` 传参、`rax/rdx` 返回值。
  只有平台层在边界处翻译成 Win64（`rcx/rdx/r8/r9`），并在调用 KERNEL32 前
  对齐 16 字节、留 32 字节 shadow space。这样 90% 的代码一行都不用改。
- **PE 怎么来**：Linux 上的 `as` 只出 ELF 目标文件，但 GNU `ld` 带 `i386pep`
  仿真，能直接把 ELF 目标链成 PE32+；`--stack 8388608` 保证 3856 字节栈帧
  能递归到千层以上。
- **导入表**：`rt_win.s` 在 `.winimp` 段里留 8 个 8 字节槽位（GetStdHandle、
  WriteFile、ExitProcess、CreateFileA、ReadFile、CloseHandle、SetFilePointerEx、
  GetCommandLineA）。
  `pewrap.py` 把这些槽位变成 `FirstThunk`，追加 `.vimp` 段存放导入描述符与
  `IMAGE_IMPORT_BY_NAME`，再把 DataDirectory[1] 指过去。加载器自己填 IAT，
  并负责 kernel32 的转发解析，运行时不需要 PEB 扫描。
- **没有 CRT**：入口是 `_start`，直接调 `run_source(path)`；没有 `main`、
  没有 `__tmainCRTStartup`、没有 C 运行时初始化。

Windows 构建命令：`./build_win.sh`；回归：`tests/run_win_tests.ps1`（20/20）+
`tests/run_win_feature_tests.ps1`（11/11）。`start_win.s` 会把 `GetCommandLineA`
切成完整 `argv[]`，因此 Windows 上 `argc()/arg(n)` 与 Linux 同语义。

## 10. 自举进展

- 解释器/AOT 已支持 `s[i]`（N_INDEX=19）、`argc()`、`arg(n)`、`read_file()`、`chr()`。
- `examples/compiler/vlex.v` 是与汇编词法器逐字节对齐的纯 V 实现；`--tokens` 输出由
  `tests/compare_tokens.sh` 做全量 diff。
- 里程碑 3：`examples/compiler/vparse.v` 是纯 V 递归下降语法器。汇编版新增 `--ast`
  作为基准：每个节点一行，子节点先打印、父节点后打印（后缀），函数头为
  `ast fn <hexname> <nparams>`，参数为 `ast param <hexname>`，字符串为
  `ast str <len> <hex>`。`tests/compare_ast.sh` 做逐字节 diff。
- 为让 `i++` 与 `s[i]` 在 AST 中可区分，`N_INC` 保持 19，`N_INDEX` 改为 21；
  另加只用于打印的 `N_NIL=22`。
- 语法器不建树：token 被压成 `kind|next|plen|payload` 字符串，按需重新词法，
  因此不需要数组/结构体；代价是 O(n²) 扫描，当前文件规模可接受。
- 踩坑：`frame_bind` 原先无条件追加槽位，循环体内 `c := s[i]` 每轮新建同名槽，
  `frame_lookup` 命中第一个旧槽，导致读到首轮值。现改为先 `frame_lookup_local`
  命中则覆盖，未命中才追加。

### 里程碑 4：数组、结构体、文件 IO、Windows argv

- **动态数组**：运行时对象 `VT_ARR=3`，payload 指向 24 字节头（len/cap/data），
  元素 16 字节 `(tag,payload)`。`rt_arr_new/push/get/set` 在 bump 堆上扩容，
  cap 0→4 后翻倍，旧元素 `rep movsq` 复制。解析侧 `N_ARRAY`、`N_PUSH`，
  后缀 `parse_postfix` 循环支持 `.len`、`.push(...)`、字段、下标。
- **结构体**：schema 表与对象内存分离。对象 tag=`100+schema_id`，payload 指向
  **纯字段区，无隐藏头**；字段按 C 规则顺序排列、自然对齐，总大小按最大对齐
  向上取整。schema 项 576 B，字段项 32 B。`structs.s` 提供
  `struct_find/struct_field/struct_dump_all`；`N_STRUCT/N_FINIT/N_FIELD` 负责
  字面量、初始化、字段读；`N_SET` 处理字段与下标写。
- **两个结构体 bug**：`FIELDSZ` 必须是 32（4 个 qword），24 会让第一字段的
  type 与第二字段的 name 重叠；`ID {` 只有在 `struct_find` 命中时才按结构体
  字面量解析，否则会吞掉 `if k < b {` 的块。
- **文件 IO**：`rt_write_file` Linux 用 `open/write/close`（577 覆盖、1089 追加、
  mode 0644）；Windows 用 `CreateFileA/WriteFile/CloseHandle`，追加时
  `OPEN_ALWAYS + SetFilePointerEx(FILE_END)`，覆盖时 `CREATE_ALWAYS`。
  内置分派按名字长度 10/11 接 `write_file`/`append_file`。
- **Windows argv**：`start_win.s` 把命令行切成 `win_argp[]`，写 `g_argc/g_argv`；
  `arg(0)=exe`、`arg(1)=source`、`arg(2)+` 用户参数，并解析 `--tokens/--ast`。
  AOT 产物通过 `rt_argv_prepare` 在 index 1 插入编译期源路径，使 `argc()/arg(n)`
  在解释器、AOT 和 `vgen` 产物中完全一致。

### 里程碑 6：`vgen.v` 代码生成器与自举

- **不做 AST 复用**：`vparse.v --ast` 的后缀文本不含数组/结构体节点，无法覆盖
  里程碑 5。`vgen.v` 自带单遍递归下降解析器，边解析边生成 GAS Intel 汇编。
- **同 ABI**：值约定 tag=`rax`、data=`rdx`；参数 `rdi/rsi`、`rdx/rcx`、`r8/r9`；
  帧 2048 B；局部 tag 在 `[rbp-16*(i+1)]`、data 在 `+8`；返回标签
  `.Lretg_<fn>`。生成的 `.s` 与 `vc.py` 的输出走同一套 `rt.o/rt_linux.o/data.o`。
- **状态布局**：代码生成器状态放在扁平数组 `g`，`g[0]` 标签、`g[1]` 字符串计数、
  `g[2]` 变量计数、`g[3]` 结构体计数、`g[4]` 字段计数、`g[5]` 循环深度、
  `g[6]` 当前函数、`g[8]` 解析位置、`g[9]` 输出汇编行、`g[10..13]` 临时参数；
  变量 64+3i，结构体 256+5i，字段 336+4i，字符串 1024+2i，循环 3072+3i，
  函数返回类型 3584+2i。`fillg(g, 4096)`。
- **3 参数上限**：vlang 的 AOT 当前只支持 3 个参数，因此 `parse_*` 统一压成
  `src,p,g`，名字/sid/mut/循环 end 通过 `g[10..13]` 传递。
- **类型传播**：函数参数的类型名必须写入变量表（早前误登记为空串，导致
  `s[i]` 生成 `rt_arr_get`）；函数返回类型存 3584 表，调用表达式返回该类型。
  未知类型的 `x[i]`、`.len` 在运行期分派：tag=1 走逐字节字符串，tag=3 走
  `rt_arr_get`/数组头，否则 `type mismatch`。
- **修掉的 bug**：`a[i] = v` 原先从基名开始解析下标表达式，实际生成
  `a[a[i]] = v`；改为先 `t_next` 跳过基名。字符串池 608 与循环标签 864 重叠
  改为 1024/3072；`vc.py` 不支持 `[]string` 参数、`mut` 参数、前向声明。
- **自举不动点**：`vgen` 编译 `vgen.v` 得到 `vgen2`，`vgen2` 再编译得到
  `vgen3`，`vgen2.s` 与 `vgen3.s` 逐字节相同；`vgen3` 编译 `hello.v` 输出与
  解释器一致。`tests/run_vgen_tests.sh` 覆盖 15 个源码用例和三个阶段。

## 11. 扩展路线

1. 容器：`map`、切片 `a[start..end]`、数组 `for-in`、`[]T{}` / `[N]T{}`、`<<` 单元素
   追加与 `sort`/`sorted` 已在 C-only 阶段落地；批量 `arr << [1, 2]`、固定数组到
   动态数组的拷贝赋值仍待做，旧端补齐或等晋级共享子集。
2. 模块：C-only 首版已支持 `module` / `import` / `pub` / `v.mod` / 别名 / 循环检测，
   以及 `pub const/type/enum`；下一步补 `pub` 字段/方法与依赖字段。
3. 语言声明：`const`、`type` 透明别名与 `enum` 已在 C-only 落地；前向别名、enum
   基类型、重复数值检查、enum 与整数互转仍待做。
4. 结构体方法：C-only 已支持值接收者与 `mut` 接收者、`p.name(args)` 调用、链式返回，
   以及自动 `str/new/del`；指针接收者、可见性、接口方法仍待做。自动 `.del()` 当前
   不是析构函数，只做字段清零。
5. 补齐结构体：位置初始化、结构体作为参数/返回值、数组字段。
6. 增加全局作用域：`parent = 0` 的帧改成全局帧即可。
7. 真正的编译后端：把 AST 直接降到 x86-64，输出 ELF，替掉 eval.s。
