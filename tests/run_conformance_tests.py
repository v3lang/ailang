#!/usr/bin/env python3
"""Differential conformance tests against official V 0.5.2.

Each case is a standalone `tests/conformance/cases/<name>.v` file. The official
V compiler produces the golden `<name>.out` (and optional `<name>.exit`); vlang
must match the same stdout and exit code. When official V is unavailable the
runner falls back to the committed goldens, so CI can still run.

Usage:
    python tests/run_conformance_tests.py
    python tests/run_conformance_tests.py --official-v H:\\v\\v.exe --update
    python tests/run_conformance_tests.py --case hello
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
CASES = ROOT / "tests" / "conformance" / "cases"
IS_WINDOWS = os.name == "nt"


def find_official(explicit: str | None) -> str | None:
    candidates: list[str] = []
    if explicit:
        candidates.append(explicit)
    env = os.environ.get("V_OFFICIAL")
    if env:
        candidates.append(env)
    found = shutil.which("v")
    if found:
        candidates.append(found)
    for candidate in candidates:
        path = Path(candidate)
        if path.is_file():
            return str(path)
    return None


def run(cmd: list[str], cwd: Path, timeout: int = 120) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        cmd,
        cwd=str(cwd),
        text=True,
        encoding="utf-8",
        errors="replace",
        capture_output=True,
        timeout=timeout,
    )


def normalize(text: str) -> list[str]:
    """Compare logical lines, ignoring CRLF and a trailing newline."""
    return text.replace("\r\n", "\n").replace("\r", "\n").splitlines()


def compact(text: str, limit: int = 12) -> str:
    lines = normalize(text)
    if len(lines) <= limit:
        return "\n".join(lines)
    return "\n".join(lines[:limit] + [f"... ({len(lines) - limit} more lines)"])


def compile_and_run(command: list[str], case: Path, exe: Path, work: Path) -> tuple[subprocess.CompletedProcess[str] | None, str]:
    compiled = run(command + ["-o", str(exe), str(case)], work)
    if compiled.returncode != 0:
        detail = compact(compiled.stderr or compiled.stdout)
        return None, f"compile failed (rc={compiled.returncode})\n{detail}"
    try:
        executed = run([str(exe)], work, timeout=30)
    except subprocess.TimeoutExpired:
        return None, "run timed out after 30s"
    return executed, ""


def read_golden(case: Path) -> tuple[list[str], int, str]:
    out_path = case.with_suffix(".out")
    exit_path = case.with_suffix(".exit")
    if not out_path.is_file():
        return [], 0, f"missing golden {out_path.name}; run with --update"
    expected = normalize(out_path.read_text(encoding="utf-8"))
    expected_rc = 0
    if exit_path.is_file():
        raw = exit_path.read_text(encoding="utf-8").strip()
        if raw:
            expected_rc = int(raw)
    return expected, expected_rc, ""


def write_golden(case: Path, stdout: str, exit_code: int) -> None:
    out_path = case.with_suffix(".out")
    exit_path = case.with_suffix(".exit")
    out_path.write_text("\n".join(normalize(stdout)) + "\n", encoding="utf-8", newline="\n")
    if exit_code == 0:
        if exit_path.exists():
            exit_path.unlink()
    else:
        exit_path.write_text(f"{exit_code}\n", encoding="utf-8", newline="\n")


def compare(label: str, actual: subprocess.CompletedProcess[str], expected: list[str], expected_rc: int) -> bool:
    actual_stdout = normalize(actual.stdout)
    actual_rc = actual.returncode
    if actual_stdout == expected and actual_rc == expected_rc:
        print(f"PASS {label}")
        return True
    print(f"FAIL {label} (exit {actual_rc}, expected {expected_rc})")
    if actual_stdout != expected:
        import difflib

        diff = list(
            difflib.unified_diff(
                expected,
                actual_stdout,
                fromfile="expected",
                tofile="actual",
                lineterm="",
            )
        )
        print("\n".join(diff[:24]))
    if actual.stderr.strip():
        print("stderr:")
        print(compact(actual.stderr))
    return False


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--official-v", help="path to official V executable")
    parser.add_argument("--golden-only", action="store_true", help="skip official V and compare vlang to committed goldens")
    parser.add_argument("--update", action="store_true", help="regenerate goldens from official V")
    parser.add_argument("--case", help="only run cases whose name contains this text")
    parser.add_argument("--cc", help="C compiler passed to vlang (e.g. tcc or gcc)")
    args = parser.parse_args(argv)

    if args.golden_only and args.update:
        print("conformance: --golden-only cannot be combined with --update", file=sys.stderr)
        return 2

    if not CASES.is_dir():
        print(f"conformance: cases directory not found: {CASES}", file=sys.stderr)
        return 2

    official = None if args.golden_only else find_official(args.official_v)
    if args.update and not official:
        print("conformance: --update requires official V (set V_OFFICIAL or --official-v)", file=sys.stderr)
        return 2

    cases = sorted(p for p in CASES.glob("*.v") if p.is_file())
    if args.case:
        cases = [p for p in cases if args.case in p.stem]
    if not cases:
        print("conformance: no cases matched", file=sys.stderr)
        return 2

    print(f"conformance: official V = {official or 'not found (golden-only mode)'}")
    failed = 0
    with tempfile.TemporaryDirectory(prefix="vlang-conformance-") as temporary:
        base = Path(temporary)
        for case in cases:
            work = base / case.stem
            work.mkdir(parents=True, exist_ok=True)

            if official:
                official_exe = work / ("official.exe" if IS_WINDOWS else "official")
                official_run, error = compile_and_run([official], case, official_exe, work)
                if official_run is None:
                    print(f"FAIL {case.stem} (official): {error}")
                    failed += 1
                    continue
                if args.update:
                    write_golden(case, official_run.stdout, official_run.returncode)
                    print(f"UPDATE {case.stem}")
                    continue
                expected, expected_rc, error = read_golden(case)
                if error:
                    print(f"FAIL {case.stem}: {error}")
                    failed += 1
                    continue
                if not compare(f"{case.stem} [golden]", official_run, expected, expected_rc):
                    print("hint: official output changed; run --update after reviewing")
                    failed += 1
                    continue
            else:
                expected, expected_rc, error = read_golden(case)
                if error:
                    print(f"FAIL {case.stem}: {error}")
                    failed += 1
                    continue

            vlang_exe = work / ("vlang.exe" if IS_WINDOWS else "vlang")
            vlang_cmd = [sys.executable, str(ROOT / "vlang.py")]
            if args.cc:
                vlang_cmd.extend(["--cc", args.cc])
            vlang_run, error = compile_and_run(vlang_cmd, case, vlang_exe, work)
            if vlang_run is None:
                print(f"FAIL {case.stem} [vlang]: {error}")
                failed += 1
                continue
            if not compare(f"{case.stem} [vlang]", vlang_run, expected, expected_rc):
                failed += 1

    total = len(cases)
    print(f"\n{total - failed} passed, {failed} failed ({total} cases)")
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
