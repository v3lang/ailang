#!/usr/bin/env python3
"""Version command regression: `vlang -v` and `vcc -v` share one source."""

from __future__ import annotations

import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
COMPILER = ROOT / "vlib" / "compiler"
sys.path.insert(0, str(COMPILER))

from version import VERSION  # noqa: E402


def capture(args: list[str]) -> subprocess.CompletedProcess[str]:
    return subprocess.run(args, cwd=ROOT, text=True, capture_output=True)


def main() -> int:
    expected = f"vlang {VERSION}"
    failures = 0

    for argv in (["-v"], ["--version"]):
        result = capture([sys.executable, str(ROOT / "vlang.py"), *argv])
        if result.returncode != 0 or result.stdout.strip() != expected:
            print(f"FAIL vlang {' '.join(argv)}: rc={result.returncode} out={result.stdout!r}")
            failures += 1
        else:
            print(f"PASS vlang {' '.join(argv)} -> {expected}")

    result = capture([sys.executable, str(COMPILER / "vcc.py"), "-v"])
    if result.returncode != 0 or result.stdout.strip() != expected:
        print(f"FAIL vcc -v: rc={result.returncode} out={result.stdout!r}")
        failures += 1
    else:
        print(f"PASS vcc -v -> {expected}")

    result = capture([sys.executable, str(ROOT / "vlang.py"), "-v", "extra"])
    if result.returncode != 2 or "takes no extra arguments" not in result.stderr:
        print(f"FAIL vlang -v extra: rc={result.returncode} err={result.stderr!r}")
        failures += 1
    else:
        print("PASS vlang -v extra rejects extra arguments")

    if failures:
        print(f"{failures} failed")
        return 1
    print("4 passed, 0 failed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
