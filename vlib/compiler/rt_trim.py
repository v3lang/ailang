#!/usr/bin/env python3
"""Shrink the C runtime to what a generated program actually reaches.

`crt/funcs.c` carries every helper the C backend may need: string and numeric
formatting, arrays, maps, optionals, interface dispatch, struct/enum formatters
and so on.  TinyCC has no dead-code elimination at function granularity, so a
single `#include "funcs.c"` pulls all of it into every binary -- `hello.v` was
45,056 bytes while only 12 of the 95 helpers were reachable.

Instead of splitting the runtime into many translation units (which would need
an archive and a cached build step), the emitter trims the source text before
writing it next to the generated C:

* top-level function definitions are split into chunks and only chunks that are
  reachable from the program are kept;
* declarations, typedefs, macros, static tables and every other non-function
  chunk are always kept, and anything they mention counts as a root, so tables
  that point at helpers keep those helpers alive;
* reachability is a plain identifier fixpoint, which is enough because the
  generated C spells every helper by name (function values included).

The result is still one translation unit and still C99 with no build step.
"""

from __future__ import annotations

import re
from typing import Dict, List, Optional, Tuple

# A top-level definition: optional storage class, a return type, the name, a
# single-line parameter list and an opening brace at end of line.  Anything that
# does not match stays in the untrimmed preamble, which is always emitted.
DEF_RE = re.compile(
    r"^(?:static\s+)?(?:const\s+)?[A-Za-z_][\w \*]*?\b([A-Za-z_]\w*)\s*"
    r"\([^;{}]*\)\s*\{\s*$")
IDENT_RE = re.compile(r"\b[A-Za-z_]\w*\b")


Chunk = Tuple[Optional[str], str]


def split_definitions(source: str) -> List[Chunk]:
    """Split C source into (name or None, text) chunks.

    Named chunks are function definitions with balanced braces; every other
    line belongs to an unnamed chunk that is always kept.
    """
    lines = source.splitlines(True)
    chunks: List[Chunk] = []
    pending: List[str] = []
    i = 0
    while i < len(lines):
        match = DEF_RE.match(lines[i].rstrip("\n"))
        if match is None:
            pending.append(lines[i])
            i += 1
            continue
        head = "".join(pending)
        if head.strip():
            chunks.append((None, head))
        pending = []
        body = [lines[i]]
        depth = lines[i].count("{") - lines[i].count("}")
        i += 1
        while i < len(lines) and depth > 0:
            body.append(lines[i])
            depth += lines[i].count("{") - lines[i].count("}")
            i += 1
        chunks.append((match.group(1), "".join(body)))
    tail = "".join(pending)
    if tail.strip():
        chunks.append((None, tail))
    return chunks


def trim_runtime(source: str, program: str) -> Tuple[str, Dict[str, int]]:
    """Return `source` without helpers the `program` text cannot reach."""
    chunks = split_definitions(source)
    bodies: Dict[str, str] = {name: text for name, text in chunks if name}
    roots: List[str] = []

    for name, text in chunks:
        if name is None:
            roots.extend(IDENT_RE.findall(text))
    roots.extend(IDENT_RE.findall(program))

    kept: set[str] = set()
    queue = [name for name in roots if name in bodies]
    while queue:
        name = queue.pop()
        if name in kept:
            continue
        kept.add(name)
        for ident in IDENT_RE.findall(bodies[name]):
            if ident in bodies and ident not in kept:
                queue.append(ident)

    parts: List[str] = []
    for name, text in chunks:
        if name is None or name in kept:
            parts.append(text)
    stats = {"defined": len(bodies), "kept": len(kept),
             "dropped": len(bodies) - len(kept)}
    return "".join(parts), stats