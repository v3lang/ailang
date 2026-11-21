# V 0.0.1 语法（v001 实现版）

这份文档描述 `v001` 真正支持的那部分 V 语法。超出的部分（切片、映射、浮点、
方法、泛型、模块、`or {}`、`?`、闭包……）一律不支持，写了会报错。

## 1. 文件与注释

- 一个 `.v` 文件就是一个程序，必须有 `fn main()`，从它开始执行。
- 行注释用 `//`，到行尾结束；没有块注释。
- 语句之间不需要分隔符，靠换行和 `{}` 划分；同一行也可以写多条语句。
- 缩进不参与语法，只影响可读性。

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
- 参数必须写成 `名字 类型`；类型目前只有 `int`、`string`、`bool` 三种含义。
- 参数默认**不可变**，在函数里 `a = 1` 会报 `cannot assign to immutable variable`。
- 支持递归（`fib`、Ackermann 都已实测）；解释器最多 8 个参数，AOT 最多 3 个。
- 同一个文件内可以先调用后定义：解析阶段会先收集全部 `fn`，再执行 `main`。

## 3. 变量与可变性

```v
x = 3          // 声明，不可变
y := 3         // 同上（兼容 V 原写法）
mut z = 3      // 声明，可变
mut w := 3     // 同上
z = z + 1      // 赋值，z 必须是 mut
z++            // 自增，等价 z = z + 1
z--            // 自减
```

规则很干脆：**`=` 遇到没见过的名字就是声明，遇到已声明的名字就是赋值**。

- 声明出来的变量默认不可变；再赋值、`++`、`--` 都会报错。
- 要可变，声明时必须带 `mut`。
- 声明时不能写类型标注（`x int = 3` 不支持）。
- 变量作用域是词法作用域：`{}` 内声明的变量出了块就看不到；内层同名声明会遮蔽外层。
- 函数参数、`for` 的初始化变量同样遵守不可变规则。

## 4. 类型与值

| 类型 | 字面量 | 说明 |
| --- | --- | --- |
| `int` | `42`、`0x2a` | 64 位有符号整数；支持十进制和十六进制 |
| `string` | `'hi'`、`"hi"` | 单双引号等价；存在 32 MiB 堆里 |
| `bool` | `true`、`false` | 只能来自比较或逻辑运算 |

字符串转义支持 `\n`、`\t`、`\r`、`\\`、`\'`、`\"`、`\0`。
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
  `bool` 和已经声明过的结构体名。
- 初始化只支持**命名**写法 `Point{x: 1, y: 2}`，不支持位置写法 `Point{1, 2}`。
- 字段读 `p.x`、字段写 `p.x = v` 都支持；变量必须是 `mut` 才能写字段。
- **内存布局与 C 语言一致**：字段按声明顺序排列，按各自自然对齐；`int` 8 字节
  align 8，`bool` 1 字节 align 1，`string` 按 `char*` 视为 8 字节 align 8，
  嵌套结构体按自身 size/align 内联；结构体总大小按最大对齐向上取整。
  对象内存里没有隐藏类型头，字段偏移就是 C 的偏移。
- 类型信息单独放在 schema 表里；值的 tag 是 `100 + schema_id`，payload 指向纯字段区。
- 不支持位置初始化、方法、数组字段、结构体作为函数参数/返回值。

`sdump()` 是调试内置函数：无参数，打印当前所有结构体 schema：

```
struct Point 16 2
x off 0 type 0
y off 8 type 0
```

type 取值：`0` int、`1` string、`2` bool、`>=100` 嵌套结构体 `100 + id`。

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
| `str(v)` | 把 int/bool/string 转成 string，用于拼接 |
| `exit(code)` | 立即退出进程，`code` 作为退出码 |
| `chr(n)` | int 转单字节 string，用于逐字节拼字符串 |
| `argc()` | 返回进程参数个数（含程序名） |
| `arg(n)` | 返回第 n 个参数（string），越界报 `argument index out of range` |
| `read_file(path)` | 读整个文件返回 string；失败退出并报 `cannot read file` |
| `write_file(path, data)` | 覆盖写整个文件，成功返回 `true`；失败报 `cannot open file` |
| `append_file(path, data)` | 追加写文件，成功返回 `true`；失败报 `cannot open file` |

`println` 不是关键字，只是保留的内置名字；用户不能定义同名函数。

注意 `arg(n)` 的语义随运行方式不同：**解释器**里 `arg(0)` 是 `./bin/v001`（Windows 上是 `v001.exe` 的路径）、
`arg(1)` 是正在执行的 `.v` 源文件、`arg(2)` 起才是用户参数；**AOT 产物**里
`arg(0)` 是产物自身、`arg(1)` 起就是用户参数。写同时兼容两者的程序可以这样取目标文件：

```v
mut k := 1
if argc() > 2 { k = 2 }
path := arg(k)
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
- `cannot open source file`

AOT（`vlib/compiler/vcc.sh`）支持数组、结构体与 `write_file/append_file`；
结构体布局在编译期按同样的 C 规则算好，生成物里没有 schema 表，也没有 `sdump()`。
它把其中一部分提前到编译期：未定义变量/函数、
参数个数、不可变赋值、`break` 在循环外都会直接报 `vc: error: ...`（退出码 2）。
编译产物里运行期类型错误统一显示 `type mismatch`，不再细分
`condition must be bool` 等消息；除零在产物里表现为 `SIGFPE`。

## 10. 与真实 V 的差距

这是 v0.0.1 的最小切片，刻意保留的差异：

- 没有映射、枚举、接口、泛型、模块、`import`；数组与结构体只有上面列出的最小能力。
- 没有浮点数、没有 64 位以外的整型、没有 `u8`/`i64` 之类的细分类型。
- 没有字符串方法（`.len` 是唯一属性），没有 `strconv`、`os`、`time` 等标准库。
- 没有 `?`/`!`、`or {}`、`defer`、`match`、`unsafe`、闭包、方法。
- 结构体没有位置初始化、数组字段、方法；不能作为函数参数或返回值。
- 数组没有类型化字面量、`<<`、切片；`for x in arr` 仍未实现。
- Windows 路径请用 `/`（如 `D:/vlang/out.txt`）或 `\\`。字符串里的 `\t`、`\n`
  会按转义处理，`D:\temp` 会被拆成制表符，容易踩坑。
- 没有编译器选项（`-o`、`-prod`），只有解释器的 `--tokens` 与 `--ast` 调试开关（后者打印后缀 AST 轨迹）。
