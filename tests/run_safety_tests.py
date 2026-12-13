#!/usr/bin/env python3
"""Safety baseline: what the runtime refuses to do, and what it silently allows.

Every case under tests/safety is a `<name>.v` plus a `<name>.expect` file:

    rc=2
    stderr: array index out of bounds

    rc=0
    stdout
    <exact expected stdout, one line per line>

The first form is for aborts: the process must exit with that code and print a
catalog message on stderr. The second form is for documented behaviour, such as
a missing map key reading as zero. Bounds checks live in the generated code and
in the runtime; keeping them covered here means a codegen change cannot quietly
drop them.

Usage:
    python tests/run_safety_tests.py
    python tests/run_safety_tests.py --cc gcc
"""

from __future__ import annotations

import argparse
import os
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from run_c_only_tests import find_gcc, find_tcc, run  # noqa: E402

ROOT = Path(__file__).resolve().parents[1]
VTCC = ROOT / "vlib" / "compiler" / "vtcc.py"
CASES = ROOT / "tests" / "safety"
IS_WINDOWS = os.name == "nt"


def parse_expect(path: Path) -> tuple[int, str, str]:
    lines = path.read_text(encoding="utf-8").replace("\r\n", "\n").split("\n")
    rc = int(lines[0].split("=", 1)[1].strip())
    head = lines[1].strip() if len(lines) > 1 else ""
    body = "\n".join(lines[2:]).strip("\n")
    if head.startswith("stderr:"):
        return rc, "stderr", (head[len("stderr:"):].strip() + "\n" + body).strip()
    return rc, "stdout", body


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--cc", choices=("tcc", "gcc"), default="tcc")
    args = ap.parse_args()

    cc = find_tcc() if args.cc == "tcc" else find_gcc()
    if not cc:
        print(f"run_safety_tests: {args.cc} not found", file=sys.stderr)
        return 2
    cc_env = os.environ.copy()
    cc_env["PATH"] = str(Path(cc).resolve().parent) + os.pathsep + cc_env.get("PATH", "")

    cases = sorted(CASES.glob("*.v"))
    if not cases:
        print("run_safety_tests: no cases found", file=sys.stderr)
        return 2

    failures = 0
    with tempfile.TemporaryDirectory(prefix="vlang-safety-") as td:
        tmp = Path(td)
        for src in cases:
            expect_path = src.with_suffix(".expect")
            if not expect_path.is_file():
                print(f"FAIL(missing expect) {src.name}")
                failures += 1
                continue
            want_rc, channel, want = parse_expect(expect_path)
            c_file = tmp / (src.stem + ".c")
            exe = tmp / (src.stem + (".exe" if IS_WINDOWS else ""))
            p = run([sys.executable, str(VTCC), str(src), "-o", str(c_file)])
            if p.returncode != 0:
                print(f"FAIL(generate) {src.name}: {p.stderr.strip()}")
                failures += 1
                continue
            p = run([cc, "-std=c99", "-w", "-O0", "-o", str(exe), str(c_file)], env=cc_env)
            if p.returncode != 0:
                print(f"FAIL(compile) {src.name}: {p.stderr.strip()}")
                failures += 1
                continue
            p = run([str(exe)], cwd=tmp)
            got_out = p.stdout.replace("\r\n", "\n").rstrip("\n")
            got_err = (p.stderr + p.stdout).replace("\r\n", "\n")
            if p.returncode != want_rc:
                print(f"FAIL(rc) {src.name}: want {want_rc}, got {p.returncode}")
                failures += 1
                continue
            if channel == "stderr":
                if want not in got_err:
                    print(f"FAIL(message) {src.name}: want {want!r}, got {got_err.strip()!r}")
                    failures += 1
                continue
            if got_out != want:
                print(f"FAIL(stdout) {src.name}: want {want!r}, got {got_out!r}")
                failures += 1
    print(f"{len(cases) - failures} passed, {failures} failed (compiler: {cc})")
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
