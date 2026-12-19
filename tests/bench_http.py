#!/usr/bin/env python3
"""HTTP 并发压测：对 board / contacts 的免认证路由打混合流量。

为什么要混合：只压 `/healthz` 好看但没意义（它不碰模板、不碰 SQLite）。这里按
权重打三条免认证路由 —— `/healthz`（探针）、`/static/style.css`（静态文件）、
`/login`（渲染模板 + 读会话 Cookie）—— 覆盖"路由 + 模板渲染 + 文件 IO"。

用法：
    python tests/bench_http.py                          # board，8 并发 × 2000 请求
    python tests/bench_http.py --app contacts
    python tests/bench_http.py --concurrency 16 --requests 5000 --release --cc gcc
    python tests/bench_http.py --json .build/bench.json

本机拦回环时先设 `VLANG_TEST_HOST=192.168.1.128`（和 run_web_example.py 一致）。
"""

from __future__ import annotations

import argparse
import json
import queue
import sys
import threading
import time

import loadlib
from loadlib import APPS, Server, latency_summary, msg

MIX = (("/healthz", 6), ("/static/style.css", 2), ("/login", 2))
READY_CODES = range(200, 400)


def parse_args(argv: list[str]) -> argparse.Namespace:
    p = argparse.ArgumentParser(description="HTTP 并发压测 (vlang web examples)")
    p.add_argument("--app", default="board", choices=sorted(APPS))
    p.add_argument("--concurrency", type=int, default=8, help="并发线程数")
    p.add_argument("--requests", type=int, default=2000, help="总请求数")
    p.add_argument("--warmup", type=int, default=50, help="预热请求数（不计入统计）")
    p.add_argument("--release", action="store_true", help="用 --release 编译")
    p.add_argument("--cc", default=None, help="--cc tcc|gcc|clang")
    p.add_argument("--port", type=int, default=None)
    p.add_argument("--json", default=None, help="把结果写成 JSON")
    return p.parse_args(argv)


def build_queue(total: int) -> queue.Queue:
    """按权重轮转填任务：总量固定时每条路由的比例精确、可复现。"""
    q: queue.Queue = queue.Queue()
    weights = [w for _path, w in MIX]
    paths = [path for path, _w in MIX]
    for i in range(total):
        q.put(_weighted(weights, paths, i))
    return q


def _weighted(weights: list[int], paths: list[str], i: int) -> str:
    total = sum(weights)
    slot = i % total
    acc = 0
    for path, w in zip(paths, weights):
        acc += w
        if slot < acc:
            return path
    return paths[-1]


def worker(port: int, jobs: queue.Queue, out: dict, lock: threading.Lock) -> None:
    latencies: list[float] = []
    local = {"ok": 0, "bad": 0, "error": 0, "by_path": {}, "errors": []}
    while True:
        try:
            path = jobs.get_nowait()
        except queue.Empty:
            break
        started = time.perf_counter()
        try:
            status, _body, _hdr = loadlib.get(port, path, timeout=15.0)
            elapsed = (time.perf_counter() - started) * 1000.0
            latencies.append(elapsed)
            slot = local["by_path"].setdefault(path, {"n": 0, "ms": 0.0, "ok": 0, "bad": 0})
            slot["n"] += 1
            slot["ms"] += elapsed
            if status in READY_CODES:
                local["ok"] += 1
                slot["ok"] += 1
            else:
                local["bad"] += 1
                slot["bad"] += 1
                if len(local["errors"]) < 5:
                    local["errors"].append(f"{path} -> {status}")
        except OSError as exc:
            local["error"] += 1
            if len(local["errors"]) < 5:
                local["errors"].append(f"{path} -> {type(exc).__name__}: {exc}")
    with lock:
        out["latencies"].extend(latencies)
        for key in ("ok", "bad", "error"):
            out[key] += local[key]
        for path, slot in local["by_path"].items():
            agg = out["by_path"].setdefault(path, {"n": 0, "ms": 0.0, "ok": 0, "bad": 0})
            for k in ("n", "ms", "ok", "bad"):
                agg[k] += slot[k]
        out["errors"].extend(local["errors"][:5 - len(out["errors"])])


def main(argv: list[str]) -> int:
    args = parse_args(argv)
    if args.concurrency < 1 or args.requests < 1:
        print("concurrency 与 requests 都要 >= 1", file=sys.stderr)
        return 2

    with Server(args.app, release=args.release, cc=args.cc, port=args.port) as srv:
        for _ in range(args.warmup):
            loadlib.get(srv.port, "/healthz", timeout=15.0)

        jobs = build_queue(args.requests)
        out = {"latencies": [], "ok": 0, "bad": 0, "error": 0, "by_path": {}, "errors": []}
        lock = threading.Lock()
        threads = [threading.Thread(target=worker, args=(srv.port, jobs, out, lock))
                   for _ in range(args.concurrency)]
        rss_before = srv.rss()
        started = time.perf_counter()
        for t in threads:
            t.start()
        for t in threads:
            t.join()
        wall = time.perf_counter() - started
        rss_after = srv.rss()

    done = out["ok"] + out["bad"] + out["error"]
    summary = latency_summary(out["latencies"])
    qps = done / wall if wall > 0 else 0.0

    print(f"app={args.app} concurrency={args.concurrency} requests={done} "
          f"wall={wall:.2f}s qps={qps:.1f}")
    print(f"ok={out['ok']} bad={out['bad']} error={out['error']}")
    print("latency_ms "
          + " ".join(f"{k}={v:.2f}" for k, v in summary.items() if k != "n"))
    for path, slot in sorted(out["by_path"].items()):
        avg = slot["ms"] / slot["n"] if slot["n"] else 0.0
        print(f"  {path:22s} n={slot['n']:6d} ok={slot['ok']:6d} bad={slot['bad']:4d} avg={avg:.2f}ms")
    if out["errors"]:
        print("errors:")
        for line in out["errors"]:
            print("  " + line)
    print(f"rss {loadlib.human_bytes(rss_before)} -> {loadlib.human_bytes(rss_after)}")

    if args.json:
        payload = {
            "app": args.app,
            "concurrency": args.concurrency,
            "requests": done,
            "wall_sec": round(wall, 3),
            "qps": round(qps, 1),
            "ok": out["ok"],
            "bad": out["bad"],
            "error": out["error"],
            "latency_ms": {k: round(v, 2) for k, v in summary.items()},
            "by_path": {p: {"n": s["n"], "ok": s["ok"], "bad": s["bad"],
                            "avg_ms": round(s["ms"] / s["n"], 2) if s["n"] else 0.0}
                        for p, s in sorted(out["by_path"].items())},
            "rss_before": rss_before,
            "rss_after": rss_after,
        }
        with open(args.json, "w", encoding="utf-8") as fh:
            json.dump(payload, fh, ensure_ascii=False, indent=2)
        print(f"json: {args.json}")

    return 0 if out["bad"] == 0 and out["error"] == 0 else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
