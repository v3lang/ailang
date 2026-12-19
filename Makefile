# V 0.0.1 in assembly -- freestanding ELF, no libc
AS      = as
LD      = ld
ASFLAGS = --64 -I vlib/compiler
LDFLAGS =
MODULES = data rt rt_linux lexer parser structs astdump eval main start_linux
OBJDIR  = bin/obj
POSIX_INC = vlib/compiler/rt_posix.inc
MSG_INC = vlib/compiler/messages.inc
RT_NUM_INC = vlib/compiler/rt_num.inc
OBJ     = $(addprefix $(OBJDIR)/,$(addsuffix .o,$(MODULES)))
BIN     = bin/v001
VCC     = vlib/compiler/vcc-asm.sh

.PHONY: all clean test test-version test-module-lookup test-conformance test-tcc test-ir test-c-only test-safety test-modules test-lexer test-ast test-cgen test-selfhost test-compile test-sem test-size test-cache test-vcmd tools tools-check run tokens aot vgen win win-ps bootstrap bootstrap-check bsd macos bench bench-gcc bench-selfhost bench-http soak

tools:
	python3 scripts/setup_tools.py

tools-check:
	python3 scripts/setup_tools.py --check

all: $(BIN)

$(BIN): $(OBJ)
	$(LD) $(LDFLAGS) -o $@ $(OBJ)

$(OBJDIR)/%.o: vlib/compiler/%.s vlib/compiler/v001.inc $(POSIX_INC) $(MSG_INC) $(RT_NUM_INC) | $(OBJDIR)
	$(AS) $(ASFLAGS) -o $@ $<

$(OBJDIR):
	mkdir -p $(OBJDIR)

test: $(BIN)
	./tests/run_tests.sh
	./tests/run_aot_tests.sh
	./tests/compare_tokens.sh
	./tests/compare_ast.sh
	./tests/run_feature_tests.sh
	./tests/run_negative_tests.sh
	./tests/run_vgen_tests.sh
	./tests/run_platform_tests.sh
	./tests/run_message_tests.sh
	python3 ./tests/run_version_tests.py
	python3 ./tests/run_module_lookup_tests.py
	python3 ./tests/run_conformance_tests.py --golden-only

test-version:
	python3 ./tests/run_version_tests.py

test-module-lookup:
	python3 ./tests/run_module_lookup_tests.py

test-conformance:
	python3 ./tests/run_conformance_tests.py --golden-only

test-tcc: $(BIN)
	./tests/run_tcc_tests.sh

test-ir: $(BIN)
	python3 ./tests/run_ir_tests.py

test-c-only: $(BIN)
	python3 ./tests/run_c_only_tests.py

test-safety: $(BIN)
	python3 ./tests/run_safety_tests.py

test-modules: $(BIN)
	python3 ./tests/run_module_tests.py

test-lexer: $(BIN)
	python3 ./tests/run_lexer_diff_tests.py

test-ast: $(BIN)
	python3 ./tests/run_ast_diff_tests.py

test-cgen: $(BIN)
	python3 ./tests/run_cgen_diff_tests.py

test-selfhost: $(BIN)
	python3 ./tests/run_selfhost_tests.py

test-compile: $(BIN)
	python3 ./tests/run_selfhost_compile_tests.py

test-sem: $(BIN)
	python3 ./tests/run_sem_diff_tests.py --check-pos --max-mismatch 2

test-size: $(BIN)
	python3 ./tests/run_size_gate.py

test-cache:
	python3 ./tests/run_cache_tests.py

# `v new` / `v run` / `v build`：脚手架与一键起项目（含真实起服务探活）
test-vcmd:
	python3 ./tests/run_vcmd_tests.py

bench: $(BIN)
	python3 ./tests/run_benchmarks.py

bench-gcc: $(BIN)
	python3 ./tests/run_benchmarks.py --cc gcc

# 自举件的 -O × C 优化开关矩阵（产物体积稳定，时间与机器相关，不进 CI 门禁）
bench-selfhost: $(BIN)
	python3 ./tests/run_selfhost_opt_bench.py

# HTTP 压测与 soak（真服务、真 socket；见 docs/perf.md）
# 本机拦回环时先设 VLANG_TEST_HOST=<局域网地址>，再设 V_SQLITE_DLL=<sqlite3 路径>。
bench-http:
	python3 ./tests/bench_http.py --requests 2000 --concurrency 8 --release --cc gcc

soak:
	python3 ./tests/soak_http.py --duration 60 --release --cc gcc

win:
	./build_win.sh

win-ps:
	pwsh -NoProfile -ExecutionPolicy Bypass -File build_win.ps1

# C 种子起步：不需要 Python，只要一个宿主 C 编译器（tcc / gcc / cc）。
bootstrap:
	./build_selfhost.sh

# 发布构建：优先 gcc，种子与编译器自身都用 -O2（产物约 3.5 MB，快约 1.5 倍）
bootstrap-release:
	./build_selfhost.sh --release

bootstrap-check:
	./build_selfhost.sh --check

bsd:
	./build_bsd.sh

macos:
	./build_macos.sh

vgen: $(BIN)
	python3 vlib/compiler/vc.py examples/compiler/vgen.v > bin/vgen.s
	$(AS) $(ASFLAGS) -o bin/vgen.o bin/vgen.s
	$(LD) -o bin/vgen bin/vgen.o $(OBJDIR)/rt.o $(OBJDIR)/rt_linux.o $(OBJDIR)/data.o

aot: $(BIN)
	$(VCC) examples/basics/hello.v bin/hello
	$(VCC) examples/basics/fib.v bin/fib

run: $(BIN)
	./$(BIN) examples/basics/hello.v

tokens: $(BIN)
	./$(BIN) examples/basics/hello.v --tokens

clean:
	rm -rf bin