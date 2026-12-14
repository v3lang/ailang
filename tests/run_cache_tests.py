"""Build-cache tests (v0.4.0).

The cache is only useful if a wrong hit is impossible, so this matrix pins
both halves: the cases that must hit (same bytes, touched mtime, rewritten
output) and the cases that must miss (edited source, edited module, a file
added to a module directory, different flags, corrupted entry).

Every run uses its own ``VLANG_CACHE_DIR`` so the developer's real cache and
the repo cache never leak into the results.

Usage:
    python tests/run_cache_tests.py
"""

from __future__ import annotations

import os
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
COMPILER = ROOT / "vlib" / "compiler"
VCC = COMPILER / "vcc.py"
VTCC = COMPILER / "vtcc.py"
VCACHE = COMPILER / "vcache.py"
SUFFIX = ".exe" if os.name == "nt" else ""

passed = 0
failed = 0


def report(name: str, ok: bool, detail: str = "") -> None:
    global passed, failed
    if ok:
        passed += 1
        print(f"PASS  {name}")
    else:
        failed += 1
        print(f"FAIL  {name}  {detail}".rstrip())


def build(env: dict, src: Path, out: Path, *flags: str, cwd: Path) -> subprocess.CompletedProcess:
    cmd = [sys.executable, str(VCC), str(src), "-o", str(out), *flags]
    return subprocess.run(cmd, cwd=str(cwd), env=env, capture_output=True,
                          text=True, encoding="utf-8", errors="replace")


def ran(exe: Path, env: dict) -> str:
    proc = subprocess.run([str(exe)], env=env, capture_output=True, text=True)
    return proc.stdout.strip()


def write(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8", newline="\n")


def sandbox_root() -> Path:
    """Where to create the throwaway project tree.

    A `v.mod` anywhere above the temp directory turns that ancestor into the
    project root, and the loader then compiles every sibling `.v` of the entry
    into module `main` — two fixtures with their own `main` collide as
    "duplicate declaration".  System temp on some machines really does carry a
    stray `v.mod` from an unrelated project, so build under the repo's cached
    scratch instead: the repository itself has no `v.mod`, which keeps these
    fixtures project-less.
    """
    root = ROOT / ".cache"
    try:
        root.mkdir(parents=True, exist_ok=True)
        return root
    except OSError:
        return Path(tempfile.gettempdir())


def main() -> int:
    with tempfile.TemporaryDirectory(prefix="vlang-cache-", dir=sandbox_root()) as tmp:
        work = Path(tmp).resolve()
        cache = work / "cache"
        out_dir = work / "out"
        out_dir.mkdir()
        env = dict(os.environ)
        env["VLANG_CACHE_DIR"] = str(cache)
        env.pop("VLANG_NO_CACHE", None)
        env.pop("V001_MESSAGES", None)

        hello = work / "hello.v"
        write(hello, "fn main() {\n    println('A')\n}\n")
        exe = out_dir / ("hello" + SUFFIX)

        # -- cold build ---------------------------------------------------
        first = build(env, hello, exe, cwd=work)
        report("cold_miss", first.returncode == 0 and "cached" not in first.stdout
               and ran(exe, env) == "A", first.stderr.strip() or first.stdout.strip())
        original = exe.read_bytes()

        # -- warm build ---------------------------------------------------
        second = build(env, hello, exe, cwd=work)
        report("warm_hit", second.returncode == 0 and "cached" in second.stdout
               and exe.read_bytes() == original and ran(exe, env) == "A",
               second.stdout.strip() or second.stderr.strip())

        # -- hit recreates a deleted output --------------------------------
        exe.unlink()
        third = build(env, hello, exe, cwd=work)
        report("hit_restores_output",
               third.returncode == 0 and "cached" in third.stdout
               and exe.is_file() and ran(exe, env) == "A",
               third.stdout.strip())

        # -- a touched source with the same bytes stays a hit --------------
        stamp = time.time() + 5
        os.utime(hello, (stamp, stamp))
        fourth = build(env, hello, exe, cwd=work)
        report("touch_is_hit", fourth.returncode == 0 and "cached" in fourth.stdout,
               fourth.stdout.strip())

        # -- editing the source must miss ----------------------------------
        write(hello, "fn main() {\n    println('B')\n}\n")
        fifth = build(env, hello, exe, cwd=work)
        report("source_edit_miss",
               fifth.returncode == 0 and "cached" not in fifth.stdout
               and ran(exe, env) == "B", fifth.stdout.strip())
        write(hello, "fn main() {\n    println('A')\n}\n")

        # -- module edits and module-directory edits -----------------------
        mod_app = work / "mod_app.v"
        write(mod_app, "import m\n\nfn main() {\n    println(m.tag())\n}\n")
        write(work / "m" / "m.v", "module m\n\npub fn tag() string {\n    return 'one'\n}\n")
        mod_exe = out_dir / ("mod_app" + SUFFIX)
        b1 = build(env, mod_app, mod_exe, cwd=work)
        b2 = build(env, mod_app, mod_exe, cwd=work)
        report("module_warm_hit", b1.returncode == 0 and "cached" in b2.stdout
               and ran(mod_exe, env) == "one", b2.stdout.strip())

        write(work / "m" / "m.v", "module m\n\npub fn tag() string {\n    return 'two'\n}\n")
        b3 = build(env, mod_app, mod_exe, cwd=work)
        report("module_edit_miss", b3.returncode == 0 and "cached" not in b3.stdout
               and ran(mod_exe, env) == "two", b3.stdout.strip())

        b4 = build(env, mod_app, mod_exe, cwd=work)
        write(work / "m" / "extra.v",
              "module m\n\npub fn other() string {\n    return 'x'\n}\n")
        b5 = build(env, mod_app, mod_exe, cwd=work)
        report("module_dir_add_miss",
               b4.returncode == 0 and "cached" in b4.stdout
               and b5.returncode == 0 and "cached" not in b5.stdout
               and ran(mod_exe, env) == "two", b5.stdout.strip())

        # -- flags take part in the key ------------------------------------
        debug1 = build(env, hello, out_dir / ("dbg" + SUFFIX), cwd=work)
        debug2 = build(env, hello, out_dir / ("dbg" + SUFFIX), cwd=work)
        rel1 = build(env, hello, out_dir / ("rel" + SUFFIX), "--release", cwd=work)
        rel2 = build(env, hello, out_dir / ("rel" + SUFFIX), "--release", cwd=work)
        report("flags_are_distinct",
               "cached" not in debug1.stdout and "cached" not in rel1.stdout
               and "cached" in debug2.stdout and "cached" in rel2.stdout,
               f"debug={debug1.stdout.strip()}/{debug2.stdout.strip()} "
               f"release={rel1.stdout.strip()}/{rel2.stdout.strip()}")

        # -- the working directory takes part in the key -------------------
        # Module lookup consults the cwd, so two cwds are two builds.  This is
        # deliberately conservative: sharing across cwds would need a resolved
        # import map before the key could be computed.
        elsewhere = build(env, hello, out_dir / ("cwd" + SUFFIX), cwd=out_dir)
        report("cwd_is_part_of_key", "cached" not in elsewhere.stdout,
               elsewhere.stdout.strip())

        # -- the argv spelling of the source is part of the key ------------
        # Generated C embeds the path as written (`g_argv[1]`), so a relative
        # and an absolute spelling are two products.  Serving one for the
        # other used to break run_cgen_diff_tests.py on tests/ir/propagate.v.
        rel_build = build(env, Path("hello.v"), out_dir / ("rel_path" + SUFFIX), cwd=work)
        abs_build = build(env, hello, out_dir / ("abs_path" + SUFFIX), cwd=work)
        report("spelling_is_part_of_key",
               rel_build.returncode == 0 and abs_build.returncode == 0
               and "cached" not in rel_build.stdout,
               rel_build.stdout.strip())

        # -- a hit must not leave the C runtime next to the executable -----
        report("hit_leaves_no_c_files",
               not (out_dir / "funcs.c").exists()
               and not (out_dir / "messages.h").exists(),
               "cache hit wrote funcs.c/messages.h")

        # -- bypasses ------------------------------------------------------
        no_cache = build(env, hello, exe, "--no-cache", cwd=work)
        no_cache2 = build(env, hello, exe, "--no-cache", cwd=work)
        report("no_cache_flag",
               no_cache.returncode == 0 and no_cache2.returncode == 0
               and "cached" not in no_cache.stdout and "cached" not in no_cache2.stdout,
               no_cache2.stdout.strip())

        keep_c = build(env, hello, out_dir / ("keep" + SUFFIX), "--keep-c", cwd=work)
        report("keep_c_bypasses",
               keep_c.returncode == 0 and "cached" not in keep_c.stdout
               and (out_dir / "keep.c").is_file(), keep_c.stdout.strip())

        env_off = dict(env)
        env_off["VLANG_NO_CACHE"] = "1"
        off = build(env_off, hello, exe, cwd=work)
        report("env_no_cache", off.returncode == 0 and "cached" not in off.stdout,
               off.stdout.strip())

        # -- warnings survive a hit ----------------------------------------
        warn_src = work / "warn.v"
        write(warn_src, "fn main() {\n    x := 1\n    println('w')\n}\n")
        warn_exe = out_dir / ("warn" + SUFFIX)
        w1 = build(env, warn_src, warn_exe, cwd=work)
        w2 = build(env, warn_src, warn_exe, cwd=work)
        report("warning_replayed_on_hit",
               w1.returncode == 0 and w2.returncode == 0
               and "unused variable" in w1.stderr and w1.stderr == w2.stderr
               and "cached" in w2.stdout,
               f"first={w1.stderr.strip()!r} second={w2.stderr.strip()!r}")

        # -- the selected message catalog is part of the key -----------------
        # A translated catalog changes diagnostics, so an entry built with one
        # catalog must never answer a build that asks for another.
        catalog_text = (COMPILER / "messages.inc").read_text(encoding="utf-8")
        zh_catalog = work / "messages.zh.inc"
        write(zh_catalog, catalog_text.replace("unused variable", "unused-variable-zh"))
        env_zh = dict(env)
        env_zh["V001_MESSAGES"] = str(zh_catalog)
        zh = build(env_zh, warn_src, out_dir / ("warn_zh" + SUFFIX), cwd=work)
        en = build(env, warn_src, out_dir / ("warn_en" + SUFFIX), cwd=work)
        report("catalog_is_part_of_key",
               zh.returncode == 0 and en.returncode == 0
               and "unused-variable-zh" in zh.stderr
               and "unused variable" in en.stderr,
               f"zh={zh.stderr.strip()!r} en={en.stderr.strip()!r}")

        # -- a corrupted entry is ignored, not trusted ---------------------
        entries = sorted((cache / "exe").rglob("meta.json"))
        if entries:
            victim = entries[0].parent
            for child in victim.iterdir():
                if child.name != "meta.json":
                    child.unlink()
            rebuilt = build(env, hello, exe, cwd=work)
            report("corrupt_entry_miss",
                   rebuilt.returncode == 0 and "cached" not in rebuilt.stdout,
                   rebuilt.stdout.strip())
        else:
            report("corrupt_entry_miss", False, "no cache entries were written")

        # -- vtcc level: the generated C is cached and revalidated ---------
        c_cache = work / "cache_c"
        c_env = dict(env)
        c_env["VLANG_CACHE_DIR"] = str(c_cache)
        c_out = out_dir / "hello.c"
        r1 = subprocess.run([sys.executable, str(VTCC), str(hello), "-o", str(c_out)],
                            cwd=str(work), env=c_env, capture_output=True, text=True)
        meta = sorted((c_cache / "c").rglob("meta.json"))
        stamp_before = meta[0].stat().st_mtime_ns if meta else 0
        bytes_before = c_out.read_bytes() if c_out.is_file() else b""
        time.sleep(0.02)
        r2 = subprocess.run([sys.executable, str(VTCC), str(hello), "-o", str(c_out)],
                            cwd=str(work), env=c_env, capture_output=True, text=True)
        stamp_after = meta[0].stat().st_mtime_ns if meta else 0
        report("vtcc_c_hit",
               r1.returncode == 0 and r2.returncode == 0 and bool(meta)
               and stamp_before == stamp_after
               and c_out.read_bytes() == bytes_before
               and (out_dir / "funcs.c").is_file()
               and (out_dir / "messages.h").is_file(),
               f"entries={len(meta)} stamp={stamp_before}->{stamp_after}")

        # editing the source must produce fresh C at the vtcc level as well
        write(hello, "fn main() {\n    println('C')\n}\n")
        r3 = subprocess.run([sys.executable, str(VTCC), str(hello), "-o", str(c_out)],
                            cwd=str(work), env=c_env, capture_output=True, text=True)
        report("vtcc_source_edit_miss",
               r3.returncode == 0 and c_out.read_bytes() != bytes_before,
               f"rc={r3.returncode} stderr={r3.stderr.strip()}")

        # -- maintenance commands ------------------------------------------
        stat = subprocess.run([sys.executable, str(VCACHE), "--stats", "--dir", str(cache)],
                              env=env, capture_output=True, text=True)
        cleared = subprocess.run([sys.executable, str(VCACHE), "--clear", "--dir", str(cache)],
                                 env=env, capture_output=True, text=True)
        after = subprocess.run([sys.executable, str(VCACHE), "--stats", "--dir", str(cache)],
                               env=env, capture_output=True, text=True)
        report("stats_and_clear",
               stat.returncode == 0 and "entries" in stat.stdout
               and cleared.returncode == 0 and "entries" in cleared.stdout
               and after.returncode == 0 and after.stdout.startswith("cache: 0 entries"),
               f"stats={stat.stdout.strip()} after={after.stdout.strip()}")

    print()
    if failed:
        print(f"{failed} of {passed + failed} failed (build cache)")
        return 1
    print(f"{passed} passed, 0 failed (build cache)")
    return 0


if __name__ == "__main__":
    sys.exit(main())