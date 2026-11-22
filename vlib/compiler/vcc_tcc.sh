#!/usr/bin/env sh
# Experimental TCC/C backend wrapper for vlang.
#
# Usage:
#   vlib/compiler/vcc_tcc.sh file.v [output]
#
# TinyCC location:
#   TCC=/path/to/tcc vlib/compiler/vcc_tcc.sh ...
#   or put tcc in PATH.
#
# The generated C is emitted by vlib/compiler/vtcc.py and compiled as C99.

set -eu

if [ "$#" -lt 1 ]; then
    echo "usage: vcc_tcc.sh <file.v> [output]" >&2
    exit 2
fi

SRC=$1
OUT=${2:-}
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
TCC=${TCC:-tcc}

if ! command -v "$TCC" >/dev/null 2>&1; then
    echo "error: tcc not found; set TCC=/path/to/tcc or add tcc to PATH" >&2
    exit 2
fi

if [ -z "$OUT" ]; then
    OUT="./bin/$(basename "$SRC" .v)"
    mkdir -p "$(dirname "$OUT")"
fi

TMP_C=$(mktemp "${TMPDIR:-/tmp}/vlang-tcc-XXXXXX.c")
trap 'rm -f "$TMP_C"' EXIT HUP INT TERM

python3 "$ROOT/vlib/compiler/vtcc.py" "$SRC" -o "$TMP_C"
"$TCC" -std=c99 -o "$OUT" "$TMP_C"
echo "built: $OUT"
