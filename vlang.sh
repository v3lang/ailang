#!/bin/sh
# vlang command-line entry point.
#
#   ./vlang.sh -v
#   ./vlang.sh examples/basics/hello.v

set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
exec python3 "$ROOT/vlang.py" "$@"
