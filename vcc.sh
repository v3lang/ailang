#!/bin/sh
# vlang default compiler driver: TCC / C99 by default.
#
#   ./vcc.sh examples/basics/hello.v
#   ./vcc.sh examples/basics/fib.v -o bin/fib --release
#   ./vcc.sh examples/basics/hello.v --asm -o bin/hello-asm
#
# See vlib/compiler/vcc.py for backend selection and flags.

set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
exec python3 "$ROOT/vlib/compiler/vcc.py" "$@"
