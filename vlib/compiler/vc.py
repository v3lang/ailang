#!/usr/bin/env python3
"""AOT compiler for the V 0.0.1 subset.

Turns a `.v` source file into GAS Intel assembly on stdout. The generated
program links against `vlib/compiler/rt.s` + `vlib/compiler/data.s` (the hand-written, libc-free
assembly runtime), so the resulting ELF has no dependencies at all: it only
uses raw Linux syscalls.

Value convention used by the generated code: tag in rax, data in rdx.
  0 = int, 1 = string (pointer to NUL-terminated bytes), 2 = bool
Function ABI: params are (tag,data) pairs in rdi/rsi, rdx/rcx, r8/r9;
return value in rax/rdx.
"""

from __future__ import annotations

import ast
import os
import re
import sys
from dataclasses import dataclass
from pathlib import Path
from bisect import bisect_right
from typing import Dict, List, Optional, Tuple

# User-facing text lives in messages.inc, shared with the assembly runtime and
# translated as one file. vc.py only parses the .asciz bodies; symbol names stay
# stable. V001_MESSAGES lets a translated catalog be selected without editing
# this source file.
MESSAGE_FILE = os.environ.get("V001_MESSAGES", "messages.inc")


def load_messages() -> Dict[str, str]:
    selected = Path(MESSAGE_FILE)
    path = selected if selected.is_absolute() else Path(__file__).resolve().with_name(MESSAGE_FILE)
    catalog: Dict[str, str] = {}
    pattern = re.compile(r'\s*([A-Za-z_][A-Za-z0-9_]*):\s*\.asciz\s+("(?:\\.|[^"\\])*")\s*$')
    for line in path.read_text(encoding="utf-8").splitlines():
        m = pattern.match(line)
        if m:
            catalog[m.group(1)] = ast.literal_eval(m.group(2))
    required = ("vc_prefix", "msg_usage_vc", "msg_aot_expected", "msg_undef_var")
    missing = [key for key in required if key not in catalog]
    if missing:
        raise RuntimeError(f"message catalog {path} is missing: {', '.join(missing)}")
    return catalog


MESSAGES = load_messages()


def msg(key: str, **kwargs: object) -> str:
    """Return a catalog entry, optionally filling {name} placeholders."""
    text = MESSAGES[key]
    return text.format(**kwargs) if kwargs else text


def msg_suffix(key: str, value: object) -> str:
    """Compose a shared prefix with a runtime value, e.g. 'undefined variable: x'."""
    return msg(key) + msg("colon") + str(value)


def format_position(pos: Optional[Tuple[str, int]],
                    sources: Optional[Dict[str, str]] = None) -> str:
    if not pos:
        return ""
    source_path, offset = pos
    text = (sources or {}).get(source_path, "")
    if not text:
        try:
            text = Path(source_path).read_text(encoding="utf-8")
        except OSError:
            text = ""
    line = text.count("\n", 0, offset) + 1
    col = offset - text.rfind("\n", 0, offset)
    return f"{source_path}:{line}:{col}: "


def format_diagnostic(exc: BaseException) -> str:
    """Return a `file:line:col: ` prefix when the exception carries a position."""
    pos = getattr(exc, "pos", None)
    if not pos:
        return ""
    return format_position(pos, {pos[0]: getattr(exc, "source_text", "")})


FRAME_SLOTS = 64        # locals per function
TEMP_SLOTS = 64         # expression temporaries per frame
FRAME_BYTES = (FRAME_SLOTS + TEMP_SLOTS) * 16

# ---------------------------------------------------------------- lexer

MULTI_OPS = ("...", ":=", "==", "!=", "<=", ">=", "&&", "||", "++", "--", "..", "<<", ">>")
KEYWORDS = {
    "fn", "if", "else", "for", "return", "mut", "true", "false",
    "break", "continue", "struct", "interface", "in", "module", "import",
    "pub", "as", "const", "enum", "type", "match", "defer", "assert", "or",
}


@dataclass
class Tok:
    kind: str
    val: object
    pos: int
    digits: int = 0
    line: int = 1


@dataclass
class FieldMeta:
    """Per-field access metadata for C-only structs."""
    public: bool = False
    mutable: bool = False
    embed: bool = False
    module: str = "main"


@dataclass
class MethodDecl:
    struct: str
    name: str
    recv: str
    mutable: bool
    params: List[str]
    param_types: List[Tuple[str, str]]
    ret: str
    body: list
    pointer: bool = False
    public: bool = False
    module: str = "main"


@dataclass
class InterfaceMethod:
    name: str
    params: List[str]
    param_types: List[Tuple[str, str]]
    ret: str = ""


@dataclass
class InterfaceDecl:
    name: str
    methods: List[InterfaceMethod]
    public: bool = False
    module: str = "main"


TYPE_TAGS = {
    "int": 0, "string": 1, "bool": 2,
    "i8": 10, "i16": 11, "i32": 12, "i64": 13,
    "u8": 14, "u16": 15, "u32": 16, "u64": 17,
    "f32": 18, "f64": 19, "byte": 14, "rune": 12,
    "voidptr": 20,
}


def fixed_array_parts(t: str) -> Optional[Tuple[int, str]]:
    """Split `[N]T` into (N, T); return None for dynamic arrays/other types."""
    if not t.startswith("["):
        return None
    i = 1
    while i < len(t) and t[i].isdigit():
        i += 1
    if i == 1 or i >= len(t) or t[i] != "]":
        return None
    return int(t[1:i]), t[i + 1:]


def array_elem_type(t: str) -> str:
    """Element type of `[]T` or `[N]T`; empty for non-array types."""
    if t.startswith("[]"):
        return t[2:]
    parts = fixed_array_parts(t)
    return parts[1] if parts else ""


def split_map_type(t: str) -> Optional[Tuple[str, str]]:
    """Split `map[K]V` into (K, V); return None for non-map types."""
    if not t.startswith("map["):
        return None
    depth = 0
    for i, ch in enumerate(t):
        if ch == "[":
            depth += 1
        elif ch == "]":
            depth -= 1
            if depth == 0:
                if i + 1 >= len(t):
                    return None
                return t[4:i], t[i + 1:]
    return None


def resolve_type(t: str, aliases: Dict[str, str], seen: Optional[List[str]] = None) -> str:
    """Expand `type Foo = Bar` aliases recursively, keeping containers intact."""
    if not t:
        return t
    if t[0] in "?!":
        return t[0] + resolve_type(t[1:], aliases, seen)
    if t.startswith("[]"):
        return "[]" + resolve_type(t[2:], aliases, seen)
    fixed = fixed_array_parts(t)
    if fixed:
        return f"[{fixed[0]}]{resolve_type(fixed[1], aliases, seen)}"
    mapped = split_map_type(t)
    if mapped:
        return f"map[{resolve_type(mapped[0], aliases, seen)}]{resolve_type(mapped[1], aliases, seen)}"
    target = aliases.get(t)
    if target is None:
        return t
    path = list(seen or [])
    if t in path:
        raise ValueError(msg("msg_type_cycle", name=t))
    path.append(t)
    return resolve_type(target, aliases, path)


def _read_interp_expr(src: str, i: int, n: int) -> Tuple[str, int]:
    """Read the body of `${...}` starting at `{`; return (raw, next_index)."""
    depth = 1
    j = i + 1
    while j < n:
        ch = src[j]
        if ch in "'\"":
            quote = ch
            j += 1
            while j < n and src[j] != quote:
                if src[j] == "\\":
                    j += 2
                else:
                    j += 1
            j += 1
            continue
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth == 0:
                return src[i + 1:j], j + 1
        j += 1
    raise ValueError(msg("msg_badstr"))


def lex_raw_string(src: str, i: int, n: int, quote: str) -> Tuple[Tok, int]:
    """Decode `r'...'` / `r"..."`: no escapes, no interpolation."""
    start = i
    j = i + 2
    while j < n and src[j] != quote:
        j += 1
    if j >= n:
        raise ValueError(msg("msg_badstr"))
    return Tok("str", src[i + 2:j], start), j + 1


def lex_string(src: str, i: int, n: int, quote: str) -> Tuple[Tok, int]:
    """Decode a quoted string; `$name` / `${expr}` produce an `istr` token."""
    start = i
    i += 1
    buf: List[str] = []
    parts: List[Tuple[str, str]] = []

    def flush() -> None:
        if buf:
            parts.append(("lit", "".join(buf)))
            buf.clear()

    while i < n and src[i] != quote:
        ch = src[i]
        if ch == "\\" and i + 1 < n:
            nxt = src[i + 1]
            mapping = {"n": "\n", "t": "\t", "r": "\r", "0": "\0",
                       "\\": "\\", "'": "'", '"': '"', "$": "$"}
            buf.append(mapping.get(nxt, nxt))
            i += 2
            continue
        if ch == "$":
            if i + 1 < n and src[i + 1] == "{":
                raw, end = _read_interp_expr(src, i + 1, n)
                if not raw.strip():
                    raise ValueError(msg("msg_badstr"))
                flush()
                parts.append(("expr", raw.strip()))
                i = end
                continue
            if i + 1 < n and (src[i + 1].isalpha() or src[i + 1] == "_"):
                j = i + 1
                while j < n and (src[j].isalnum() or src[j] == "_"):
                    j += 1
                while (j + 1 < n and src[j] == "."
                       and (src[j + 1].isalpha() or src[j + 1] == "_")):
                    k = j + 1
                    while k < n and (src[k].isalnum() or src[k] == "_"):
                        k += 1
                    j = k
                flush()
                parts.append(("expr", src[i + 1:j]))
                i = j
                continue
        buf.append(ch)
        i += 1
    if i >= n:
        raise ValueError(msg("msg_badstr"))
    i += 1
    flush()
    if any(kind == "expr" for kind, _ in parts):
        return Tok("istr", parts, start), i
    text = "".join(text for _, text in parts)
    return Tok("str", text, start), i


def lex(src: str, source_path: str = "") -> List[Tok]:
    toks: List[Tok] = []
    i = 0
    n = len(src)
    while i < n:
        c = src[i]
        if c in " \t\r\n":
            i += 1
            continue
        if src.startswith("//", i):
            while i < n and src[i] != "\n":
                i += 1
            continue
        if c in "'\"":
            try:
                tok, i = lex_string(src, i, n, c)
            except ValueError as exc:
                if not hasattr(exc, "pos"):
                    exc.pos = (source_path, i)
                raise
            toks.append(tok)
            continue
        if c == "r" and i + 1 < n and src[i + 1] in "'\"":
            try:
                tok, i = lex_raw_string(src, i, n, src[i + 1])
            except ValueError as exc:
                if not hasattr(exc, "pos"):
                    exc.pos = (source_path, i)
                raise
            toks.append(tok)
            continue
        if c.isdigit():
            start = i
            if src.startswith("0x", i) or src.startswith("0X", i):
                i += 2
                while i < n and (src[i].isdigit() or src[i].lower() in "abcdef"):
                    i += 1
                value = int(src[start:i], 16)
            else:
                while i < n and src[i].isdigit():
                    i += 1
                value = int(src[start:i], 10)
            raw = src[start:i]
            toks.append(Tok("int", value, start, len(raw) if not raw.lower().startswith("0x") else 0))
            continue
        if c.isalpha() or c == "_":
            start = i
            while i < n and (src[i].isalnum() or src[i] == "_"):
                i += 1
            word = src[start:i]
            toks.append(Tok("kw" if word in KEYWORDS else "id", word, start))
            continue
        for op in MULTI_OPS:
            if src.startswith(op, i):
                toks.append(Tok("p", op, i))
                i += len(op)
                break
        else:
            toks.append(Tok("p", c, i))
            i += 1
    toks.append(Tok("eof", "", n))
    starts = [0]
    for idx, ch in enumerate(src):
        if ch == "\n":
            starts.append(idx + 1)
    for tok in toks:
        tok.line = bisect_right(starts, tok.pos)
    return toks


# --------------------------------------------------------------- parser
# AST nodes are tuples: (kind, ...)

class Parser:
    def __init__(self, toks: List[Tok], source_path: str = "") -> None:
        self.toks = toks
        self.pos = 0
        self.source_path = source_path
        # id(node) -> (file, byte offset); declaration positions are keyed by
        # name because parsers can be merged across modules.
        self.spans: Dict[int, Tuple[str, int]] = {}
        self.decl_spans: Dict[Tuple[str, str], Tuple[str, int]] = {}
        self.func_spans: Dict[str, Tuple[str, int]] = {}
        self.method_spans: Dict[Tuple[str, str], Tuple[str, int]] = {}
        self.structs: Dict[str, List[Tuple[str, str]]] = {}
        self.field_meta: Dict[Tuple[str, str], FieldMeta] = {}
        self.interfaces: Dict[str, InterfaceDecl] = {}
        self.func_params: Dict[str, List[Tuple[str, str]]] = {}
        self.func_returns: Dict[str, str] = {}
        self.methods: Dict[Tuple[str, str], MethodDecl] = {}
        self.module = "main"
        self.imports: List[Tuple[str, str]] = []
        self.includes: List[str] = []
        self.import_aliases: Dict[str, str] = {}
        self.import_spans: Dict[str, Tuple[str, int]] = {}
        self.used_imports: set = set()
        self.pub_funcs: set = set()
        self.pub_structs: set = set()
        self.pub_interfaces: set = set()
        self.pub_methods: set = set()
        self.const_exprs: Dict[str, list] = {}
        self.type_aliases: Dict[str, str] = {}
        self.enums: Dict[str, List[Tuple[str, int]]] = {}
        self.pub_consts: set = set()
        self.pub_types: set = set()
        self.pub_enums: set = set()

    # helpers -----------------------------------------------------
    def cur(self) -> Tok:
        return self.toks[self.pos]

    def at(self, kind: str, val: Optional[str] = None) -> bool:
        tok = self.cur()
        return tok.kind == kind and (val is None or tok.val == val)

    def take(self, kind: str, val: Optional[str] = None) -> Tok:
        if not self.at(kind, val):
            raise ValueError(msg("msg_aot_expected", expected=(val or kind), got=repr(self.cur().val)))
        tok = self.cur()
        self.pos += 1
        return tok

    def take_p(self, val: str) -> None:
        self.take("p", val)

    def mark_at(self, node: list, pos: int) -> list:
        """Remember the source offset where an AST node started."""
        self.spans[id(node)] = (self.source_path, pos)
        return node

    # program -----------------------------------------------------
    def parse_module_name(self) -> str:
        parts = [str(self.take("id").val)]
        while self.at("p", "."):
            self.pos += 1
            parts.append(str(self.take("id").val))
        return ".".join(parts)

    def parse_module_header(self) -> None:
        if self.at("kw", "module"):
            self.pos += 1
            self.module = self.parse_module_name()
        while self.at("kw", "import"):
            start = self.cur().pos
            self.pos += 1
            module = self.parse_module_name()
            alias = module.rsplit(".", 1)[-1]
            if self.at("kw", "as"):
                self.pos += 1
                alias = str(self.take("id").val)
            if alias in self.import_aliases:
                raise ValueError(msg("msg_module_dup_alias", name=alias))
            self.imports.append((module, alias))
            self.import_aliases[alias] = module
            self.import_spans[alias] = (self.source_path, start)

    def parse_const_item(self) -> Tuple[str, list]:
        name = str(self.take("id").val)
        self.take_p("=")
        if name in self.const_exprs:
            raise ValueError(msg("msg_const_dup", name=name))
        value = self.parse_expr()
        self.const_exprs[name] = value
        return name, value

    def parse_const_decl(self) -> None:
        self.take("kw", "const")
        if self.at("p", "("):
            self.pos += 1
            if self.at("p", ")"):
                raise ValueError(msg("msg_const_empty"))
            while not self.at("p", ")"):
                self.parse_const_item()
                if self.at("p", ",") or self.at("p", ";"):
                    self.pos += 1
            self.take_p(")")
            return
        self.parse_const_item()

    def parse_type_decl(self) -> None:
        self.take("kw", "type")
        if self.at("p", "("):
            self.pos += 1
            while not self.at("p", ")"):
                self.parse_type_item()
                if self.at("p", ",") or self.at("p", ";"):
                    self.pos += 1
            self.take_p(")")
            return
        self.parse_type_item()

    def parse_type_item(self) -> str:
        name = str(self.take("id").val)
        if name in self.type_aliases or name in self.structs or name in self.enums:
            raise ValueError(msg("msg_type_dup", name=name))
        if not self.at("p", "="):
            raise ValueError(msg("msg_type_needs_eq", name=name))
        self.pos += 1
        self.type_aliases[name] = self.parse_type()
        return name

    def parse_enum_decl(self) -> None:
        self.take("kw", "enum")
        name = str(self.take("id").val)
        if name in self.enums or name in self.structs or name in self.type_aliases:
            raise ValueError(msg("msg_enum_dup", name=name))
        self.take_p("{")
        members: List[Tuple[str, int]] = []
        seen: set = set()
        value = 0
        while not self.at("p", "}"):
            mname = str(self.take("id").val)
            if mname in seen:
                raise ValueError(msg("msg_enum_member_dup", enum=name, name=mname))
            seen.add(mname)
            if self.at("p", "="):
                self.pos += 1
                negative = False
                if self.at("p", "-"):
                    self.pos += 1
                    negative = True
                if not self.at("int"):
                    raise ValueError(msg("msg_enum_value", enum=name, name=mname))
                value = int(self.take("int").val)
                if negative:
                    value = -value
            members.append((mname, value))
            value += 1
            if self.at("p", ",") or self.at("p", ";"):
                self.pos += 1
        self.take_p("}")
        if not members:
            raise ValueError(msg("msg_enum_empty", name=name))
        self.enums[name] = members

    def parse_program(self) -> Dict[str, Tuple[List[str], list]]:
        funcs: Dict[str, Tuple[List[str], list]] = {}
        try:
            return self._parse_program(funcs)
        except ValueError as exc:
            if not hasattr(exc, "pos"):
                exc.pos = (self.source_path, self.cur().pos)
            raise

    def _parse_program(self, funcs: Dict[str, Tuple[List[str], list]]) -> Dict[str, Tuple[List[str], list]]:
        self.parse_module_header()
        while not self.at("eof"):
            decl_pos = self.cur().pos
            if self.at("p", "#"):
                self.parse_include()
                continue
            public = False
            if self.at("kw", "pub"):
                self.pos += 1
                public = True
            if self.at("kw", "struct"):
                self.parse_struct_decl()
                name = next(reversed(self.structs))
                self.decl_spans[("struct", name)] = (self.source_path, decl_pos)
                if public:
                    self.pub_structs.add(name)
                continue
            if self.at("kw", "interface"):
                self.parse_interface_decl(public)
                name = next(reversed(self.interfaces))
                self.decl_spans[("interface", name)] = (self.source_path, decl_pos)
                if public:
                    self.pub_interfaces.add(name)
                continue
            if self.at("kw", "const"):
                before = set(self.const_exprs)
                self.parse_const_decl()
                for name in set(self.const_exprs) - before:
                    self.decl_spans[("const", name)] = (self.source_path, decl_pos)
                if public:
                    self.pub_consts.update(set(self.const_exprs) - before)
                continue
            if self.at("kw", "enum"):
                self.parse_enum_decl()
                name = next(reversed(self.enums))
                self.decl_spans[("enum", name)] = (self.source_path, decl_pos)
                if public:
                    self.pub_enums.add(name)
                continue
            if self.at("kw", "type"):
                before = set(self.type_aliases)
                self.parse_type_decl()
                for name in set(self.type_aliases) - before:
                    self.decl_spans[("type", name)] = (self.source_path, decl_pos)
                if public:
                    self.pub_types.update(set(self.type_aliases) - before)
                continue
            self.take("kw", "fn")
            if self.at("p", "("):
                self.parse_method_decl(public)
                key = next(reversed(self.methods))
                self.method_spans[key] = (self.source_path, decl_pos)
                if public:
                    self.pub_methods.add(key)
                continue
            name = str(self.take("id").val)
            if name == "C" and self.at("p", "."):
                self.pos += 1
                name = "C." + str(self.take("id").val)
            self.func_spans[name] = (self.source_path, decl_pos)
            params, param_types = self.parse_params()
            rettype = ""
            if self.at("id") or self.at("p", "[") or self.at("p", "?") or self.at("p", "!"):
                rettype = self.parse_type()
            if name.startswith("C."):
                if self.at("p", ";"):
                    self.pos += 1
                    body: list = []
                elif self.at("p", "{"):
                    body = self.parse_block()
                else:
                    body = []
            else:
                body = self.parse_block()
            self.func_params[name] = param_types
            self.func_returns[name] = rettype
            funcs[name] = (params, body)
            if public:
                self.pub_funcs.add(name)
        return funcs

    def parse_include(self) -> None:
        """Parse `#include <header>` or `#include "header"`."""
        self.take_p("#")
        word = str(self.take("id").val)
        if word != "include":
            raise ValueError(msg("msg_ffi_hash"))
        if self.at("str"):
            header = str(self.take("str").val)
            self.includes.append(f'"{header}"')
            return
        if self.at("p", "<"):
            self.pos += 1
            parts: List[str] = []
            while not self.at("p", ">"):
                if self.at("eof"):
                    raise ValueError(msg("msg_ffi_include"))
                parts.append(str(self.cur().val))
                self.pos += 1
            self.take_p(">")
            self.includes.append("<" + "".join(parts) + ">")
            return
        raise ValueError(msg("msg_ffi_include"))

    def parse_params(self) -> Tuple[List[str], List[Tuple[str, str]]]:
        self.take_p("(")
        params: List[str] = []
        param_types: List[Tuple[str, str]] = []
        while not self.at("p", ")"):
            pname = str(self.take("id").val)
            ptype = ""
            if self.at("id") or self.at("p", "[") or self.at("p", "?") or self.at("p", "!"):
                ptype = self.parse_type()
            params.append(pname)
            param_types.append((pname, ptype))
            if self.at("p", ","):
                self.pos += 1
        self.take_p(")")
        return params, param_types

    def parse_method_decl(self, public: bool = False) -> None:
        """Parse `fn (p S) name(...) Ret { ... }` (C-only)."""
        self.take_p("(")
        mutable = False
        pointer = False
        if self.at("kw", "mut"):
            self.pos += 1
            mutable = True
        if self.at("p", "&"):
            self.pos += 1
            pointer = True
        recv = str(self.take("id").val)
        if self.at("p", "&"):
            self.pos += 1
            pointer = True
        stype = self.parse_type()
        self.take_p(")")
        name = str(self.take("id").val)
        params, param_types = self.parse_params()
        rettype = ""
        if self.at("id") or self.at("p", "[") or self.at("p", "?") or self.at("p", "!"):
            rettype = self.parse_type()
        body = self.parse_block()
        key = (stype, name)
        if key in self.methods:
            raise ValueError(msg("msg_c_dup_method", struct=stype, name=name))
        self.methods[key] = MethodDecl(
            stype, name, recv, mutable, params, param_types, rettype, body,
            pointer, public, self.module
        )

    def parse_type(self) -> str:
        """Parse a type annotation used by functions, fields and zero values."""
        if self.at("p", "?") or self.at("p", "!"):
            prefix = str(self.take("p").val)
            return prefix + self.parse_type()
        if self.at("p", "["):
            self.pos += 1
            if self.at("int"):
                n = int(self.take("int").val)
                self.take_p("]")
                if n <= 0:
                    raise ValueError(msg("msg_aot_fixed_len"))
                return f"[{n}]{self.parse_type()}"
            self.take_p("]")
            return "[]" + self.parse_type()
        if self.at("id"):
            name = str(self.take("id").val)
            while self.at("p", ".") and self.pos + 1 < len(self.toks) and self.toks[self.pos + 1].kind == "id":
                self.pos += 1
                name += "." + str(self.take("id").val)
            if name.split(".", 1)[0] in self.import_aliases:
                self.used_imports.add(name.split(".", 1)[0])
            if name == "map" and self.at("p", "["):
                self.pos += 1
                key = self.parse_type()
                self.take_p("]")
                val = self.parse_type()
                return f"map[{key}]{val}"
            return name
        raise ValueError(msg("msg_aot_expected", expected="type", got=repr(self.cur().val)))

    def zero_expr(self, ptype: str) -> list:
        resolved = resolve_type(ptype, self.type_aliases)
        if resolved != ptype:
            return self.zero_expr(resolved)
        if ptype.startswith("?") or ptype.startswith("!"):
            return ("zeroopt", ptype[1:])
        if ptype.startswith("[]"):
            return ("typedarray", ptype, [])
        fixed = fixed_array_parts(ptype)
        if fixed:
            return ("fixedarray", fixed[0], fixed[1], [])
        if ptype.startswith("map["):
            return ("map", [])
        if ptype in TYPE_TAGS:
            return ("zero", TYPE_TAGS[ptype])
        if ptype in self.enums:
            return ("enumval", ptype, self.enums[ptype][0][0])
        if ptype in self.structs:
            return ("structlit", ptype, [])
        if ptype in self.interfaces:
            return ("zeroiface", ptype)
        raise ValueError(msg("msg_aot_fieldtype", type=ptype))

    def parse_struct_decl(self) -> None:
        self.take("kw", "struct")
        name = str(self.take("id").val)
        if name in self.structs:
            raise ValueError(msg("msg_c_dup_struct", name=name))
        self.take_p("{")
        fields: List[Tuple[str, str]] = []
        seen: set = set()
        group_public = False
        group_mutable = False
        while not self.at("p", "}"):
            mark_public: Optional[bool] = None
            mark_mutable: Optional[bool] = None
            while True:
                if self.at("kw", "pub"):
                    self.pos += 1
                    if self.at("kw", "mut"):
                        self.pos += 1
                        if self.at("p", ":"):
                            self.pos += 1
                            group_public = True
                            group_mutable = True
                            continue
                        mark_public = True
                        mark_mutable = True
                        break
                    if self.at("p", ":"):
                        self.pos += 1
                        group_public = True
                        group_mutable = False
                        continue
                    mark_public = True
                    break
                if self.at("kw", "mut"):
                    self.pos += 1
                    if self.at("p", ":"):
                        self.pos += 1
                        group_public = False
                        group_mutable = True
                        continue
                    mark_mutable = True
                    break
                break
            if self.at("p", "&"):
                self.pos += 1
                etype = str(self.take("id").val)
                raise ValueError(msg("msg_c_embed_pointer", struct=etype))
            first = self.take("id")
            fname = str(first.val)
            nxt = self.cur()
            embedded = (
                nxt.line > first.line
                or (nxt.kind == "p" and nxt.val in ("}", ","))
                or (nxt.kind == "kw" and nxt.val in ("mut", "pub"))
            )
            if embedded:
                ftype = fname
            else:
                ftype = self.parse_type()
            if fname in seen:
                raise ValueError(msg("msg_c_dup_field", struct=name, name=fname))
            seen.add(fname)
            fields.append((fname, ftype))
            self.field_meta[(name, fname)] = FieldMeta(
                public=group_public if mark_public is None else mark_public,
                mutable=group_mutable if mark_mutable is None else mark_mutable,
                embed=embedded, module=self.module)
            if self.at("p", ","):
                self.pos += 1
        self.take_p("}")
        self.structs[name] = fields

    def parse_interface_decl(self, public: bool = False) -> None:
        """Parse `interface Name { method(params) Ret ... }` (C-only)."""
        self.take("kw", "interface")
        name = str(self.take("id").val)
        self.take_p("{")
        methods: List[InterfaceMethod] = []
        seen: set = set()
        while not self.at("p", "}"):
            if self.at("kw", "mut") or self.at("p", "&"):
                raise ValueError(msg("msg_c_interface_mut", name=name))
            mname = str(self.take("id").val)
            params, param_types = self.parse_params()
            rettype = ""
            if self.at("id") or self.at("p", "[") or self.at("p", "?") or self.at("p", "!"):
                rettype = self.parse_type()
            if mname in seen:
                raise ValueError(msg("msg_c_dup_method", struct=name, name=mname))
            seen.add(mname)
            methods.append(InterfaceMethod(mname, params, param_types, rettype))
            if self.at("p", ";"):
                self.pos += 1
        self.take_p("}")
        self.interfaces[name] = InterfaceDecl(name, methods, public, self.module)

    def parse_block(self) -> list:
        self.take_p("{")
        stmts: List[list] = []
        while not self.at("p", "}"):
            if self.at("eof"):
                raise ValueError(msg("msg_aot_eof"))
            stmts.append(self.parse_stmt())
        self.take_p("}")
        return stmts

    def parse_match(self, as_stmt: bool) -> list:
        self.pos += 1  # match
        subject = self.parse_expr()
        self.take_p("{")
        branches: List[tuple] = []
        while not self.at("p", "}"):
            if self.at("kw", "else"):
                self.pos += 1
                branches.append(("branch", None, self.parse_block()))
                continue
            patterns = [self.parse_match_pattern()]
            while self.at("p", ","):
                self.pos += 1
                patterns.append(self.parse_match_pattern())
            branches.append(("branch", patterns, self.parse_block()))
        self.take_p("}")
        return ("matchstmt" if as_stmt else "match", subject, branches)

    def parse_match_pattern(self) -> list:
        low = self.parse_or()
        if self.at("p", "...") or self.at("p", ".."):
            self.pos += 1
            high = self.parse_or()
            return ("range", low, high)
        return low

    def parse_stmt(self) -> list:
        start = self.cur().pos
        return self.mark_at(self._parse_stmt(), start)

    def _parse_stmt(self) -> list:
        if self.at("p", "{"):
            return ("block", self.parse_block())
        if self.at("kw", "if"):
            self.pos += 1
            cond = self.parse_expr()
            then = self.parse_block()
            other = None
            if self.at("kw", "else"):
                self.pos += 1
                other = self.parse_stmt() if self.at("kw", "if") else ("block", self.parse_block())
            return ("if", cond, then, other)
        if self.at("kw", "match"):
            return self.parse_match(True)
        if self.at("kw", "defer"):
            self.pos += 1
            if self.at("p", "{"):
                return ("defer", self.parse_block())
            return ("defer", [self.parse_stmt()])
        if self.at("kw", "assert"):
            self.pos += 1
            cond = self.parse_expr()
            message = None
            if self.at("p", ","):
                self.pos += 1
                message = self.parse_expr()
            return ("assert", cond, message)
        if self.at("kw", "for"):
            self.pos += 1            # C-only: for x in xs / for i, x in xs
            if self.at("id"):
                save = self.pos
                names = [str(self.take("id").val)]
                if self.at("p", ","):
                    self.pos += 1
                    if self.at("id"):
                        names.append(str(self.take("id").val))
                    else:
                        names = []
                if names and self.at("kw", "in"):
                    self.pos += 1
                    iterable = self.parse_expr()
                    body = self.parse_block()
                    return ("forin", names, iterable, body)
                self.pos = save
            if self.at("p", "{"):
                return ("for", None, ("bool", True), None, self.parse_block())
            first = self.parse_simple()
            if first[0] == "vardecl":
                # The induction variable of a three-part for must be mutable.
                first = ("vardecl", first[1], first[2], True) + tuple(first[4:])
            if self.at("p", ";"):
                self.pos += 1
                if self.at("p", ";"):
                    cond = ("bool", True)
                else:
                    cond = self.parse_expr()
                self.take_p(";")
                post = self.parse_simple()
                return ("for", first, cond, post, self.parse_block())
            if first[0] != "expr":
                raise ValueError(msg("msg_aot_forcond"))
            return ("for", None, first[1], None, self.parse_block())
        if self.at("kw", "return"):
            self.pos += 1
            if self.at("p", "}") or self.at("p", ";"):
                return ("return", None)
            return ("return", self.parse_expr())
        if self.at("kw", "break"):
            self.pos += 1
            return ("break",)
        if self.at("kw", "continue"):
            self.pos += 1
            return ("cont",)
        if self.at("kw", "mut"):
            self.pos += 1
            name = str(self.take("id").val)
            if self.is_type_start():
                ptype = self.parse_type()
                if self.at("p", ":=") or self.at("p", "="):
                    self.pos += 1
                    return ("vardecl", name, self.parse_expr(), True, ptype)
                return ("vardecl", name, self.zero_expr(ptype), True, ptype)
            self.take_p(":=" if self.at("p", ":=") else "=")
            return ("vardecl", name, self.parse_expr(), True)
        return self.parse_simple()

    def is_type_start(self, offset: int = 0) -> bool:
        def type_at(pos: int) -> bool:
            if pos >= len(self.toks):
                return False
            tok = self.toks[pos]
            if tok.kind == "id":
                name = str(tok.val)
                if name in TYPE_TAGS or name in self.structs or name == "map":
                    return True
                if name in self.interfaces or name in self.type_aliases or name in self.enums:
                    return True
                if name[:1].isupper():
                    return True
                if name in self.import_aliases:
                    j = pos + 1
                    while (j + 1 < len(self.toks) and self.toks[j].kind == "p"
                           and self.toks[j].val == "." and self.toks[j + 1].kind == "id"):
                        j += 2
                    return j > pos + 1
            if tok.kind == "p" and tok.val in ("?", "!"):
                return type_at(pos + 1)
            if tok.kind == "p" and tok.val == "[":
                if pos + 1 < len(self.toks) and self.toks[pos + 1].kind == "p" and self.toks[pos + 1].val == "]":
                    return type_at(pos + 2)
                if (pos + 2 < len(self.toks) and self.toks[pos + 1].kind == "int"
                        and self.toks[pos + 2].kind == "p" and self.toks[pos + 2].val == "]"):
                    return type_at(pos + 3)
            return False

        return type_at(self.pos + offset)

    def parse_simple(self) -> list:
        if self.at("id") and self.is_type_start(1):
            name = str(self.take("id").val)
            ptype = self.parse_type()
            if self.at("p", ":=") or self.at("p", "="):
                self.pos += 1
                return ("vardecl", name, self.parse_expr(), False, ptype)
            return ("vardecl", name, self.zero_expr(ptype), False, ptype)
        if self.at("id"):
            start = self.pos
            target = self.parse_postfix()
            if self.at("p", "="):
                self.pos += 1
                return ("set", target, self.parse_expr())
            self.pos = start
            nxt = self.toks[self.pos + 1] if self.pos + 1 < len(self.toks) else None
            if nxt and nxt.kind == "id" and str(nxt.val) in TYPE_TAGS:
                name = str(self.take("id").val)
                tag = TYPE_TAGS[str(self.cur().val)]
                self.pos += 1
                return ("vardecl", name, ("zero", tag), False)
            if nxt and nxt.kind == "p" and nxt.val in (":=", "="):
                name = str(self.take("id").val)
                decl = self.cur().val == ":="
                self.pos += 1
                expr = self.parse_expr()
                return ("vardecl", name, expr, False) if decl else ("assign", name, expr)
            if nxt and nxt.kind == "p" and nxt.val in ("++", "--"):
                name = str(self.take("id").val)
                delta = 1 if self.cur().val == "++" else -1
                self.pos += 1
                return ("inc", name, delta)
        return ("expr", self.parse_expr())

    # expressions -------------------------------------------------
    def parse_expr(self) -> list:
        return self.parse_or()

    def parse_or(self) -> list:
        node = self.parse_and()
        while self.at("p", "||"):
            self.pos += 1
            node = ("bin", "||", node, self.parse_and())
        return node

    def parse_and(self) -> list:
        node = self.parse_eq()
        while self.at("p", "&&"):
            self.pos += 1
            node = ("bin", "&&", node, self.parse_eq())
        return node

    def parse_eq(self) -> list:
        node = self.parse_cmp()
        while self.at("p", "==") or self.at("p", "!="):
            op = str(self.take("p").val)
            node = ("bin", op, node, self.parse_cmp())
        return node

    def parse_cmp(self) -> list:
        node = self.parse_shift()
        while (
            self.at("p", "<") or self.at("p", "<=") or self.at("p", ">")
            or self.at("p", ">=") or self.at("kw", "in")
        ):
            if self.at("kw", "in"):
                self.pos += 1
                node = ("in", node, self.parse_shift())
            else:
                op = str(self.take("p").val)
                node = ("bin", op, node, self.parse_shift())
        return node

    def parse_shift(self) -> list:
        node = self.parse_sum()
        while self.at("p", "<<") or self.at("p", ">>"):
            op = str(self.take("p").val)
            node = ("bin", op, node, self.parse_sum())
        return node

    def parse_sum(self) -> list:
        node = self.parse_mul()
        while self.at("p", "+") or self.at("p", "-"):
            op = str(self.take("p").val)
            node = ("bin", op, node, self.parse_mul())
        return node

    def parse_mul(self) -> list:
        node = self.parse_unary()
        while self.at("p", "*") or self.at("p", "/") or self.at("p", "%"):
            op = str(self.take("p").val)
            node = ("bin", op, node, self.parse_unary())
        return node

    def parse_unary(self) -> list:
        if self.at("p", "-") or self.at("p", "!"):
            op = str(self.take("p").val)
            return ("un", op, self.parse_unary())
        return self.parse_postfix()

    def expr_type_name(self, node: list) -> str:
        if node[0] == "var":
            return str(node[1])
        if node[0] == "field":
            base = self.expr_type_name(node[1])
            if base:
                return base + "." + str(node[2])
        return ""

    def parse_postfix(self) -> list:
        node = self.parse_primary()
        while True:
            if self.at("p", "?") or self.at("p", "!"):
                node = ("propagate", node, str(self.take("p").val))
            elif self.at("kw", "or"):
                self.pos += 1
                stmts = self.parse_block()
                if len(stmts) == 1 and stmts[0][0] == "expr":
                    node = ("orblock", node, stmts[0][1])
                else:
                    node = ("orblockx", node, stmts)
            elif self.at("p", "."):
                self.pos += 1
                name = str(self.take("id").val)
                if self.at("p", "("):
                    if name == "push":
                        self.pos += 1
                        arg = self.parse_expr()
                        self.take_p(")")
                        node = ("push", node, arg)
                    else:
                        self.pos += 1
                        args: List[list] = []
                        while not self.at("p", ")"):
                            args.append(self.parse_expr())
                            if self.at("p", ","):
                                self.pos += 1
                        self.take_p(")")
                        node = ("methodcall", node, name, args)
                elif name == "len":
                    node = ("len", node)
                else:
                    node = ("field", node, name)
            elif self.at("p", "["):
                self.pos += 1
                if self.at("p", ".."):
                    self.pos += 1
                    start = ("int", 0)
                    end = ("len", node) if self.at("p", "]") else self.parse_expr()
                    self.take_p("]")
                    node = ("slice", node, start, end)
                else:
                    first = self.parse_expr()
                    if self.at("p", ".."):
                        self.pos += 1
                        end = ("len", node) if self.at("p", "]") else self.parse_expr()
                        self.take_p("]")
                        node = ("slice", node, first, end)
                    else:
                        self.take_p("]")
                        node = ("index", node, first)
            elif self.at("p", "{"):
                stype = self.expr_type_name(node)
                terminal = stype.rsplit(".", 1)[-1] if stype else ""
                if not terminal or not terminal[:1].isupper():
                    return node
                self.pos += 1
                inits: List[Tuple[str, list]] = []
                while not self.at("p", "}"):
                    fname = str(self.take("id").val)
                    self.take_p(":")
                    inits.append((fname, self.parse_expr()))
                    if self.at("p", ","):
                        self.pos += 1
                self.take_p("}")
                node = ("structlit", stype, inits)
            else:
                return node

    def parse_primary(self) -> list:
        tok = self.cur()
        if tok.kind == "kw" and tok.val == "match":
            return self.parse_match(False)
        if tok.kind == "id" and tok.val == "map":
            save = self.pos
            try:
                ptype = self.parse_type()
                if self.at("p", "{"):
                    self.pos += 1
                    pairs: List[Tuple[list, list]] = []
                    while not self.at("p", "}"):
                        key = self.parse_expr()
                        self.take_p(":")
                        pairs.append((key, self.parse_expr()))
                        if self.at("p", ","):
                            self.pos += 1
                    self.take_p("}")
                    return ("maptyped", ptype, pairs)
            except ValueError:
                pass
            self.pos = save
        if tok.kind == "int":
            self.pos += 1
            if (self.pos + 1 < len(self.toks) and self.toks[self.pos].kind == "p"
                    and self.toks[self.pos].val == "." and self.toks[self.pos + 1].kind == "int"):
                frac = self.toks[self.pos + 1]
                self.pos += 2
                return ("float", int(tok.val), int(frac.val), frac.digits)
            return ("int", int(tok.val))
        if tok.kind == "str":
            self.pos += 1
            return ("str", str(tok.val))
        if tok.kind == "istr":
            self.pos += 1
            nodes: List[list] = []
            for part_kind, text in tok.val:
                if part_kind == "lit":
                    nodes.append(("str", str(text)))
                    continue
                sub = Parser(lex(str(text), self.source_path), self.source_path)
                sub.structs = self.structs
                sub.func_params = self.func_params
                sub.func_returns = self.func_returns
                sub.methods = self.methods
                sub.module = self.module
                sub.import_aliases = dict(self.import_aliases)
                sub.const_exprs = self.const_exprs
                sub.type_aliases = self.type_aliases
                sub.enums = self.enums
                node = sub.parse_expr()
                if not sub.at("eof"):
                    raise ValueError(msg("msg_aot_expected", expected="end of interpolation",
                                         got=repr(sub.cur().val)))
                self.used_imports.update(sub.used_imports)
                nodes.append(node)
            return ("istr", nodes)
        if tok.kind == "kw" and tok.val in ("true", "false"):
            self.pos += 1
            return ("bool", tok.val == "true")
        if tok.kind == "p" and tok.val == "{":
            self.pos += 1
            pairs: List[Tuple[list, list]] = []
            while not self.at("p", "}"):
                key = self.parse_expr()
                self.take_p(":")
                pairs.append((key, self.parse_expr()))
                if self.at("p", ","):
                    self.pos += 1
            self.take_p("}")
            return ("map", pairs)
        if tok.kind == "p" and tok.val == "[":
            self.pos += 1
            if self.at("p", "]"):
                self.pos += 1
                save = self.pos
                try:
                    etype = self.parse_type()
                    if self.at("p", "{"):
                        return ("typedarray", "[]" + etype, self.parse_array_items())
                except ValueError:
                    pass
                self.pos = save
                return ("array", [])
            save = self.pos
            if self.at("int"):
                n = int(self.take("int").val)
                if self.at("p", "]"):
                    self.pos += 1
                    try:
                        etype = self.parse_type()
                        if self.at("p", "{"):
                            return ("fixedarray", n, etype, self.parse_array_items())
                    except ValueError:
                        pass
                self.pos = save
            items: List[list] = []
            while not self.at("p", "]"):
                items.append(self.parse_expr())
                if self.at("p", ","):
                    self.pos += 1
            self.take_p("]")
            return ("array", items)
        if tok.kind == "id":
            self.pos += 1
            name = str(tok.val)
            if name in self.import_aliases:
                self.used_imports.add(name)
            if (name in self.enums and self.pos + 1 < len(self.toks)
                    and self.toks[self.pos].kind == "p"
                    and self.toks[self.pos].val == "."
                    and self.toks[self.pos + 1].kind == "id"):
                member = str(self.toks[self.pos + 1].val)
                if member not in [m[0] for m in self.enums[name]]:
                    raise ValueError(msg("msg_enum_no_member", enum=name, name=member))
                self.pos += 2
                return ("enumval", name, member)
            if (name == "C" and self.pos + 2 < len(self.toks)
                    and self.toks[self.pos].kind == "p" and self.toks[self.pos].val == "."
                    and self.toks[self.pos + 1].kind == "id"
                    and self.toks[self.pos + 2].kind == "p" and self.toks[self.pos + 2].val == "("):
                member = str(self.toks[self.pos + 1].val)
                self.pos += 3
                args: List[list] = []
                while not self.at("p", ")"):
                    args.append(self.parse_expr())
                    if self.at("p", ","):
                        self.pos += 1
                self.take_p(")")
                return ("call", "C." + member, args)
            if (name in self.import_aliases and self.pos + 2 < len(self.toks)
                    and self.toks[self.pos].kind == "p" and self.toks[self.pos].val == "."
                    and self.toks[self.pos + 1].kind == "id"
                    and self.toks[self.pos + 2].kind == "p" and self.toks[self.pos + 2].val == "("):
                member = str(self.toks[self.pos + 1].val)
                self.pos += 3
                args: List[list] = []
                while not self.at("p", ")"):
                    args.append(self.parse_expr())
                    if self.at("p", ","):
                        self.pos += 1
                self.take_p(")")
                return ("call", name + "." + member, args)
            if self.at("p", "("):
                self.pos += 1
                args: List[list] = []
                while not self.at("p", ")"):
                    args.append(self.parse_expr())
                    if self.at("p", ","):
                        self.pos += 1
                self.take_p(")")
                return ("call", name, args)
            return ("var", name)
        if tok.kind == "p" and tok.val == "(":
            self.pos += 1
            node = self.parse_expr()
            self.take_p(")")
            return node
        raise ValueError(msg("msg_aot_unexpected", token=repr(tok.val)))

    def parse_array_items(self) -> list:
        self.take_p("{")
        items: List[list] = []
        while not self.at("p", "}"):
            items.append(self.parse_expr())
            if self.at("p", ","):
                self.pos += 1
        self.take_p("}")
        return items


# ------------------------------------------------------------- codegen

class Codegen:
    def __init__(self, funcs: Dict[str, Tuple[List[str], list]],
                 structs: Dict[str, List[Tuple[str, str]]],
                 source_path: str = "") -> None:
        self.funcs = funcs
        self.struct_defs = structs
        self.source_path = source_path
        self.struct_ids = {name: i for i, name in enumerate(structs)}
        self.layouts: Dict[str, Tuple[int, int, Dict[str, Tuple[int, str]]]] = {}
        for name, fields in structs.items():
            self.layouts[name] = self.layout_struct(fields)
        self.out: List[str] = []
        self.strings: List[Tuple[str, str]] = []
        self.lab = 0
        self.vars: Dict[str, Tuple[int, bool]] = {}
        self.var_struct: Dict[str, str] = {}
        self.ret_label = ""
        self.loops: List[Tuple[str, str]] = []

    # ---- struct layout (must match C / the interpreter) -------------
    def type_size_align(self, t: str) -> Tuple[int, int, str]:
        scalar = {
            "int": (8, 8), "i8": (1, 1), "i16": (2, 2), "i32": (4, 4), "i64": (8, 8),
            "u8": (1, 1), "u16": (2, 2), "u32": (4, 4), "u64": (8, 8),
            "f32": (4, 4), "f64": (8, 8), "bool": (1, 1), "string": (8, 8),
            "byte": (1, 1), "rune": (4, 4),
        }
        if t in scalar:
            size, align = scalar[t]
            return size, align, t
        if t.startswith("[]"):
            return 8, 8, "array"
        if t in self.layouts:
            size, align, _ = self.layouts[t]
            return size, align, "struct"
        self.err(msg("msg_aot_fieldtype", type=t))

    @staticmethod
    def align_up(v: int, a: int) -> int:
        return (v + a - 1) // a * a

    def layout_struct(self, fields: List[Tuple[str, str]]) -> Tuple[int, int, Dict[str, Tuple[int, str]]]:
        off = 0
        maxa = 1
        placed: Dict[str, Tuple[int, str]] = {}
        for fname, ftype in fields:
            size, align, kind = self.type_size_align(ftype)
            off = self.align_up(off, align)
            placed[fname] = (off, ftype)
            off += size
            maxa = max(maxa, align)
        return self.align_up(off, maxa), maxa, placed

    def struct_id(self, name: str) -> int:
        return self.struct_ids[name]

    def struct_of(self, node: list) -> Optional[str]:
        kind = node[0]
        if kind == "var":
            return self.var_struct.get(str(node[1]))
        if kind == "structlit":
            return str(node[1])
        if kind == "field":
            parent = self.struct_of(node[1])
            if parent is None:
                return None
            _, _, placed = self.layouts[parent]
            if str(node[2]) not in placed:
                self.err(msg("msg_aot_unknown_field", field=node[2], parent=parent))
            ftype = placed[str(node[2])][1]
            return ftype if ftype in self.layouts else None
        return None

    def type_of_var(self, vid: int) -> None:
        pass

    # helpers -----------------------------------------------------
    def emit(self, line: str) -> None:
        self.out.append(line)

    def label(self, prefix: str) -> str:
        self.lab += 1
        return f".L{prefix}{self.lab}"

    def var_tag(self, vid: int) -> str:
        return f"[rbp - {16 * (vid + 1)}]"

    def var_data(self, vid: int) -> str:
        return f"[rbp - {16 * (vid + 1) - 8}]"

    def tmp_tag(self, depth: int) -> str:
        return f"[rbp - {16 * (FRAME_SLOTS + depth + 1)}]"

    def tmp_data(self, depth: int) -> str:
        return f"[rbp - {16 * (FRAME_SLOTS + depth + 1) - 8}]"

    def err(self, msg: str) -> None:
        raise ValueError(msg)

    def lookup(self, name: str) -> Tuple[int, bool]:
        if name not in self.vars:
            self.err(msg_suffix("msg_undef_var", name))
        return self.vars[name]

    def declare(self, name: str, mutable: bool) -> int:
        if name in self.vars:
            return self.vars[name][0]
        if len(self.vars) >= FRAME_SLOTS:
            self.err(msg("msg_aot_locals"))
        vid = len(self.vars)
        self.vars[name] = (vid, mutable)
        return vid

    def store_tmp(self, depth: int) -> None:
        self.emit(f"mov qword ptr {self.tmp_tag(depth)}, rax")
        self.emit(f"mov qword ptr {self.tmp_data(depth)}, rdx")

    def load_tmp(self, depth: int) -> None:
        self.emit(f"mov rax, qword ptr {self.tmp_tag(depth)}")
        self.emit(f"mov rdx, qword ptr {self.tmp_data(depth)}")

    def store_var(self, vid: int) -> None:
        self.emit(f"mov qword ptr {self.var_tag(vid)}, rax")
        self.emit(f"mov qword ptr {self.var_data(vid)}, rdx")

    def load_var(self, vid: int) -> None:
        self.emit(f"mov rax, qword ptr {self.var_tag(vid)}")
        self.emit(f"mov rdx, qword ptr {self.var_data(vid)}")

    def string_lit(self, text: str) -> str:
        lab = self.label("str")
        self.strings.append((lab, text))
        return lab

    def tagged(self, depth: int, tag: int) -> None:
        self.emit(f"mov qword ptr {self.tmp_tag(depth)}, {tag}")

    # ---- expressions --------------------------------------------
    def expr(self, node: list, d: int) -> None:
        kind = node[0]
        if kind == "int":
            self.emit(f"mov edx, {node[1]}")
            self.tagged(d, 0)
            self.emit(f"mov qword ptr {self.tmp_data(d)}, rdx")
        elif kind == "float":
            self.emit(f"mov rdi, {node[1]}")
            self.emit(f"mov rsi, {node[2]}")
            self.emit(f"mov rdx, {node[3]}")
            self.emit("call rt_f64_make")
            self.emit("mov rdx, rax")
            self.tagged(d, 19)
            self.emit(f"mov qword ptr {self.tmp_data(d)}, rdx")
        elif kind == "str":
            lab = self.string_lit(str(node[1]))
            self.emit(f"lea rdx, [rip + {lab}]")
            self.tagged(d, 1)
            self.emit(f"mov qword ptr {self.tmp_data(d)}, rdx")
        elif kind == "bool":
            self.emit(f"mov edx, {1 if node[1] else 0}")
            self.tagged(d, 2)
            self.emit(f"mov qword ptr {self.tmp_data(d)}, rdx")
        elif kind == "zero":
            tag = int(node[1])
            self.emit(f"mov edi, {tag}")
            self.emit("call rt_value_zero")
            self.tagged(d, tag)
            self.emit(f"mov qword ptr {self.tmp_data(d)}, rdx")
        elif kind == "var":
            vid, _ = self.lookup(str(node[1]))
            self.load_var(vid)
            self.store_tmp(d)
        elif kind == "bin":
            self.binop(node, d)
        elif kind == "un":
            self.unop(node, d)
        elif kind == "len":
            self.len_expr(node, d)
        elif kind == "index":
            self.index(node, d)
        elif kind == "array":
            self.array_lit(node, d)
        elif kind == "structlit":
            self.struct_lit(node, d)
        elif kind == "field":
            self.field_get(node, d)
        elif kind == "push":
            self.array_push(node, d)
        elif kind == "call":
            self.call(node, d)
        else:
            self.err(msg("msg_aot_unsupported_expr", kind=kind))

    def len_expr(self, node: list, d: int) -> None:
        self.expr(node[1], d + 1)
        str_lab = self.label("lstr")
        done = self.label("ldone")
        self.emit(f"cmp qword ptr {self.tmp_tag(d + 1)}, 1")
        self.emit(f"je {str_lab}")
        self.emit(f"cmp qword ptr {self.tmp_tag(d + 1)}, 3")
        self.emit("jne .Ltyperr")
        self.emit(f"mov rdx, qword ptr {self.tmp_data(d + 1)}")
        self.emit("mov rdx, qword ptr [rdx]")
        self.tagged(d, 0)
        self.emit(f"mov qword ptr {self.tmp_data(d)}, rdx")
        self.emit(f"jmp {done}")
        self.emit(f"{str_lab}:")
        self.emit(f"mov rdi, qword ptr {self.tmp_data(d + 1)}")
        self.emit("call rt_strlen")
        self.emit("mov rdx, rax")
        self.tagged(d, 0)
        self.emit(f"mov qword ptr {self.tmp_data(d)}, rdx")
        self.emit(f"{done}:")

    def index(self, node: list, d: int) -> None:
        self.expr(node[1], d + 1)
        self.expr(node[2], d + 2)
        arr_lab = self.label("iax")
        done = self.label("idone")
        self.emit(f"cmp qword ptr {self.tmp_tag(d + 2)}, 0")
        self.emit("jne .Ltyperr")
        self.emit(f"cmp qword ptr {self.tmp_tag(d + 1)}, 3")
        self.emit(f"je {arr_lab}")
        self.emit(f"cmp qword ptr {self.tmp_tag(d + 1)}, 1")
        self.emit("jne .Ltyperr")
        self.emit(f"mov rdi, qword ptr {self.tmp_data(d + 1)}")
        self.emit(f"mov rcx, qword ptr {self.tmp_data(d + 2)}")
        self.emit("test rcx, rcx")
        self.emit("js .Ltyperr")
        self.emit("xor rax, rax")
        lab = self.label("ilen")
        loop = self.label("iloop")
        self.emit(f"{loop}:")
        self.emit("cmp byte ptr [rdi + rax], 0")
        self.emit(f"je {lab}")
        self.emit("inc rax")
        self.emit(f"jmp {loop}")
        self.emit(f"{lab}:")
        self.emit("cmp rcx, rax")
        self.emit("jae .Ltyperr")
        self.emit("movzx eax, byte ptr [rdi + rcx]")
        self.emit("mov rdx, rax")
        self.tagged(d, 0)
        self.emit(f"mov qword ptr {self.tmp_data(d)}, rdx")
        self.emit(f"jmp {done}")
        self.emit(f"{arr_lab}:")
        self.emit(f"mov rdi, qword ptr {self.tmp_data(d + 1)}")
        self.emit(f"mov rsi, qword ptr {self.tmp_data(d + 2)}")
        self.emit("call rt_arr_get")
        self.emit(f"mov qword ptr {self.tmp_tag(d)}, rax")
        self.emit(f"mov qword ptr {self.tmp_data(d)}, rdx")
        self.emit(f"{done}:")

    def array_lit(self, node: list, d: int) -> None:
        self.emit("call rt_arr_new")
        self.emit(f"mov qword ptr {self.tmp_data(d)}, rax")
        for item in node[1]:
            self.expr(item, d + 1)
            self.emit(f"mov rdi, qword ptr {self.tmp_data(d)}")
            self.emit(f"mov rsi, qword ptr {self.tmp_tag(d + 1)}")
            self.emit(f"mov rdx, qword ptr {self.tmp_data(d + 1)}")
            self.emit("call rt_arr_push")
        self.tagged(d, 3)

    def array_push(self, node: list, d: int) -> None:
        self.expr(node[1], d + 1)
        self.emit(f"cmp qword ptr {self.tmp_tag(d + 1)}, 3")
        self.emit("jne .Ltyperr")
        self.expr(node[2], d + 2)
        self.emit(f"mov rdi, qword ptr {self.tmp_data(d + 1)}")
        self.emit(f"mov rsi, qword ptr {self.tmp_tag(d + 2)}")
        self.emit(f"mov rdx, qword ptr {self.tmp_data(d + 2)}")
        self.emit("call rt_arr_push")
        self.emit(f"mov rdx, qword ptr {self.tmp_data(d + 1)}")
        self.tagged(d, 3)
        self.emit(f"mov qword ptr {self.tmp_data(d)}, rdx")

    def field_get(self, node: list, d: int) -> None:
        parent = self.struct_of(node[1])
        if parent is None:
            self.err(msg("msg_aot_infer_struct", field=node[2]))
        _, _, placed = self.layouts[parent]
        if str(node[2]) not in placed:
            self.err(msg("msg_aot_unknown_field", field=node[2], parent=parent))
        offset, ftype = placed[str(node[2])]
        self.expr(node[1], d + 1)
        self.emit(f"cmp qword ptr {self.tmp_tag(d + 1)}, {100 + self.struct_id(parent)}")
        self.emit("jne .Ltyperr")
        self.emit(f"mov rax, qword ptr {self.tmp_data(d + 1)}")
        self.emit(f"add rax, {offset}")
        if ftype in ("int", "i64", "u64", "string") or ftype.startswith("[]"):
            self.emit("mov rdx, qword ptr [rax]")
            self.tagged(d, 3 if ftype.startswith("[]") else TYPE_TAGS[ftype])
        elif ftype in ("i8", "byte"):
            self.emit("movsx rdx, byte ptr [rax]" if ftype == "i8" else "movzx edx, byte ptr [rax]")
            self.tagged(d, TYPE_TAGS[ftype])
        elif ftype in ("u8",):
            self.emit("movzx edx, byte ptr [rax]")
            self.tagged(d, TYPE_TAGS[ftype])
        elif ftype in ("i16",):
            self.emit("movsx rdx, word ptr [rax]")
            self.tagged(d, TYPE_TAGS[ftype])
        elif ftype in ("u16",):
            self.emit("movzx edx, word ptr [rax]")
            self.tagged(d, TYPE_TAGS[ftype])
        elif ftype in ("i32", "rune"):
            self.emit("movsxd rdx, dword ptr [rax]")
            self.tagged(d, TYPE_TAGS[ftype])
        elif ftype in ("u32",):
            self.emit("mov edx, dword ptr [rax]")
            self.tagged(d, TYPE_TAGS[ftype])
        elif ftype == "bool":
            self.emit("movzx edx, byte ptr [rax]")
            self.tagged(d, 2)
        elif ftype == "f64":
            self.emit("mov rdx, qword ptr [rax]")
            self.tagged(d, 19)
        elif ftype == "f32":
            self.emit("movss xmm0, dword ptr [rax]")
            self.emit("cvtss2sd xmm0, xmm0")
            self.emit("movq rdx, xmm0")
            self.tagged(d, 18)
        else:
            self.emit("mov rdx, rax")
            self.tagged(d, 100 + self.struct_id(ftype))
        self.emit(f"mov qword ptr {self.tmp_data(d)}, rdx")

    def field_tag(self, ftype: str) -> int:
        if ftype.startswith("[]"):
            return 3
        return TYPE_TAGS[ftype] if ftype in TYPE_TAGS else 100 + self.struct_id(ftype)

    def emit_field_store(self, ftype: str, d: int) -> None:
        if ftype in ("int", "i64", "u64", "string", "f64") or ftype.startswith("[]"):
            self.emit(f"mov rax, qword ptr {self.tmp_data(d)}")
            self.emit("mov qword ptr [rdi], rax")
        elif ftype in ("i8", "u8", "byte", "bool"):
            self.emit(f"mov al, byte ptr {self.tmp_data(d)}")
            self.emit("mov byte ptr [rdi], al")
        elif ftype in ("i16", "u16"):
            self.emit(f"mov ax, word ptr {self.tmp_data(d)}")
            self.emit("mov word ptr [rdi], ax")
        elif ftype in ("i32", "u32", "rune"):
            self.emit(f"mov eax, dword ptr {self.tmp_data(d)}")
            self.emit("mov dword ptr [rdi], eax")
        elif ftype == "f32":
            self.emit(f"movq xmm0, qword ptr {self.tmp_data(d)}")
            self.emit("cvtsd2ss xmm0, xmm0")
            self.emit("movss dword ptr [rdi], xmm0")
        else:
            child_size, _, _ = self.layouts[ftype]
            self.emit(f"mov rsi, qword ptr {self.tmp_data(d)}")
            self.emit(f"mov rcx, {child_size}")
            self.emit("rep movsb")

    def zero_alloc(self, size: int, d: int) -> None:
        self.emit(f"mov rdi, {size}")
        self.emit("call rt_alloc")
        self.emit(f"mov qword ptr {self.tmp_data(d)}, rax")
        self.emit("mov rdi, rax")
        self.emit("xor eax, eax")
        self.emit(f"mov rcx, {size}")
        self.emit("rep stosb")

    def zero_struct_fields(self, name: str, d: int, base: int = 0) -> None:
        _, _, placed = self.layouts[name]
        for _, (offset, ftype) in placed.items():
            if ftype == "string":
                self.emit(f"mov rdi, qword ptr {self.tmp_data(d)}")
                self.emit(f"add rdi, {base + offset}")
                self.emit("cmp qword ptr [rdi], 0")
                skip = self.label("zs")
                self.emit(f"jne {skip}")
                self.emit("mov edi, 1")
                self.emit("call rt_value_zero")
                self.emit(f"mov rdi, qword ptr {self.tmp_data(d)}")
                self.emit(f"add rdi, {base + offset}")
                self.emit("mov qword ptr [rdi], rdx")
                self.emit(f"{skip}:")
            elif ftype.startswith("[]"):
                skip = self.label("za")
                self.emit(f"mov rdi, qword ptr {self.tmp_data(d)}")
                self.emit(f"add rdi, {base + offset}")
                self.emit("cmp qword ptr [rdi], 0")
                self.emit(f"jne {skip}")
                self.emit("call rt_arr_new")
                self.emit(f"mov rdi, qword ptr {self.tmp_data(d)}")
                self.emit(f"add rdi, {base + offset}")
                self.emit("mov qword ptr [rdi], rax")
                self.emit(f"{skip}:")
            elif ftype in self.layouts:
                self.zero_struct_fields(ftype, d, base + offset)

    def struct_lit(self, node: list, d: int) -> None:
        name = str(node[1])
        if name not in self.layouts:
            self.err(msg("msg_aot_unknown_struct", name=name))
        size, _, placed = self.layouts[name]
        inits = node[2]
        for fname, _ in inits:
            if fname not in placed:
                self.err(msg("msg_aot_unknown_field", field=fname, parent=name))
        self.zero_alloc(size, d)
        for fname, value in inits:
            offset, ftype = placed[fname]
            self.expr(value, d + 1)
            self.emit(f"cmp qword ptr {self.tmp_tag(d + 1)}, {self.field_tag(ftype)}")
            self.emit("jne .Ltyperr")
            self.emit(f"mov rdi, qword ptr {self.tmp_data(d)}")
            self.emit(f"add rdi, {offset}")
            self.emit_field_store(ftype, d + 1)
        self.zero_struct_fields(name, d)
        self.tagged(d, 100 + self.struct_id(name))
        self.emit(f"mov rdx, qword ptr {self.tmp_data(d)}")
        self.emit(f"mov qword ptr {self.tmp_data(d)}, rdx")


    def binop(self, node: list, d: int) -> None:
        op = str(node[1])
        if op in ("&&", "||"):
            self.logical(op, node, d)
            return
        codes = {"+": 43, "-": 45, "*": 42, "/": 47, "%": 37,
                 "<": 60, ">": 62, "==": 301, "!=": 302, "<=": 303, ">=": 304}
        self.expr(node[2], d)
        self.expr(node[3], d + 1)
        self.emit(f"mov edi, {codes[op]}")
        self.emit(f"mov rsi, qword ptr {self.tmp_tag(d)}")
        self.emit(f"mov rdx, qword ptr {self.tmp_data(d)}")
        self.emit(f"mov rcx, qword ptr {self.tmp_tag(d + 1)}")
        self.emit(f"mov r8, qword ptr {self.tmp_data(d + 1)}")
        self.emit("call rt_bin_op")
        self.store_tmp(d)

    def bin_add(self, d: int) -> None:
        ls = self.label("adds")
        ld = self.label("addd")
        self.emit("cmp rax, 0")
        self.emit(f"jne {ls}")
        self.emit("cmp rdx, 0")
        self.emit("jne .Ltyperr")
        self.emit(f"mov rax, qword ptr {self.tmp_data(d)}")
        self.emit(f"mov rcx, qword ptr {self.tmp_data(d + 1)}")
        self.emit("add rax, rcx")
        self.emit("mov rdx, rax")
        self.tagged(d, 0)
        self.emit("jmp " + ld)
        self.emit(f"{ls}:")
        self.emit("cmp rax, 1")
        self.emit("jne .Ltyperr")
        self.emit("cmp rdx, 1")
        self.emit("jne .Ltyperr")
        self.emit(f"mov rdi, qword ptr {self.tmp_data(d)}")
        self.emit(f"mov rsi, qword ptr {self.tmp_data(d + 1)}")
        self.emit("call rt_str_concat")
        self.emit("mov rdx, rax")
        self.tagged(d, 1)
        self.emit(f"{ld}:")
        self.emit(f"mov qword ptr {self.tmp_data(d)}, rdx")

    def bin_equality(self, op: str, d: int) -> None:
        lstr = self.label("eqs")
        lend = self.label("eqe")
        self.emit("cmp rax, 0")
        self.emit(f"jne {lstr}")
        self.emit("cmp rdx, 0")
        self.emit("jne .Ltyperr")
        self.emit(f"mov rax, qword ptr {self.tmp_data(d)}")
        self.emit(f"mov rcx, qword ptr {self.tmp_data(d + 1)}")
        self.emit("cmp rax, rcx")
        self.emit("sete al" if op == "==" else "setne al")
        self.emit("movzx eax, al")
        self.emit("mov rdx, rax")
        self.tagged(d, 2)
        self.emit(f"jmp {lend}")
        self.emit(f"{lstr}:")
        self.emit("cmp rax, 1")
        self.emit("jne .Ltyperr")
        self.emit("cmp rdx, 1")
        self.emit("jne .Ltyperr")
        self.emit(f"mov rdi, qword ptr {self.tmp_data(d)}")
        self.emit(f"mov rsi, qword ptr {self.tmp_data(d + 1)}")
        self.emit("call rt_str_eq")
        if op == "!=":
            self.emit("xor eax, 1")
        self.emit("mov rdx, rax")
        self.tagged(d, 2)
        self.emit(f"{lend}:")
        self.emit(f"mov qword ptr {self.tmp_data(d)}, rdx")

    def logical(self, op: str, node: list, d: int) -> None:
        short = self.label("lsc")
        done = self.label("lsd")
        self.expr(node[2], d)
        self.emit(f"cmp qword ptr {self.tmp_tag(d)}, 2")
        self.emit("jne .Ltyperr")
        self.emit(f"cmp qword ptr {self.tmp_data(d)}, 0")
        self.emit(("je " if op == "&&" else "jne ") + short)
        self.expr(node[3], d)
        self.emit(f"cmp qword ptr {self.tmp_tag(d)}, 2")
        self.emit("jne .Ltyperr")
        self.emit("jmp " + done)
        self.emit(f"{short}:")
        self.emit("mov edx, 0" if op == "&&" else "mov edx, 1")
        self.tagged(d, 2)
        self.emit(f"{done}:")
        self.emit(f"mov qword ptr {self.tmp_data(d)}, rdx")

    def unop(self, node: list, d: int) -> None:
        op = str(node[1])
        self.expr(node[2], d + 1)
        if op == "-":
            self.emit(f"mov rdi, qword ptr {self.tmp_tag(d + 1)}")
            self.emit(f"mov rsi, qword ptr {self.tmp_data(d + 1)}")
            self.emit("call rt_num_neg")
            self.store_tmp(d)
        else:
            self.emit(f"cmp qword ptr {self.tmp_tag(d + 1)}, 2")
            self.emit("jne .Ltyperr")
            self.emit(f"mov rax, qword ptr {self.tmp_data(d + 1)}")
            self.emit("xor rax, 1")
            self.emit("mov rdx, rax")
            self.tagged(d, 2)
        self.emit(f"mov qword ptr {self.tmp_data(d)}, rdx")

    def call(self, node: list, d: int) -> None:
        name = str(node[1])
        args: List[list] = node[2]
        if name in TYPE_TAGS:
            if len(args) != 1:
                self.err(msg("msg_aot_arg_one", name=name))
            self.expr(args[0], d + 1)
            self.emit(f"mov edi, {TYPE_TAGS[name]}")
            self.emit(f"mov rsi, qword ptr {self.tmp_tag(d + 1)}")
            self.emit(f"mov rdx, qword ptr {self.tmp_data(d + 1)}")
            self.emit("call rt_cast")
            self.emit("mov rdx, rax")
            self.tagged(d, TYPE_TAGS[name])
            self.emit(f"mov qword ptr {self.tmp_data(d)}, rdx")
            return
        if name in ("println", "print"):
            for arg in args:
                self.expr(arg, d + 1)
                self.emit(f"mov rdi, qword ptr {self.tmp_tag(d + 1)}")
                self.emit(f"mov rsi, qword ptr {self.tmp_data(d + 1)}")
                self.emit("call rt_print_val")
            if name == "println":
                self.emit("lea rdi, [rip + .Lnl]")
                self.emit("mov esi, 1")
                self.emit("call rt_write")
            self.emit("xor eax, eax")
            self.emit("xor edx, edx")
            self.store_tmp(d)
            return
        if name == "eprintln":
            if len(args) != 1:
                self.err(msg("msg_aot_arg_eprintln"))
            self.expr(args[0], d + 1)
            self.emit(f"cmp qword ptr {self.tmp_tag(d + 1)}, 1")
            self.emit("jne .Ltyperr")
            self.emit(f"mov rdi, qword ptr {self.tmp_data(d + 1)}")
            self.emit("call rt_eprintln")
            self.emit("xor eax, eax")
            self.emit("xor edx, edx")
            self.store_tmp(d)
            return
        if name == "str":
            if len(args) != 1:
                self.err(msg("msg_aot_arg_str"))
            self.str_builtin(args[0], d)
            return
        if name == "exit":
            if len(args) != 1:
                self.err(msg("msg_aot_arg_exit"))
            self.expr(args[0], d + 1)
            self.emit(f"mov rdi, qword ptr {self.tmp_data(d + 1)}")
            self.emit("call rt_exit")
            return
        if name == "argc":
            if len(args) != 0:
                self.err(msg("msg_aot_arg_argc"))
            self.emit("mov rdx, qword ptr [rip + g_argc]")
            self.tagged(d, 0)
            self.emit(f"mov qword ptr {self.tmp_data(d)}, rdx")
            return
        if name == "chr":
            if len(args) != 1:
                self.err(msg("msg_aot_arg_chr"))
            self.expr(args[0], d + 1)
            self.emit(f"cmp qword ptr {self.tmp_tag(d + 1)}, 0")
            self.emit("jne .Ltyperr")
            self.emit(f"mov rdi, qword ptr {self.tmp_data(d + 1)}")
            self.emit("call rt_chr")
            self.emit("mov rdx, rax")
            self.tagged(d, 1)
            self.emit(f"mov qword ptr {self.tmp_data(d)}, rdx")
            return
        if name in ("write_file", "append_file"):
            if len(args) != 2:
                self.err(msg("msg_aot_arg_two", name=name))
            self.expr(args[0], d + 1)
            self.expr(args[1], d + 2)
            self.emit(f"cmp qword ptr {self.tmp_tag(d + 1)}, 1")
            self.emit("jne .Ltyperr")
            self.emit(f"cmp qword ptr {self.tmp_tag(d + 2)}, 1")
            self.emit("jne .Ltyperr")
            self.emit(f"mov rdi, qword ptr {self.tmp_data(d + 1)}")
            self.emit(f"mov rsi, qword ptr {self.tmp_data(d + 2)}")
            self.emit("mov edx, " + ("1" if name == "append_file" else "0"))
            self.emit("call rt_write_file")
            self.emit("mov edx, 1")
            self.tagged(d, 2)
            self.emit(f"mov qword ptr {self.tmp_data(d)}, rdx")
            return
        if name in ("arg", "read_file"):
            if len(args) != 1:
                self.err(msg("msg_aot_arg_one", name=name))
            self.expr(args[0], d + 1)
            if name == "arg":
                self.emit(f"cmp qword ptr {self.tmp_tag(d + 1)}, 0")
                self.emit("jne .Ltyperr")
                self.emit(f"mov rdi, qword ptr {self.tmp_data(d + 1)}")
                self.emit("call rt_arg")
            else:
                self.emit(f"cmp qword ptr {self.tmp_tag(d + 1)}, 1")
                self.emit("jne .Ltyperr")
                self.emit(f"mov rdi, qword ptr {self.tmp_data(d + 1)}")
                self.emit("call rt_read_file")
            self.emit("mov rdx, rax")
            self.tagged(d, 1)
            self.emit(f"mov qword ptr {self.tmp_data(d)}, rdx")
            return
        if name not in self.funcs:
            self.err(msg_suffix("msg_undef_fn", name))
        params, _ = self.funcs[name]
        if len(args) != len(params):
            self.err(msg("msg_aot_wrong_argc", name=name))
        if len(args) > 3:
            self.err(msg("msg_aot_params"))
        for i, arg in enumerate(args):
            self.expr(arg, d + 1 + i)
        regs = (("rdi", "rsi"), ("rdx", "rcx"), ("r8", "r9"))
        for i in range(len(args)):
            self.emit(f"mov {regs[i][0]}, qword ptr {self.tmp_tag(d + 1 + i)}")
            self.emit(f"mov {regs[i][1]}, qword ptr {self.tmp_data(d + 1 + i)}")
        self.emit(f"call fn_{name}")
        self.store_tmp(d)

    def str_builtin(self, arg: list, d: int) -> None:
        self.expr(arg, d + 1)
        self.emit(f"mov rdi, qword ptr {self.tmp_tag(d + 1)}")
        self.emit(f"mov rsi, qword ptr {self.tmp_data(d + 1)}")
        self.emit("call rt_value_str")
        self.emit("mov rdx, rax")
        self.tagged(d, 1)
        self.emit(f"mov qword ptr {self.tmp_data(d)}, rdx")

    def set_stmt(self, st: list) -> None:
        target, value = st[1], st[2]
        if target[0] == "var":
            name = str(target[1])
            if name in self.vars:
                vid, mutable = self.vars[name]
                if not mutable:
                    self.err(msg_suffix("msg_immut", name))
            else:
                vid = self.declare(name, False)
            self.expr(value, 0)
            self.load_tmp(0)
            self.store_var(vid)
            stype = self.struct_of(value)
            if stype is not None:
                self.var_struct[name] = stype
            else:
                self.var_struct.pop(name, None)
            return
        if target[0] == "field":
            self.set_field(target, value)
            return
        if target[0] == "index":
            self.set_index(target, value)
            return
        self.err(msg("msg_aot_assign_target"))

    def set_field(self, target: list, value: list) -> None:
        parent = self.struct_of(target[1])
        if parent is None:
            self.err(msg("msg_aot_infer_struct", field=target[2]))
        _, _, placed = self.layouts[parent]
        if str(target[2]) not in placed:
            self.err(msg("msg_aot_unknown_field", field=target[2], parent=parent))
        offset, ftype = placed[str(target[2])]
        self.expr(target[1], 1)
        self.emit(f"cmp qword ptr {self.tmp_tag(1)}, {100 + self.struct_id(parent)}")
        self.emit("jne .Ltyperr")
        self.emit(f"mov rdi, qword ptr {self.tmp_data(1)}")
        self.emit(f"add rdi, {offset}")
        self.emit(f"mov qword ptr {self.tmp_data(0)}, rdi")
        self.expr(value, 1)
        self.emit(f"cmp qword ptr {self.tmp_tag(1)}, {self.field_tag(ftype)}")
        self.emit("jne .Ltyperr")
        self.emit(f"mov rdi, qword ptr {self.tmp_data(0)}")
        self.emit_field_store(ftype, 1)

    def set_index(self, target: list, value: list) -> None:
        self.expr(target[1], 1)
        self.expr(target[2], 2)
        self.expr(value, 3)
        self.emit(f"cmp qword ptr {self.tmp_tag(1)}, 3")
        self.emit("jne .Ltyperr")
        self.emit(f"cmp qword ptr {self.tmp_tag(2)}, 0")
        self.emit("jne .Ltyperr")
        self.emit(f"mov rdi, qword ptr {self.tmp_data(1)}")
        self.emit(f"mov rsi, qword ptr {self.tmp_data(2)}")
        self.emit(f"mov rdx, qword ptr {self.tmp_tag(3)}")
        self.emit(f"mov rcx, qword ptr {self.tmp_data(3)}")
        self.emit("call rt_arr_set")

    # ---- statements ---------------------------------------------
    def block(self, stmts: list) -> None:
        for st in stmts:
            self.stmt(st)

    def cond_check(self, d: int, false_label: str) -> None:
        self.emit(f"cmp qword ptr {self.tmp_tag(d)}, 2")
        self.emit("jne .Ltyperr")
        self.emit(f"cmp qword ptr {self.tmp_data(d)}, 0")
        self.emit(f"je {false_label}")

    def stmt(self, st: list) -> None:
        kind = st[0]
        if kind == "expr":
            self.expr(st[1], 0)
        elif kind == "block":
            self.block(st[1])
        elif kind == "vardecl":
            name, expr, mutable = st[1], st[2], st[3]
            vid = self.declare(str(name), bool(mutable))
            if expr is None:
                self.emit("xor eax, eax")
                self.emit("xor edx, edx")
            else:
                self.expr(expr, 0)
                self.load_tmp(0)
            self.store_var(vid)
            stype = self.struct_of(expr) if expr is not None else None
            if stype is not None:
                self.var_struct[str(name)] = stype
            else:
                self.var_struct.pop(str(name), None)
        elif kind == "assign":
            name, expr = str(st[1]), st[2]
            if name in self.vars:
                vid, mutable = self.vars[name]
                if not mutable:
                    self.err(msg_suffix("msg_immut", name))
            else:
                vid = self.declare(name, False)   # `x = e` declares immutable
            self.expr(expr, 0)
            self.load_tmp(0)
            self.store_var(vid)
        elif kind == "set":
            self.set_stmt(st)
        elif kind == "inc":
            name, delta = str(st[1]), int(st[2])
            vid, mutable = self.lookup(name)
            if not mutable:
                self.err(msg_suffix("msg_immut", name))
            self.emit("mov edi, 43")
            self.emit(f"mov rsi, qword ptr {self.var_tag(vid)}")
            self.emit(f"mov rdx, qword ptr {self.var_data(vid)}")
            self.emit("mov rcx, 0")
            self.emit(f"mov r8, {delta}")
            self.emit("call rt_bin_op")
            self.emit(f"mov qword ptr {self.var_tag(vid)}, rax")
            self.emit(f"mov qword ptr {self.var_data(vid)}, rdx")
        elif kind == "if":
            cond, then, other = st[1], st[2], st[3]
            els = self.label("else")
            end = self.label("endif")
            self.expr(cond, 0)
            self.cond_check(0, els)
            self.block(then)
            self.emit(f"jmp {end}")
            self.emit(f"{els}:")
            if other is not None:
                self.stmt(other)
            self.emit(f"{end}:")
        elif kind == "for":
            init, cond, post, body = st[1], st[2], st[3], st[4]
            top = self.label("for")
            cont = self.label("cont")
            end = self.label("endfor")
            if init is not None:
                self.stmt(init)
            self.emit(f"{top}:")
            self.expr(cond, 0)
            self.cond_check(0, end)
            self.loops.append((end, cont))
            self.block(body)
            self.loops.pop()
            self.emit(f"{cont}:")
            if post is not None:
                self.stmt(post)
            self.emit(f"jmp {top}")
            self.emit(f"{end}:")
        elif kind == "break":
            if not self.loops:
                self.err(msg("msg_break_outside"))
            self.emit(f"jmp {self.loops[-1][0]}")
        elif kind == "cont":
            if not self.loops:
                self.err(msg("msg_cont_outside"))
            self.emit(f"jmp {self.loops[-1][1]}")
        elif kind == "return":
            expr = st[1]
            if expr is None:
                self.emit("xor eax, eax")
                self.emit("xor edx, edx")
            else:
                self.expr(expr, 0)
                self.load_tmp(0)
            self.emit(f"jmp {self.ret_label}")
        else:
            self.err(msg("msg_aot_unsupported_stmt", kind=kind))

    # ---- functions / program ------------------------------------
    def function(self, name: str, params: List[str], body: list) -> None:
        self.vars = {}
        self.var_struct = {}
        self.ret_label = f".Lret_{name}"
        self.emit(f"fn_{name}:")
        self.emit("push rbp")
        self.emit("mov rbp, rsp")
        self.emit(f"sub rsp, {FRAME_BYTES}")
        regs = (("rdi", "rsi"), ("rdx", "rcx"), ("r8", "r9"))
        if len(params) > 3:
            self.err(msg("msg_aot_params"))
        for i, pname in enumerate(params):
            vid = self.declare(pname, False)     # V params are immutable
            self.emit(f"mov qword ptr {self.var_tag(vid)}, {regs[i][0]}")
            self.emit(f"mov qword ptr {self.var_data(vid)}, {regs[i][1]}")
        self.block(body)
        self.emit("xor eax, eax")
        self.emit("xor edx, edx")
        self.emit(f"{self.ret_label}:")
        self.emit("leave")
        self.emit("ret")

    def program(self) -> str:
        if "main" not in self.funcs:
            self.err(msg("msg_nomain"))
        self.emit(".intel_syntax noprefix")
        self.emit(".section .text")
        self.emit(".globl _start")
        self.emit("_start:")
        self.emit("mov rax, qword ptr [rsp]")
        self.emit("mov qword ptr [rip + g_argc], rax")
        self.emit("lea rax, [rsp + 8]")
        self.emit("mov qword ptr [rip + g_argv], rax")
        self.emit("call rt_init")
        src_lab = self.string_lit(self.source_path)
        self.emit(f"lea rdi, [rip + {src_lab}]")
        self.emit("call rt_argv_prepare")
        self.emit("call fn_main")
        self.emit("xor edi, edi")
        self.emit("call rt_exit")
        for name, (params, body) in self.funcs.items():
            self.function(name, params, body)
        self.emit(".Ltyperr:")
        self.emit("lea rdi, [rip + .Lmsg_type]")
        self.emit("call rt_error")
        self.emit(".section .rodata")
        self.emit('.Lnl: .asciz "\\n"')
        self.emit('.Lmsg_true: .asciz "true"')
        self.emit('.Lmsg_false: .asciz "false"')
        self.emit(f'.Lmsg_type: .asciz "{escape_asm(msg("msg_type"))}"')
        for lab, text in self.strings:
            self.emit(f'{lab}: .asciz "{escape_asm(text)}"')
        self.emit('.section .note.GNU-stack,"",@progbits')
        return "\n".join(self.out) + "\n"


def escape_asm(text: str) -> str:
    out: List[str] = []
    for ch in text:
        if ch == '"':
            out.append('\\"')
        elif ch == "\\":
            out.append("\\\\")
        elif ch == "\n":
            out.append("\\n")
        elif ch == "\t":
            out.append("\\t")
        elif ch == "\r":
            out.append("\\r")
        elif ch == "\0":
            out.append("\\0")
        elif 32 <= ord(ch):
            out.append(ch)
        else:
            out.append("?")
    return "".join(out)


def main() -> int:
    if len(sys.argv) != 2:
        print(msg("msg_usage_vc"), file=sys.stderr)
        return 2
    try:
        with open(sys.argv[1], "r", encoding="utf-8") as fh:
            src = fh.read()
        parser = Parser(lex(src))
        funcs = parser.parse_program()
        if parser.methods:
            raise ValueError(msg("msg_aot_method_c_only"))
        asm = Codegen(funcs, parser.structs, sys.argv[1]).program()
        sys.stdout.write(asm)
    except (ValueError, OSError) as exc:
        print(msg("vc_prefix") + str(exc), file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
