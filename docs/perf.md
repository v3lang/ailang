# 压测与 soak 报告（P5-12）

结论先说三条：

1. **吞吐与延迟达标**：board 在 8 并发下 2,083 QPS（p50 1.87 ms / p99 12.14 ms），
   contacts 2,944 QPS（p50 1.51 ms / p99 11.82 ms），2000 请求 0 失败。
2. **常驻内存不达标**：每请求约 12–100 KiB 常驻增长，且**线性**。这是"运行时没有
   回收机制"的直接后果，不是某一条路径的 bug。**24 小时 soak（< 5%）现在过不了。**
3. 本轮顺带修掉了一处真实的浪费：`v_net_recv_line` / `v_net_recv_upto` 原来把
   4 KiB（或 max）的缓冲整块当返回值，一个 HTTP 头 9 行就是 9 × 4 KiB/请求；
   改成临时缓冲 + 按实际长度复制后，探针路由从 36.8 KiB/请求降到 12.9 KiB/请求。

## 怎么跑

```sh
# 压测（混合免认证路由：/healthz 60% + /static/style.css 20% + /login 20%）
python tests/bench_http.py --requests 2000 --concurrency 8 --release --cc gcc
python tests/bench_http.py --app contacts --json .build/bench.json

# soak（默认 60 秒；24h 用 --duration 86400）
python tests/soak_http.py --duration 60 --release --cc gcc
python tests/soak_http.py --duration 180 --interval 3 --rounds-batch 40 --release --cc gcc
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
| contacts | 8 | 0.68 s | 2,944 | 1.51 ms | 10.44 ms | 11.82 ms | 12.40 ms | 0 |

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

| 配置 | 时长 | 请求 | 失败 | RSS 起→止 | 增长 | 判定 |
|---|---|---|---|---|---|---|
| TCC 调试，5 s/轮 ×20 | 60 s | 240 | 0 | 14.5 → 32.2 MiB | +122% | FAIL |
| TCC 调试，2 s/轮 ×50 | 240 s | 6,000 | 0 | 14.5 → 462.6 MiB | +3,090% | FAIL |
| release，5 s/轮 ×20 | 60 s | 240 | 0 | 14.6 → 13.9 MiB | −4.79% | PASS |
| release，3 s/轮 ×40 | 180 s | 2,400 | 0 | 14.6 → 72.5 MiB（峰值 79.6） | +398% | FAIL |
| release（Linux），3 s/轮 ×40 | 180 s | 2,400 | 0 | 4.6 → 128.8 MiB | +2,684% | FAIL |

Linux 那一格的绝对增长比 Windows 大得多（≈53 KiB/请求 vs 24.7），不是 Linux 版多分配，
而是 Windows 的 WorkingSet 计数会把已释放/未触达的页从进程工作集里剔掉，Linux 的
RSS 是把分配过的匿名页老实记着。**跨平台看，Linux 的数字更接近真实堆占用**，
这也说明"无回收"不只是 Windows 的现象。

60 秒那一格的 PASS 是**假象**：请求太少（240）且 Windows 会在内存压力下回收工作集
（WorkingSet），短窗口内看不出斜率。把时长拉到 180 秒、2,400 请求，线性立刻显形
（约 24.7 KiB/请求）。判定只认更长的那两格。

## 为什么涨，涨在哪

单路由测量（compiler 默认调试产物，每路由 400 请求，先预热 20）：

| 路由 | 修前 | 修后 | 差值来自 |
|---|---|---|---|
| `/healthz` | 36.8 KiB/请求 | 12.9 KiB/请求 | `read_line` 的整块缓冲（已修） |
| `/static/style.css` | 70.5 KiB/请求 | 45.8 KiB/请求 | 上面的 + `read_upto` 整块缓冲 + 请求对象 |
| `/login` | 124.0 KiB/请求 | 100.2 KiB/请求 | 上面的 + 模板渲染（json 页面树 + HTML 拼接） |

已修的一处是确定性的浪费：

```c
/* 以前：把 max+1 的缓冲直接当返回值 */
buf = (char *)v_alloc(max + 1);   /* 占 4 KiB，交给 V 之后永远不释放 */
return buf;
/* 现在：临时缓冲 malloc/free，返回值按实际长度复制 */
buf = (char *)malloc(max + 1);
out = v_strdup_len(buf, n);
free(buf);
```

剩下的 12.9 KiB（探针）来自每请求的 `Request`/`Header` 数组、`read_head` 的
`strings.Builder` 扩容与最终 `str()` 复制、`parse_request` 里的 `split`/`trim`
子串。这些都在 V 堆上，运行时不回收 —— 每请求分配多少就留多少。

## 24 小时可行性

按混合流量 24.7 KiB/请求估算：1 QPS 一天 86,400 请求 ≈ **2.1 GiB/天**；10 QPS
就是 21 GiB/天。任何真实流量下 24h 之前必然 OOM。所以 `roadmap` 里
"24h soak：内存增长 < 5%" 这一条**保持未勾选**，原因写在这里，而不是靠"脚本能跑"
蒙过去。

要让它成立，缺的是**请求级的回收**，二选一：

1. **把 `runtime.scope_begin/scope_end` 接到请求边界**（`vlib/net/http` 的请求循环
   里，响应写完再 `scope_end`）。难点不在接线，而在**逃逸**：会话表、模板 `Set`、
   配置快照这些跨请求对象若分配在请求 arena 里，`scope_end` 后就是悬垂指针。
   需要一张明确的"允许逃逸"清单，并用 `use_arena(false)` 之类的开关在插入处转存到
   稳定堆。做完要跑遍 354 项 c-only + web E2E + 自举不动点，工作量以天计。
2. **精确 GC**（标记清扫或引用计数）。更彻底，也更大。

两条都属于"改运行时语义"，不适合塞在 P5 收尾里做。建议作为 v0.7 的第一项，
并且以本报告的数字作为验收基线（同一脚本、同一参数，跑 24h 看增长）。

## 复现与限制

- 数据主体在 Windows 11 本机（回环被拦，客户端与服务端同机，走局域网地址）；
  Linux 侧（云主机 Ubuntu 22.04 / gcc 11.4 / 2 核 3 GB）复跑了 board 的压测与
  180 秒 soak，数字见上两节。云主机是共享虚机，QPS 只作量级参考。
- 脚本在 POSIX 上探活前会给探测 socket 开 `SO_REUSEADDR`：不这样做，上一轮压测
  留下的 `TIME_WAIT` 会让 `bind` 失败并误报"端口被占用"（Windows 的 `SO_REUSEADDR`
  语义不同，不能开）。
- 单进程串行 accept，未测多进程/多线程 accept；`vlib/task` 的工作池没参与 HTTP 路径。
- 数字是"能稳定复现的相对量级"，不是绝对性能承诺：同机跑虚拟机、杀毒、电源模式
  都会影响 p99。
