#!/usr/bin/env python3
"""Regression tests for C-only language features.

Cases live under tests/c_only/<group>/<name>.v with a matching <name>.out.  They
are compiled through vtcc.py, then through TCC/GCC, and run.  They are not
compared with the interpreter because the features are intentionally
C-backend-first; `tests/run_tcc_tests.ps1` keeps the shared subset honest.

Usage:
    python tests/run_c_only_tests.py
    python tests/run_c_only_tests.py --cc gcc
    TCC=/path/to/tcc python tests/run_c_only_tests.py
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
SEM = ROOT / "vlib" / "compiler" / "sem.py"
MODULES = ROOT / "vlib" / "compiler" / "modules.py"
FUNCS_C = ROOT / "vlib" / "compiler" / "crt" / "funcs.c"
MESSAGES_H = ROOT / "vlib" / "compiler" / "crt" / "messages.h"
MESSAGES_INC = ROOT / "vlib" / "compiler" / "messages.inc"
IS_WINDOWS = os.name == "nt"

# Per-case wall clock bound. Concurrency cases spin up threads and can deadlock
# under a 32-bit TCC build; a bound turns that into a reported failure instead of
# a suite that never finishes.
CASE_TIMEOUT = float(os.environ.get("VLANG_CASE_TIMEOUT", "120"))


def check_diagnostics() -> list[str]:
    """C-only diagnostics must come from catalogs, never inline literals."""
    errors: list[str] = []
    catalog = set(re.findall(
        r'^\s*([A-Za-z_][A-Za-z0-9_]*):\s*\.asciz',
        MESSAGES_INC.read_text(encoding="utf-8"), re.MULTILINE))
    globls = re.findall(r'^\.globl\s+([A-Za-z_][A-Za-z0-9_]*)',
                        MESSAGES_INC.read_text(encoding="utf-8"), re.MULTILINE)
    seen: set[str] = set()
    for name in globls:
        if name in seen:
            errors.append(f"messages.inc: duplicate key {name}")
        seen.add(name)
    sem_text = SEM.read_text(encoding="utf-8")
    vtcc_text = VTCC.read_text(encoding="utf-8")
    modules_text = MODULES.read_text(encoding="utf-8")
    for path, text in ((SEM, sem_text), (VTCC, vtcc_text),
                       (MODULES, modules_text)):
        for key in re.findall(r'\b_?msg\("([A-Za-z_][A-Za-z0-9_]*)"', text):
            if key not in catalog:
                errors.append(f"{path.name}: missing catalog key {key}")
    if re.search(r'raise ValueError\(f?["\']', sem_text):
        errors.append("sem.py: inline ValueError text")
    if re.search(r'raise ValueError\(f?["\']', modules_text):
        errors.append("modules.py: inline ValueError text")
    if re.search(r'self\.err\(f?["\']', vtcc_text):
        errors.append("vtcc.py: inline self.err text")
    funcs_text = FUNCS_C.read_text(encoding="utf-8")
    if re.search(r'v_die\(["\']', funcs_text):
        errors.append("funcs.c: inline v_die text")
    if not MESSAGES_H.is_file():
        errors.append("crt/messages.h: missing runtime catalog")
        return errors
    defined = set(re.findall(r'#define\s+(VMSG_[A-Z0-9_]+)',
                             MESSAGES_H.read_text(encoding="utf-8")))
    used = set(re.findall(r'\bVMSG_[A-Z0-9_]+\b', funcs_text + vtcc_text))
    for macro in sorted(used - defined):
        errors.append(f"runtime message macro not defined: {macro}")
    return errors


def check_runtime_trim() -> list[str]:
    """The emitter must drop runtime helpers a program cannot reach."""
    sys.path.insert(0, str(VTCC.parent))
    try:
        import rt_trim
    finally:
        sys.path.pop(0)
    source = FUNCS_C.read_text(encoding="utf-8")
    program = ('#include "funcs.c"\n'
               'Value fn_main(void) { return v_println_n(v_arr_new()); }\n')
    text, stats = rt_trim.trim_runtime(source, program)
    kept = {name for name, _ in rt_trim.split_definitions(text) if name}
    errors: list[str] = []
    if stats["defined"] != len(kept) + stats["dropped"]:
        errors.append("rt_trim: inconsistent helper counts")
    if stats["dropped"] * 2 < stats["defined"]:
        errors.append(
            f"rt_trim: dropped only {stats['dropped']}/{stats['defined']}")
    for name in ("v_println_n", "v_arr_new"):
        if name not in kept:
            errors.append(f"rt_trim: dropped reachable {name}")
    if "v_map_get" in kept:
        errors.append("rt_trim: kept unreachable v_map_get")
    return errors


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
        env: dict[str, str] | None = None,
        timeout: float | None = None) -> subprocess.CompletedProcess:
    # A hung case used to stall the whole suite: the channel ring case deadlocked
    # once under TCC and the runner waited forever. Every run is bounded now.
    return subprocess.run(
        cmd, cwd=cwd, text=True, stdout=subprocess.PIPE,
        stderr=subprocess.PIPE, env=env, timeout=timeout,
    )


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--cc", choices=("tcc", "gcc"), default="tcc")
    args = ap.parse_args()

    diag_errors = check_diagnostics() + check_runtime_trim()
    if diag_errors:
        for error in diag_errors:
            print(f"FAIL(diagnostic catalog) {error}")
        return 1

    cc = find_tcc() if args.cc == "tcc" else find_gcc()
    if not cc:
        print(f"run_c_only_tests: {args.cc} not found", file=sys.stderr)
        return 2
    cc_env = os.environ.copy()
    cc_env["PATH"] = str(Path(cc).resolve().parent) + os.pathsep + cc_env.get("PATH", "")

    cases = sorted((ROOT / "tests" / "c_only").rglob("*.v"))
    if not cases:
        print("run_c_only_tests: no cases found", file=sys.stderr)
        return 2

    failures = 0
    checks = 0
    skips = 0
    with tempfile.TemporaryDirectory(prefix="vlang-c-only-") as td:
        tmp = Path(td)
        for src in cases:
            err_path = src.with_suffix(".err")
            if err_path.is_file():
                checks += 1
                want = err_path.read_text(encoding="utf-8").strip()
                p = run([sys.executable, str(VTCC), str(src), "--check"])
                if p.returncode == 0:
                    print(f"FAIL(expected error) {src.name}: no diagnostic")
                    failures += 1
                elif want not in (p.stderr + p.stdout):
                    print(f"FAIL(error message) {src.name}: want {want!r}")
                    print(f"      got: {(p.stderr + p.stdout).strip()!r}")
                    failures += 1
                elif not re.search(r":\d+:\d+:", p.stderr + p.stdout):
                    print(f"FAIL(error location) {src.name}: missing file:line:col")
                    print(f"      got: {(p.stderr + p.stdout).strip()!r}")
                    failures += 1
                continue
            want_path = src.with_suffix(".out")
            if not want_path.is_file():
                print(f"FAIL(missing expected) {src.name}")
                failures += 1
                continue
            want = want_path.read_text(encoding="utf-8").replace("\r\n", "\n").rstrip("\n")
            warn_path = src.with_suffix(".warn")
            warnings = ([line for line in warn_path.read_text(encoding="utf-8").splitlines()
                         if line.strip()] if warn_path.is_file() else [])
            for optimize in (True, False):
                checks += 1
                c_file = tmp / f"{src.stem}-{'opt' if optimize else 'nopt'}.c"
                exe = tmp / f"{src.stem}-{'opt' if optimize else 'nopt'}{'.exe' if IS_WINDOWS else ''}"
                gen = [sys.executable, str(VTCC), str(src), "-o", str(c_file)]
                if not optimize:
                    gen.append("--no-opt")
                p = run(gen)
                if p.returncode != 0:
                    print(f"FAIL(generate, opt={optimize}) {src.name}: {p.stderr.strip() or p.stdout.strip()}")
                    failures += 1
                    continue
                gen_err = p.stderr
                if warnings:
                    missing = [line for line in warnings if line not in gen_err]
                    if missing:
                        print(f"FAIL(warning, opt={optimize}) {src.name}: missing {missing!r}")
                        print(f"      got: {gen_err.strip()!r}")
                        failures += 1
                        continue
                # Cases that touch sockets need the platform import library or
                # the socket symbols stay undefined (vcc.py adds the same flags).
                libs = ["-lws2_32"] if IS_WINDOWS else ["-lm", "-lpthread"]
                p = run([cc, "-std=c99", "-w", "-O0", "-o", str(exe), str(c_file)]
                        + libs, env=cc_env)
                if p.returncode != 0:
                    print(f"FAIL(compile, opt={optimize}) {src.name}: {p.stderr.strip()}")
                    failures += 1
                    continue
                # Run inside the temp directory so cases that exercise the
                # file builtins do not leave artifacts in the repository.
                try:
                    p = run([str(exe)], cwd=tmp, timeout=CASE_TIMEOUT)
                except subprocess.TimeoutExpired:
                    print(f"FAIL(timeout, opt={optimize}) {src.name}: "
                          f"no exit within {CASE_TIMEOUT:g}s")
                    failures += 1
                    continue
                got = p.stdout.replace("\r\n", "\n").rstrip("\n")
                # A case may declare itself out of scope for this machine by
                # printing a "SKIP: <reason>" line. Used by tests whose
                # dependency is loaded at run time (e.g. sqlite3).
                if p.returncode == 0 and any(
                        line.startswith("SKIP:") for line in got.splitlines()):
                    skips += 1
                    if optimize:
                        reason = next(line for line in got.splitlines()
                                      if line.startswith("SKIP:"))
                        print(f"skip {src.name}: {reason}")
                    continue
                if got != want or p.returncode != 0:
                    print(f"FAIL(run, opt={optimize}) {src.name} rc={p.returncode}")
                    print(f"      want: {want!r}")
                    print(f"      got:  {got!r}")
                    if p.stderr:
                        print(f"      err:  {p.stderr.strip()}")
                    failures += 1
    print(f"{checks - failures - skips} passed, {skips} skipped, {failures} failed (compiler: {cc})")
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
