#!/usr/bin/env python3
"""Shared V-subset front end: lexer, parser, AST nodes, type helpers, spans.

This module is the single source of truth for `lex()` and `Parser` used by the
C/TCC backend (`vtcc.py`), the module loader (`modules.py`), the semantic checker
(`sem.py`), and the legacy Python AOT code generator (`vc.py`).  Interpreter/vgen
remain frozen on the shared subset and do not consume this Python AST yet.
"""

from __future__ import annotations

import ast
import os
import re
import sys
from dataclasses import dataclass, field
from pathlib import Path
from bisect import bisect_right
from typing import Callable, Dict, List, Optional, Tuple

# User-facing text lives in messages.inc, shared with the assembly runtime and
# translated as one file. front.py parses the .asciz bodies; symbol names stay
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
    "pub", "as", "is", "const", "enum", "type", "match", "defer", "assert", "or",
    "none", "unsafe",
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
    defaults: Dict[int, list] = field(default_factory=dict)
    variadic: bool = False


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


@dataclass
class GenericFunc:
    """A `fn name<T>(...)` declaration; bodies are instantiated on demand."""
    name: str
    tparams: List[str]
    params: List[str]
    param_types: List[Tuple[str, str]]
    ret: str
    body: list
    public: bool = False
    module: str = "main"


@dataclass
class GenericStruct:
    """A `struct Name[T] { ... }` declaration; instances are generated on demand."""
    name: str
    tparams: List[str]
    fields: List[Tuple[str, str]]
    public: bool = False
    module: str = "main"


TYPE_TAGS = {
    "int": 0, "string": 1, "bool": 2,
    "i8": 10, "i16": 11, "i32": 12, "i64": 13,
    "u8": 14, "u16": 15, "u32": 16, "u64": 17,
    "f32": 18, "f64": 19, "byte": 14, "rune": 12,
    "voidptr": 22,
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


_TYPE_IDENT = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")


def subst_type(t: str, binds: Dict[str, str]) -> str:
    """Replace type-parameter identifiers in a type annotation."""
    if not t or not binds:
        return t
    return _TYPE_IDENT.sub(lambda m: binds.get(m.group(0), m.group(0)), t)


TYPE_SLOTS = {
    "zeroopt": (1,), "typedarray": (1,), "fixedarray": (2,), "structlit": (1,),
    "positionalstructlit": (1,), "zeroiface": (1,), "vardecl": (4,),
    "maptyped": (1,), "is": (2,), "as": (2,), "gcall": (2,),
}


def subst_node(node: object, binds: Dict[str, str]) -> object:
    """Copy an AST subtree, replacing type parameters in annotation slots."""
    if isinstance(node, list):
        if node and node[0] == "lambda":
            out = [subst_node(item, binds) for item in node]
            out[2] = [(pname, subst_type(ptype, binds))
                      for pname, ptype in node[2]]
            out[3] = subst_type(str(node[3]), binds)
            return out
        return [subst_node(item, binds) for item in node]
    if not isinstance(node, tuple) or not node:
        return node
    if node[0] == "lambda":
        return ("lambda", subst_node(node[1], binds),
                [(pname, subst_type(ptype, binds)) for pname, ptype in node[2]],
                subst_type(str(node[3]), binds), subst_node(node[4], binds), [],
                None if len(node) <= 6 or node[6] is None else list(node[6]))
    slots = TYPE_SLOTS.get(str(node[0]), ())
    items = list(node)
    for idx in range(1, len(items)):
        if idx in slots:
            items[idx] = _subst_slot(items[idx], binds)
        else:
            items[idx] = subst_node(items[idx], binds)
    return tuple(items)


def _subst_slot(value: object, binds: Dict[str, str]) -> object:
    if isinstance(value, str):
        return subst_type(value, binds)
    if isinstance(value, list):
        return [subst_type(item, binds) if isinstance(item, str)
                else subst_node(item, binds) for item in value]
    return subst_node(value, binds)


def type_params_in(t: str) -> List[str]:
    """Identifiers used in a type annotation, in source order."""
    if not t:
        return []
    return _TYPE_IDENT.findall(t)


def mangle_type(t: str) -> str:
    """Collapse a type into a C identifier fragment (`[]int` -> `arr_int`)."""
    s = t
    s = s.replace("[]", "arr_")
    s = re.sub(r"\[(\d+)\]", lambda m: "fix" + m.group(1) + "_", s)
    s = s.replace("map[", "map_").replace("]", "_")
    s = s.replace("?", "opt_").replace("!", "res_")
    s = re.sub(r"[^A-Za-z0-9_]", "_", s)
    s = re.sub(r"_+", "_", s).strip("_")
    return s or "v"


def mangle_instance(name: str, targs: List[str]) -> str:
    """Mangled symbol for one instantiation of a generic declaration."""
    return name + "__" + "__".join(mangle_type(t) for t in targs)


def _targ_ok(text: str) -> bool:
    """Whether `text` could be a type argument rather than an index expression."""
    return bool(_TYPE_TARG.match(text))


_TYPE_TARG = re.compile(r"^[\[\]?!]*[A-Za-z_]")


def fn_type_text(params: List[str], ret: str) -> str:
    """Canonical text for a function type: `fn(int,string)bool`."""
    return "fn(" + ",".join(params) + ")" + ret


def fn_type_pretty(params: List[str], ret: str) -> str:
    """V-style rendering of a function type: `fn (int, int) int`."""
    text = "fn (" + ", ".join(params) + ")"
    return text + (" " + ret if ret else "")


def fn_type_parts(t: str) -> Optional[Tuple[List[str], str]]:
    """Split `fn(A,B)R` into ([A, B], R); None for any other type."""
    if not t or not t.startswith("fn("):
        return None
    depth = 0
    end = -1
    for i, ch in enumerate(t):
        if ch == "(":
            depth += 1
        elif ch == ")":
            depth -= 1
            if depth == 0:
                end = i
                break
    if end < 0:
        return None
    inner = t[3:end]
    params: List[str] = []
    if inner:
        depth = 0
        cur = ""
        for ch in inner:
            if ch in "([":
                depth += 1
            elif ch in ")]":
                depth -= 1
            if ch == "," and depth == 0:
                params.append(cur)
                cur = ""
                continue
            cur += ch
        params.append(cur)
    return params, t[end + 1:]


def is_fn_type(t: str) -> bool:
    return fn_type_parts(t) is not None


def multi_return_types(t: str) -> Optional[List[str]]:
    """Split a multi-return annotation `(a,b)` into its member types.

    Returns None for single-value types, so callers can keep the existing
    single-return paths untouched. Commas inside `map[k]v`, `[]T` or nested
    parentheses do not split the list.
    """
    if len(t) < 3 or t[0] != "(" or t[-1] != ")":
        return None
    inner = t[1:-1]
    parts: List[str] = []
    depth = 0
    start = 0
    for i, ch in enumerate(inner):
        if ch in "[(":
            depth += 1
        elif ch in "])":
            depth -= 1
        elif ch == "," and depth == 0:
            parts.append(inner[start:i].strip())
            start = i + 1
    parts.append(inner[start:].strip())
    if len(parts) < 2 or not all(parts):
        return None
    return parts


def multi_return_text(parts: List[str]) -> str:
    return "(" + ", ".join(parts) + ")"


_TYPE_NAME_AT = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")


def type_args_at(t: str, i: int) -> Optional[Tuple[List[str], int]]:
    """Parse `[A, B]` at offset `i`; return (args, index just past `]`)."""
    if i >= len(t) or t[i] != "[":
        return None
    depth = 0
    end = -1
    for k in range(i, len(t)):
        ch = t[k]
        if ch == "[":
            depth += 1
        elif ch == "]":
            depth -= 1
            if depth == 0:
                end = k
                break
    if end < 0:
        return None
    inner = t[i + 1:end]
    args: List[str] = []
    depth = 0
    start = 0
    for k, ch in enumerate(inner):
        if ch == "[":
            depth += 1
        elif ch == "]":
            depth -= 1
        elif ch == "," and depth == 0:
            args.append(inner[start:k])
            start = k + 1
    args.append(inner[start:])
    trimmed = [a.strip() for a in args if a.strip()]
    return trimmed, end + 1


def generic_type_parts(t: str) -> Optional[Tuple[str, List[str]]]:
    """Split `Base[A, B]` into (base, args); None when `t` has no arguments."""
    if not t:
        return None
    i = 0
    while i < len(t) and t[i] in "?!":
        i += 1
    rest = t[i:]
    for prefix in ("[]",):
        if rest.startswith(prefix):
            inner = generic_type_parts(rest[len(prefix):])
            return inner
    fixed = re.match(r"\[(\d+)\]", rest)
    if fixed:
        return generic_type_parts(rest[fixed.end():])
    if rest.startswith("map["):
        parts = split_map_type(rest)
        if parts:
            return None
    match = _TYPE_NAME_AT.match(rest)
    if not match:
        return None
    base = match.group(0)
    j = match.end()
    while j < len(rest) and rest[j] == ".":
        more = _TYPE_NAME_AT.match(rest, j + 1)
        if not more:
            break
        base += "." + more.group(0)
        j = more.end()
    parsed = type_args_at(rest, j)
    if parsed is None:
        return None
    args, after = parsed
    if after != len(rest) or not args:
        return None
    return base, args


def rewrite_generic_types(t: str, bases: Dict[str, object],
                          on_instance: Optional[Callable[[str, List[str]], str]] = None) -> str:
    """Rewrite `Base[A, B]` to the mangled instance name for known generics."""
    if not t:
        return t
    i = 0
    prefix = ""
    while i < len(t) and t[i] in "?!":
        prefix += t[i]
        i += 1
    rest = t[i:]
    if rest.startswith("[]"):
        return prefix + "[]" + rewrite_generic_types(rest[2:], bases, on_instance)
    fixed = re.match(r"\[(\d+)\]", rest)
    if fixed:
        return (prefix + fixed.group(0)
                + rewrite_generic_types(rest[fixed.end():], bases, on_instance))
    if rest.startswith("map["):
        parts = split_map_type(rest)
        if parts:
            key = rewrite_generic_types(parts[0], bases, on_instance)
            value = rewrite_generic_types(parts[1], bases, on_instance)
            return prefix + f"map[{key}]{value}"
    match = _TYPE_NAME_AT.match(rest)
    if not match:
        return t
    base = match.group(0)
    j = match.end()
    while j < len(rest) and rest[j] == ".":
        more = _TYPE_NAME_AT.match(rest, j + 1)
        if not more:
            break
        base += "." + more.group(0)
        j = more.end()
    parsed = type_args_at(rest, j)
    if parsed is None:
        return prefix + base + rewrite_generic_types(rest[j:], bases, on_instance)
    args, after = parsed
    args = [rewrite_generic_types(arg, bases, on_instance) for arg in args]
    tail = rewrite_generic_types(rest[after:], bases, on_instance)
    if base in bases:
        name = (on_instance(base, args) if on_instance
                else mangle_instance(base, args))
        return prefix + name + tail
    return prefix + f"{base}[{','.join(args)}]" + tail


def select_ctif(body: list, binds: Dict[str, str],
                matches, fn: str = "<main>") -> list:
    """Inline the branch of every `$if T is Type` whose guard holds.

    `matches(want, got)` compares the compared type with the bound type after
    substitution. Dropped branches are removed before semantic analysis, so a
    generic body only has to type-check for the instantiations actually used.
    """
    out: list = []
    for stmt in body:
        if isinstance(stmt, tuple) and stmt and stmt[0] == "ctif":
            param = str(stmt[1])
            if param not in binds:
                raise ValueError(msg("msg_sem_ctif_param", name=param, fn=fn))
            want = subst_type(str(stmt[2]), binds)
            got = binds[param]
            if matches(want, got):
                chosen = stmt[3]
            else:
                other = stmt[4]
                chosen = [other] if (isinstance(other, tuple)
                                     and other and other[0] == "ctif") else other
            if chosen:
                out.extend(select_ctif(list(chosen), binds, matches, fn))
            continue
        out.append(_select_ctif_nested(stmt, binds, matches, fn))
    return out


def _select_ctif_nested(stmt: object, binds: Dict[str, str], matches,
                        fn: str) -> object:
    if not isinstance(stmt, tuple) or not stmt:
        return stmt
    kind = str(stmt[0])
    items = list(stmt)
    if kind == "block":
        items[1] = select_ctif(list(items[1]), binds, matches, fn)
    elif kind == "for":
        items[4] = select_ctif(list(items[4]), binds, matches, fn)
    elif kind == "forin":
        items[3] = select_ctif(list(items[3]), binds, matches, fn)
    elif kind == "if":
        items[2] = select_ctif(list(items[2]), binds, matches, fn)
        if items[3] is not None:
            items[3] = _select_ctif_nested(items[3], binds, matches, fn)
    elif kind == "matchstmt":
        items[2] = [(br[0], br[1], select_ctif(list(br[2]), binds, matches, fn))
                    for br in items[2]]
    return tuple(items)


class GenericStructInstances:
    """Turn `struct Name[T]` declarations into concrete structs on demand."""

    def __init__(self, generic_structs: Dict[str, GenericStruct],
                 structs: Dict[str, List[Tuple[str, str]]],
                 field_meta: Optional[Dict[Tuple[str, str], FieldMeta]] = None,
                 methods: Optional[Dict[Tuple[str, str], MethodDecl]] = None,
                 generic_methods: Optional[Dict[Tuple[str, str], MethodDecl]] = None) -> None:
        self.generic_structs = generic_structs or {}
        self.structs = structs
        self.field_meta = field_meta
        self.methods = methods
        self.generic_methods = generic_methods or {}
        self.instances: Dict[str, List[List[str]]] = {}
        self.display: Dict[str, str] = {}
        self.ctif_match = lambda want, got: want == got

    def resolve(self, t: str) -> str:
        out = rewrite_generic_types(t, self.generic_structs, self.instantiate)
        parts = generic_type_parts(out)
        if parts and parts[0] not in self.generic_structs:
            raise ValueError(msg("msg_generic_struct_unknown", name=parts[0]))
        return out

    def instantiate(self, base: str, targs: List[str]) -> str:
        decl = self.generic_structs.get(base)
        if decl is None:
            return mangle_instance(base, targs)
        if len(targs) != len(decl.tparams):
            raise ValueError(msg("msg_generic_struct_arity", name=base,
                                 want=len(decl.tparams), got=len(targs)))
        mangled = mangle_instance(base, targs)
        self.display[mangled] = f"{base}[{', '.join(targs)}]"
        if mangled in self.structs:
            return mangled
        self.structs[mangled] = []
        binds = dict(zip(decl.tparams, targs))
        generated: List[Tuple[str, str]] = []
        for fname, ftype in decl.fields:
            generated.append((fname, self.resolve(subst_type(ftype, binds))))
        self.structs[mangled] = generated
        if self.field_meta is not None:
            for fname, _ftype in decl.fields:
                info = self.field_meta.get((base, fname))
                if info is not None:
                    self.field_meta[(mangled, fname)] = info
        self.instances.setdefault(base, []).append(list(targs))
        self.display[mangled] = f"{base}[{', '.join(targs)}]"
        self.expand_methods(base, mangled, decl, targs)
        return mangled

    def expand_methods(self, base: str, mangled: str, decl: GenericStruct,
                       targs: List[str]) -> None:
        """Clone `fn (s Name[T]) ...` methods for one struct instance."""
        if self.methods is None:
            return
        for (_base, mname), method in list(self.generic_methods.items()):
            if method.struct.split("[", 1)[0] != base:
                continue
            parts = generic_type_parts(method.struct)
            if parts is None:
                continue
            binds = dict(zip(parts[1], targs))
            key = (mangled, mname)
            if key in self.methods:
                continue
            body = select_ctif([subst_node(stmt, binds) for stmt in method.body],
                               {param: self.resolve(value) for param, value in binds.items()},
                               self.ctif_match, mname)
            self.methods[key] = MethodDecl(
                mangled, mname, method.recv, method.mutable,
                list(method.params),
                [(p, self.resolve(subst_type(t, binds)))
                 for p, t in method.param_types],
                self.resolve(subst_type(method.ret, binds)),
                body,
                method.pointer, method.public, method.module)


def unify_type(pattern: str, actual: str, tparams: List[str],
               binds: Dict[str, str]) -> bool:
    """Bind type parameters so that `pattern` matches `actual`.

    Supports a bare parameter, `?T`/`!T`, `[]T`, `[N]T` and `map[K]V` nesting.
    Types that are not known yet (`''`, `any`) are accepted without binding.
    """
    if not pattern:
        return True
    if pattern in tparams:
        if not actual:
            return True
        bound = binds.get(pattern)
        if bound is None:
            binds[pattern] = actual
            return True
        return bound == actual
    if not actual or actual in ("any", "unknown"):
        return True
    if pattern[0] in "?!":
        if actual[0] != pattern[0]:
            return False
        return unify_type(pattern[1:], actual[1:], tparams, binds)
    if actual[0] in "?!":
        return False
    if pattern.startswith("[]"):
        if not actual.startswith("[]"):
            return False
        return unify_type(pattern[2:], actual[2:], tparams, binds)
    fixed = fixed_array_parts(pattern)
    if fixed:
        other = fixed_array_parts(actual)
        if other is None or other[0] != fixed[0]:
            return False
        return unify_type(fixed[1], other[1], tparams, binds)
    pmap = split_map_type(pattern)
    if pmap:
        amap = split_map_type(actual)
        if amap is None:
            return False
        return (unify_type(pmap[0], amap[0], tparams, binds)
                and unify_type(pmap[1], amap[1], tparams, binds))
    return pattern == actual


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
    fn_parts = fn_type_parts(t)
    if fn_parts is not None:
        # `fn(Handler)Handler` must expand aliases inside the signature too,
        # otherwise a middleware written as a bare fn type never matches the
        # alias-typed parameter it is passed to.
        fparams, fret = fn_parts
        return fn_type_text([resolve_type(p, aliases, seen) for p in fparams],
                            resolve_type(fret, aliases, seen))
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
        self.func_defaults: Dict[str, Dict[int, list]] = {}
        self.func_variadic: Dict[str, bool] = {}
        self.method_defaults: Dict[Tuple[str, str], Dict[int, list]] = {}
        self.method_variadic: Dict[Tuple[str, str], bool] = {}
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
        self.sum_types: Dict[str, List[str]] = {}
        self.generic_funcs: Dict[str, GenericFunc] = {}
        self.generic_structs: Dict[str, GenericStruct] = {}
        self.generic_methods: Dict[Tuple[str, str], MethodDecl] = {}
        self.current_tparams: List[str] = []
        self.pattern_depth = 0
        self.enums: Dict[str, List[Tuple[str, int]]] = {}
        self.pub_consts: set = set()
        self.pub_types: set = set()
        self.pub_enums: set = set()
        # Set when the source contains an `unsafe { }` block: the legacy AOT
        # backend and the module merger both refuse it explicitly.
        self.uses_unsafe = False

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
        if (name in self.type_aliases or name in self.structs
                or name in self.enums or name in self.sum_types):
            raise ValueError(msg("msg_type_dup", name=name))
        if not self.at("p", "="):
            raise ValueError(msg("msg_type_needs_eq", name=name))
        self.pos += 1
        first = self.parse_type()
        if not self.at("p", "|"):
            self.type_aliases[name] = first
            return name
        variants = [first]
        while self.at("p", "|"):
            self.pos += 1
            variants.append(self.parse_type())
        seen: set = set()
        for variant in variants:
            if not variant or variant[0] in "?![&" or "[" in variant:
                raise ValueError(msg("msg_type_sum_variant", type=name, variant=variant))
            if variant in seen:
                raise ValueError(msg("msg_type_sum_dup", type=name, variant=variant))
            seen.add(variant)
        self.sum_types[name] = variants
        return name

    def parse_enum_decl(self) -> None:
        self.take("kw", "enum")
        name = str(self.take("id").val)
        if (name in self.enums or name in self.structs
                or name in self.type_aliases or name in self.sum_types):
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
                name = self.parse_struct_decl()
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
                before = set(self.type_aliases) | set(self.sum_types)
                self.parse_type_decl()
                added = (set(self.type_aliases) | set(self.sum_types)) - before
                for name in added:
                    self.decl_spans[("type", name)] = (self.source_path, decl_pos)
                if public:
                    self.pub_types.update(added)
                continue
            self.take("kw", "fn")
            if self.at("p", "("):
                key = self.parse_method_decl(public)
                self.method_spans[key] = (self.source_path, decl_pos)
                if public:
                    self.pub_methods.add(key)
                continue
            name = str(self.take("id").val)
            if name == "C" and self.at("p", "."):
                self.pos += 1
                name = "C." + str(self.take("id").val)
            if self.at("p", "<") or self.at("p", "["):
                self.parse_generic_func(name, decl_pos, public)
                continue
            self.func_spans[name] = (self.source_path, decl_pos)
            params, param_types, defaults, variadic = self.parse_params()
            if name.startswith("C."):
                if defaults:
                    raise ValueError(msg("msg_default_ffi", name=name))
                if variadic:
                    raise ValueError(msg("msg_variadic_ffi", name=name))
            rettype = ""
            if self.at("p", "("):
                rettype = self.parse_multi_return()
            elif (self.at("id") or self.at("p", "[") or self.at("p", "?")
                    or self.at("p", "!") or self.at("kw", "fn")):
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
            if defaults and not name.startswith("C."):
                self.func_defaults[name] = defaults
            if variadic and not name.startswith("C."):
                self.func_variadic[name] = True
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

    def take_gt(self) -> None:
        """Consume a closing `>`, splitting a fused `>>` shift token if needed."""
        if self.at("p", ">"):
            self.pos += 1
            return
        if self.at("p", ">>"):
            tok = self.cur()
            self.toks[self.pos] = Tok("p", ">", tok.pos + 1)
            self.pos += 1
            return
        self.take_p(">")

    def parse_type_params(self) -> List[str]:
        """Parse `<T, U>` (legacy) or `[T, U]` (V syntax) on a declaration."""
        close = "}"
        if self.at("p", "<"):
            close = ">"
        elif self.at("p", "["):
            close = "]"
        else:
            raise ValueError(msg("msg_generic_tparams"))
        self.pos += 1
        tparams: List[str] = []
        while not (self.at("p", close)
                   or (close == ">" and self.at("p", ">>"))):
            if self.at("eof"):
                raise ValueError(msg("msg_generic_tparams"))
            name = str(self.take("id").val)
            if name in tparams:
                raise ValueError(msg("msg_generic_tparam_dup", name=name))
            tparams.append(name)
            if self.at("p", ","):
                self.pos += 1
            elif not (self.at("p", close)
                      or (close == ">" and self.at("p", ">>"))):
                raise ValueError(msg("msg_generic_tparams"))
        if close == "]":
            self.take_p("]")
        else:
            self.take_gt()
        if not tparams:
            raise ValueError(msg("msg_generic_tparams"))
        return tparams

    def parse_generic_func(self, name: str, decl_pos: int, public: bool) -> None:
        """Parse `fn name<T>(...) Ret { ... }` into `self.generic_funcs`."""
        tparams = self.parse_type_params()
        params, param_types, defaults, variadic = self.parse_params()
        if defaults:
            raise ValueError(msg("msg_default_generic", name=name))
        if variadic:
            raise ValueError(msg("msg_variadic_generic", name=name))
        rettype = ""
        if self.at("p", "("):
            raise ValueError(msg("msg_mret_generic"))
        if (self.at("id") or self.at("p", "[") or self.at("p", "?")
                or self.at("p", "!") or self.at("kw", "fn")):
            rettype = self.parse_type()
        saved = self.current_tparams
        self.current_tparams = tparams
        try:
            body = self.parse_block()
        finally:
            self.current_tparams = saved
        self.generic_funcs[name] = GenericFunc(
            name, tparams, params, param_types, rettype, body, public, self.module
        )
        self.decl_spans[("generic", name)] = (self.source_path, decl_pos)
        if public:
            self.pub_funcs.add(name)

    def parse_params(self) -> Tuple[List[str], List[Tuple[str, str]],
                                    Dict[int, list], bool]:
        """Parse `(a int, b int = 3, rest ...string)`.

        The default values are keyed by parameter index; a variadic parameter
        is stored with its array type (`...string` becomes `[]string`) so the
        body can use `len`/indexing on it like any other array.
        """
        self.take_p("(")
        params: List[str] = []
        param_types: List[Tuple[str, str]] = []
        defaults: Dict[int, list] = {}
        variadic = False
        tail_default = False
        while not self.at("p", ")"):
            pname = str(self.take("id").val)
            is_variadic = False
            if self.at("p", "..."):
                # `xs ...int`: the `...` sits between the name and its type.
                self.pos += 1
                is_variadic = True
            ptype = ""
            if (self.at("id") or self.at("p", "[") or self.at("p", "?")
                    or self.at("p", "!") or self.at("kw", "fn")):
                ptype = self.parse_type()
            if is_variadic:
                if not ptype:
                    raise ValueError(msg("msg_variadic_type", param=pname))
                ptype = "[]" + ptype
            if variadic:
                raise ValueError(msg("msg_variadic_last"))
            default = None
            if self.at("p", "="):
                self.pos += 1
                default = self.parse_expr()
            if is_variadic:
                if default is not None:
                    raise ValueError(msg("msg_variadic_default"))
                variadic = True
            elif default is not None:
                defaults[len(params)] = default
                tail_default = True
            elif tail_default:
                raise ValueError(msg("msg_default_order"))
            params.append(pname)
            param_types.append((pname, ptype))
            if self.at("p", ","):
                self.pos += 1
        self.take_p(")")
        return params, param_types, defaults, variadic

    def parse_args(self) -> List[list]:
        """Parse `(a, b, rest...)`; a trailing `...` becomes a spread node."""
        self.take_p("(")
        args: List[list] = []
        while not self.at("p", ")"):
            arg = self.parse_expr()
            if self.at("p", "..."):
                self.pos += 1
                args.append(("spread", arg))
                if self.at("p", ","):
                    raise ValueError(msg("msg_spread_position"))
                break
            args.append(arg)
            if self.at("p", ","):
                self.pos += 1
        self.take_p(")")
        return args

    def parse_method_decl(self, public: bool = False) -> Tuple[str, str]:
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
        params, param_types, defaults, variadic = self.parse_params()
        rettype = ""
        if self.at("p", "("):
            raise ValueError(msg("msg_mret_method"))
        if (self.at("id") or self.at("p", "[") or self.at("p", "?")
                or self.at("p", "!") or self.at("kw", "fn")):
            rettype = self.parse_type()
        body = self.parse_block()
        parts = generic_type_parts(stype)
        if parts and parts[0] in self.generic_structs:
            if defaults:
                raise ValueError(msg("msg_default_generic"))
            if variadic:
                raise ValueError(msg("msg_variadic_generic"))
            gkey = (parts[0], name)
            if gkey in self.generic_methods:
                raise ValueError(msg("msg_c_dup_method", struct=stype, name=name))
            self.generic_methods[gkey] = MethodDecl(
                stype, name, recv, mutable, params, param_types, rettype, body,
                pointer, public, self.module, defaults, variadic
            )
            return gkey
        key = (stype, name)
        if key in self.methods:
            raise ValueError(msg("msg_c_dup_method", struct=stype, name=name))
        self.methods[key] = MethodDecl(
            stype, name, recv, mutable, params, param_types, rettype, body,
            pointer, public, self.module, defaults, variadic
        )
        if defaults:
            self.method_defaults[key] = defaults
        if variadic:
            self.method_variadic[key] = True
        return key

    def parse_multi_return(self) -> str:
        """Parse `(int, string)` after a function parameter list."""
        self.take_p("(")
        parts: List[str] = []
        while not self.at("p", ")"):
            parts.append(self.parse_type())
            if self.at("p", ","):
                self.pos += 1
            elif not self.at("p", ")"):
                raise ValueError(msg("msg_aot_expected", expected=", or )",
                                     got=repr(self.cur().val)))
        self.take_p(")")
        if len(parts) < 2:
            raise ValueError(msg("msg_mret_decl"))
        return multi_return_text(parts)

    def parse_type(self) -> str:
        """Parse a type annotation used by functions, fields and zero values."""
        if self.at("kw", "fn"):
            self.pos += 1
            self.take_p("(")
            params: List[str] = []
            while not self.at("p", ")"):
                params.append(self.parse_type())
                if self.at("p", ","):
                    self.pos += 1
                elif not self.at("p", ")"):
                    raise ValueError(msg("msg_aot_expected", expected=", or )",
                                         got=repr(self.cur().val)))
            self.take_p(")")
            ret = ""
            if self.at("id") or self.at("p", "[") or self.at("p", "?") or self.at("p", "!") or self.at("kw", "fn"):
                ret = self.parse_type()
            return fn_type_text(params, ret)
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
            if self.at("p", "["):
                args: List[str] = []
                self.pos += 1
                while not self.at("p", "]"):
                    args.append(self.parse_type())
                    if self.at("p", ","):
                        self.pos += 1
                    elif not self.at("p", "]"):
                        raise ValueError(msg("msg_generic_tparams"))
                self.take_p("]")
                if not args:
                    raise ValueError(msg("msg_generic_tparams"))
                return name + "[" + ",".join(args) + "]"
            return name
        raise ValueError(msg("msg_aot_expected", expected="type", got=repr(self.cur().val)))

    def zero_expr(self, ptype: str) -> list:
        resolved = resolve_type(ptype, self.type_aliases)
        if resolved != ptype:
            return self.zero_expr(resolved)
        if is_fn_type(ptype):
            return ("fnzero",)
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
        parts = generic_type_parts(ptype)
        if parts and parts[0] in self.generic_structs:
            return ("structlit", ptype, [])
        if ptype in self.structs:
            return ("structlit", ptype, [])
        if ptype in self.interfaces:
            return ("zeroiface", ptype)
        if ptype in self.sum_types:
            return ("voidzero",)
        if ptype in self.current_tparams:
            raise ValueError(msg("msg_generic_zero", type=ptype))
        raise ValueError(msg("msg_aot_fieldtype", type=ptype))

    def parse_struct_decl(self) -> str:
        self.take("kw", "struct")
        name = str(self.take("id").val)
        if name in self.structs or name in self.generic_structs:
            raise ValueError(msg("msg_c_dup_struct", name=name))
        tparams: List[str] = []
        if self.at("p", "["):
            tparams = self.parse_type_params()
        self.take_p("{")
        saved_tparams = self.current_tparams
        self.current_tparams = tparams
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
        self.current_tparams = saved_tparams
        if tparams:
            self.generic_structs[name] = GenericStruct(
                name, tparams, fields, self.module)
        else:
            self.structs[name] = fields
        return name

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
            params, param_types, defaults, variadic = self.parse_params()
            if defaults or variadic:
                raise ValueError(msg("msg_c_interface_params"))
            rettype = ""
            if (self.at("id") or self.at("p", "[") or self.at("p", "?")
                    or self.at("p", "!") or self.at("kw", "fn")):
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

    def parse_comptime_if(self) -> list:
        """`$if T is Type { ... } $else $if ... { } $else { }`.

        The node keeps both branches; `sem.Analyzer.instantiate` selects one
        once the type parameter is bound to a concrete type.
        """
        self.take_p("$")
        self.take("kw", "if")
        param = str(self.take("id").val)
        self.take("kw", "is")
        ttype = self.parse_type()
        then = self.parse_block()
        other = None
        if self.at("p", "$"):
            self.pos += 1
            self.take("kw", "else")
            if self.at("p", "$"):
                other = self.parse_comptime_if()
            else:
                other = self.parse_block()
        return ("ctif", param, ttype, then, other)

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
        self.pattern_depth += 1
        try:
            low = self.parse_or()
        finally:
            self.pattern_depth -= 1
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
        if self.at("p", "$"):
            return self.parse_comptime_if()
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
        if self.at("kw", "unsafe"):
            self.pos += 1
            self.uses_unsafe = True
            return ("unsafe", self.parse_block())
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
            first = self.parse_expr()
            if not self.at("p", ","):
                return ("return", first)
            items = [first]
            while self.at("p", ","):
                self.pos += 1
                items.append(self.parse_expr())
            return ("return", ("mtuple", items))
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
                if (name in self.interfaces or name in self.type_aliases
                        or name in self.enums or name in self.sum_types):
                    return True
                if name[:1].isupper():
                    return True
                if name in self.import_aliases:
                    j = pos + 1
                    while (j + 1 < len(self.toks) and self.toks[j].kind == "p"
                           and self.toks[j].val == "." and self.toks[j + 1].kind == "id"):
                        j += 2
                    return j > pos + 1
            if tok.kind == "kw" and tok.val == "fn":
                return True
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

    def try_multi_assign(self) -> Optional[list]:
        """Parse `a, b := f()` / `a, b = f()`; None when this is not one."""
        save = self.pos
        names = [str(self.take("id").val)]
        while self.at("p", ","):
            self.pos += 1
            if not self.at("id"):
                self.pos = save
                return None
            names.append(str(self.take("id").val))
        if len(names) < 2 or not (self.at("p", ":=") or self.at("p", "=")):
            self.pos = save
            return None
        op = str(self.take("p").val)
        expr = self.parse_expr()
        return ("mvardecl" if op == ":=" else "massign", names, expr)

    def parse_simple(self) -> list:
        if self.at("id"):
            multi = self.try_multi_assign()
            if multi is not None:
                return multi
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

    def parse_type_expr(self) -> str:
        """Type name on the right of `is` / `as` (plain names, optional module)."""
        parts = [str(self.take("id").val)]
        while self.at("p", "."):
            self.pos += 1
            parts.append(str(self.take("id").val))
        return ".".join(parts)

    def expr_type_name(self, node: list) -> str:
        if node[0] == "var":
            return str(node[1])
        if node[0] == "field":
            base = self.expr_type_name(node[1])
            if base:
                return base + "." + str(node[2])
        return ""

    def generic_struct_literal(self, node: list) -> str:
        """Detect `Name[T]{...}` and return the instantiated type text.

        Only capitalised names are considered, so `if slots[i] {` keeps
        parsing as an index expression followed by a block.
        """
        if node[0] != "var" and node[0] != "field":
            return ""
        base = self.expr_type_name(node)
        if not base:
            return ""
        if not base.rsplit(".", 1)[-1][:1].isupper():
            return ""
        save = self.pos
        try:
            self.take_p("[")
            args: List[str] = []
            while not self.at("p", "]"):
                args.append(self.parse_type())
                if self.at("p", ","):
                    self.pos += 1
                elif not self.at("p", "]"):
                    raise ValueError(msg("msg_generic_tparams"))
            self.take_p("]")
        except ValueError:
            self.pos = save
            return ""
        if not args or not self.at("p", "{"):
            self.pos = save
            return ""
        return base + "[" + ",".join(args) + "]"

    def parse_postfix(self) -> list:
        node = self.parse_primary()
        while True:
            if self.at("kw", "is") or self.at("kw", "as"):
                op = str(self.take("kw").val)
                node = (op, node, self.parse_type_expr())
            elif self.at("p", "?") or self.at("p", "!"):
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
                        args = self.parse_args()
                        node = ("methodcall", node, name, args)
                elif name == "len":
                    node = ("len", node)
                else:
                    node = ("field", node, name)
            elif self.at("p", "["):
                generic = self.generic_struct_literal(node)
                if generic:
                    node = ("var", generic)
                    continue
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
            elif self.at("p", "("):
                # Call through a value: `fns[0](x)`, `obj.fn_ptr(x)`.
                node = ("call", node, self.parse_args())
            elif self.at("p", "{"):
                if self.pattern_depth > 0:
                    return node
                stype = self.expr_type_name(node)
                terminal = stype.rsplit(".", 1)[-1] if stype else ""
                if not terminal or not terminal[:1].isupper():
                    return node
                self.pos += 1
                inits: List[Tuple[str, list]] = []
                positional: List[list] = []
                named = (self.at("p", "}")
                         or (self.at("id") and self.pos + 1 < len(self.toks)
                             and self.toks[self.pos + 1].kind == "p"
                             and self.toks[self.pos + 1].val == ":"))
                while not self.at("p", "}"):
                    if named:
                        fname = str(self.take("id").val)
                        self.take_p(":")
                        inits.append((fname, self.parse_expr()))
                    else:
                        positional.append(self.parse_expr())
                    if self.at("p", ","):
                        self.pos += 1
                self.take_p("}")
                if named:
                    node = ("structlit", stype, inits)
                else:
                    node = ("positionalstructlit", stype, positional)
            else:
                return node

    def parse_primary(self) -> list:
        tok = self.cur()
        if tok.kind == "kw" and tok.val == "match":
            return self.parse_match(False)
        if tok.kind == "kw" and tok.val == "fn":
            return self.parse_lambda()
        if tok.kind == "kw" and tok.val == "unsafe":
            self.pos += 1
            self.uses_unsafe = True
            return ("unsafe", self.parse_block())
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
                sub.sum_types = self.sum_types
                sub.enums = self.enums
                node = sub.parse_expr()
                if not sub.at("eof"):
                    raise ValueError(msg("msg_aot_expected", expected="end of interpolation",
                                         got=repr(sub.cur().val)))
                self.used_imports.update(sub.used_imports)
                nodes.append(node)
            return ("istr", nodes)
        if tok.kind == "kw" and tok.val in ("true", "false", "none"):
            self.pos += 1
            if tok.val == "none":
                return ("none",)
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
                self.pos += 2
                return ("call", "C." + member, self.parse_args())
            if (name in self.import_aliases and self.pos + 2 < len(self.toks)
                    and self.toks[self.pos].kind == "p" and self.toks[self.pos].val == "."
                    and self.toks[self.pos + 1].kind == "id"
                    and self.toks[self.pos + 2].kind == "p" and self.toks[self.pos + 2].val == "<"):
                save = self.pos
                member = str(self.toks[self.pos + 1].val)
                self.pos += 2
                node = self.generic_call(name + "." + member)
                if node is not None:
                    return node
                self.pos = save
            node = self.generic_call(name)
            if node is not None:
                return node
            if (name in self.import_aliases and self.pos + 2 < len(self.toks)
                    and self.toks[self.pos].kind == "p" and self.toks[self.pos].val == "."
                    and self.toks[self.pos + 1].kind == "id"
                    and self.toks[self.pos + 2].kind == "p" and self.toks[self.pos + 2].val == "("):
                member = str(self.toks[self.pos + 1].val)
                self.pos += 2
                return ("call", name + "." + member, self.parse_args())
            if self.at("p", "("):
                return ("call", name, self.parse_args())
            return ("var", name)
        if tok.kind == "p" and tok.val == "(":
            self.pos += 1
            node = self.parse_expr()
            self.take_p(")")
            return node
        raise ValueError(msg("msg_aot_unexpected", token=repr(tok.val)))

    def parse_lambda(self) -> list:
        """Parse `fn [caps] (a int) int { ... }`; `sem` fills slot 5."""
        self.take("kw", "fn")
        explicit: Optional[List[str]] = None
        if self.at("p", "["):
            explicit = []
            self.pos += 1
            while not self.at("p", "]"):
                explicit.append(str(self.take("id").val))
                if self.at("p", ","):
                    self.pos += 1
            self.take_p("]")
        params, param_types, defaults, variadic = self.parse_params()
        if defaults:
            raise ValueError(msg("msg_default_lambda"))
        if variadic:
            raise ValueError(msg("msg_variadic_lambda"))
        rettype = ""
        if (self.at("id") or self.at("p", "[") or self.at("p", "?")
                or self.at("p", "!") or self.at("kw", "fn")):
            rettype = self.parse_type()
        body = self.parse_block()
        # Captures are filled in place by the semantic checker, so the node
        # keeps a mutable list in slot 5 while the node itself stays a tuple.
        return ("lambda", params, param_types, rettype, body, [], explicit)

    def generic_call(self, name: str) -> Optional[list]:
        """Parse `name[T](args)` / `name<T>(args)` if this really is a call."""
        if not (self.at("p", "<") or self.at("p", "[")):
            return None
        close = ">" if self.at("p", "<") else "]"
        i = self.pos + 1
        targs: List[str] = []
        cur: List[str] = []
        depth = 0
        bdepth = 0
        while i < len(self.toks):
            tok = self.toks[i]
            if tok.kind == "eof":
                return None
            if close == "]" and tok.kind == "p" and tok.val == "[":
                bdepth += 1
                cur.append("[")
            elif tok.kind == "p" and tok.val == "<":
                depth += 1
                cur.append("<")
            elif close == ">" and tok.kind == "p" and tok.val == ">":
                if depth > 0:
                    depth -= 1
                    cur.append(">")
                else:
                    text = "".join(cur).strip()
                    if text:
                        targs.append(text)
                    if not targs or depth != 0:
                        return None
                    nxt = self.toks[i + 1] if i + 1 < len(self.toks) else None
                    if (nxt is None or nxt.kind != "p" or nxt.val != "("
                            or tok.pos + 1 != nxt.pos):
                        return None
                    self.pos = i + 1
                    return self.finish_generic_call(name, targs)
            elif close == "]" and tok.kind == "p" and tok.val == "]":
                if bdepth > 0:
                    bdepth -= 1
                    cur.append("]")
                    i += 1
                    continue
                text = "".join(cur).strip()
                if text:
                    targs.append(text)
                if not targs:
                    return None
                nxt = self.toks[i + 1] if i + 1 < len(self.toks) else None
                if (nxt is None or nxt.kind != "p" or nxt.val != "("
                        or tok.pos + 1 != nxt.pos):
                    return None
                if not all(_targ_ok(t) for t in targs):
                    # `fns[0](x)` is an indexed call, not a generic call.
                    return None
                self.pos = i + 1
                return self.finish_generic_call(name, targs)
            elif tok.kind in ("id", "int"):
                cur.append(str(tok.val))
            elif tok.kind == "p" and tok.val == "," and depth == 0:
                text = "".join(cur).strip()
                if text:
                    targs.append(text)
                cur = []
            elif tok.kind == "p" and tok.val in (".", "[", "]"):
                cur.append(str(tok.val))
            else:
                return None
            i += 1
        return None

    def finish_generic_call(self, name: str, targs: List[str]) -> list:
        """Consume `(args)` after the type arguments of a resolved call."""
        return ("gcall", name, targs, self.parse_args())

    def parse_array_items(self) -> list:
        self.take_p("{")
        items: List[list] = []
        while not self.at("p", "}"):
            items.append(self.parse_expr())
            if self.at("p", ","):
                self.pos += 1
        self.take_p("}")
        return items
