#!/usr/bin/env python3
"""Regression tests for the C-only module system.

Cases live in tests/modules/<case>/ with a `main.v`.  A case either has
`expect.out` (compiled and executed with TCC/GCC, optimized and unoptimized)
or `expect.err` (only checked for a compiler diagnostic).  Module sources may
live in nested `modules/` directories, matching the runtime search roots.

Usage:
    python tests/run_module_tests.py
    python tests/run_module_tests.py --cc gcc
    TCC=/path/to/tcc python tests/run_module_tests.py
"""

from __future__ import annotations

import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
VTCC = ROOT / "vlib" / "compiler" / "vtcc.py"
IS_WINDOWS = os.name == "nt"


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


def run(cmd: list[str], cwd: Path | None = None,
        env: dict[str, str] | None = None) -> subprocess.CompletedProcess:
    return subprocess.run(
        cmd, cwd=cwd, text=True, stdout=subprocess.PIPE,
        stderr=subprocess.PIPE, env=env,
    )


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--cc", choices=("tcc", "gcc"), default="tcc")
    args = ap.parse_args()

    cc = find_tcc() if args.cc == "tcc" else find_gcc()
    if not cc:
        print(f"run_module_tests: {args.cc} not found", file=sys.stderr)
        return 2
    cc_env = os.environ.copy()
    cc_env["PATH"] = str(Path(cc).resolve().parent) + os.pathsep + cc_env.get("PATH", "")

    cases = sorted(p.parent for p in (ROOT / "tests" / "modules").glob("*/main.v"))
    if not cases:
        print("run_module_tests: no cases found", file=sys.stderr)
        return 2

    failures = 0
    checks = 0
    with tempfile.TemporaryDirectory(prefix="vlang-modules-") as td:
        tmp = Path(td)
        for case in cases:
            src = case / "main.v"
            err_path = case / "expect.err"
            if err_path.is_file():
                checks += 1
                want = err_path.read_text(encoding="utf-8").strip()
                p = run([sys.executable, str(VTCC), str(src), "--check"])
                if p.returncode == 0:
                    print(f"FAIL(expected error) {case.name}: no diagnostic")
                    failures += 1
                elif want not in (p.stderr + p.stdout):
                    print(f"FAIL(error message) {case.name}: want {want!r}")
                    print(f"      got: {(p.stderr + p.stdout).strip()!r}")
                    failures += 1
                elif not re.search(r":\d+:\d+:", p.stderr + p.stdout):
                    print(f"FAIL(error location) {case.name}: missing file:line:col")
                    print(f"      got: {(p.stderr + p.stdout).strip()!r}")
                    failures += 1
                continue
            want_path = case / "expect.out"
            if not want_path.is_file():
                print(f"FAIL(missing expected) {case.name}")
                failures += 1
                continue
            want = want_path.read_text(encoding="utf-8").replace("\r\n", "\n").rstrip("\n")
            warn_path = case / "expect.warn"
            warnings = ([line for line in warn_path.read_text(encoding="utf-8").splitlines()
                         if line.strip()] if warn_path.is_file() else [])
            for optimize in (True, False):
                checks += 1
                tag = "opt" if optimize else "nopt"
                c_file = tmp / f"{case.name}-{tag}.c"
                exe = tmp / f"{case.name}-{tag}{'.exe' if IS_WINDOWS else ''}"
                gen = [sys.executable, str(VTCC), str(src), "-o", str(c_file)]
                if not optimize:
                    gen.append("--no-opt")
                p = run(gen)
                if p.returncode != 0:
                    print(f"FAIL(generate, {tag}) {case.name}: {p.stderr.strip() or p.stdout.strip()}")
                    failures += 1
                    continue
                gen_err = p.stderr
                if warnings:
                    missing = [line for line in warnings if line not in gen_err]
                    if missing:
                        print(f"FAIL(warning, {tag}) {case.name}: missing {missing!r}")
                        print(f"      got: {gen_err.strip()!r}")
                        failures += 1
                        continue
                cmd = [cc, "-std=c99", "-w", "-O0", "-o", str(exe), str(c_file)]
                if not IS_WINDOWS:
                    cmd.append("-lm")
                    cmd.append("-lpthread")
                p = run(cmd, env=cc_env)
                if p.returncode != 0:
                    print(f"FAIL(compile, {tag}) {case.name}: {p.stderr.strip()}")
                    failures += 1
                    continue
                p = run([str(exe)], cwd=tmp)
                got = p.stdout.replace("\r\n", "\n").rstrip("\n")
                if got != want or p.returncode != 0:
                    print(f"FAIL(run, {tag}) {case.name} rc={p.returncode}")
                    print(f"      want: {want!r}")
                    print(f"      got:  {got!r}")
                    if p.stderr:
                        print(f"      err:  {p.stderr.strip()}")
                    failures += 1
    print(f"{checks - failures} passed, {failures} failed (compiler: {cc})")
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
