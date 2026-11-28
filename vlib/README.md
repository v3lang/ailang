# vlib — 最小标准库

这是 vlang 编译器自带的标准库根目录，查找优先级高于当前目录与项目根：
`vlib/<module>/*.v` → 当前目录 `<module>/*.v` → 项目根 `<module>/*.v`。
因此项目内不能再用同名模块覆盖这里的 `math`、`os`、`strings`、`arrays`；
需要自定义时请改名（测试里的本地 `math` 已改为 `vmath`）。

当前只覆盖不依赖泛型的第一批 API；容器函数按具体元素类型提供。

| 模块 | API | 实现 |
|------|-----|------|
| `math` | `pi`、`abs(f64)`、`abs_int(int)`、`min/max(int,int)`、`sqrt/pow/floor/ceil(f64)` | 纯 V + `fn C.sqrt/pow/floor/ceil` |
| `os` | `args()`、`getenv(key)`、`exit(code)`、`temp_dir()`、`read_file(path)`、`write_file(path,text)` | 内建 `argc/arg` + `fn C.getenv/exit` + C shim |
| `strings` | `repeat`、`join([]string,sep)`、`contains`、`starts_with`、`ends_with`、`index_of`、`trim_space`、`to_upper`、`to_lower`、`split`、`replace` | 组合现有字符串方法 |
| `arrays` | `sum/min/max/contains/index_of/reverse`（`[]int`） | 纯 V；无泛型 |

约束：

- 所有用户可见错误文案必须放入 `vlib/compiler/messages.inc`，代码通过 `msg("key")`
  引用，禁止硬编码。
- `vlib` 模块只使用当前编译器已支持的语法：没有范围 `for-in`、`+=`、泛型；循环用
  三段 `for`，累加用 `x = x + y`。
- `os.read_file`/`os.write_file` 通过 `crt/funcs.c` 的普通 C 字符串 shim 复用核心
  `read_file`/`write_file`，避免模块内同名函数递归到自身。
- 新增模块必须同时补 `tests/modules/<case>/main.v` 与 `expect.out`，并在
  `docs/status.md`、`roadmap.md`、`CHANGELOG.md` 登记。

FFI 细节与限制见 [docs/status.md](../docs/status.md) 的“C FFI”和
[docs/tcc-backend.md](../docs/tcc-backend.md) 的“C FFI 与 `vlib`”。
