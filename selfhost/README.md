# selfhost — 自举用的 V 源码

这里放“用本子集自己写自己”的部件。它们不参与编译器构建，只由测试门禁驱动：

| 文件 | 作用 | 门禁 |
|------|------|------|
| `lex.v` | `vlib/compiler/front.py` 词法器的 V 重写（CLI 包装），打印与 `tests/dump_tokens.py` 完全一致的 token 流 | `make test-lexer` |
| `parse.v` | `front.py` Parser 的 V 重写（CLI 包装），打印与 `tests/dump_ast.py` 完全一致的 AST 树 | `make test-ast` |
| `codegen.v` | `vtcc.py` 的 `CGen` 的 V 重写，外加真正的命令行入口：默认一步出可执行文件，`-c` 时输出与 `vtcc.py --no-opt` 逐字节一致的 C 源码 | `make test-cgen` / `make test-compile` |
| `vdriver/driver.v` | `module vdriver`：命令行解析、产物命名、仓库根定位、C 编译器发现与命令拼装 | 随 `test-compile` 验证 |
| `vdriver/messages.v` | `module vdriver`：命令行全部文案（`pub const` 与 `fill`/`fill2`），不内联错误串 | 随 `test-compile` 验证 |
| `vtrim/trim.v` | `module vtrim`：`rt_trim.py` 的运行时可达性裁剪重写，输出与 Python 侧逐字节相同 | 随 `test-compile` 验证 |
| `vlex/lexer.v` | `module vlex`：`pub fn tokenize(src) []Token` 与 `pub fn escape_text(s)`，供上面三个工具复用 | 随三条差分一起验证 |
| `vparse/parser.v` | `module vparse`：`pub struct Parser`/`Node` 与全部解析函数（含 AST dump 打印） | 随 `test-ast` / `test-cgen` 一起验证 |
| `vmodules/modules.v` | `module vmodules`：`modules.py` 的 `Loader`/`Resolver` 重写，负责 `v.mod` 校验、模块查找、声明合并与名字限定 | 随 `test-cgen` 的 import 用例验证 |
| `vmodules/messages.v` | `module vmodules`：全部模块诊断文案（`pub const` 与 `fill`/`fill2`），不内联错误串 | 随 `test-cgen` 一起验证 |
| `vtypes/types.v` | `module vtypes`：泛型单态化所需的纯文本工具（`mangle_type`/`mangle_instance`/`subst`/`Binds`/`Unifier`/`name_at`） | 随 `test-cgen` 的泛型用例验证 |
| `vsem/sem.v` | `module vsem`：`vlib/compiler/sem.py` 的 `Analyzer` 重写（第二步 S1），`pub fn check(tree) (diag, unsupported)` | `make test-sem` |
| `vsem/messages.v` | `module vsem`：语义诊断全部文案与 `fill1..4`，不内联错误串 | 随 `test-sem` 验证 |
| `sem.v` | CLI 包装：`vlex` → `vparse` → `vparse.dump_program` → `vsem.check`，退出码 2=诊断 3=解析错 4=未覆盖 5=读文件失败 | `make test-sem` |

约定：

- 只使用编译器已支持的语法（没有范围 `for`、`+=`；`s[i]` 是 1 字符字符串；结构体字段要放
  在 `mut:` 段才能赋值；方法不能多返回值；没有字符串切片语法与 `[]string.join`）。
- 输出格式属于契约：改动 `tests/dump_tokens.py`、`tests/dump_ast.py` 或对应的 V 侧
  必须同时改另一侧，否则差分立刻变红。
- 新部件沿用同样套路：先用 Python 侧定义“规范输出”，再用 V 重写并逐文件对拍，
  最后接进 `tests/run_*_tests.py`。
- AST 差分只比结构不比位置：Python 侧的 span 以 `id(node)` 为键，V 侧无法复现同一
  序号，位置信息要等有稳定 span 模型之后才能进差分。
- C 代码生成（F3）还没覆盖到的构造一律 `eprintln('codegen: unsupported ...')` 后
  以 4 退出，绝不输出“看起来能编译”的半成品；驱动把退出码 4 单列成 unsupported，
  这样覆盖缺口始终可见。当前对拍结果：**180 passed / 0 failed / 0 unsupported**
  （另 208 个诊断夹具由 Python 侧拒绝而跳过）；F3-6 收官后语料全部对齐，
  后续新增语料若落到未覆盖构造仍会以 unsupported 显形。

`lex.v` / `parse.v` / `codegen.v` 的输入都是 `args[1]`。编译产物的 `argv` 与 Python
侧一致：`argv[1]` 就是第一个真正的命令行参数（历史上 C 后端会先把程序自身的源文件
路径塞进 `argv[1]`，v0.4.1 起取消，见 `CHANGELOG`）。
`parse.v` 失败时把原因打到 stderr 并以 3 退出，差分驱动据此判断“两侧是否同时拒绝”；
`codegen.v` 用 3 报告解析失败、4 报告尚未支持的构造。

## 一步编译（`bin/vlang`）

`bin/vlang` 是自举出来的编译器本体，默认直接出可执行文件：

```
vlang hello.v                    # -> hello.exe / hello
vlang hello.v -o build/hi        # 指定产物路径
vlang hello.v -c -o hi.c         # 只出 C（与 vtcc.py --no-opt 逐字节相同）
vlang hello.v -k                 # 保留中间 C 与 funcs.c/messages.h
vlang hello.v --cc gcc           # tcc（默认）/ gcc / clang / 可执行文件路径
vlang -v                         # 版本
```

- 仓库根由 exe 自身位置反推（向上找 `vlib/compiler/crt/funcs.c`），因此在任意目录下
  调用都行；找不到时报 `cannot locate the runtime` 并以 5 退出。
- 出 C 之后由 `vtrim` 裁掉程序不可达的运行时函数，把 `funcs.c`/`messages.h` 写到 C
  同目录，再调 C 编译器；`hello` 因此是 22,016 字节，与 `vcc.py` 路径一模一样。
- 失败口径：参数错 2、解析错 3、找不到运行时 5、C 编译器失败 6。

## 自举链（F4 / F5）

`make test-selfhost`（`tests/run_selfhost_tests.py`）把编译器自己喂给自己：

```
stage1.c = vtcc.py --no-opt selfhost/codegen.v      # Python 引导
stage1   = cc stage1.c
stage2.c = stage1 selfhost/codegen.v                # 自己编自己
stage2   = cc stage2.c        -> bin/vlang
stage3.c = stage2 selfhost/codegen.v
```

- F5 不动点：`stage1.c`、`stage2.c`、`stage3.c` 三段逐字节相同，2026-12-10 在
  Windows TCC 0.9.27 上实测通过。
- F4 语料：用 `bin/vlang`（stage2）重跑全部语料，181 个成功用例的 C 与
  `vtcc.py --no-opt` 完全一致，`hello`/`fib` 编出的可执行文件运行输出也一致。
- `make test-compile`（`tests/run_selfhost_compile_tests.py`）单独看 `bin/vlang`
  的命令行契约：默认命名、`-o`/`-c`/`-k`、中间文件清理、与 Python 侧的 C 与裁剪
  `funcs.c` 逐字节对拍、产物字节数、模块工程、错误退出码、语义诊断与 `-v`，共 24 项。

产物大小由 `make test-size` 看住：`hello` 22,016 字节、`fib` 25,600 字节
（Windows TCC），基线写进 `tests/size_baseline.json`，超基线 2% 或超硬上限即红。
单二进制仍带全部运行时（单翻译单元），拆成 per-function 的目标在 v0.4.0 的
“运行时多翻译单元 + 静态库缓存”一项里。

## 语义检查（`vsem`，第二步 S1）

`selfhost/vsem` 是 `vlib/compiler/sem.py` 里 `Analyzer` 的 V 重写，已经接进
`selfhost/codegen.v`：自举件在 parse 之后、生成 C 之前先做一遍语义检查，
`x int = 'abc'`、未知函数、参数 arity/类型、不可变赋值、缺 return 这类错误
现在由自举件自己报，退出码 2，`hello` 之类的合法程序照旧出可执行文件。

```
vlang bad.v            # -> bad.v: vc: error: sem: cannot assign string to `x` of type int
vlang bad.v            # -> bad.v: vc: error: sem: unknown function `nope`
```

差分口径（`make test-sem`，`tests/run_sem_diff_tests.py`）：

- 语料是 `examples/` + `tests/` + `selfhost/` 下 ≤256 KiB 的 `.v`，共 331 个。
- 参照是 `vtcc.py --no-opt <file>` 的首条诊断：成功即“应接受”，首条以 `sem: `
  开头即“应按同一句话拒绝”。参照在模块加载/parse/codegen 阶段就拒绝的记为 skip
  （95 个）——那属于前端措辞差异，S1 不判。
- **只比 `vc: error: ` 之后的正文**：`vparse` 的 AST 没有 span，V 侧给不出
  `line:col`，位置进差分要等稳定 span 模型。
- V 侧退出码 4（覆盖缺口）单列 unsupported，不算失配；退出码 3 是 `vparse`
  抢先报 parse error，也是已知的前端措辞差异。

当前数字（2026-12-14，Windows TCC）：**331 cases，accept=203 / reject=18 /
unsupported=20 / mismatch=90 / skipped=95**。90 个 mismatch 全是
`got=<exit 0>`，即“参照拒绝、我们放行”的**欠检**，都是 S2 的内容：泛型参数、
sum type 构造、闭包捕获、函数值调用、const 表达式与循环、default 参数引用、
defer 嵌套、enum 运算与方法、match 分支类型与穷尽。**误拒为 0**：没有任何
参照接受的程序被我们拒掉，所以接进生成路径不会伤到合法程序。

检查器覆盖不到的构造（`match`、`defer`、interface 方法签名等）返回 unsupported，
`codegen.v` 此时按“不检查”继续生成——宁可少报，也不误拒。

`selfhost/sem.v` 是同一套检查的 CLI（`sem <file>.v`）：诊断 2、parse 错 3、
未覆盖 4、读文件失败 5，供差分驱动与手工探针使用。

## 无 Python 起步（C 种子）

上面那条链的第一段（`stage1.c = vtcc.py --no-opt selfhost/codegen.v`）已经定住并入库：
`bootstrap/stage1.c`。`./build_selfhost.sh`（POSIX）与 `build_selfhost.ps1`（Windows）
把它接成 `stage1.c → bin/vlang-stage1 → bin/vlang`，中途用 `-c` 复算 C 与种子逐字节对拍，
所以第一次构建不再需要 `vtcc.py`，也不需要 Python。

- 种子是 `selfhost/codegen.v` 的 `--no-opt` 产物。改了这个文件、它依赖的
  `vdriver`/`vlex`/`vparse`/`vtrim`/`vmodules`/`vtypes`、或者 `crt/funcs.c` /
  `crt/messages.h`，就必须在**同一个提交**里重生成种子；CI 用 `vtcc.py` 复算一次做防漂移。
- 种子只到“播种”为止：语义检查由 `selfhost/vsem` 负责（见下一节），自举件已经在做。
- 边界、编译器发现顺序与重生成命令见 `bootstrap/README.md`。