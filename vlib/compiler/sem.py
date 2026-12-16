"""Minimal typed symbol table and semantic checks for the C backend.

This module is the shared-language layer for the C/TCC reference backend.  It
does not perform full type inference or generic resolution; it builds scoped
symbol tables from the parser's type annotations, checks redeclarations, calls,
fields, conditions and the C-only container operations, and reports the first
error with a stable `sem:` prefix.

Design constraints:

* unknown types use the empty string and are never treated as errors;
* only values with known, conflicting types are rejected;
* the checker returns nothing on success; `vtcc.py` treats `ValueError` as a
  normal compile diagnostic.

The AST is not rewritten.  Keeping it unchanged means `viropt.py` and the C
generator keep working on the same node shapes while the checker adds the
missing typed layer in front of them.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Dict, List, Optional, Tuple

from front import (TYPE_TAGS, FieldMeta, GenericFunc, GenericStruct,
                   GenericStructInstances, MethodDecl,
                   array_elem_type, fixed_array_parts, fn_type_parts,
                   fn_type_text, is_fn_type, mangle_instance,
                   msg as _catalog, multi_return_text, multi_return_types,
                   resolve_type, select_ctif, subst_node,
                   subst_type, unify_type)

Node = tuple
Stmt = tuple

NUMERIC = {
    "int", "i8", "i16", "i32", "i64", "u8", "u16", "u32", "u64",
    "byte", "rune", "f32", "f64",
}
FLOATS = {"f32", "f64"}
INTEGERS = NUMERIC - FLOATS
FFI_TYPES = NUMERIC | {"bool", "string", "voidptr", "void"}
AUTO_STRUCT_METHODS = {"str", "new", "del"}
STRING_METHODS = {
    # name: (arity, return type, expected argument types)
    "contains": (1, "bool", ("string",)),
    "starts_with": (1, "bool", ("string",)),
    "ends_with": (1, "bool", ("string",)),
    "to_upper": (0, "string", ()),
    "to_lower": (0, "string", ()),
    "trim_space": (0, "string", ()),
    "replace": (2, "string", ("string", "string")),
    "repeat": (1, "string", ("int",)),
    "split": (1, "[]string", ("string",)),
    "substr": (2, "string", ("int", "int")),
    "index": (1, "int", ("string",)),
}
TAG_TYPES = {
    0: "int", 1: "string", 2: "bool",
    10: "i8", 11: "i16", 12: "i32", 13: "i64",
    14: "u8", 15: "u16", 16: "u32", 17: "u64",
    18: "f32", 19: "f64",
    22: "voidptr",
}


def _msg(key: str, **kwargs: object) -> str:
    """Return a C-only diagnostic from messages.inc, prefixed with `sem: `."""
    return _catalog("sem_prefix") + _catalog(key, **kwargs)


def _known(t: str) -> bool:
    return bool(t) and t != "any"


def _opt_split(t: str) -> Tuple[str, str]:
    """Split `?T` / `!T` into (prefix, base); ('', t) otherwise."""
    if t and t[0] in "?!":
        return t[0], t[1:]
    return "", t


def _opt_base(t: str) -> str:
    return _opt_split(t)[1]


def _compatible(expected: str, actual: str) -> bool:
    if not _known(expected) or not _known(actual):
        return True
    if actual == "none":
        return _opt_split(expected)[0] == "?"
    if expected == "none":
        return actual == "none"
    ep, eb = _opt_split(expected)
    ap, ab = _opt_split(actual)
    if ep:
        if actual == "error":
            return True
        if ap:
            return ep == ap and _compatible(eb, ab)
        return _compatible(eb, actual)
    if ap:
        return False
    if expected in NUMERIC and actual in NUMERIC:
        return True
    if expected.startswith("[]") and actual == "[]any":
        return True
    fixed = fixed_array_parts(expected)
    if fixed is not None:
        actual_fixed = fixed_array_parts(actual)
        if actual_fixed is None or actual_fixed[0] != fixed[0]:
            return False
        return _compatible(fixed[1], actual_fixed[1])
    if expected.startswith("map[") and actual == "map[any]any":
        return True
    if actual == "fn" and is_fn_type(expected):
        # A bound method value (`.str` / `p.method`) is untyped until called.
        return True
    if actual == "fn()" and is_fn_type(expected):
        # `zero` of a function type: assignable to any concrete signature.
        return True
    return expected == actual


def implements_interface(struct_name: str, iface: object,
                         methods: Dict[Tuple[str, str], MethodDecl],
                         resolve) -> bool:
    """True when every interface method has an exact value-receiver method."""
    for want in iface.methods:
        method = methods.get((struct_name, want.name))
        if method is None or method.mutable or method.pointer:
            return False
        if resolve(want.ret) != resolve(method.ret):
            return False
        if len(want.param_types) != len(method.param_types):
            return False
        for (_wp, wt), (_mp, mt) in zip(want.param_types, method.param_types):
            if resolve(wt) != resolve(mt):
                return False
    return True


def interface_method(iface: object, name: str):
    for method in iface.methods:
        if method.name == name:
            return method
    return None


def _numeric_result(a: str, b: str) -> str:
    if not _known(a) or not _known(b):
        return ""
    if a not in NUMERIC or b not in NUMERIC:
        raise ValueError(_msg("msg_sem_numeric", left=a, right=b))
    if a in FLOATS or b in FLOATS:
        return "f64" if a == "f64" or b == "f64" else "f32"
    return "int"


def _array_elem(t: str) -> str:
    return array_elem_type(t)


def _map_parts(t: str) -> Tuple[str, str]:
    """Split `map[K]V` into (K, V); return ('','') for non-map/unknown."""
    if not t.startswith("map["):
        return "", ""
    depth = 1
    for i in range(4, len(t)):
        ch = t[i]
        if ch == "[":
            depth += 1
        elif ch == "]":
            depth -= 1
            if depth == 0:
                return t[4:i], t[i + 1:]
    return "", ""


@dataclass
class FnSig:
    name: str
    params: List[Tuple[str, str]]
    ret: str
    defaults: Dict[int, list] = field(default_factory=dict)
    variadic: bool = False

    @property
    def required(self) -> int:
        """How many arguments the caller has to pass."""
        minimum = len(self.params) - len(self.defaults)
        if self.variadic:
            minimum -= 1
        return minimum


def _mentions(node: object, name: str) -> bool:
    """True when the expression reads the identifier `name`."""
    if isinstance(node, list):
        return any(_mentions(item, name) for item in node)
    if not isinstance(node, tuple) or not node:
        return False
    if node[0] == "var" and str(node[1]) == name:
        return True
    return any(_mentions(item, name) for item in node[1:])


def _walk_names(node: object, refs: List[str], decls: set) -> None:
    """Collect identifiers referenced and declared inside one lambda body."""
    if isinstance(node, list):
        # Statement lists and argument lists are plain sequences, not nodes.
        for item in node:
            _walk_names(item, refs, decls)
        return
    if not isinstance(node, tuple) or not node:
        return
    kind = str(node[0]) if isinstance(node[0], str) else ""
    if kind == "lambda":
        # Nested lambdas resolve their own captures; only their creation
        # site matters here (the lambda value itself captures nothing).
        return
    if kind == "vardecl":
        decls.add(str(node[1]))
    elif kind == "forin":
        for name in node[1]:
            decls.add(str(name))
    elif kind == "for":
        first = node[1]
        if isinstance(first, (list, tuple)) and first and first[0] == "vardecl":
            decls.add(str(first[1]))
    elif kind == "var":
        refs.append(str(node[1]))
        return
    elif kind in ("assign", "inc"):
        refs.append(str(node[1]))
        return
    for item in node[1:]:
        _walk_names(item, refs, decls)


def lambda_captures(body: object, params: List[str],
                    lookup) -> List[Tuple[str, str]]:
    """Free variables of `body` that resolve in enclosing scopes, in order."""
    refs: List[str] = []
    decls: set = {str(p) for p in params}
    _walk_names(body, refs, decls)
    found: List[Tuple[str, str]] = []
    seen: set = set()
    for name in refs:
        if name in decls or name in seen:
            continue
        seen.add(name)
        sym = lookup(name)
        if sym is None:
            continue
        found.append((name, sym.type))
    return found


@dataclass
class Symbol:
    name: str
    type: str
    mutable: bool
    pos: Optional[Tuple[str, int]] = None
    used: bool = False
    warn: bool = True
    fn_method: Optional[Tuple[str, str]] = None


class Analyzer:
    def __init__(
        self,
        funcs: Dict[str, Tuple[List[str], list]],
        structs: Dict[str, List[Tuple[str, str]]],
        param_types: Optional[Dict[str, List[Tuple[str, str]]]] = None,
        ret_types: Optional[Dict[str, str]] = None,
        methods: Optional[Dict[Tuple[str, str], MethodDecl]] = None,
        const_exprs: Optional[Dict[str, list]] = None,
        type_aliases: Optional[Dict[str, str]] = None,
        enums: Optional[Dict[str, List[Tuple[str, int]]]] = None,
        spans: Optional[Dict[int, Tuple[str, int]]] = None,
        sources: Optional[Dict[str, str]] = None,
        func_spans: Optional[Dict[str, Tuple[str, int]]] = None,
        method_spans: Optional[Dict[Tuple[str, str], Tuple[str, int]]] = None,
        decl_spans: Optional[Dict[Tuple[str, str], Tuple[str, int]]] = None,
        imports: Optional[List[Tuple[str, str, Tuple[str, int]]]] = None,
        used_imports: Optional[set] = None,
        interfaces: Optional[Dict[str, object]] = None,
        field_meta: Optional[Dict[Tuple[str, str], FieldMeta]] = None,
        sum_types: Optional[Dict[str, List[str]]] = None,
        generic_funcs: Optional[Dict[str, GenericFunc]] = None,
        generic_structs: Optional[Dict[str, GenericStruct]] = None,
        generic_methods: Optional[Dict[Tuple[str, str], MethodDecl]] = None,
        func_defaults: Optional[Dict[str, Dict[int, list]]] = None,
        func_variadic: Optional[Dict[str, bool]] = None,
    ) -> None:
        self.funcs = funcs
        self.param_types = param_types if param_types is not None else {}
        self.ret_types = ret_types if ret_types is not None else {}
        self.generics = generic_funcs or {}
        self.generic_structs = generic_structs or {}
        self.instances: Dict[Tuple[str, Tuple[str, ...]], str] = {}
        self.pending: List[str] = []
        self.instance_module: Dict[str, str] = {}
        self.structs = structs
        self.methods = methods if methods is not None else {}
        self.generic_methods = generic_methods or {}
        self.struct_instances = GenericStructInstances(
            self.generic_structs, structs, field_meta, self.methods,
            self.generic_methods)
        self.interfaces = interfaces or {}
        self.struct_instances.ctif_match = self._ctif_match
        self.field_meta = field_meta
        self.const_exprs = const_exprs or {}
        self.aliases = type_aliases or {}
        self.enums = enums or {}
        self.sum_types: Dict[str, List[str]] = {}
        for name, variants in (sum_types or {}).items():
            self.sum_types[name] = [self.norm(variant) for variant in variants]
        self.const_types: Dict[str, str] = {}
        for name, fields in list(self.structs.items()):
            self.structs[name] = [(fname, self.norm(ftype)) for fname, ftype in fields]
        self.sigs: Dict[str, FnSig] = {}
        defaults_map = func_defaults or {}
        variadic_map = func_variadic or {}
        for name, (params, _body) in funcs.items():
            typed = (param_types or {}).get(name)
            if typed is None:
                typed = [(p, "") for p in params]
            self.sigs[name] = FnSig(
                name,
                [(pname, self.norm(ptype)) for pname, ptype in typed],
                self.norm((ret_types or {}).get(name, "")),
                dict(defaults_map.get(name, {})),
                bool(variadic_map.get(name, False)),
            )
        self.scopes: List[Dict[str, Symbol]] = []
        self.ret_type = ""
        self.loop_depth = 0
        self.in_const = ""
        self.in_defer = False
        # `unsafe { }` nesting depth; pointer conversions are only legal here.
        self.unsafe_depth = 0
        self.current_module = "main"
        self.current_fn = ""
        self.spans = spans or {}
        self.sources = sources or {}
        self.func_spans = func_spans or {}
        self.method_spans = method_spans or {}
        self.decl_spans = decl_spans or {}
        self.current_pos: Optional[Tuple[str, int]] = None
        self.func_pos: Optional[Tuple[str, int]] = None
        self.imports = imports or []
        self.used_imports = used_imports or set()
        self.warnings: List[Tuple[Optional[Tuple[str, int]], str]] = []
        self.exhaustive_matches: set = set()

    def norm(self, t: str) -> str:
        parts = multi_return_types(t)
        if parts is not None:
            return multi_return_text([self.norm(p) for p in parts])
        return self.struct_instances.resolve(resolve_type(t, self.aliases))

    def pretty(self, t: str) -> str:
        return self.struct_instances.display.get(t, t)

    # struct field metadata -----------------------------------------
    def field_info(self, parent: str, field: str) -> FieldMeta:
        if self.field_meta is None:
            # Older callers that do not pass metadata keep the pre-modifier
            # behaviour: every field is readable and assignable.
            return FieldMeta(public=True, mutable=True, module="")
        return self.field_meta.get((parent, field), FieldMeta())

    def field_path(self, parent: str, field: str,
                   seen: Optional[set] = None) -> Optional[List[str]]:
        """Resolve a direct or embedded field to a path of field names."""
        fields = self.structs.get(parent, [])
        if field in dict(fields):
            return [field]
        if seen is None:
            seen = set()
        if parent in seen:
            return None
        seen.add(parent)
        matches: List[List[str]] = []
        for fname, ftype in fields:
            info = self.field_info(parent, fname)
            if info.embed and ftype in self.structs:
                sub = self.field_path(ftype, field, seen.copy())
                if sub is not None:
                    matches.append([fname] + sub)
        if len(matches) > 1:
            raise ValueError(_msg("msg_sem_ambiguous_field",
                                  struct=parent, field=field))
        return matches[0] if matches else None

    def check_field_path(self, parent: str, path: List[str],
                         write: bool) -> str:
        """Check visibility/mutability along a field path; return leaf type."""
        cur = parent
        ftype = ""
        for fname in path:
            fields = dict(self.structs.get(cur, []))
            if fname not in fields:
                raise ValueError(_msg("msg_sem_no_field", parent=cur, field=fname))
            info = self.field_info(cur, fname)
            if (not info.public and info.module != self.current_module):
                raise ValueError(_msg("msg_sem_private_field",
                                      struct=cur, field=fname,
                                      module=info.module))
            if write and not info.mutable:
                raise ValueError(_msg("msg_sem_immutable_field",
                                      struct=cur, field=fname))
            ftype = fields[fname]
            cur = ftype
        return ftype

    def check_embeds(self) -> None:
        def walk(parent: str, stack: List[str]) -> None:
            self.at(self.decl_spans.get(("struct", parent)))
            if parent in stack:
                raise ValueError(_msg("msg_sem_embed_cycle",
                                      path=" -> ".join(stack + [parent])))
            for fname, ftype in self.structs.get(parent, []):
                info = self.field_info(parent, fname)
                if not info.embed:
                    continue
                if ftype not in self.structs:
                    raise ValueError(_msg("msg_sem_embed_type",
                                          struct=parent, field=fname))
                walk(ftype, stack + [parent])

        for name in self.structs:
            walk(name, [])

    def method_path(self, parent: str, name: str,
                    seen: Optional[set] = None) -> Tuple[List[str], Optional[MethodDecl]]:
        """Resolve a direct or promoted method, returning its receiver path."""
        direct = self.methods.get((parent, name))
        if direct is not None:
            return [], direct
        if seen is None:
            seen = set()
        if parent in seen:
            return [], None
        seen.add(parent)
        matches: List[Tuple[List[str], MethodDecl]] = []
        for fname, ftype in self.structs.get(parent, []):
            info = self.field_info(parent, fname)
            if info.embed and ftype in self.structs:
                path, method = self.method_path(ftype, name, seen.copy())
                if method is not None:
                    matches.append(([fname] + path, method))
        if len(matches) > 1:
            raise ValueError(_msg("msg_sem_ambiguous_method",
                                  struct=parent, name=name))
        return matches[0] if matches else ([], None)

    def at(self, span: Optional[Tuple[str, int]]) -> None:
        if span:
            self.current_pos = span

    def attached(self, exc: ValueError) -> ValueError:
        if not hasattr(exc, "pos") and self.current_pos:
            exc.pos = self.current_pos
            exc.source_text = self.sources.get(self.current_pos[0], "")
        return exc

    def warn(self, pos: Optional[Tuple[str, int]], key: str, **kwargs: object) -> None:
        self.warnings.append((pos, _catalog(key, **kwargs)))

    # scope helpers -------------------------------------------------
    def push(self) -> None:
        self.scopes.append({})

    def pop(self) -> None:
        self.scopes.pop()

    def lookup(self, name: str) -> Optional[Symbol]:
        for scope in reversed(self.scopes):
            sym = scope.get(name)
            if sym is not None:
                sym.used = True
                return sym
        if name in self.const_types:
            return Symbol(name, self.const_types[name], False)
        return None

    def declare(self, name: str, stype: str, mutable: bool,
                pos: Optional[Tuple[str, int]] = None,
                warn: bool = True,
                fn_method: Optional[Tuple[str, str]] = None) -> None:
        if not self.scopes:
            self.push()
        if name in self.scopes[-1]:
            raise ValueError(_msg("msg_sem_redecl", name=name))
        self.scopes[-1][name] = Symbol(name, stype, mutable, pos or self.current_pos,
                                       False, warn, fn_method)

    def pop(self) -> None:
        scope = self.scopes.pop()
        for sym in scope.values():
            if sym.warn and not sym.used and not sym.name.startswith("_"):
                self.warn(sym.pos, "msg_warn_unused_var", name=sym.name)

    def require(self, name: str) -> Symbol:
        sym = self.lookup(name)
        if sym is None:
            raise ValueError(_msg("msg_sem_unknown_var", name=name))
        return sym

    # entry ---------------------------------------------------------
    def check(self) -> None:
        try:
            self._check()
        except ValueError as exc:
            raise self.attached(exc)
        seen: set = set()
        unique: List[Tuple[Optional[Tuple[str, int]], str]] = []
        for pos, text in self.warnings:
            if (pos, text) in seen:
                continue
            seen.add((pos, text))
            unique.append((pos, text))
        self.warnings = unique

    def _check(self) -> None:
        for module, alias, span in self.imports:
            if (span[0], alias) not in self.used_imports:
                self.warn(span, "msg_warn_unused_import", name=module)
        self.check_aliases()
        self.check_embeds()
        self.check_consts()
        for name, fields in self.structs.items():
            self.at(self.decl_spans.get(("struct", name)))
            for fname, ftype in fields:
                self.norm(ftype)
        for name, iface in self.interfaces.items():
            self.at(self.decl_spans.get(("interface", name)))
            for method in iface.methods:
                self.norm(method.ret)
                for _pname, ptype in method.param_types:
                    self.norm(ptype)
        for name, sig in self.sigs.items():
            self.at(self.func_spans.get(name))
            for pname, ptype in sig.params:
                self.norm(ptype)
            self.check_defaults(name, sig)
        for method in list(self.methods.values()):
            self.at(self.method_spans.get((method.struct, method.name)))
            if method.struct not in self.structs:
                raise ValueError(_msg("msg_sem_unknown_struct", name=method.struct))
            for pname, ptype in method.param_types:
                self.norm(ptype)
            self.check_method_defaults(method)
        for name in list(self.funcs):
            self.check_one_function(name)
        while self.pending:
            self.check_one_function(self.pending.pop(0))
        checked_methods: set = set()
        while True:
            todo = [key for key in list(self.methods) if key not in checked_methods]
            if not todo:
                break
            for key in todo:
                checked_methods.add(key)
                self.check_one_method(self.methods[key])

    def check_defaults(self, name: str, sig: FnSig) -> None:
        """Validate the default expressions of one function declaration."""
        if not sig.defaults:
            return
        names = [pname for pname, _ in sig.params]
        self.at(self.func_spans.get(name))
        for index, expr in sorted(sig.defaults.items()):
            if index >= len(sig.params):
                continue
            pname, ptype = sig.params[index]
            self.check_default_value(pname, ptype, expr, names)

    def check_method_defaults(self, method: MethodDecl) -> None:
        """Validate the default expressions of one method declaration."""
        defaults = getattr(method, "defaults", None) or {}
        if not defaults:
            return
        names = [pname for pname, _ in method.param_types]
        for index, expr in sorted(defaults.items()):
            if index >= len(method.param_types):
                continue
            pname, ptype = method.param_types[index]
            self.check_default_value(pname, self.norm(ptype), expr, names)

    def check_default_value(self, pname: str, ptype: str, expr: list,
                            names: List[str]) -> None:
        """A default may not read another parameter and must fit the parameter type."""
        for other in names:
            if other != pname and _mentions(expr, other):
                raise ValueError(_msg("msg_default_param", param=pname, other=other))
        saved = self.scopes
        self.scopes = []
        try:
            atype = self.norm(self.expr_type(expr))
        finally:
            self.scopes = saved
        if not self.compatible(ptype, atype):
            raise ValueError(_msg("msg_default_type", param=pname,
                                  actual=atype or "unknown", expected=ptype))

    def check_one_method(self, method: MethodDecl) -> None:
        """Check one method body; generic-struct copies run via the worklist."""
        self.at(self.method_spans.get((method.struct, method.name)))
        self.func_pos = self.current_pos
        self.ret_type = self.norm(method.ret)
        self.current_module = method.module or (
            method.struct.rsplit(".", 1)[0] if "." in method.struct else "main")
        self.current_fn = method.name
        self.loop_depth = 0
        self.scopes = []
        self.push()
        self.declare(method.recv, self.norm(method.struct),
                     method.mutable or method.pointer, self.current_pos,
                     warn=False)
        for pname, ptype in method.param_types:
            self.declare(pname, self.norm(ptype), False,
                         self.current_pos, warn=False)
        self.stmts(method.body)
        self.require_return(method.body, self.ret_type)
        self.pop()

    def check_one_function(self, name: str) -> None:
        """Check one function body; generic instances run via the worklist."""
        _params, body = self.funcs[name]
        self.at(self.func_spans.get(name))
        self.func_pos = self.current_pos
        sig = self.sigs[name]
        if name.startswith("C."):
            self.check_ffi(sig)
            return
        self.ret_type = sig.ret
        if name in ("main", "main.main") and multi_return_types(self.ret_type):
            raise ValueError(_msg("msg_mret_main"))
        self.current_module = self.instance_module.get(name) or (
            name.rsplit(".", 1)[0] if "." in name else "main")
        self.current_fn = name
        self.loop_depth = 0
        self.scopes = []
        self.push()
        for pname, ptype in sig.params:
            self.declare(pname, ptype, False, self.current_pos, warn=False)
        self.stmts(body)
        self.require_return(body, sig.ret)
        self.pop()

    # generic instantiation ----------------------------------------
    def instantiate(self, gen: GenericFunc, targs: List[str]) -> str:
        """Register one monomorphised copy of `gen` and queue it for checking."""
        key = (gen.name, tuple(targs))
        done = self.instances.get(key)
        if done is not None:
            return done
        mangled = mangle_instance(gen.name, targs)
        self.instances[key] = mangled
        binds = dict(zip(gen.tparams, targs))
        params = [(pname, self.norm(subst_type(ptype, binds)))
                  for pname, ptype in gen.param_types]
        ret = self.norm(subst_type(gen.ret, binds))
        body = [subst_node(stmt, binds) for stmt in gen.body]
        body = self.select_comptime(body, binds)
        self.funcs[mangled] = ([pname for pname, _t in params], body)
        self.param_types[mangled] = params
        self.ret_types[mangled] = ret
        self.sigs[mangled] = FnSig(mangled, params, ret)
        self.instance_module[mangled] = gen.module or "main"
        self.func_spans[mangled] = self.decl_spans.get(
            ("generic", gen.name)) or (gen.module, 0)
        self.pending.append(mangled)
        return mangled

    def select_comptime(self, body: list, binds: Dict[str, str]) -> list:
        """Inline `$if T is Type` branches for one concrete instantiation."""
        return select_ctif(body, binds, self._ctif_match,
                           self.current_fn or "<main>")

    def _ctif_match(self, want: str, got: str) -> bool:
        return self.ctif_matches(self.norm(want), self.norm(got))

    def ctif_matches(self, want: str, got: str) -> bool:
        """`$if T is want` matches on the specialised type, interfaces included."""
        if want == got:
            return True
        if want in self.interfaces and got in self.structs:
            return implements_interface(got, self.interfaces[want],
                                        self.methods, self.norm)
        return False

    def call_generic(self, gen: GenericFunc, args: list,
                     targs: Optional[List[str]] = None) -> str:
        """Resolve one generic call: infer or check type arguments, then
        instantiate and return the specialised return type."""
        if len(args) != len(gen.param_types):
            raise ValueError(_msg("msg_sem_arity", name=gen.name,
                                  arity=len(gen.param_types), actual=len(args)))
        binds: Dict[str, str] = {}
        if targs is not None:
            if len(targs) != len(gen.tparams):
                raise ValueError(_msg("msg_generic_arity", name=gen.name,
                                      arity=len(gen.tparams), actual=len(targs)))
            for tparam, targ in zip(gen.tparams, targs):
                binds[tparam] = self.norm(targ)
        for (pname, ptype), arg in zip(gen.param_types, args):
            atype = self.norm(self.expr_type(arg))
            pattern = self.norm(ptype)
            if targs is not None:
                expected = self.norm(subst_type(pattern, binds))
                if not self.compatible(expected, atype):
                    raise ValueError(_msg("msg_sem_arg_type", name=pname,
                                          expected=expected, actual=atype or "unknown"))
                continue
            if not unify_type(pattern, atype, gen.tparams, binds):
                raise ValueError(_msg("msg_sem_arg_type", name=pname,
                                      expected=self.norm(subst_type(pattern, binds)),
                                      actual=atype or "unknown"))
        for tparam in gen.tparams:
            if tparam not in binds:
                raise ValueError(_msg("msg_generic_infer", name=tparam, fn=gen.name))
        mangled = self.instantiate(gen, [binds[t] for t in gen.tparams])
        return self.sigs[mangled].ret

    def check_ffi(self, sig: "FnSig") -> None:
        """Validate the parameter/return types a C declaration may use."""
        for _pname, ptype in sig.params:
            if ptype == "void" or ptype not in FFI_TYPES:
                raise ValueError(_msg("msg_ffi_type", type=ptype or "<missing>"))
        ret = sig.ret or "void"
        if ret != "void" and ret not in FFI_TYPES:
            raise ValueError(_msg("msg_ffi_type", type=ret))

    def _type_exists(self, t: str) -> bool:
        if not t or t == "void" or t == "any":
            return True
        if t[0] in "?!":
            return self._type_exists(t[1:])
        if (t in TYPE_TAGS or t in self.structs or t in self.interfaces
                or t in self.enums or t in self.sum_types or t in self.aliases):
            return True
        if t.startswith("[]"):
            return self._type_exists(t[2:])
        fixed = fixed_array_parts(t)
        if fixed:
            return self._type_exists(fixed[1])
        if t.startswith("map["):
            from front import split_map_type
            parts = split_map_type(t)
            return parts is not None and self._type_exists(parts[0]) and self._type_exists(parts[1])
        if is_fn_type(t):
            parts = fn_type_parts(t)
            return parts is not None and all(self._type_exists(p) for p in parts[0]) \
                and self._type_exists(parts[1])
        return False

    def check_aliases(self) -> None:
        for name, target in self.aliases.items():
            self.at(self.decl_spans.get(("type", name)))
            resolved = self.norm(name)
            if not self._type_exists(resolved):
                raise ValueError(_msg("msg_type_unknown", alias=name, name=target))
        for name, variants in self.sum_types.items():
            self.at(self.decl_spans.get(("type", name)))
            for variant in variants:
                if not self._type_exists(variant):
                    raise ValueError(_msg("msg_type_unknown", alias=name, name=variant))

    def _const_refs(self, node: object, out: List[str]) -> None:
        if isinstance(node, list):
            for item in node:
                self._const_refs(item, out)
            return
        if not isinstance(node, tuple):
            return
        if node[0] == "var" and str(node[1]) in self.const_exprs:
            out.append(str(node[1]))
        for item in node[1:]:
            if isinstance(item, (list, tuple)):
                self._const_refs(item, out)

    def _const_vars(self, node: object, out: List[str]) -> None:
        if isinstance(node, list):
            for item in node:
                self._const_vars(item, out)
            return
        if not isinstance(node, tuple):
            return
        if node[0] == "var" and str(node[1]) not in self.const_exprs:
            out.append(str(node[1]))
        for item in node[1:]:
            if isinstance(item, (list, tuple)):
                self._const_vars(item, out)

    def check_consts(self) -> None:
        if not self.const_exprs:
            return
        for name, expr in self.const_exprs.items():
            self.at(self.decl_spans.get(("const", name)))
            vars_: List[str] = []
            self._const_vars(expr, vars_)
            if vars_:
                raise ValueError(_msg("msg_const_var", name=name, var=vars_[0]))
        deps: Dict[str, List[str]] = {}
        for name, expr in self.const_exprs.items():
            refs: List[str] = []
            self._const_refs(expr, refs)
            deps[name] = [r for r in refs if r in self.const_exprs]
        pending = set(self.const_exprs)
        ready = {n for n in pending if not deps[n]}
        order: List[str] = []
        while pending:
            if not ready:
                chain = " -> ".join(sorted(pending))
                raise ValueError(_msg("msg_const_cycle", chain=chain))
            for name in sorted(ready):
                order.append(name)
                pending.remove(name)
            ready = {n for n in pending if all(d not in pending for d in deps[n])}
        for name in order:
            self.in_const = name
            ctype = self.expr_type(self.const_exprs[name])
            ctype = self.norm(ctype)
            if not ctype or ctype in ("void", "any"):
                raise ValueError(_msg("msg_const_type", name=name, type=ctype or "unknown"))
            self.const_types[name] = ctype
        self.in_const = ""

    def stmts(self, body: list) -> None:
        for st in body:
            self.stmt(st)

    def _block_terminates(self, body: list) -> bool:
        if not body:
            return False
        last = body[-1]
        kind = last[0]
        if kind == "return":
            return True
        if kind == "block":
            return self._block_terminates(last[1])
        if kind == "if":
            other = last[3]
            return (other is not None
                    and self._block_terminates(last[2])
                    and self._block_terminates(
                        other[1] if other[0] == "block" else [other]))
        if kind == "matchstmt":
            branches = last[2]
            if not self._match_covers_all(last[1], branches):
                return False
            return all(self._block_terminates(branch[2])
                       for branch in branches)
        return False

    def _match_covers_all(self, subject: Node, branches: list) -> bool:
        """True when a match has an `else` or covers every enum/sum member."""
        if any(branch[1] is None for branch in branches):
            return True
        return id(branches) in self.exhaustive_matches

    def require_return(self, body: list, ret: str) -> None:
        if ret and ret != "void" and not self._block_terminates(body):
            raise ValueError(_msg("msg_sem_missing_return", type=ret))

    def block(self, body: list, new_scope: bool = True,
              narrow: Optional[Tuple[str, str]] = None) -> None:
        if new_scope:
            self.push()
            if narrow is not None:
                self.declare(narrow[0], narrow[1], False, warn=False)
        self.stmts(body)
        if new_scope:
            self.pop()

    def compatible(self, expected: str, actual: str) -> bool:
        # A struct may be used where a string is expected; CGen applies the
        # same explicit-or-auto `.str()` fallback as print/str/string contexts.
        expected, actual = self.norm(expected), self.norm(actual)
        # An untyped zero value (`mut x T` without initializer) fits any type.
        if not _known(expected) or not _known(actual):
            return True
        if expected in self.sum_types:
            return actual == expected or actual in self.sum_types[expected]
        if actual in self.sum_types:
            return expected == actual
        if expected == "string" and actual in self.structs:
            return True
        if expected in self.interfaces:
            if actual == expected:
                return True
            if actual in self.structs:
                return implements_interface(
                    actual, self.interfaces[expected], self.methods, self.norm)
            return False
        return _compatible(expected, actual)

    # statements ----------------------------------------------------
    def _match_literal(self, node: Node) -> Optional[object]:
        if not isinstance(node, tuple) or not node:
            return None
        kind = node[0]
        if kind == "int":
            return ("int", int(node[1]))
        if kind == "float":
            return ("float", node[1], node[2], node[3])
        if kind == "str":
            return ("str", str(node[1]))
        if kind == "bool":
            return ("bool", bool(node[1]))
        if kind == "enumval":
            return ("enum", str(node[1]), str(node[2]))
        if kind == "un" and str(node[1]) == "-":
            inner = self._match_literal(node[2])
            if inner is not None and inner[0] in ("int", "float"):
                if inner[0] == "int":
                    return ("int", -int(inner[1]))
                return ("float", -int(inner[1]), int(inner[2]), int(inner[3]))
        return None

    def _pattern_text(self, node: Node) -> str:
        if node[0] == "range":
            return f"{self._pattern_text(node[1])}...{self._pattern_text(node[2])}"
        if node[0] == "enumval":
            return f"{node[1]}.{node[2]}"
        if node[0] == "field" and node[1][0] == "var":
            return f"{node[1][1]}.{node[2]}"
        if node[0] == "str":
            return repr(node[1])
        if node[0] == "bool":
            return "true" if node[1] else "false"
        if node[0] == "un":
            return "-" + self._pattern_text(node[2])
        return str(node[1])

    def _pattern_key(self, node: Node) -> Optional[object]:
        if node[0] == "range":
            low, high = self._match_literal(node[1]), self._match_literal(node[2])
            if low is None or high is None:
                return None
            return ("range", low, high)
        literal = self._match_literal(node)
        if literal is None:
            return None
        if literal[0] == "float":
            return ("float", float(f"{literal[1]}.{str(literal[2]).rjust(literal[3], '0')}"))
        return literal

    def _has_call(self, node: object) -> bool:
        if isinstance(node, list):
            return any(self._has_call(item) for item in node)
        if not isinstance(node, tuple):
            return False
        if node[0] in ("call", "methodcall"):
            return True
        return any(self._has_call(item) for item in node[1:])

    def module_type(self, name: str) -> str:
        """Qualify a locally declared type name with the current module."""
        if not name or "." in name or name in TYPE_TAGS:
            return name
        return name if self.current_module == "main" else f"{self.current_module}.{name}"

    def _sum_variant(self, pattern: Node) -> str:
        """Qualified member name for a sum match pattern; '' if not a type."""
        if pattern[0] == "var":
            return self.norm(self.module_type(str(pattern[1])))
        if pattern[0] == "field" and pattern[1][0] == "var":
            return self.norm(f"{pattern[1][1]}.{pattern[2]}")
        return ""

    def _check_match_pattern(self, pattern: Node, stype: str) -> None:
        if stype in self.sum_types and _known(stype):
            variant = self._sum_variant(pattern)
            if not variant:
                raise ValueError(_msg("msg_match_sum_pattern",
                                      type=stype, pattern=self._pattern_text(pattern)))
            if variant not in self.sum_types[stype]:
                raise ValueError(_msg("msg_match_sum_pattern",
                                      type=stype, pattern=variant))
            return
        if pattern[0] == "range":
            if _known(stype) and stype not in INTEGERS:
                raise ValueError(_msg("msg_match_pattern", pattern=self._pattern_text(pattern), type=stype))
            for bound in pattern[1:]:
                btype = self.expr_type(bound)
                if btype not in INTEGERS or self._match_literal(bound) is None:
                    raise ValueError(_msg("msg_match_pattern", pattern=self._pattern_text(pattern), type=stype))
            return
        if pattern[0] == "enumval":
            enum = self.norm(str(pattern[1]))
            if enum not in self.enums:
                raise ValueError(_msg("msg_sem_unknown_enum", name=enum))
            if _known(stype) and stype != enum:
                raise ValueError(_msg("msg_match_pattern", pattern=self._pattern_text(pattern), type=stype))
            return
        ptype = self.expr_type(pattern)
        ptype = self.norm(ptype)
        if not _known(stype):
            return
        if stype in self.enums:
            raise ValueError(_msg("msg_match_pattern", pattern=self._pattern_text(pattern), type=stype))
        if stype == "string" and ptype != "string":
            raise ValueError(_msg("msg_match_pattern", pattern=self._pattern_text(pattern), type=stype))
        if stype == "bool" and ptype != "bool":
            raise ValueError(_msg("msg_match_pattern", pattern=self._pattern_text(pattern), type=stype))
        if stype in INTEGERS and ptype not in INTEGERS:
            raise ValueError(_msg("msg_match_pattern", pattern=self._pattern_text(pattern), type=stype))
        if stype in FLOATS and ptype not in FLOATS:
            raise ValueError(_msg("msg_match_pattern", pattern=self._pattern_text(pattern), type=stype))
        if stype not in NUMERIC and stype not in ("string", "bool"):
            raise ValueError(_msg("msg_match_pattern", pattern=self._pattern_text(pattern), type=stype))
        if self._match_literal(pattern) is None:
            raise ValueError(_msg("msg_match_pattern", pattern=self._pattern_text(pattern), type=stype))

    def check_match(self, subject: Node, branches: list, is_expr: bool) -> str:
        if not branches:
            raise ValueError(_msg("msg_match_empty"))
        if is_expr and self._has_call(subject):
            raise ValueError(_msg("msg_match_expr_subject"))
        stype = self.norm(self.expr_type(subject))
        seen: Dict[object, str] = {}
        covered: set = set()
        has_else = False
        result = ""
        for index, branch in enumerate(branches):
            patterns = branch[1]
            if patterns is None:
                if index != len(branches) - 1:
                    raise ValueError(_msg("msg_match_else_pos"))
                has_else = True
            else:
                if has_else:
                    raise ValueError(_msg("msg_match_else_pos"))
                for pattern in patterns:
                    self._check_match_pattern(pattern, stype)
                    key = self._pattern_key(pattern)
                    if key is not None:
                        text = self._pattern_text(pattern)
                        if key in seen:
                            raise ValueError(_msg("msg_match_dup", pattern=text))
                        seen[key] = text
                    if stype in self.enums and pattern[0] == "enumval":
                        covered.add(str(pattern[2]))
                    if stype in self.sum_types and pattern[0] in ("var", "field"):
                        covered.add(self._sum_variant(pattern))
            narrow = self.sum_narrowing(subject, patterns, stype)
            self.push()
            if narrow is not None:
                self.declare(narrow[0], narrow[1], False, warn=False)
            if is_expr:
                body = branch[2]
                if len(body) != 1 or body[0][0] != "expr":
                    raise ValueError(_msg("msg_match_expr_body"))
                btype = self.norm(self.expr_type(body[0][1]))
                if not result:
                    result = btype
                elif not self.compatible(result, btype):
                    raise ValueError(_msg("msg_match_branch_type", actual=btype, expected=result))
            else:
                self.stmts(branch[2])
            self.pop()
        if stype in self.enums:
            missing = [member for member, _value in self.enums[stype] if member not in covered]
            if missing and not has_else:
                raise ValueError(_msg("msg_match_enum_missing", enum=stype, member=missing[0]))
            if not missing:
                self.exhaustive_matches.add(id(branches))
        elif stype in self.sum_types:
            missing = [v for v in self.sum_types[stype] if v not in covered]
            if missing and not has_else:
                raise ValueError(_msg("msg_match_sum_missing", type=stype, variant=missing[0]))
            if not missing:
                self.exhaustive_matches.add(id(branches))
        elif is_expr and not has_else:
            raise ValueError(_msg("msg_match_else", type=stype or "unknown"))
        return result

    def method_value_key(self, expr: object) -> Optional[Tuple[str, str]]:
        """Return (struct, method) when `expr` is a bound method value."""
        if not isinstance(expr, tuple) or expr[0] != "field":
            return None
        parent = self.norm(self.expr_type(expr[1]))
        changed = (parent, str(expr[2]))
        return changed if changed in self.methods else None

    def optional_narrowing(self, cond: object) -> Optional[Tuple[str, str, bool, bool]]:
        """Describe flow narrowing from `x != none` / `x == none`.

        Returns (variable, base type, narrow in true branch, narrow in false
        branch) for a direct `?T` variable comparison, otherwise None.
        """
        if not isinstance(cond, tuple) or cond[0] != "bin":
            return None
        op = str(cond[1])
        if op not in ("==", "!="):
            return None
        left, right = cond[2], cond[3]
        if isinstance(right, tuple) and right[0] == "none":
            target = left
        elif isinstance(left, tuple) and left[0] == "none":
            target = right
        else:
            return None
        if not isinstance(target, tuple) or target[0] != "var":
            return None
        name = str(target[1])
        sym = self.lookup(name)
        if sym is None:
            return None
        prefix, base = _opt_split(self.norm(sym.type))
        if prefix != "?":
            raise ValueError(_msg("msg_opt_none_cmp"))
        return name, base, op == "!=", op == "=="

    def sum_narrowing(self, subject: Node, patterns: object,
                      stype: str) -> Optional[Tuple[str, str]]:
        """Describe the type a sum-typed branch body sees.

        Returns (variable, member type) when a single member pattern matches a
        plain variable subject, otherwise None.
        """
        if stype not in self.sum_types or not isinstance(subject, tuple):
            return None
        if subject[0] != "var" or not isinstance(patterns, list) or len(patterns) != 1:
            return None
        pattern = patterns[0]
        if not isinstance(pattern, tuple):
            return None
        variant = self._sum_variant(pattern)
        if variant not in self.sum_types[stype]:
            return None
        return str(subject[1]), variant

    def is_narrowing(self, cond: object) -> Optional[Tuple[str, str]]:
        """Describe flow narrowing from `x is Member` in an `if` condition."""
        if not isinstance(cond, tuple) or cond[0] != "is":
            return None
        target = cond[1]
        if not isinstance(target, tuple) or target[0] != "var":
            return None
        stype = self.norm(self.expr_type(target))
        variant = self.norm(str(cond[2]))
        if stype in self.sum_types and variant in self.sum_types[stype]:
            return str(target[1]), variant
        return None

    def stmt(self, st: Stmt) -> None:
        self.at(self.spans.get(id(st), self.func_pos))
        kind = st[0]
        if kind == "ctif":
            # Compile-time branches are resolved during monomorphisation; a
            # surviving node means it sits outside a generic function.
            raise ValueError(_msg("msg_sem_ctif_context", name=str(st[1]),
                                  fn=self.current_fn or "<main>"))
        if kind in ("mvardecl", "massign"):
            names = [str(n) for n in st[1]]
            expr = st[2]
            parts = self.multi_call_types(expr)
            if parts is None:
                raise ValueError(_msg("msg_mret_context"))
            # Type-check the arguments too: a name used only inside a
            # multi-return call used to stay `unused` and draw a warning.
            for arg in expr[2]:
                if isinstance(arg, tuple) and arg and arg[0] != "spread":
                    self.expr_type(arg)
            if len(names) != len(parts):
                raise ValueError(_msg("msg_mret_arity", count=str(len(parts)),
                                      names=str(len(names))))
            if kind == "mvardecl":
                for name, ptype in zip(names, parts):
                    if name == "_":
                        continue
                    self.declare(name, ptype, False)
            else:
                for name, ptype in zip(names, parts):
                    if name == "_":
                        continue
                    sym = self.lookup(name)
                    if sym is None:
                        raise ValueError(_msg("msg_sem_unknown_var", name=name))
                    if not sym.mutable:
                        raise ValueError(_msg("msg_sem_immutable_assign", name=name))
                    if not self.compatible(sym.type, ptype):
                        raise ValueError(_msg("msg_sem_assign_type", actual=ptype,
                                              name=name, expected=sym.type))
            return
        if kind == "vardecl":
            name, expr, mutable = str(st[1]), st[2], bool(st[3])
            fn_key = self.method_value_key(expr)
            actual = self.expr_type(expr)
            explicit = self.norm(str(st[4])) if len(st) > 4 else ""
            if explicit:
                if expr[0] == "zeroiface":
                    raise ValueError(_msg("msg_sem_iface_zero", interface=explicit))
                if (explicit in self.interfaces and actual in self.structs
                        and not implements_interface(
                            actual, self.interfaces[explicit],
                            self.methods, self.norm)):
                    raise ValueError(_msg("msg_sem_iface_impl",
                                          struct=actual, interface=explicit))
                if not self.compatible(explicit, actual):
                    raise ValueError(_msg("msg_sem_var_type", name=name,
                                          expected=explicit, actual=actual or "unknown"))
                actual = explicit
            self.declare(name, actual, mutable, fn_method=fn_key)
            return
        if kind == "assign":
            # `x = value` without `:=` declares an immutable name in vlang.
            name, expr = str(st[1]), st[2]
            stype = self.expr_type(expr)
            sym = self.lookup(name)
            if sym is not None:
                if not sym.mutable:
                    raise ValueError(_msg("msg_sem_immutable_assign", name=name))
                if not self.compatible(sym.type, stype):
                    raise ValueError(_msg("msg_sem_assign_type", actual=stype, name=name, expected=sym.type))
            else:
                self.declare(name, stype, False)
            return
        if kind == "set":
            target, expr = st[1], st[2]
            value_type = self.expr_type(expr)
            root = self.root_name(target)
            if root is None:
                raise ValueError(_msg("msg_sem_not_lvalue"))
            before = self.lookup(root) if root is not None else None
            self.check_target(target, value_type)
            if before is not None and not before.mutable:
                raise ValueError(_msg("msg_sem_immutable_assign", name=root))
            return
        if kind == "inc":
            sym = self.require(str(st[1]))
            if not sym.mutable:
                raise ValueError(_msg("msg_sem_immutable_mutate", name=sym.name))
            if _known(sym.type) and sym.type not in NUMERIC:
                raise ValueError(_msg("msg_sem_not_numeric", name=sym.name))
            return
        if kind == "expr":
            self.expr_type(st[1])
            return
        if kind == "block":
            self.block(st[1])
            return
        if kind == "unsafe":
            self.unsafe_depth += 1
            try:
                self.block(st[1])
            finally:
                self.unsafe_depth -= 1
            return
        if kind == "defer":
            if self.in_defer or len(self.scopes) != 1:
                raise ValueError(_msg("msg_defer_scope"))
            self.push()
            self.in_defer = True
            self.stmts(st[1])
            self.in_defer = False
            self.pop()
            return
        if kind == "assert":
            ctype = self.expr_type(st[1])
            if _known(ctype) and ctype != "bool":
                raise ValueError(_msg("msg_assert_cond", type=ctype))
            if st[2] is not None:
                mtype = self.expr_type(st[2])
                if not self.compatible("string", mtype):
                    raise ValueError(_msg("msg_assert_msg", type=mtype))
            return
        if kind == "matchstmt":
            self.check_match(st[1], st[2], False)
            return
        if kind == "if":
            ctype = self.expr_type(st[1])
            if _known(ctype) and ctype != "bool":
                raise ValueError(_msg("msg_sem_if_cond", type=ctype))
            narrowing = self.optional_narrowing(st[1])
            true_narrow = (narrowing[0], narrowing[1]) if narrowing and narrowing[2] else None
            false_narrow = (narrowing[0], narrowing[1]) if narrowing and narrowing[3] else None
            if true_narrow is None:
                true_narrow = self.is_narrowing(st[1])
            self.block(st[2], narrow=true_narrow)
            other = st[3]
            if other is not None:
                if other[0] == "block":
                    self.block(other[1], narrow=false_narrow)
                else:
                    self.stmt(other)
            return
        if kind == "for":
            self.push()
            if st[1] is not None:
                self.stmt(st[1])
            ctype = self.expr_type(st[2])
            if _known(ctype) and ctype != "bool":
                raise ValueError(_msg("msg_sem_for_cond", type=ctype))
            self.loop_depth += 1
            self.block(st[4])
            self.loop_depth -= 1
            if st[3] is not None:
                self.stmt(st[3])
            self.pop()
            return
        if kind == "forin":
            names: List[str] = list(st[1])
            iterable = st[2]
            itype = self.expr_type(iterable)
            self.push()
            if _array_elem(itype):
                elem = _array_elem(itype)
                if len(names) == 1:
                    self.declare(names[0], elem, False)
                elif len(names) == 2:
                    self.declare(names[0], "int", False)
                    self.declare(names[1], elem, False)
                else:
                    raise ValueError(_msg("msg_sem_forin_vars"))
            elif _map_parts(itype) != ("", ""):
                ktype, vtype = _map_parts(itype)
                if len(names) == 1:
                    self.declare(names[0], ktype, False)
                elif len(names) == 2:
                    self.declare(names[0], ktype, False)
                    self.declare(names[1], vtype, False)
                else:
                    raise ValueError(_msg("msg_sem_forin_vars"))
            elif itype == "string":
                if len(names) == 1:
                    self.declare(names[0], "string", False)
                elif len(names) == 2:
                    self.declare(names[0], "int", False)
                    self.declare(names[1], "string", False)
            elif _known(itype):
                raise ValueError(_msg("msg_sem_forin_type", type=itype))
            else:
                for n in names:
                    self.declare(n, "", False)
            self.loop_depth += 1
            self.block(st[3], new_scope=False)
            self.loop_depth -= 1
            self.pop()
            return
        if kind == "return":
            if self.in_defer:
                raise ValueError(_msg("msg_defer_control", kind="return"))
            expr = st[1]
            parts = multi_return_types(self.ret_type)
            if parts is not None:
                items = expr[1] if isinstance(expr, tuple) and expr[0] == "mtuple" else None
                if items is None or len(items) != len(parts):
                    raise ValueError(_msg("msg_mret_return", count=str(len(parts)),
                                          type=self.ret_type))
                for index, (item, want) in enumerate(zip(items, parts)):
                    actual = self.expr_type(item)
                    if not self.compatible(want, actual):
                        raise ValueError(_msg("msg_mret_type", index=str(index + 1),
                                              actual=actual or "unknown",
                                              expected=want))
                return
            if isinstance(expr, tuple) and expr[0] == "mtuple":
                raise ValueError(_msg("msg_mret_context"))
            prefix, base = _opt_split(self.ret_type)
            if expr is None:
                if _known(self.ret_type) and self.ret_type != "void":
                    raise ValueError(_msg("msg_sem_return_missing", type=self.ret_type))
                return
            rtype = self.expr_type(expr)
            if prefix:
                if rtype == "error":
                    return
                if rtype == "none":
                    if prefix == "?":
                        return
                    raise ValueError(_msg("msg_opt_none_return"))
                if not self.compatible(base, rtype):
                    raise ValueError(_msg("msg_sem_return_type", actual=rtype, expected=base))
                return
            if rtype == "error":
                raise ValueError(_msg("msg_opt_error", expected=self.ret_type or "void"))
            if self.ret_type == "void":
                raise ValueError(_msg("msg_sem_void_return"))
            if not self.compatible(self.ret_type, rtype):
                raise ValueError(_msg("msg_sem_return_type", actual=rtype, expected=self.ret_type))
            return
        if kind in ("break", "cont"):
            if self.in_defer:
                raise ValueError(_msg("msg_defer_control", kind=kind))
            if self.loop_depth == 0:
                raise ValueError(_msg("msg_sem_loop_control", kind=kind))
            return
        # Unknown statements are left to the C generator.

    def root_name(self, node: Node) -> Optional[str]:
        if not isinstance(node, tuple) or not node:
            return None
        if node[0] == "var":
            return str(node[1])
        if node[0] in ("field", "index"):
            return self.root_name(node[1])
        return None

    def require_mutable_receiver(self, receiver: Node, rtype: str, name: str,
                                 path: Optional[List[str]] = None) -> None:
        root = self.root_name(receiver)
        sym = self.lookup(root) if root is not None else None
        if root is None or sym is None or not sym.mutable:
            raise ValueError(_msg("msg_sem_mut_receiver", struct=rtype, name=name))
        if path:
            self.check_field_path(rtype, path, True)

    def arity_min(self, ctx: Tuple[str, ...], minimum: int, actual: int) -> None:
        """Report too few arguments with the right wording for the callee kind."""
        if ctx[0] == "method":
            raise ValueError(_msg("msg_sem_method_arity_min", struct=ctx[1],
                                  name=ctx[2], arity=minimum, actual=actual))
        raise ValueError(_msg("msg_sem_arity_min", name=ctx[1], arity=minimum,
                              actual=actual))

    def arity_max(self, ctx: Tuple[str, ...], maximum: int, actual: int) -> None:
        """Report too many arguments with the right wording for the callee kind."""
        if ctx[0] == "method":
            raise ValueError(_msg("msg_sem_method_arity", struct=ctx[1],
                                  name=ctx[2], arity=maximum, actual=actual))
        raise ValueError(_msg("msg_sem_arity", name=ctx[1], arity=maximum,
                              actual=actual))

    def check_arg_list(self, params: List[Tuple[str, str]], defaults: Dict[int, list],
                       variadic: bool, args: list, ctx: Tuple[str, ...]) -> List[tuple]:
        """Check arity and spreads; return the (name, type, node) triples to type-check.

        Defaults only shrink the minimum arity; the caller still checks the
        types of whatever was passed.  `xs...` must be the last argument and
        stands in for the whole variadic array.
        """
        fixed = len(params) - (1 if variadic else 0)
        required = fixed - len(defaults)
        nodes = list(args)
        spread = None
        if nodes and isinstance(nodes[-1], tuple) and nodes[-1] and nodes[-1][0] == "spread":
            if not variadic:
                raise ValueError(_msg("msg_spread_nonvariadic"))
            spread = nodes.pop()
        for node in nodes:
            if isinstance(node, tuple) and node and node[0] == "spread":
                raise ValueError(_msg("msg_spread_position"))
        if len(nodes) < required:
            if required == fixed and not variadic:
                # Exact-arity callee: keep the familiar "expects N" wording.
                self.arity_max(ctx, required, len(nodes))
            self.arity_min(ctx, required, len(nodes))
        if spread is not None:
            if len(nodes) > fixed:
                self.arity_max(ctx, fixed, len(nodes) + 1)
        elif not variadic and len(nodes) > len(params):
            self.arity_max(ctx, len(params), len(nodes))
        checks: List[tuple] = []
        for index, node in enumerate(nodes):
            if variadic and index >= fixed:
                pname, ptype = params[-1]
                checks.append((pname, _array_elem(ptype) or ptype, node))
            else:
                pname, ptype = params[index]
                checks.append((pname, ptype, node))
        if spread is not None:
            want = params[-1][1]
            atype = self.norm(self.expr_type(spread[1]))
            if not atype.startswith("["):
                raise ValueError(_msg("msg_spread_not_array", actual=atype or "unknown"))
            if not self.compatible(want, atype):
                raise ValueError(_msg("msg_spread_type", actual=atype, expected=want))
        return checks

    def check_method_args(self, rtype: str, name: str, method: MethodDecl, args: list) -> None:
        checks = self.check_arg_list(
            method.param_types, getattr(method, "defaults", {}) or {},
            bool(getattr(method, "variadic", False)), args,
            ("method", rtype, name))
        for pname, ptype, arg in checks:
            atype = self.expr_type(arg)
            if not self.compatible(self.norm(ptype), atype):
                raise ValueError(_msg("msg_sem_method_arg", struct=rtype,
                                      name=name, param=pname, expected=self.norm(ptype), actual=atype))

    def check_target(self, target: Node, value_type: str) -> None:
        kind = target[0]
        if kind == "var":
            sym = self.lookup(str(target[1]))
            if sym is None:
                # `x = value` without a prior declaration introduces an
                # immutable name, matching the existing C generator.
                self.declare(str(target[1]), value_type, False)
                return
            if sym.type in self.interfaces and value_type in self.structs:
                if not implements_interface(
                        value_type, self.interfaces[sym.type],
                        self.methods, self.norm):
                    raise ValueError(_msg("msg_sem_iface_impl",
                                          struct=value_type,
                                          interface=sym.type))
            if not self.compatible(sym.type, value_type):
                raise ValueError(_msg("msg_sem_assign_type", actual=value_type, name=sym.name, expected=sym.type))
            return
        if kind == "field":
            parent_type = self.expr_type(target[1])
            field = str(target[2])
            if _known(parent_type):
                path = self.field_path(parent_type, field)
                if path is None:
                    raise ValueError(_msg("msg_sem_no_field", parent=parent_type, field=field))
                found = self.check_field_path(parent_type, path, True)
                if not self.compatible(found, value_type):
                    raise ValueError(_msg("msg_sem_field_assign", actual=value_type, parent=parent_type, field=field, expected=found))
            return
        if kind == "index":
            base_type = self.expr_type(target[1])
            key_type = self.expr_type(target[2])
            if _array_elem(base_type):
                elem = _array_elem(base_type)
                if _known(key_type) and key_type not in INTEGERS:
                    raise ValueError(_msg("msg_sem_array_index"))
                if not self.compatible(elem, value_type):
                    raise ValueError(_msg("msg_sem_array_elem_assign", actual=value_type, base=base_type))
                return
            ktype, vtype = _map_parts(base_type)
            if ktype:
                if not self.compatible(ktype, key_type):
                    raise ValueError(_msg("msg_sem_map_key", expected=ktype, actual=key_type))
                if not self.compatible(vtype, value_type):
                    raise ValueError(_msg("msg_sem_map_value_assign", actual=value_type, expected=vtype))
                return
            if base_type == "string":
                raise ValueError(_msg("msg_sem_string_index_assign"))
            if _known(base_type):
                raise ValueError(_msg("msg_sem_index_assign", type=base_type))
            return
        raise ValueError(_msg("msg_sem_bad_target", kind=kind))

    # expressions ---------------------------------------------------
    def expr_type(self, node: Node) -> str:
        if not isinstance(node, tuple) or not node:
            return ""
        kind = node[0]
        if kind == "match":
            return self.check_match(node[1], node[2], True)
        if kind == "propagate":
            actual_kind = str(node[2])
            inner = self.norm(self.expr_type(node[1]))
            prefix, base = _opt_split(inner)
            if not prefix:
                raise ValueError(_msg("msg_opt_not_optional", kind=actual_kind,
                                      type=inner or "unknown"))
            if not self.ret_type:
                raise ValueError(_msg("msg_opt_propagate", kind=actual_kind))
            current, _current_base = _opt_split(self.ret_type)
            if current != prefix:
                raise ValueError(_msg("msg_opt_kind", actual=prefix,
                                      expected=current or "plain"))
            return base
        if kind == "orblock":
            inner = self.norm(self.expr_type(node[1]))
            prefix, base = _opt_split(inner)
            if not prefix:
                raise ValueError(_msg("msg_opt_not_optional", kind="or",
                                      type=inner or "unknown"))
            fallback = self.norm(self.expr_type(node[2]))
            if not self.compatible(base, fallback):
                raise ValueError(_msg("msg_opt_or_type", expected=base,
                                      actual=fallback or "unknown"))
            return base
        if kind == "orblockx":
            inner = self.norm(self.expr_type(node[1]))
            prefix, base = _opt_split(inner)
            if not prefix:
                raise ValueError(_msg("msg_opt_not_optional", kind="or",
                                      type=inner or "unknown"))
            stmts = node[2]
            self.push()
            self.declare("err", "string", False, self.current_pos, warn=False)
            self.stmts(stmts)
            self.pop()
            if stmts and stmts[-1][0] == "expr":
                fallback = self.norm(self.expr_type(stmts[-1][1]))
                if not self.compatible(base, fallback):
                    raise ValueError(_msg("msg_opt_or_type", expected=base,
                                          actual=fallback or "unknown"))
            return base
        if kind == "int":
            return "int"
        if kind == "bool":
            return "bool"
        if kind == "none":
            return "none"
        if kind == "str":
            return "string"
        if kind == "istr":
            for part in node[1]:
                self.expr_type(part)
            return "string"
        if kind == "float":
            return "f64"
        if kind == "zero":
            return TAG_TYPES.get(int(node[1]), "")
        if kind == "unsafe":
            last_type = ""
            self.unsafe_depth += 1
            try:
                self.push()
                for item in node[1]:
                    self.stmt(item)
                if node[1] and node[1][-1][0] == "expr":
                    # Still inside the block: the value type may itself need
                    # the pointer escape hatch.
                    last_type = self.norm(self.expr_type(node[1][-1][1]))
                self.pop()
            finally:
                self.unsafe_depth -= 1
            return last_type
        if kind == "voidzero":
            return ""
        if kind == "is":
            self.sum_cast_types(node[1], str(node[2]))
            return "bool"
        if kind == "as":
            _stype, variant = self.sum_cast_types(node[1], str(node[2]))
            return variant
        if kind == "zeroopt":
            return "?" + str(node[1])
        if kind == "var":
            name = str(node[1])
            sym = self.lookup(name)
            if sym is not None:
                return sym.type
            if name in self.generics:
                raise ValueError(_msg("msg_sem_fn_needs_targs", name=name))
            sig = self.sigs.get(name)
            if sig is not None:
                if multi_return_types(sig.ret) is not None:
                    raise ValueError(_msg("msg_mret_value", name=name))
                if sig.defaults or sig.variadic:
                    # The adapter has the declared arity; a short call through
                    # the value would read past the argument array.
                    raise ValueError(_msg("msg_default_value", name=name))
                return fn_type_text([ptype for _pname, ptype in sig.params],
                                    sig.ret)
            raise ValueError(_msg("msg_sem_unknown_var", name=name))
        if kind == "enumval":
            enum = self.norm(str(node[1]))
            if enum not in self.enums:
                raise ValueError(_msg("msg_sem_unknown_enum", name=enum))
            return enum
        if kind == "array":
            items = [self.expr_type(x) for x in node[1]]
            if not items:
                return "[]any"
            first = items[0]
            for t in items[1:]:
                if not _compatible(first, t):
                    return "[]any"
            return "[]" + (first or "any")
        if kind == "typedarray":
            ptype, items = str(node[1]), node[2]
            elem = _array_elem(ptype)
            for item in items:
                actual = self.expr_type(item)
                if not self.compatible(elem, actual):
                    raise ValueError(_msg("msg_sem_typed_array_elem",
                                          expected=elem, actual=actual))
            return ptype
        if kind == "fixedarray":
            length, elem, items = int(node[1]), str(node[2]), node[3]
            if items and len(items) != length:
                raise ValueError(_msg("msg_sem_fixed_len", length=length,
                                      elem=elem, actual=len(items)))
            for item in items:
                actual = self.expr_type(item)
                if not self.compatible(elem, actual):
                    raise ValueError(_msg("msg_sem_typed_array_elem",
                                          expected=elem, actual=actual))
            return f"[{length}]{elem}"
        if kind == "map":
            pairs = node[1]
            if not pairs:
                return "map[any]any"
            ktypes = [self.expr_type(k) for k, _v in pairs]
            vtypes = [self.expr_type(v) for _k, v in pairs]
            kt, vt = ktypes[0], vtypes[0]
            for t in ktypes[1:]:
                if not _compatible(kt, t):
                    kt = "any"
            for t in vtypes[1:]:
                if not _compatible(vt, t):
                    vt = "any"
            return f"map[{kt or 'any'}]{vt or 'any'}"
        if kind == "maptyped":
            ptype, pairs = str(node[1]), node[2]
            ktype, vtype = _map_parts(ptype)
            for key, value in pairs:
                actual_key = self.expr_type(key)
                if not self.compatible(ktype, actual_key):
                    raise ValueError(_msg("msg_sem_map_key", expected=ktype,
                                          actual=actual_key or "unknown"))
                actual_value = self.expr_type(value)
                if not self.compatible(vtype, actual_value):
                    raise ValueError(_msg("msg_sem_map_value_assign", expected=vtype,
                                          actual=actual_value or "unknown"))
            return ptype
        if kind == "structlit":
            sid = self.norm(str(node[1]))
            if sid not in self.structs:
                raise ValueError(_msg("msg_sem_unknown_struct", name=sid))
            fields = dict(self.structs[sid])
            seen_fields: set = set()
            for fname, value in node[2]:
                if fname in seen_fields:
                    raise ValueError(_msg("msg_sem_dup_field_init",
                                          struct=sid, field=fname))
                seen_fields.add(fname)
                if fname not in fields:
                    raise ValueError(_msg("msg_sem_no_field", parent=sid, field=fname))
                info = self.field_info(sid, fname)
                if not info.public and info.module != self.current_module:
                    raise ValueError(_msg("msg_sem_private_field",
                                          struct=sid, field=fname,
                                          module=info.module))
                vtype = self.expr_type(value)
                if not self.compatible(fields[fname], vtype):
                    raise ValueError(_msg("msg_sem_field_type",
                                          struct=self.pretty(sid), field=fname,
                                          expected=self.pretty(fields[fname]),
                                          actual=vtype))
            return sid
        if kind == "positionalstructlit":
            sid = self.norm(str(node[1]))
            if sid not in self.structs:
                raise ValueError(_msg("msg_sem_unknown_struct", name=sid))
            fields = self.structs[sid]
            items = node[2]
            if len(items) != len(fields):
                raise ValueError(_msg("msg_sem_struct_arity", struct=sid,
                                      expected=len(fields), actual=len(items)))
            for (fname, ftype), value in zip(fields, items):
                info = self.field_info(sid, fname)
                if not info.public and info.module != self.current_module:
                    raise ValueError(_msg("msg_sem_private_field",
                                          struct=sid, field=fname,
                                          module=info.module))
                vtype = self.expr_type(value)
                if not self.compatible(ftype, vtype):
                    raise ValueError(_msg("msg_sem_field_type",
                                          struct=self.pretty(sid),
                                          field=fname, expected=self.pretty(ftype),
                                          actual=vtype))
            return sid
        if kind == "zeroiface":
            iface = self.norm(str(node[1]))
            if iface not in self.interfaces:
                raise ValueError(_msg("msg_sem_unknown_interface", name=iface))
            return iface
        if kind == "fnzero":
            return "fn()"
        if kind == "lambda":
            params, param_types, rettype, body = node[1], node[2], str(node[3]), node[4]
            for pname, ptype in param_types:
                if not ptype:
                    raise ValueError(_msg("msg_sem_lambda_param", name=pname))
            self.push()
            explicit = node[6] if len(node) > 6 else None
            if explicit is not None:
                captures = []
                seen_caps: set = set()
                for cname in explicit:
                    if cname in seen_caps:
                        continue
                    seen_caps.add(cname)
                    sym = self.lookup(cname)
                    if sym is None:
                        raise ValueError(_msg("msg_sem_capture_unknown",
                                              name=cname))
                    captures.append((cname, sym.type))
            else:
                captures = lambda_captures(body, [str(p) for p in params],
                                           self.lookup)
            for cname, ctype in captures:
                self.declare(cname, self.norm(ctype), False, self.current_pos,
                             warn=False)
            for pname, ptype in param_types:
                self.declare(str(pname), self.norm(ptype), False,
                             self.current_pos, warn=False)
            if explicit is not None:
                free = lambda_captures(body, [str(p) for p in params], self.lookup)
                for fname, _ftype in free:
                    if fname not in explicit:
                        raise ValueError(_msg("msg_sem_capture_missing",
                                              name=fname))
            previous = self.ret_type
            self.ret_type = self.norm(rettype)
            self.stmts(body)
            self.require_return(body, self.ret_type)
            self.ret_type = previous
            self.pop()
            node[5][:] = captures
            return fn_type_text([self.norm(t) for _p, t in param_types],
                                self.norm(rettype))
        if kind == "bin":
            op = str(node[1])
            left = self.norm(self.expr_type(node[2]))
            right = self.norm(self.expr_type(node[3]))
            if left == "none" or right == "none":
                if op not in ("==", "!="):
                    raise ValueError(_msg("msg_opt_none_cmp"))
                other = right if left == "none" else left
                if _opt_split(other)[0] != "?":
                    raise ValueError(_msg("msg_opt_none_cmp"))
                return "bool"
            if left in self.enums or right in self.enums:
                if left != right:
                    raise ValueError(_msg("msg_sem_enum_op", op=op, enum=left or right))
                if op in ("==", "!=", "<", "<=", ">", ">="):
                    return "bool"
                raise ValueError(_msg("msg_sem_enum_op", op=op, enum=left))
            if (left in self.structs or right in self.structs) and op in (
                    "==", "!=", "<", "<=", ">", ">="):
                raise ValueError(_msg("msg_sem_struct_cmp", op=op,
                                      type=left if left in self.structs else right))
            if op in ("&&", "||"):
                for t in (left, right):
                    if _known(t) and t != "bool":
                        raise ValueError(_msg("msg_sem_bool_operands", op=op, type=t))
                return "bool"
            if op in ("==", "!=", "<", "<=", ">", ">="):
                return "bool"
            if op == "<<" and _array_elem(left):
                if fixed_array_parts(left) is not None:
                    raise ValueError(_msg("msg_sem_fixed_append", type=left))
                root = self.root_name(node[2])
                sym = self.lookup(root) if root is not None else None
                if root is None or sym is None or not sym.mutable:
                    raise ValueError(_msg("msg_sem_array_append_mut"))
                if not self.compatible(_array_elem(left), right):
                    raise ValueError(_msg("msg_sem_array_append_elem"))
                return ""
            if op in ("<<", ">>"):
                if _known(left) and _known(right):
                    if left in FLOATS or right in FLOATS or left not in INTEGERS or right not in INTEGERS:
                        raise ValueError(_msg("msg_sem_shift_type", left=left, right=right))
                return "int"
            if op == "+" and (left == "string" or right == "string"):
                return "string"
            return _numeric_result(left, right)
        if kind == "un":
            op = str(node[1])
            operand = self.expr_type(node[2])
            if op == "!":
                if _known(operand) and operand != "bool":
                    raise ValueError(_msg("msg_sem_not_bool", type=operand))
                return "bool"
            if _known(operand) and operand not in NUMERIC:
                raise ValueError(_msg("msg_sem_unary_numeric", type=operand))
            return operand or "int"
        if kind == "len":
            t = self.expr_type(node[1])
            if _known(t) and not (t == "string" or _array_elem(t) or _map_parts(t) != ("", "")):
                raise ValueError(_msg("msg_sem_len_type", type=t))
            return "int"
        if kind == "index":
            base = self.expr_type(node[1])
            key = self.expr_type(node[2])
            if _array_elem(base):
                if _known(key) and key not in INTEGERS:
                    raise ValueError(_msg("msg_sem_array_index"))
                return _array_elem(base)
            if _map_parts(base) != ("", ""):
                ktype, vtype = _map_parts(base)
                if not self.compatible(ktype, key):
                    raise ValueError(_msg("msg_sem_map_key", expected=ktype, actual=key))
                return vtype
            if base == "string":
                if _known(key) and key not in INTEGERS:
                    raise ValueError(_msg("msg_sem_string_index"))
                return "string"
            if _known(base):
                raise ValueError(_msg("msg_sem_bad_index", type=base))
            return ""
        if kind == "slice":
            base = self.expr_type(node[1])
            for bound in (node[2], node[3]):
                bt = self.expr_type(bound)
                if _known(bt) and bt not in INTEGERS:
                    raise ValueError(_msg("msg_sem_slice_bounds"))
            if _array_elem(base):
                if fixed_array_parts(base) is not None:
                    return "[]" + _array_elem(base)
                return base
            if base == "string":
                return base
            if _known(base):
                raise ValueError(_msg("msg_sem_bad_slice", type=base))
            return ""
        if kind == "in":
            needle = self.expr_type(node[1])
            container = self.expr_type(node[2])
            if _array_elem(container):
                if not _compatible(_array_elem(container), needle):
                    raise ValueError(_msg("msg_sem_in_elem"))
            elif _map_parts(container) != ("", ""):
                if not self.compatible(_map_parts(container)[0], needle):
                    raise ValueError(_msg("msg_sem_in_key"))
            elif container == "string":
                if _known(needle) and needle != "string":
                    raise ValueError(_msg("msg_sem_in_string"))
            elif _known(container):
                raise ValueError(_msg("msg_sem_in_type", type=container))
            return "bool"
        if kind == "field":
            parent = self.norm(self.expr_type(node[1]))
            field = str(node[2])
            if not _known(parent):
                return ""
            path = self.field_path(parent, field)
            if path is None:
                mpath, method = self.method_path(parent, field)
                if method is not None:
                    if mpath:
                        self.check_field_path(parent, mpath, False)
                    if (method.module and method.module != self.current_module
                            and not method.public):
                        raise ValueError(_msg("msg_sem_private_method",
                                              struct=method.struct, name=field,
                                              module=method.module))
                    if method.mutable:
                        raise ValueError(_msg("msg_sem_method_value_mut",
                                              name=field))
                    if method.pointer:
                        root = self.root_name(node[1])
                        sym = self.lookup(root) if root is not None else None
                        if root is None or sym is None or not sym.mutable:
                            raise ValueError(_msg("msg_sem_method_value_ptr",
                                                  name=field))
                        if mpath:
                            self.check_field_path(parent, mpath, True)
                    return "fn"
                raise ValueError(_msg("msg_sem_no_field", parent=parent, field=field))
            return self.check_field_path(parent, path, False)
        if kind == "push":
            base = self.expr_type(node[1])
            value = self.expr_type(node[2])
            if base in self.structs and (base, "push") in self.methods:
                method = self.methods[(base, "push")]
                self.check_method_args(base, "push", method, [node[2]])
                return self.norm(method.ret)
            if fixed_array_parts(base) is not None:
                raise ValueError(_msg("msg_sem_fixed_append", type=base))
            if not base.startswith("[]"):
                if _known(base):
                    raise ValueError(_msg("msg_sem_push_type", type=base))
                return ""
            if not self.compatible(_array_elem(base), value):
                raise ValueError(_msg("msg_sem_push_elem"))
            return ""
        if kind == "methodcall":
            receiver, name, args = node[1], str(node[2]), node[3]
            type_name = str(receiver[1]) if receiver[0] == "var" else ""
            if name == "new" and type_name in self.structs:
                method = self.methods.get((type_name, name))
                if method is not None:
                    self.check_method_args(type_name, name, method, args)
                    return self.norm(method.ret)
                if args:
                    raise ValueError(_msg("msg_sem_method_arity", struct=type_name,
                                          name=name, arity=0, actual=len(args)))
                return type_name
            rtype = self.norm(self.expr_type(receiver))
            if not _known(rtype):
                for arg in args:
                    self.expr_type(arg)
                return ""
            if rtype in self.interfaces:
                want = interface_method(self.interfaces[rtype], name)
                if want is None:
                    raise ValueError(_msg("msg_sem_interface_method",
                                          interface=rtype, name=name))
                if len(args) != len(want.params):
                    raise ValueError(_msg("msg_sem_method_arity", struct=rtype,
                                          name=name, arity=len(want.params),
                                          actual=len(args)))
                for (pname, ptype), arg in zip(want.param_types, args):
                    atype = self.expr_type(arg)
                    if not self.compatible(self.norm(ptype), atype):
                        raise ValueError(_msg("msg_sem_method_arg", struct=rtype,
                                              name=name, param=pname,
                                              expected=self.norm(ptype),
                                              actual=atype))
                return self.norm(want.ret)
            if rtype in self.enums:
                if name != "str":
                    raise ValueError(_msg("msg_sem_enum_method", enum=rtype, name=name))
                if args:
                    raise ValueError(_msg("msg_sem_method_arity", struct=rtype,
                                          name=name, arity=0, actual=len(args)))
                return "string"
            if rtype == "string":
                spec = STRING_METHODS.get(name)
                if spec is None:
                    raise ValueError(_msg("msg_sem_string_method", name=name))
                arity, ret, expected = spec
                if len(args) != arity:
                    raise ValueError(_msg("msg_sem_string_arity", name=name,
                                          arity=arity, actual=len(args)))
                for arg, want in zip(args, expected):
                    actual = self.expr_type(arg)
                    if not self.compatible(want, actual):
                        raise ValueError(_msg("msg_sem_string_arg", name=name,
                                              expected=want, actual=actual))
                return ret
            if _array_elem(rtype):
                elem = _array_elem(rtype)
                if name in ("sort", "sorted"):
                    if args:
                        raise ValueError(_msg("msg_sem_method_arity", struct=rtype,
                                              name=name, arity=0, actual=len(args)))
                    if not _known(elem) or not (elem in NUMERIC or elem == "string" or elem == "bool"):
                        raise ValueError(_msg("msg_sem_sort_type", type=elem))
                    if name == "sort":
                        root = self.root_name(receiver)
                        sym = self.lookup(root) if root is not None else None
                        if root is None or sym is None or not sym.mutable:
                            raise ValueError(_msg("msg_sem_sort_mut"))
                        return ""
                    return "[]" + elem
                raise ValueError(_msg("msg_sem_array_method", name=name))
            if _map_parts(rtype) != ("", ""):
                ktype, vtype = _map_parts(rtype)
                if name == "delete":
                    if len(args) != 1:
                        raise ValueError(_msg("msg_sem_map_arity", name=name,
                                              arity=1, actual=len(args)))
                    root = self.root_name(receiver)
                    sym = self.lookup(root) if root is not None else None
                    if root is None or sym is None or not sym.mutable:
                        raise ValueError(_msg("msg_sem_map_delete_mut"))
                    key = self.expr_type(args[0])
                    if not self.compatible(ktype, key):
                        raise ValueError(_msg("msg_sem_map_key", expected=ktype, actual=key))
                    return ""
                if name in ("keys", "values"):
                    if args:
                        raise ValueError(_msg("msg_sem_map_arity", name=name,
                                              arity=0, actual=len(args)))
                    return f"[]{ktype if name == 'keys' else vtype}"
                raise ValueError(_msg("msg_sem_map_method", name=name))
            if rtype not in self.structs:
                raise ValueError(_msg("msg_sem_bad_receiver", name=name, type=rtype))
            method = self.methods.get((rtype, name))
            path: List[str] = []
            if method is None:
                path, method = self.method_path(rtype, name)
            if method is not None:
                if path:
                    self.check_field_path(rtype, path, False)
                if (method.module and method.module != self.current_module
                        and not method.public):
                    raise ValueError(_msg("msg_sem_private_method",
                                          struct=method.struct, name=name,
                                          module=method.module))
                if method.mutable or method.pointer:
                    self.require_mutable_receiver(receiver, rtype, name, path)
                self.check_method_args(method.struct, name, method, args)
                return self.norm(method.ret)
            if name in AUTO_STRUCT_METHODS:
                if name == "del":
                    self.require_mutable_receiver(receiver, rtype, name)
                if args:
                    raise ValueError(_msg("msg_sem_method_arity", struct=rtype,
                                          name=name, arity=0, actual=len(args)))
                if name == "str":
                    return "string"
                if name == "new":
                    return rtype
                return ""
            # `h.f(x)` where `f` is a struct field of function type.
            path = self.field_path(rtype, name)
            if path is not None:
                ftype = self.norm(self.check_field_path(rtype, path, False))
                parts = fn_type_parts(ftype)
                if parts is not None:
                    params, ret = parts
                    if len(args) != len(params):
                        raise ValueError(_msg("msg_sem_fn_arity", name=name,
                                              arity=len(params),
                                              actual=len(args)))
                    for index, (want, arg) in enumerate(zip(params, args)):
                        actual = self.expr_type(arg)
                        if not self.compatible(want, actual):
                            raise ValueError(_msg("msg_sem_fn_arg", name=name,
                                                  index=index + 1,
                                                  expected=want,
                                                  actual=actual or "unknown"))
                    return ret
            raise ValueError(_msg("msg_sem_unknown_method", struct=rtype, name=name))
        if kind == "call":
            if isinstance(node[1], (list, tuple)):
                return self.call_value_type(node[1], node[2])
            name = str(node[1])
            sig = self.sigs.get(name)
            if sig is not None and multi_return_types(sig.ret) is not None:
                raise ValueError(_msg("msg_mret_context"))
            return self.call_type(name, node[2])
        if kind == "gcall":
            name = str(node[1])
            gen = self.generics.get(name)
            if gen is None:
                raise ValueError(_msg("msg_generic_not_fn", name=name))
            return self.call_generic(gen, node[3], [str(t) for t in node[2]])
        # Unknown expression nodes are left to the C generator.
        return ""

    def multi_call_types(self, expr: Node) -> Optional[List[str]]:
        """Member types when `expr` calls a multi-return function, else None."""
        if not isinstance(expr, tuple) or expr[0] != "call":
            return None
        if not isinstance(expr[1], str):
            return None
        sig = self.sigs.get(expr[1])
        if sig is None:
            return None
        return multi_return_types(sig.ret)

    def sum_cast_types(self, operand: Node, target: str) -> Tuple[str, str]:
        """Validate `x is T` / `x as T` and return (sum type, member type)."""
        stype = self.norm(self.expr_type(operand))
        variant = self.norm(target)
        if stype not in self.sum_types:
            raise ValueError(_msg("msg_sum_not_sum", type=stype or "unknown"))
        if variant not in self.sum_types[stype]:
            raise ValueError(_msg("msg_sum_not_variant", type=stype, variant=variant))
        return stype, variant

    def call_value_type(self, callee: Node, args: list) -> str:
        """Type of `f(args)` where `f` is an arbitrary expression of fn type."""
        ctype = self.norm(self.expr_type(callee))
        parts = fn_type_parts(ctype)
        if parts is None:
            raise ValueError(_msg("msg_sem_not_callable", type=ctype or "unknown"))
        params, ret = parts
        if len(args) != len(params):
            raise ValueError(_msg("msg_sem_fn_arity", name="<value>",
                                  arity=len(params), actual=len(args)))
        for index, (want, arg) in enumerate(zip(params, args)):
            actual = self.expr_type(arg)
            if not self.compatible(want, actual):
                raise ValueError(_msg("msg_sem_fn_arg", name="<value>",
                                      index=index + 1, expected=want,
                                      actual=actual or "unknown"))
        return ret

    def call_type(self, name: str, args: list) -> str:
        if self.in_const and name not in (
            "str", "string", "int", "bool", "i8", "i16", "i32", "i64",
            "u8", "u16", "u32", "u64", "f32", "f64", "byte", "rune",
        ):
            raise ValueError(_msg("msg_const_call", name=self.in_const, fn=name))
        builtins: Dict[str, Tuple[int, str]] = {
            "println": (-1, "void"), "print": (-1, "void"), "eprintln": (-1, "void"),
            "str": (1, "string"), "string": (1, "string"),
            "int": (1, "int"), "bool": (1, "bool"),
            "i8": (1, "i8"), "i16": (1, "i16"), "i32": (1, "i32"), "i64": (1, "i64"),
            "u8": (1, "u8"), "u16": (1, "u16"), "u32": (1, "u32"), "u64": (1, "u64"),
            "f32": (1, "f32"), "f64": (1, "f64"),
            "exit": (1, "void"), "argc": (0, "int"), "arg": (1, "string"),
            "chr": (1, "string"), "read_file": (1, "string"),
            "error": (1, "error"),
            "write_file": (2, "void"), "append_file": (2, "void"), "sdump": (1, "void"),
            "panic": (1, "void"),
        }
        if name in builtins:
            arity, ret = builtins[name]
            if arity >= 0 and len(args) != arity:
                raise ValueError(_msg("msg_sem_arity", name=name, arity=arity, actual=len(args)))
            for arg in args:
                atype = self.expr_type(arg)
                if name == "error" and not self.compatible("string", atype):
                    raise ValueError(_msg("msg_sem_arg_type", name="error",
                                          expected="string", actual=atype))
                if atype == "voidptr" and name in INTEGERS and not self.unsafe_depth:
                    # Reading a pointer as a number is an escape hatch.
                    raise ValueError(_msg("msg_unsafe_ptr", name=name))
            return ret
        if name == "voidptr":
            # Pointer conversion: only inside `unsafe { }` and only from an
            # integer or another pointer.
            if len(args) != 1:
                raise ValueError(_msg("msg_sem_arity", name=name, arity=1, actual=len(args)))
            actual = self.norm(self.expr_type(args[0]))
            if not self.unsafe_depth:
                raise ValueError(_msg("msg_unsafe_ptr", name=name))
            if _known(actual) and actual != "voidptr" and actual not in NUMERIC:
                raise ValueError(_msg("msg_unsafe_operand", name=name, type=actual))
            return "voidptr"
        wanted = self.norm(name)
        if wanted in self.sum_types:
            if len(args) != 1:
                raise ValueError(_msg("msg_sum_arity", type=wanted))
            actual = self.norm(self.expr_type(args[0]))
            if actual not in self.sum_types[wanted]:
                raise ValueError(_msg("msg_sum_ctor", type=wanted,
                                      variant=actual or "unknown"))
            return wanted
        sym = self.lookup(name)
        if sym is not None and sym.type == "fn" and sym.fn_method is not None:
            rtype, method_name = sym.fn_method
            method = self.methods[(rtype, method_name)]
            self.check_method_args(rtype, method_name, method, args)
            return self.norm(method.ret)
        if sym is not None and is_fn_type(self.norm(sym.type)):
            params, ret = fn_type_parts(self.norm(sym.type))
            if len(args) != len(params):
                raise ValueError(_msg("msg_sem_fn_arity", name=name,
                                      arity=len(params), actual=len(args)))
            for index, (want, arg) in enumerate(zip(params, args)):
                actual = self.expr_type(arg)
                if not self.compatible(want, actual):
                    raise ValueError(_msg("msg_sem_fn_arg", name=name,
                                          index=index + 1, expected=want,
                                          actual=actual or "unknown"))
            return ret
        if sym is not None and sym.type:
            # A local value that exists but is not of a callable type.
            raise ValueError(_msg("msg_sem_not_callable", type=self.norm(sym.type)))
        gen = self.generics.get(name)
        if gen is not None:
            return self.call_generic(gen, args)
        sig = self.sigs.get(name)
        if sig is None:
            raise ValueError(_msg("msg_sem_unknown_fn", name=name))
        checks = self.check_arg_list(sig.params, sig.defaults, sig.variadic,
                                     args, ("fn", name))
        for pname, ptype, arg in checks:
            atype = self.expr_type(arg)
            if not self.compatible(ptype, atype):
                raise ValueError(_msg("msg_sem_arg_type", name=pname, expected=ptype, actual=atype))
        return sig.ret


def check_program(
    funcs: Dict[str, Tuple[List[str], list]],
    structs: Dict[str, List[Tuple[str, str]]],
    param_types: Optional[Dict[str, List[Tuple[str, str]]]] = None,
    ret_types: Optional[Dict[str, str]] = None,
    methods: Optional[Dict[Tuple[str, str], MethodDecl]] = None,
    const_exprs: Optional[Dict[str, list]] = None,
    type_aliases: Optional[Dict[str, str]] = None,
    enums: Optional[Dict[str, List[Tuple[str, int]]]] = None,
    spans: Optional[Dict[int, Tuple[str, int]]] = None,
    sources: Optional[Dict[str, str]] = None,
    func_spans: Optional[Dict[str, Tuple[str, int]]] = None,
    method_spans: Optional[Dict[Tuple[str, str], Tuple[str, int]]] = None,
    decl_spans: Optional[Dict[Tuple[str, str], Tuple[str, int]]] = None,
    imports: Optional[List[Tuple[str, str, Tuple[str, int]]]] = None,
    used_imports: Optional[set] = None,
    interfaces: Optional[Dict[str, object]] = None,
    field_meta: Optional[Dict[Tuple[str, str], FieldMeta]] = None,
    sum_types: Optional[Dict[str, List[str]]] = None,
    generic_funcs: Optional[Dict[str, GenericFunc]] = None,
    generic_structs: Optional[Dict[str, GenericStruct]] = None,
    generic_methods: Optional[Dict[Tuple[str, str], MethodDecl]] = None,
    func_defaults: Optional[Dict[str, Dict[int, list]]] = None,
    func_variadic: Optional[Dict[str, bool]] = None,
) -> Tuple[Dict[str, str], List[Tuple[Optional[Tuple[str, int]], str]]]:
    analyzer = Analyzer(funcs, structs, param_types, ret_types, methods,
                        const_exprs, type_aliases, enums,
                        spans, sources, func_spans, method_spans, decl_spans,
                        imports, used_imports, interfaces, field_meta,
                        sum_types, generic_funcs, generic_structs,
                        generic_methods, func_defaults, func_variadic)
    analyzer.check()
    return analyzer.const_types, analyzer.warnings
