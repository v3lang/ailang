#!/usr/bin/env python3
"""Content-addressed build cache for the C backend.

Compiling the same file twice is the normal case here: the differential
harnesses replay 180 corpus programs, `run_selfhost_tests.py` generates the
same `codegen.c` three times, and manual debugging of one function usually
means "edit one line, rebuild, look at the same output".  TCC compiles
`hello.v` in 23 ms, so the expensive part is the front end, not the linker --
a cache that skips both is the only thing that pays.

What the key covers
-------------------
The key is a digest over the compiler's own Python sources, the C runtime that
is ``#include``-ed into every program, the entry file's bytes, the absolute
entry path, the working directory (module lookup consults it), the build flags
and the identity of the resolved C compiler.  Any compiler edit therefore
invalidates every entry by construction -- there is no "forgot to bump the
cache version" failure mode.

What the entry records
----------------------
A key alone is not enough for correctness: ``import foo`` pulls files the entry
file never mentions.  So every entry also stores the files the build actually
read (the import graph, plus ``v.mod`` when present) and a digest of each of
those directories.  A hit is served only when all of them still hash the same,
which catches "edited a module", "added a file to a module directory" and
"deleted a module" even though the entry file itself did not change.

What is not cached
------------------
Failed builds.  A successful build that emitted warnings is cached together
with its warning text and the text is replayed verbatim on a hit, so nothing
the user needs to see is swallowed; a failed build never reaches the store
because there is no artifact to replay.

Layout
------
    <root>/<kind>/<key[:2]>/<key>/meta.json   schema, artifacts, deps, dirs
    <root>/<kind>/<key[:2]>/<key>/<artifact>  one file per product

``meta.json`` is written last, so a directory without it is an incomplete
write and is ignored.

Environment
-----------
``VLANG_CACHE_DIR``  relocate the cache (default: ``<repo>/.cache/build``)
``VLANG_NO_CACHE``   set to 1 to disable the cache entirely

CLI
---
    python vlib/compiler/vcache.py --stats
    python vlib/compiler/vcache.py --clear
"""

from __future__ import annotations

import hashlib
import json
import os
import shutil
import sys
import tempfile
from pathlib import Path
from typing import Dict, List, Optional, Sequence, Tuple

from version import VERSION

ROOT = Path(__file__).resolve().parents[2]
HERE = Path(__file__).resolve().parent
RUNTIME_DIR = HERE / "crt"

SCHEMA = 1
META = "meta.json"
MAIN_ARTIFACT = "main.bin"
ENV_DIR = "VLANG_CACHE_DIR"
ENV_OFF = "VLANG_NO_CACHE"

EXE_KIND = "exe"
C_KIND = "c"


def _msg(key: str, **kwargs: object) -> str:
    """Fetch a catalog string; front is imported lazily to keep hits cheap."""
    from front import msg

    return msg(key, **kwargs) if kwargs else msg(key)


# --------------------------------------------------------------- primitives
def enabled() -> bool:
    """Cache is on by default; VLANG_NO_CACHE=1 turns it off."""
    return os.environ.get(ENV_OFF, "").strip() not in ("1", "true", "yes", "on")


def cache_root(override: Optional[str | Path] = None) -> Path:
    if override is not None:
        return Path(override)
    from_env = os.environ.get(ENV_DIR, "").strip()
    if from_env:
        return Path(from_env)
    return ROOT / ".cache" / "build"


def file_digest(path: Path) -> str:
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 16), b""):
            digest.update(chunk)
    return digest.hexdigest()


def dir_digest(directory: Path) -> str:
    """Digest of the ``*.v`` file set of one directory (names + contents).

    Adding, removing or editing a file in a module directory must invalidate
    the modules that live there, even when no single tracked file changed.
    """
    digest = hashlib.sha256()
    if not directory.is_dir():
        digest.update(b"<missing>")
        return digest.hexdigest()
    try:
        entries = sorted(p for p in directory.glob("*.v") if p.is_file())
    except OSError:
        digest.update(b"<unreadable>")
        return digest.hexdigest()
    for path in entries:
        digest.update(path.name.encode("utf-8") + b"\0")
        try:
            digest.update(file_digest(path).encode("ascii") + b"\0")
        except OSError:
            digest.update(b"<unreadable>\0")
    return digest.hexdigest()


_compiler_digest: Optional[str] = None


def compiler_digest() -> str:
    """Digest over every compiler source and every runtime file."""
    global _compiler_digest
    if _compiler_digest is not None:
        return _compiler_digest
    digest = hashlib.sha256()
    files: List[Path] = sorted(HERE.glob("*.py"))
    catalog = HERE / "messages.inc"
    if catalog.is_file():
        files.append(catalog)
    files += sorted(p for p in RUNTIME_DIR.rglob("*") if p.is_file())
    for path in files:
        try:
            rel = path.relative_to(ROOT).as_posix()
        except ValueError:
            rel = path.name
        digest.update(rel.encode("utf-8") + b"\0")
        digest.update(file_digest(path).encode("ascii") + b"\0")
    _compiler_digest = digest.hexdigest()
    return _compiler_digest


def catalog_digest() -> str:
    """Digest of the message catalog actually in use (``V001_MESSAGES``)."""
    selected = Path(os.environ.get("V001_MESSAGES", "messages.inc"))
    path = selected if selected.is_absolute() else HERE / selected
    try:
        return file_digest(path)
    except OSError:
        return "<missing>"


# ------------------------------------------------------------------- the key
def build_key(kind: str, src: Path, flags: Dict[str, str]) -> str:
    """Digest of everything that can change the product of this build."""
    record = {
        "schema": SCHEMA,
        "kind": kind,
        "version": VERSION,
        "compiler": compiler_digest(),
        "catalog": catalog_digest(),
        "src": str(Path(src).resolve()),
        # The generated C embeds the source path spelling as it was given
        # (`g_argv[1]`), so "tests/ir/x.v" and its absolute form are two
        # different products even though they resolve to the same file.
        "src_arg": str(src),
        "cwd": str(Path.cwd().resolve()),
        "flags": dict(sorted(flags.items())),
    }
    digest = hashlib.sha256(
        json.dumps(record, sort_keys=True, ensure_ascii=False).encode("utf-8"))
    digest.update(b"\0source\0")
    try:
        digest.update(file_digest(Path(src)).encode("ascii"))
    except OSError:
        digest.update(b"<missing>")
    return digest.hexdigest()


def entry_dir(root: Path, kind: str, key: str) -> Path:
    return root / kind / key[:2] / key


# -------------------------------------------------------------- lookup/store
def _dep_records(deps: Sequence[str]) -> Tuple[List[Dict[str, str]], List[Dict[str, str]]]:
    files: Dict[str, str] = {}
    dirs: Dict[str, str] = {}
    for item in deps:
        path = Path(item)
        try:
            resolved = path.resolve()
            files[str(resolved)] = file_digest(resolved)
        except OSError:
            continue
        parent = str(resolved.parent)
        if parent not in dirs:
            dirs[parent] = dir_digest(resolved.parent)
    return ([{"path": p, "sha256": d} for p, d in sorted(files.items())],
            [{"path": p, "digest": d} for p, d in sorted(dirs.items())])


def lookup(root: Path, kind: str, key: str) -> Optional[Path]:
    """Return the entry directory when it is complete and still fresh."""
    entry = entry_dir(root, kind, key)
    try:
        meta = json.loads((entry / META).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None
    if meta.get("schema") != SCHEMA or meta.get("key") != key:
        return None
    artifacts = meta.get("artifacts") or []
    if not artifacts:
        return None
    for name in artifacts:
        if not (entry / name).is_file():
            return None
    for dep in meta.get("deps") or []:
        path = Path(dep.get("path", ""))
        if not path.is_file():
            return None
        try:
            if file_digest(path) != dep.get("sha256"):
                return None
        except OSError:
            return None
    for directory in meta.get("dirs") or []:
        if dir_digest(Path(directory.get("path", ""))) != directory.get("digest"):
            return None
    return entry


def store(root: Path, kind: str, key: str, artifacts: Sequence[Tuple[str, Path]],
          deps: Sequence[str], stderr: str = "") -> Optional[Path]:
    """Record a completed build, including the warnings it printed."""
    entry = entry_dir(root, kind, key)
    try:
        entry.parent.mkdir(parents=True, exist_ok=True)
    except OSError as exc:
        print(_msg("msg_cache_write") + str(exc), file=sys.stderr)
        return None
    stage = Path(tempfile.mkdtemp(prefix=".stage-", dir=str(entry.parent)))
    try:
        names: List[str] = []
        for name, path in artifacts:
            if not path.is_file():
                raise OSError(f"{path}: missing artifact")
            shutil.copy2(path, stage / name)
            names.append(name)
        deps_files, deps_dirs = _dep_records(deps)
        meta = {
            "schema": SCHEMA,
            "kind": kind,
            "key": key,
            "version": VERSION,
            "artifacts": names,
            "deps": deps_files,
            "dirs": deps_dirs,
            "stderr": stderr,
        }
        (stage / META).write_text(
            json.dumps(meta, indent=1, sort_keys=True), encoding="utf-8")
        if entry.exists():
            shutil.rmtree(entry, ignore_errors=True)
        os.replace(stage, entry)
        return entry
    except OSError as exc:
        shutil.rmtree(stage, ignore_errors=True)
        print(_msg("msg_cache_write") + str(exc), file=sys.stderr)
        return None


def restore(entry: Path, out: Path, replay: bool = True) -> str:
    """Copy an entry's artifacts to their build locations.

    ``MAIN_ARTIFACT`` goes to ``out``; every other artifact keeps its name and
    lands next to it (``funcs.c``, ``messages.h`` for the C kind).  The
    warnings recorded with the build are returned (and printed when
    ``replay`` is set) so a hit looks exactly like the original run.
    """
    meta = json.loads((entry / META).read_text(encoding="utf-8"))
    out.parent.mkdir(parents=True, exist_ok=True)
    for name in meta.get("artifacts") or []:
        source = entry / name
        target = out if name == MAIN_ARTIFACT else out.parent / name
        shutil.copyfile(source, target)
        if name == MAIN_ARTIFACT:
            # A cache hit still counts as "we just produced this file"; keep
            # mtime fresh so timestamp-based tooling behaves as expected.
            try:
                os.utime(target, None)
            except OSError:
                pass
            if os.name != "nt":
                # A cached executable must come back executable; copyfile does
                # not carry the mode over, only copy2 does.
                try:
                    os.chmod(target, 0o755)
                except OSError:
                    pass
        elif os.name != "nt":
            try:
                os.chmod(target, 0o644)
            except OSError:
                pass
    recorded = meta.get("stderr") or ""
    if replay and recorded:
        sys.stderr.write(recorded)
    return recorded


def deps_of(entry: Path) -> List[str]:
    """Dependency paths recorded with an entry, in stored order."""
    try:
        meta = json.loads((entry / META).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return []
    return [d.get("path", "") for d in meta.get("deps") or []]


# ---------------------------------------------------------------- maintenance
def stats(root: Path) -> Tuple[int, int]:
    entries = 0
    total = 0
    if not root.is_dir():
        return (0, 0)
    for meta_path in root.rglob(META):
        try:
            json.loads(meta_path.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            continue
        entries += 1
        for path in meta_path.parent.iterdir():
            if path.is_file():
                try:
                    total += path.stat().st_size
                except OSError:
                    pass
    return (entries, total)


def clear(root: Path) -> Tuple[int, int]:
    entries, total = stats(root)
    if root.is_dir():
        shutil.rmtree(root, ignore_errors=True)
    return (entries, total)


def main(argv: Optional[List[str]] = None) -> int:
    args = sys.argv[1:] if argv is None else argv
    usage = "usage: vcache.py [--stats] [--clear] [--dir PATH]"
    root = cache_root()
    action = "--stats"
    i = 0
    while i < len(args):
        if args[i] in ("-h", "--help"):
            print(usage, file=sys.stderr)
            return 2
        if args[i] in ("--stats", "--clear"):
            action = args[i]
            i += 1
        elif args[i] == "--dir" and i + 1 < len(args):
            root = Path(args[i + 1])
            i += 2
        else:
            print(usage, file=sys.stderr)
            return 2
    if action == "--clear":
        entries, total = clear(root)
        print(_msg("msg_cache_clear", entries=entries, bytes=total, path=str(root)))
        return 0
    entries, total = stats(root)
    print(_msg("msg_cache_stats", entries=entries, bytes=total, path=str(root)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
