#!/usr/bin/env python3
"""产物基准：自举件的 `-O`（中端常量折叠）× C 编译器的优化开关（第五步 S5）。

矩阵里每一格都用 `bin/vlang.exe` 走用户那条路（解析 → 检查 → 生成 C → 调 C
编译器 → 出 exe），量三件事：

* 构建墙钟时间（含中端与 C 编译器，取 repeat 次的中位数）
* 产物字节数
* 产物运行时间（中位数）

默认矩阵 = {tcc 默认, gcc -O0/-O1/-O2/-Os} × {-O 关, -O 开}，工作负载取
`tests/benchmarks/{fib,strings,arrays,maps}.v`。时间与机器强相关，CI 不做门禁；
`--json` 把这次快照写下来，供以后对比。

用法::

    python tests/run_selfhost_opt_bench.py
    python tests/run_selfhost_opt_bench.py --repeat 7 --json tests/benchmarks/selfhost_opt.json
    python tests/run_selfhost_opt_bench.py --vlang bin/vlang.exe --only fib
"""

from __future__ import annotations

import argparse
import json
import os
import shutil
import statistics
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BENCH_DIR = ROOT / "tests" / "benchmarks"
IS_WINDOWS = os.name == "nt"
EXE_SUFFIX = ".exe" if IS_WINDOWS else ""

WORKLOADS = ("fib", "strings", "arrays", "maps")

# (标签, C 编译器名, 追加给 C 编译器的开关)
CONFIGS = (
    ("tcc", "tcc", ""),
    ("tcc+fold", "tcc", ""),
    ("gcc -O0", "gcc", "-O0"),
    ("gcc -O1", "gcc", "-O1"),
    ("gcc -O2", "gcc", "-O2"),
    ("gcc -Os", "gcc", "-Os"),
)


def find_compiler(name: str) -> str | None:
    env = os.environ.get(name.upper())
    if env and Path(env).is_file():
        return env
    if name == "gcc":
        local = (ROOT / "third" / "pygcc" / "py_win_x86_64_gcc" / "data_pack"
                 / "w64devkit" / "bin" / ("gcc.exe" if IS_WINDOWS else "gcc"))
        if local.is_file():
            # w64devkit 的 gcc 需要自己的 bin 目录在 PATH 上才能找到 as。
            os.environ["PATH"] = str(local.parent) + os.pathsep + os.environ.get("PATH", "")
            return str(local)
    if name == "tcc":
        local = ROOT / "third" / "tcc" / ("tcc.exe" if IS_WINDOWS else "tcc")
        if local.is_file():
            return str(local)
    return shutil.which(name)


def run(cmd: list[str], **kw) -> subprocess.CompletedProcess:
    return subprocess.run(cmd, capture_output=True, text=True, **kw)


def build(vlang: Path, src: Path, out: Path, cc: str, cc_opt: str, fold: bool,
          work: Path) -> float:
    cmd = [str(vlang), str(src), "-o", str(out), "--no-cache", "--cc", cc]
    if cc_opt:
        cmd += ["--cc-opt", cc_opt]
    if fold:
        cmd.append("-O")
    start = time.perf_counter()
    proc = run(cmd, cwd=str(work))
    elapsed = time.perf_counter() - start
    if proc.returncode != 0:
        raise RuntimeError(f"{' '.join(cmd)}: {proc.stderr.strip() or proc.stdout.strip()}")
    return elapsed


def time_exe(exe: Path, repeat: int, cwd: Path) -> float:
    samples = []
    for _ in range(repeat):
        start = time.perf_counter()
        proc = run([str(exe)], cwd=str(cwd))
        samples.append(time.perf_counter() - start)
        if proc.returncode != 0:
            raise RuntimeError(f"{exe}: {proc.stderr.strip()}")
    return statistics.median(samples)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--vlang", default=str(ROOT / "bin" / ("vlang.exe" if IS_WINDOWS else "vlang")))
    ap.add_argument("--repeat", type=int, default=5)
    ap.add_argument("--only", default="", help="只跑这些工作负载（逗号分隔）")
    ap.add_argument("--json", default="", help="把本次结果写成 JSON 快照")
    ap.add_argument("--work", default="", help="保留中间产物的目录")
    args = ap.parse_args()

    vlang = Path(args.vlang).resolve()
    if not vlang.is_file():
        print(f"error: {vlang} not found; build it first (pwsh build_selfhost.ps1)", file=sys.stderr)
        return 1

    workloads = [w for w in (args.only.split(",") if args.only else WORKLOADS) if w]
    missing = [w for w in workloads if not (BENCH_DIR / f"{w}.v").is_file()]
    if missing:
        print(f"error: missing workloads: {', '.join(missing)}", file=sys.stderr)
        return 1

    compilers = {}
    for name in ("tcc", "gcc"):
        found = find_compiler(name)
        if found:
            compilers[name] = found

    tmp = None
    if args.work:
        work_root = Path(args.work)
        work_root.mkdir(parents=True, exist_ok=True)
    else:
        tmp = tempfile.TemporaryDirectory(prefix="vlang_s5_")
        work_root = Path(tmp.name)

    results: dict[str, dict] = {}
    try:
        for name in workloads:
            src = BENCH_DIR / f"{name}.v"
            per_wl: dict[str, dict] = {}
            base_run = None
            base_size = None
            for label, cc_name, cc_opt in CONFIGS:
                if cc_name not in compilers:
                    continue
                cell = work_root / f"{name}_{label.replace(' ', '_').replace('+', '_')}"
                cell.mkdir(parents=True, exist_ok=True)
                exe = (cell / (name + EXE_SUFFIX)).resolve()
                fold = label.endswith("+fold")
                try:
                    build_s = build(vlang, src, exe, compilers[cc_name], cc_opt, fold, cell)
                    run_s = time_exe(exe, args.repeat, cell)
                except RuntimeError as exc:
                    print(f"FAIL {label}/{name}: {exc}", file=sys.stderr)
                    return 1
                size = exe.stat().st_size
                if label == "tcc":
                    base_run = run_s
                    base_size = size
                per_wl[label] = {
                    "build_s": round(build_s, 4),
                    "exe_bytes": size,
                    "run_s": round(run_s, 4),
                    "size_vs_tcc": round(size / base_size, 3) if base_size else None,
                    "run_vs_tcc": round(run_s / base_run, 3) if base_run else None,
                }
            results[name] = per_wl

            print(f"\n== {name} ==")
            print(f"{'config':<12} {'build':>9} {'exe bytes':>10} {'run':>10} "
                  f"{'size/tcc':>9} {'run/tcc':>8}")
            for label, row in per_wl.items():
                print(f"{label:<12} {row['build_s'] * 1000:>7.0f}ms {row['exe_bytes']:>10} "
                      f"{row['run_s'] * 1000:>8.1f}ms {row['size_vs_tcc']:>9.2f} "
                      f"{row['run_vs_tcc']:>8.2f}")
    finally:
        if tmp is not None:
            tmp.cleanup()

    if args.json:
        out = Path(args.json)
        if not out.is_absolute():
            out = ROOT / out
        payload = {
            "generated_at": time.strftime("%Y-%m-%d"),
            "platform": sys.platform,
            "note": "Single-machine snapshot; timings are not portable, sizes are.",
            "vlang": str(vlang),
            "cc": {k: v for k, v in compilers.items()},
            "results": results,
        }
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
        print(f"\nsnapshot written: {out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
