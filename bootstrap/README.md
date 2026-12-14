# bootstrap — 无 Python 起步的 C 种子

`stage1.c` 是 `selfhost/codegen.v` 的 C 输出（`vtcc.py --no-opt` 生成，5,060,904 字节，
SHA-256 `0AE808E54009…`）。把它连同仓库里的运行时交给任意 C 编译器，就能得到第一台
自举编译器；这台编译器再编自己，得到的 C 必须与种子逐字节相同。**整条路径不需要 Python。**

```
bootstrap/stage1.c ──cc──> bin/vlang-stage1 ──编自己──> bin/vlang
                               └── -c selfhost/codegen.v == stage1.c（不动点）
```

## 怎么用

```sh
make bootstrap                 # 或 ./build_selfhost.sh
make bootstrap-check           # 只校对种子，不产出 bin/vlang
pwsh -NoProfile -File build_selfhost.ps1           # Windows（third\tcc 优先）
pwsh -NoProfile -File build_selfhost.ps1 -Check    # Windows 只校对
```

脚本做同样的三件事，任何一步失败都以非 0 退出：

1. 用宿主 C 编译器把 `bootstrap/stage1.c` 编成 `bin/vlang-stage1`（`-I vlib/compiler/crt`
   提供 `funcs.c` 与 `messages.h`；Windows 另加 `-lws2_32`）。
2. 让 `bin/vlang-stage1` 编 `selfhost/codegen.v`，把得到的 C 与种子逐字节比较——**这就是防漂移判据**。
3. 用同一台编译器把它自己编成 `bin/vlang`，再用 `bin/vlang` 复算一次 C 并与种子比较，
   最后编一个 `hello` 冒烟。

`--cc <path>` / `-Cc <path>` 指定 C 编译器；默认按 `third\tcc` → w64devkit gcc →
PATH 上的 `tcc`/`gcc` 找。

## 产物选型：`-O` 与 C 编译器开关

`bin/vlang` 的 `-O` 是**中端常量折叠**，与 C 编译器的 `-O2` 不是一回事。实测（S3、S5）：

| 配置 | fib(32) 体积 / 运行 | 构建时间 | 说明 |
|---|---|---|---|
| tcc 默认 | 24,576 B / 409 ms | ~100 ms | 默认路径，体积门禁按它算 |
| tcc `-O` | 24,576 B / 411 ms | ~100 ms | 折叠对编译器自身与小样例无感 |
| gcc `-O2` | 96,334 B / 25.6 ms | ~340 ms | 计算密集负载快 16 倍，体积 ×3.9 |
| gcc `-Os` | 94,219 B / 64.4 ms | ~320 ms | gcc 里最小，但比 `-O2` 慢 |

分配密集的负载（`strings` 反复拼串）gcc 只快 11%——瓶颈在 `malloc`/拷贝，不在代码生成。
所以：**迭代用 tcc（构建快、体积小），出成品用 `--release`**。

```bash
bin/vlang app.v --release -o app          # = --cc gcc --cc-opt -O2
bin/vlang app.v --cc gcc --cc-opt -Os -o small
make bench-selfhost                        # 复跑矩阵，写 tests/benchmarks/selfhost_opt.json
```

编译器自己也一样：把种子用 gcc -O2 编一遍得到 3,458,090 B 的 `bin/vlang`（tcc 版
7,649,280 B），编 `selfhost/codegen.v` 从 24.87 s 降到 16.74 s，代价是一次性构建 90.9 s。
这一步已经收进构建脚本，不用手拼命令：

```bash
pwsh -NoProfile -File build_selfhost.ps1 -Release   # Windows
./build_selfhost.sh --release                       # Linux / macOS
make bootstrap-release                              # 同上
```

`-Release`/`--release` 做三件事：默认改用 gcc（有 gcc 就不选 tcc）、种子的 C 编译用
`-O2`（默认 `-O1`）、自编译那一步加 `--cc-opt -O2`。三阶段的**逐字节 C 比较照旧**——
判据是生成的 C，不是可执行文件，所以优化不影响不动点。CI 的
`scripts/ci_linux.sh` 会在免 Python 构建之后跑一次发布构建并冒烟（`SKIP_RELEASE=1` 可跳过）。

`--cc-opt` 只放行 `-O0/-O1/-O2/-O3/-Os/-g/-g0`：命令行最后是拼成一条 shell 串交给
`os.system`，自由文本等于放行第二条命令。

## 种子的边界

- **不是独立文件**：生成的 C 第 5 行是 `#include "funcs.c"`，运行时取自
  `vlib/compiler/crt/funcs.c`（含 `messages.h`）。所以种子必须留在仓库里用，
  单独拷走 `stage1.c` 编不过。脚本先把种子拷到仓库内的 `.build/selfhost-<pid>`
  再编，是为了让 `"funcs.c"` 只可能解析到 `vlib/compiler/crt`，不会被别的目录残留
  副本顶掉；构建结束该目录自删，不往 `%TEMP%`/`/tmp` 写东西。
  （`vtcc.py` 会把裁剪后的 `funcs.c`/`messages.h` 写在输出 C 旁边，所以
  `bootstrap/funcs.c`、`bootstrap/messages.h` 一旦出现就是再生副产物，已在 `.gitignore` 里。）
- **种子不做运行时裁剪**：`rt_trim` 的作用是压小**产物体积**，种子编出来的
  `bin/vlang-stage1` 带整份运行时（Windows TCC 7,592,448 字节，S2/S3 接入完整语义
  检查与缓存、`-O` 之后变大），语义不受影响；它产出的用户程序照常裁剪（`hello` 22,016 字节）。
- **语义检查已经在内**：`selfhost/vsem`（`sem.py` 的移植，第二步 S1/S2）已接进
  `selfhost/codegen.v`，所以种子编出来的编译器会报 `vc: error: sem: ...`
  （`x int = 'abc'`、未知函数、私有字段、泛型实参不匹配等；退出码 2）。检查器覆盖
  不到的构造返回 unsupported，此时按“不检查”继续生成，不拒合法程序。
- **`-O` 与缓存默认不同步影响种子**：S3 的 `-O`（`selfhost/viropt`）是显式开关、默认关，
  种子与不动点比对都走默认路径；构建缓存（`selfhost/vcache`）默认开，但
  `build_selfhost.ps1` 在 stage1→bin 与 `hello` 冒烟两步显式加 `--no-cache`，
  避免缓存命中把不动点问题盖住。需要更小的产物时用 `bin/vlang -O`，对编译器自身
  只省千分之一量级（见 `CHANGELOG.md` 的 S3 条目）。
- **诊断带位置**（第四步 S4）：`vparse.Node` 有 `pos`（源文件字节偏移，`-1`
  表示未知），自举报的语义诊断与 Python 侧同形：
  `<file>:<line>:<col>: vc: error: sem: ...`。位置口径是"语句起点 / 表达式起点 /
  声明起点"，与 Python 的 `at(span)` 一致；唯一已知差异是
  `p := unsafe { cast(x) }` 这类语句（Python 的 span 落在 unsafe 操作数上，
  自举报语句真正的起点），差分脚本把它列进 `POS_QUIRKS`。
- **不含第三方二进制**：`third/` 只入库 README，C 编译器请用系统自带的，
  或先跑 `scripts/setup_tools.py`。
- **平台中立**：同一份种子在 Windows 与 Linux 上由 `vtcc.py` 复算都是同一串字节
  （2026-12-14 实测），所以仓库只存一份，CI 在 Linux 上就能校验它。
- **内存**：`selfhost/codegen.v` 的 64 位自举峰值在 S2 之后是 7.2 GB（v0.5.0 约
  3.7 GB，涨的是检查器本身），4 GB 的机器会被 OOM kill（与 Python 驱动路径同一已知
  限制，见 `roadmap.md`）；脚本会打印提示而不是静默失败。注意本项目运行时的数组
  切片 `arr[a..b]` 是**深拷贝**，别用它当栈弹出（`selfhost/vtrim` 曾因此在 7 万项
  队列上烧掉 23 GB）。
- **矩阵复跑与 `SKIP_HEAVY`**（第七步 S7，v0.5.1）：同一份代码在
  Windows/Linux × TCC/GCC 四格上重跑过 S1–S6 的套件，判定一致。Linux 那两格
  编 `selfhost/codegen.v` 时 `vlang-stage1` 的 RSS 到 3.65 GB 就被 4 GB cgroup
  杀掉（`exit -9`，容器内 `swapon` 被拒、`memory.max` 只读），所以
  `scripts/ci_linux.sh` 提供 `SKIP_HEAVY=1` 跳过三组重步骤（F4/F5 不动点、
  种子漂移、免 Python 自举），`SKIP_RELEASE=1` 单独跳发布构建；每组跳过都会打印
  一行说明。要覆盖这三组，Linux 侧需要 ≥8 GB 内存。

## 什么时候要重生成

改了 `selfhost/codegen.v`（或它依赖的 `vdriver`/`vlex`/`vparse`/`vtrim`/`vmodules`/
`vtypes`/`vsem`/`vcache`/`viropt`）、`vlib/compiler/crt/funcs.c`、`crt/messages.h`
中的任何一处，种子就过期了，必须与源码改动**同一个提交**重生成：

```sh
python vlib/compiler/vtcc.py selfhost/codegen.v -o bootstrap/stage1.c --no-opt
```

CI（`scripts/ci_linux.sh` 的 "C seed drift check"）会用同样的命令重算一次并与仓库里的
种子比较，不一致即红——忘了重生成不会悄悄溜过去。`.gitattributes` 里
`bootstrap/*.c -text` 禁止任何换行转换，保证跨平台逐字节可比。
