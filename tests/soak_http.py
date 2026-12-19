#!/usr/bin/env python3
"""Soak（长跑）测试：按固定节奏打流量，盯失败率与服务进程的常驻内存。

判定标准（与 roadmap 的 P5 DoD 对齐）：
- 全程 0 失败（连接错误、5xx 都算失败）；
- 常驻内存增长 < `--max-growth`%（默认 5，相对"预热后"的基线）。

24 小时要真机跑：`python tests/soak_http.py --duration 86400 --interval 10`。
脚本本身不假设时长，默认只跑 60 秒 —— 那是"能跑通、内存不涨"的冒烟级检查，
报告里要区分"短跑已过"和"24h 未测"。

用法：
    python tests/soak_http.py                          # board，60 秒，5 秒一轮
    python tests/soak_http.py --duration 600 --interval 5
    python tests/soak_http.py --app contacts --release --cc gcc
    python tests/soak_http.py --json .build/soak.json

退出码：0 = PASS，1 = 有失败或内存增长超限，2 = 参数错。
"""

from __future__ import annotations

import argparse
import json
import sys
import time

import loadlib
from loadlib import APPS, Server

PATHS = ("/healthz", "/static/style.css", "/login")
READY_CODES = range(200, 400)


def parse_args(argv: list[str]) -> argparse.Namespace:
    p = argparse.ArgumentParser(description="HTTP soak (vlang web examples)")
    p.add_argument("--app", default="board", choices=sorted(APPS))
    p.add_argument("--duration", type=int, default=60, help="总时长（秒）")
    p.add_argument("--interval", type=float, default=5.0, help="每轮间隔（秒）")
    p.add_argument("--rounds-batch", type=int, default=20, help="每轮请求数")
    p.add_argument("--max-growth", type=float, default=5.0, help="允许的内存增长百分比")
    p.add_argument("--release", action="store_true")
    p.add_argument("--cc", default=None)
    p.add_argument("--port", type=int, default=None)
    p.add_argument("--json", default=None)
    return p.parse_args(argv)


def main(argv: list[str]) -> int:
    args = parse_args(argv)
    if args.duration < 1 or args.interval <= 0 or args.rounds_batch < 1:
        print("duration>=1, interval>0, rounds-batch>=1", file=sys.stderr)
        return 2

    fails = 0
    errors: list[str] = []
    sent = 0
    rounds = 0
    rss_samples: list[int] = []

    with Server(args.app, release=args.release, cc=args.cc, port=args.port) as srv:
        # 预热：先把模板/静态文件读进 OS 缓存，让内存基线稳定下来。
        for path in PATHS:
            loadlib.get(srv.port, path, timeout=10.0)
        time.sleep(1.0)
        base_rss = srv.rss()
        if base_rss:
            rss_samples.append(base_rss)

        started = time.perf_counter()
        next_tick = started
        while True:
            now = time.perf_counter()
            if now - started >= args.duration:
                break
            if now < next_tick:
                time.sleep(min(next_tick - now, 0.2))
                continue
            next_tick += args.interval
            rounds += 1
            for i in range(args.rounds_batch):
                path = PATHS[(rounds + i) % len(PATHS)]
                sent += 1
                try:
                    status, _body, _hdr = loadlib.get(srv.port, path, timeout=10.0)
                    if status not in READY_CODES:
                        fails += 1
                        if len(errors) < 10:
                            errors.append(f"round {rounds}: {path} -> {status}")
                except OSError as exc:
                    fails += 1
                    if len(errors) < 10:
                        errors.append(f"round {rounds}: {path} -> {type(exc).__name__}: {exc}")
            sample = srv.rss()
            if sample:
                rss_samples.append(sample)
            if rounds % 6 == 0:
                print(f"  t={time.perf_counter() - started:6.1f}s sent={sent:6d} "
                      f"fails={fails} rss={loadlib.human_bytes(sample)}", flush=True)
        wall = time.perf_counter() - started
        end_rss = rss_samples[-1] if rss_samples else None
        peak_rss = max(rss_samples) if rss_samples else None
        log_tail = srv.tail_log(400)

    growth = None
    if base_rss and end_rss:
        growth = (end_rss - base_rss) / base_rss * 100.0

    print(f"app={args.app} duration={wall:.1f}s rounds={rounds} requests={sent} fails={fails}")
    print(f"rss base={loadlib.human_bytes(base_rss)} end={loadlib.human_bytes(end_rss)} "
          f"peak={loadlib.human_bytes(peak_rss)} growth={growth if growth is None else round(growth, 2)}%")
    if errors:
        print("errors:")
        for line in errors:
            print("  " + line)
    if log_tail:
        print("server log (tail):")
        print("  " + log_tail.replace("\n", "\n  "))

    ok = fails == 0 and (growth is None or growth < args.max_growth)
    verdict = "PASS" if ok else "FAIL"
    print(f"{verdict}: fails={fails} growth_limit={args.max_growth}% "
          f"(24h 需真机长跑：--duration 86400)")

    if args.json:
        payload = {
            "app": args.app,
            "duration_sec": round(wall, 1),
            "rounds": rounds,
            "requests": sent,
            "fails": fails,
            "rss_base": base_rss,
            "rss_end": end_rss,
            "rss_peak": peak_rss,
            "growth_pct": None if growth is None else round(growth, 2),
            "max_growth_pct": args.max_growth,
            "verdict": verdict,
            "errors": errors,
        }
        with open(args.json, "w", encoding="utf-8") as fh:
            json.dump(payload, fh, ensure_ascii=False, indent=2)
        print(f"json: {args.json}")

    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
