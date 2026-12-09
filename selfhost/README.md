# selfhost — 自举用的 V 源码

这里放“用本子集自己写自己”的部件。它们不参与编译器构建，只由测试门禁驱动：

| 文件 | 作用 | 门禁 |
|------|------|------|
| `lex.v` | `vlib/compiler/front.py` 词法器的 V 重写（CLI 包装），打印与 `tests/dump_tokens.py` 完全一致的 token 流 | `make test-lexer` |
| `parse.v` | `front.py` Parser 的 V 重写，打印与 `tests/dump_ast.py` 完全一致的 AST 树 | `make test-ast` |
| `modules/vlex/lexer.v` | `module vlex`：`pub fn tokenize(src) []Token` 与 `pub fn escape_text(s)`，供上面两个工具复用 | 随两条差分一起验证 |

约定：

- 只使用编译器已支持的语法（没有范围 `for`、`+=`；`s[i]` 是 1 字符字符串；结构体字段要放
  在 `mut:` 段才能赋值；方法不能多返回值；没有字符串切片语法与 `[]string.join`）。
- 输出格式属于契约：改动 `tests/dump_tokens.py`、`tests/dump_ast.py` 或对应的 V 侧
  必须同时改另一侧，否则差分立刻变红。
- 新部件沿用同样套路：先用 Python 侧定义“规范输出”，再用 V 重写并逐文件对拍，
  最后接进 `tests/run_*_tests.py`。
- AST 差分只比结构不比位置：Python 侧的 span 以 `id(node)` 为键，V 侧无法复现同一
  序号，位置信息要等有稳定 span 模型之后才能进差分。

`lex.v` / `parse.v` 的输入都是 `args[2]`：C 后端会把程序自身的源文件路径塞进 `args[1]`
（为了对齐 `arg(1)` 的历史语义），所以第一个真正的命令行参数下标是 2。
`parse.v` 失败时把原因打到 stderr 并以 3 退出，差分驱动据此判断“两侧是否同时拒绝”。