#!/usr/bin/env python3
"""Translate the project's GNU/ELF assembly into Mach-O assembly.

The interpreter core uses a deliberately small subset of GNU as syntax.  Only
the container-level directives differ on Darwin:

  .section .text / .text      -> __TEXT,__text
  .section .rodata            -> __TEXT,__const
  .section .bss / .bss        -> __DATA,__bss
  .section .data / .data      -> __DATA,__data
  .note.GNU-stack             -> removed
  .include "..."              -> expanded (Apple's assembler include rules vary)

Usage: python3 machofix.py input.s > output.s
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

INCLUDE_RE = re.compile(r'(?m)^\s*\.include\s+"([^"]+)"\s*$')
IFNDEF_DARWIN_RE = re.compile(r'(?ms)^\s*\.ifndef\s+DARWIN\b.*?^\s*\.endif\s*$')
NOTE_RE = re.compile(r'(?m)^\s*\.section\s+\.note\.GNU-stack[^\n]*$')
SECTION_RULES = (
    (re.compile(r'(?m)^\s*\.section\s+\.text\s*$'), '.section __TEXT,__text,regular,pure_instructions'),
    (re.compile(r'(?m)^\s*\.text\s*$'), '.section __TEXT,__text,regular,pure_instructions'),
    (re.compile(r'(?m)^\s*\.section\s+\.rodata\s*$'), '.section __TEXT,__const'),
    (re.compile(r'(?m)^\s*\.section\s+\.bss\s*$'), '.section __DATA,__bss'),
    (re.compile(r'(?m)^\s*\.bss\s*$'), '.section __DATA,__bss'),
    (re.compile(r'(?m)^\s*\.section\s+\.data\s*$'), '.section __DATA,__data'),
    (re.compile(r'(?m)^\s*\.data\s*$'), '.section __DATA,__data'),
)


def expand_includes(path: Path, seen: set[Path] | None = None) -> str:
    if seen is None:
        seen = set()
    resolved = path.resolve()
    if resolved in seen:
        return ''
    seen.add(resolved)
    text = path.read_text(encoding='utf-8')

    def replace(match: re.Match[str]) -> str:
        include = (path.parent / match.group(1)).resolve()
        if include in seen:
            return ''
        if not include.is_file():
            raise SystemExit(f'machofix: missing include {match.group(1)!r} from {path}')
        return expand_includes(include, seen)

    return INCLUDE_RE.sub(replace, text)


def macho_assembly(path: Path) -> str:
    text = expand_includes(path)
    text = IFNDEF_DARWIN_RE.sub('', text)
    text = NOTE_RE.sub('', text)
    for pattern, replacement in SECTION_RULES:
        text = pattern.sub(replacement, text)
    return text


def main(argv: list[str]) -> int:
    if len(argv) != 2:
        print('usage: machofix.py input.s', file=sys.stderr)
        return 2
    sys.stdout.write(macho_assembly(Path(argv[1])))
    return 0


if __name__ == '__main__':
    raise SystemExit(main(sys.argv))
