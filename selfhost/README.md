# selfhost — 自举用的 V 源码

这里放“用本子集自己写自己”的部件。它们不参与编译器构建，只由测试门禁驱动：

| 文件 | 作用 | 门禁 |
|------|------|------|
| `lex.v` | `vlib/compiler/front.py` 词法器的 V 重写（CLI 包装），打印与 `tests/dump_tokens.py` 完全一致的 token 流 | `make test-lexer` |
| `parse.v` | `front.py` Parser 的 V 重写（CLI 包装），打印与 `tests/dump_ast.py` 完全一致的 AST 树 | `make test-ast` |
| `codegen.v` | `vtcc.py` 的 `CGen` 的 V 重写，输出与 `vtcc.py --no-opt` 逐字节一致的 C 源码 | `make test-cgen` |
| `vlex/lexer.v` | `module vlex`：`pub fn tokenize(src) []Token` 与 `pub fn escape_text(s)`，供上面三个工具复用 | 随三条差分一起验证 |
| `vparse/parser.v` | `module vparse`：`pub struct Parser`/`Node` 与全部解析函数（含 AST dump 打印） | 随 `test-ast` / `test-cgen` 一起验证 |
| `vmodules/modules.v` | `module vmodules`：`modules.py` 的 `Loader`/`Resolver` 重写，负责 `v.mod` 校验、模块查找、声明合并与名字限定 | 随 `test-cgen` 的 import 用例验证 |
| `vmodules/messages.v` | `module vmodules`：全部模块诊断文案（`pub const` 与 `fill`/`fill2`），不内联错误串 | 随 `test-cgen` 一起验证 |
| `vtypes/types.v` | `module vtypes`：泛型单态化所需的纯文本工具（`mangle_type`/`mangle_instance`/`subst`/`Binds`/`Unifier`/`name_at`） | 随 `test-cgen` 的泛型用例验证 |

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
  这样覆盖缺口始终可见。当前对拍结果：**179 passed / 0 failed / 0 unsupported**
  （另 209 个诊断夹具由 Python 侧拒绝而跳过）；F3-6 收官后语料全部对齐，
  后续新增语料若落到未覆盖构造仍会以 unsupported 显形。

`lex.v` / `parse.v` / `codegen.v` 的输入都是 `args[2]`：C 后端会把程序自身的源文件
路径塞进 `args[1]`（为了对齐 `arg(1)` 的历史语义），所以第一个真正的命令行参数下标是 2。
`parse.v` 失败时把原因打到 stderr 并以 3 退出，差分驱动据此判断“两侧是否同时拒绝”；
`codegen.v` 用 3 报告解析失败、4 报告尚未支持的构造。