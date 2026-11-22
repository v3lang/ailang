# Examples

这里放 vlang 的 V 语言示例源码（当前开发版 v0.1.9-dev）。默认 C/TCC 产物依赖
libc；Legacy 汇编 AOT 才是不依赖 libc 的静态 ELF。

## 默认 C/TCC 编译

```sh
./vcc.sh examples/hello.v
./vcc.sh examples/fib.v -o bin/fib --release
```

## 解释器

```sh
./bin/v001 examples/hello.v
./bin/v001 examples/fib.v
```

## Legacy 汇编 AOT 前端

`vlib/compiler/vcc-asm.sh` 把 `.v` 直接编译成不依赖 libc 的独立可执行文件：

```sh
./vlib/compiler/vcc-asm.sh examples/hello.v bin/hello-asm
./bin/hello-asm
```

## V 写的代码生成器 `vgen.v`

`examples/vgen.v` 用纯 V 读取 `.v` 源码并输出 GAS Intel 汇编。它不复用
`vparse.v` 的后缀 AST，而是自带一遍递归下降解析器，因此能覆盖数组、结构体和
文件 IO。构建方式：

```sh
python3 vlib/compiler/vc.py examples/vgen.v > bin/vgen.s
as --64 -I vlib/compiler -o bin/vgen.o bin/vgen.s
ld -o bin/vgen bin/vgen.o bin/obj/rt.o bin/obj/rt_linux.o bin/obj/data.o
```

编译任意示例：

```sh
./bin/vgen examples/hello.v > /tmp/hello.s
as --64 -I vlib/compiler -o /tmp/hello.o /tmp/hello.s
ld -o /tmp/hello /tmp/hello.o bin/obj/rt.o bin/obj/rt_linux.o bin/obj/data.o
/tmp/hello
```

自举验证见 `../tests/run_vgen_tests.sh`：`vgen` 生成 `vgen2`，`vgen2` 再生成
`vgen3`，两份汇编逐字节相同，并用 `vgen3` 编译 `hello.v`。

## 类型传播示例 `string_fn.v`

`examples/string_fn.v` 演示 `vgen` 的三项类型传播能力：

- 字符串函数参数：`fn greet(name string) string`
- 函数返回值类型：`mut msg := greet(...)` 之后 `msg.len`、`msg[i]` 按字符串处理
- 数组元素类型未知时的运行时分派：`g[i]` 先看 tag，字符串走逐字节下标，
  数组走 `rt_arr_get`

```sh
./bin/v001 examples/string_fn.v
./bin/vgen examples/string_fn.v > /tmp/sf.s
```

## 示例清单

`advanced/` 下的示例覆盖 C 式三段 `for`、多维下标赋值和统一 argv，
超出里程碑 3 的 `vparse.v` 基础语法子集，因此不进入 token/AST 逐字节比对；
它们仍由解释器、AOT 和 `vgen` 的功能回归覆盖。

| 文件 | 内容 |
|------|------|
| `hello.v` | 最小程序 |
| `fib.v` | 递归、`str()`、条件式 `for` |
| `advanced/for_c.v` | 三段式 `for`、`break` / `continue`、嵌套循环 |
| `advanced/multi_index.v` | 二维/三维数组读写、`a[i][j] = v` |
| `strings.v` / `advanced/string_ops.v` | 字符串比较、拼接、转义与 `eprintln` |
| `advanced/args.v` | `argc()` 与统一后的 `arg(n)` 语义 |
| `vgen.v` | 纯 V 代码生成器与自举入口 |
