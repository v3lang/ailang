# Changelog

本项目是 V 语言 0.0.1 版本的汇编实现，目标是 Linux ELF 与 Windows PE 双目标、
零 libc 依赖，并逐步逼近自举。版本号暂与 `v0.0.1` 保持一致，按里程碑推进。

## [Unreleased]

### Added

- **里程碑 5：AOT 后端支持数组与结构体**。
  - 动态数组：`[]` 字面量、`.len`、`a[i]` 读/写、`a.push()`，降成
    `rt_arr_new/push/get/set` 调用。
  - 结构体：`struct` 声明、命名初始化、字段读/写、嵌套结构体；布局在 Python
    端按 C 规则计算，字段访问降成固定偏移，生成物不依赖 schema 表。
  - 文件 IO：`write_file(path, data)`、`append_file(path, data)` 进入 AOT。
  - 新增 AOT 功能回归 `tests/features/array.v`、`struct_aot.v`、`fileio.v`，
    AOT 用例从 13 项增至 16 项。

### Planned

- 用 V 写代码生成器 `vgen.v`，把 AST 落成 GAS 汇编。
- 模块/`import`、`map`、进程执行、动态堆扩容。

## [0.0.1] - 2026-11-21

首个可运行的里程碑版本：tree-walking 解释器 + Python AOT 前端，Linux 静态 ELF
与 Windows PE32+ 双目标。

### Added

- **解释器骨架**：GNU as Intel 语法手写，freestanding，无 CRT/libc；Linux 走
  syscall，Windows 走 KERNEL32，内部统一 SysV 调用约定。
- **词法/语法**：`fn`、`mut`/不可变声明、`if/else`、`for`（条件式/三段式/无限）、
  `break/continue/return`、字符串/整数/布尔、`+ - * / %`、比较、`&& ||`、一元
  `- !`、`//` 注释、`--tokens` 与 `--ast` 调试输出。
- **运行时**：32 MiB bump 堆、字符串拼接与比较、整数转字符串、栈帧与递归、
  不可变变量检查、除零/类型/越界错误。
- **里程碑 1**：字符串下标 `s[i]`、`chr(n)`、`argc()/arg(n)`、`read_file(path)`。
- **里程碑 2**：纯 V 词法器 `examples/vlex.v`，与汇编 `--tokens` 逐字节一致；
  可被 AOT 编译成独立 `bin/vlex`。
- **里程碑 3**：纯 V 语法器 `examples/vparse.v`，输出后缀 AST 轨迹，与汇编
  `--ast` 逐字节一致；可解析自身。
- **里程碑 4**：
  - 动态数组：`[]` 字面量、`.len`、`a[i]` 读/写、`a.push()`；容量 0→4 后翻倍，
    元素 16 字节 `(tag,payload)`，越界报 `array index out of range`。
  - 结构体：命名初始化 `Point{x: 1, y: 2}`、字段读/写、嵌套结构体；字段按 C
    布局排列（自然对齐、无隐藏头），类型信息放在独立 schema 表。
  - 文件 IO：`write_file(path, data)` 覆盖写、`append_file(path, data)` 追加写，
    均返回 `bool`；Linux 用 `open/write/close`，Windows 用
    `CreateFileA/WriteFile/SetFilePointerEx`。
  - Windows argv：`start_win.s` 切分 `GetCommandLineA`，`argc()/arg(n)` 与 Linux
    同语义；Windows 同时支持 `--tokens/--ast`。
  - 调试内置 `sdump()`：打印全部结构体 schema、字段偏移与类型。
  - 功能回归 `tests/features/` 与 `tests/run_feature_tests.sh`、Windows PowerShell
    版本。

### Changed

- 目录重构：编译器源码集中到 `vlib/compiler/`，可执行文件到 `bin/`，语法文档到
  `docs/v-basic.md`，回归测试到 `tests/`。
- `N_INDEX` 从 19 调整为 21，避开 `N_INC=19`；新增 `N_NIL=22`。
- 结构体字段表项从 24 字节修正为 32 字节（4 个 qword），schema 项扩到 576 字节，
  修复首字段 `type` 与第二字段 `name` 重叠导致的类型读错/段错误。
- 结构体字面量改为先查 schema：只有已注册的结构体名后跟 `{` 才按字面量解析，
  避免 `if k < b { ... }` 被误吞。
- 字符串未知转义保留反斜杠（如 `\v`），已知转义 `\n \t \r \0 \\ \' \"` 不变。

### Fixed

- 嵌套结构体字段读取重复叠加 `VT_OBJ_BASE`，导致 `o.i.a` 段错误。
- 嵌套结构体初始化写入指针而非内联字节，改为按 schema 大小 `rep movsb`。
- Windows `write_file` 把 `GENERIC_WRITE` 覆盖成追加标志，导致文件创建成功但
  写入 0 字节；现保留访问权限并单独保存追加标志。
- Windows `append_file` 未实现追加语义，现用 `OPEN_ALWAYS + SetFilePointerEx`。
- 循环体内同名 `:=` 绑定被 `frame_lookup` 命中旧槽，改为同帧优先覆盖。

### Tests

- Linux：解释器 18/18、AOT 16/16、token 30/30、AST 28/28、功能 4/4。
- Windows：解释器 18/18、功能 4/4（`tests/run_win_tests.ps1`、
  `tests/run_win_feature_tests.ps1`）。

### Known limitations

- AOT 不支持 `sdump()`；结构体仍只支持命名初始化、静态类型可推断的字段访问。
- 结构体只支持命名初始化；无位置初始化、方法、数组字段、作为参数/返回值。
- 数组无类型化字面量 `[]int{}`、`<<`、切片、`for x in arr`。
- 无模块/`import`、`map`、浮点、全局变量、闭包。
- 单文件 1 MiB、8192 token、16384 AST 节点、32 MiB 堆为硬上限。
- Windows 源码中的路径建议用 `/`，避免 `\t`/`\n` 被当作转义。
