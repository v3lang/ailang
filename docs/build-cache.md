# 编译缓存（vcache）— 0.4.0 引入，0.6.0 沿用

同一份源码编两次是这个项目的常态：`run_cgen_diff_tests.py` 要把 180 个语料重放一遍，
`run_selfhost_tests.py` 要把 `selfhost/codegen.v` 生成三次 C，调一个函数时更是「改一行、
重编、看输出」。TCC 编 `hello.v` 只要 23 ms，真正贵的是前端，所以缓存要跳过的必须是
「前端 + 编译」两段，而不是只跳过链接。

`vlib/compiler/vcache.py` 是一个内容寻址（content-addressed）的构建缓存，`vcc.py` 与
`vtcc.py` 各用一层。

## 1. 键由什么决定

键是对下面这份记录取 sha256：

| 组成 | 为什么必须在内 |
| --- | --- |
| 编译器源码（`vlib/compiler/*.py`） | 任何前端/代码生成改动都必须让所有条目失效，否则会拿旧产物顶替新编译器 |
| `messages.inc`（或 `V001_MESSAGES` 指向的目录） | 诊断文本进 `stderr`，也影响 i18n 测试 |
| `crt/funcs.c`、`crt/messages.h` | 运行时被 `#include` 进每个程序 |
| 入口文件字节 | 主体的正确性 |
| 入口路径的**写法** | 模块查找与诊断里的 `file:line:col` 都按给出的路径原样输出，`tests/ir/x.v` 和它的绝对路径是两个产物（v0.4.0 之前生成的 C 还会把路径写进 `g_argv[1]`，该行为已取消） |
| 工作目录 | 模块查找会看 cwd |
| 构建标志、C 编译器路径与身份（大小 + mtime） | `-O2`/`-O0`、TCC 与 GCC、TCC 升级都改变产物 |

「编译器源码进键」是为了消灭最常见的缓存事故：忘了 bump 缓存版本号。这里没有版本号，
改代码就是换键。

## 2. 条目如何校验

只有键是不够的：`import foo` 拉进来的文件，入口文件里一个字都没提。所以条目里另存：

- **deps**：本次构建真正读过的每个文件（import 图 + 有 `v.mod` 时的 `v.mod`）及其 sha256；
- **dirs**：这些文件所在目录的 `*.v` 文件集合摘要（名字 + 内容）。

命中前逐个复核这两份清单，任何一项对不上就当未命中。于是这三种情况都能正确失效：

```
编辑被 import 的模块        → deps 里的 sha256 变了
往模块目录里加一个 .v 文件  → dirs 里的目录摘要变了
删掉模块                    → deps 里的文件不存在
```

`meta.json` 最后写入，所以一个没有 `meta.json` 的目录是半成品，直接忽略；产物文件缺失
同样按未命中处理（`tests/run_cache_tests.py` 的 `corrupt_entry_miss` 钉住这条）。

## 3. 缓存什么、不缓存什么

- `vcc` 缓存**最终可执行文件**：命中时直接复制到 `-o`，不再启动 vtcc、不再调 C 编译器。
- `vtcc` 缓存**生成的 C**（外加裁剪后的 `funcs.c` 与 `messages.h`）。
- **失败**的构建不进缓存：没有产物可放，也不需要——错误信息必须每次真算。
- 带告警的成功构建会**连同告警文本一起存**，命中时原样重放到 `stderr`。所以「第二次
  编译看不到 `unused variable` 了」这种体验问题不存在（`warning_replayed_on_hit`）。
- 显式要求看中间产物的调用一律绕开缓存：`vcc --keep-c` / `--c-out` / `--verbose`，
  `vtcc --check` / `--stats`。命中路径给不出 `--stats` 的 IR 统计，也给不出命令行。

## 4. 用法

```
python vlib/compiler/vcc.py examples/basics/hello.v          # 默认走缓存
python vlib/compiler/vcc.py examples/basics/hello.v -o x.exe --no-cache
python vlib/compiler/vtcc.py selfhost/codegen.v --no-opt -o codegen.c
python vlib/compiler/vcache.py --stats      # 条目数 / 占用
python vlib/compiler/vcache.py --clear
```

| 环境变量 | 作用 |
| --- | --- |
| `VLANG_CACHE_DIR` | 换缓存根目录（默认 `<repo>/.cache/build`，已在 `.gitignore`） |
| `VLANG_NO_CACHE=1` | 全局关闭（测试与「怀疑缓存」时的第一招） |

`vcc.ps1` 对应开关是 `-NoCache`。命中时输出形如
`built: bin\hello.exe (cc=tcc, mode=debug, cached)`。

自举件（`bin/vlang`，第三步 S3 起）有自己的一份缓存实现 `selfhost/vcache`，
与上面这份**同根不同格式**：默认根也是 `<repo>/.cache/build`（所以 `--clear` 两边一起清），
但只缓存 exe、条目录在 `<root>/exe/<key 前两位>/<key>/`（`main.bin` + `meta.txt` 逐行
`schema/kind/key/artifact/artifact_sha/dep/dir`），键里额外混入编译指纹（`selfhost/**/*.v`
与 `vlib/compiler/crt` 全量摘要）与源文件正文。用法：

```
bin/vlang examples/basics/hello.v                 # 默认走缓存，命中时打印 (cache)
bin/vlang examples/basics/hello.v --no-cache
bin/vlang --cache-stats --cache-dir .scratch/c    # 条目数 + 占用字节
bin/vlang --cache-clear
```

## 5. 实测（Windows TCC 0.9.27，2026-12-10）

| 场景 | 冷 | 热 | 说明 |
| --- | --- | --- | --- |
| `vcc examples/basics/hello.v` | 162 ms | **67 ms** | 2.4×，省掉 vtcc 进程 + TCC |
| `vtcc selfhost/codegen.v --no-opt` | 879 ms | **97 ms** | 9×，97 ms 已是 Python 启动 + 前端导入的地板 |
| 40 个 `tests/c_only` 语料（vtcc） | 102 ms/个 | 93 ms/个 | 小文件被解释器启动时间主导，收益集中在大文件 |
| `run_cgen_diff_tests.py`（180 例） | 61.6 s | 64.8 s | 整个套件由 V 侧编译器主导，缓存动不了它 |

结论要如实说：**缓存对「重复编同一个大文件」和「交互式改一个文件」有效，对「跑一整套
语料」几乎无效**，因为那部分时间花在自举出来的 `bin/vlang` 上，不经过 Python 前端。
一轮 `run_cgen_diff_tests.py` 会留下约 181 个条目、11 MB；`--clear` 或删 `.cache` 即可回收。

## 6. 已知边界

- **cwd 与路径写法都在键里**：同一文件从两个 cwd、或绝对/相对两种写法编译，会得到两个
  条目。这是保守选择——要共享就得先把 import 图解析出来，而那正是缓存想省掉的事。
- **不做条目淘汰**：只按内容无限增长，靠 `--clear` 或删目录处理。真正需要时再加 LRU。
- **不跨机器共享**：键里含编译器源码与 C 编译器身份，天然只在一台机器上成立。
- **原子性**：条目先写进 `.stage-*` 临时目录，`meta.json` 落盘后再 `os.replace` 整体换名；
  同一键并发构建时后写覆盖先写，不会读到半成品。

## 7. 为什么不按「源文件哈希」单个键

最省事的做法是 `key = sha256(入口文件)`，但它直接错在模块上：改了被 import 的模块，
入口文件没变，就会命中旧产物。第二种错法是只键入口 + 递归 import 列表、却不校验内容，
那等于「改了模块但没换文件清单」时静默出错。最终方案是「内容键 + 逐文件复核」：键负责
把不相关的构建分开，deps 负责把相关的变化抓住。

运行时拆多翻译单元那条曾设想「靠编译缓存抵消拆分带来的体积与重编成本」，随该方案
否决（见 `docs/tcc-backend.md`）；缓存本身仍然独立成立，只是它省的是前端时间。