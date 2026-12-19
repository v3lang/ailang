#!/usr/bin/env python3
"""`v` command: scaffold a project, then build and run it with one command.

    python vlib/compiler/vcmd.py new blog
    python vlib/compiler/vcmd.py run blog -port 8080
    python vlib/compiler/vcmd.py build blog --release

`vcc.py` stays the compiler driver; this file only knows about project layout
(`v.mod` + `main.v`), where the binary goes (`.build/` for `run`, `bin/` for
`build`) and how to launch it with the application's own arguments after `--`.

Sources of truth:
    project root   → the nearest ancestor with `v.mod` (else the dir with main.v)
    project name   → `name:` in `v.mod`, falling back to the directory name
    entry point    → `<root>/main.v`
"""

from __future__ import annotations

import os
import re
import subprocess
import sys
from pathlib import Path

import vcc
import vcmd_msgs as msgs

HERE = Path(__file__).resolve().parent
TEMPLATE = HERE / "templates" / "new_app"
IS_WINDOWS = os.name == "nt"
EXE_SUFFIX = ".exe" if IS_WINDOWS else ""
BUILD_DIR = ".build"

NAME_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")
VMOD_NAME_RE = re.compile(r"name\s*:\s*['\"]([^'\"]*)['\"]")

# Template file -> destination in the new project. `gitignore` ships without
# its dot so the template directory stays visible in plain file listings.
TEMPLATE_FILES = (
    ("v.mod", "v.mod"),
    ("main.v", "main.v"),
    ("README.md", "README.md"),
    ("gitignore", ".gitignore"),
    ("v.bat", "v.bat"),
    ("v.sh", "v.sh"),
)

CC_CHOICES = ("auto", "tcc", "gcc", "clang")


def die(key: str, **fields: object) -> None:
    print(msgs.fill(msgs.ERRS[key], **fields), file=sys.stderr)
    raise SystemExit(2)


def write_text(path: Path, text: str, crlf: bool = False) -> None:
    newline = "\r\n" if crlf else "\n"
    with open(path, "w", encoding="utf-8", newline=newline) as handle:
        handle.write(text)


# --- new -------------------------------------------------------------------

def render(text: str, name: str) -> str:
    return (text.replace("__NAME__", name)
                .replace("__VCMD__", str(Path(__file__).resolve()))
                .replace("__PYTHON__", sys.executable))


def cmd_new(argv: list[str]) -> int:
    if not argv:
        die("no_name")
    name = argv[0]
    if len(argv) > 1:
        die("too_many_args", extra=" ".join(argv[1:]))
    if not NAME_RE.match(name):
        die("bad_name", name=name)
    dest = Path.cwd() / name
    if dest.exists():
        die("exists", path=str(dest))
    dest.mkdir(parents=True)
    for src_name, dst_name in TEMPLATE_FILES:
        src = TEMPLATE / src_name
        if not src.is_file():
            die("no_entry", path=str(src))
        target = dest / dst_name
        write_text(target, render(src.read_text(encoding="utf-8"), name),
                   crlf=dst_name.endswith(".bat"))
        if dst_name == "v.sh" and not IS_WINDOWS:
            target.chmod(0o755)
    print(msgs.fill(msgs.OK_NEW, name=name, path=str(dest)))
    return 0


# --- project discovery ------------------------------------------------------

def project_root(arg: str | None) -> Path:
    start = Path(arg) if arg else Path.cwd()
    if not start.exists():
        die("no_such_dir", path=str(start))
    if start.is_file():
        start = start.parent
    start = start.resolve()
    for cand in (start, *start.parents):
        if (cand / "v.mod").is_file():
            return cand
    if (start / "main.v").is_file():
        return start
    die("no_project", path=str(start))
    return start  # unreachable, keeps type checkers happy


def project_name(root: Path) -> str:
    vmod = root / "v.mod"
    if vmod.is_file():
        match = VMOD_NAME_RE.search(vmod.read_text(encoding="utf-8"))
        if match and match.group(1).strip():
            return match.group(1).strip()
    return root.name


def entry_file(root: Path) -> Path:
    entry = root / "main.v"
    if not entry.is_file():
        die("no_entry", path=str(entry))
    return entry


# --- run / build ------------------------------------------------------------

def parse_args(argv: list[str], allow_out: bool) -> dict[str, object]:
    """Split `v`'s own flags from the application's arguments.

    For `run` the first unknown token starting with `-` starts pass-through
    mode, so `v run -port 8080` forwards both tokens instead of taking `8080`
    as the project directory.
    """
    opts: dict[str, object] = {
        "release": False, "no_cache": False, "cc": None,
        "out": None, "target": None, "passthru": [],
    }
    passthru: list[str] = []
    i = 0
    while i < len(argv):
        token = argv[i]
        if token == "--":
            passthru.extend(argv[i + 1:])
            break
        if token == "--release":
            opts["release"] = True
        elif token == "--no-cache":
            opts["no_cache"] = True
        elif token == "--cc":
            if i + 1 >= len(argv):
                die("no_value", opt="--cc")
            opts["cc"] = argv[i + 1]
            i += 1
        elif token.startswith("--cc="):
            opts["cc"] = token.split("=", 1)[1]
        elif allow_out and token in ("-o", "--out"):
            if i + 1 >= len(argv):
                die("no_value", opt=token)
            opts["out"] = argv[i + 1]
            i += 1
        elif allow_out and token.startswith("--out="):
            opts["out"] = token.split("=", 1)[1]
        elif opts["target"] is None and not token.startswith("-"):
            opts["target"] = token
        elif not allow_out:
            passthru.append(token)
            passthru.extend(argv[i + 1:])
            break
        else:
            die("unknown_opt", opt=token)
        i += 1
    opts["passthru"] = passthru
    return opts


def build_flags(opts: dict[str, object]) -> list[str]:
    flags: list[str] = []
    if opts["release"]:
        flags.append("--release")
    if opts["no_cache"]:
        flags.append("--no-cache")
    cc = opts["cc"]
    if cc is not None:
        if cc not in CC_CHOICES:
            die("cc_bad", value=cc)
        flags += ["--cc", str(cc)]
    return flags


def compile_project(root: Path, out: Path, flags: list[str]) -> None:
    entry = entry_file(root)
    out.parent.mkdir(parents=True, exist_ok=True)
    if out.exists():
        try:
            out.unlink()
        except OSError:
            die("exe_busy", path=str(out))
    rc = vcc.main([str(entry), "-o", str(out)] + flags)
    if rc != 0:
        die("build_failed", code=str(rc))


def cmd_run(argv: list[str]) -> int:
    opts = parse_args(argv, allow_out=False)
    root = project_root(opts["target"])  # type: ignore[arg-type]
    name = project_name(root)
    out = root / BUILD_DIR / (name + EXE_SUFFIX)
    print(f"v: building {name} -> {out}")
    compile_project(root, out, build_flags(opts))
    print(f"v: running {out}")
    try:
        return subprocess.call([str(out)] + list(opts["passthru"]), cwd=str(root))
    except KeyboardInterrupt:
        return 130
    except OSError as exc:
        print(f"v: error: cannot run {out}: {exc}", file=sys.stderr)
        return 2


def cmd_build(argv: list[str]) -> int:
    opts = parse_args(argv, allow_out=True)
    root = project_root(opts["target"])  # type: ignore[arg-type]
    name = project_name(root)
    out = Path(opts["out"]) if opts["out"] else root / "bin" / (name + EXE_SUFFIX)
    compile_project(root, out, build_flags(opts))
    print(msgs.fill(msgs.OK_BUILD, path=str(out)))
    return 0


# --- entry ------------------------------------------------------------------

def main(argv: list[str] | None = None) -> int:
    argv = list(sys.argv[1:] if argv is None else argv)
    if not argv:
        print(msgs.USAGE)
        return 0
    cmd, rest = argv[0], argv[1:]
    if cmd == "new":
        return cmd_new(rest)
    if cmd == "run":
        return cmd_run(rest)
    if cmd == "build":
        return cmd_build(rest)
    if cmd in ("-v", "--version", "version"):
        print(f"vlang {vcc.VERSION}")
        return 0
    if cmd in ("-h", "--help", "help"):
        print(msgs.USAGE)
        return 0
    die("unknown_cmd", cmd=cmd)
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
