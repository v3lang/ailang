#!/usr/bin/env python3
"""Batch F1: diff the V lexer (selfhost/lex.v) against the Python lexer.

Both sides print the canonical dump described in tests/dump_tokens.py, so a
match means the two lexers agree on kind, line, byte offset, digits and value
for every token of every `.v` file under examples/, tests/, vlib/ and
selfhost/.

    python3 tests/run_lexer_diff_tests.py [--cc tcc|gcc] [--filter SUBSTR]

Files the Python lexer rejects (deliberate diagnostics) are skipped: they are
not valid input for a token diff.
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

    if args.cc == "gcc":
        sys.path.insert(0, str(ROOT / "tests"))
        from run_c_only_tests import find_gcc  # noqa: E402
        cc = find_gcc()
    else:
        sys.path.insert(0, str(ROOT / "tests"))
        from run_c_only_tests import find_tcc  # noqa: E402
        cc = find_tcc()
    if not cc:
        print(f"run_lexer_diff_tests: {args.cc} not found", file=sys.stderr)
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
        print("run_lexer_diff_tests: no cases found", file=sys.stderr)
        return 2

    with tempfile.TemporaryDirectory(prefix="vlang-lexdiff-") as td:
        tmp = Path(td)
        exe = tmp / ("lex.exe" if IS_WINDOWS else "lex")
        build = run([sys.executable, "vlang.py", "selfhost/lex.v", "-o", str(exe)],
                    env=env)
        if build.returncode != 0:
            print("FAIL(build) selfhost/lex.v")
            print((build.stderr or build.stdout).strip())
            return 1

        failures = 0
        skipped = 0
        checks = 0
        for src in cases:
            rel = src.relative_to(ROOT).as_posix()
            want = run([sys.executable, "tests/dump_tokens.py", str(src)])
            if want.returncode != 0:
                skipped += 1
                continue
            checks += 1
            got = run([str(exe), str(src)])
            wlines = want.stdout.decode("utf-8", "replace").splitlines()
            glines = got.stdout.decode("utf-8", "replace").splitlines()
            if got.returncode != 0 or wlines != glines:
                failures += 1
                print(f"FAIL  tokens {rel}")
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

    total = f"{checks} passed, {failures} failed (V lexer == Python lexer)"
    if skipped:
        total += f", {skipped} skipped (Python lexer rejects them)"
    print(total)
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())