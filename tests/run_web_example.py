#!/usr/bin/env python3
"""Web 版通讯录示例的端到端回归。

构建 `examples/web/contacts/selftest/main.v`，跑起来（真 socket、真 SQLite），
和 `examples/web/contacts/selftest/main.out` 逐行比对。和 c-only 用例一样，
找不到 sqlite3 时用例自己打印 `SKIP: ...`，脚本按跳过处理。

用法：
    python tests/run_web_example.py            # 回环
    $env:VLANG_TEST_HOST='192.168.1.128'; python tests/run_web_example.py
    $env:V_SQLITE_DLL='D:\\vlang\\third\\sqlite3\\sqlite3.dll'; python tests/run_web_example.py
"""

from __future__ import annotations

import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "examples" / "web" / "contacts" / "selftest" / "main.v"
EXPECTED = SRC.with_suffix(".out")
VTCC = ROOT / "vlib" / "compiler" / "vcc.py"
TCC = ROOT / "third" / "tcc" / "tcc.exe"
TIMEOUT = 120


def build(out_dir: Path) -> Path:
    out = out_dir / ("selftest.exe" if os.name == "nt" else "selftest")
    p = subprocess.run(
        [sys.executable, str(VTCC), str(SRC), "-o", str(out)],
        cwd=str(ROOT), capture_output=True, text=True,
    )
    if p.returncode != 0:
        print("FAIL(build) " + (p.stderr.strip() or p.stdout.strip()))
        sys.exit(1)
    return out


def run(exe: Path) -> tuple[int, str]:
    env = dict(os.environ)
    if TCC.is_file():
        env.setdefault("V_CC", str(TCC))
    try:
        p = subprocess.run([str(exe)], cwd=str(ROOT), capture_output=True,
                           text=True, timeout=TIMEOUT, env=env)
    except subprocess.TimeoutExpired:
        return 124, "no exit within %ds" % TIMEOUT
    return p.returncode, p.stdout


def main() -> int:
    if not EXPECTED.is_file():
        print(f"FAIL(missing expected) {EXPECTED}")
        return 1
    want = EXPECTED.read_text(encoding="utf-8").replace("\r\n", "\n").rstrip("\n")
    with tempfile.TemporaryDirectory(prefix="vlang_web_") as tmp:
        # 模板和静态资源按 exe 所在目录找，所以产物必须放在例子目录里。
        exe_dir = SRC.parent.parent
        exe = build(exe_dir)
        code, got = run(exe)
        try:
            exe.unlink()
        except OSError:
            pass
    got = got.replace("\r\n", "\n").rstrip("\n")
    if got.strip().startswith("SKIP:"):
        print("skip web example: " + got.strip())
        return 0
    if code != 0:
        print(f"FAIL(exit {code}) web example: {got!r}")
        return 1
    if got != want:
        print("FAIL(diff) web example")
        print(f"  want: {want!r}")
        print(f"  got:  {got!r}")
        return 1
    print("1 passed, 0 failed (web example)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
