# Examples

这里按用途组织 vlang 的 V 语言示例（当前开发版 v0.1.9-dev）。单文件示例直接放在
所属类型目录；涉及多个文件的示例放在 `multi_file/`，它自己就是 `v.mod` 项目根。

```text
examples/
├── basics/        # 最小程序、函数、循环、字符串、声明
├── features/      # match、const/type/enum、vgen 类型传播
├── advanced/      # C 式 for、多维下标、argv、字符串操作
├── compiler/      # vlex、vparse、vgen 三个纯 V 编译器前端
├── multi_file/    # v.mod 项目根：greet/ shapes/ 与 main.v 同级
├── web/contacts/  # 全栈示例：veb + tmpl + static + auth + orm/SQLite（Web 版通讯录，带登录/CSRF）
├── web/board/     # 全栈参考应用：论坛（注册/登录/发文/评论/分页/搜索/i18n/管理页）
├── bgjob/         # 后台任务：task 工作池 + 退避重试 + 优雅停止
└── config/        # 分层配置：默认值 / .env / 环境变量 / flag + 密钥文件
```

默认 C/TCC 产物依赖 libc；Legacy 汇编 AOT 才是不依赖 libc 的静态 ELF。

## 默认 C/TCC 编译

```sh
./vcc.sh examples/basics/hello.v
./vcc.sh examples/basics/fib.v -o bin/fib --release
```

## 解释器

```sh
./bin/v001 examples/basics/hello.v
./bin/v001 examples/basics/fib.v
```

## Legacy 汇编 AOT 前端

`vlib/compiler/vcc-asm.sh` 把 `.v` 直接编译成不依赖 libc 的独立可执行文件：

```sh
./vlib/compiler/vcc-asm.sh examples/basics/hello.v bin/hello-asm
./bin/hello-asm
```

## V 写的代码生成器 `compiler/vgen.v`

`examples/compiler/vgen.v` 用纯 V 读取 `.v` 源码并输出 GAS Intel 汇编。它不复用
`vparse.v` 的后缀 AST，而是自带一遍递归下降解析器，因此能覆盖数组、结构体和
文件 IO。构建方式：

```sh
python3 vlib/compiler/vc.py examples/compiler/vgen.v > bin/vgen.s
as --64 -I vlib/compiler -o bin/vgen.o bin/vgen.s
ld -o bin/vgen bin/vgen.o bin/obj/rt.o bin/obj/rt_linux.o bin/obj/data.o
```

编译任意示例：

```sh
./bin/vgen examples/basics/hello.v > /tmp/hello.s
as --64 -I vlib/compiler -o /tmp/hello.o /tmp/hello.s
ld -o /tmp/hello /tmp/hello.o bin/obj/rt.o bin/obj/rt_linux.o bin/obj/data.o
/tmp/hello
```

自举验证见 `../tests/run_vgen_tests.sh`：`vgen` 生成 `vgen2`，`vgen2` 再生成
`vgen3`，两份汇编逐字节相同，并用 `vgen3` 编译 `hello.v`。

## 类型传播示例 `features/string_fn.v`

`examples/features/string_fn.v` 演示 `vgen` 的三项类型传播能力：

- 字符串函数参数：`fn greet(name string) string`
- 函数返回值类型：`mut msg := greet(...)` 之后 `msg.len`、`msg[i]` 按字符串处理
- 数组元素类型未知时的运行时分派：`g[i]` 先看 tag，字符串走逐字节下标，
  数组走 `rt_arr_get`

```sh
./bin/v001 examples/features/string_fn.v
./bin/vgen examples/features/string_fn.v > /tmp/sf.s
```

## 示例清单

| 文件 | 内容 |
|------|------|
| `basics/hello.v` | 最小程序 |
| `basics/fib.v` | 递归、`str()`、条件式 `for` |
| `basics/t1.v` / `basics/t2.v` / `basics/t3.v` | 双参数调用、字符串拼接、`for` 自增 |
| `basics/fizzbuzz.v` | 嵌套 `if/else` 与取模 |
| `basics/strings.v` | 字符串比较、转义、`.len` |
| `basics/loopctl.v` | `break` / `continue` |
| `basics/decl.v` | 不可变声明与 `mut` 自增 |
| `basics/exit42.v` | `exit(42)` 进程状态码 |
| `features/declarations.v` | `const` 分组、`type` 别名、`enum` 与零值 |
| `features/match_basics.v` | `match` 语句/表达式、多值与范围 |
| `features/string_fn.v` | `vgen` 字符串参数与返回类型传播 |
| `advanced/for_c.v` | 三段式 `for`、`break` / `continue`、嵌套循环 |
| `advanced/multi_index.v` | 多维数组读写与 `a[i][j] = v` |
| `advanced/args.v` | `argc()` / `arg(n)` 的统一参数语义 |
| `advanced/string_ops.v` | 字符串比较、拼接、转义与 `eprintln` |
| `compiler/vlex.v` | 纯 V 词法器，与汇编 `--tokens` 对齐 |
| `compiler/vparse.v` | 纯 V 语法器，与汇编 `--ast` 对齐 |
| `compiler/vgen.v` | 纯 V 代码生成器与自举入口 |
| `multi_file/` | `v.mod` 项目根下的 `greet` / `shapes` 两个模块目录 |
| `web/contacts/` | 全栈示例：veb + tmpl + static + auth + orm/SQLite，Web 版通讯录（带登录/CSRF） |
| `web/board/` | 全栈参考应用：论坛，用户/登录/文章/评论/分页/搜索/i18n/管理页，附脱网 E2E |
| `bgjob/` | 后台任务示例：`task` 工作池 + 指数退避重试 + 优雅停止（含 web 接入片段） |
| `config/` | 分层配置示例：默认值 / `.env` / 环境变量 / flag 四层，分环境文件与密钥文件 |

`advanced/` 与 `features/` 下的示例覆盖超出里程碑 3 基础语法子集的能力，因此不进入
token/AST 逐字节比对；它们仍由解释器、AOT 和 `vgen` 的功能回归覆盖。
