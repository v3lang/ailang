# V 0.0.1 in assembly -- freestanding ELF, no libc
AS      = as
LD      = ld
ASFLAGS = --64 -I vlib/compiler
LDFLAGS =
MODULES = data rt rt_linux lexer parser eval main start_linux
OBJDIR  = bin/obj
OBJ     = $(addprefix $(OBJDIR)/,$(addsuffix .o,$(MODULES)))
BIN     = bin/v001
VCC     = vlib/compiler/vcc.sh

.PHONY: all clean test run tokens aot win

all: $(BIN)

$(BIN): $(OBJ)
	$(LD) $(LDFLAGS) -o $@ $(OBJ)

$(OBJDIR)/%.o: vlib/compiler/%.s vlib/compiler/v001.inc | $(OBJDIR)
	$(AS) $(ASFLAGS) -o $@ $<

$(OBJDIR):
	mkdir -p $(OBJDIR)

test: $(BIN)
	./tests/run_tests.sh
	./tests/run_aot_tests.sh
	./tests/compare_tokens.sh
	./tests/compare_ast.sh
	./tests/run_feature_tests.sh

win: $(BIN)
	./build_win.sh

aot: $(BIN)
	$(VCC) examples/hello.v bin/hello
	$(VCC) examples/fib.v bin/fib

run: $(BIN)
	./$(BIN) examples/hello.v

tokens: $(BIN)
	./$(BIN) examples/hello.v --tokens

clean:
	rm -rf bin
