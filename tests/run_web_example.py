#!/usr/bin/env python3
"""Web 示例的端到端回归（通讯录 / 论坛）。

每个示例都构建 `selftest/main.v`，跑起来（真 socket、真 SQLite），和同目录的
`main.out` 逐行比对。和 c-only 用例一样，找不到 sqlite3 时用例自己打印
`SKIP: ...`，脚本按跳过处理。

用法：
    python tests/run_web_example.py            # 两个示例都跑
    python tests/run_web_example.py contacts   # 只跑通讯录
    python tests/run_web_example.py board      # 只跑论坛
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
VTCC = ROOT / "vlib" / "compiler" / "vcc.py"
TCC = ROOT / "third" / "tcc" / "tcc.exe"
TIMEOUT = 120

EXAMPLES = {
    "contacts": ROOT / "examples" / "web" / "contacts" / "selftest" / "main.v",
    "board": ROOT / "examples" / "web" / "board" / "selftest" / "main.v",
}


def build(src: Path, out_dir: Path) -> Path:
    out = out_dir / ("selftest.exe" if os.name == "nt" else "selftest")
    p = subprocess.run(
        [sys.executable, str(VTCC), str(src), "-o", str(out)],
        cwd=str(ROOT), capture_output=True, text=True,
    )
    if p.returncode != 0:
        raise RuntimeError("build failed: " + (p.stderr.strip() or p.stdout.strip()))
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


def check(name: str, src: Path) -> str:
    """跑一个示例，返回 passed / skipped / failed。"""
    expected = src.with_suffix(".out")
    if not expected.is_file():
        print(f"FAIL(missing expected) {name}: {expected}")
        return "failed"
    want = expected.read_text(encoding="utf-8").replace("\r\n", "\n").rstrip("\n")
    with tempfile.TemporaryDirectory(prefix="vlang_web_") as tmp:
        # 模板和静态资源按 exe 所在目录找，所以产物必须放在例子目录里。
        try:
            exe = build(src, src.parent.parent)
        except RuntimeError as exc:
            print(f"FAIL({name}) {exc}")
            return "failed"
        code, got = run(exe)
        try:
            exe.unlink()
        except OSError:
            pass
    got = got.replace("\r\n", "\n").rstrip("\n")
    if got.strip().startswith("SKIP:"):
        print(f"skip {name}: " + got.strip())
        return "skipped"
    if code != 0:
        print(f"FAIL(exit {code}) {name}: {got!r}")
        return "failed"
    if got != want:
        print(f"FAIL(diff) {name}")
        print(f"  want: {want!r}")
        print(f"  got:  {got!r}")
        return "failed"
    print(f"ok {name}")
    return "passed"


def main() -> int:
    wanted = sys.argv[1:] or list(EXAMPLES)
    unknown = [n for n in wanted if n not in EXAMPLES]
    if unknown:
        print("unknown example(s): " + ", ".join(unknown)
              + " (known: " + ", ".join(EXAMPLES) + ")")
        return 2
    tally = {"passed": 0, "skipped": 0, "failed": 0}
    for name in wanted:
        tally[check(name, EXAMPLES[name])] += 1
    print(f"{tally['passed']} passed, {tally['failed']} failed"
          f" ({tally['skipped']} skipped, web example)")
    return 0 if tally["failed"] == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
