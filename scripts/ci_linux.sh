#!/usr/bin/env bash
# Linux CI entry point.  Keeps local runs and hosted CI on the same commands.
#
#   CC_KIND=tcc bash scripts/ci_linux.sh
#   CC_KIND=gcc bash scripts/ci_linux.sh
#
# Requirements: binutils (as/ld), make, python3, gcc, and tcc for CC_KIND=tcc.
#
# SKIP_HEAVY=1 drops the three groups that compile selfhost/codegen.v (they peak
# near 4 GB, so a 4 GB runner gets OOM-killed); SKIP_RELEASE=1 drops only the
# extra -O2 build.
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"

# Git preserves the executable bit, but ZIP/tar transfers from Windows may not.
chmod +x vcc.sh build.sh build_win.sh build_bsd.sh build_macos.sh build_selfhost.sh \
    scripts/ci_linux.sh tests/*.sh vlib/compiler/vcc-asm.sh

CC_KIND=${CC_KIND:-tcc}
case "$CC_KIND" in
    tcc) CC=${TCC:-$(command -v tcc || true)} ;;
    gcc) CC=${GCC:-$(command -v gcc || true)} ;;
    *)
        echo "error: CC_KIND must be tcc or gcc" >&2
        exit 2
        ;;
esac

if [ -z "$CC" ] || ! command -v "$CC" >/dev/null 2>&1; then
    echo "error: compiler for CC_KIND=$CC_KIND not found" >&2
    exit 2
fi

echo "== toolchain =="
if [ "$CC_KIND" = "tcc" ]; then
    "$CC" -v 2>&1 | head -n 1
else
    "$CC" --version 2>&1 | head -n 1
fi
python3 --version

echo "== build interpreter =="
make clean all

echo "== shared language / platform suite =="
make test

echo "== C/TCC, IR, C-only, modules ($CC_KIND) =="
TCC="$CC" make test-tcc
TCC="$CC" make test-ir
python3 tests/run_c_only_tests.py --cc "$CC_KIND"
python3 tests/run_module_tests.py --cc "$CC_KIND"
# Web 版通讯录示例（veb + tmpl + static + orm/SQLite）：没有 sqlite3 时自证 SKIP
python3 tests/run_web_example.py
# v new / v run / v build：脚手架与真实起服务探活
python3 tests/run_vcmd_tests.py
python3 -m py_compile tests/run_benchmarks.py

echo "== self-hosting diffs ($CC_KIND) =="
python3 tests/run_lexer_diff_tests.py
python3 tests/run_ast_diff_tests.py
python3 tests/run_cgen_diff_tests.py --cc "$CC_KIND"

echo "== self-hosting fixed point + corpus ($CC_KIND) =="
# Compiling selfhost/codegen.v peaks near 4 GB, so a 4 GB box gets OOM-killed.
# Set SKIP_HEAVY=1 there; every other group still runs.
if [ "${SKIP_HEAVY:-0}" != "1" ]; then
    TCC="$CC" python3 tests/run_selfhost_tests.py --cc "$CC_KIND"
else
    echo "skipped: selfhost fixed point + corpus (SKIP_HEAVY=1, needs ~4 GB free)"
fi

echo "== semantic checks: vsem vs sem.py ($CC_KIND) =="
# The reference side is the Python compiler, so this suite needs python3.
# --check-pos also diffs line:col; --max-mismatch pins the two long-standing
# "same verdict, different first error" cases so a third one still fails CI.
python3 tests/run_sem_diff_tests.py --cc "$CC_KIND" --check-pos --max-mismatch 2

echo "== self-hosted one-step compile driver ($CC_KIND) =="
# The suite picks its C compiler from $TCC (or third/tcc), same as the other
# self-hosting suites.
TCC="$CC" python3 tests/run_selfhost_compile_tests.py

echo "== product size gate =="
TCC="$CC" python3 tests/run_size_gate.py

echo "== C seed drift check ($CC_KIND) =="
# bootstrap/stage1.c must stay byte-identical to what Python generates today,
# otherwise the committed seed descends from a different compiler.
if [ "${SKIP_HEAVY:-0}" != "1" ]; then
    python3 vlib/compiler/vtcc.py selfhost/codegen.v -o bin/seed-regen.c --no-opt
    cmp bin/seed-regen.c bootstrap/stage1.c
else
    echo "skipped: C seed drift check (SKIP_HEAVY=1, needs ~4 GB free)"
fi

echo "== Python-free bootstrap ($CC_KIND) =="
# Seed C -> first self-hosted compiler -> itself, with no Python in the loop.
if [ "${SKIP_HEAVY:-0}" != "1" ]; then
    ./build_selfhost.sh --cc "$CC"
else
    echo "skipped: Python-free bootstrap (SKIP_HEAVY=1, needs ~4 GB free)"
fi

echo "== release build: seed + compiler with -O2 ($CC_KIND) =="
# Same three stages, but every C compile is optimised. Set SKIP_RELEASE=1 to
# skip the extra minutes when iterating locally.
if [ "${SKIP_HEAVY:-0}" != "1" ] && [ "${SKIP_RELEASE:-0}" != "1" ]; then
    ./build_selfhost.sh --release --cc "$CC"
    # The release compiler must behave like the debug one on a smoke program.
    bin/vlang examples/basics/hello.v -o bin/hello-release
    test "$(bin/hello-release)" = "hello, world"
fi

echo "== build cache =="
# Each case uses its own VLANG_CACHE_DIR, so the repo cache stays untouched.
TCC="$CC" python3 tests/run_cache_tests.py

echo "== CI OK: $CC_KIND =="
