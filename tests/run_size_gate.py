"""Product-size gate (v0.4.0).

The first working ``hello.v`` binary was ~15 KB; by v0.3.1 the same program
was ~43 KB because the single-translation-unit runtime links every helper the
generator can emit.  Growth like that is easy to miss in review, so this gate
records the current sizes in ``tests/size_baseline.json`` and fails when a new
build exceeds the baseline by more than the tolerance.

The baseline is committed, therefore "compare with the previous commit" is
implicit: if a commit makes the runtime bigger, CI goes red until the baseline
is updated on purpose (``--update``), and that diff shows up in review.

Usage:
    python tests/run_size_gate.py             # check
    python tests/run_size_gate.py --update    # accept current sizes
    python tests/run_size_gate.py --tolerance 0.05

The gate tracks the default TCC product only: ``vcc.py`` follows ``$TCC``, so a
gcc run would measure a ~4x larger binary against a TCC baseline and always go
red.  When the selected C compiler is not TCC the gate prints a skip line and
exits 0; the gcc product is measured by ``tests/run_selfhost_opt_bench.py``
instead.
"""
from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
VCC = ROOT / "vlib" / "compiler" / "vcc.py"
BASELINE = Path(__file__).resolve().parent / "size_baseline.json"

# (case name, source, extra compiler flags)
CASES = (
    ("hello-tcc", "examples/basics/hello.v", []),
    ("fib-tcc", "examples/basics/fib.v", []),
)

# Absolute ceilings, applied on every platform even when no baseline is
# recorded yet.  hello was ~43 KB before the v0.3.1 runtime trimming and is
# ~22 KB now, so 48 KB leaves room without letting the old bloat come back.
HARD_CAPS = {
    "hello-tcc": 48 * 1024,
    "fib-tcc": 64 * 1024,
}


def build(src: str, out_exe: Path, flags: list[str]) -> int:
    subprocess.run([sys.executable, str(VCC), src, "-o", str(out_exe)] + flags,
                   cwd=ROOT, check=True, capture_output=True)
    return out_exe.stat().st_size


def selected_cc() -> Path | None:
    """The C compiler ``vcc.py`` will use: $TCC first, then third/tcc."""
    env = os.environ.get("TCC")
    if env:
        return Path(env)
    local = ROOT / "third" / "tcc" / ("tcc.exe" if sys.platform == "win32" else "tcc")
    return local if local.is_file() else None


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--update", action="store_true", help="rewrite the baseline")
    ap.add_argument("--tolerance", type=float, default=0.02,
                    help="allowed growth over the baseline (default 2%%)")
    args = ap.parse_args()

    cc = selected_cc()
    if cc is not None and not cc.name.lower().startswith("tcc"):
        print(f"size gate: skipped ({cc.name} selected; the gate tracks the TCC product)")
        return 0

    baseline: dict[str, int] = {}
    if BASELINE.exists():
        baseline = json.loads(BASELINE.read_text(encoding="utf-8"))

    measured: dict[str, int] = {}
    with tempfile.TemporaryDirectory() as tmp:
        for name, src, flags in CASES:
            exe = Path(tmp) / (name + (".exe" if sys.platform == "win32" else ""))
            measured[f"{sys.platform}:{name}"] = build(src, exe, flags)

    failed: list[str] = []
    print(f"{'case':<18}{'bytes':>9}{'base':>9}{'delta':>10}  status")
    for name, src, _flags in CASES:
        key = f"{sys.platform}:{name}"
        size = measured[key]
        cap = HARD_CAPS.get(name)
        cap_fail = cap is not None and size > cap
        base = baseline.get(key)
        if base is None:
            status = "FAIL (over cap)" if cap_fail else "ok (new, under cap)"
            print(f"{name:<18}{size:>9}{'-':>9}{'-':>10}  {status}")
            if cap_fail:
                failed.append(f"{name}: {size} bytes > hard cap {cap}")
            continue
        delta = size - base
        pct = (delta / base * 100.0) if base else 0.0
        over = size > base * (1.0 + args.tolerance)
        status = "FAIL" if (over or cap_fail) else "ok"
        print(f"{name:<18}{size:>9}{base:>9}{delta:>+10}  {status} "
              f"({pct:+.1f}%)")
        if over:
            failed.append(f"{name}: {size} bytes > {base} * "
                          f"{1.0 + args.tolerance:.2f}")
        if cap_fail:
            failed.append(f"{name}: {size} bytes > hard cap {cap}")

    if args.update:
        merged = dict(baseline)
        merged.update(measured)
        BASELINE.write_text(json.dumps(dict(sorted(merged.items())), indent=2) + "\n",
                            encoding="utf-8")
        print(f"\nbaseline updated: {BASELINE.relative_to(ROOT).as_posix()}")
        return 0

    if failed:
        print()
        for item in failed:
            print(f"FAIL {item}")
        print("if the growth is intended, re-run with --update and explain it "
              "in the commit message")
        return 1
    print("\nsize gate: all cases within tolerance")
    return 0


if __name__ == "__main__":
    sys.exit(main())