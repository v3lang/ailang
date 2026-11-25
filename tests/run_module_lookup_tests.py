#!/usr/bin/env python3
"""Module lookup order: stdlib vlib, current directory, project root."""

from __future__ import annotations

import shutil
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
COMPILER = ROOT / "vlib" / "compiler"
sys.path.insert(0, str(COMPILER))

from modules import Loader  # noqa: E402


def make_module(directory: Path, name: str = "probe") -> Path:
    package = directory / name
    package.mkdir(parents=True, exist_ok=True)
    source = package / "probe.v"
    source.write_text(f"module {name}\n\npub fn value() int {{\n\treturn 1\n}}\n", encoding="utf-8")
    return source


def main() -> int:
    failures = 0
    with tempfile.TemporaryDirectory(prefix="vlang-module-lookup-") as temporary:
        base = Path(temporary)
        project = base / "project"
        project.mkdir()
        entry = project / "main.v"
        entry.write_text("module main\n\nfn main() {}\n", encoding="utf-8")
        stdlib = base / "vlib"
        current = base / "cwd"
        root_source = make_module(project)
        cwd_source = make_module(current)
        stdlib_source = make_module(stdlib)

        loader = Loader(str(entry), stdlib_root=stdlib, cwd=current)

        def expect(label: str, source: Path) -> None:
            nonlocal failures
            files = loader._module_files("probe")
            if len(files) != 1 or files[0].resolve() != source.resolve():
                print(f"FAIL {label}: got {[str(f) for f in files]}")
                failures += 1
            else:
                print(f"PASS {label} -> {source}")

        expect("stdlib vlib wins", stdlib_source)
        stdlib_source.unlink()
        expect("current directory wins", cwd_source)
        cwd_source.unlink()
        expect("project root wins", root_source)
        root_source.unlink()
        package_source = make_module(project / "modules")
        expect("project modules fallback", package_source)
        shutil.rmtree(package_source.parent)
        shutil.rmtree(stdlib_source.parent, ignore_errors=True)
        shutil.rmtree(cwd_source.parent, ignore_errors=True)
        shutil.rmtree(root_source.parent, ignore_errors=True)

        try:
            loader._module_files("probe")
        except ValueError as exc:
            if "not found under search roots" not in str(exc):
                print(f"FAIL missing module: got {exc}")
                failures += 1
            else:
                print("PASS missing module reports search roots")
        else:
            print("FAIL missing module: no error")
            failures += 1

        if failures:
            print(f"{failures} failed")
            return 1
    print("5 passed, 0 failed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
