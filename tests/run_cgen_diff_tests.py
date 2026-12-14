"""Differential test for the C generator (batch F3).

For every corpus file this runs

* ``vlib/compiler/vtcc.py --no-opt`` (the reference implementation) and
* ``selfhost/codegen.v`` (the V rewrite)

and compares the two C sources byte for byte.  Files the Python compiler
rejects are skipped: they exercise diagnostics, not code generation.  Files the
V generator cannot handle yet exit with status 4 and are counted as
``unsupported`` so coverage stays visible instead of silently passing.

Usage: python tests/run_cgen_diff_tests.py [--filter SUBSTR] [--cc tcc|gcc]
"""
from __future__ import annotations

import argparse
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
VTCC = ROOT / "vlib" / "compiler" / "vtcc.py"
SELFHOST = ROOT / "selfhost"
CORPUS_DIRS = ("examples", "tests", "selfhost")
MAX_BYTES = 256 * 1024
UNSUPPORTED = 4


def build(cc: str, work: Path) -> Path:
    """Compile selfhost/codegen.v into a native binary."""
    c_path = work / "codegen.c"
    exe = work / ("codegen.exe" if sys.platform == "win32" else "codegen")
    subprocess.run([sys.executable, str(VTCC), str(SELFHOST / "codegen.v"),
                    "-o", str(c_path)], check=True, cwd=ROOT,
                   capture_output=True)
    tcc_name = "tcc.exe" if sys.platform == "win32" else "tcc"
    cc_exe = str(ROOT / "third" / "tcc" / tcc_name) if cc == "tcc" else "gcc"
    subprocess.run([cc_exe, str(c_path), "-o", str(exe)], check=True,
                   cwd=ROOT, capture_output=True)
    return exe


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
    args = ap.parse_args()

    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        exe = build(args.cc, work)
        passed = failed = unsupported = skipped = 0
        failures: list[str] = []
        for index, path in enumerate(corpus(args.filter)):
            rel = path.relative_to(ROOT).as_posix()
            ref = work / f"py_{index}.c"
            got = work / f"v_{index}.c"
            ref_run = subprocess.run(
                [sys.executable, str(VTCC), rel, "-o", str(ref), "--no-opt"],
                cwd=ROOT, capture_output=True, text=True)
            if ref_run.returncode != 0:
                skipped += 1
                continue
            v_run = subprocess.run([str(exe), rel, "-c", "-o", str(got)],
                                   cwd=ROOT, capture_output=True, text=True)
            if v_run.returncode == UNSUPPORTED:
                unsupported += 1
                print(f"unsupported {rel}: {v_run.stderr.strip()}")
                continue
            if v_run.returncode != 0:
                failed += 1
                failures.append(f"{rel}: exit {v_run.returncode} "
                                f"{v_run.stderr.strip()}")
                continue
            want = ref.read_bytes()
            have = got.read_bytes() if got.exists() else b""
            if want == have:
                passed += 1
                continue
            failed += 1
            want_lines = want.decode("utf-8", "replace").split("\n")
            have_lines = have.decode("utf-8", "replace").split("\n")
            diff = ""
            for lineno, (a, b) in enumerate(zip(want_lines, have_lines), 1):
                if a != b:
                    diff = f"\n    line {lineno}:\n    - {a}\n    + {b}"
                    break
            if not diff and len(want_lines) != len(have_lines):
                diff = (f"\n    line count {len(want_lines)} vs "
                        f"{len(have_lines)}")
            failures.append(f"{rel}: C output differs{diff}")

        print()
        print(f"{passed} passed, {failed} failed, {unsupported} unsupported, "
              f"{skipped} skipped (Python rejected)")
        for item in failures[:10]:
            print(f"FAIL {item}")
        return 0 if failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main())