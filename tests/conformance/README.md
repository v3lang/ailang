# 官方 V 对照测试（conformance）

这组用例把同一份 `.v` 源码同时交给官方 V 0.5.2 与 vlang，比较**标准输出**
（按逻辑行归一化，忽略 CRLF 与末尾换行）和**退出码**。目标不是覆盖 V 的全部
语法，而是先固定两边都支持、语义应一致的最小交集，作为后续共享前端/类型检查的
回归网。

## 目录

```
tests/conformance/
  cases/
    hello.v             hello.out
    arithmetic.v        arithmetic.out
    ...
  README.md
```

- `cases/<name>.v`：输入用例，必须是官方 V 与 vlang 都能编译的源码。
- `cases/<name>.out`：官方 V 生成的 golden 标准输出，UTF-8 + LF。
- `cases/<name>.exit`：仅当退出码非 0 时存在，保存期望退出码。

golden 是**提交进仓库的基准**，没有官方 V 的 CI 也能跑。

## 使用

```bash
# 默认：没有官方 V 时只对 golden 跑 vlang（CI 门禁）
python3 tests/run_conformance_tests.py --golden-only

# Linux 上显式用系统 GCC，避开 Windows 版 w64devkit
python3 tests/run_conformance_tests.py --golden-only --cc gcc

# 有官方 V：同时验证 golden 未过期，并做实时差分
V_OFFICIAL=/path/to/v python3 tests/run_conformance_tests.py

# 显式指定官方 V（Windows）
python tests/run_conformance_tests.py --official-v H:\v\v.exe

# 官方语义有变化、人工复核后重新生成 golden
python tests/run_conformance_tests.py --official-v H:\v\v.exe --update
```

`make test` 调用 `--golden-only`，因此不要求安装官方 V；`make test-conformance`
可单独重跑。

## 当前用例（19）

| 用例 | 覆盖点 |
|---|---|
| `hello.v` | 最小入口、`println` |
| `arithmetic.v` | 优先级、整除/取模、移位、比较 |
| `control_flow.v` | 三段 `for`、`while` 形式、`break`/`continue` |
| `strings.v` | `len`、大小写、查找、替换、切片、拼接、比较 |
| `arrays.v` | 动态数组、`<<`、`sort`/`sorted`、切片 |
| `structs.v` | 结构体字面量、可变字段、字段访问 |
| `methods.v` | 值/`mut` 接收者、方法调用 |
| `enum_match.v` | enum 声明、常量、比较 |
| `defer_order.v` | `defer` 的 LIFO 顺序 |
| `optionals.v` | `!int`、`error(...)`、`or {}` |
| `interfaces.v` | 接口声明、实现、接口参数派发 |
| `nested_containers.v` | `map` 套数组、数组套 `map` |
| `front_syntax.v` | 注释、十六进制、优先级、转义、raw string、`${expr}` 插值 |
| `typecheck_flow.v` | 函数签名/赋值兼容、接口实现、`?T` 的 `none` 返回与分支收窄 |
| `sum_types.v` | `type X = A \| B` 声明、`X(V{...})` 构造、`is`、`as`、`match` 收窄、内建标量成员、位置式结构体字面量 |
| `generics.v` | `fn f[T]` 泛型声明、按实参推断、显式 `f[int](...)`、`[]T` 参数、`[]T{}` 零值容器 |
| `generic_structs.v` | `struct Pair[T]` 声明、`Pair[int]`/`Pair[string]` 字面量、泛型方法 `first()`、字段访问 |
| `closures.v` | 函数类型 `fn (int, int) int` 作参数、具名函数作值、`println(f)` 的签名打印、显式捕获 `fn [base]`、按值快照、返回闭包、匿名函数、`fn ()` 无返回与打印 |
| `comptime_if.v` | `$if T is Type` 编译期分派：`$else $if` 链、`int`/`string`/`[]int`/struct 匹配、`$else` 兜底、泛型结构体方法内的分派、未命中分支里写只对该类型合法的运算（`value * 2`） |

## golden 更新规则

1. 先改 `.v`，确认它在官方 V 与 vlang 两边都能编译。
2. 用官方 V 0.5.2（commit `7647ce1`，与 `roadmap.md` 对齐目标一致）运行
   `--update`，生成 `.out`。
3. 人工检查 `.out` 是否符合预期；`--update` 不是自动接受差异。
4. 提交 `.v` 与 `.out`，并在 `roadmap.md`/`docs/status.md` 记录用例数。

## 已知语法分歧（暂不收进首批）

这些写法在官方 V 0.5.2 与当前 vlang 子集之间至少一边不通过，先记录，后续按
`roadmap.md` 第 D 批处理，不混进首批 golden：

- `for i in 0 .. 5`：官方支持范围 `for-in`；vlang 目前只支持三段 `for` 与
  数组/map/字符串 `for-in`。首批改用 `for i := 0; i < 5; i = i + 1`。
- `match c { .red { ... } }`：官方支持 enum 简写分支；vlang 目前只接受
  `match c { Color.red { ... } }`，而官方不接受后者。首批改用 `if` 比较 enum。
- `Speaker(Dog{})`：官方支持接口显式转换；vlang 目前用
  `mut s Speaker = Dog{}`，官方不接受该声明形式。首批改用接口参数
  `call(Dog{})` 的隐式转换。
- `?T` 返回 `error(...)`：V 0.5.2 已把 Option/Result 拆开，错误必须用 `!T`；
  vlang 两者都支持。首批统一用 `!int` + `error(...)`。
- `print('$i ')`：官方 0.5.2 的 golden 输出字面量 `$i`，vlang 会插值；首批改为
  `print(i)` + `print(' ')`，避免把插值写法差异当成回归。
- `mut total int = 0`：官方 0.5.2 要求推断式 `mut total := 0`；vlang 接受显式类型。
  用例统一用推断式。
- 位置式结构体字面量（`Dog{"Rex"}` / `Pos{1, 2}`）：**两边都接受**（vlang 在批次 D
  补齐），但 `sum_types.v` 只覆盖 `Pos{1, 2}` 这类多字段形式，单字段位置式仍统一写成
  `Dog{name: "Rex"}`，避免不同 V 版本行为差异影响 golden。

## sum type 的已知输出差异

`cases/sum_types.v` 只打印 `is`/`as`/`match` 的**判定结果**，不打印 sum 值本身：

- 官方 V 0.5.2 打印 struct 成员为多行 `Expr(Num{\n    v: 7\n})`，字符串成员带引号
  （`Any('two')`）；vlang 打印单行 `Any(two)` / `Any(1)`，字符串成员不带引号。
- 官方接受 `type X = A`（单成员）作为类型别名；vlang 行为一致，故用例不覆盖单成员
  sum 的构造。
- vlang 只支持裸变量主体的分支收窄，`t.first is Num` 可以判断但不能在分支内取字段；
  用例的收窄一律作用在参数或局部变量上。

## 泛型的已知语法差异

- 官方 V 0.5.2 只接受 `fn f[T](...)` **方括号**写法（`<T>` 会报
  ``unexpected token `<`, expecting `(` ``），vlang 两种都接受；`cases/generics.v`
  统一用方括号，显式实例化写成 `max_of[int](10, 2)`。
- 两边都接受 `struct Pair[T]` 与 `Pair[int]{...}`，`cases/generic_structs.v` 走方括号
  主语法；但 vlang 的泛型结构体**只解析方括号**（`Pair<int>{}` 不认）。
- 泛型约束没有 `[T: X]` 语法：官方 V 0.5.2 在 `:` 处报
  ``unexpected token ':', expecting ',' ``，vlang 同样不支持。约束的官方写法是
  `$if T is Type` 编译期分派，`cases/comptime_if.v` 覆盖该形式，两边输出一致。
- 结构体打印格式不同：官方 V 0.5.2 输出多行 `Pair[int]{\n    a: 3\n}`，vlang 输出单行
  `Pair[int]{a: 3}`，所以用例只打印**字段值**（`p.first()` / `p.b`），不打印结构体本身。
- `[]T{}` 在 vlang 里是类型化空数组字面量，两边输出一致；但数组内字符串元素打印为
  `[ab, abd]`（不带引号），因此 `generics.v` 只让 `[]string` 参与 `first_or` 的判定，
  不直接打印整个字符串数组。

后续批次应优先补 `for-in` 范围、enum 简写分支、接口显式转换，再用官方 V 重新
生成对应用例。

## 函数值与闭包的已知差异

- 官方 V 0.5.2 要求闭包**显式列出**继承变量（`fn [base] (x int) int {...}`），漏写报
  “must be explicitly listed as inherited variable”；vlang 两种都支持，不写列表时
  自动按值捕获。`cases/closures.v` 统一写显式列表。
- 官方不接受 `mut h fn (int) int` 这种 `fn` 类型零值声明（语法错误），vlang 支持
  （零值为 `v_fn_zero()`）；官方的 `fn` 结构体字段未初始化只发 notice，vlang 直接给零值。
  这两点是 vlang 的超集，因此不进 conformance。
- `[]fn () int{}`：vlang 可直接写；官方 V 0.5.2 报 `expression evaluated but not used`，
  需要 `type IntFn = fn () int` + `[]IntFn{}`。`tests/c_only/closures/closure_loop.v`
  与 `tests/c_only/closures/fn_type_alias.v` 用别名写法，两种编译器都能过。
- 打印函数值：两边都输出 `fn (int, int) int` / `fn ()`，无差异。
- vlang 捕获结构体是浅拷贝，官方是深拷贝；`cases/closures.v` 只捕获标量。
