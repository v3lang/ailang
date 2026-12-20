# 压测与 soak 报告（P5-12；0.6.0 收口后更新）

结论先说四条：

1. **吞吐与延迟达标**：board 在 8 并发下 2,083 QPS（p50 1.87 ms / p99 12.14 ms），
   contacts 2,944 QPS（p50 1.51 ms / p99 11.82 ms），2000 请求 0 失败。
2. **常驻内存达标**：请求级 arena 接到 HTTP 请求边界、结构体实例不再绕开 arena 之后，
   board 180 s / 2,400 请求 14.4 → 14.2 MiB（−0.9%），1,200 s / 24,000 请求
   14.4 → 10.9 MiB（−24.5%，1,200 s 全程在 10.6–15.2 MiB 的工作集噪声内，无上行趋势），
   per-route 探针 `/healthz` −0.9 KiB/请求、`/static/style.css` 0.2、`/login` 0.0。
   **修复前**同一脚本 180 s 是 14.6 → 72.5 MiB（+398%）。
3. **根因是两个**：① 运行时没有回收机制（V 堆只增不减）；② 生成器用裸
   `calloc(1, sizeof(S_n))` 建结构体堆实例，于是每个 `json.Value`（144 字节）都在
   系统堆上，`scope_end` 收不到——这是 24h 门槛的真正阻塞点，用 `--wrap=malloc`
   统计"未释放字节"+ gdb 断点定位，改成 `v_zalloc` 后同一探针 RSS 从 143 MiB 线性增长
   变为 7.7 MiB 恒定（详见"根因定位"一节）。
4. **24h 真机长跑没有执行**（需要一整天）。门槛判定用的是 1,200 s / 24,000 请求的实测
   斜率（0 增长）+ 可复跑脚本；要正式验收，用
   `python tests/soak_http.py --duration 86400 --release --cc gcc` 复跑同一参数即可。

## 怎么跑

```sh
# 压测（混合免认证路由：/healthz 60% + /static/style.css 20% + /login 20%）
python tests/bench_http.py --requests 2000 --concurrency 8 --release --cc gcc
python tests/bench_http.py --app contacts --json .build/bench.json

# soak（默认 60 秒；24h 用 --duration 86400）
python tests/soak_http.py --duration 60 --release --cc gcc
python tests/soak_http.py --duration 180 --interval 3 --rounds-batch 40 --release --cc gcc
python tests/soak_http.py --duration 1200 --interval 2 --rounds-batch 40 --release --cc gcc
```

两个脚本共用 `tests/loadlib.py`：编译示例 → 绑 `0.0.0.0` 起真服务 → 轮询 `/healthz`
就绪 → 打完流量 → 停进程、删临时库。客户端连 `VLANG_TEST_HOST`（默认 `127.0.0.1`，
本机拦回环时设局域网地址）。退出码：0 通过，1 有失败/超限，2 参数错。

## 压测结果

环境：Windows 11，GCC 15.2.0（`-O2 -s`，即 `--release --cc gcc`），服务单进程串行
accept，客户端同一台机器（回环走局域网地址）。混合流量，2000 请求，预热 50。

| 应用 | 并发 | 墙钟 | QPS | p50 | p90 | p99 | max | 失败 |
|---|---|---|---|---|---|---|---|---|
| board | 8 | 0.96 s | 2,083 | 1.87 ms | 11.20 ms | 12.14 ms | 13.14 ms | 0 |
| contacts | 8 | 0.68 s | 2,944 | 1.51 ms | 10.52 ms | 11.82 ms | 12.40 ms | 0 |

0.6.0 的 arena 收口后同参数复测（board，2000 请求 / 8 并发）：0 失败，
p50 1.63 ms、avg 4.46 ms；每请求多一次 `scope_begin`/`scope_end` 与一次 owner 线程判定，
量级不变。

Linux 侧同参数（Ubuntu 22.04、gcc 11.4、2 核 3 GB，客户端走回环）：

| 应用 | 并发 | 墙钟 | QPS | p50 | p90 | p99 | max | 失败 |
|---|---|---|---|---|---|---|---|---|
| board | 8 | 0.88 s | 2,285 | 3.56 ms | 4.85 ms | 6.53 ms | 8.45 ms | 0 |

Linux 的 p50 比 Windows 高、p99 更低（均值 3.48 ms 对 3.4 ms 附近），是两台机器
调度与网卡栈差异，量级一致：**同一套代码在两个平台都是千级 QPS、个位数毫秒**。

TCC 调试产物对照（300 请求 / 4 并发）：1,032 QPS，p50 1.70 ms、p99 22.01 ms ——
即 `--release` 主要压缩的是尾延迟（22 → 12 ms）与体积，吞吐量级同一水平。

按路径拆（board，release）：

| 路由 | 请求 | 平均 |
|---|---|---|
| `/healthz` | 1,200 | 3.72 ms |
| `/login`（渲染模板 + 发 Cookie） | 400 | 4.02 ms |
| `/static/style.css`（读文件 + ETag） | 400 | 3.96 ms |

## soak 结果

修复前（0.5.1 的运行时：V 堆只增不减，结构体 `calloc` 绕开 arena）：

| 配置 | 时长 | 请求 | 失败 | RSS 起→止 | 增长 | 判定 |
|---|---|---|---|---|---|---|
| TCC 调试，5 s/轮 ×20 | 60 s | 240 | 0 | 14.5 → 32.2 MiB | +122% | FAIL |
| TCC 调试，2 s/轮 ×50 | 240 s | 6,000 | 0 | 14.5 → 462.6 MiB | +3,090% | FAIL |
| release，5 s/轮 ×20 | 60 s | 240 | 0 | 14.6 → 13.9 MiB | −4.79% | PASS（假象） |
| release，3 s/轮 ×40 | 180 s | 2,400 | 0 | 14.6 → 72.5 MiB（峰值 79.6） | +398% | FAIL |
| release（Linux），3 s/轮 ×40 | 180 s | 2,400 | 0 | 4.6 → 128.8 MiB | +2,684% | FAIL |

修复后第一层（结构体实例改 `v_zalloc`，Windows，`--release --cc gcc`，board，`-host 0.0.0.0`）：

| 配置 | 时长 | 请求 | 失败 | RSS 起→止 | 增长 | 判定 |
|---|---|---|---|---|---|---|
| 5 s/轮 ×20 | 180 s | 2,400 | 0 | 14.4 → 14.2 MiB | −0.9% | PASS |
| 3 s/轮 ×40 | 600 s | 12,000 | 0 | 14.5 → 15.1 MiB | +4.21% | PASS |
| 2 s/轮 ×40 | 1,200 s | 24,000 | 0 | 14.4 → 10.9 MiB | −24.46% | PASS |

修复后第二层（再加连接级作用域，2026-12-20）：

| 平台 | 配置 | 时长 | 请求 | 失败 | RSS 起→止 | 增长 | 判定 |
|---|---|---|---|---|---|---|---|
| Windows 11 / gcc 15.2 | — | 180 s | 1,440 | 0 | 14.6 → 14.1 MiB | −3.45% | PASS |
| Windows 11 / gcc 15.2 | 3 s/轮 ×40 | 600 s | 8,000 | 0 | 14.7 → 12.7 MiB（峰值 14.7） | −13.48% | PASS |
| WSL2 Ubuntu 24.04 / gcc 13 | 3 s/轮 ×40 | 180 s | 1,200 | 0 | 7.9 → 7.9 MiB | +0.05% | PASS |
| WSL2 Ubuntu 24.04 / gcc 13 | 3 s/轮 ×40 | 1,800 s | 12,000 | 0 | 7.9 → 7.9 MiB（峰值 7.9） | 0.00% | PASS |
| 云主机 Ubuntu 22.04 / gcc 11.4 | 3 s/轮 ×40 | 1,800 s（**修复前**） | 12,000 | 0 | 4.6 → 5.9 MiB | +27.03% | FAIL |

1,200 s 那格的 100 个采样点：前半程均值 14.01 MiB（12.20–15.20），后半程均值
11.64 MiB（10.60–13.00）——**下行而不是上行**，是 Windows 在内存压力下把未触达的页
从工作集里剔掉，不是回收器在起作用。看 24h 可行性要看的正是这个：**没有上行斜率**。

per-route 探针（每路由 400 请求，先预热 20，release 产物）：

| 路由 | 修前 | 修后 |
|---|---|---|
| `/healthz` | 36.8 → 12.9 KiB/请求 | −0.9 KiB/请求 |
| `/static/style.css` | 70.5 → 45.8 KiB/请求 | 0.2 KiB/请求 |
| `/login` | 124.0 → 100.2 KiB/请求 | 0.0 KiB/请求 |

## 根因定位

### 一、请求级 arena 接线

`vlib/net/http/server.v` 的 `serve_conn_scoped`：每请求 `scope_begin(64 KiB)` →
读头 / 解析 / 路由 / 渲染 / 写回 → `scope_end`。keep-alive、协议与 `Connection: close`
的判定**必须**在 `scope_end` 之前完成（`req` 的字符串还在作用域里），故用
`opened`/`sent` 两个布尔量控制跳出。

接线时踩到三处必须一起改的：

1. `v_realloc(NULL, n)` 语义是 `malloc(n)`，生成码里"空串/空数组先长成缓冲"走的正是它，
   丢给系统堆会让整条倍增链（128→256→…→4096）留在堆上（约 12 KiB/请求）；
2. arena 必须**线程自有**：owner 线程才能进块，否则请求作用域一收，工作线程手里的指针
   就成了悬垂指针（TCC 不支持 `__thread`，用运行时自己的线程 id 判定）；
3. 作用域结束不把块还给系统，而是挂到待用链（上限 8 块）复用——Windows 堆不会立刻把
   刚 free 的页交还，每请求一次 malloc/free 会让 RSS 一直涨（约 62 KiB/请求）。

改完 `/healthz` 从 3.9 KiB/请求降到 2.7，但 `/login` 几乎没动（61.8 KiB/请求）。

### 二、144 字节：`json.Value` 绕开 arena

用最小编译期探针（不涉及 HTTP）复现：渲染 board 的 layout+login 模板 4,800 次
→ RSS 每轮 +57 KiB、线性。逐层二分（空串 / `json.empty_object` / 180 个 `of_string` /
180 次 `set`）把范围压到"每个字符串处理 2 次分配"。

用 `-Wl,--wrap=malloc,free,realloc,calloc` 统计"未释放字节"：
**864,000 次 144 字节分配**（4,800 轮 × 360 次），`live_bytes=124,483,001`，
大小直方图只有 144 B 一档，与 RSS 增量（360 × 144 B/轮）完全吻合；
gdb 断在 `n==144` 上给出调用链：

```
#1 __wrap_calloc
#2 v_make_0            at bisect_probe.c:95   ← calloc(1, sizeof(S_0))
#3 fn_json__of_string  at bisect_probe.c:741
```

即 `sizeof(S_0) == 144`（`json.Value` 的 9 个字段），生成器用裸 `calloc` 建它，
于是整棵 JSON 值树都落在系统堆上，`scope_end` 一块也收不回来。

修法：`vtcc.py` 与 `selfhost/codegen.v` 的 `v_new_*` / `v_make_*` / `v_copy_*` 统一改成
`(S_n *)v_zalloc(sizeof(S_n))`。同一探针：修前 RSS 143 MiB 线性上行，修后 7.7 MiB 恒定，
arena 只用 1–2 个 64 KiB 块（`v_arena_new_blocks() == 2`），`scope_end` 的
`live_before` 恒定在 24,400 字节。

### 三、顺带修掉的确定性浪费（P5-12）

```c
/* 以前：把 max+1 的缓冲直接当返回值 */
buf = (char *)v_alloc(max + 1);   /* 占 4 KiB，交给 V 之后永远不释放 */
return buf;
/* 现在：临时缓冲 malloc/free，返回值按实际长度复制 */
buf = (char *)malloc(max + 1);
out = v_strdup_len(buf, n);
free(buf);
```

一个 HTTP 头 9 行就是 9 × 4 KiB/请求，探针路由因此从 36.8 KiB/请求降到 12.9。

### 四、每个连接约 100 字节：建在请求作用域之外的对象

Windows 上已经达标（180 s −0.9%、1,200 s −24%），Linux 云主机复跑却仍线性上行：
180 s 4.5 → 4.8 MiB（+5.56%）、600 s 4.6 → 5.0（+8.11%）、**1,800 s 4.6 → 5.9（+27.03%）**，
12,000 请求 0 失败，斜率约 109 B/请求。同一份代码两个平台结论相反，说明漏的是**平台相关
的页行为**，而不是某条业务路径。

定位时连续走错三步，记下来省时间：

1. **逐路由看 RSS 全是 0.0–0.32 KiB/请求**（`/healthz` 0、`/static` 0、`/login` 0.32）。
   这是假象：几百字节的泄漏被 128 KiB 的页粒度淹没。指标要换成 `--wrap` 统计的
   `live_bytes`/`live_blocks`，不是 RSS；
2. **handler 变体全一样**：去掉 `tmpl.render_layout`、`c.text` 替代 `c.html`、去掉
   `auth.no_store` 及其组合，四个变体都是 327.7 B/请求。说明与 handler 无关；
3. **`serve_conn_scoped` 里打 `sys_stats()` 差值，每请求一条都不打**：没有 `v_alloc`
   绕开 arena 的分配。但 `--wrap` 直方图给出明确答案：400 请求 `live_bytes` +38,416、
   `live_blocks` +1,600，即**每请求 4 个 usable 24 字节块**；三个路由各 450 请求，增长量
   几乎相同（+38～42 KB、+1,597 块）——是每连接/每请求的机制。

结论：`TcpConn`、`peer()` 返回的字符串这些对象在 `accept()` **之后**创建，而请求作用域
在那之后才开，回收时它们已经不在作用域里。

修法（`vlib/net/http/server.v`）：`run`、`serve_one`、`serve_conn` 三处外面再包一层
**连接级作用域**——accept 之前 `runtime.scope_begin(0)`，连接处理完 `scope_end()`，
accept 失败分支也配对；请求作用域嵌套在内。`0` 表示用默认块大小（`Server.scope_bytes`）。

修后证据：

- 指针级：Linux 同一 exe 跑 50 与 450 请求，`live_bytes` / `live_blocks` 完全相同
  （3,698,448 / 52,962）→ **零字节增长**；
- RSS：Linux 951 s / 6,360 请求 4.5 → 4.6 MiB 基本持平（修前同一时刻已 5.3 且在上行）；
- WSL2（Ubuntu 24.04 / gcc 13）180 s / 1,200 请求 7.9 → 7.9 MiB，增长 0.05%。

## 24 小时可行性

现在的数是：**Linux 1,800 s / 12,000 请求 RSS 一点没动**（7.9 MiB 起、7.9 MiB 止、峰值也是
7.9），Windows 1,200 s / 24,000 请求下行（−24%），指针级（`--wrap` 的 `live_bytes` /
`live_blocks`）在同一 exe 上 50 与 450 请求完全相同。三条证据指向同一件事：**没有
"每请求多少字节"的稳定上行**，剩下的只有工作集噪声（±2 MiB 级）。

没有做的事要写清楚：

- **24h 真机长跑仍未执行**（需要一整天机器）。本报告给的是 Linux 1,800 s + Windows 1,200 s
  实测、指针级零增长、per-route 探针；按同一斜率外推 24h 不会出现上行；
- Linux 侧修复后的复跑在 **WSL2**（Ubuntu 24.04 / gcc 13 / 6 核 / 16 GB）上完成，云主机
  （Ubuntu 22.04 / gcc 11.4 / 2 核 3 GB）上的 1,800 s 是**修复前**的 +27.03%——正是它暴露了
  连接级作用域这一层；
- 句柄泄漏只做了"脚本退出码 + 0 失败"级验证，没有单独的 fd 计数门禁。

正式验收命令（同一脚本、同一参数，跑 24h 看增长）：

```sh
python tests/soak_http.py --duration 86400 --interval 2 --rounds-batch 40 --release --cc gcc
```

## 复现与限制

- 数据主体在 Windows 11 本机（回环被拦，客户端与服务端同机，走局域网地址）；
  Linux 侧有两条：云主机（Ubuntu 22.04 / gcc 11.4 / 2 核 3 GB，压测 + 修复前 soak）与
  WSL2（Ubuntu 24.04 / gcc 13 / 6 核 / 16 GB，修复后 180 s 与 1,800 s soak，并验证了
  Linux 上的 TCC 后端）。云主机是共享虚机、WSL2 是微软定制内核，QPS 只作量级参考。
- 脚本在 POSIX 上探活前会给探测 socket 开 `SO_REUSEADDR`：不这样做，上一轮压测
  留下的 `TIME_WAIT` 会让 `bind` 失败并误报"端口被占用"（Windows 的 `SO_REUSEADDR`
  语义不同，不能开）。
- 单进程串行 accept，未测多进程/多线程 accept；`vlib/task` 的工作池没参与 HTTP 路径。
- 数字是"能稳定复现的相对量级"，不是绝对性能承诺：同机跑虚拟机、杀毒、电源模式
  都会影响 p99。
