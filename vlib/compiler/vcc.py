#!/usr/bin/env python3
"""vlang default compiler driver.

Default backend: TCC / C99 (fast, hosted).
Legacy backend: freestanding GAS AOT, selected with --asm.

Examples:
    python vlib/compiler/vcc.py examples/basics/hello.v
    python vlib/compiler/vcc.py examples/basics/fib.v -o bin/fib --release
    python vlib/compiler/vcc.py examples/basics/hello.v --asm -o bin/hello-asm
"""

from __future__ import annotations

import argparse
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import NoReturn

from version import VERSION
import vcache

ROOT = Path(__file__).resolve().parents[2]
VTCC = ROOT / "vlib" / "compiler" / "vtcc.py"
ASM_DRIVER = ROOT / "vlib" / "compiler" / "vcc-asm.sh"
IS_WINDOWS = os.name == "nt"

# Locally unpacked toolchains. They are not on PATH by default, so the driver
# adds their bin directory to the child environment when compiling.
LOCAL_W64DEVKIT = (
    ROOT / "third" / "w64devkit" / "bin",
    ROOT
    / "third"
    / "pygcc"
    / "py_win_x86_64_gcc"
    / "data_pack"
    / "w64devkit"
    / "bin",
)


def die(message: str) -> NoReturn:
    print(f"vcc: error: {message}", file=sys.stderr)
    raise SystemExit(2)


def default_output(src: Path) -> Path:
    suffix = ".exe" if IS_WINDOWS else ""
    return ROOT / "bin" / (src.stem + suffix)


def find_tcc() -> str | None:
    env = os.environ.get("TCC")
    if env:
        candidate = Path(env)
        if candidate.is_file():
            return str(candidate)
    local = ROOT / "third" / "tcc" / ("tcc.exe" if IS_WINDOWS else "tcc")
    if local.is_file():
        return str(local)
    return shutil.which("tcc")


def find_local_gcc() -> str | None:
    names = ("gcc.exe",) if IS_WINDOWS else ("gcc",)
    for bin_dir in LOCAL_W64DEVKIT:
        for name in names:
            candidate = bin_dir / name
            if candidate.is_file():
                return str(candidate)
    return None


def find_named_cc(name: str) -> str | None:
    if name == "gcc":
        local = find_local_gcc()
        if local:
            return local
    return shutil.which(name)


def find_optimizing_cc(preferred: str | None = None) -> str | None:
    if preferred and preferred not in ("auto", "tcc"):
        return find_named_cc(preferred)
    for name in ("clang", "gcc", "cc"):
        found = find_named_cc(name)
        if found:
            return found
    return None


def compiler_flags(release: bool) -> list[str]:
    flags = ["-std=c99", "-w"]
    if release:
        flags += ["-O2", "-s"]
    else:
        flags += ["-O0"]
    return flags


def run(cmd: list[str], env: dict[str, str] | None = None) -> int:
    try:
        return subprocess.call(cmd, env=env)
    except OSError as exc:
        die(f"cannot run {' '.join(cmd)}: {exc}")
        return 2


def main(argv: list[str] | None = None) -> int:
    argv = list(sys.argv[1:] if argv is None else argv)
    # `vcc.py new|run|build` is the same entry point as `vcmd.py`, so a newcomer
    # only has to remember one file path.  The compiler itself stays here.
    if argv and argv[0] in ("new", "run", "build", "version"):
        import vcmd
        return vcmd.main(argv)
    parser = argparse.ArgumentParser(
        prog="vcc",
        description="vlang compiler driver: TCC/C by default, GAS AOT with --asm",
    )
    parser.add_argument("-v", "--version", action="version", version=f"vlang {VERSION}")
    parser.add_argument("src", help="input .v file")
    parser.add_argument("-o", "--out", help="output executable")
    parser.add_argument(
        "--cc",
        choices=("auto", "tcc", "gcc", "clang"),
        default="auto",
        help="C compiler; default auto = TCC for debug, clang/gcc for --release",
    )
    parser.add_argument(
        "--release",
        action="store_true",
        help="optimize with -O2; prefers clang/gcc, TCC -O2 is best-effort",
    )
    parser.add_argument("--asm", action="store_true", help="use legacy freestanding GAS backend")
    parser.add_argument("--keep-c", action="store_true", help="write the generated C next to the output")
    parser.add_argument("--c-out", help="explicit path for generated C (implies --keep-c)")
    parser.add_argument("--no-cache", action="store_true",
                        help="bypass the build cache (also VLANG_NO_CACHE=1)")
    parser.add_argument("--verbose", action="store_true", help="print compiler commands")
    args = parser.parse_args(argv)

    src = Path(args.src)
    if not src.is_file():
        die(f"source not found: {src}")

    out = Path(args.out) if args.out else default_output(src)
    out.parent.mkdir(parents=True, exist_ok=True)

    if args.asm:
        if IS_WINDOWS:
            die("--asm is POSIX-only; use the C backend on Windows, or run vcc-asm.sh in WSL/MSYS")
        if not ASM_DRIVER.is_file():
            die(f"legacy backend missing: {ASM_DRIVER}")
        cmd = ["sh", str(ASM_DRIVER), str(src), str(out)]
        if args.verbose:
            print("+", " ".join(cmd))
        return run(cmd)

    tcc = find_tcc()
    if args.cc == "tcc":
        compiler = tcc
        cc_name = "tcc"
    elif args.cc in ("gcc", "clang"):
        compiler = find_named_cc(args.cc)
        cc_name = args.cc
    elif args.release:
        compiler = find_optimizing_cc("auto")
        cc_name = Path(compiler).stem if compiler else "tcc"
        if not compiler:
            compiler = tcc
            cc_name = "tcc"
    else:
        compiler = tcc
        cc_name = "tcc"

    if not compiler:
        if args.cc in ("gcc", "clang"):
            die(f"{args.cc} not found in PATH")
        if args.release:
            die("no C compiler found; install gcc/clang, or set TCC / place third/tcc/tcc.exe")
        die("TCC not found; set TCC, place third/tcc/tcc.exe, or install tcc")

    if args.release and cc_name == "tcc":
        print(
            "vcc: warning: TCC's -O2 is best-effort; install clang/gcc for real release optimization",
            file=sys.stderr,
        )

    mode = "release" if args.release else "debug"
    # The executable is cached under a digest of the compiler sources, the
    # runtime, the entry file, the flags and the resolved C compiler.  Runs
    # that ask for the generated C (--keep-c / --c-out) or for the command
    # lines (--verbose) always build, because a hit cannot produce either.
    cache_on = (vcache.enabled() and not args.no_cache and not args.verbose
                and not args.keep_c and not args.c_out)
    cache_root = vcache.cache_root()
    cache_key = ""
    if cache_on:
        try:
            stat = Path(compiler).resolve().stat()
            cc_ident = f"{stat.st_size}:{int(stat.st_mtime)}"
        except OSError:
            cc_ident = "unknown"
        cache_key = vcache.build_key(vcache.EXE_KIND, src, {
            "release": "1" if args.release else "0",
            "cc": cc_name,
            "cc_path": str(Path(compiler).resolve()),
            "cc_ident": cc_ident,
        })
        entry = vcache.lookup(cache_root, vcache.EXE_KIND, cache_key)
        if entry is not None:
            vcache.restore(entry, out)
            print(f"built: {out} (cc={cc_name}, mode={mode}, cached)")
            return 0

    c_out: Path
    cleanup = False
    if args.c_out:
        c_out = Path(args.c_out)
        c_out.parent.mkdir(parents=True, exist_ok=True)
    elif args.keep_c:
        c_out = out.with_suffix(".c")
    else:
        fd, tmp_name = tempfile.mkstemp(prefix=f"vlang-{src.stem}-", suffix=".c")
        os.close(fd)
        c_out = Path(tmp_name)
        cleanup = True

    deps_file: Path | None = None
    try:
        gen_cmd = [sys.executable, str(VTCC), str(src), "-o", str(c_out)]
        if cache_on:
            fd, deps_name = tempfile.mkstemp(prefix=f"vlang-{src.stem}-", suffix=".deps")
            os.close(fd)
            deps_file = Path(deps_name)
            gen_cmd += ["--deps-out", str(deps_file)]
        if args.verbose:
            gen_cmd.append("--stats")
            print("+", " ".join(gen_cmd))
        generated = subprocess.run(gen_cmd, capture_output=True, text=True)
        if generated.stdout:
            sys.stdout.write(generated.stdout)
        if generated.stderr:
            sys.stderr.write(generated.stderr)
        if generated.returncode != 0:
            return 2

        cc_cmd = [compiler] + compiler_flags(args.release) + ["-o", str(out), str(c_out)]
        if not IS_WINDOWS:
            # `fn C.sqrt` and friends resolve to libm on Unix-like hosts.
            cc_cmd.append("-lm")
            # vlib/sync and vlib/thread call pthread_* on POSIX. glibc 2.34 folds
            # the pthread stubs into libc, but older toolchains still need it.
            cc_cmd.append("-lpthread")
        else:
            # vlib/net talks to ws2_32; TCC resolves it through the import
            # library generated from the system DLL (`-impdef`). A program that
            # never calls a socket keeps no import entry, so the size baseline
            # does not move. MinGW ships libws2_32.a with the same name.
            cc_cmd.append("-lws2_32")
        cc_env = os.environ.copy()
        compiler_dir = str(Path(compiler).resolve().parent)
        if os.sep in compiler or (os.altsep and os.altsep in compiler):
            cc_env["PATH"] = compiler_dir + os.pathsep + cc_env.get("PATH", "")
        if args.verbose:
            print("+", " ".join(cc_cmd))
        rc = run(cc_cmd, env=cc_env)
        if rc != 0:
            return rc
        if cache_on and deps_file is not None:
            deps = [line.strip() for line in
                    deps_file.read_text(encoding="utf-8").splitlines() if line.strip()]
            vcache.store(cache_root, vcache.EXE_KIND, cache_key,
                         [(vcache.MAIN_ARTIFACT, out)], deps,
                         stderr=generated.stderr or "")
    finally:
        if deps_file is not None:
            try:
                deps_file.unlink()
            except OSError:
                pass
        if cleanup:
            for path in (c_out, c_out.with_name("funcs.c"), c_out.with_name("messages.h")):
                try:
                    path.unlink()
                except OSError:
                    pass

    print(f"built: {out} (cc={cc_name}, mode={mode})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
