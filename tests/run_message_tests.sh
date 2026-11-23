#!/bin/sh
# Message-catalog tests:
#   1. every assembly diagnostic lives in vlib/compiler/messages.inc;
#   2. the catalog is actually used at runtime, with exact stderr text.
set -u
cd "$(dirname "$0")/.."
[ -x bin/v001 ] || { echo "missing bin/v001 -- run ./build.sh" >&2; exit 1; }
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT INT TERM
pass=0
fail=0
ok() { printf 'PASS  %-20s\n' "$1"; pass=$((pass + 1)); }
bad() { printf 'FAIL  %-20s %s\n' "$1" "$2"; fail=$((fail + 1)); }

# 1. Diagnostic definitions must not leak back into compiler modules.
if [ -f vlib/compiler/messages.inc ] && \
   ! grep -RInE '^[[:space:]]*(msg_[A-Za-z0-9_]+|err_prefix|nl|sp_text|colon|msg_at_tok):' \
       vlib/compiler --include='*.s' >/dev/null 2>&1 && \
   grep -q '^msg_badstr:' vlib/compiler/messages.inc && \
   grep -q '^msg_usage_unix:' vlib/compiler/messages.inc && \
   grep -q '^msg_immut:' vlib/compiler/messages.inc; then
	ok catalog_only
else
	bad catalog_only "diag definition outside messages.inc"
fi

# 2. Unterminated string: exact message, stderr only. This also guards the
#    .ascii -> .asciz bug (two adjacent strings used to concatenate).
printf 'fn main() { println("abc\n' > "$tmp/bad.v"
./bin/v001 "$tmp/bad.v" >"$tmp/out" 2>"$tmp/err"
rc=$?
if [ "$rc" -eq 2 ] && [ ! -s "$tmp/out" ] && \
   [ "$(cat "$tmp/err")" = "v0.0.1: error: unterminated string literal" ]; then
	ok unterminated_exact
else
	bad unterminated_exact "rc=$rc stderr=$(cat "$tmp/err")"
fi

# 3. AOT compiler diagnostics must come from the same catalog, with exact text.
python3 vlib/compiler/vc.py tests/language/diagnostics/err_var.v >"$tmp/out" 2>"$tmp/err"
rc=$?
if [ "$rc" -eq 2 ] && [ ! -s "$tmp/out" ] && \
   [ "$(cat "$tmp/err")" = "vc: error: undefined variable: x" ]; then
	ok aot_undefined_exact
else
	bad aot_undefined_exact "rc=$rc stderr=$(cat "$tmp/err")"
fi

cat > "$tmp/four.v" <<'EOF'
fn f(a int, b int, c int, d int) int { return a }
fn main() { println(f(1, 2, 3, 4)) }
EOF
python3 vlib/compiler/vc.py "$tmp/four.v" >"$tmp/out" 2>"$tmp/err"
rc=$?
if [ "$rc" -eq 2 ] && [ ! -s "$tmp/out" ] && \
   [ "$(cat "$tmp/err")" = "vc: error: AOT backend supports at most 3 parameters" ]; then
	ok aot_params_exact
else
	bad aot_params_exact "rc=$rc stderr=$(cat "$tmp/err")"
fi

python3 vlib/compiler/vc.py >"$tmp/out" 2>"$tmp/err"
rc=$?
if [ "$rc" -eq 2 ] && [ ! -s "$tmp/out" ] && \
   [ "$(cat "$tmp/err")" = "usage: vc.py <file.v>   (assembly goes to stdout)" ]; then
	ok aot_usage_exact
else
	bad aot_usage_exact "rc=$rc stderr=$(cat "$tmp/err")"
fi

# 4. vc.py must reference catalog keys, not carry the old English literals.
if grep -q 'msg_suffix("msg_undef_var"' vlib/compiler/vc.py && \
   grep -q 'msg("msg_aot_params"' vlib/compiler/vc.py && \
   ! grep -q '"undefined variable: ' vlib/compiler/vc.py && \
   ! grep -q '"AOT: too many local variables"' vlib/compiler/vc.py; then
	ok aot_catalog_source
else
	bad aot_catalog_source "vc.py still has hardcoded AOT text"
fi

# 5. Selecting a translated catalog changes vc.py's output without editing source.
sed -e 's/.asciz "undefined variable"/.asciz "变量未定义"/' \
    -e 's/.asciz "type mismatch"/.asciz "类型不匹配"/' \
	vlib/compiler/messages.inc > "$tmp/messages.zh.inc"
V001_MESSAGES="$tmp/messages.zh.inc" python3 vlib/compiler/vc.py tests/language/diagnostics/err_var.v \
	>"$tmp/out" 2>"$tmp/err"
rc=$?
if [ "$rc" -eq 2 ] && [ ! -s "$tmp/out" ] && \
   [ "$(cat "$tmp/err")" = "vc: error: 变量未定义: x" ]; then
	ok aot_translated_catalog
else
	bad aot_translated_catalog "rc=$rc stderr=$(cat "$tmp/err")"
fi

# 6. Translating msg_type must also change the assembly emitted by vc.py
#    (the old escape_asm turned every non-ASCII code point into '?').
V001_MESSAGES="$tmp/messages.zh.inc" python3 vlib/compiler/vc.py tests/language/basics/hello.v \
	>"$tmp/hello.s" 2>"$tmp/err"
if [ ! -s "$tmp/err" ] && \
   grep -Fq '.Lmsg_type: .asciz "类型不匹配"' "$tmp/hello.s"; then
	ok aot_translated_type
else
	bad aot_translated_type "generated assembly lacks UTF-8 msg_type"
fi

# 7. vgen must read the same catalog at runtime, and its source must not
#    carry the old English diagnostics.
if grep -q "die_val(g, 'msg_undef_var'" examples/compiler/vgen.v && \
   grep -q "die_field(g, fnm, ty)" examples/compiler/vgen.v && \
   grep -q "load_msgs(g, mpath)" examples/compiler/vgen.v && \
   ! grep -q "die('undefined variable" examples/compiler/vgen.v && \
   ! grep -q '"type mismatch"' examples/compiler/vgen.v; then
	ok vgen_catalog_source
else
	bad vgen_catalog_source "vgen.v still has hardcoded diagnostics"
fi

: > "$tmp/empty.v"
./bin/vgen "$tmp/empty.v" >"$tmp/out" 2>"$tmp/err"
rc=$?
if [ "$rc" -eq 1 ] && [ ! -s "$tmp/out" ] && \
   [ "$(cat "$tmp/err")" = "vgen: error: no fn main() found" ]; then
	ok vgen_no_main_exact
else
	bad vgen_no_main_exact "rc=$rc stderr=$(cat "$tmp/err")"
fi

# 8. A translated catalog changes vgen's diagnostics and the msg_type string
#    it embeds in generated programs.
sed -e 's/.asciz "vgen: error: "/.asciz "vgen: 错误: "/' \
    -e 's/.asciz "functions support at most 3 parameters"/.asciz "函数最多支持 3 个参数"/' \
    -e 's/.asciz "type mismatch"/.asciz "类型不匹配"/' \
	vlib/compiler/messages.inc > "$tmp/messages.zh.inc"
cat > "$tmp/four.v" <<'EOF2'
fn f(a int, b int, c int, d int) int { return a }
fn main() { println(f(1, 2, 3, 4)) }
EOF2
./bin/vgen --messages "$tmp/messages.zh.inc" "$tmp/four.v" >"$tmp/out" 2>"$tmp/err"
rc=$?
if [ "$rc" -eq 1 ] && [ ! -s "$tmp/out" ] && \
   [ "$(cat "$tmp/err")" = "vgen: 错误: 函数最多支持 3 个参数" ]; then
	ok vgen_translated_catalog
else
	bad vgen_translated_catalog "rc=$rc stderr=$(cat "$tmp/err")"
fi

./bin/vgen --messages "$tmp/messages.zh.inc" tests/language/basics/hello.v >"$tmp/hello.s" 2>"$tmp/err"
if [ ! -s "$tmp/err" ] && \
   grep -Fq '.Lgmsg_type: .asciz "类型不匹配"' "$tmp/hello.s"; then
	ok vgen_translated_type
else
	bad vgen_translated_type "generated assembly lacks UTF-8 vgen msg_type"
fi

echo ""
if [ "$fail" -eq 0 ]; then
	echo "$pass passed, 0 failed (message catalog / i18n)"
else
	echo "$fail of $pass failed"
fi
exit "$fail"
