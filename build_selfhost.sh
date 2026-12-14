#!/bin/sh
# 用仓库内的 C 种子构建自举编译器，不经过 Python。
#
#   ./build_selfhost.sh                  # 按 tcc -> gcc -> clang -> cc 找 C 编译器
#   ./build_selfhost.sh --cc /usr/bin/gcc
#   ./build_selfhost.sh --check          # 只校对种子：不产出 bin/vlang
#   ./build_selfhost.sh --release        # 发布构建：优先 gcc，种子与自身都用 -O2
#
# 产物：bin/vlang-stage1（种子编出的第一台编译器）、bin/vlang（它编自己）。
# 种子与重生成的 C 逐字节比较，见 bootstrap/README.md。
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
cd "$ROOT"

SEED=bootstrap/stage1.c
SRC=selfhost/codegen.v
CRT=vlib/compiler/crt
TMP=$ROOT/.build/selfhost-$$
CC=
CHECK=0
RELEASE=0

while [ $# -gt 0 ]; do
    case "$1" in
        --cc) shift; [ $# -ge 1 ] || { echo "error: --cc needs a path" >&2; exit 2; }; CC=$1 ;;
        --cc=*) CC=${1#--cc=} ;;
        --check|-Check) CHECK=1 ;;
        --release|-Release) RELEASE=1 ;;
        -h|--help) sed -n '2,10p' "$0"; exit 0 ;;
        *) echo "error: unknown argument: $1" >&2; exit 2 ;;
    esac
    shift
done

# --release 要优化产物：gcc 排在 tcc 前面。
if [ -z "$CC" ]; then
    if [ "$RELEASE" = 1 ]; then ORDER="gcc cc clang tcc"; else ORDER="tcc gcc clang cc"; fi
    for c in $ORDER; do
        if command -v "$c" >/dev/null 2>&1; then CC=$c; break; fi
    done
fi
[ -n "$CC" ] || { echo "error: no C compiler found; use --cc <path>" >&2; exit 2; }
[ -f "$SEED" ] || { echo "error: missing seed $SEED" >&2; exit 2; }
[ -f "$CRT/funcs.c" ] || { echo "error: missing runtime $CRT/funcs.c" >&2; exit 2; }

mkdir -p bin
# 种子拷到仓库内的全新子目录再编：生成的 C 里是 #include "funcs.c"，就近优先，
# 这样运行时就只可能来自 vlib/compiler/crt，不会被同目录残留的旧副本顶掉。
# 目录放在仓库里（.build/，已 gitignore），不往 /tmp 或 %TEMP% 写任何东西。
mkdir -p "$TMP"
SEED_SRC=$TMP/vlang-seed.$$.c
SEED_CHECK=$TMP/vlang-seed-check.$$.c
STAGE2_CHECK=$TMP/vlang-seed-stage2.$$.c
trap 'rm -f "$SEED_SRC" "$SEED_CHECK" "$STAGE2_CHECK"; rmdir "$TMP" 2>/dev/null || true' EXIT
cp "$SEED" "$SEED_SRC"

OOM_HINT='note: compiling selfhost/codegen.v peaks near 4 GB in a 64-bit build; a 4 GB box gets OOM-killed (known limitation, see roadmap.md)'

if [ "$RELEASE" = 1 ]; then SEED_CFLAGS=${CFLAGS:--O2}; else SEED_CFLAGS=${CFLAGS:--O1}; fi
echo "== seed -> bin/vlang-stage1 ($CC $SEED_CFLAGS) =="
"$CC" $SEED_CFLAGS -o bin/vlang-stage1 "$SEED_SRC" -I "$ROOT/$CRT"

echo "== stage1 regenerates its own C; it must equal the seed =="
if ! ./bin/vlang-stage1 -c "$SRC" -o "$SEED_CHECK"; then
    echo "$OOM_HINT" >&2
    exit 1
fi
cmp "$SEED_CHECK" "$SEED"

if [ "$CHECK" = 1 ]; then
    echo "seed OK: $SEED matches the C produced by its own compiler"
    exit 0
fi

echo "== stage1 compiles itself -> bin/vlang =="
if [ "$RELEASE" = 1 ]; then
    SELF_FLAGS="--cc-opt -O2"
else
    SELF_FLAGS=""
fi
# shellcheck disable=SC2086
if ! ./bin/vlang-stage1 "$SRC" -o bin/vlang --cc "$CC" $SELF_FLAGS; then
    echo "$OOM_HINT" >&2
    exit 1
fi

echo "== bin/vlang regenerates the same C (fixed point) =="
if ! ./bin/vlang -c "$SRC" -o "$STAGE2_CHECK"; then
    echo "$OOM_HINT" >&2
    exit 1
fi
cmp "$STAGE2_CHECK" "$SEED"

echo "== smoke: bin/vlang builds hello =="
./bin/vlang examples/basics/hello.v -o bin/hello-bootstrap
./bin/hello-bootstrap

MODE=debug
[ "$RELEASE" = 1 ] && MODE="release ($SEED_CFLAGS)"
echo "OK: bin/vlang built from the C seed without Python ($MODE, $(wc -c < bin/vlang | tr -d ' ') bytes)"
