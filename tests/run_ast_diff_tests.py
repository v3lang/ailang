#!/usr/bin/env python3
"""Batch F2: diff the V parser (selfhost/parse.v) against the Python parser.

Both sides print the canonical AST dump described in tests/dump_ast.py, so a
match means the two parsers agree on the whole node tree (tags, inline text and
children) of every `.v` file under examples/, tests/, vlib/ and selfhost/.

    python3 tests/run_ast_diff_tests.py [--cc tcc|gcc] [--filter SUBSTR]

Files the Python parser rejects (deliberate diagnostics) are skipped: they are
not valid input for an AST diff. Position information is intentionally not
dumped - the Python side keys spans by `id(node)`, which the V side cannot
reproduce; batch F3 deals with code generation instead.
"""
import argparse
import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
IS_WINDOWS = os.name == "nt"
CORPUS_DIRS = ("examples", "tests", "vlib", "selfhost")
MAX_BYTES = 256 * 1024


def run(cmd, **kwargs):
    return subprocess.run(cmd, cwd=str(ROOT), capture_output=True, **kwargs)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--cc", choices=("tcc", "gcc"), default="tcc")
    ap.add_argument("--filter", default="", help="only paths containing this text")
    args = ap.parse_args()

    sys.path.insert(0, str(ROOT / "tests"))
    if args.cc == "gcc":
        from run_c_only_tests import find_gcc as find_cc  # noqa: E402
    else:
        from run_c_only_tests import find_tcc as find_cc  # noqa: E402
    cc = find_cc()
    if not cc:
        print(f"run_ast_diff_tests: {args.cc} not found", file=sys.stderr)
        return 2
    env = os.environ.copy()
    env["PATH"] = str(Path(cc).resolve().parent) + os.pathsep + env.get("PATH", "")

    cases = []
    for name in CORPUS_DIRS:
        base = ROOT / name
        if base.is_dir():
            cases.extend(sorted(base.rglob("*.v")))
    cases = [c for c in cases if c.stat().st_size <= MAX_BYTES]
    if args.filter:
        cases = [c for c in cases if args.filter in str(c).replace("\\", "/")]
    if not cases:
        print("run_ast_diff_tests: no cases found", file=sys.stderr)
        return 2

    failures = 0
    with tempfile.TemporaryDirectory(prefix="vlang-astdiff-") as td:
        tmp = Path(td)
        exe = tmp / ("parse.exe" if IS_WINDOWS else "parse")
        build = run([sys.executable, "vlang.py", "selfhost/parse.v", "-o", str(exe)],
                    env=env)
        if build.returncode != 0:
            print("FAIL(build) selfhost/parse.v")
            print((build.stderr or build.stdout).strip())
            return 1

        skipped = 0
        checks = 0
        for src in cases:
            rel = src.relative_to(ROOT).as_posix()
            want = run([sys.executable, "tests/dump_ast.py", str(src)])
            if want.returncode != 0:
                # A dialect file the Python parser rejects: the V parser has to
                # reject it too, otherwise the two sides disagree on validity.
                got = run([str(exe), str(src)])
                if got.returncode == 0:
                    failures += 1
                    print(f"FAIL  ast {rel} (V parser accepts, Python rejects)")
                else:
                    skipped += 1
                continue
            checks += 1
            got = run([str(exe), str(src)])
            wlines = want.stdout.decode("utf-8", "replace").splitlines()
            glines = got.stdout.decode("utf-8", "replace").splitlines()
            if got.returncode != 0 or wlines != glines:
                failures += 1
                print(f"FAIL  ast {rel}")
                shown = 0
                for idx in range(max(len(wlines), len(glines))):
                    w = wlines[idx] if idx < len(wlines) else "<missing>"
                    g = glines[idx] if idx < len(glines) else "<missing>"
                    if w != g:
                        print(f"      line {idx + 1}")
                        print(f"      py: {w}")
                        print(f"      v : {g}")
                        shown += 1
                        if shown == 3:
                            break
                if got.returncode != 0:
                    print(f"      v exit {got.returncode}: "
                          f"{got.stderr.decode('utf-8', 'replace').strip()[:200]}")

    total = f"{checks} passed, {failures} failed (V parser == Python parser)"
    if skipped:
        total += f", {skipped} rejected by both (invalid input for a diff)"
    print(total)
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())