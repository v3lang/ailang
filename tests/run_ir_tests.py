#!/usr/bin/env python3
"""Regression tests for the C backend's IR optimizer.

Each case is compiled twice: once with the optimizer on (`--stats` must match
the expectation below) and, for the parity case, once with `--no-opt`.  The
resulting C is built with TinyCC and the executable output is compared with the
`.out` file next to the source.  A timeout catches loops that the optimizer
wrongly folded into an infinite loop.
"""

from __future__ import annotations

import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
VTCC = ROOT / "vlib" / "compiler" / "vtcc.py"
CASES = ROOT / "tests" / "ir"

# (source stem, expected `--stats` output)
CASES_STATS = [
    ("fold", "folded=4 propagated=0 branches=0 unreachable=0 dropped=0"),
    ("dead_branch", "folded=0 propagated=0 branches=2 unreachable=0 dropped=0"),
    ("propagate", "folded=2 propagated=2 branches=2 unreachable=0 dropped=0"),
    ("loop_env", "folded=0 propagated=0 branches=0 unreachable=0 dropped=0"),
    ("unreachable", "folded=0 propagated=0 branches=0 unreachable=1 dropped=0"),
    ("assign_invalidate", "folded=1 propagated=1 branches=1 unreachable=0 dropped=0"),
]


def find_cc() -> str:
    cc = os.environ.get("TCC")
    if cc and Path(cc).exists():
        return cc
    if sys.platform == "win32":
        local = ROOT / "third" / "tcc" / "tcc.exe"
        if local.exists():
            return str(local)
    if cc:
        return cc
    return "tcc"


def run(cmd: list[str], **kwargs) -> subprocess.CompletedProcess:
    return subprocess.run(cmd, text=True, capture_output=True, **kwargs)


def compile_and_run(cc: str, c_file: Path, exe: Path) -> str:
    built = run([cc, "-std=c99", "-w", "-O0", "-o", str(exe), str(c_file)])
    if built.returncode != 0:
        raise RuntimeError(f"compile failed: {built.stderr.strip()}")
    got = run([str(exe)], timeout=10)
    if got.returncode != 0:
        raise RuntimeError(f"run failed rc={got.returncode}: {got.stderr.strip()}")
    return got.stdout.replace("\r\n", "\n")


def main() -> int:
    cc = find_cc()
    cc_path = Path(cc)
    if not cc_path.exists() and shutil.which(cc) is None:
        print(f"error: C compiler '{cc}' not found; set TCC=/path/to/tcc", file=sys.stderr)
        return 2

    passed = 0
    failed = 0
    tmp = Path(tempfile.mkdtemp(prefix="vlang-ir-tests-"))
    try:
        for stem, want_stats in CASES_STATS:
            src = CASES / f"{stem}.v"
            expected = (CASES / f"{stem}.out").read_text(encoding="utf-8")
            c_file = tmp / f"{stem}.c"
            exe = tmp / f"{stem}.exe"

            gen = run([sys.executable, str(VTCC), str(src), "-o", str(c_file), "--stats"])
            if gen.returncode != 0:
                print(f"FAIL(generate) {stem}: {gen.stderr.strip()}")
                failed += 1
                continue
            stats_line = gen.stderr.strip()
            marker = "vtcc: ir "
            got_stats = stats_line[len(marker):] if stats_line.startswith(marker) else stats_line
            if got_stats != want_stats:
                print(f"FAIL(stats) {stem}: want {want_stats}; got {got_stats}")
                failed += 1
                continue

            try:
                out = compile_and_run(cc, c_file, exe)
            except subprocess.TimeoutExpired:
                print(f"FAIL(timeout) {stem}: optimized binary did not terminate")
                failed += 1
                continue
            except RuntimeError as exc:
                print(f"FAIL(build/run) {stem}: {exc}")
                failed += 1
                continue

            if out != expected:
                print(f"FAIL(output) {stem}: want {expected!r}; got {out!r}")
                failed += 1
                continue
            passed += 1

        # Disabling the optimizer must not change observable output.
        c_file = tmp / "propagate-noopt.c"
        exe = tmp / "propagate-noopt.exe"
        gen = run([sys.executable, str(VTCC), str(CASES / "propagate.v"), "-o", str(c_file), "--no-opt"])
        if gen.returncode != 0:
            print(f"FAIL(no-opt generate): {gen.stderr.strip()}")
            failed += 1
        else:
            try:
                out = compile_and_run(cc, c_file, exe)
            except (RuntimeError, subprocess.TimeoutExpired) as exc:
                print(f"FAIL(no-opt build/run): {exc}")
                failed += 1
            else:
                expected = (CASES / "propagate.out").read_text(encoding="utf-8")
                if out == expected:
                    passed += 1
                else:
                    print(f"FAIL(no-opt output): want {expected!r}; got {out!r}")
                    failed += 1
    finally:
        for path in sorted(tmp.glob("*")):
            path.unlink(missing_ok=True)
        tmp.rmdir()

    print(f"{passed} passed, {failed} failed (IR optimizer, compiler: {cc})")
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
