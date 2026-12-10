"""Self-hosting end-to-end gate (batches F4 + F5).

The three differential suites (``test-lexer`` / ``test-ast`` / ``test-cgen``)
compare *sources*: they build ``selfhost/codegen.v`` with the Python compiler
and then compare one output file at a time.  This runner checks the next level:
the compiler has to be able to build itself and the binary it produces has to
behave exactly like the Python reference.

Stages::

    stage1.c  = vtcc.py --no-opt selfhost/codegen.v      (bootstrap, Python)
    stage1    = cc stage1.c
    stage2.c  = stage1 selfhost/codegen.v
    stage2    = cc stage2.c                             -> bin/vlang
    stage3.c  = stage2 selfhost/codegen.v

* F5 (fixed point): ``stage1.c == stage2.c == stage3.c`` byte for byte.  Once
  two consecutive generations agree the compiler is a fixed point of itself.
* F4 (corpus): ``bin/vlang`` compiles every corpus file and the C source must
  equal what ``vtcc.py --no-opt`` emits, file by file.

Usage: python tests/run_selfhost_tests.py [--cc tcc|gcc] [--filter SUBSTR]
                                          [--work DIR] [--skip-corpus]
"""
from __future__ import annotations

import argparse
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
VTCC = ROOT / "vlib" / "compiler" / "vtcc.py"
SELFHOST_SRC = ROOT / "selfhost" / "codegen.v"
BIN_DIR = ROOT / "bin"
CORPUS_DIRS = ("examples", "tests", "selfhost")
MAX_BYTES = 256 * 1024
UNSUPPORTED = 4
IS_WINDOWS = sys.platform == "win32"
# Compiled and executed with both generators, comparing stdout and exit code.
SMOKE = ("examples/basics/hello.v", "examples/basics/fib.v")


def find_cc(name: str) -> str:
    """Resolve the C compiler the same way the other runners do."""
    env = os.environ.get(name.upper())
    if env and Path(env).is_file():
        return env
    if name == "tcc":
        local = ROOT / "third" / "tcc" / ("tcc.exe" if IS_WINDOWS else "tcc")
    else:
        local = (ROOT / "third" / "pygcc" / "py_win_x86_64_gcc" / "data_pack"
                 / "w64devkit" / "bin" / ("gcc.exe" if IS_WINDOWS else "gcc"))
    if local.is_file():
        return str(local)
    found = shutil.which(name)
    if found:
        return found
    raise SystemExit(f"error: C compiler {name!r} not found; set "
                     f"{name.upper()} or install it")


def rexe(name: str) -> str:
    return name + (".exe" if IS_WINDOWS else "")


def call(cmd: list[str], **kw) -> subprocess.CompletedProcess:
    return subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True, **kw)


def gen_with_python(rel: str, out_c: Path) -> subprocess.CompletedProcess:
    return call([sys.executable, str(VTCC), rel, "--no-opt", "-o", str(out_c)])


def gen_with_binary(exe: Path, rel: str, out_c: Path) -> subprocess.CompletedProcess:
    return call([str(exe), rel, "-c", "-o", str(out_c)])


def compile_c(cc: str, src_c: Path, out_exe: Path) -> None:
    subprocess.run([find_cc(cc), str(src_c), "-o", str(out_exe)], cwd=ROOT,
                   check=True, capture_output=True)


def describe_diff(want: bytes, have: bytes) -> str:
    if not want or not have:
        return f"\n    size {len(want)} vs {len(have)} bytes (one side empty)"
    a = want.decode("utf-8", "replace").split("\n")
    b = have.decode("utf-8", "replace").split("\n")
    for lineno, (x, y) in enumerate(zip(a, b), 1):
        if x != y:
            return f"\n    line {lineno}:\n    - {x}\n    + {y}"
    return f"\n    line count {len(a)} vs {len(b)}"


def corpus(flt: str) -> list[Path]:
    files: list[Path] = []
    for name in CORPUS_DIRS:
        base = ROOT / name
        if not base.is_dir():
            continue
        for path in sorted(base.rglob("*.v")):
            if path.stat().st_size > MAX_BYTES:
                continue
            rel = path.relative_to(ROOT).as_posix()
            if flt and flt not in rel:
                continue
            files.append(path)
    return files


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--cc", default="tcc", choices=("tcc", "gcc"))
    ap.add_argument("--filter", default="")
    ap.add_argument("--work", default="", help="keep artifacts in this directory")
    ap.add_argument("--skip-corpus", action="store_true")
    args = ap.parse_args()

    tmp = None
    if args.work:
        work = Path(args.work).resolve()
        work.mkdir(parents=True, exist_ok=True)
    else:
        tmp = tempfile.TemporaryDirectory()
        work = Path(tmp.name)

    failures: list[str] = []
    try:
        print(f"[1/5] bootstrap: python vtcc.py selfhost/codegen.v --no-opt")
        stage1_c = work / "stage1.c"
        r = gen_with_python("selfhost/codegen.v", stage1_c)
        if r.returncode != 0:
            print(r.stdout + r.stderr)
            print("FAIL bootstrap: Python compiler rejected selfhost/codegen.v")
            return 1

        print("[2/5] build stage1 (bootstrap binary)")
        stage1 = work / rexe("vlang-stage1")
        compile_c(args.cc, stage1_c, stage1)

        print("[3/5] stage1 compiles itself -> stage2.c")
        stage2_c = work / "stage2.c"
        r = gen_with_binary(stage1, "selfhost/codegen.v", stage2_c)
        if r.returncode != 0:
            print(r.stdout + r.stderr)
            print(f"FAIL stage1 self-compile: exit {r.returncode}")
            return 1
        fixed1 = stage1_c.read_bytes() == stage2_c.read_bytes()

        print("[4/5] build stage2 (self-hosted binary -> bin/vlang)")
        stage2 = work / rexe("vlang")
        compile_c(args.cc, stage2_c, stage2)

        print("[5/5] stage2 compiles itself -> stage3.c  (fixed point)")
        stage3_c = work / "stage3.c"
        r = gen_with_binary(stage2, "selfhost/codegen.v", stage3_c)
        if r.returncode != 0:
            print(r.stdout + r.stderr)
            print(f"FAIL stage2 self-compile: exit {r.returncode}")
            return 1
        fixed2 = stage2_c.read_bytes() == stage3_c.read_bytes()

        print()
        if fixed1:
            print("F5 bootstrap fixed point: stage1.c == stage2.c")
        else:
            failures.append("stage1.c != stage2.c" +
                            describe_diff(stage1_c.read_bytes(), stage2_c.read_bytes()))
        if fixed2:
            print("F5 self-host fixed point: stage2.c == stage3.c")
        else:
            failures.append("stage2.c != stage3.c" +
                            describe_diff(stage2_c.read_bytes(), stage3_c.read_bytes()))

        if not args.work:
            BIN_DIR.mkdir(exist_ok=True)
            final = BIN_DIR / rexe("vlang")
            shutil.copy2(stage2, final)
            print(f"binary: {final.relative_to(ROOT).as_posix()} "
                  f"({final.stat().st_size} bytes, cc={args.cc})")

        if args.skip_corpus:
            for item in failures:
                print(f"FAIL {item}")
            return 0 if not failures else 1

        passed = failed = unsupported = skipped = 0
        for index, path in enumerate(corpus(args.filter)):
            rel = path.relative_to(ROOT).as_posix()
            ref = work / f"py_{index}.c"
            got = work / f"v_{index}.c"
            r = gen_with_python(rel, ref)
            if r.returncode != 0:
                skipped += 1
                continue
            r = gen_with_binary(stage2, rel, got)
            if r.returncode == UNSUPPORTED:
                unsupported += 1
                print(f"unsupported {rel}: {r.stderr.strip()}")
                continue
            if r.returncode != 0:
                failed += 1
                failures.append(f"{rel}: exit {r.returncode} {r.stderr.strip()}")
                continue
            want = ref.read_bytes()
            have = got.read_bytes() if got.exists() else b""
            if want == have:
                passed += 1
                continue
            failed += 1
            failures.append(f"{rel}: C output differs{describe_diff(want, have)}")

        print()
        print(f"F4 corpus (self-hosted binary): {passed} passed, {failed} failed, "
              f"{unsupported} unsupported, {skipped} skipped (Python rejected)")

        smoke_ok = 0
        for index, rel in enumerate(SMOKE):
            py_c = work / f"smoke_py_{index}.c"
            vh_c = work / f"smoke_vh_{index}.c"
            py_exe = work / rexe(f"smoke_py_{index}")
            vh_exe = work / rexe(f"smoke_vh_{index}")
            gen_with_python(rel, py_c)
            gen_with_binary(stage2, rel, vh_c)
            compile_c(args.cc, py_c, py_exe)
            compile_c(args.cc, vh_c, vh_exe)
            a = subprocess.run([str(py_exe)], capture_output=True, text=True)
            b = subprocess.run([str(vh_exe)], capture_output=True, text=True)
            if a.stdout == b.stdout and a.returncode == b.returncode:
                smoke_ok += 1
                continue
            failed += 1
            failures.append(f"{rel}: runtime output differs "
                            f"(exit {a.returncode} vs {b.returncode})")
        print(f"F4 smoke (run both binaries): {smoke_ok}/{len(SMOKE)} identical")
        for item in failures[:10]:
            print(f"FAIL {item}")
        stage_ok = fixed1 and fixed2
        return 0 if failed == 0 and stage_ok else 1
    finally:
        if tmp is not None:
            tmp.cleanup()


if __name__ == "__main__":
    sys.exit(main())