#!/usr/bin/env python3
"""Self-hosted driver: `vlang <file.v>` builds an executable in one step.

The compiler under test is `selfhost/codegen.v`, whose `main` is the driver
(argv parsing, runtime emission, C compiler invocation).  We bootstrap it with
the Python compiler into a temporary directory and then exercise the CLI the way
a user would:

* default output name next to the source, `-o` override, paths with spaces
* `-c` emits C only -- and that C must be byte-identical to `vtcc.py --no-opt`,
  with `funcs.c` byte-identical to `rt_trim.trim_runtime`'s output
* `-k` keeps the intermediate `.c` / `funcs.c` / `messages.h`, default cleans up
* product size matches the `vcc` path (the runtime is trimmed, not inlined whole)
* a module project compiles and runs
* diagnostics: parse error exits 3, unknown flag exits 2, missing input exits 2
* semantics: the checker ported to `selfhost/vsem` rejects a mistyped declaration
  and an unknown function with exit 2 (and no executable)
* `-v` prints the version from `vlib/compiler/version.py`

Usage::

    python tests/run_selfhost_compile_tests.py [--work DIR] [--keep]
"""

from __future__ import annotations

import argparse
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SELFHOST_SRC = ROOT / "selfhost" / "codegen.v"
VTCC = ROOT / "vlib" / "compiler" / "vtcc.py"
VERSION_PY = ROOT / "vlib" / "compiler" / "version.py"
CRT = ROOT / "vlib" / "compiler" / "crt"
IS_WINDOWS = sys.platform == "win32"

sys.path.insert(0, str(ROOT / "vlib" / "compiler"))


def rexe(name: str) -> str:
    return name + (".exe" if IS_WINDOWS else "")


def find_cc(name: str = "tcc") -> str:
    import os

    env = os.environ.get(name.upper())
    if env and Path(env).is_file():
        return env
    local = ROOT / "third" / name / ("tcc.exe" if IS_WINDOWS else "tcc")
    if local.is_file():
        return str(local)
    found = shutil.which(name)
    if found:
        return found
    raise SystemExit(f"error: C compiler {name!r} not found; set "
                     f"{name.upper()} or install {name}")


def expected_version() -> str:
    for line in VERSION_PY.read_text(encoding="utf-8").splitlines():
        if line.startswith("VERSION"):
            return line.split("=", 1)[1].strip().strip('"').strip("'")
    return ""


class Harness:
    def __init__(self, work: Path, cc: str) -> None:
        self.work = work
        self.cc = cc
        # TCC products are byte-reproducible, so the driver and the vcc path can
        # be compared exactly.  GCC stamps a PE header and pads sections, so the
        # same program comes out a few bytes apart between the two paths; the
        # size check falls back to a tolerance there instead of going red.
        self.cc_is_tcc = Path(cc).name.lower().startswith("tcc")
        self.passed = 0
        self.failed = 0
        self.failures: list[str] = []

    def check(self, name: str, ok: bool, detail: str = "") -> None:
        if ok:
            self.passed += 1
            print(f"PASS {name}")
            return
        self.failed += 1
        print(f"FAIL {name}{('  ' + detail) if detail else ''}")
        self.failures.append(name)

    # ------------------------------------------------------------- building
    def build_driver(self) -> Path:
        """Bootstrap `selfhost/codegen.v` into a fake repo layout.

        The driver finds its runtime by walking up from its own executable
        (`bin/vlang` -> repo root), so the test copies the runtime and the
        version file into `<work>/vlib/compiler/` and drops the binary in
        `<work>/bin`. That keeps the real repository untouched while still
        exercising the real discovery path.
        """
        c_path = self.work / "driver.c"
        bindir = self.work / "bin"
        bindir.mkdir(exist_ok=True)
        crt = self.work / "vlib" / "compiler" / "crt"
        crt.mkdir(parents=True, exist_ok=True)
        for name in ("funcs.c", "messages.h"):
            shutil.copy(CRT / name, crt / name)
        shutil.copy(VERSION_PY, self.work / "vlib" / "compiler" / "version.py")
        exe = bindir / rexe("vlang")
        subprocess.run([sys.executable, str(VTCC), str(SELFHOST_SRC),
                        "-o", str(c_path), "--no-opt"],
                       cwd=ROOT, check=True, capture_output=True)
        subprocess.run([self.cc, str(c_path), "-o", str(exe)],
                       cwd=ROOT, check=True, capture_output=True)
        return exe

    def run(self, cmd: list[str], cwd: Path | None = None):
        import os

        env = dict(os.environ)
        # The fake repo root has no `third/tcc`, so point the driver at the real
        # compiler through the same environment variable users would set.
        env["TCC"] = self.cc
        return subprocess.run(cmd, cwd=str(cwd or ROOT), env=env,
                              capture_output=True, text=True)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--work", default="", help="keep artifacts in this directory")
    ap.add_argument("--keep", action="store_true", help="same as --work")
    args = ap.parse_args()

    cc = find_cc()
    tmp = None
    if args.work or args.keep:
        work = Path(args.work or (ROOT / ".cache" / "selfhost-compile")).resolve()
        work.mkdir(parents=True, exist_ok=True)
    else:
        tmp = tempfile.TemporaryDirectory(prefix="vlang-compile-")
        work = Path(tmp.name)

    try:
        h = Harness(work, cc)
        exe = h.build_driver()
        print(f"driver: {exe} ({exe.stat().st_size} bytes, cc={cc})")
        print()

        # 1. default output name, next to the source, run from the repo root
        demo_dir = work / "demo"
        demo_dir.mkdir(exist_ok=True)
        shutil.copy(ROOT / "examples" / "basics" / "hello.v", demo_dir / "demo.v")
        r = h.run([str(exe), "demo.v"], cwd=demo_dir)
        out_exe = demo_dir / rexe("demo")
        h.check("default_name_builds", r.returncode == 0 and out_exe.is_file(),
                r.stderr.strip())
        if out_exe.is_file():
            run = h.run([str(out_exe)])
            h.check("default_name_runs", run.stdout == "hello, world\n",
                    repr(run.stdout))

        # 2. -o override, and the intermediate C is gone afterwards
        spaced = work / "a b"
        spaced.mkdir(exist_ok=True)
        r = h.run([str(exe), "demo.v", "-o", str(spaced / "hello s.exe")],
                  cwd=demo_dir)
        spaced_exe = spaced / "hello s.exe"
        h.check("out_flag_spaces", r.returncode == 0 and spaced_exe.is_file(),
                r.stderr.strip())
        if spaced_exe.is_file():
            run = h.run([str(spaced_exe)])
            h.check("out_flag_spaces_runs", run.stdout == "hello, world\n")
        leftovers = sorted(p.name for p in spaced.iterdir() if p.suffix == ".c")
        h.check("intermediate_c_removed", leftovers == [], str(leftovers))

        # 3. -k keeps the C plus the runtime side files
        keep_dir = work / "keep"
        keep_dir.mkdir(exist_ok=True)
        r = h.run([str(exe), str(demo_dir / "demo.v"), "-k",
                   "-o", str(keep_dir / "k.exe")], cwd=ROOT)
        names = sorted(p.name for p in keep_dir.iterdir())
        h.check("keep_c_files", r.returncode == 0 and names ==
                sorted(["k.exe", "k.c", "funcs.c", "messages.h"]), str(names))

        # 4. -c emits C only, byte-identical to the Python backend
        c_dir = work / "emit"
        c_dir.mkdir(exist_ok=True)
        ref_c = c_dir / "ref.c"
        got_c = c_dir / "got.c"
        subprocess.run([sys.executable, str(VTCC), "examples/basics/hello.v",
                        "-o", str(ref_c), "--no-opt"],
                       cwd=ROOT, check=True, capture_output=True)
        r = h.run([str(exe), "examples/basics/hello.v", "-c", "-o", str(got_c)])
        same = got_c.is_file() and got_c.read_bytes() == ref_c.read_bytes()
        h.check("emit_c_matches_python", r.returncode == 0 and same,
                r.stderr.strip())
        h.check("emit_c_writes_no_exe", not (c_dir / "got.exe").exists())

        # 5. the trimmed runtime is byte-identical to rt_trim.trim_runtime
        import rt_trim

        runtime_src = (CRT / "funcs.c").read_text(encoding="utf-8")
        want_rt, _stats = rt_trim.trim_runtime(runtime_src,
                                               got_c.read_text(encoding="utf-8"))
        have_rt = (c_dir / "funcs.c").read_text(encoding="utf-8")
        h.check("runtime_trim_matches_python", want_rt == have_rt,
                f"{len(have_rt)} vs {len(want_rt)} bytes")
        h.check("runtime_header_copied",
                (c_dir / "messages.h").read_bytes() ==
                (CRT / "messages.h").read_bytes())

        # 6. product size equals what the vcc path produces
        vcc_exe = work / rexe("hello_vcc")
        subprocess.run([sys.executable, str(ROOT / "vlib" / "compiler" / "vcc.py"),
                        "examples/basics/hello.v", "-o", str(vcc_exe)],
                       cwd=ROOT, check=True, capture_output=True)
        have = out_exe.stat().st_size if out_exe.is_file() else 0
        want = vcc_exe.stat().st_size if vcc_exe.is_file() else 0
        if h.cc_is_tcc:
            size_ok = have > 0 and have == want
        else:
            # 2% mirrors the product size gate's tolerance.
            size_ok = have > 0 and abs(have - want) <= max(1, want // 50)
        h.check("size_matches_vcc", size_ok, f"{have} vs {want}")

        # 7. a module project builds and runs
        mod_exe = work / rexe("multi")
        r = h.run([str(exe), "examples/multi_file/main.v", "-o", str(mod_exe)])
        h.check("module_project_builds", r.returncode == 0 and mod_exe.is_file(),
                r.stderr.strip())
        if mod_exe.is_file():
            run = h.run([str(mod_exe)])
            h.check("module_project_runs", run.stdout == "hello, V\n12\n",
                    repr(run.stdout))

        # 8. diagnostics
        bad = work / "bad.v"
        bad.write_text("fn main() {\n\tprintln('x'\n}\n", encoding="utf-8")
        r = h.run([str(exe), str(bad), "-o", str(work / rexe("bad"))])
        h.check("parse_error_exit3", r.returncode == 3, str(r.returncode))
        h.check("parse_error_message", "parse error" in r.stderr, r.stderr.strip())
        h.check("parse_error_no_exe", not (work / rexe("bad")).exists())

        r = h.run([str(exe), "--nope", "x.v"])
        h.check("unknown_flag_exit2", r.returncode == 2, str(r.returncode))
        r = h.run([str(exe)])
        h.check("missing_input_exit2", r.returncode == 2, str(r.returncode))

        # 8b. semantics: the checker ported from sem.py rejects these with exit 2
        typed = work / "typed.v"
        typed.write_text("fn main() {\n\tx int = 'abc'\n\tprintln(x)\n}\n",
                         encoding="utf-8")
        r = h.run([str(exe), str(typed), "-o", str(work / rexe("typed"))])
        h.check("sem_type_error_exit2", r.returncode == 2, str(r.returncode))
        h.check("sem_type_error_message",
                "cannot assign string to `x` of type int" in r.stderr,
                r.stderr.strip())
        h.check("sem_type_error_no_exe", not (work / rexe("typed")).exists())

        unknown = work / "unknown.v"
        unknown.write_text("fn main() {\n\tnope(1)\n}\n", encoding="utf-8")
        r = h.run([str(exe), str(unknown), "-o", str(work / rexe("unknown"))])
        h.check("sem_unknown_fn_exit2", r.returncode == 2, str(r.returncode))
        h.check("sem_unknown_fn_message",
                "unknown function `nope`" in r.stderr, r.stderr.strip())

        # 8c. -O folds constants and prunes constant branches, not changing output
        opt_src = work / "opt.v"
        opt_src.write_text(
            "fn main() {\n\tx := 6 * 7\n\tif true {\n\t\tprintln(x)\n"
            "\t} else {\n\t\tprintln('never')\n\t}\n}\n", encoding="utf-8")
        plain_c = work / "opt_plain.c"
        opt_c = work / "opt_on.c"
        r0 = h.run([str(exe), str(opt_src), "-c", "-o", str(plain_c), "--no-cache"])
        r1 = h.run([str(exe), str(opt_src), "-c", "-o", str(opt_c), "--no-cache", "-O"])
        have_opt = opt_c.read_text(encoding="utf-8") if opt_c.is_file() else ""
        h.check("opt_folds_constant", r1.returncode == 0 and "v_int(42)" in have_opt,
                r1.stderr.strip())
        h.check("opt_prunes_branch", "never" not in have_opt, have_opt[:200])
        h.check("opt_shrinks_c", r0.returncode == 0 and opt_c.is_file() and
                opt_c.stat().st_size < plain_c.stat().st_size,
                f"{opt_c.stat().st_size if opt_c.is_file() else 'missing'}")
        opt_exe = work / rexe("opt")
        r = h.run([str(exe), str(opt_src), "-o", str(opt_exe), "--no-cache", "-O"])
        run = h.run([str(opt_exe)])
        h.check("opt_runs_same", r.returncode == 0 and run.stdout == "42\n",
                repr(run.stdout))

        # 8d. build cache: hit, invalidation on edit, stats, clear
        cache_dir = work / "cache"
        csrc = work / "csrc"
        csrc.mkdir(exist_ok=True)
        shutil.copy(ROOT / "examples" / "basics" / "hello.v", csrc / "c.v")
        h.run([str(exe), str(csrc / "c.v"), "-o", str(work / rexe("c1")),
               "--cache-dir", str(cache_dir)])
        second = h.run([str(exe), str(csrc / "c.v"), "-o", str(work / rexe("c2")),
                        "--cache-dir", str(cache_dir)])
        h.check("cache_hit_marker",
                second.returncode == 0 and "(cache)" in second.stdout,
                second.stdout.strip())
        stats = h.run([str(exe), "--cache-stats", "--cache-dir", str(cache_dir)])
        h.check("cache_stats_counts",
                stats.returncode == 0 and "1 entries" in stats.stdout,
                stats.stdout.strip())
        (csrc / "c.v").write_text("fn main() {\n\tprintln('changed')\n}\n",
                                  encoding="utf-8")
        third = h.run([str(exe), str(csrc / "c.v"), "-o", str(work / rexe("c3")),
                       "--cache-dir", str(cache_dir)])
        h.check("cache_miss_after_edit",
                third.returncode == 0 and "(cache)" not in third.stdout,
                third.stdout.strip())
        run = h.run([str(work / rexe("c3"))])
        h.check("cache_miss_runs_new", run.stdout == "changed\n", repr(run.stdout))
        cleared = h.run([str(exe), "--cache-clear", "--cache-dir", str(cache_dir)])
        h.check("cache_clear",
                cleared.returncode == 0 and "removed 2 entries" in cleared.stdout,
                cleared.stdout.strip())

        # 8e. --cc-opt: whitelist, forwarding to the C compiler, cache separation
        bad = h.run([str(exe), str(ROOT / "examples" / "basics" / "hello.v"),
                     "-o", str(work / rexe("badopt")),
                     "--cc-opt", "-O2; printf pwned"])
        h.check("cc_opt_rejects_injection",
                bad.returncode == 2 and "unsupported --cc-opt" in bad.stderr,
                bad.stderr.strip()[:120])

        # A wrapper records the argv it was handed, so forwarding is observable
        # without depending on any particular C compiler flag.
        args_log = work / "cc_args.txt"
        if IS_WINDOWS:
            wrapper = work / "wrapcc.bat"
            wrapper.write_text(
                f'@echo %* > "{args_log}"\r\n@"{h.cc}" %*\r\n', encoding="utf-8")
        else:
            wrapper = work / "wrapcc.sh"
            wrapper.write_text(
                f'#!/bin/sh\necho "$@" > "{args_log}"\nexec "{h.cc}" "$@"\n',
                encoding="utf-8")
            wrapper.chmod(0o755)
        fwd_exe = work / rexe("fwd")
        fwd = h.run([str(exe), str(ROOT / "examples" / "basics" / "hello.v"),
                     "-o", str(fwd_exe), "--no-cache",
                     "--cc", str(wrapper), "--cc-opt", "-O2"])
        seen = args_log.read_text(encoding="utf-8", errors="replace") if args_log.is_file() else ""
        fwd_run = h.run([str(fwd_exe)]) if fwd_exe.is_file() else None
        h.check("cc_opt_forwarded", fwd.returncode == 0 and "-O2" in seen,
                f"{seen.strip()[:120]} | {fwd.stderr.strip()[:120]}")
        h.check("cc_opt_build_runs",
                fwd_run is not None and fwd_run.stdout == "hello, world\n",
                repr(fwd_run.stdout) if fwd_run else "no executable")

        # -O0 and -O2 are different products: the cache key must separate them.
        cache_dir2 = work / "cache_ccopt"
        csrc2 = work / "ccopt"
        csrc2.mkdir(exist_ok=True)
        shutil.copy(ROOT / "examples" / "basics" / "hello.v", csrc2 / "o.v")
        first = h.run([str(exe), str(csrc2 / "o.v"), "-o", str(work / rexe("o0")),
                       "--cache-dir", str(cache_dir2), "--cc-opt", "-O0"])
        second = h.run([str(exe), str(csrc2 / "o.v"), "-o", str(work / rexe("o2")),
                        "--cache-dir", str(cache_dir2), "--cc-opt", "-O2"])
        third = h.run([str(exe), str(csrc2 / "o.v"), "-o", str(work / rexe("o0b")),
                       "--cache-dir", str(cache_dir2), "--cc-opt", "-O0"])
        h.check("cc_opt_cache_separated",
                first.returncode == 0 and "(cache)" not in first.stdout
                and second.returncode == 0 and "(cache)" not in second.stdout
                and third.returncode == 0 and "(cache)" in third.stdout,
                f"{first.stdout.strip()} | {second.stdout.strip()} | {third.stdout.strip()}")

        r = h.run([str(exe), "-v"])
        want = "vlang " + expected_version()
        h.check("version_flag", r.returncode == 0 and r.stdout.strip() == want,
                repr(r.stdout))

        print()
        print(f"{h.passed} passed, {h.failed} failed (selfhost driver)")
        for item in h.failures:
            print(f"  failed: {item}")
        return 0 if h.failed == 0 else 1
    finally:
        if tmp is not None:
            tmp.cleanup()


if __name__ == "__main__":
    raise SystemExit(main())