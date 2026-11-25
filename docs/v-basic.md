# V 语言语法（vlang 当前开发版 v0.2.0）

这份文档描述 `vlang` 真正支持的那部分 V 语法。未列出的部分（泛型、接口、完整
`?T`/`!T` 可选类型、闭包……）一律不支持，写了会报错。模块、`const`/`type`/`enum` 与
`match`、`defer`/`assert`、完整 `?T`/`!T` 可选类型只在 C/TCC 后端可用，并在第
1.1–1.5 节单独标注。

文档遵循 **One Policy Principle**：每种语法只给出 vlang 已实现的一种写法，不并列“等价但不同”的备选；解释器、C/TCC、Legacy AOT、`vgen` 对同一写法必须一致。

## 1. 文件与注释

- 一个 `.v` 文件就是一个程序，必须有 `fn main()`，从它开始执行。
- 行注释用 `//`，到行尾结束；没有块注释。
- 语句之间不需要分隔符，靠换行和 `{}` 划分；同一行也可以写多条语句。
- 缩进不参与语法，只影响可读性。

### 1.1 模块（C/TCC 后端）

```v
module main
import math
import shapes as sh

fn main() {
	println(math.add(1, 2))
	r := sh.Rect{ w: 3, h: 4 }
	println(r.area())
}
```

- 文件头可写 `module foo`；省略即 `main`。`main` 入口文件必须声明 `main`。
- `import foo` 默认别名 `foo`；`import foo.bar` 默认别名 `bar`；`as` 可改别名。
- 项目根是入口文件最近的 `v.mod` 祖先目录；没有 `v.mod` 时以入口目录为根。模块
  按标准库 `vlib/<module>`、当前目录 `<cwd>/<module>`、项目根 `<root>/<module>`
  的顺序查找；入口目录与 `modules/<module>` 作为兼容回退。
- 跨模块调用只能看见 `pub fn` / `pub struct` / `pub const` / `pub type` / `pub enum`。
  结构体方法、结构体字面量、限定类型（如 `[]foo.Point`）、自动 `.str()`、
  `foo.CONST`、`foo.Type` 与 `foo.Color.member` 都可用。
- 有 `v.mod` 时，根目录所有 `.v` 都属于 `main`；没有 `v.mod` 时只编译入口文件。
  循环导入、缺失模块、同一目录混合模块名会报错。
- 这是 C-only 语法；解释器、Legacy AOT、`vgen` 不支持。示例项目见
  `examples/multi_file/modules/`，回归见 `python tests/run_module_tests.py`。

### 1.2 常量、类型别名与枚举（C/TCC 后端）

```v
type Count = int

enum Color {
	red
	green = 5
	blue
}

const (
	BASE = 10
	NEXT = BASE + 1
	RED = Color.red
)

fn main() {
	println(NEXT)
	println(RED)
	println(int(Color.green))
}
```

- `const` 可单条或 `const (...)` 成组声明；名字不可重新赋值/自增。值由表达式推断，
  可用字面量、数组/map、结构体字面量、enum 成员和其他常量，支持算术/比较/逻辑/
  字符串拼接与内建转换；不能调用用户函数或引用普通变量，依赖成环会报错。
- `type Name = Existing` 是透明别名，可指向标量、struct、enum、容器或其他别名；
  别名必须在使用前声明。别名可用于变量、参数、返回类型、结构体字段与容器元素。
- `enum Name { a, b = 5, c }` 成员默认从 0 递增，显式值必须是整数。`Color.red` 是
  enum 值；打印、`str(e)`、`e.str()` 输出成员名，`int(e)` 输出成员整数。enum 零值
  取首成员，只支持同类型比较，不支持算术。
- 这也是 C-only 语法；共享子集没有 `const`/`type`/`enum`。

### 1.3 `match` 语句与表达式（C/TCC 后端）

```v
match n {
	0 { println('zero') }
	1, 2 { println('small') }
	3...5 { println('middle') }
	else { println('other') }
}

name := match color {
	Color.red { 'red' }
	Color.green { 'green' }
	Color.blue { 'blue' }
}
```

- 语句分支可写任意语句；表达式分支只能写一个表达式，所有分支结果类型必须兼容。
- 模式支持整数/浮点/字符串/布尔字面量、enum 成员、`a...b` 闭区间和逗号多值。
- enum 主体必须覆盖全部成员或写 `else`；非 enum 的表达式必须写 `else`。
- 表达式主体限变量、字段/下标、字面量或 enum 值，避免重复求值；语句主体只求值一次。
- 重复模式、`else` 不在末尾、分支类型不一致、表达式分支多条语句都会报错。
- 这是 C-only 语法；共享子集没有 `match`。

### 1.4 `defer` 与 `assert`（C/TCC 后端）

```v
fn greet(name string) string {
	defer { println('cleanup ' + name) }
	defer { println('second') }
	println('body ' + name)
	return 'ret ' + name
}

fn main() {
	println(greet('v'))
	assert 2 > 1
	assert true, 'never printed'
}
```

- `defer` 只能直接写在函数体顶层，可接 `{ ... }` 或单条语句；函数返回前按后进先出
  执行。显式 `return` 的返回值先求值再跑 defer，所以 defer 改局部变量不影响返回值。
- `defer` 放进 `if`/`for`/另一个 defer 会报错；defer 内禁止 `return`/`break`/`continue`。
- `assert cond` 的条件必须是 `bool`，可选消息必须是 `string`；失败时输出
  `vlang: assert failed`（有消息时带 `: <message>`）并以退出码 2 结束。
- 这是 C-only 语法；共享子集没有 `defer`/`assert`。

### 1.5 完整可选类型 `?T` / `!T`（C/TCC 后端）

```v
fn positive(n int) ?int {
	if n <= 0 {
		return error('not positive')
	}
	return n * 2
}

fn chain(n int) ?int {
	x := positive(n)?
	return x + 1
}

fn main() {
	println(positive(3) or { -1 })
	println(positive(-3) or { -1 })
	println(chain(3) or { -2 })
}
```

- `?T` / `!T` 可用于返回类型、函数/方法参数、结构体字段、局部变量和容器元素
  （`[]?T`、`map[K]?T`）。实参、字段写入和字面量元素接受同基类型值并自动包装；
  读取可选字段/元素后仍需 `or` 或 `?` 解包。
- `error('message')` 构造错误值，只能 `return` 给可选函数；在普通函数中返回错误会报错。
- `expr?` 要求 `expr` 是 `?T`，`expr!` 要求 `expr` 是 `!T`，并且当前函数返回前缀
  必须匹配；失败时直接把整个可选值 `return` 给调用者，成功时得到基类型值。
- `expr or { ... }` 支持单表达式、多语句块和 `err` 绑定；`or { println(err); 0 }`
  可用，`or { return error('...') }` 可从外层函数提前返回。
- 非 `void` 函数/方法在所有路径都必须返回，否则报
  `missing return in function returning ...`。
- 可选零值用空错误串表示 none；`?T` 与 `!T` 运行期共用 `Opt` 表示。这是 C-only
  语法，共享子集没有 `?`/`!`、`or {}`。

### 1.6 嵌套容器（C/TCC 后端）

```v
mut by_key := map[string][]int{}
by_key['x'] = [1, 2]
by_key['x'][0] = 7

mut rows := []map[string]int{}
rows << {'x': 1}
rows[0]['x'] = 9

mut fixed := [2]map[string]int{}
fixed[1] = {'z': 5}
```

- 支持 `[]map[K]V`、`map[K][]V`、`[N]map[K]V` 和 `map[K]map[K]V`；每一层都能继续
  嵌套数组或 map。
- `map[K]V{...}` 是显式类型 map 字面量，空 `{}` 和非空 `{'k': v}` 都可写；键、值分别
  按 `K`、`V` 检查，类型不符给出 map 键/值诊断。
- 下标可以链式读写：`m['x'][0] = 7`、`rows[0]['x'] = 9`、`deep['p']['q'] = 8`。
- 嵌套 `for-in` 可用：外层遍历数组/map，内层可继续遍历内层 map 或数组；map 的迭代
  指针按循环入口统一管理，嵌套时不会出现 C 作用域错误。
- 遍历期间仍不要对正在遍历的 map 插入或删除键。

## 2. 函数

```v
fn add(a int, b int) int {
	return a + b
}

fn main() {
	println(add(2, 3))
}
```

- 形如 `fn 名字(参数表) [返回类型] { 语句 }`，返回类型可以省略（相当于不返回值）。
- 参数必须写成 `名字 类型`；类型写入函数签名时只作兼容语法，值本身仍由运行期 `(tag, data)` 决定。
- 参数默认**不可变**，在函数里 `a = 1` 会报 `cannot assign to immutable variable`。
- 支持递归（`fib`、Ackermann 都已实测）；解释器最多 8 个参数，AOT 最多 3 个。
- 同一个文件内可以先调用后定义：解析阶段会先收集全部 `fn`，再执行 `main`。

## 3. 变量与可变性

```v
x = 3          // 声明，不可变
y := 3         // 同上（兼容 V 原写法）
mut z = 3      // 声明，可变
mut w := 3     // 同上
mut a i8       // 无初值声明，取 i8 零值 0
p i8           // 不可变零值变量
z = z + 1      // 赋值，z 必须是 mut
z++            // 自增，等价 z = z + 1
z--            // 自减
```

规则很干脆：**`=` 遇到没见过的名字就是声明，遇到已声明的名字就是赋值**。

- 声明出来的变量默认不可变；再赋值、`++`、`--` 都会报错。
- 要可变，声明时必须带 `mut`。
- 无初值声明写成 `x i8` 或 `mut x i8`：按声明类型生成零值，不写 `=`/`:=`；
  不支持带初值的类型标注（如 `x int = 3`）。
- 零值规则：整数 `0`、浮点 `0.0`、`bool false`、`string ''`。
- 变量作用域是词法作用域：`{}` 内声明的变量出了块就看不到；内层同名声明会遮蔽外层。
- 函数参数遵守不可变规则；三段式 `for` 的初始化变量是例外：它在循环内可变，
  所以 `for i := 0; i < n; i++` 可以正常工作。

## 4. 类型与值

| 类型 | 字面量 | 说明 |
| --- | --- | --- |
| `int` | `42`、`0x2a` | 默认 64 位有符号整数；支持十进制和十六进制 |
| `i8/i16/i32/i64` | `i8(1)` 等 | 有符号整数，范围分别为 8/16/32/64 位 |
| `u8/u16/u32/u64` | `u8(255)` 等 | 无符号整数；`u64` 按 64 位无符号解释 |
| `byte/rune` | `byte(65)`、`rune(97)` | `byte` 是 `u8` 别名，`rune` 是 `i32` 别名 |
| `f32/f64` | `1.5`、`f64(3.14)` | IEEE-754；`f32` 转换时量化到单精度，算术统一提升为 `f64` |
| `string` | `'hi'`、`"hi"` | 单双引号等价；存在 32 MiB 堆里 |
| `bool` | `true`、`false` | 只能来自比较或逻辑运算；`bool(1)` 可显式转换 |

数值类型通过内建同名函数转换，例如 `i8(1)`、`f64(2)`、`string(3.5)`。
转换时检查目标类型范围，越界报 `integer overflow`；非法转换报
`type mismatch`。整数与浮点混合运算按运行期标签提升：任一浮点结果为
`f64`；窄整数按宽度提升，有符号/无符号混合同宽时提升到下一档有符号宽度
（`i8 + u8 -> i16`）。赋值不会改变变量已有的运行期标签，需要新类型时显式转换。

浮点字面量只支持 `1.5` 形式，不支持 `.5` 和指数 `1e3`。`f64` 输出为
最多 6 位小数并裁掉末尾多余的 0（至少保留 1 位，如 `1.0`）；`nan`/`inf`
按特殊值输出，超过 2^63 的有限值当前退化为 `inf`。

字符串转义支持 `\n`、`\t`、`\r`、`\\`、`\'`、`\"`、`\0`。
原始字符串写作 `r'...'` / `r"..."`：不做转义、不做插值，内容原样保留；因此
Windows 路径可直接写 `r'D:\temp\file.txt'`。
字符串长度用 `.len`：

```v
println('abc'.len)      // 3
println(str(s.len))     // .len 是 int，拼字符串要先 str()
```

`.len` 只能用于字符串；用在 int/bool 上会报 `type mismatch`。

字符串可以按字节下标，返回 0..255 的 `int`：

```v
s := 'abc'
println(s[1])           // 98
println(s[0] == 97)     // true
```

下标越界或为负数一律报错；暂时没有切片 `s[a..b]`。

### 4.1 动态数组

```v
mut a := [1, 2, 3]      // 数组字面量
mut e := []             // 空数组
println(a.len)          // 3
println(a[1])           // 2
a[1] = 20               // 写下标
a.push(4)               // 追加，必要时自动扩容
println(a.len)          // 4
```

- 数组是运行时的 `VT_ARR` 对象，元素统一为 `(tag, payload)` 16 字节，因此
  同一个数组里可以混放 int/string/bool，但业务上应按同一类型使用。
- `a.len` 返回元素个数；`a[i]` 读、`a[i] = v` 写；负数或越界报
  `array index out of range`。
- `a.push(v)` 在容量不足时扩容：0 → 4，之后每次翻倍，旧元素按 16 字节整体复制。
- 不支持 `[]int{}` 类型化字面量、`<<` 追加运算符和切片。

### 4.2 结构体

```v
struct Point {
	x int
	y int
}

fn main() {
	mut p := Point{x: 1, y: 2}
	println(p.x)        // 1
	p.x = 9             // 字段写
	println(p.x)        // 9
}
```

- 声明写成 `struct 名字 { 字段名 类型 ... }`，字段类型支持 `int`、`string`、
  `bool`、`[]T` 数组和已经声明过的结构体名。`[]T` 字段存数组头指针，元素类型
  仅作语法标注。
- 初始化只支持**命名**写法 `Point{x: 1, y: 2}`，不支持位置写法 `Point{1, 2}`。
- **省略字段按类型取零值**：整数/浮点为 `0`/`0.0`，`bool` 为 `false`，`string`
  为空串（不是空指针），`[]T` 为空数组（len=0，不是空指针），嵌套结构体递归处理。
  例如 `Point{x: 1}` 的 `p.y` 是 `0`。
- 字段读 `p.x`、字段写 `p.x = v` 都支持；变量必须是 `mut` 才能写字段。
- **内存布局与 C 语言一致**：字段按声明顺序排列，按各自自然对齐；`int` 8 字节
  align 8，`bool` 1 字节 align 1，`string` 按 `char*` 视为 8 字节 align 8，
  嵌套结构体按自身 size/align 内联；结构体总大小按最大对齐向上取整。
  对象内存里没有隐藏类型头，字段偏移就是 C 的偏移。
- 类型信息单独放在 schema 表里；值的 tag 是 `100 + schema_id`，payload 指向纯字段区。
- 不支持位置初始化、方法、结构体作为函数参数/返回值。

`sdump()` 是调试内置函数：无参数，打印当前所有结构体 schema：

```
struct Point 16 2
x off 0 type 0
y off 8 type 0
```

type 取值：`0` int、`1` string、`2` bool、`>=100` 嵌套结构体 `100 + id`；C-only enum 使用 `200 + enum_id`。

## 5. 运算符

优先级从低到高：

1. `||`
2. `&&`
3. `==` `!=` `<` `<=` `>` `>=`
4. `+` `-`
5. `*` `/` `%`
6. 一元 `-` `!`
7. 后缀 `.len`、函数调用、括号

约定：

- `+` 只接受 `int+int` 或 `string+string`；`'a' + 1` 是 `type mismatch`。
- `- * / %` 只接受 int；除数为 0 报 `division by zero`。
- 比较运算两边类型必须相同，结果是 `bool`；字符串可以 `==`/`!=`（逐字节比较）。
- `&&`、`||` 短路求值，两边必须是 bool。
- 没有 `+=`、`-=`、三元运算符、位运算。

## 6. 语句

### if

```v
if x > 0 {
	println('positive')
} else if x == 0 {
	println('zero')
} else {
	println('negative')
}
```

- 条件必须是 `bool`，否则报 `condition must be bool`。
- 条件外层的括号可写可不写：`if (x > 0) { ... }` 也合法。
- 分支体可以是块，也可以是单条语句；`else if` 就是嵌套的 `if`。

### for

三种形式：

```v
for i := 0; i < 5; i++ {      // 三段式，三段都不能省
	println(i)
}

mut n := 3
for n > 0 {                    // 条件式（相当于 while）
	n--
}

for {                          // 无限循环
	break
}
```

- 三段式必须写全：初始化语句、条件、后置语句都不可省略（条件恒真可以写 `true`）。
- `break` 跳出当前循环，`continue` 进入下一轮；写在循环外用会报
  `break outside loop` / `continue outside loop`。
- 没有 `for x in arr`；数组只能用 `for i < n` 加下标遍历。

### return / break / continue

```v
fn sign(n int) int {
	if n < 0 {
		return -1
	}
	return 1
}
```

`return` 可以不带值（用于无返回值的函数）。

## 7. 内置函数

| 调用 | 行为 |
| --- | --- |
| `println(a, b, ...)` | 依次打印，值之间一个空格，末尾换行 |
| `print(a, b, ...)` | 同上，但不换行 |
| `eprintln(s)` | 把一个 string 写到 stderr 并换行；用于编译器/工具诊断 |
| `str(v)` | 把 int/bool/string 转成 string，用于拼接 |
| `exit(code)` | 立即退出进程，`code` 作为退出码 |
| `chr(n)` | int 转单字节 string，用于逐字节拼字符串 |
| `argc()` | 返回参数个数（含程序名和源文件路径，至少 2） |
| `arg(n)` | 返回第 n 个参数（string）：0=程序、1=源文件、2+=用户参数；越界报错 |
| `read_file(path)` | 读整个文件返回 string；失败退出并报 `cannot read file` |
| `write_file(path, data)` | 覆盖写整个文件，成功返回 `true`；失败报 `cannot open file` |
| `append_file(path, data)` | 追加写文件，成功返回 `true`；失败报 `cannot open file` |

`println` 不是关键字，只是保留的内置名字；用户不能定义同名函数。

解释器与 AOT 产物的 `arg(n)` 语义已经统一：`arg(0)` 是程序自身路径，
`arg(1)` 是源文件路径（AOT 在编译期嵌入），`arg(2)` 起才是用户参数。
因此 `argc()` 至少为 2；取用户参数的第一个应写 `arg(2)`。

```v
println(arg(1))
println(arg(2))
```

## 8. 程序示例

```v
// fizzbuzz 的一小段
fn main() {
	for i := 1; i <= 15; i++ {
		if i % 15 == 0 {
			println('FizzBuzz')
		} else if i % 3 == 0 {
			println('Fizz')
		} else if i % 5 == 0 {
			println('Buzz')
		} else {
			println(i)
		}
	}
}
```

```v
// 递归
fn fib(n int) int {
	if n < 2 {
		return n
	}
	return fib(n-1) + fib(n-2)
}

fn main() {
	println(fib(10))
}
```

## 9. 错误

解释器（`bin/v001`）在运行期检查，出错时打印信息并以 `2` 退出：

- `undefined variable: x`
- `undefined function: f`
- `wrong number of arguments`
- `type mismatch`
- `division by zero`
- `condition must be bool`
- `cannot assign to immutable variable: x`
- `syntax error at token N`
- `cannot read file` / `cannot open file`

AOT（`vlib/compiler/vcc-asm.sh`）支持数组、结构体、`read_file` 与 `write_file/append_file`；
结构体布局在编译期按同样的 C 规则算好，生成物里没有 schema 表，也没有 `sdump()`。
诊断信息写到 stderr。它把其中一部分提前到编译期：未定义变量/函数、
参数个数、不可变赋值、`break` 在循环外都会直接报 `vc: error: ...`（退出码 2）。
编译产物里运行期类型错误统一显示 `type mismatch`，不再细分
`condition must be bool` 等消息；除零在产物里表现为 `SIGFPE`。

## 9.1 `vgen` 代码生成器

`examples/compiler/vgen.v` 是 V 写的 AOT 前端，直接读 `.v` 源码并输出 GAS Intel 汇编，
链接现有零 libc 运行时后得到独立 ELF：

```sh
make vgen
./bin/vgen examples/features/string_fn.v > /tmp/string_fn.s
as --64 -I vlib/compiler -o /tmp/string_fn.o /tmp/string_fn.s
ld -o /tmp/string_fn /tmp/string_fn.o bin/obj/rt.o bin/obj/rt_linux.o bin/obj/data.o
/tmp/string_fn
```

`examples/features/string_fn.v` 展示了它需要的类型传播：

```v
fn greet(name string) string {
	return 'hello, ' + name
}

fn first_byte(s string) int {
	return s[0]
}
```

字符串参数、返回值类型会进入代码生成器的类型表，所以 `msg.len`、`msg[i]` 按
字符串处理。类型未知的 `x[i]`/`.len` 会在运行期检查 tag：字符串走逐字节下标，
数组走 `rt_arr_get`/数组头。自举不动点用 `./tests/run_vgen_tests.sh` 验证。

## 10. 与真实 V 的差距

这是 vlang 共享子集（解释器 / Legacy AOT / `vgen`）当前支持的最小切片，刻意保留的差异；
C/TCC 后端另有 `map`、切片、`for-in`、结构体方法、字符串插值（含 `$obj.field`
简写）与字符串方法、`const`/`type`/`enum`、`match`、`defer`/`assert` 与模块，
见 [docs/status.md](status.md)。

- 共享子集没有映射、枚举、常量、类型别名、接口、泛型、模块、`import`；数组与结构体只有上面列出的最小能力。
- 整数类型只有 `i8/i16/i32/i64/u8/u16/u32/u64` 与 `int` 的基本转换和算术；浮点只有 `f32/f64`，没有超越/科学函数，也没有 `x i8 = 1` 这类带初值的静态类型标注（无初值的 `x i8` 已支持）。
- 共享子集没有字符串方法（`.len` 是唯一属性），没有 `strconv`、`os`、`time` 等标准库。
- 共享子集没有 `?`/`!`、`or {}`、`unsafe`、闭包、方法；`?T`/`!T` 首批可选返回、
  `match`、`defer`/`assert` 仅 C/TCC。
- 共享子集的结构体没有位置初始化、方法；不能作为函数参数或返回值。
- 共享子集的数组没有类型化字面量、`<<`、切片；`for x in arr` 仍未实现。
- Windows 路径请用 `/`（如 `D:/vlang/out.txt`）或 `\\`。字符串里的 `\t`、`\n`
  会按转义处理，`D:\temp` 会被拆成制表符，容易踩坑。
- 没有编译器选项（`-o`、`-prod`），只有解释器的 `--tokens` 与 `--ast` 调试开关（后者打印后缀 AST 轨迹）。
