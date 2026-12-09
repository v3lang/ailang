#!/usr/bin/env python3
"""Canonical AST dump for the V subset (batch F2).

The dump is a plain tree of lines so the same text can be produced by
`selfhost/parse.v` and diffed line by line:

    program
      module main
      import vmath
      structs
        struct Point
          field x int pub=1 mut=0 embed=0
      fns
        fn main
          params
          ret
          body
            expr
              call println
                str hi

Node text is escaped the same way as the lexer dump (``\\\\ \\n \\r \\t \\0 ;``)
so a body containing a semicolon stays on one line.

Positions are deliberately left out: the Python front end keys them by
``id(node)``, which has no counterpart in a from-scratch V parser.  Batch F3
covers code generation; a position diff would need a stable span model first.
"""
from __future__ import annotations

import sys
from pathlib import Path
from typing import Any, List, Optional

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "vlib" / "compiler"))

import front  # noqa: E402

ESC = {
    "\\": "\\\\",
    "\n": "\\n",
    "\r": "\\r",
    "\t": "\\t",
    "\0": "\\0",
    ";": "\\;",
}


def esc(text: str) -> str:
    return "".join(ESC.get(ch, ch) for ch in text)


class N:
    """One dump node: a tag, optional inline text and children."""

    __slots__ = ("tag", "text", "kids")

    def __init__(self, tag: str, text: Optional[str] = None,
                 kids: Optional[List["N"]] = None) -> None:
        self.tag = tag
        self.text = text
        self.kids = kids or []

    def add(self, *kids: "N") -> "N":
        self.kids.extend(kids)
        return self


def leaf(tag: str, text: str) -> N:
    return N(tag, text)


def conv(value: Any) -> N:
    """Convert one AST value (tuple node / list / scalar) into a dump node."""
    if value is None:
        return N("nil")
    if isinstance(value, bool):
        return N("bool", "true" if value else "false")
    if isinstance(value, int):
        return N("int", str(value))
    if isinstance(value, str):
        return N("lit", value)
    if isinstance(value, tuple):
        if value and isinstance(value[0], str):
            node = N(value[0])
            for item in value[1:]:
                node.kids.append(conv(item))
            return node
        node = N("tuple")
        for item in value:
            node.kids.append(conv(item))
        return node
    if isinstance(value, list):
        node = N("list")
        for item in value:
            node.kids.append(conv(item))
        return node
    raise TypeError(f"cannot dump {type(value).__name__}")


def conv_pairs(items: Any) -> N:
    """Dump a list of 2-tuples as `pair a b` nodes."""
    node = N("pairs")
    for first, second in items:
        node.kids.append(N("pair").add(conv(first), conv(second)))
    return node


def conv_defaults(defaults: dict) -> N:
    node = N("defaults")
    for index in sorted(defaults):
        node.kids.append(N("default", str(index)).add(conv(defaults[index])))
    return node


def field_meta(parser: front.Parser, struct: str, name: str) -> N:
    meta = parser.field_meta.get((struct, name))
    if meta is None:
        return N("meta", "pub=0 mut=0 embed=0")
    flags = "pub=%d mut=%d embed=%d" % (
        int(meta.public), int(meta.mutable), int(meta.embed))
    return N("meta", flags)


def dump_program(parser: front.Parser,
                 funcs: dict) -> N:
    prog = N("program")
    prog.add(N("module", parser.module))
    imports = N("imports")
    for module, alias in parser.imports:
        imports.add(N("import", module).add(N("alias", alias)))
    prog.add(imports)

    includes = N("includes")
    for header in parser.includes:
        includes.add(N("include", header))
    prog.add(includes)

    consts = N("consts")
    for name in sorted(parser.const_exprs):
        consts.add(N("const", name).add(conv(parser.const_exprs[name])))
    prog.add(consts)

    aliases = N("aliases")
    for name in sorted(parser.type_aliases):
        aliases.add(N("alias", name).add(N("type", parser.type_aliases[name])))
    prog.add(aliases)

    sums = N("sums")
    for name in sorted(parser.sum_types):
        node = N("sum", name)
        for variant in parser.sum_types[name]:
            node.add(N("variant", variant))
        sums.add(node)
    prog.add(sums)

    enums = N("enums")
    for name in sorted(parser.enums):
        node = N("enum", name)
        for member, value in parser.enums[name]:
            node.add(N("member", member).add(N("value", str(value))))
        enums.add(node)
    prog.add(enums)

    structs = N("structs")
    for name in sorted(parser.structs):
        node = N("struct", name)
        node.add(N("pub", "1" if name in parser.pub_structs else "0"))
        for fname, ftype in parser.structs[name]:
            node.add(N("field", fname).add(N("type", ftype),
                                           field_meta(parser, name, fname)))
        structs.add(node)
    prog.add(structs)

    gstructs = N("gstructs")
    for name in sorted(parser.generic_structs):
        decl = parser.generic_structs[name]
        node = N("gstruct", name)
        for tparam in decl.tparams:
            node.add(N("tparam", tparam))
        for fname, ftype in decl.fields:
            node.add(N("field", fname).add(N("type", ftype)))
        gstructs.add(node)
    prog.add(gstructs)

    ifaces = N("ifaces")
    for name in sorted(parser.interfaces):
        decl = parser.interfaces[name]
        node = N("iface", name)
        for method in decl.methods:
            item = N("method", method.name)
            for pname, ptype in method.param_types:
                item.add(N("param", pname).add(N("type", ptype)))
            item.add(N("ret", method.ret))
            node.add(item)
        ifaces.add(node)
    prog.add(ifaces)

    fns = N("fns")
    for name in sorted(funcs):
        params, body = funcs[name]
        node = N("fn", name)
        node.add(N("pub", "1" if name in parser.pub_funcs else "0"))
        for pname in params:
            node.add(N("param", pname))
        ptypes = N("ptypes")
        for pname, ptype in parser.func_params.get(name, []):
            ptypes.add(N("ptype", pname).add(N("type", ptype)))
        node.add(ptypes)
        node.add(N("ret", parser.func_returns.get(name, "")))
        node.add(conv_defaults(parser.func_defaults.get(name, {})))
        node.add(N("variadic", "1" if parser.func_variadic.get(name) else "0"))
        node.add(N("body").add(conv(body)))
        fns.add(node)
    prog.add(fns)

    methods = N("methods")
    for key in sorted(parser.methods):
        decl = parser.methods[key]
        node = N("method", decl.name)
        node.add(N("owner", decl.struct))
        node.add(N("recv", decl.recv))
        node.add(N("mut", "1" if decl.mutable else "0"))
        node.add(N("ptr", "1" if decl.pointer else "0"))
        node.add(conv_pairs(decl.param_types))
        node.add(N("ret", decl.ret))
        node.add(conv_defaults(decl.defaults))
        node.add(N("variadic", "1" if decl.variadic else "0"))
        node.add(N("body").add(conv(decl.body)))
        methods.add(node)
    prog.add(methods)

    gmethods = N("gmethods")
    for key in sorted(parser.generic_methods):
        decl = parser.generic_methods[key]
        node = N("gmethod", decl.name)
        node.add(N("owner", decl.struct))
        node.add(N("recv", decl.recv))
        node.add(N("mut", "1" if decl.mutable else "0"))
        node.add(N("ptr", "1" if decl.pointer else "0"))
        node.add(conv_pairs(decl.param_types))
        node.add(N("ret", decl.ret))
        node.add(N("body").add(conv(decl.body)))
        gmethods.add(node)
    prog.add(gmethods)

    gfns = N("gfns")
    for name in sorted(parser.generic_funcs):
        decl = parser.generic_funcs[name]
        node = N("gfn", name)
        for tparam in decl.tparams:
            node.add(N("tparam", tparam))
        node.add(conv_pairs(decl.param_types))
        node.add(N("ret", decl.ret))
        node.add(N("body").add(conv(decl.body)))
        gfns.add(node)
    prog.add(gfns)

    return prog


def emit(node: N, depth: int, out: List[str]) -> None:
    text = node.tag if node.text is None else node.tag + " " + esc(node.text)
    out.append("  " * depth + text)
    for kid in node.kids:
        emit(kid, depth + 1, out)


def parse_file(path: Path) -> N:
    # Read bytes: text mode would normalise CRLF and shift byte offsets.
    src = path.read_bytes().decode("utf-8")
    parser = front.Parser(front.lex(src, str(path)), str(path))
    funcs = parser.parse_program()
    return dump_program(parser, funcs)


def main(argv: List[str]) -> int:
    if len(argv) != 2:
        print("usage: dump_ast.py <file.v>", file=sys.stderr)
        return 2
    path = Path(argv[1])
    try:
        tree = parse_file(path)
    except ValueError as exc:
        print(front.format_diagnostic(exc), file=sys.stderr)
        return 1
    lines: List[str] = []
    emit(tree, 0, lines)
    sys.stdout.write("\n".join(lines) + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))