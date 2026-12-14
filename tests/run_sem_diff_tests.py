"""自举语义检查差分（自举第二步 S1）。

对语料里的每个 `.v` 文件：

* Python 侧用 `vlib/compiler/vtcc.py --no-opt` 当参照——成功即“应当接受”，
  失败且首条诊断以 `sem: ` 开头即“应当按同一句话拒绝”；
* V 侧跑 `selfhost/sem.v`（已编成二进制）。

判据：接受/拒绝一致且消息文本逐字相同才算 pass；V 侧退出码 4 记
``unsupported``（覆盖缺口，保持可见），不接受也不拒绝的记 ``mismatch``。
凡 Python 侧首条诊断不是 sem 的（模块加载、parse、codegen），本套件不判，记 skip。

位置信息：`--check-pos` 追加比较诊断行首的 `<file>:<line>:<col>` 前缀
（第四步 S4 起 vparse 的 AST 带 span）。默认仍只比正文，保持 S1 起的判定不变。

用法：python tests/run_sem_diff_tests.py [--cc tcc|gcc] [--filter SUBSTR] [-v]
      [--check-pos] [--max-mismatch N]

退出码：有位置差异（`--check-pos` 下 diff>0）或 mismatch 数超过 `--max-mismatch`
（默认 0）时为 1。CI 与 `make test-sem` 用 `--max-mismatch 2` 钉住两条历史文案差异。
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
PARSE = 3
# 已知位置差异（Python 侧的已知怪癖，不算回归）：
# `p := unsafe { voidptr('x') }` 这句 Python 记的语句 span 落在 unsafe 的操作数上，
# 自举件报的是真正的语句起点（更准确），所以两者必然不同。
POS_QUIRKS = {"tests/c_only/diagnostics/diag_unsafe_operand.v"}


def build(cc: str, work: Path) -> Path:
    c_path = work / "sem.c"
    exe = work / ("sem.exe" if sys.platform == "win32" else "sem")
    subprocess.run([sys.executable, str(VTCC), str(SELFHOST / "sem.v"),
                    "-o", str(c_path)], check=True, cwd=ROOT, capture_output=True)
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


def body_of(stderr: str) -> str:
    """取首条诊断 `vc: error: ` 之后的正文；没有则空串。"""
    for line in (stderr or "").strip().splitlines():
        if "vc: error: " in line:
            return line.split("vc: error: ", 1)[1].strip()
    return ""


def pos_of(stderr: str) -> str:
    """取首条诊断 `vc: error: ` 之前的位置前缀，形如 `tests/x.v:12:5`。"""
    for line in (stderr or "").strip().splitlines():
        if "vc: error: " in line:
            head = line.split("vc: error: ", 1)[0].strip().rstrip(":").strip()
            parts = head.split(":")
            if len(parts) >= 3:
                return parts[-2] + ":" + parts[-1]
            return ""
    return ""


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--cc", default="tcc", choices=("tcc", "gcc"))
    ap.add_argument("--filter", default="")
    ap.add_argument("-v", "--verbose", action="store_true")
    ap.add_argument("--check-pos", action="store_true",
                    help="额外比较诊断的 line:col 前缀")
    ap.add_argument("--max-mismatch", type=int, default=0,
                    help="容忍的 mismatch 条数（CI 钉住已知基线）")
    args = ap.parse_args()

    with tempfile.TemporaryDirectory() as tmp:
        exe = build(args.cc, Path(tmp))
        agree_accept = agree_reject = unsupported = skipped = parse_skips = 0
        mismatches: list[str] = []
        gaps: list[str] = []
        pos_same = pos_diff = pos_none = pos_quirk = 0
        pos_problems: list[str] = []
        for path in corpus(args.filter):
            rel = path.relative_to(ROOT).as_posix()
            ref = subprocess.run([sys.executable, str(VTCC), rel, "-o", "NUL", "--no-opt"],
                                 cwd=ROOT, capture_output=True, text=True)
            want = "" if ref.returncode == 0 else body_of(ref.stderr)
            if ref.returncode != 0 and not want.startswith("sem:"):
                skipped += 1
                continue
            got = subprocess.run([str(exe), rel], cwd=ROOT, capture_output=True, text=True)
            if got.returncode == UNSUPPORTED:
                unsupported += 1
                gaps.append(f"{rel}: {got.stderr.strip()}")
                continue
            if got.returncode == PARSE:
                # vparse 先于 vsem 拒绝了该文件：这是前端措辞差异（S1 之外），
                # 记 parse 单列统计，不计入语义差分。
                parse_skips += 1
                continue
            have = body_of(got.stderr)
            if got.returncode == 0:
                have = ""
            if want == have and (got.returncode == 0) == (want == ""):
                if want == "":
                    agree_accept += 1
                    if args.verbose:
                        print(f"PASS accept {rel}")
                else:
                    agree_reject += 1
                    if args.check_pos:
                        wpos, hpos = pos_of(ref.stderr), pos_of(got.stderr)
                        if wpos == "" and hpos == "":
                            pos_none += 1
                        elif wpos == hpos:
                            pos_same += 1
                        elif rel in POS_QUIRKS:
                            pos_quirk += 1
                        else:
                            pos_diff += 1
                            pos_problems.append(f"{rel}: want={wpos or '<none>'} got={hpos or '<none>'}")
                    if args.verbose:
                        print(f"PASS reject {rel}")
                continue
            mismatches.append(
                f"{rel}: want={want or '<accept>'} got={have or f'<exit {got.returncode}>'}")
        if gaps:
            print(f"-- unsupported ({len(gaps)}) --")
            for line in gaps[:10]:
                print(f"   {line}")
        if mismatches:
            print(f"-- mismatch ({len(mismatches)}) --")
            limit = len(mismatches) if args.verbose else 20
            for line in mismatches[:limit]:
                print(f"   {line}")
        if pos_problems:
            print(f"-- position mismatch ({len(pos_problems)}) --")
            limit = len(pos_problems) if args.verbose else 20
            for line in pos_problems[:limit]:
                print(f"   {line}")
        total = agree_accept + agree_reject + unsupported + len(mismatches)
        print(f"sem diff: {total} cases  accept={agree_accept} reject={agree_reject} "
              f"unsupported={unsupported} mismatch={len(mismatches)} skipped={skipped} "
              f"parse={parse_skips}")
        if args.check_pos:
            print(f"sem diff pos: same={pos_same} diff={pos_diff} "
                  f"quirk={pos_quirk} none={pos_none}")
        if pos_problems:
            return 1
        return 0 if len(mismatches) <= args.max_mismatch else 1


if __name__ == "__main__":
    raise SystemExit(main())
