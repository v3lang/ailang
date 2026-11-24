#!/usr/bin/env python3
"""Download and install the local toolchains used by vlang.

Supported platforms:
  Windows x86_64: TinyCC 0.9.27 and w64devkit GCC 15.2 (py-win-x86-64-gcc)
  Linux x86_64:   TinyCC 0.9.27 built from source when no tcc is available

Only Python's standard library is used. Every download is pinned to a
SHA-256 digest. Existing installations are skipped unless --force is given.

Examples:
  python scripts/setup_tools.py --check
  python scripts/setup_tools.py
  python scripts/setup_tools.py --tcc-only
  python scripts/setup_tools.py --force
  python3 scripts/setup_tools.py --check
"""

from __future__ import annotations

import argparse
import hashlib
import os
import platform
import shutil
import subprocess
import sys
import tarfile
import tempfile
import urllib.error
import urllib.request
import zipfile
from pathlib import Path
from typing import Iterable

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_PREFIX = ROOT / "third"

TCC_VERSION = "0.9.27"
TCC_WIN_URLS = (
    "https://download.savannah.gnu.org/releases/tinycc/tcc-0.9.27-win64-bin.zip",
    "https://download-mirror.savannah.gnu.org/releases/tinycc/tcc-0.9.27-win64-bin.zip",
    "https://download.savannah.nongnu.org/releases/tinycc/tcc-0.9.27-win64-bin.zip",
)
TCC_WIN_SHA256 = "34a721949a2583fdff725312da092fa0f5f1f284b702e6f811c6954714faabb2"
TCC_SRC_URLS = (
    "https://download.savannah.gnu.org/releases/tinycc/tcc-0.9.27.tar.bz2",
    "https://download-mirror.savannah.gnu.org/releases/tinycc/tcc-0.9.27.tar.bz2",
    "https://download.savannah.nongnu.org/releases/tinycc/tcc-0.9.27.tar.bz2",
)
TCC_SRC_SHA256 = "de23af78fca90ce32dff2dd45b3432b2334740bb9bb7b05bf60fdbfc396ceb9c"

PYGCC_PACKAGE = "py-win-x86-64-gcc"
PYGCC_VERSION = "0.1.2"
PYGCC_SHA256 = "25573c28e48dff095b10d88997f865b32d3dff0987bd130117f7c25ba65f62e0"
PYGCC_ROOT = Path("pygcc")
PYGCC_DATA = Path("py_win_x86_64_gcc") / "data_pack"
PYGCC_W64DEVKIT = "w64devkit-x64-2.7.0.7z.exe"


class SetupError(RuntimeError):
    """A toolchain setup step failed."""


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def download(urls: Iterable[str], destination: Path, expected: str, label: str) -> None:
    """Download the first URL that matches the expected SHA-256."""
    destination.parent.mkdir(parents=True, exist_ok=True)
    errors: list[str] = []
    for url in urls:
        temporary = destination.with_name(destination.name + ".part")
        try:
            print(f"download {label}: {url}")
            request = urllib.request.Request(
                url,
                headers={"User-Agent": "vlang-setup-tools/1"},
            )
            with urllib.request.urlopen(request, timeout=60) as response:
                with temporary.open("wb") as output:
                    shutil.copyfileobj(response, output)
            actual = sha256_file(temporary)
            if actual.lower() != expected.lower():
                raise SetupError(
                    f"{label}: SHA-256 mismatch for {url}: "
                    f"expected {expected}, got {actual}"
                )
            temporary.replace(destination)
            print(f"verified {label}: {actual}")
            return
        except (OSError, urllib.error.URLError, SetupError) as exc:
            errors.append(f"{url}: {exc}")
            temporary.unlink(missing_ok=True)
    raise SetupError(
        f"could not download {label} from any mirror:\n  "
        + "\n  ".join(errors)
        + "\nPlace the file manually under the target directory, or pass a custom URL."
    )


def run(command: list[str], cwd: Path | None = None, env: dict[str, str] | None = None) -> None:
    print("+ " + " ".join(command))
    try:
        subprocess.run(command, cwd=cwd, env=env, check=True)
    except FileNotFoundError as exc:
        raise SetupError(f"required command not found: {command[0]}") from exc
    except subprocess.CalledProcessError as exc:
        raise SetupError(f"command failed with exit code {exc.returncode}: {command[0]}") from exc


def first_version_line(executable: Path, arguments: list[str]) -> str:
    try:
        result = subprocess.run(
            [str(executable), *arguments],
            capture_output=True,
            text=True,
            timeout=20,
            errors="replace",
        )
        output = (result.stdout or result.stderr).strip().splitlines()
        return output[0] if output else "unknown version"
    except (OSError, subprocess.SubprocessError):
        return "unknown version"


def local_tcc_path(prefix: Path) -> Path:
    name = "tcc.exe" if platform.system() == "Windows" else "tcc"
    return prefix / "tcc" / name


def find_tcc(prefix: Path) -> Path | None:
    environment = os.environ.get("TCC")
    if environment:
        candidate = Path(environment)
        if candidate.is_file():
            return candidate
    local = local_tcc_path(prefix)
    if local.is_file() and os.access(local, os.X_OK):
        return local
    found = shutil.which("tcc")
    return Path(found) if found else None


def local_gcc_path(prefix: Path) -> Path | None:
    candidates = [
        prefix / PYGCC_ROOT / PYGCC_DATA / "w64devkit" / "bin" / "gcc.exe",
        prefix / "w64devkit" / "bin" / "gcc.exe",
    ]
    if platform.system() != "Windows":
        candidates = []
    for candidate in candidates:
        if candidate.is_file():
            return candidate
    found = shutil.which("gcc")
    return Path(found) if found else None


def install_tcc_windows(prefix: Path, force: bool, url_override: str | None) -> None:
    destination = prefix / "tcc"
    executable = destination / "tcc.exe"
    if executable.is_file() and (destination / "include").is_dir() and not force:
        print(f"TCC: already installed at {executable}")
        return

    with tempfile.TemporaryDirectory(prefix="vlang-tcc-") as temporary:
        archive = Path(temporary) / "tcc.zip"
        urls = (url_override,) if url_override else TCC_WIN_URLS
        download(urls, archive, TCC_WIN_SHA256, f"TinyCC {TCC_VERSION} win64")
        extracted = Path(temporary) / "extract"
        with zipfile.ZipFile(archive) as zip_file:
            zip_file.extractall(extracted)
        candidates = list(extracted.rglob("tcc.exe"))
        if not candidates:
            raise SetupError("TinyCC archive does not contain tcc.exe")
        source = candidates[0].parent
        destination.mkdir(parents=True, exist_ok=True)
        shutil.copytree(source, destination, dirs_exist_ok=True)

    if not executable.is_file() or not (destination / "include").is_dir():
        raise SetupError(f"TinyCC installation is incomplete: {destination}")


def install_tcc_linux(
    prefix: Path,
    force: bool,
    url_override: str | None,
    jobs: int,
) -> None:
    local = prefix / "tcc" / "tcc"
    if local.is_file() and os.access(local, os.X_OK) and not force:
        print(f"TCC: already installed at {local}")
        return

    environment_tcc = os.environ.get("TCC")
    if environment_tcc and Path(environment_tcc).is_file() and not force:
        print(f"TCC: using TCC from environment at {environment_tcc}")
        return

    system_tcc = shutil.which("tcc")
    if system_tcc and not force:
        print(f"TCC: system tcc found at {system_tcc}; skipping local build (use --force to build local)")
        return

    compiler = shutil.which("gcc") or shutil.which("cc")
    if not compiler:
        raise SetupError(
            "building TinyCC requires gcc or cc; install a C compiler, "
            "or install tcc through your package manager"
        )

    with tempfile.TemporaryDirectory(prefix="vlang-tcc-") as temporary:
        archive = Path(temporary) / f"tcc-{TCC_VERSION}.tar.bz2"
        urls = (url_override,) if url_override else TCC_SRC_URLS
        download(urls, archive, TCC_SRC_SHA256, f"TinyCC {TCC_VERSION} source")
        source_root = Path(temporary) / "source"
        source_root.mkdir()
        with tarfile.open(archive, "r:bz2") as tar_file:
            tar_file.extractall(source_root)
        source = source_root / f"tcc-{TCC_VERSION}"
        if not (source / "configure").is_file():
            raise SetupError(f"TinyCC source tree is incomplete: {source}")

        # TinyCC 0.9.27's bcheck.c uses __malloc_hook, removed in glibc 2.34.
        # BCHECK_O= omits bcheck from libtcc1.a on modern build hosts.
        environment = os.environ.copy()
        environment["CC"] = compiler
        run(
            ["./configure", f"--prefix={prefix}", "--disable-static"],
            cwd=source,
            env=environment,
        )
        run(["make", f"-j{jobs}", "BCHECK_O="], cwd=source, env=environment)
        run(["make", "install", "BCHECK_O="], cwd=source, env=environment)

    installed = prefix / "bin" / "tcc"
    if not installed.is_file():
        raise SetupError(f"TinyCC installation is incomplete: {installed}")
    wrapper = prefix / "tcc" / "tcc"
    wrapper.parent.mkdir(parents=True, exist_ok=True)
    wrapper.write_text(
        '#!/bin/sh\nexec "$(dirname "$0")/../bin/tcc" "$@"\n',
        encoding="utf-8",
    )
    wrapper.chmod(0o755)
    if not wrapper.is_file() or not os.access(wrapper, os.X_OK):
        raise SetupError(f"TinyCC wrapper is not executable: {wrapper}")


def install_pygcc(prefix: Path, force: bool) -> None:
    if platform.system() != "Windows":
        raise SetupError("py-win-x86-64-gcc is a Windows-only toolchain")
    gcc = local_gcc_path(prefix)
    if gcc and gcc.is_file() and "pygcc" in gcc.parts and not force:
        print(f"GCC: already installed at {gcc}")
        return

    prefix.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="vlang-pygcc-") as temporary:
        wheel_dir = Path(temporary) / "wheels"
        wheel_dir.mkdir()
        run(
            [
                sys.executable,
                "-m",
                "pip",
                "download",
                "--no-deps",
                "--dest",
                str(wheel_dir),
                f"{PYGCC_PACKAGE}=={PYGCC_VERSION}",
            ]
        )
        wheels = list(wheel_dir.glob("*.whl"))
        if not wheels:
            raise SetupError("pip download did not produce a wheel")
        wheel = wheels[0]
        actual = sha256_file(wheel)
        if actual.lower() != PYGCC_SHA256.lower():
            raise SetupError(
                f"{wheel.name}: SHA-256 mismatch: expected {PYGCC_SHA256}, got {actual}"
            )
        print(f"verified {PYGCC_PACKAGE} wheel: {actual}")

        if force:
            root = prefix / PYGCC_ROOT
            package = root / "py_win_x86_64_gcc"
            if package.is_dir():
                shutil.rmtree(package)
            for info in root.glob("py_win_x86_64_gcc-*.dist-info"):
                if info.is_dir():
                    shutil.rmtree(info)

        target = prefix / PYGCC_ROOT
        run(
            [
                sys.executable,
                "-m",
                "pip",
                "install",
                "--no-deps",
                "--no-index",
                "--target",
                str(target),
                str(wheel),
            ]
        )

        data = target / PYGCC_DATA
        seven_zip = data / "7zr.exe"
        archive = data / PYGCC_W64DEVKIT
        if not seven_zip.is_file() or not archive.is_file():
            raise SetupError(f"pygcc data pack is incomplete: {data}")
        run([str(seven_zip), "x", str(archive), f"-o{data}", "-y"])

    gcc = local_gcc_path(prefix)
    if gcc is None:
        raise SetupError("pygcc installation did not produce gcc.exe")


def status_line(label: str, path: Path | None, version_args: list[str]) -> bool:
    if path is None:
        print(f"{label:4} MISSING")
        return False
    version = first_version_line(path, version_args)
    print(f"{label:4} OK      {path} ({version})")
    return True


def check(prefix: Path, tcc_only: bool, gcc_only: bool) -> int:
    print(f"repo:     {ROOT}")
    print(f"platform: {platform.system()} {platform.machine()}")
    print(f"prefix:   {prefix}")
    ok = True
    if not gcc_only:
        ok = status_line("tcc", find_tcc(prefix), ["-v"]) and ok
    if not tcc_only:
        ok = status_line("gcc", local_gcc_path(prefix), ["--version"]) and ok
    if not ok:
        print("\nMissing tools. Run without --check to install them.")
        return 1
    print("\nAll requested tools are available.")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Download and install local toolchains for vlang.",
    )
    parser.add_argument(
        "--check",
        action="store_true",
        help="report tool status without downloading anything",
    )
    parser.add_argument(
        "--force",
        action="store_true",
        help="reinstall even when the tool already exists",
    )
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--tcc-only", action="store_true", help="install only TinyCC")
    group.add_argument("--gcc-only", action="store_true", help="install only GCC")
    parser.add_argument(
        "--prefix",
        default=str(DEFAULT_PREFIX),
        help="directory for local toolchains (default: third/)",
    )
    parser.add_argument(
        "--jobs",
        type=int,
        default=max(os.cpu_count() or 1, 1),
        help="parallel make jobs for the Linux TinyCC build",
    )
    parser.add_argument(
        "--tcc-url",
        help="override the TinyCC Windows archive URL (checksum is still verified)",
    )
    parser.add_argument(
        "--tcc-src-url",
        help="override the TinyCC source archive URL (checksum is still verified)",
    )
    args = parser.parse_args(argv)
    prefix = Path(args.prefix).expanduser().resolve()

    if args.check:
        return check(prefix, args.tcc_only, args.gcc_only)

    prefix.mkdir(parents=True, exist_ok=True)
    system = platform.system()
    try:
        if system == "Windows":
            if not args.gcc_only:
                install_tcc_windows(prefix, args.force, args.tcc_url)
            if not args.tcc_only:
                install_pygcc(prefix, args.force)
        elif system == "Linux":
            if not args.gcc_only:
                install_tcc_linux(
                    prefix,
                    args.force,
                    args.tcc_src_url,
                    max(args.jobs, 1),
                )
            if not args.tcc_only:
                gcc = local_gcc_path(prefix)
                if gcc:
                    print(f"GCC: available at {gcc}")
                else:
                    print(
                        "GCC: MISSING; install gcc/clang with your package manager "
                        "for --release builds",
                        file=sys.stderr,
                    )
                    return 1
        else:
            raise SetupError(
                f"unsupported platform: {system} {platform.machine()}; "
                "install tcc and gcc through the system package manager"
            )
    except SetupError as exc:
        print(f"setup_tools: error: {exc}", file=sys.stderr)
        return 1

    print("\nDone. Verify with:")
    print(f"  {sys.executable} {Path(__file__).as_posix()} --check")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
