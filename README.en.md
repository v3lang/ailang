English | [简体中文](README.md)

# vlang — Minimal V Language Implementation (v0.6.0, C/TCC by default)

The default compilation path is **shared front end → C99 → TinyCC**: `vc.py` lexes
and parses the source into an AST, `vtcc.py` lowers it to C, and the `vcc` driver
compiles it with TinyCC. `--release` prefers clang/gcc optimization; on Windows
the bundled w64devkit GCC is detected automatically. A separate **hand-written,
libc-free x86-64 runtime in GNU as (Intel syntax)** is also maintained for Linux
static ELF, Windows PE32+, and experimental BSD / macOS targets. It serves the
interpreter and the freestanding legacy mode.

The current development version is **v0.6.0** (the P5 production-readiness close-out:
20 `vlib` modules — `veb` routing, `tmpl`, `static`, `ops`, `sqlite`, `orm`, `auth`,
`task`, `config` — the board/contacts end-to-end examples, `v new`/`v run`/`v build`,
directory packaging and a Docker deploy. The runtime now opens a **request-scoped
arena at the HTTP request boundary** and allocates heap struct instances with
`v_zalloc` instead of raw `calloc`: every `json.Value` used to be 144 bytes outside
the arena, which made a 180 s soak grow 398%. A second **connection-level scope** then
covered `TcpConn` and friends, which are built after `accept()` and leaked ~100 bytes
per new connection (only visible on Linux: +27% over 1,800 s). Today: Linux 1,800 s /
12,000 requests 7.9 → 7.9 MiB (0.00%), Windows 1,200 s / 24,000 requests −24%
(numbers and the acceptance command in `docs/perf.md`). Before that, v0.5.1 was the
full platform matrix re-run of the self-hosting foundation, v0.5.0 the P4 data and
network close-out (JSON value tree, TCP/UDP, HTTP client and server,
`json`/`maps`/`flag`/`log`/`crypto`/`i18n`, structured logging with request IDs and
the `panic` builtin), v0.4.0 the self-hosting loop plus build cache, v0.3.1 the
prerequisites (multiple return values, default/variadic parameters, allocator
abstraction) and batch D the language core (sum types, generics, `$if T is`,
function values and closures). The interpreter is still
tree-walking: read source → lex → recursive-descent AST → walk and evaluate.
The C backend reuses the same AST directly.

The command-line entry point is `vlang`, and the version has a single source in
`vlib/compiler/version.py`:

```sh
./vlang.sh -v          # vlang 0.6.0
./vlang.sh examples/basics/hello.v
```

On Windows use `vlang.cmd -v` or `pwsh -File vlang.ps1 -v`.

The interpreter binary uses only five system calls — `write / read / open / close /
exit` — with no `printf`, no `malloc`, and no `crt0`. Its entry point is `_start`,
linked directly with `ld`.

> The project is named **vlang**. Interpreter artifacts keep the historical
> filenames `bin/v001` / `bin/v001.exe` / `bin/v001-bsd`; these are build-artifact
> names, not the project name. Renaming is tracked separately.

## Design Principle: One Policy Principle

V emphasizes that there is only one way of doing things. vlang calls this the
**One Policy Principle** and enforces it with three hard constraints:

- **One semantics**: the shared subset must produce identical results in the
  interpreter, the default C/TCC backend, legacy assembly AOT, and `vgen`.
  Experimental features must be explicitly marked **`c-only`**, and the other
  backends must report them as unsupported. A feature may join the shared subset
  only after it matures; silent divergence is not allowed.
- **One spelling**: documentation records only the implemented, recommended form
  of an operation. It does not list "equivalent but different" alternatives side
  by side.
- **One baseline**: a change to shared semantics must be implemented in all four
  backends and pass the same regression suite. A `c-only` feature must have its
  own tests and capability matrix, and must gain the full regression suite when it
  is promoted.

## Build

```sh
./build.sh            # requires only as + ld
# or
make                  # equivalent; also provides make test / make run / make tokens
```

Artifact: `bin/v001` (a roughly 50 KB static ELF with the historical artifact
name) — this is the **interpreter**, which needs a `.v` source file at run time.

Windows no longer depends on a Linux cross-build. The interpreter can be
bootstrapped locally with the w64devkit `as.exe` / `ld.exe` already installed
under `third/`:

```powershell
pwsh -NoProfile -File build_win.ps1
pwsh -NoProfile -File build_win.ps1 -Out bin\v001.exe -NoSmoke
```

The script filters the `.note.GNU-stack` directives that `as` rejects, assembles
the ten freestanding modules with `--64`, links them with `ld -m i386pep`, and
injects the KERNEL32 import table through `vlib/compiler/pewrap.py`. A smoke
check runs `examples/basics/hello.v`; `-KeepRaw` keeps the pre-injection
`bin/obj/v001.raw.exe` for link debugging. It requires Python and a prior
`python scripts\setup_tools.py`.

## C Seed Bootstrap (no Python)

`bootstrap/stage1.c` is the committed C output of `selfhost/codegen.v`. With any
C compiler on the machine, it builds `bin/vlang` all the way without touching
Python:

```sh
make bootstrap          # or ./build_selfhost.sh
make bootstrap-check    # seed self-check only, no bin/vlang
make bootstrap-release  # release build: prefers gcc, -O2 for seed and compiler
```

```powershell
pwsh -NoProfile -File build_selfhost.ps1
pwsh -NoProfile -File build_selfhost.ps1 -Check
pwsh -NoProfile -File build_selfhost.ps1 -Release   # 3.5 MB binary, ~1.5x faster compile
```

Three steps: seed C → `bin/vlang-stage1` → it compiles itself into `bin/vlang`.
Every step compares the regenerated C against the seed byte for byte, so a stale
seed (changed `selfhost/` without regenerating) fails loudly. CI recomputes the
same C with `vtcc.py --no-opt` as a drift guard.

The seed also carries the checker: `selfhost/vsem` (the V port of `sem.py`) runs
inside `selfhost/codegen.v`, so the bootstrapped compiler reports
`vc: error: sem: ...` for `x int = 'abc'`, unknown functions, private fields,
mismatched generic arguments and the like.
`make test-sem` diffs it against `sem.py` over the corpus (331 files: 213 accept /
116 reject / 0 unsupported / 2 same-verdict-different-first-error / 95 skipped,
zero false rejections). With `--check-pos` it also compares `line:col`: 115 of the
116 rejections match position-for-position, 1 is a known quirk on the Python side.

The bootstrapped compiler also has its own middle end and cache: `-O`/`--opt` turns on
constant folding (off by default; the seed and every fixed-point comparison run the
default path), and the content-addressed build cache is on by default (`--no-cache`,
`--cache-dir`, `--cache-stats`, `--cache-clear`, root `<repo>/.cache/build`). Folding
saves only a fraction of a percent on the compiler itself (569 bytes of C), so do not
expect `-O` to shrink binaries; the cache pays off when recompiling the same large file.

For shipping binaries, change the C compiler's optimization: `--release`
(= `--cc gcc --cc-opt -O2`) or `--cc-opt -O1/-O2/-O3/-Os` on its own. Same `fib(32)`:
tcc 24,576 B / 409 ms versus gcc `-O2` 96,334 B / 25.6 ms — **16x faster, 3.9x larger**;
`make bench-selfhost` reruns the whole matrix. Keep tcc for the edit loop (3x faster
builds, smaller output) and reach for `--release` when shipping.
Boundaries and regeneration commands:
[`bootstrap/README.md`](bootstrap/README.md).

## Toolchain Setup (new machine)

`third/` holds the local toolchains and is excluded by `.gitignore`, so a fresh
clone contains only source. `scripts/setup_tools.py` downloads missing tools
into `third/` at pinned versions with SHA-256 verification:

```sh
python3 scripts/setup_tools.py --check   # check only, no network access
python3 scripts/setup_tools.py           # install whatever is missing
python3 scripts/setup_tools.py --force   # reinstall everything
```

On Windows use `python scripts\setup_tools.py` with the same options; on
Linux/macOS, `make tools` / `make tools-check` are equivalent. What gets installed:

- Windows: TinyCC 0.9.27 win64 into `third\tcc`; w64devkit GCC 15.2 from
  pygcc 0.1.2 into `third\pygcc`.
- Linux: when `tcc` is absent from `PATH`, TinyCC 0.9.27 is built from source
  into `third/tcc`, where `third/tcc/tcc` is a wrapper that forwards to
  `third/tcc/bin/tcc`; GCC is the system `gcc`, and the script reports if it is
  missing.

Useful options: `--tcc-only`, `--gcc-only`, `--prefix`, `--jobs`, `--tcc-url`,
`--tcc-src-url`. Downloads try Savannah's official host, a mirror, and a
fallback in order; if none is reachable, point the URL options at your own
mirror. TinyCC is LGPL 2.1; this repository does not redistribute its binaries.

## CI

`.github/workflows/ci.yml` runs `scripts/ci_linux.sh` on Ubuntu 22.04 with two
matrix entries, `tcc` and `gcc`. `.gitee/workflows/ci.yml` is an independent Gitee
Go pipeline with two stages, GCC 8.4 and TCC 0.9.27; TCC is built from source
(with `bcheck` skipped on modern glibc). The script builds the interpreter, runs
the shared language and platform regressions, `test-tcc`, `test-ir`, C-only and
module regressions, and verifies that the benchmark scripts can be imported.
Reproduce locally with `CC_KIND=tcc bash scripts/ci_linux.sh`.

## Compiling Executables (default: C/TCC)

The new default compilation entry point is `vcc`. It reuses the `vc.py`
lexer/parser front end, has `vtcc.py` emit C99, and hands the result to
**TinyCC** by default. TCC starts fast and has few dependencies, which makes it
well suited to day-to-day development. `--release` prefers clang/gcc `-O2` for
an optimized build; on Windows it automatically uses the w64devkit GCC 15.2
unpacked under `third/pygcc`. The generated C pulls in the runtime with
`#include "funcs.c"`, and `funcs.c` includes `crt/messages.h`, which contains only
the `VMSG_*` texts. `vtcc.py -o` copies both `funcs.c` and `messages.h` into the
output directory.

Before C generation there is a default-on **IR optimization** layer
(`vlib/compiler/viropt.py`): expressions are lowered to three-address IR for
constant folding, and the statement layer performs constant propagation, constant
condition elimination, and unreachable-code removal. Disable it with `--no-opt`
and inspect it with `--stats`; `vcc --verbose` forwards `--stats` automatically.

A **build cache** is on by default as well (`vlib/compiler/vcache.py`). The key
covers the compiler sources, the message catalog, the C runtime, the entry file
bytes and path spelling, the working directory, the build flags and the resolved
C compiler. Each entry also records the files the build read plus their directory
listings, and a hit is served only when every one of them still hashes the same,
so editing a module, adding a file to a module directory or deleting a module all
invalidate it. `vcc` caches the executable, `vtcc` caches the generated C, and
warnings are stored and replayed with the artifact. Measured on Windows TCC
0.9.27: `hello` 162 → 67 ms, `selfhost/codegen.v` 879 → 97 ms. Turn it off with
`--no-cache` or `VLANG_NO_CACHE=1`, relocate it with `VLANG_CACHE_DIR`; see
[docs/build-cache.md](docs/build-cache.md).

```sh
# Linux / macOS / WSL
./vcc.sh examples/basics/hello.v                      # default TCC, output bin/hello
./vcc.sh examples/basics/fib.v -o bin/fib --release   # optimized, prefers clang/gcc
./vcc.sh examples/basics/hello.v --asm -o bin/hello-asm  # fall back to zero-libc assembly AOT
```

```powershell
# Windows
.\vcc.cmd examples\hello.v -o bin\hello.exe
.\vcc.ps1 examples\fib.v -Out bin\fib.exe -Release
```

TCC lookup: on Windows, `third\tcc\tcc.exe` is preferred, then the `TCC`
environment variable or `PATH`; on Linux, use `TCC=/path/to/tcc` or `PATH`.
`--release` searches clang → gcc → cc in that order, and on Windows also checks
the GCC inside `third\pygcc` / `third\w64devkit`. If none is found it falls back
to TCC `-O2` and warns, because TCC's optimization capability is limited.
Measured on Windows with `fib(32)`: TCC `-O0` takes about 1257 ms, while
w64devkit GCC 15.2 `-O2` takes about 95 ms (about 14× faster), with a 46 KB
artifact. See [docs/tcc-backend.md](docs/tcc-backend.md) for compilation details
and the verification matrix.

## C-only Language Stage (since v0.2.1)

The language core is currently implemented first in the C/TCC backend as the
reference implementation; the interpreter, legacy assembly AOT, and `vgen` are
temporarily frozen. What follows is the minimum type layer and container set as
of 0.2.1; sum types, generics, `$if T is`, function values and closures, multiple
return values and default/variadic parameters landed later (batches D/E) — the
full matrix lives in [docs/status.md](docs/status.md).

- `vlib/compiler/sem.py`: scope symbol tables, function signatures, struct
  fields, duplicate declarations, call argument counts, `if`/`for` condition bool
  checks, and array/map index and assignment type checks.
- Typed declarations: `mut m map[string]int`, `mut xs []int`, and struct fields
  of type `map[K]V` / `[]T`.
- `map`: literals, `m[k]` reads and writes, `.len`, `k in m`; keys may be string,
  integer, or bool.
- Array literals: typed initialization with `[]T{}` / `[]T{1, 2}`, and fixed-length
  arrays with `[N]T{}` / `[N]T{...}`. `<<` appends one element to a dynamic array
  (the root variable must be mutable; fixed arrays are rejected), and is a left
  shift for integers; `>>` is a right shift. Fixed-array length and element type
  are checked at compile time.
- Sorting: `.sort()` sorts in place, `.sorted()` returns a new array; elements are
  limited to numeric types, `string`, and `bool`.
- String interpolation: `'hello $name'`, `'$p.x'`, `'${expr}'`; a literal `$` is
  written `\$`. `$name` may be followed by a field chain, and `${}` may contain a
  complete expression (including nested braces and quotes). The interpolation
  result is `string`; non-string values go through automatic `.str()`.
- Raw strings: `r'...'` / `r"..."` do not process escapes such as `\n` and do not
  interpolate `$`; the contents are kept verbatim.
- `defer`: allowed only at the top level of a function body, either as
  `defer { ... }` or as a single statement. Defers run in last-in-first-out order
  before the function returns, and the return expression is evaluated before the
  defers run. `return`/`break`/`continue` are forbidden inside a defer, and a defer
  in a nested block is an error.
- `assert cond` / `assert cond, 'message'`: the condition must be `bool` and the
  message must be `string`. On failure it prints
  `vlang: assert failed[: message]` and exits with status 2.
- Optionals: `?T` / `!T` may be used in return types, function/method parameters,
  struct fields, local variables, and container elements. `return error('msg')`
  constructs a failure, and `expr?` / `expr!` propagate it to the caller.
  `expr or { ... }` supports a single expression, multiple statements, and an
  `err` binding; `or { return ... }` can return early from the enclosing
  function. Optional parameters and fields accept a value of the same base type
  and wrap it automatically, but reads still need `or` / `?` to unwrap. None is
  represented by the empty error string in the zero value.
- String methods: `.contains()`, `.starts_with()`, `.ends_with()`, `.to_upper()`,
  `.to_lower()`, `.trim_space()`, `.replace()`, `.repeat()`, `.split()`,
  `.substr()`, `.index()`; argument count and types are checked at compile time,
  and runtime processing is byte-based.
- Module system: a `.v` file may declare `module foo` and import another module
  with `import foo` / `import foo as alias`. Only top-level `pub fn`, `pub struct`,
  `pub const`, `pub type`, and `pub enum` are visible across modules. Lookup order
  is the bundled standard library `vlib/<module>`, the current directory
  `<cwd>/<module>`, and the project root `<project>/<module>`; the entry directory
  and `modules/<module>` remain compatibility fallbacks. Dotted module names such
  as `foo.bar` are supported (default alias `bar`). The nearest ancestor directory
  containing `v.mod` is the project root;
  when `v.mod` exists, the main module aggregates every `.v` file in the root
  directory. Circular imports, missing/empty modules, mixed module names in one
  directory, duplicate aliases, and duplicate declarations are reported during
  loading. Names inside a module are qualified as `foo.name`, and C identifiers
  replace `.` with `__`.
- C FFI: `#include <math.h>` / `#include "foo.h"` are aggregated across modules
  and de-duplicated. `fn C.sqrt(x f64) f64` is a body-less declaration; the C
  backend emits an `extern` prototype and a `Value` wrapper. Parameters/results
  may be `int/i8..u64/f32/f64/bool/string/voidptr`, and `void` is allowed as a
  result type. Strings map to `const char*` and a null result becomes the empty
  string. Linux/macOS link with `-lm`; variadics, callbacks, and C structs by
  value are not supported yet.
- Bundled `vlib`: `math` (`pi/abs/min/max/sqrt/pow/floor/ceil`), `os`
  (`args/getenv/exit/temp_dir/read_file/write_file`, `exists/is_dir/is_file/
  mkdir/mkdir_all/rmdir/rm/rename/ls/getwd`, `join_path/dir/base/ext`), `strings`
  (`repeat/join/contains/trim_space/split/replace`, and more, plus `Builder`),
  `arrays` (`sum/min/max/contains/index_of/reverse`, `[]int`; `sorted_strings/
  sorted_ints` return sorted copies), `runtime` (`alloc/use_arena/
  use_threadsafe_alloc` and friends), `sync` (`Mutex/Cond/WaitGroup/Counter`) and
  `thread` (`spawn(fn ())/join/id/sleep`). `vlib/<module>` wins over
  the current directory, so a local module with the same name must be renamed.
  Concurrency semantics and the platform caveats live in `docs/threads.md`:
  `Counter` is mutex-backed, `Cond.wait` may wake spuriously, and
  `runtime.use_threadsafe_alloc()` must run before the first `spawn`.
- Declarations: `const NAME = expr` / `const ( A = 1 B = 2 )` creates read-only
  global constants whose type is inferred from the expression. Literals,
  arrays/maps, struct literals, enum members, and other constants may participate
  in arithmetic, comparison, logic, string concatenation, and built-in
  conversions; calling user functions or referencing ordinary variables is not
  allowed. Constant dependencies are initialized in topological order, with
  cycle detection. `type Name = Existing` is a transparent alias that may point
  to a scalar, struct, enum, container, or another alias, with nested containers
  and alias chains supported; an alias must be declared before use.
  `enum Name { a, b = 5, c }` members increment from 0 by default and may have
  explicit integer values. The runtime tag range is `200 + enum_id`; printing,
  `str()`, container elements, and numeric map keys all show the member name.
  The zero value is the first member, and only same-type enum comparisons are
  allowed — arithmetic is not.
- Slices: `a[start..end]`, `a[..end]`, `a[start..]`; both strings and arrays
  return copies.
- `for-in`: `for x in arr`, `for i, x in arr`, `for k in m`, `for k, v in m`,
  and `for c in 'abc'`.
- Struct methods: `fn (p S) name(...)` value receiver, `fn (mut p S) name(...)`
  mutates the original struct, and `fn (p &S) name(...)` pointer receiver (does
  not copy the receiver and may modify the shared struct). Supports
  `p.name(args)`, chained calls, and receivers that are fields, array elements,
  or map values. Method visibility is checked per module: a non-`pub` method is
  callable only inside its module, and a cross-module call reports
  `private to module`. A method value `f := p.name` creates a callable value
  bound to its receiver: a value receiver is copied at bind time, while an `&S`
  receiver shares the original object. Calling `f(args)` checks arguments and
  return types against the method signature, and `println(f)` prints `<fn>`.
  Taking a method value from a `mut` receiver is an error, which prevents a fake
  binding that cannot reflect mutations; an `&S` method value also requires the
  root receiver to be mutable. Overloads with the same name but
  different signatures are still unimplemented; automatic `str/new/del` may be
  overridden by an explicit method with the same name.
- Struct comparison: `==`, `!=`, `<`, `<=`, `>`, `>=` are rejected at compile
  time (`struct ... does not support ... comparison`); compare fields explicitly.
- Struct declarations reject duplicate struct and field names; duplicate fields
  in a struct literal are a semantic error instead of silently overwriting.
- Struct field modifiers: fields are private and immutable by default; `mut:`
  declares private mutable fields, `pub:` declares public read-only fields, and
  `pub mut:` declares public mutable fields. The inline forms `mut b int`,
  `pub c int`, and `pub mut d int` are also accepted. A module may read and write
  its own private fields; cross-module reads of private fields report
  `field ... is private to module ...`, writes to `pub` fields report
  `cannot assign to immutable field ...`, and `pub mut` fields are writable.
  Struct literals may initialize any field by name; only assignment is subject
  to the mutability check. `__global` fields are not implemented.
- Struct embedding: a bare type name on its own line (such as `Person`) is an
  anonymous field, stored as an ordinary field named `Person`. When `User` has
  no direct `name`, `u.name` recurses into the embedded field and becomes
  `u.Person.name`. Embedded fields obey the same visibility and mutability
  rules, and a literal still writes `Person: Person{...}` rather than
  flattening `name:` into the outer literal. Method promotion supports value,
  `mut`, and `&S` receivers: `u.label()` finds `Person.label()` through the
  embedded path, and `mut`/`&S` promotion requires both the root variable and
  the path fields to be mutable. `&T` embedding, embedding cycles, and
  embedding a non-struct type are rejected during parsing or semantic
  analysis; an ordinary recursive value field such as `next Node` remains
  supported and is not treated as embedding.
- Interfaces: `interface Speaker { speak() string }` declares a method set, and
  `mut s Speaker = Dog{}` assigns a struct that implements it (explicit
  `s Speaker = Dog{}`, parameters, and return values are also supported). The
  concrete methods must use value receivers (no `mut` / `&S`) and must match
  name, parameter types, and return type exactly. Interface calls dispatch on
  the runtime struct tag in generated C; missing implementations and
  uninitialized interface values are compile errors. First-stage limits:
  interface methods cannot use `mut` receivers; interfaces are not yet allowed
  as the static type of struct fields, array elements, or map values; there is
  no cast from an interface back to a concrete type.
- Sum types: `type Expr = Num | Add` declares members (structs, enums, or builtin
  scalars). Construction is explicit (`Expr(Num{7})`); assignment, arguments,
  returns, struct fields, and containers accept the bare member (`e = Num{9}`).
  `is` yields `bool`; `as` is checked at run time and exits with a non-zero code
  when the value holds another member. `match` branches name the member and narrow
  automatically, so an exhaustive match may omit `else`; a missing member is a
  compile error (`match: sum type ... is not exhaustive`). Modules export sums with
  `pub type`, and callers write qualified patterns such as `shapes.Circle`.
  Limits: members cannot be `?T`/`!T`/`&T`/`[]T`/`map`/fixed arrays; narrowing only
  applies to a bare variable subject (`t.first is Num` works, `t.first.v` inside the
  branch does not); sum values print as a single-line `Name(...)`, unlike the
  multi-line official format, so conformance cases only compare decisions.
- Generic functions: `fn max_of[T](a T, b T) T` declares a type parameter (the
  legacy `fn max_of<T>` spelling is also accepted); calls either omit the type
  argument and let inference fill it (`max_of(3, 7)`) or spell it out
  (`max_of[int](10, 2)` / `max_of<int>(10, 2)`). Unification walks the parameter
  order and matches bare `T`, `?T`/`!T`, `[]T`, `[N]T`, and `map[K]V`. Each
  `(function, type argument)` pair compiles exactly one specialised copy named
  through `mangle_instance` (`max_of__int`, `first_or__arr_string`), so generic
  calling generic, `?T` returns, and string interpolation all work. `pub fn`
  generics are usable across modules.
- Generic structs: `struct Pair[T] { a T b T }`, annotated and constructed as
  `Pair[int]` / `Pair[int]{a: 1, b: 2}` (positional `Pair[int]{1, 2}` and zero
  value `Pair[int]{}` also work); **only the square-bracket form is parsed**.
  Monomorphisation is shared with generic functions: each `(base, targs)` pair
  becomes an ordinary concrete struct named through `mangle_instance`
  (`Pair__int`, `Box__Pair__string`) and is generated once. Generic methods
  `fn (mut s Stack[T]) push(v T)` are expanded with the instance and work with
  `[]T` fields, `map[K]V` values, nested generics, return types, and cross-module
  `pub struct`. Limits: a struct prints as a single line
  `Pair[int]{a: 1}` (official V uses multiple lines); a generic body cannot
  zero-initialise a type parameter (`mut x T`).
- Generic constraints use the official compile-time dispatch form: V 0.5.2
  removed `[T: X]`, so constraints are written
  `$if T is Type { ... } $else $if ... { ... } $else { ... }`. Monomorphisation
  keeps exactly one branch per instantiation and drops the rest, so an
  unselected branch may use operators or methods that only make sense for that
  type (`add_twice[T]` concatenates strings in one branch and adds integers in
  another). Builtin and composite types, struct/enum names, and interface
  implementation (`$if T is Shape`) all match; the form also works inside
  generic-struct methods and across modules (a module-local `$if T is Point` is
  qualified to `kit.Point`).
- Function values and closures: a function type is written `fn (int) int`
  (`fn ()` when it returns nothing) and may be used as a parameter, return type,
  struct field, array element, or `type IntFn = fn () int` alias. A named
  function is a value (`f := add`, cross-module `f := shapes.double`) and call
  through it as `f(2, 3)`; any expression can be the callee (`fns[0](x)`,
  `h.op(x)`). Anonymous functions (`fn (x int) int { return x * x }`) can be
  declared, passed, or called immediately; closures take an explicit capture
  list `fn [base] (x int) int { ... }` and capture **by value snapshot** (mutating
  the original afterwards does not affect the closure), including returned and
  nested closures. `println(f)` prints `fn (int, int) int` like official V.
  Limits: captured structs are shallow-copied; capture environments are never
  freed; an implicit capture list (no `[...]`) and `fn`-typed zero-value
  declarations are subset supersets (official V rejects them).
- Multiple return values: a function may declare several result types
  (`fn divmod(a int, b int) (int, int)`), return them with `return a / b, a % b`,
  and receive them with `q, r := divmod(7, 2)`; existing variables are reassigned
  with `q, r = divmod(9, 4)` and an unneeded slot is written `_`. The C/TCC
  backend passes them as out-parameters (`Value *r0, ...`), so `defer` and
  multi-return coexist (results are evaluated first, defers run, then the
  out-parameters are written). Limits: methods and generic functions do not
  support multi-return yet; a multi-return function cannot be used as a value;
  `main` cannot return multiple values.
- Default and variadic parameters: `fn greet(name string, greeting string = 'hi')`
  omits trailing arguments, and a default may be a constant or a constant
  expression; `fn sum(prefix string, xs ...int)` makes `xs` a plain `[]int`
  inside the body, called as `sum('a', 1, 2)` or with an existing array as
  `sum('a', nums...)`. Methods work the same way
  (`fn (mut c Counter) add(delta int = 1)`). Limits: defaults must come last and
  may not refer to other parameters; generic functions/methods, `fn C.*`,
  interface methods and function literals are rejected; a function with defaults
  or a variadic tail cannot be used as a value; the legacy AOT path reports
  `msg_aot_params`.
- Diagnostic spans: syntax and semantic errors are uniformly printed as
  `file:line:col: vc: error: ...`; module-loading errors fall back to the entry
  file. Unused local variables and unused imports produce
  `file:line:col: vc: warning: ...` during `--check` and normal compilation.
  Function parameters, method receivers, and the `err` of an `or` block are not
  warned about.
- Automatic struct methods: every `struct` gets `.str()`, `.new()`, and `.del()`
  without declaring them; an explicit method with the same name wins. `.str()`
  applies automatically wherever a string is required: struct arguments to
  `println/print/eprintln`, `str(p)` / `string(p)`, `+` with a string operand,
  function/method arguments declared as `string`, a `return` of `string`, and
  assignments into string variables, fields, array elements, map keys, or map
  values (including `string` fields of a struct literal). Key lookup and `in` on
  `map[string]V`, `.push()` on `[]string`, and the string arguments of
  `read_file`/`write_file`/`append_file` also convert to the target type. Output
  is `S{field: value, ...}`, and nested structs prefer their explicit `str()`.
  Containers inside arrays, maps, and struct fields are formatted recursively
  through a runtime `sid → formatter` dispatch table, for example
  `[P:Ann, S{...}]` and `{k: P:Ann}`. Map output uses a stable key order (numeric
  keys numerically, other keys by their string representation), and `for-in`
  uses the same key order. Implicit conversion uses only an explicit `str()` with
  a value receiver, no parameters, and a `string` return; other signatures fall
  back to the automatic helper. Converting the struct itself inside an explicit
  `str()` also forces the automatic helper to avoid recursion. `.new()` calls an
  explicit method if present; otherwise it creates an instance whose fields are
  all zero values. `.del()` requires a `mut` receiver and resets fields to zero
  values; it does not free underlying C allocations or recursively clean nested
  objects. `.new()` and `.del()` are never triggered implicitly.

```v
mut m := {'a': 1, 'b': 2}
m['c'] = 3
m.delete('b')
println(m.keys())      // [a, c]
println(m.values())    // [1, 3]

mut a := []int{}
a << 3
a << 1
a.sort()
b := a.sorted()

mut fixed := [3]int{}
fixed[1] = 7
println(1 << 3)

s := a[0..2]
for i, x in s {
	println(i)
	println(x)
}

name := 'world'
println('hello $name')
println('sum=${3 + 4}')
println('  pad  '.trim_space().to_upper())

interface Speaker {
	speak() string
}

struct Dog {
	name string
}

fn (d Dog) speak() string {
	return d.name
}

mut s Speaker = Dog{name: 'dog'}
println(s.speak())      // dog
```

Semantic conventions are documented in [docs/status.md](docs/status.md): slices
are copies; `println` / `str` output for maps, `for-in` traversal, and
`keys()` / `values()` all use the same stable key order, but a map should still
not be modified during traversal. A missing map key returns the zero value of the
value type first written to that map.

A minimal module project lives in `examples/multi_file/`:

```v
// main.v
module main
import greet
import shapes

fn main() {
	println(greet.hello("V"))
	s := shapes.Rect{ w: 3, h: 4 }
	println(s.area())
}
```

```sh
./vcc.sh examples/multi_file/main.v -o bin/modules-demo
./bin/modules-demo
# hello, V
# 12
```

The default alias for `import foo.bar` is the last segment, `bar`; calls are
written `bar.fn()`. Only imported aliases resolve `alias.member(` as a module
call, so an ordinary `obj.method()` is not hijacked. Module functions, struct
literals, qualified types (`[]foo.Point`), struct methods, automatic `.str()`,
`foo.CONST`, `foo.Type`, and `foo.Color.member` are all usable across modules.
At present `pub` controls cross-module functions, structs, interfaces, constants,
type aliases, and enums; fields and methods remain visible with the struct. Module
directories sit directly under the project root (in the example `greet/` and
`shapes/` are siblings of `v.mod`), with no extra `modules/` layer. `v.mod`
dependency fields, incremental compilation, and forward references to aliases
are not implemented yet.

## Platform Support

| Platform | Interpreter | Default C/TCC | Legacy assembly AOT | Status |
|----------|-------------|---------------|---------------------|--------|
| Linux x86_64 | `bin/v001` static ELF | `bin/hello` (TCC) | `bin/hello-asm` static ELF | Full build and 182 regressions; C backend 23/23; IR 7/7; C-only 272/272; modules 83/83; `make test` green (TCC 0.9.28rc and gcc 13.3) |
| FreeBSD / OpenBSD / NetBSD x86_64 | `bin/v001-bsd` static ELF | Not tested | `bin/hello-bsd` static ELF | Assembly AOT cross-link passes; not run on real BSD |
| macOS x86_64 | Experimental Mach-O | Not tested | Experimental Mach-O | Text conversion and scripts are in place; not tested on macOS |
| Windows x86_64 | `bin/v001.exe` PE32+ | `bin\hello.exe` (TCC 0.9.27; release uses w64devkit GCC 15.2) | Not supported | Interpreter 20/20, features 11/11, C backend 23/23 (TCC and GCC), IR 7/7, C-only 272/272, modules 83/83 (TCC and GCC), conformance 19/19 |

BSD uses ELF and the SysV calling convention; its differences from Linux are
concentrated in syscall numbers, `open` flags, and error-return conventions.
macOS additionally involves Mach-O segment names, the entry symbol, and linker
arguments. See [docs/platforms.md](docs/platforms.md) for the detailed matrix,
build commands, and unverified items.

## Windows Interpreter

The same lexer/parser/evaluator code can also be compiled into a native
`v001.exe`: `ld -m i386pep` produces a PE directly, and `pewrap.py` adds an import
table containing only 8 KERNEL32 functions.

```sh
./build_win.sh                 # cross-build on Linux/WSL
# artifact bin/v001.exe, about 42 KB, no CRT and no libc
bin\v001.exe examples\hello.v
```

Run the full regression suite on Windows:

```powershell
pwsh -File tests\run_win_tests.ps1     # 20/20
pwsh -File tests\run_win_feature_tests.ps1  # 11/11
```

## Running

```sh
./bin/v001 examples/basics/hello.v
./bin/v001 examples/basics/fib.v
./bin/v001 examples/basics/hello.v --tokens   # print the token stream
./bin/v001 examples/basics/hello.v --ast      # print the postfix AST trace (milestone 3 baseline)
```

Exit codes: `0` for normal completion; `2` for a runtime or syntax error
(diagnostics go to stderr); a user `exit(n)` returns `n` unchanged.

## Legacy: Zero-libc Assembly AOT (`vcc-asm.sh`)

This is the retained path outside the default C backend.
`vlib/compiler/vcc-asm.sh <src.v> <out>` calls `vlib/compiler/vc.py` to lower the
source to GAS assembly, then links with `as` + `ld` against
`vlib/compiler/rt_posix.inc` (configured by `rt_linux.s` / `rt_bsd.s` /
`rt_darwin.s`) and `data.s` (the hand-written, libc-free runtime), producing a
static executable that uses system calls only. BSD/macOS select a target with
`V001_TARGET`:

```sh
V001_TARGET=bsd vlib/compiler/vcc-asm.sh examples/basics/hello.v bin/hello-bsd
# macOS requires ./build_macos.sh on a real macOS machine first
```

```sh
vlib/compiler/vcc-asm.sh examples/basics/fib.v bin/fib
./bin/fib              # fib(0)..fib(10), no source file and no interpreter needed
ldd bin/fib            # not a dynamic executable
```

This path preserves the project's "zero dependencies, tiny artifact" character;
new features and full-stack libraries should go through the C backend first.

AOT coverage is essentially the same as the interpreter: functions (up to 3
parameters), recursion, `mut` immutability checks, `if/else`, `for`,
`break/continue`, `println/print/str/exit`, string concatenation and comparison,
`.len`, dynamic arrays, structs (static layout, field reads/writes, nesting), and
`write_file/append_file`. There are three main differences:

- An immutable variable reports `cannot assign to immutable variable` at
  **compile time**;
- Runtime type errors are uniformly reported as `type mismatch` (the interpreter
  distinguishes cases such as `condition must be bool`).
- `sdump()` exists only in the interpreter; AOT does not generate a schema table.
  Struct field offsets are computed at compile time.

Implementation notes: `vlib/compiler/vc.py` is a build tool (Python 3; it only
generates `.s` and does not participate at run time). Generated code uses a
`(tag,data)` value model, a 2048-byte stack frame per function (64 local slots +
64 temporary slots), `rdi/rsi`, `rdx/rcx`, and `r8/r9` register pairs for function
arguments, and `rax/rdx` for return values.

## C Backend Implementation Notes

`vtcc.py` does not write another parser: it consumes `vc.py`'s `lex()` /
`Parser` directly and lowers the same AST to single-file C99. The runtime uses
`Value { tag; union { i; f; p } }`, `Arr`, `char*`, and `S_<id>` structs.
`println/print/eprintln` pass a `Value[]` array on Windows, avoiding the x64
struct-varargs gap in TinyCC 0.9.27.

Backend-level entry points are still available for debugging generated code:

```sh
TCC=/path/to/tcc vlib/compiler/vcc_tcc.sh examples/basics/hello.v bin/hello-tcc
python3 vlib/compiler/vtcc.py examples/basics/hello.v -o bin/hello.c   # emit C only
python3 vlib/compiler/vtcc.py bin/opt-demo.v -o bin/opt-demo.c --stats    # IR statistics
python3 vlib/compiler/vtcc.py bin/opt-demo.v -o bin/opt-demo.c --no-opt   # disable IR
```

```powershell
$env:TCC = 'D:\vlang\third\tcc\tcc.exe'
.\vlib\compiler\vcc_tcc.ps1 examples\hello.v bin\hello-tcc.exe
```

Verification: Linux TinyCC 0.9.28rc, Windows TinyCC 0.9.27, Linux gcc 13.3, and
Windows w64devkit GCC 15.2 each pass 23/23; the Windows interpreter passes 20/20
and features 11/11; IR optimization passes 7/7 (Linux and Windows, TCC/GCC);
C-only 310 passed with 4 skipped (Windows TCC and GCC agree; the skips are a missing sqlite3 library and dropped inbound UDP, each case self-reports `SKIP:`; the `net` group was rerun against a LAN address via `VLANG_TEST_HOST`) and modules 83/83 are green
on all four toolchains;
`make test-lexer` diffs the V rewrite of the lexer (`selfhost/lex.v`) against
the Python one token by token over all 445 `.v` files (445/445);
`make test-ast` diffs the V rewrite of the parser (`selfhost/parse.v`) against
`tests/dump_ast.py` over the same corpus: 420 files match line by line and the
25 diagnostic fixtures are rejected by both sides; `make test-cgen` diffs the V
rewrite of the C generator (`selfhost/codegen.v`) against `vtcc.py --no-opt`
byte by byte: 209 files match, 0 differ, and no construct is reported as
unsupported any more, so the V generator also produces its own C source
unchanged. `make test-selfhost` goes one level higher: Python bootstraps stage1,
stage1 emits stage2 (built into `bin/vlang`), stage2 emits stage3, and all three
C sources are byte-identical (fixed point, verified 2026-12-10); `bin/vlang`
then reproduces `vtcc.py --no-opt` on all 202 corpus successes, and the
`hello`/`fib` executables it builds print exactly the same output.
That bootstrapped compiler is a usable compiler in its own right:
`bin/vlang hello.v` builds an executable in one step (`-o`, `-c`, `-k`, `--cc`;
same binary size as the `vcc.py` path), and `make test-compile` guards its
command-line contract with 19 checks.
`make test-size` records the `hello`/`fib` binary sizes in
`tests/size_baseline.json` (Windows TCC: 22,016 / 25,600 bytes) and fails when a
build grows more than 2% over that baseline or above a hard cap.
Official
conformance is 19/19 (live diff on Windows, golden-only on Linux); Linux AOT is
25/25 and base `make test` is green on both platforms. C/TCC,
`sem`, `modules`, `viropt`, and the Legacy AOT share `vlib/compiler/front.py`; the
assembly interpreter and `vgen` remain frozen on the common subset. See
[docs/tcc-backend.md](docs/tcc-backend.md) for limitations (no GC, modules only
in the first C/TCC version, no same-name overloads, interface methods use value
receivers only, method values only on non-`mut` receivers, no struct `==`
comparison) and P2 alignment.

## Supported Syntax (Minimal Usable Subset of V)

| Category | Form |
|----------|------|
| Functions | `fn name(a int, b int) int { ... }` (parameter/return types are compatibility syntax and are skipped); generics `fn name[T](a T) T { ... }`, called as `name[int](...)` or inferred |
| Generic structs | `struct Pair[T] { a T }`, annotated/constructed as `Pair[int]`, `Pair[int]{a: 1}`, `Pair[int]{}`; methods `fn (p Pair[T]) first() T`; square brackets only |
| Function values and closures | Type `fn (int) int` (parameters/returns/struct fields/array elements/`type IntFn = fn () int`); named function as value `f := add`, any callee `fns[0](x)` / `h.op(x)` / `(fn () int {...})()`; anonymous `fn (x int) int {...}`, `fn ()`; explicit capture `fn [a, b] (x int) int {...}` (by-value snapshot), omitted list is a superset implicit capture |
| Multiple return values | `fn f(a int) (int, string)`, `return 1, "a"`, `x, s := f(1)`, `x, s = f(1)`, `_` discard (C/TCC backend) |
| Generic constraints | Official syntax `$if T is Type { } $else $if ... { } $else { }`; monomorphisation keeps one branch per instantiation (`[T: X]` was removed in V 0.5.2) |
| Declarations | `const NAME = expr`, `const ( A = 1 B = 2 )`; `type Name = Existing`; `enum Name { a, b = 5, c }`, optionally `pub` for cross-module export |
| Variables | `x = expr` (**declared immutable**; reassignment is an error), `mut x = expr` (mutable), `x := expr` (immutable, compatibility form), `mut x := expr` (mutable), `x i8` / `mut x i8` (uninitialized declaration, zero value by type), `x++` / `x--` (mutable variables only) |
| Conditionals | `if cond { } else { }`, V style **without parentheses**; single-statement branches are also accepted |
| Branching | `match x { 1, 2 { } 3...5 { } else { } }`; both statement and expression forms; enum branches may omit `else` but must be exhaustive |
| Loops | `for cond { }` (while form), `for init; cond; post { }` |
| Jumps | `break`, `continue`, `return expr` |
| Built-ins | `println(...)` (space-separated), `print(...)`, `eprintln(s)`, `str(x)`, `exit(code)`, `argc()`, `arg(n)`, `s.len`, conversions `i8()/i16()/i32()/i64()/u8()/u16()/u32()/u64()/f32()/f64()/int()/byte()/rune()/bool()/string()` |
| Operators | `+ - * / %`, `== != < <= > >=`, `&& \|\|` (short-circuit), unary `- !` |
| Literals | Decimal and `0x` hexadecimal integers, `1.5`-style floats, single/double-quoted strings (`\n \t \r \0 \\` escapes), raw strings `r'...'` / `r"..."` |
| Other | `//` line comments |

`+` concatenates when both operands are strings; `==` / `!=` support string
comparison.

## Examples

| File | Demonstrates |
|------|--------------|
| `examples/basics/hello.v` | Minimal program |
| `examples/basics/fib.v` | Recursion, string concatenation, `str()`, `for` |
| `examples/basics/t1.v` | Two-argument function call |
| `examples/basics/t2.v` | String concatenation and `.len` |
| `examples/basics/t3.v` | `for` + `i++` |
| `examples/basics/fizzbuzz.v` | Nested `if/else`, modulo |
| `examples/basics/strings.v` | String comparison, escapes, `.len` |
| `examples/basics/loopctl.v` | `break` / `continue` |
| `examples/basics/decl.v` | `x = 3` immutable declaration, `mut z = 10` mutable with increment |
| `bin/aot/*` | AOT versions of the examples above, runnable without source files |
| `examples/basics/exit42.v` | `exit(42)` process status |
| `examples/features/declarations.v` | `const` groups, `type` aliases, `enum` printing/`str`/`int` and zero values |
| `examples/features/match_basics.v` | `match` statement/expression, multiple values and ranges, exhaustive enum branches |
| `examples/advanced/for_c.v` | Three-clause `for`, `break` / `continue`, nested loops |
| `examples/advanced/multi_index.v` | Multi-dimensional array reads/writes and `a[i][j] = v` |
| `examples/advanced/args.v` | Unified `argc()` / `arg(n)` semantics |
| `examples/advanced/string_ops.v` | String comparison, concatenation, escapes, and `eprintln` |

## Repository Layout

```
vlib/compiler/v001.inc  all constants: token kinds, keywords, node kinds, structure sizes, value tags
vlib/compiler/data.s    .bss global state and four buffers (token / AST / function table / heap)
vlib/compiler/rt.s           common runtime: bump allocator, strings, dynamic arrays, struct objects
vlib/compiler/messages.inc  user-facing diagnostic texts (assembly runtime, AOT vc.py, C-only sem.py/vtcc.py)
vlib/compiler/crt/messages.h VMSG_* diagnostic texts for the C runtime v_die()
vlib/compiler/rt_posix.inc  shared POSIX file/output/exit implementation (reused by Linux, BSD, Darwin)
vlib/compiler/rt_linux.s    Linux configuration: syscall numbers, open flags, test/js error checks
vlib/compiler/rt_bsd.s      BSD configuration: 3/4/5/6/1, 1537/521, jc error checks
vlib/compiler/rt_darwin.s   Darwin configuration: 0x200000x, BSD open flags, jc
vlib/compiler/rt_win.s      Windows platform layer: KERNEL32 wrappers (including CreateFileA/SetFilePointerEx)
vlib/compiler/pewrap.py     injects a KERNEL32 import table into the PE
vlib/compiler/winapi.txt    import function list (order is the .winimp slot order)
vlib/compiler/lexer.s   lexing (lex_all, dump_tokens)
vlib/compiler/parser.s  recursive-descent parser → AST
vlib/compiler/eval.s    evaluator: expressions, statements, calls, stack frames, array/struct/file IO
vlib/compiler/structs.s struct schema table: lookup, field lookup, sdump
vlib/compiler/main.s    shared driver run_source: read file → lex → parse → call main
vlib/compiler/start_linux.s  Linux entry: argv parsing
vlib/compiler/start_bsd.s    BSD entry: reuses start_linux.s startup-stack parsing
vlib/compiler/start_darwin.s macOS entry: Mach-O segment names, `_start`, same argv parsing
vlib/compiler/start_win.s    Windows entry: GetCommandLineA → argv[], --tokens/--ast
vlib/compiler/machofix.py    Mach-O conversion: expand includes, rewrite segment names, remove the GNU-stack note
build_bsd.sh    BSD cross-build (as/ld on Linux are enough)
build_macos.sh  macOS build (requires clang/ld on real macOS)
vlib/compiler/vc.py     legacy AOT code generator (AST → GAS assembly)
vlib/compiler/vcc.py    default compilation driver (TCC/C, --release optimization, --asm fallback)
vlib/compiler/vtcc.py   C99 backend (reuses vc.py's lex/Parser)
vlib/compiler/modules.py module discovery, v.mod, recursive loading, cycle detection, qualified-name resolution and AST merging
vlib/compiler/viropt.py expression three-address IR + statement-level constant propagation/dead branches/unreachable removal
vlib/compiler/vcache.py content-addressed build cache (exe + generated C, import-graph revalidation)
vlib/compiler/crt/funcs.c  C runtime (generated C includes it with `#include "funcs.c"`)
vlib/math/os/strings/arrays  Minimal standard library (FFI, builtins, or pure V)
vlib/runtime/sync/thread  Allocator hooks (arena, thread-safe), locks, threads
vlib/README.md  Standard-library API, constraints, and module checklist
vcc.sh          default POSIX entry, delegates to vlib/compiler/vcc.py
vcc.ps1         default PowerShell entry (-Src/-Out/-Release/-Cc/-Asm/-KeepC/-ShowCommands)
vcc.cmd         default Windows GNU-style entry (-o / --release)
scripts/setup_tools.py toolchain download/install (TCC 0.9.27, pygcc w64devkit GCC 15.2; --check is offline)
third/          local toolchains (not committed): tcc/, pygcc/, w64devkit/
vlib/compiler/vcc-asm.sh legacy AOT build script (.v → standalone ELF)
vlib/compiler/debug/     small tools for locating assembly bugs (dbg1.s, segv.s)
bin/            executables: v001 (historical name, Linux), v001-bsd, v001.exe, vgen, C/AOT artifacts, bin/obj* intermediates
tests/          regression tests, grouped by type:
                language/basics/ (core syntax and success cases), language/diagnostics/ (interpreter diagnostics)
                features/ (arrays/structs/file IO/types), c_only/{arrays,containers,strings,
                declarations,control_flow,methods,diagnostics}/, modules/<case>/, ir/, negative/
examples/       examples grouped by purpose: basics/, features/, advanced/, compiler/,
                multi_file/ is the module project that needs multiple files (v.mod root)
docs/           DESIGN.md, v-basic.md, types.md, platforms.md, i18n.md (message catalog/translations),
                stdlib.md (standard library API and examples)
```

## Bootstrap Progress

- Milestone 1 (language capabilities): completed string indexing `s[i]`,
  `argc()`/`arg(n)`, `read_file(path)`, `chr(n)`, dynamic arrays
  (literal/.len/index/push/index assignment), structs (C layout, named
  initialization, field reads/writes, nesting), file writes
  `write_file`/`append_file`, and Windows argv. The AOT backend also gained
  arrays/structs/file IO. `map`, array enhancements, slices, `for-in`, struct
  methods, and the module system are currently in the C-only stage and are not
  implemented on the old backends.
- Milestone 2 (V-written lexer): `examples/compiler/vlex.v` implements the same
  lexical rules as the assembly version in pure V. `tests/compare_tokens.sh`
  compares `--tokens` output byte for byte across every source file under
  `examples/basics`, `examples/features`, `examples/compiler`, and
  `tests/language` (currently all 35 files match).
- The lexer can be compiled through legacy AOT:
  `./vlib/compiler/vcc-asm.sh examples/compiler/vlex.v bin/vlex`.
- Milestone 3 (V-written parser): `examples/compiler/vparse.v` produces
  byte-identical `--ast` output to the assembly version;
  `tests/compare_ast.sh` currently passes all 31 files.
- Milestones 4/5 (arrays, structs, file IO, Windows argv): covered by both the
  interpreter and Python AOT; AOT 23/23, Windows feature regression 11/11, C/TCC
  23/23, IR 7/7, C-only 226/226, modules 69/69. The shared `front.py` unifies the
  lexer/parser/AST; `vc.py` keeps only the Legacy AOT code generator.
- Milestone 6 (V-written code generator): `examples/compiler/vgen.v` reads source
  directly and generates GAS assembly, which runs after linking against the
  existing zero-libc runtime; `tests/run_vgen_tests.sh` passes all 21 source
  cases with output identical to the interpreter. Bootstrap reaches a fixed
  point: the assembly from `vgen -> vgen2 -> vgen3` is byte-identical, and
  `vgen3` can compile `hello.v`. The build target is `make vgen`. `vgen`
  diagnostic texts also come from `vlib/compiler/messages.inc`, and
  `--messages <dir>` selects a translated version.
- Type propagation: string function parameters and function return types enter
  `vgen`'s type table; `x[i]`/`.len` on unknown types dispatch by tag at run time.
  See `examples/features/string_fn.v`.

## Tests

```sh
make test        # interpreter 20 + AOT 25 + token 35 + AST 31 + features 11 + negative 9 + vgen 24 + platform 6 + messages 12 + version 4 + module lookup 5 = 182
make test-tcc    # C/TCC 23 items (requires tcc; TCC=gcc can validate generated C with gcc first)
make test-ir     # IR optimization 7 items (6 semantic cases + --no-opt consistency; requires tcc)
make test-c-only # C-only 314 checks (93 success cases × optimization on/off + 128 diagnostic cases; skips self-report a missing platform lib or dropped inbound UDP)
make test-modules # modules 65 items (23 success cases × optimization on/off + 19 load/visibility diagnostics)
make test-conformance # 16 official V 0.5.2 cases, golden-only by default
pwsh -File build_win.ps1   # native Windows build of bin\v001.exe
./build_win.sh   # cross-build bin/v001.exe on POSIX
./tests/run_tests.sh
./tests/run_aot_tests.sh
./tests/run_negative_tests.sh   # stderr channel / vgen capacity limits
./tests/run_platform_tests.sh   # BSD static ELF, BSD syscalls, Mach-O conversion
./tests/run_message_tests.sh    # single-source diagnostic catalog, exact text for unterminated strings
```

Run the C/TCC backend separately on Windows:

```powershell
pwsh -File tests\run_tcc_tests.ps1
# 23 passed; uses third\tcc\tcc.exe by default

python tests\run_ir_tests.py
# 7 passed; asserts each IR statistic and compares output with --no-opt

python tests\run_c_only_tests.py
# 166 passed; 43 success cases × optimization on/off + 80 diagnostic/warning cases

python tests\run_module_tests.py
# 49 passed; 16 success cases × optimization on/off + 17 module diagnostics
python tests\run_module_tests.py --cc gcc
# 49 passed; w64devkit GCC 15.2

python tests\run_version_tests.py
# 4 passed; vlang -v / --version, vcc -v, and extra-argument rejection

python tests\run_module_lookup_tests.py
# 5 passed; vlib, current directory, project root priority, modules/ fallback

python tests\run_benchmarks.py
# TCC and GCC compile time, fib/string/array/map run time, artifact size
```

The 20 interpreter cases cover normal paths and seven error classes:
`undefined variable / undefined function / syntax error / division by zero /
condition must be bool / cannot assign to immutable variable /
break outside loop`, comparing stdout and exit codes byte for byte. The same
cases run on Windows through `pwsh -File tests\run_win_tests.ps1`.

Manual verification of arrays, structs, file IO, and Windows argv:

```sh
# Linux
./bin/v001 /tmp/ar2.v      # 50/100 element growth, string arrays, nested indexing
./bin/v001 /tmp/sn.v       # nested structs, field writes, sdump
./bin/v001 /tmp/fi.v       # write_file + append_file + read_file
./bin/v001 /tmp/as.v two   # argc()/arg(n)
```

## Limitations

- The shared subset has no global variables, closures (function values and
  closures are C/TCC-backend only), or modules (modules are
  only in the first C/TCC version, and `map` is also C-backend-only). Floating
  point supports basic `f32/f64` conversion, arithmetic, and output, but no
  transcendental or scientific functions yet.
- Shared-subset arrays support only `[]` literals, `.len`, index reads/writes,
  and `.push`; typed/fixed arrays, `<<`, slices, and `for x in arr` are available
  only in the C backend. String interpolation (including the `$obj.field` short
  form) and string methods are also C-backend-only, and the old backends report
  them as unsupported. Raw strings belong to the shared lexer layer and have been
  accepted by C/TCC, but have not been separately accepted by the old backends.
- String methods are byte-based, not character/grapheme-based: `to_upper` /
  `to_lower` convert ASCII only, `split('')` splits by byte, and `substr`'s
  `start` / `len` are byte offsets; out-of-range values are clamped. Chained
  calls beginning with `.` may continue into methods such as `.len`.
- Struct fields use C layout (no hidden header) and only named initialization is
  supported; there is no positional initialization. Struct methods are
  C-backend-only — see `docs/status.md`; the shared subset still cannot use a
  struct as a function parameter or return value, and C-only allows it only when
  the target type is `string`, calling `.str()` automatically. Fields support
  scalars, `[]T` arrays, and nested structs.
- File IO is limited to whole-file `read_file`, `write_file`, and `append_file`;
  there is no line-by-line IO and no directory operation.
- Windows argv is synthesized into a complete `argv[]`: `arg(0)` is the exe,
  `arg(1)` is the source file, and `arg(2)` onward are user arguments.
- Prefer `/` in Windows paths, because `\t` and `\n` inside strings are treated
  as escapes.
- `x = 3` declares an **immutable** variable when the name is undefined; later
  modification requires `mut x = 3`. Reassigning the same name reports
  `cannot assign to immutable variable`.
- Function parameters are immutable by default (as in V), so `a = 1` is an error;
  make a mutable copy first with `mut t = a` when modification is needed.
- More than 8 function parameters are unsupported; each call frame uses 3856
  bytes of stack, and a recursive call overflows after roughly 1900 levels in
  practice (no detection; direct SIGSEGV).
- A single source file is limited to 1 MiB; tokens to 8192; AST nodes to 16384;
  the heap to 32 MiB.
- The interpreter has Linux ELF, BSD ELF (cross-linked), Windows PE, and
  experimental macOS Mach-O builds. AOT/vgen work on Linux and BSD; macOS AOT
  requires linking on real macOS and has not been tested.
- macOS relies on raw syscalls (`0x200000x`), and Apple does not guarantee that
  ABI stability across OS versions. Apple Silicon requires Rosetta 2; native
  arm64/iOS is not supported.

See [docs/i18n.md](docs/i18n.md) for the diagnostic message catalog and
internationalization. [docs/stdlib.md](docs/stdlib.md) lists every standard
library module's public API with runnable examples.

See [docs/v-basic.md](docs/v-basic.md) for syntax, [docs/DESIGN.md](docs/DESIGN.md)
for implementation details, and [docs/platforms.md](docs/platforms.md) for the
platform matrix and verification boundaries.

## License

This project is licensed under the [MIT License](LICENSE).
Copyright (c) 2026 VioceWang.






