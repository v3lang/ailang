#!/usr/bin/env python3
"""Dump the shared lexer's token stream in a canonical text form.

`tests/run_lexer_diff_tests.py` diffs this output against the V rewrite in
`selfhost/lex.v`, so the format is part of the contract:

    tok <n> kind=<kind> line=<line> pos=<byte> digits=<n> val=<escaped>

- `pos` is a byte offset (the lexer works on character indexes internally,
  so it is converted here).
- `istr` tokens render their parts as `lit:...` / `expr:...` joined by `;`.
- Escapes: `\\\\`, `\\n`, `\\r`, `\\t`, `\\0`, `\\;`.
"""
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "vlib" / "compiler"))

import front  # noqa: E402


def esc(text: str) -> str:
    out = []
    for ch in text:
        if ch == "\\":
            out.append("\\\\")
        elif ch == "\n":
            out.append("\\n")
        elif ch == "\r":
            out.append("\\r")
        elif ch == "\t":
            out.append("\\t")
        elif ch == "\0":
            out.append("\\0")
        elif ch == ";":
            out.append("\\;")
        else:
            out.append(ch)
    return "".join(out)


def byte_offsets(src: str):
    """Map every character index to its byte offset."""
    out = [0]
    total = 0
    for ch in src:
        total += len(ch.encode("utf-8"))
        out.append(total)
    return out


def main() -> int:
    if len(sys.argv) != 2:
        print("usage: dump_tokens.py <file.v>", file=sys.stderr)
        return 2
    path = Path(sys.argv[1])
    # Decode the raw bytes: text mode would translate CRLF to LF, while the
    # V lexer in selfhost/lex.v reads bytes, so both must see the same input.
    src = path.read_bytes().decode("utf-8")
    offsets = byte_offsets(src)
    lines = []
    for idx, tok in enumerate(front.lex(src, str(path))):
        if tok.kind == "istr":
            body = ";".join(
                ("lit:" if kind == "lit" else "expr:") + esc(text)
                for kind, text in tok.val
            )
            val = "istr(" + body + ")"
        elif tok.kind == "eof":
            val = ""
        else:
            val = esc(str(tok.val))
        lines.append(
            f"tok {idx} kind={tok.kind} line={tok.line} "
            f"pos={offsets[tok.pos]} digits={tok.digits} val={val}"
        )
    sys.stdout.write("\n".join(lines) + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())