#!/usr/bin/env python3
"""vlang command-line entry point.

`vlang -v` / `vlang --version` prints the software version. All other
arguments are forwarded to the compiler driver in `vlib/compiler/vcc.py`,
so `vlang file.v` behaves exactly like `vcc file.v`.
"""

from __future__ import annotations

import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
COMPILER_DIR = ROOT / "vlib" / "compiler"
VCC = COMPILER_DIR / "vcc.py"

if str(COMPILER_DIR) not in sys.path:
    sys.path.insert(0, str(COMPILER_DIR))

from version import VERSION  # noqa: E402


def main(argv: list[str] | None = None) -> int:
    args = list(sys.argv[1:] if argv is None else argv)
    if args and args[0] in ("-v", "--version"):
        if len(args) != 1:
            from front import msg
            print(msg("msg_cli_version_extra"), file=sys.stderr)
            return 2
        print(f"vlang {VERSION}")
        return 0
    return subprocess.call([sys.executable, str(VCC), *args])


if __name__ == "__main__":
    raise SystemExit(main())
