#!/usr/bin/env python3
"""Reproducible micro-benchmarks for the C/TCC backend.

The script measures three things per compiler:
  * transpile wall time for a generated 100-function source,
  * median runtime of a few small workloads,
  * generated C and executable size.

Timings are machine-specific. `baseline.json` records one release snapshot so a
later run can flag large regressions; CI does not gate on them.

Usage:
    python tests/run_benchmarks.py
    python tests/run_benchmarks.py --cc gcc
    python tests/run_benchmarks.py --cc both --repeat 5
    python tests/run_benchmarks.py --update-baseline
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
VTCC = ROOT / "vlib" / "compiler" / "vtcc.py"
BENCH_DIR = ROOT / "tests" / "benchmarks"
BASELINE = BENCH_DIR / "baseline.json"
IS_WINDOWS = os.name == "nt"
EXE_SUFFIX = ".exe" if IS_WINDOWS else ""

WORKLOADS = ("fib", "strings", "arrays", "maps")


def find_tcc() -> str | None:
    env = os.environ.get("TCC")
    if env and Path(env).is_file():
        return env
    local = ROOT / "third" / "tcc" / ("tcc.exe" if IS_WINDOWS else "tcc")
    if local.is_file():
        return str(local)
    return shutil.which("tcc")


def find_gcc() -> str | None:
    env = os.environ.get("GCC")
    if env and Path(env).is_file():
        return env
    local = (
        ROOT / "third" / "pygcc" / "py_win_x86_64_gcc" / "data_pack"
        / "w64devkit" / "bin" / ("gcc.exe" if IS_WINDOWS else "gcc")
    )
    if local.is_file():
        return str(local)
    return shutil.which("gcc")


def compiler_for(kind: str) -> str | None:
    cc = find_tcc() if kind == "tcc" else find_gcc()
    if cc and IS_WINDOWS:
        # The bundled w64devkit GCC needs its own bin directory on PATH so it
        # can find `as`; the test runners make the same adjustment.
        bin_dir = str(Path(cc).parent)
        os.environ["PATH"] = bin_dir + os.pathsep + os.environ.get("PATH", "")
    return cc


def compile_flags(kind: str) -> list[str]:
    return ["-O2"] if kind == "gcc" else []


def stress_source() -> str:
    lines = ["fn helper(x int) int {", "\treturn x + 1", "}", ""]
    for i in range(100):
        lines.extend([f"fn f{i}(x int) int {{", f"\treturn helper(x) + {i}", "}", ""])
    lines.extend(["fn main() {", "\tmut total := 0"])
    for i in range(100):
        lines.append(f"\ttotal = total + f{i}({i})")
    lines.extend(["\tprintln(total)", "}", ""])
    return "\n".join(lines)


def run(cmd: list[str], **kwargs) -> subprocess.CompletedProcess:
    return subprocess.run(cmd, capture_output=True, text=True, **kwargs)


def time_transpile(source: Path, out_c: Path) -> float:
    best = None
    for _ in range(3):
        start = time.perf_counter()
        proc = run([sys.executable, str(VTCC), str(source), "-o", str(out_c)])
        elapsed = time.perf_counter() - start
        if proc.returncode != 0:
            raise RuntimeError(proc.stderr.strip() or proc.stdout.strip())
        best = elapsed if best is None else min(best, elapsed)
    return best or 0.0


def build(cc: str, kind: str, source_c: Path, exe: Path) -> None:
    proc = run([cc] + compile_flags(kind) + ["-o", str(exe), str(source_c)])
    if proc.returncode != 0:
        raise RuntimeError(proc.stderr.strip() or proc.stdout.strip())


def measure_run(exe: Path, repeat: int) -> float:
    samples = []
    for _ in range(repeat):
        start = time.perf_counter()
        proc = run([str(exe)])
        samples.append(time.perf_counter() - start)
        if proc.returncode != 0:
            raise RuntimeError(proc.stderr.strip() or proc.stdout.strip())
    return statistics.median(samples)


def bench_one(kind: str, cc: str, repeat: int, tmp: Path) -> dict:
    result: dict[str, dict] = {}

    stress = tmp / "compile_stress.v"
    stress.write_text(stress_source(), encoding="utf-8")
    stress_c = tmp / "compile_stress.c"
    result["compile"] = {
        "transpile_s": round(time_transpile(stress, stress_c), 4),
        "c_bytes": stress_c.stat().st_size,
    }

    for name in WORKLOADS:
        source = BENCH_DIR / f"{name}.v"
        source_c = tmp / f"{name}.c"
        exe = tmp / f"{name}_{kind}{EXE_SUFFIX}"
        time_transpile(source, source_c)
        build(cc, kind, source_c, exe)
        result[name] = {
            "run_s": round(measure_run(exe, repeat), 4),
            "c_bytes": source_c.stat().st_size,
            "exe_bytes": exe.stat().st_size,
        }
    return result


def print_table(kind: str, result: dict) -> None:
    print(f"\n== {kind} ==")
    print(f"{'benchmark':<10} {'run median':>12} {'C bytes':>10} {'exe bytes':>10}")
    for name, row in result.items():
        run_s = row.get("run_s")
        run_text = f"{run_s * 1000:.1f} ms" if run_s is not None else "-"
        exe_text = str(row.get("exe_bytes", "-"))
        print(f"{name:<10} {run_text:>12} {row['c_bytes']:>10} {exe_text:>10}")


def load_baseline() -> dict:
    if BASELINE.is_file():
        return json.loads(BASELINE.read_text(encoding="utf-8"))
    return {"cc": {}}


def compare(kind: str, current: dict, baseline: dict, tolerance: float) -> list[str]:
    saved = baseline.get("cc", {}).get(kind, {})
    warnings = []
    for name, row in current.items():
        old = saved.get(name)
        if not old:
            continue
        run_s = row.get("run_s")
        if run_s is not None and old.get("run_s"):
            ratio = run_s / old["run_s"]
            if ratio > 1.0 + tolerance:
                warnings.append(
                    f"{kind}/{name}: runtime {ratio:.2f}x baseline "
                    f"({run_s * 1000:.1f} ms vs {old['run_s'] * 1000:.1f} ms)")
        old_size = old.get("exe_bytes")
        if old_size and row.get("exe_bytes"):
            ratio = row["exe_bytes"] / old_size
            if ratio > 1.0 + tolerance:
                warnings.append(
                    f"{kind}/{name}: executable {ratio:.2f}x baseline "
                    f"({row['exe_bytes']} vs {old_size} bytes)")
    return warnings


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cc", choices=("tcc", "gcc", "both"), default="tcc")
    parser.add_argument("--repeat", type=int, default=3)
    parser.add_argument("--tolerance", type=float, default=0.50,
                        help="regression tolerance against baseline (default 50%%)")
    parser.add_argument("--update-baseline", action="store_true")
    args = parser.parse_args()

    kinds = ["tcc", "gcc"] if args.cc == "both" else [args.cc]
    baseline = load_baseline()
    all_results = baseline.setdefault("cc", {})
    had_error = False

    for kind in kinds:
        cc = compiler_for(kind)
        if not cc:
            print(f"skip {kind}: compiler not found", file=sys.stderr)
            had_error = True
            continue
        with tempfile.TemporaryDirectory(prefix=f"vlang_bench_{kind}_") as tmp:
            try:
                result = bench_one(kind, cc, args.repeat, Path(tmp))
            except RuntimeError as exc:
                print(f"{kind}: {exc}", file=sys.stderr)
                had_error = True
                continue
        print_table(kind, result)
        if not args.update_baseline:
            for line in compare(kind, result, baseline, args.tolerance):
                print(f"WARN {line}")
        all_results[kind] = result

    if args.update_baseline:
        baseline["generated_at"] = time.strftime("%Y-%m-%d")
        baseline["note"] = "Single Linux/Windows snapshot; timings are not portable."
        BASELINE.write_text(json.dumps(baseline, indent=2) + "\n", encoding="utf-8")
        print(f"\nbaseline written: {BASELINE}")
    return 1 if had_error else 0


if __name__ == "__main__":
    sys.exit(main())
