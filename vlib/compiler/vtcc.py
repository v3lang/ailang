#!/usr/bin/env python3
"""Experimental TCC/C backend for the vlang V subset.

This backend consumes the shared front end from `front.py` and emits a single
self-contained C file.  It is intentionally separate from the legacy freestanding
GAS backend: the C backend is the first step toward the hosted runtime described
in `roadmap.md`, where libc and C libraries (SQLite/TLS) become available.

Usage:
    python vtcc.py file.v                 # emit C to stdout
    python vtcc.py file.v -o out.c        # write C to a file
    python vtcc.py file.v --check         # parse only

The generated C is C99 and uses only the standard C library, so it can be
compiled with TinyCC (tcc), gcc, or clang.
"""

from __future__ import annotations

import os
import shutil
import sys
from pathlib import Path
from typing import Dict, List, Optional, Tuple

from front import (TYPE_SLOTS, TYPE_TAGS, FieldMeta, GenericFunc, GenericStruct,
                   GenericStructInstances, InterfaceDecl,
                   InterfaceMethod, MethodDecl,
                   Parser, array_elem_type, fixed_array_parts, fn_type_parts,
                   fn_type_pretty, fn_type_text, format_diagnostic, format_position, is_fn_type,
                   lex, mangle_instance, msg, multi_return_types,
                   resolve_type, split_map_type, unify_type)
import sem
import viropt
import modules
import rt_trim
import vcache

# Value tags are shared with the interpreter/AOT backend.
T_INT = 0
T_STR = 1
T_BOOL = 2
T_ARR = 3
T_MAP = 4
T_OPT = 5
T_ERR = 6
T_F32 = 18
T_F64 = 19
T_FN = 20
T_OBJ = 100
T_ENUM_BASE = 200
T_VOID = -1
# Tag used for sum types: the value keeps the tag of its current member, so
# `v_cast` passes it through unchanged.
T_ANYSUM = -2

# Tags that are stored as an integer payload.
INT_TAGS = {0, 10, 11, 12, 13, 14, 15, 16, 17}

FUNCS_C = Path(__file__).resolve().with_name("crt") / "funcs.c"
MESSAGES_H = FUNCS_C.with_name("messages.h")


class CGen:
    def __init__(self, funcs: Dict[str, Tuple[List[str], list]],
                 structs: Dict[str, List[Tuple[str, str]]],
                 source_path: str = "",
                 methods: Optional[Dict[Tuple[str, str], MethodDecl]] = None,
                 param_types: Optional[Dict[str, List[Tuple[str, str]]]] = None,
                 ret_types: Optional[Dict[str, str]] = None,
                 const_exprs: Optional[Dict[str, list]] = None,
                 const_types: Optional[Dict[str, str]] = None,
                 type_aliases: Optional[Dict[str, str]] = None,
                 enums: Optional[Dict[str, List[Tuple[str, int]]]] = None,
                 interfaces: Optional[Dict[str, object]] = None,
                 field_meta: Optional[Dict[Tuple[str, str], FieldMeta]] = None,
                 includes: Optional[List[str]] = None,
                 sum_types: Optional[Dict[str, List[str]]] = None,
                 generics: Optional[Dict[str, GenericFunc]] = None,
                 generic_structs: Optional[Dict[str, GenericStruct]] = None,
                 generic_methods: Optional[Dict[Tuple[str, str], MethodDecl]] = None,
                 func_defaults: Optional[Dict[str, Dict[int, list]]] = None,
                 func_variadic: Optional[Dict[str, bool]] = None) -> None:
        self.funcs = funcs
        self.func_defaults = func_defaults or {}
        self.func_variadic = func_variadic or {}
        self.generics = generics or {}
        self.generic_structs = generic_structs or {}
        self.generic_methods = generic_methods or {}
        self.struct_instances = GenericStructInstances(
            self.generic_structs, structs, field_meta, methods,
            self.generic_methods)
        self.includes = list(includes or [])
        self.aliases = type_aliases or {}
        self.prescan_types(funcs, methods)
        self.enums = enums or {}
        self.interfaces = interfaces or {}
        self.field_meta = field_meta
        self.enum_ids = {name: i for i, name in enumerate(sorted(self.enums))}
        self.sum_types: Dict[str, List[str]] = {
            name: [self.norm(variant) for variant in variants]
            for name, variants in (sum_types or {}).items()
        }
        # Declaration order, not sorted order: the emitted C must be
        # byte-stable and the self-hosted generator walks its own list.
        self.sum_ids = {name: i for i, name in enumerate(self.sum_types)}
        self.const_exprs = const_exprs or {}
        self.const_types = {name: self.norm(t)
                            for name, t in (const_types or {}).items()}
        self.struct_defs = {
            name: [(fname, self.norm(ftype)) for fname, ftype in fields]
            for name, fields in list(structs.items())
        }
        self.source_path = source_path
        self.methods = methods or {}
        self.func_param_types = {
            name: [(pname, self.norm(ptype)) for pname, ptype in params]
            for name, params in (param_types or {}).items()
        }
        self.func_returns = {name: self.norm(t) for name, t in (ret_types or {}).items()}
        # Declaration order, not set order: the emitted C must be byte-stable.
        self.auto_str = [name for name in structs]
        self.auto_del = [name for name in structs if (name, "del") not in self.methods]
        self.struct_ids = {name: i for i, name in enumerate(structs)}
        self.out: List[str] = []
        self.indent = 0
        self.scopes: List[Dict[str, bool]] = [{}]
        self.narrowed_scopes: List[Dict[str, str]] = [{}]
        self.var_types: Dict[str, str] = dict(self.const_types)
        self.fn_methods: List[Dict[str, Tuple[str, str]]] = [{}]
        self.loop_stack: List[Tuple[str, str]] = []
        self.uid = 0
        self.seq_id = 0
        self.no_hoist = 0
        self.label_id = 0
        self.current_ret = ""
        self.current_str_type = ""
        # Name of the function or method whose body is being emitted; `panic`
        # bakes it into the call so the runtime can say where it blew up.
        self.current_fn = ""
        self.func_defers: List[list] = []
        self.lambda_defs: List[str] = []
        self.lambda_seq = 0
        self.fn_refs: set = set()

    def norm(self, t: str) -> str:
        return self.struct_instances.resolve(resolve_type(t, self.aliases))

    def prescan_types(self, funcs: Dict[str, Tuple[List[str], list]],
                      methods: Optional[Dict[Tuple[str, str], MethodDecl]]) -> None:
        """Resolve every type annotation before struct definitions are emitted."""
        for _params, body in list(funcs.values()):
            self.walk_type_slots(body)
        for method in list((methods or {}).values()):
            for _pname, ptype in method.param_types:
                self.norm(ptype)
            self.norm(method.ret)
            self.walk_type_slots(method.body)

    def walk_type_slots(self, node: object) -> None:
        if isinstance(node, list):
            if node and node[0] == "lambda":
                for _pname, ptype in node[2]:
                    self.norm(str(ptype))
                self.norm(str(node[3]))
                self.walk_type_slots(node[4])
                return
            for item in node:
                self.walk_type_slots(item)
            return
        if not isinstance(node, tuple) or not node:
            return
        slots = TYPE_SLOTS.get(str(node[0]), ())
        for index in range(1, len(node)):
            value = node[index]
            if index in slots:
                if isinstance(value, str):
                    self.norm(value)
                    continue
                if isinstance(value, list):
                    for item in value:
                        if isinstance(item, str):
                            self.norm(item)
                        else:
                            self.walk_type_slots(item)
                    continue
            self.walk_type_slots(value)

    # ---------------------------------------------------------------- utils
    def emit(self, line: str = "") -> None:
        if line:
            self.out.append("    " * self.indent + line)
        else:
            self.out.append("")

    def label(self, prefix: str) -> str:
        self.label_id += 1
        return f"{prefix}_{self.label_id}"

    def err(self, text: str) -> None:
        raise ValueError(text)

    def c_name(self, name: str) -> str:
        return "v_" + name.replace(".", "__")

    def c_field(self, name: str) -> str:
        return "f_" + name

    def field_info(self, parent: str, field: str) -> FieldMeta:
        if self.field_meta is None:
            return FieldMeta(public=True, mutable=True, module="")
        return self.field_meta.get((parent, field), FieldMeta())

    def field_path(self, parent: str, field: str,
                   seen: Optional[set] = None) -> Optional[List[str]]:
        fields = self.struct_defs.get(parent, [])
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
            if info.embed and ftype in self.struct_defs:
                sub = self.field_path(ftype, field, seen.copy())
                if sub is not None:
                    matches.append([fname] + sub)
        if len(matches) > 1:
            self.err(msg("msg_sem_ambiguous_field",
                         struct=parent, field=field))
        return matches[0] if matches else None

    def field_type(self, parent: str, path: List[str]) -> str:
        cur = parent
        ftype = ""
        for fname in path:
            ftype = dict(self.struct_defs.get(cur, [])).get(fname, "")
            if not ftype:
                self.err(msg("msg_sem_no_field", parent=cur, field=fname))
            cur = ftype
        return ftype

    def field_get_path(self, base: str, parent: str, path: List[str]) -> str:
        cur = base
        cur_type = parent
        for fname in path:
            ftype = dict(self.struct_defs.get(cur_type, [])).get(fname, "")
            if not ftype:
                self.err(msg("msg_sem_no_field", parent=cur_type, field=fname))
            sid = self.struct_ids[cur_type]
            cur = (f"v_cast(((S_{sid} *)({cur}).u.p)->{self.c_field(fname)}, "
                   f"{self.field_tag(ftype)})")
            cur_type = ftype
        return cur

    def field_lvalue(self, base: str, parent: str, path: List[str]) -> str:
        cur_type = parent
        ptr = f"((S_{self.struct_ids[cur_type]} *)({base}).u.p)"
        for idx, fname in enumerate(path):
            ftype = dict(self.struct_defs.get(cur_type, [])).get(fname, "")
            if not ftype:
                self.err(msg("msg_sem_no_field", parent=cur_type, field=fname))
            if idx == len(path) - 1:
                return f"{ptr}->{self.c_field(fname)}"
            ptr = (f"((S_{self.struct_ids.get(ftype, 0)} *)"
                   f"({ptr}->{self.c_field(fname)}).u.p)")
            cur_type = ftype
        self.err(msg("msg_sem_bad_target", kind="field"))
        return ""

    def method_path(self, parent: str, name: str,
                    seen: Optional[set] = None) -> Tuple[List[str], Optional[MethodDecl]]:
        direct = self.methods.get((parent, name))
        if direct is not None:
            return [], direct
        if seen is None:
            seen = set()
        if parent in seen:
            return [], None
        seen.add(parent)
        matches: List[Tuple[List[str], MethodDecl]] = []
        for fname, ftype in self.struct_defs.get(parent, []):
            info = self.field_info(parent, fname)
            if info.embed and ftype in self.struct_defs:
                path, method = self.method_path(ftype, name, seen.copy())
                if method is not None:
                    matches.append(([fname] + path, method))
        if len(matches) > 1:
            self.err(msg("msg_sem_ambiguous_method",
                         struct=parent, name=name))
        return matches[0] if matches else ([], None)

    def c_func(self, name: str) -> str:
        return "fn_" + name.replace(".", "__")

    def c_fnv(self, name: str) -> str:
        """Adapter with the uniform `(recv, args, argc)` function-value ABI."""
        return "v_fnv_" + name.replace(".", "__")

    def push_scope(self) -> None:
        self.scopes.append({})
        self.narrowed_scopes.append({})
        self.fn_methods.append({})

    def pop_scope(self) -> None:
        self.scopes.pop()
        self.narrowed_scopes.pop()
        self.fn_methods.pop()

    def narrowed_type(self, name: str) -> str:
        for scope in reversed(self.narrowed_scopes):
            if name in scope:
                return scope[name][0]
        return ""

    def narrowed_expr(self, name: str) -> str:
        for scope in reversed(self.narrowed_scopes):
            if name in scope:
                return scope[name][1]
        return ""

    def lookup_fn_method(self, name: str) -> Optional[Tuple[str, str]]:
        for scope in reversed(self.fn_methods):
            if name in scope:
                return scope[name]
        return None

    def declare(self, name: str, mutable: bool, stype: str = "") -> None:
        if name in self.scopes[-1]:
            self.err(msg("msg_syntax") + msg("colon") + msg("msg_c_dup_var", name=name))
        self.scopes[-1][name] = mutable
        if stype:
            self.var_types[name] = stype

    def lookup(self, name: str) -> bool:
        for s in reversed(self.scopes):
            if name in s:
                return s[name]
        if name in self.const_exprs:
            return False
        self.err(msg("msg_c_unknown_var", name=name))
        return False

    def has_var(self, name: str) -> bool:
        return any(name in s for s in self.scopes)

    def field_tag(self, ftype: str) -> int:
        ftype = self.norm(ftype)
        if ftype in self.sum_types:
            # A sum type is stored as the value of whichever member it holds,
            # so the tag is carried through untouched by v_cast.
            return T_ANYSUM
        if ftype.startswith("?") or ftype.startswith("!"):
            return T_OPT
        if ftype.startswith("[]") or fixed_array_parts(ftype) is not None:
            return T_ARR
        if ftype.startswith("map["):
            return T_MAP
        if is_fn_type(ftype):
            return T_FN
        if ftype in TYPE_TAGS:
            return TYPE_TAGS[ftype]
        if ftype in self.enum_ids:
            return T_ENUM_BASE + self.enum_ids[ftype]
        if ftype not in self.struct_ids:
            self.err(msg("msg_aot_fieldtype", type=ftype))
        return T_OBJ + self.struct_ids[ftype]

    def zero_for(self, ftype: str) -> str:
        ftype = self.norm(ftype)
        if ftype in self.sum_types:
            return "v_void()"
        if ftype.startswith("?") or ftype.startswith("!"):
            return 'v_opt_err(v_str(""))'
        fixed = fixed_array_parts(ftype)
        if fixed is not None:
            length, elem = fixed
            if fixed_array_parts(elem) is not None:
                inner = self.zero_for(elem)
                return f"v_arr_make({length}, {', '.join([inner] * length)})"
            return f"v_arr_fixed({length}, {self.field_tag(elem)})"
        if is_fn_type(ftype):
            return "v_fn_zero()"
        return f"v_zero({self.field_tag(ftype)})"

    def generic_target(self, name: str, targs: Optional[List[str]],
                       args: list) -> str:
        """Mangled instance name for one generic call.

        The semantic checker already resolved and registered the instance; this
        repeats the same unification on the same AST so both sides agree on the
        mangled symbol.
        """
        gen = self.generics.get(name)
        if gen is None:
            self.err(msg("msg_generic_not_fn", name=name))
        binds: Dict[str, str] = {}
        if targs is not None:
            for tparam, targ in zip(gen.tparams, targs):
                binds[tparam] = self.norm(targ)
        elif len(args) == len(gen.param_types):
            for (_pname, ptype), arg in zip(gen.param_types, args):
                unify_type(self.norm(ptype), self.norm(self.type_of(arg)),
                           gen.tparams, binds)
        for tparam in gen.tparams:
            if tparam not in binds:
                self.err(msg("msg_generic_infer", name=tparam, fn=name))
        mangled = mangle_instance(name, [binds[t] for t in gen.tparams])
        if mangled not in self.func_returns:
            self.err(msg("msg_sem_unknown_fn", name=mangled))
        return mangled

    def type_of(self, node: list) -> str:
        kind = node[0]
        if kind == "propagate":
            inner = self.type_of(node[1])
            return inner[1:] if inner[:1] in ("?", "!") else ""
        if kind == "orblock":
            inner = self.type_of(node[1])
            return inner[1:] if inner[:1] in ("?", "!") else ""
        if kind == "str":
            return "string"
        if kind == "istr":
            return "string"
        if kind == "int":
            return "int"
        if kind == "bool":
            return "bool"
        if kind == "none":
            return "none"
        if kind == "float":
            return "f64"
        if kind == "var":
            name = str(node[1])
            narrowed = self.narrowed_type(name)
            if narrowed:
                return narrowed
            own = self.var_types.get(name, "")
            if own:
                return own
            if name in self.func_returns:
                params = [t for _p, t in self.func_param_types.get(name, [])]
                return fn_type_text(params, self.func_returns[name])
            return ""
        if kind == "lambda":
            return fn_type_text([str(t) for _p, t in node[2]], str(node[3]))
        if kind == "fnzero":
            return "fn()"
        if kind == "enumval":
            return self.norm(str(node[1]))
        if kind == "structlit":
            return self.norm(str(node[1]))
        if kind == "positionalstructlit":
            return self.norm(str(node[1]))
        if kind == "zeroiface":
            return self.norm(str(node[1]))
        if kind == "typedarray":
            return self.norm(str(node[1]))
        if kind == "zeroopt":
            return "?" + str(node[1])
        if kind == "voidzero":
            return ""
        if kind == "is":
            return "bool"
        if kind == "as":
            return self.norm(str(node[2]))
        if kind == "fixedarray":
            return f"[{int(node[1])}]{node[2]}"
        if kind == "array":
            if not node[1]:
                return "[]any"
            elem = self.type_of(node[1][0])
            return "[]" + (elem or "any")
        if kind == "map":
            if not node[1]:
                return "map[any]any"
            key = self.type_of(node[1][0][0])
            value = self.type_of(node[1][0][1])
            return f"map[{key or 'any'}]{value or 'any'}"
        if kind == "maptyped":
            return self.norm(str(node[1]))
        if kind == "slice":
            base = self.type_of(node[1])
            if fixed_array_parts(base) is not None:
                return "[]" + array_elem_type(base)
            return base
        if kind == "match":
            for branch in node[2]:
                body = branch[2]
                if body and body[0][0] == "expr":
                    btype = self.type_of(body[0][1])
                    if btype:
                        return btype
            return ""
        if kind == "field":
            parent = self.norm(self.type_of(node[1]))
            field = str(node[2])
            path = self.field_path(parent, field) if parent in self.struct_defs else None
            if path is not None:
                return self.field_type(parent, path)
            mpath, method = self.method_path(parent, field)
            if method is not None:
                return "fn"
            return ""
        if kind == "methodcall":
            name = str(node[2])
            if name == "new" and node[1][0] == "var" and str(node[1][1]) in self.struct_ids:
                type_name = str(node[1][1])
                method = self.methods.get((type_name, name))
                return self.norm(method.ret) if method is not None else type_name
            parent = self.norm(self.type_of(node[1]))
            if parent in self.interfaces:
                want = sem.interface_method(self.interfaces[parent], name)
                return self.norm(want.ret) if want is not None else ""
            if parent in self.enums:
                return "string" if name == "str" else ""
            if parent == "string":
                spec = sem.STRING_METHODS.get(name)
                return spec[1] if spec is not None else ""
            method = self.methods.get((parent, name))
            if method is not None:
                return self.norm(method.ret)
            elem = array_elem_type(parent)
            if elem:
                if name == "sort":
                    return ""
                if name == "sorted":
                    return "[]" + elem
                return ""
            mp = sem._map_parts(parent)
            if mp != ("", ""):
                if name == "keys":
                    return f"[]{mp[0]}"
                if name == "values":
                    return f"[]{mp[1]}"
                return ""
            if parent in self.struct_defs:
                if name == "str":
                    return "string"
                if name == "new":
                    return parent
                parts = fn_type_parts(self.declared_field_type(parent, name))
                if parts is not None:
                    return parts[1]
            return ""
        if kind == "call":
            name = str(node[1])
            if isinstance(node[1], (list, tuple)):
                parts = fn_type_parts(self.norm(self.type_of(node[1])))
                return parts[1] if parts is not None else ""
            if self.norm(name) in self.sum_types:
                return self.norm(name)
            if self.norm(name) in TYPE_TAGS:
                # `int(x)`, `i64(p)`, `voidptr(n)`: the result is the named type.
                return self.norm(name)
            fn_method = self.lookup_fn_method(name)
            if fn_method is not None:
                return self.methods[fn_method].ret
            parts = fn_type_parts(self.norm(self.var_types.get(name, "")))
            if parts is not None:
                return parts[1]
            if name in self.func_returns:
                return self.func_returns[name]
            if name in self.generics:
                mangled = self.generic_target(name, None, node[2])
                return self.func_returns.get(mangled, "")
            return {"str": "string", "string": "string", "int": "int", "bool": "bool",
                    "float": "float", "len": "int", "error": "error"}.get(name, "")
        if kind == "gcall":
            mangled = self.generic_target(str(node[1]), [str(t) for t in node[2]],
                                          node[3])
            return self.func_returns.get(mangled, "")
        if kind == "bin":
            op = str(node[1])
            left = self.type_of(node[2])
            right = self.type_of(node[3])
            if op == "+" and (left == "string" or right == "string"):
                return "string"
            if op in ("<<", ">>"):
                return "" if array_elem_type(left) else "int"
            return ""
        if kind == "index":
            base = self.type_of(node[1])
            if array_elem_type(base):
                return array_elem_type(base)
            _key, value = sem._map_parts(base)
            return value
        if kind == "unsafe":
            body = node[1]
            if body and body[-1][0] == "expr":
                return self.type_of(body[-1][1])
            return ""
        return ""

    # ---------------------------------------------------------------- exprs
    def fn_value(self, name: str) -> str:
        """Create a `VFn` for a named function used as a value."""
        if name in self.funcs:
            if multi_return_types(self.func_returns.get(name, "")):
                self.err(msg("msg_mret_value", name=name))
            if self.func_defaults.get(name) or self.func_variadic.get(name):
                # The adapter has a fixed arity; a short call would read past
                # the argument array.
                self.err(msg("msg_default_value", name=name))
            self.fn_refs.add(name)
            return f"v_fn_new({self.c_fnv(name)}, v_void())"
        if name in self.generics:
            self.err(msg("msg_sem_fn_generic_value", name=name))
        self.err(msg("msg_c_unknown_var", name=name))
        return "v_void()"

    def lambda_value(self, node: list) -> str:
        """Emit a thunk for an anonymous function and return a `VFn` handle."""
        index = self.lambda_seq
        self.lambda_seq += 1
        params = [str(p) for p in node[1]]
        captures = [(str(n), str(t)) for n, t in node[5]] if len(node) > 5 else []
        saved_out = self.out
        saved_indent = self.indent
        saved_ret = self.current_ret
        saved_fn = self.current_fn
        saved_defers = self.func_defers
        saved_loops = self.loop_stack
        saved_vars = dict(self.var_types)
        self.out = []
        self.indent = 1
        self.current_fn = f"{self.current_fn}:lambda"
        self.current_ret = str(node[3])
        self.func_defers = []
        self.loop_stack = []
        self.push_scope()
        for cname, ctype in captures:
            self.declare(cname, False, ctype)
        for pname, ptype in node[2]:
            self.declare(str(pname), False, str(ptype))
        for st in node[4]:
            self.stmt(st)
        self.emit_defers()
        self.emit("return v_void();")
        body = self.out
        self.pop_scope()
        self.out = saved_out
        self.indent = saved_indent
        self.current_ret = saved_ret
        self.func_defers = saved_defers
        self.loop_stack = saved_loops
        self.var_types = saved_vars
        self.current_fn = saved_fn
        lines = [f"static Value v_lam_{index}(Value env, Value *args, long long argc) {{",
                 "    (void)argc;"]
        if captures:
            lines.append("    Arr *cap = (Arr *)env.u.p;")
            for i, (cname, _ctype) in enumerate(captures):
                lines.append(f"    Value {self.c_name(cname)} = cap->data[{i}];")
        for i, pname in enumerate(params):
            lines.append(f"    Value {self.c_name(pname)} = args[{i}];")
        lines.extend(body)
        lines.append("}")
        self.lambda_defs.append("\n".join(lines))
        env = "v_void()"
        if captures:
            values = ", ".join(self.c_name(cname) for cname, _ctype in captures)
            env = f"v_clo_env((Value[{len(captures)}]){{{values}}}, {len(captures)})"
        return f"v_fn_new(v_lam_{index}, {env})"

    def expr(self, node: list) -> str:
        kind = node[0]
        if kind == "propagate":
            opt = self.expr(node[1])
            temp = self.label("opt_val")
            self.emit(f"Value {temp} = {opt};")
            self.emit(f"if (!((Opt *)({temp}).u.p)->ok) return {temp};")
            value = self.label("opt_item")
            self.emit(f"Value {value} = ((Opt *)({temp}).u.p)->val;")
            return value
        if kind == "orblock":
            opt = self.expr(node[1])
            temp = self.label("opt_val")
            value = self.label("opt_item")
            self.emit(f"Value {temp} = {opt};")
            self.emit(f"Value {value} = v_void();")
            self.emit(f"if (((Opt *)({temp}).u.p)->ok) {{")
            self.indent += 1
            self.emit(f"{value} = ((Opt *)({temp}).u.p)->val;")
            self.indent -= 1
            self.emit("} else {")
            self.indent += 1
            self.emit(f"{value} = {self.expr(node[2])};")
            self.indent -= 1
            self.emit("}")
            return value
        if kind == "orblockx":
            opt = self.expr(node[1])
            temp = self.label("opt_val")
            value = self.label("opt_item")
            self.emit(f"Value {temp} = {opt};")
            self.emit(f"Value {value} = v_void();")
            self.emit(f"if (((Opt *)({temp}).u.p)->ok) {{")
            self.indent += 1
            self.emit(f"{value} = ((Opt *)({temp}).u.p)->val;")
            self.indent -= 1
            self.emit("} else {")
            self.indent += 1
            self.push_scope()
            self.declare("err", False, "string")
            self.emit(f"Value {self.c_name('err')} = v_str((char *)((Opt *)({temp}).u.p)->err);")
            stmts = node[2]
            for item in stmts[:-1]:
                self.stmt(item)
            if stmts:
                last = stmts[-1]
                if last[0] == "expr":
                    self.emit(f"{value} = {self.expr(last[1])};")
                else:
                    self.stmt(last)
            self.pop_scope()
            self.indent -= 1
            self.emit("}")
            return value
        if kind == "int":
            return f"v_int({int(node[1])})"
        if kind == "bool":
            return f"v_bool({'1' if node[1] else '0'})"
        if kind == "str":
            return f"v_str({self.c_string(str(node[1]))})"
        if kind == "istr":
            parts = node[1]
            if not parts:
                return 'v_str("")'
            rendered: List[str] = []
            for part in parts:
                text = self.istr_part(part)
                if len(parts) > 1:
                    text = self.hoist(text, part, "istr")
                rendered.append(text)
            out = rendered[0]
            for part in rendered[1:]:
                out = f"v_add({out}, {part})"
            return out
        if kind == "float":
            ip, frac, digits = node[1], node[2], node[3]
            if digits:
                text = f"{ip}.{str(frac).rjust(digits, '0')}"
            else:
                text = f"{ip}.{frac}"
            return f"v_float({text})"
        if kind == "zero":
            return f"v_zero({int(node[1])})"
        if kind == "fnzero":
            return "v_fn_zero()"
        if kind == "lambda":
            return self.lambda_value(node)
        if kind == "voidzero":
            return "v_void()"
        if kind == "zeroopt":
            return 'v_opt_err(v_str(""))'
        if kind == "none":
            return 'v_opt_err(v_str(""))'
        if kind == "is":
            return f"v_bool(({self.expr(node[1])}).tag == {self.field_tag(str(node[2]))})"
        if kind == "as":
            return self.sum_as(node)
        if kind == "var":
            name = str(node[1])
            if not self.has_var(name) and name not in self.var_types:
                return self.fn_value(name)
            self.lookup(name)
            narrowed = self.narrowed_type(name)
            if narrowed:
                override = self.narrowed_expr(name)
                if override:
                    return override
                return f"((Opt *)({self.c_name(name)}).u.p)->val"
            return self.c_name(name)
        if kind == "enumval":
            enum = self.norm(str(node[1]))
            if enum not in self.enums:
                self.err(msg("msg_c_unknown_enum", name=enum))
            member = str(node[2])
            values = dict(self.enums[enum])
            if member not in values:
                self.err(msg("msg_c_unknown_enum_member", enum=enum, name=member))
            tag = T_ENUM_BASE + self.enum_ids[enum]
            return f"v_enum({tag}, {int(values[member])})"
        if kind == "match":
            return self.match_expr(node)
        if kind == "array":
            return self.array_value(array_elem_type(self.type_of(node)), node[1])
        if kind == "typedarray":
            return self.array_value(array_elem_type(str(node[1])), node[2])
        if kind == "fixedarray":
            elem, items = str(node[2]), node[3]
            if items:
                return self.array_value(elem, items)
            return self.zero_for(f"[{int(node[1])}]{elem}")
        if kind == "map":
            items = []
            for key, value in node[1]:
                items.append(self.expr(key))
                items.append(self.expr(value))
            return f"v_map_make({len(node[1])}{', ' if items else ''}{', '.join(items)})"
        if kind == "maptyped":
            ptype, pairs = str(node[1]), node[2]
            key_type, value_type = sem._map_parts(ptype)
            items = []
            for key, value in pairs:
                items.append(self.value_for(key_type, key))
                items.append(self.value_for(value_type, value))
            if not items:
                # 空 map 无插入，无法从值推断默认零值标签，创建时显式给出。
                return f"v_map_new_t({self.field_tag(value_type)})"
            return f"v_map_make({len(pairs)}{', ' if items else ''}{', '.join(items)})"
        if kind == "slice":
            return f"v_slice({self.expr(node[1])}, {self.expr(node[2])}, {self.expr(node[3])})"
        if kind == "in":
            container = self.type_of(node[2])
            if sem._map_parts(container) != ("", ""):
                key = self.value_for(sem._map_parts(container)[0], node[1])
                return f"v_in({key}, {self.expr(node[2])})"
            return f"v_in({self.expr(node[1])}, {self.expr(node[2])})"
        if kind == "structlit":
            return self.struct_lit(node)
        if kind == "positionalstructlit":
            return self.positional_struct_lit(node)
        if kind == "zeroiface":
            return "v_void()"
        if kind == "bin":
            op = str(node[1])
            if op in ("==", "!="):
                if node[2][0] == "none" or node[3][0] == "none":
                    other = node[3] if node[2][0] == "none" else node[2]
                    checker = "v_opt_is_none" if op == "==" else "v_opt_is_some"
                    return f"{checker}({self.expr(other)})"
            left = self.hoist(self.expr(node[2]), node[2], "bin")
            if op == "<<":
                # The pushed value goes through value_for, so pinning it here
                # as well would evaluate it twice.
                elem = array_elem_type(self.type_of(node[2]))
                if elem:
                    return f"v_arr_pushv({left}, {self.value_for(elem, node[3])})"
            guarded = op in ("&&", "||")
            if guarded:
                self.no_hoist += 1
            right = self.hoist(self.expr(node[3]), node[3], "bin")
            if guarded:
                self.no_hoist -= 1
            if op == "<<":
                return f"v_shl({left}, {right})"
            if op == ">>":
                return f"v_shr({left}, {right})"
            if op == "+":
                ltype = self.type_of(node[2])
                rtype = self.type_of(node[3])
                if ltype == "string" and rtype in self.struct_defs:
                    right = self.field_repr(rtype, right)
                elif rtype == "string" and ltype in self.struct_defs:
                    left = self.field_repr(ltype, left)
                return f"v_add({left}, {right})"
            if op == "-":
                return f"v_sub({left}, {right})"
            if op == "*":
                return f"v_mul({left}, {right})"
            if op == "/":
                return f"v_div({left}, {right})"
            if op == "%":
                return f"v_mod({left}, {right})"
            if op == "==":
                return f"v_eq({left}, {right})"
            if op == "!=":
                return f"v_ne({left}, {right})"
            if op == "<":
                return f"v_lt({left}, {right})"
            if op == "<=":
                return f"v_le({left}, {right})"
            if op == ">":
                return f"v_gt({left}, {right})"
            if op == ">=":
                return f"v_ge({left}, {right})"
            if op == "&&":
                return f"v_bool(v_truth({left}) && v_truth({right}))"
            if op == "||":
                return f"v_bool(v_truth({left}) || v_truth({right}))"
            self.err(msg("msg_c_unsupported_op", op=op))
        if kind == "un":
            op = str(node[1])
            val = self.expr(node[2])
            if op == "-":
                return f"v_neg({val})"
            if op == "!":
                return f"v_not({val})"
            self.err(msg("msg_c_unsupported_unop", op=op))
        if kind == "unsafe":
            # A block used as an expression: the value of its last statement.
            self.uid += 1
            tmp = f"v_unsafe_{self.uid}"
            self.emit(f"Value {tmp} = v_void();")
            self.emit("{")
            self.indent += 1
            self.push_scope()
            body = node[1]
            for item in body[:-1]:
                self.stmt(item)
            if body:
                last = body[-1]
                if last[0] == "expr":
                    self.emit(f"{tmp} = {self.expr(last[1])};")
                else:
                    self.stmt(last)
            self.pop_scope()
            self.indent -= 1
            self.emit("}")
            return tmp
        if kind == "len":
            return f"v_len({self.expr(node[1])})"
        if kind == "index":
            base_type = self.type_of(node[1])
            if sem._map_parts(base_type) != ("", ""):
                key = self.value_for(sem._map_parts(base_type)[0], node[2])
                return f"v_index({self.expr(node[1])}, {key})"
            return f"v_index({self.expr(node[1])}, {self.expr(node[2])})"
        if kind == "field":
            return self.field_get(node)
        if kind == "push":
            base_type = self.type_of(node[1])
            if base_type in self.struct_defs and (base_type, "push") in self.methods:
                return self.method_call(("methodcall", node[1], "push", [node[2]]))
            elem = base_type[2:] if base_type.startswith("[]") else ""
            return f"v_arr_pushv({self.expr(node[1])}, {self.value_for(elem, node[2])})"
        if kind == "methodcall":
            return self.method_call(node)
        if kind == "call":
            return self.call(node)
        if kind == "gcall":
            mangled = self.generic_target(str(node[1]), [str(t) for t in node[2]],
                                          node[3])
            args = self.args_for(self.func_param_types.get(mangled, []), node[3])
            return f"{self.c_func(mangled)}({', '.join(args)})"
        self.err(msg("msg_c_unsupported_expr", kind=kind))

    def qualify_variant(self, stype: str, name: str) -> str:
        """Resolve a bare match pattern against the sum type's module."""
        name = self.norm(name)
        if not name or "." in name or name in TYPE_TAGS:
            return name
        if "." in stype:
            return stype.rsplit(".", 1)[0] + "." + name
        return name

    def pattern_variant(self, stype: str, pattern: list) -> str:
        """Qualified member name for a sum match pattern; '' when not a type."""
        if pattern[0] == "var":
            return self.qualify_variant(stype, str(pattern[1]))
        if pattern[0] == "field" and pattern[1][0] == "var":
            return self.norm(f"{pattern[1][1]}.{pattern[2]}")
        return ""

    def match_pattern_cond(self, value: str, pattern: list, stype: str = "") -> str:
        if pattern[0] == "range":
            low = self.expr(pattern[1])
            high = self.expr(pattern[2])
            return f"v_bool(v_truth(v_ge({value}, {low})) && v_truth(v_le({value}, {high})))"
        if stype in self.sum_types and pattern[0] in ("var", "field"):
            variant = self.pattern_variant(stype, pattern)
            return f"v_bool(({value}).tag == {self.field_tag(variant)})"
        return f"v_eq({value}, {self.expr(pattern)})"

    def match_condition(self, value: str, patterns: list, stype: str = "") -> str:
        parts = [self.match_pattern_cond(value, p, stype) for p in patterns]
        out = parts[0]
        for part in parts[1:]:
            out = f"v_bool(v_truth({out}) || v_truth({part}))"
        return out

    def sum_narrowing(self, subject: list, patterns: object,
                      value: str) -> Optional[Tuple[str, str, str]]:
        """Return (variable, member type, value expression) for a branch body."""
        stype = self.norm(self.type_of(subject))
        if stype not in self.sum_types:
            return None
        if subject[0] != "var":
            return None
        if not isinstance(patterns, list) or len(patterns) != 1:
            return None
        pattern = patterns[0]
        if not isinstance(pattern, tuple):
            return None
        variant = self.pattern_variant(stype, pattern)
        if variant not in self.sum_types[stype]:
            return None
        return str(subject[1]), variant, value

    def match_expr(self, node: list) -> str:
        subject_expr = self.expr(node[1])
        stype = self.norm(self.type_of(node[1]))
        temp = self.label("match_val")
        self.emit(f"Value {temp} = v_void();")
        first = True
        for branch in node[2]:
            patterns = branch[1]
            if patterns is None:
                self.emit("else {")
            else:
                cond = self.match_condition(subject_expr, patterns, stype)
                self.emit(("if" if first else "else if") + f" (v_truth({cond})) {{")
                first = False
            self.indent += 1
            narrow = self.sum_narrowing(node[1], patterns, subject_expr)
            self.push_scope()
            if narrow is not None:
                self.narrowed_scopes[-1][narrow[0]] = (narrow[1], narrow[2])
            self.emit(f"{temp} = {self.expr(branch[2][0][1])};")
            self.pop_scope()
            self.indent -= 1
            self.emit("}")
        return temp

    def match_stmt(self, st: list) -> None:
        value = self.label("match_subj")
        stype = self.norm(self.type_of(st[1]))
        self.push_scope()
        self.emit(f"Value {value} = {self.expr(st[1])};")
        first = True
        for branch in st[2]:
            patterns = branch[1]
            if patterns is None:
                self.emit("else {")
            else:
                cond = self.match_condition(value, patterns, stype)
                self.emit(("if" if first else "else if") + f" (v_truth({cond})) {{")
                first = False
            self.indent += 1
            narrow = self.sum_narrowing(st[1], patterns, value)
            self.block(branch[2], narrow=narrow)
            self.indent -= 1
            self.emit("}")
        self.pop_scope()

    def array_value(self, elem: str, items: list) -> str:
        if not items:
            return "v_arr_new()"
        values = [self.value_for(elem, item) for item in items]
        return f"v_arr_make({len(values)}, {', '.join(values)})"

    def c_string(self, text: str) -> str:
        out = ['"']
        for ch in text:
            if ch == "\\":
                out.append("\\\\")
            elif ch == '"':
                out.append('\\"')
            elif ch == "\n":
                out.append("\\n")
            elif ch == "\t":
                out.append("\\t")
            elif ch == "\r":
                out.append("\\r")
            elif ch == "\0":
                out.append("\\0")
            else:
                out.append(ch)
        out.append('"')
        return "".join(out)

    def field_get(self, node: list) -> str:
        parent = self.norm(self.type_of(node[1]))
        if parent not in self.struct_defs:
            self.err(msg("msg_aot_infer_struct", field=node[2]))
        field = str(node[2])
        path = self.field_path(parent, field)
        if path is not None:
            return self.field_get_path(self.expr(node[1]), parent, path)
        mpath, method = self.method_path(parent, field)
        if method is not None:
            recv = self.expr(node[1])
            if mpath:
                recv = self.field_get_path(recv, parent, mpath)
            if not method.pointer:
                sid = self.struct_ids[method.struct]
                recv = f"v_copy_{sid}({recv})"
            return f"v_fn_new({self.c_bind(method)}, {recv})"
        self.err(msg("msg_aot_unknown_field", field=node[2], parent=parent))
        return "v_void()"

    def struct_lit(self, node: list) -> str:
        name = self.norm(str(node[1]))
        if name not in self.struct_defs:
            self.err(msg("msg_c_unknown_struct", name=name))
        fields = self.struct_defs[name]
        inits = {str(k): v for k, v in node[2]}
        for key in inits:
            if key not in [f[0] for f in fields]:
                self.err(msg("msg_aot_unknown_field", field=key, parent=name))
        args: List[str] = []
        for fname, ftype in fields:
            if fname in inits:
                args.append(self.value_for(ftype, inits[fname]))
            else:
                args.append(self.zero_for(ftype))
        sid = self.struct_ids[name]
        return f"v_make_{sid}({', '.join(args)})"

    def positional_struct_lit(self, node: list) -> str:
        name = self.norm(str(node[1]))
        if name not in self.struct_defs:
            self.err(msg("msg_c_unknown_struct", name=name))
        fields = self.struct_defs[name]
        items = node[2]
        if len(items) != len(fields):
            self.err(msg("msg_sem_struct_arity", struct=name,
                         expected=len(fields), actual=len(items)))
        args = [self.value_for(ftype, item)
                for (fname, ftype), item in zip(fields, items)]
        sid = self.struct_ids[name]
        return f"v_make_{sid}({', '.join(args)})"

    def method_call(self, node: list) -> str:
        receiver = node[1]
        name = str(node[2])
        if name == "new" and receiver[0] == "var" and str(receiver[1]) in self.struct_ids:
            type_name = str(receiver[1])
            sid = self.struct_ids[type_name]
            method = self.methods.get((type_name, name))
            if method is not None:
                args = self.call_args(method.param_types, node[3], method.defaults, method.variadic)
                recv = f"v_new_{sid}()"
                if not method.mutable and not method.pointer:
                    recv = f"v_copy_{sid}({recv})"
                return f"{self.c_method(method)}({', '.join([recv] + args)})"
            return f"v_new_{sid}()"
        rtype = self.norm(self.type_of(receiver))
        if rtype in self.interfaces:
            want = sem.interface_method(self.interfaces[rtype], name)
            if want is None:
                self.err(msg("msg_sem_interface_method",
                             interface=rtype, name=name))
            args = self.args_for(want.param_types, node[3])
            return (f"{self.c_iface_method(rtype, name)}"
                    f"({', '.join([self.expr(receiver)] + args)})")
        if rtype in self.enums:
            if name == "str":
                if node[3]:
                    self.err(msg("msg_sem_enum_method", enum=rtype, name=name))
                return f"v_to_str({self.expr(receiver)})"
            self.err(msg("msg_sem_enum_method", enum=rtype, name=name))
        path, method = self.method_path(rtype, name)
        if method is not None:
            recv = self.expr(receiver)
            if path:
                recv = self.field_get_path(recv, rtype, path)
            args = self.call_args(method.param_types, node[3], method.defaults, method.variadic)
            if not method.mutable and not method.pointer:
                sid = self.struct_ids[method.struct]
                recv = f"v_copy_{sid}({recv})"
            return f"{self.c_method(method)}({', '.join([recv] + args)})"
        if rtype == "string":
            spec = sem.STRING_METHODS.get(name)
            if spec is None:
                self.err(msg("msg_sem_string_method", name=name))
            arity, _ret, expected = spec
            args = node[3]
            if len(args) != arity:
                self.err(msg("msg_sem_string_arity", name=name,
                             arity=arity, actual=len(args)))
            values = [self.expr(receiver)]
            for arg, want in zip(args, expected):
                values.append(self.value_for(want, arg))
            return f"v_str_{name}({', '.join(values)})"
        elem = array_elem_type(rtype)
        if elem:
            args = node[3]
            if args:
                self.err(msg("msg_sem_method_arity", struct=rtype, name=name,
                             arity=0, actual=len(args)))
            if name == "sort":
                return f"v_arr_sort({self.expr(receiver)})"
            if name == "sorted":
                return f"v_arr_sorted({self.expr(receiver)})"
            self.err(msg("msg_sem_array_method", name=name))
        mp = sem._map_parts(rtype)
        if mp != ("", ""):
            ktype, vtype = mp
            args = node[3]
            if name == "delete":
                if len(args) != 1:
                    self.err(msg("msg_sem_map_arity", name=name, arity=1, actual=len(args)))
                key = self.value_for(ktype, args[0])
                return f"v_map_delete({self.expr(receiver)}, {key})"
            if name == "keys":
                if args:
                    self.err(msg("msg_sem_map_arity", name=name, arity=0, actual=len(args)))
                return f"v_map_keys({self.expr(receiver)})"
            if name == "values":
                if args:
                    self.err(msg("msg_sem_map_arity", name=name, arity=0, actual=len(args)))
                return f"v_map_values({self.expr(receiver)})"
            self.err(msg("msg_sem_map_method", name=name))
        if rtype in self.struct_defs:
            sid = self.struct_ids[rtype]
            if name == "str":
                return f"v_auto_str_{sid}({self.expr(receiver)})"
            if name == "new":
                return f"({self.expr(receiver)}, v_new_{sid}())"
            if name == "del":
                return f"v_auto_del_{sid}({self.expr(receiver)})"
            # `h.f(x)` with a function-typed field: call the stored handle.
            field_type = self.declared_field_type(rtype, name)
            if field_type and is_fn_type(field_type):
                fn_value = self.field_get_path(self.expr(receiver), rtype, [name])
                args = self.call_values(fn_type_parts(field_type)[0], node[3])
                vals = ", ".join(args)
                ptr = f"(Value[{len(args)}]){{{vals}}}" if vals else "(Value *)0"
                return f"v_fn_call({fn_value}, {ptr}, {len(args)})"
        self.err(msg("msg_sem_unknown_method", struct=rtype, name=name))
        return "v_void()"

    def c_method(self, method: MethodDecl) -> str:
        sid = self.struct_ids[method.struct]
        return f"fn_m_{sid}_{method.name}"

    def c_bind(self, method: MethodDecl) -> str:
        sid = self.struct_ids[method.struct]
        return f"v_bind_{sid}_{method.name}"

    def c_iface_method(self, interface: str, name: str) -> str:
        return "fn_iface_" + interface.replace(".", "__") + "_" + name.replace(".", "__")

    def mret_call(self, node: list, outs: List[str]) -> str:
        """Emit a call to a multi-return function, passing out-parameter slots."""
        name = str(node[1])
        args = self.call_args(self.func_param_types.get(name, []), node[2],
                              self.func_defaults.get(name),
                              bool(self.func_variadic.get(name, False)))
        args += [f"&{slot}" for slot in outs]
        return f"{self.c_func(name)}({', '.join(args)})"

    def call(self, node: list) -> str:
        if isinstance(node[1], (list, tuple)):
            # `fns[0](x)`: the callee is an arbitrary expression yielding a
            # function value.
            callee = self.expr(node[1])
            args = [self.expr(a) for a in node[2]]
            vals = ", ".join(args)
            ptr = f"(Value[{len(args)}]){{{vals}}}" if vals else "(Value *)0"
            return f"v_fn_call({callee}, {ptr}, {len(args)})"
        name = str(node[1])
        # A sum type "constructor" is a static marker: the value is simply the
        # member value, so the runtime representation is unchanged.
        if self.norm(name) in self.sum_types:
            if len(node[2]) != 1:
                self.err(msg("msg_sum_arity", type=self.norm(name)))
            return self.expr(node[2][0])
        # Side-effecting expressions such as `or {}` / `?` emit C statements
        # through self.expr(); never evaluate an argument twice just to discard it.
        lazy = ("println", "print", "eprintln", "str", "string", "error", "panic")
        # Calls that fill defaults or pack a variadic list build their
        # arguments in call_args(); do not evaluate them twice here.
        adjusted = bool(self.func_defaults.get(name)) or bool(self.func_variadic.get(name))
        # Plain calls rebuild their arguments through call_args(); evaluating
        # here as well would emit lambda thunks twice.
        plain = name in self.funcs and name not in self.generics
        # Method values and generic calls rebuild their arguments through
        # args_for(); building them here too would emit each hoisted operand and
        # every lambda thunk twice.
        rebuilt = self.lookup_fn_method(name) is not None or name in self.generics
        args = [] if (name in lazy or adjusted or plain or rebuilt
                      ) else [self.expr(a) for a in node[2]]
        # Builtins whose parameters are static `string` targets format structs
        # through the same explicit-or-auto `.str()` selection.
        string_arity = {"read_file": 1, "write_file": 2, "append_file": 2}.get(name, 0)
        if string_arity:
            args = [
                self.value_for("string", a) if i < string_arity else self.expr(a)
                for i, a in enumerate(node[2])
            ]
        if name in ("println", "print", "eprintln"):
            fn = {"println": "v_println_n", "print": "v_print_n", "eprintln": "v_eprintln_n"}[name]
            args = [self.print_arg(a) for a in node[2]]
            # Pass a Value array instead of varargs. This avoids the Windows
            # x64 struct-varargs ABI gap in TinyCC 0.9.27.
            if args:
                call = f"{fn}({len(args)}, (Value[{len(args)}]){{{', '.join(args)}}})"
            else:
                call = f"{fn}(0, (Value *)0)"
            return f"({call}, v_void())"
        if name == "error":
            if len(node[2]) != 1:
                self.err(msg("msg_c_str_arg"))
            return f"v_error({self.value_for('string', node[2][0])})"
        if name in ("str", "string"):
            if len(node[2]) != 1:
                self.err(msg("msg_c_str_arg"))
            return self.string_arg(node[2][0])
        if name == "int":
            return f"v_int(v_to_i({args[0]}))"
        if name == "voidptr":
            if len(node[2]) != 1:
                self.err(msg("msg_c_str_arg"))
            return f"v_ptr((void *)(uintptr_t)v_to_i({args[0]}))"
        if name == "bool":
            return f"v_bool(v_truth({args[0]}))"
        if name in ("i8", "i16", "i32", "i64", "u8", "u16", "u32", "u64", "f32", "f64", "byte", "rune"):
            return f"v_cast({args[0]}, {TYPE_TAGS[name]})"
        if name == "exit":
            return f"v_exit({args[0]})"
        if name == "argc":
            return "v_argc()"
        if name == "arg":
            return f"v_arg({args[0]})"
        if name == "chr":
            return f"v_chr({args[0]})"
        if name == "read_file":
            return f"v_read_file({args[0]})"
        if name == "write_file":
            return f"v_write_file({args[0]}, {args[1]}, 0)"
        if name == "append_file":
            return f"v_write_file({args[0]}, {args[1]}, 1)"
        if name == "sdump":
            return "v_void()"
        if name == "panic":
            if len(node[2]) != 1:
                self.err(msg("msg_c_str_arg"))
            return (f"(v_panic({self.value_for('string', node[2][0])}, "
                    f"\"{self.current_fn or 'unknown'}\"), v_void())")
        fn_method = self.lookup_fn_method(name)
        if fn_method is not None:
            method = self.methods[fn_method]
            args = self.args_for(method.param_types, node[2])
            vals = ", ".join(args)
            ptr = f"(Value[{len(args)}]){{{vals}}}" if vals else "(Value *)0"
            return f"v_fn_call({self.c_name(name)}, {ptr}, {len(args)})"
        if self.has_var(name) and fn_type_parts(
                self.norm(self.var_types.get(name, ""))) is not None:
            vals = ", ".join(args)
            ptr = f"(Value[{len(args)}]){{{vals}}}" if vals else "(Value *)0"
            return f"v_fn_call({self.c_name(name)}, {ptr}, {len(args)})"
        if name in self.generics:
            mangled = self.generic_target(name, None, node[2])
            args = self.args_for(self.func_param_types.get(mangled, []), node[2])
            return f"{self.c_func(mangled)}({', '.join(args)})"
        if name in self.funcs:
            if multi_return_types(self.func_returns.get(name, "")):
                self.err(msg("msg_mret_context"))
            args = self.call_args(self.func_param_types.get(name, []), node[2],
                                  self.func_defaults.get(name),
                                  bool(self.func_variadic.get(name, False)))
            return f"{self.c_func(name)}({', '.join(args)})"
        self.err(msg("msg_undef_fn") + msg("colon") + name)
        return "v_void()"

    # ---------------------------------------------------------------- stmts
    def emit_defers(self) -> None:
        for body in reversed(self.func_defers):
            self.emit("{")
            self.indent += 1
            self.block(body)
            self.indent -= 1
            self.emit("}")

    def block(self, stmts: list,
              narrow: Optional[Tuple[str, str, str]] = None) -> None:
        self.push_scope()
        if narrow is not None:
            self.narrowed_scopes[-1][narrow[0]] = (narrow[1], narrow[2])
        for st in stmts:
            self.stmt(st)
        self.pop_scope()

    def optional_narrowing(self, cond: list) -> Optional[Tuple[str, str, bool, bool]]:
        if not cond or cond[0] != "bin" or str(cond[1]) not in ("==", "!="):
            return None
        left, right = cond[2], cond[3]
        if right[0] == "none":
            target = left
        elif left[0] == "none":
            target = right
        else:
            return None
        if target[0] != "var":
            return None
        name = str(target[1])
        stype = self.norm(self.var_types.get(name, ""))
        if not stype.startswith("?"):
            return None
        return name, stype[1:], str(cond[1]) == "!=", str(cond[1]) == "=="

    def is_narrowing(self, cond: list) -> Optional[Tuple[str, str, str]]:
        """Narrow `x is Member` inside the true branch of an `if`."""
        if not cond or cond[0] != "is":
            return None
        target = cond[1]
        if target[0] != "var":
            return None
        name = str(target[1])
        stype = self.norm(self.var_types.get(name, ""))
        variant = self.norm(str(cond[2]))
        if stype not in self.sum_types or variant not in self.sum_types[stype]:
            return None
        return name, variant, self.c_name(name)

    def sum_as(self, node: list) -> str:
        operand = node[1]
        stype = self.norm(self.type_of(operand))
        variant = self.norm(str(node[2]))
        if stype not in self.sum_types or variant not in self.sum_types[stype]:
            self.err(msg("msg_sum_not_variant", type=stype, variant=variant))
        text = msg("msg_sum_as", type=stype, variant=variant)
        return (f"v_sum_check({self.expr(operand)}, "
                f"{self.field_tag(variant)}, {self.c_string(text)})")

    def method_value_key(self, node: list) -> Optional[Tuple[str, str]]:
        if node[0] != "field":
            return None
        parent = self.norm(self.type_of(node[1]))
        field = str(node[2])
        if any(fname == field for fname, _ in self.struct_defs.get(parent, [])):
            return None
        key = (parent, field)
        return key if key in self.methods else None

    def stmt(self, st: list) -> None:
        kind = st[0]
        if kind in ("mvardecl", "massign"):
            names = [str(n) for n in st[1]]
            call = st[2]
            parts = (
                multi_return_types(self.func_returns.get(str(call[1]), ""))
                if isinstance(call, (list, tuple)) and call[0] == "call"
                and not isinstance(call[1], (list, tuple)) else None)
            if parts is None:
                self.err(msg("msg_mret_context"))
            outs = []
            for index in range(len(parts)):
                self.uid += 1
                tmp = f"v_mr_{self.uid}"
                self.emit(f"Value {tmp} = v_void();")
                outs.append(tmp)
            self.emit(f"{self.mret_call(call, outs)};")
            for name, ptype, tmp in zip(names, parts, outs):
                if name == "_":
                    continue
                if kind == "mvardecl":
                    self.declare(name, False, ptype)
                    self.fn_methods[-1].pop(name, None)
                    self.emit(f"Value {self.c_name(name)} = {tmp};")
                else:
                    self.emit(f"{self.c_name(name)} = {tmp};")
            return
        if kind == "vardecl":
            name, expr, mutable = str(st[1]), self.expr(st[2]), bool(st[3])
            declared = self.norm(str(st[4])) if len(st) > 4 else self.type_of(st[2])
            self.declare(name, mutable, declared)
            key = self.method_value_key(st[2])
            if key is not None:
                self.fn_methods[-1][name] = key
            else:
                self.fn_methods[-1].pop(name, None)
            self.emit(f"Value {self.c_name(name)} = {expr};")
            return
        if kind == "assign":
            name = str(st[1])
            if self.has_var(name):
                mutable = self.lookup(name)
                if not mutable:
                    self.err(msg("msg_immut") + msg("colon") + name)
                value = self.value_for(self.var_types.get(name, ""), st[2])
            else:
                self.declare(name, False, self.type_of(st[2]))
                value = self.expr(st[2])
            self.emit(f"{self.c_name(name)} = {value};")
            return
        if kind == "inc":
            name = str(st[1])
            mutable = self.lookup(name)
            if not mutable:
                self.err(msg("msg_immut") + msg("colon") + name)
            self.emit(f"{self.c_name(name)} = v_inc({self.c_name(name)}, {int(st[2])});")
            return
        if kind == "set":
            self.set_stmt(st[1], st[2])
            return
        if kind == "expr":
            self.emit(f"{self.expr(st[1])};")
            return
        if kind == "block":
            self.emit("{")
            self.indent += 1
            self.block(st[1])
            self.indent -= 1
            self.emit("}")
            return
        if kind == "unsafe":
            # `unsafe { }` only widens what the type checker accepts; the C
            # output is an ordinary block, kept so inner declarations stay
            # scoped exactly like a plain `{ }`.
            self.emit("{")
            self.indent += 1
            self.block(st[1])
            self.indent -= 1
            self.emit("}")
            return
        if kind == "if":
            narrowing = self.optional_narrowing(st[1])
            true_narrow = ((narrowing[0], narrowing[1],
                            f"((Opt *)({self.c_name(narrowing[0])}).u.p)->val")
                           if narrowing and narrowing[2] else None)
            false_narrow = ((narrowing[0], narrowing[1],
                             f"((Opt *)({self.c_name(narrowing[0])}).u.p)->val")
                            if narrowing and narrowing[3] else None)
            if true_narrow is None:
                true_narrow = self.is_narrowing(st[1])
            self.emit(f"if (v_truth({self.expr(st[1])})) {{")
            self.indent += 1
            self.block(st[2], true_narrow)
            self.indent -= 1
            self.emit("}")
            if st[3] is not None:
                self.emit("else {")
                self.indent += 1
                if st[3][0] == "block":
                    self.block(st[3][1], false_narrow)
                else:
                    self.stmt(st[3])
                self.indent -= 1
                self.emit("}")
            return
        if kind == "matchstmt":
            self.match_stmt(st)
            return
        if kind == "defer":
            self.func_defers.append(st[1])
            return
        if kind == "assert":
            cond = self.expr(st[1])
            amsg = self.value_for("string", st[2]) if st[2] is not None else 'v_str("")'
            self.emit(f"if (!v_truth({cond})) v_assert_fail((const char *)({amsg}).u.p);")
            return
        if kind == "for":
            self.for_stmt(st)
            return
        if kind == "forin":
            self.for_in_stmt(st)
            return
        if kind == "return":
            parts = multi_return_types(self.current_ret or "")
            if parts is not None:
                items = st[1][1] if isinstance(st[1], (list, tuple)) and st[1][0] == "mtuple" else []
                if len(items) != len(parts):
                    self.err(msg("msg_mret_return", count=str(len(parts)),
                                 type=self.current_ret))
                outs = []
                for item, want in zip(items, parts):
                    self.uid += 1
                    tmp = f"v_rv_{self.uid}"
                    self.emit(f"Value {tmp} = {self.value_for(want, item)};")
                    outs.append(tmp)
                self.emit_defers()
                for index, tmp in enumerate(outs):
                    self.emit(f"*r{index} = {tmp};")
                self.emit("return v_void();")
                return
            if isinstance(st[1], (list, tuple)) and st[1][0] == "mtuple":
                self.err(msg("msg_mret_context"))
            if self.func_defers:
                if st[1] is None:
                    self.emit_defers()
                    self.emit("return v_void();")
                else:
                    self.uid += 1
                    ret = f"v_ret_{self.uid}"
                    self.emit(f"Value {ret} = {self.return_value(st[1])};")
                    self.emit_defers()
                    self.emit(f"return {ret};")
            elif st[1] is None:
                self.emit("return v_void();")
            else:
                self.emit(f"return {self.return_value(st[1])};")
            return
        if kind == "break":
            if not self.loop_stack:
                self.err(msg("msg_break_outside"))
            self.emit("break;")
            return
        if kind == "cont":
            if not self.loop_stack:
                self.err(msg("msg_cont_outside"))
            self.emit(f"goto {self.loop_stack[-1][1]};")
            return
        self.err(msg("msg_c_unsupported_stmt", kind=kind))

    def set_stmt(self, target: list, value: list) -> None:
        tkind = target[0]
        if tkind == "var":
            name = str(target[1])
            if self.narrowed_type(name):
                self.err(msg("msg_immut") + msg("colon") + name)
            if self.has_var(name):
                mutable = self.lookup(name)
                if not mutable:
                    self.err(msg("msg_immut") + msg("colon") + name)
                val = self.value_for(self.var_types.get(name, ""), value)
                self.emit(f"{self.c_name(name)} = {val};")
            else:
                self.declare(name, False, self.type_of(value))
                self.emit(f"Value {self.c_name(name)} = {self.expr(value)};")
            return
        if tkind == "field":
            parent = self.norm(self.type_of(target[1]))
            if parent not in self.struct_defs:
                self.err(msg("msg_aot_infer_struct", field=target[2]))
            field = str(target[2])
            path = self.field_path(parent, field)
            if path is None:
                self.err(msg("msg_aot_unknown_field", field=target[2], parent=parent))
            ftype = self.field_type(parent, path)
            tag = self.field_tag(ftype)
            val = self.value_for(ftype, value)
            lv = self.field_lvalue(self.expr(target[1]), parent, path)
            self.emit(f"{lv} = v_cast({val}, {tag});")
            return
        if tkind == "index":
            base = self.expr(target[1])
            base_type = self.type_of(target[1])
            idx = None
            if base_type.startswith("[]"):
                target_type = base_type[2:]
            else:
                ktype, target_type = sem._map_parts(base_type)
                if ktype:
                    idx = self.value_for(ktype, target[2])
            if idx is None:
                idx = self.expr(target[2])
            val = self.value_for(target_type, value)
            self.emit(f"v_set_index({base}, {idx}, {val});")
            return
        self.err(msg("msg_c_bad_assign"))

    def for_stmt(self, st: list) -> None:
        init, cond, post, body = st[1], st[2], st[3], st[4]
        self.emit("{")
        self.indent += 1
        self.push_scope()
        if init is not None:
            self.stmt(init)
        cont_label = self.label("for_cont")
        self.loop_stack.append(("break", cont_label))
        self.emit("for (;;) {")
        self.indent += 1
        self.emit(f"if (!v_truth({self.expr(cond)})) break;")
        self.block(body)
        self.emit(f"{cont_label}: ;")
        if post is not None:
            self.stmt(post)
        self.indent -= 1
        self.emit("}")
        self.loop_stack.pop()
        self.pop_scope()
        self.indent -= 1
        self.emit("}")

    def for_in_stmt(self, st: list) -> None:
        names: List[str] = list(st[1])
        iterable = st[2]
        body = st[3]
        iter_type = self.type_of(iterable)
        elem_type = array_elem_type(iter_type)
        self.emit("{")
        self.indent += 1
        self.push_scope()
        self.uid += 1
        it = f"v_it_{self.uid}"
        raw = f"v_i_{self.uid}"
        arr = f"v_a_{self.uid}"
        mp = f"v_m_{self.uid}"
        mi = f"v_mi_{self.uid}"
        mn = f"v_mn_{self.uid}"
        self.emit(f"Value {it} = {self.expr(iterable)};")
        # Declared outside the tag dispatch so a nested loop can free it after
        # the whole if/else chain instead of inside a branch-local scope.
        self.emit(f"MapKeyItem *{mi} = NULL;")
        self.emit(f"long long {mn} = 0;")
        self.emit(f"if ({it}.tag == {T_ARR} && {it}.u.p) {{")
        self.indent += 1
        self.emit(f"Arr *{arr} = (Arr *){it}.u.p;")
        self.push_scope()
        if len(names) == 1:
            self.declare(names[0], False, elem_type)
        else:
            self.declare(names[0], False, "int")
            self.declare(names[1], False, elem_type)
        cont = self.label("forin_arr_cont")
        self.loop_stack.append(("break", cont))
        self.emit(f"for (long long {raw} = 0; {raw} < {arr}->len; {raw}++) {{")
        self.indent += 1
        if len(names) == 1:
            self.emit(f"Value {self.c_name(names[0])} = {arr}->data[{raw}];")
        else:
            self.emit(f"Value {self.c_name(names[0])} = v_int({raw});")
            self.emit(f"Value {self.c_name(names[1])} = {arr}->data[{raw}];")
        for item in body:
            self.stmt(item)
        self.emit(f"{cont}: ;")
        self.indent -= 1
        self.emit("}")
        self.loop_stack.pop()
        self.pop_scope()
        self.indent -= 1
        self.emit(f"}} else if ({it}.tag == {T_MAP} && {it}.u.p) {{")
        self.indent += 1
        self.emit(f"Map *{mp} = (Map *){it}.u.p;")
        self.emit(f"{mi} = v_map_order({mp}, &{mn});")
        self.push_scope()
        for name in names:
            self.declare(name, False)
        cont = self.label("forin_map_cont")
        self.loop_stack.append(("break", cont))
        self.emit(f"for (long long {raw} = 0; {raw} < {mn}; {raw}++) {{")
        self.indent += 1
        self.emit(f"Value {self.c_name(names[0])} = {mi}[{raw}].entry->key;")
        if len(names) > 1:
            self.emit(f"Value {self.c_name(names[1])} = {mi}[{raw}].entry->val;")
        for item in body:
            self.stmt(item)
        self.emit(f"{cont}: ;")
        self.indent -= 1
        self.emit("}")
        self.loop_stack.pop()
        self.pop_scope()
        self.indent -= 1
        self.emit(f"}} else if ({it}.tag == {T_STR} && {it}.u.p) {{")
        self.indent += 1
        self.emit(f"const char *v_s_{self.uid} = (const char *){it}.u.p;")
        self.push_scope()
        for name in names:
            self.declare(name, False)
        cont = self.label("forin_str_cont")
        self.loop_stack.append(("break", cont))
        self.emit(f"for (long long {raw} = 0; v_s_{self.uid}[{raw}]; {raw}++) {{")
        self.indent += 1
        if len(names) == 1:
            self.emit(f"Value {self.c_name(names[0])} = v_str(v_strdup_len(v_s_{self.uid} + {raw}, 1));")
        else:
            self.emit(f"Value {self.c_name(names[0])} = v_int({raw});")
            self.emit(f"Value {self.c_name(names[1])} = v_str(v_strdup_len(v_s_{self.uid} + {raw}, 1));")
        for item in body:
            self.stmt(item)
        self.emit(f"{cont}: ;")
        self.indent -= 1
        self.emit("}")
        self.loop_stack.pop()
        self.pop_scope()
        self.indent -= 1
        self.emit("} else {")
        self.indent += 1
        self.emit("v_die(VMSG_FORIN_UNSUPPORTED);")
        self.indent -= 1
        self.emit("}")
        self.emit(f"if ({mi}) free({mi});")
        self.pop_scope()
        self.indent -= 1
        self.emit("}")

    # ---------------------------------------------------------------- program
    FFI_CTYPES = {
        "int": "int", "i8": "signed char", "i16": "short", "i32": "int",
        "i64": "long long", "u8": "unsigned char", "u16": "unsigned short",
        "u32": "unsigned int", "u64": "unsigned long long",
        "byte": "unsigned char", "rune": "int",
        "f32": "float", "f64": "double", "bool": "int",
        "string": "const char*", "voidptr": "void*", "void": "void",
    }

    def ffi_c_type(self, t: str) -> str:
        t = self.norm(t)
        if t not in self.FFI_CTYPES:
            self.err(msg("msg_ffi_type", type=t or "<missing>"))
        return self.FFI_CTYPES[t]

    def ffi_arg(self, value: str, t: str) -> str:
        t = self.norm(t)
        ctype = self.ffi_c_type(t)
        if t == "string":
            return f"(const char*)({value}).u.p"
        if t == "voidptr":
            return f"(void*)({value}).u.p"
        if t == "bool":
            return f"(int)v_truth({value})"
        if t in ("f32", "f64"):
            return f"({ctype})v_to_d({value})"
        return f"({ctype})v_to_i({value})"

    def ffi_function(self, name: str, params: List[str]) -> None:
        """Emit a C prototype plus a boxed-Value wrapper for `fn C.name`."""
        types = [p for _p, p in self.func_param_types.get(name, [])]
        if len(types) != len(params):
            types = ["" for _ in params]
        cname = name[2:]
        cparams = ", ".join(self.ffi_c_type(t) for t in types) or "void"
        cret = self.ffi_c_type(self.func_returns.get(name, "void"))
        if self.norm(self.func_returns.get(name, "")) == "string":
            cret = "char*"
        self.emit(f"extern {cret} {cname}({cparams});")
        decl = ", ".join(f"Value a{i}" for i in range(len(params))) or "void"
        self.emit(f"Value {self.c_func(name)}({decl}) {{")
        self.indent += 1
        args = ", ".join(self.ffi_arg(f"a{i}", t) for i, t in enumerate(types))
        call = f"{cname}({args})"
        if cret == "void":
            self.emit(f"{call};")
            self.emit("return v_void();")
        elif self.norm(self.func_returns.get(name, "")) == "string":
            self.emit(f"const char* r = {call};")
            self.emit('return v_str(r ? (char*)r : (char*)"");')
        elif self.norm(self.func_returns.get(name, "")) == "voidptr":
            self.emit(f"void* r = {call};")
            self.emit("return v_obj(22, r);")
        elif self.norm(self.func_returns.get(name, "")) == "bool":
            self.emit(f"int r = {call};")
            self.emit("return v_bool(r);")
        elif self.norm(self.func_returns.get(name, "")) in ("f32", "f64"):
            self.emit(f"double r = (double){call};")
            self.emit("return v_float(r);")
        else:
            self.emit(f"long long r = (long long){call};")
            self.emit("return v_int(r);")
        self.indent -= 1
        self.emit("}")

    def function(self, name: str, params: List[str], body: list) -> None:
        previous_ret = self.current_ret
        previous_str = self.current_str_type
        previous_defers = self.func_defers
        previous_fn = self.current_fn
        saved_vars = dict(self.var_types)
        self.func_defers = []
        self.current_fn = name
        self.current_ret = self.func_returns.get(name, "")
        self.current_str_type = ""
        self.push_scope()
        out_params = multi_return_types(self.func_returns.get(name, "")) or []
        parts = [f"Value {self.c_name(p)}" for p in params]
        parts += [f"Value *r{i}" for i in range(len(out_params))]
        decl = ", ".join(parts) or "void"
        self.emit(f"Value {self.c_func(name)}({decl}) {{")
        self.indent += 1
        types = {pname: ptype for pname, ptype in self.func_param_types.get(name, [])}
        for p in params:
            self.declare(p, False, types.get(p, ""))
        for st in body:
            self.stmt(st)
        self.emit_defers()
        if self.current_ret[:1] in ("?", "!"):
            self.emit("return v_opt_err(v_error(v_str(VMSG_OPT_MISSING_RETURN)));")
        else:
            self.emit("return v_void();")
        self.indent -= 1
        self.emit("}")
        self.pop_scope()
        self.current_ret = previous_ret
        self.current_str_type = previous_str
        self.func_defers = previous_defers
        self.var_types = saved_vars
        self.current_fn = previous_fn

    def method_function(self, method: MethodDecl) -> None:
        previous_ret = self.current_ret
        previous_str = self.current_str_type
        previous_defers = self.func_defers
        previous_fn = self.current_fn
        saved_vars = dict(self.var_types)
        self.func_defers = []
        self.current_fn = f"{method.struct}.{method.name}"
        self.current_ret = method.ret
        self.current_str_type = (
            method.struct
            if (method.name == "str" and not method.mutable and not method.params
                and method.ret == "string")
            else ""
        )
        self.push_scope()
        recv = str(method.recv)
        self.declare(recv, bool(method.mutable), str(method.struct))
        params = list(method.params)
        for pname, _ptype in method.param_types:
            if pname != recv:
                self.declare(pname, False, _ptype)
        decl = ", ".join([f"Value {self.c_name(recv)}"] +
                         [f"Value {self.c_name(p)}" for p in params])
        self.emit(f"Value {self.c_method(method)}({decl}) {{")
        self.indent += 1
        for st in method.body:
            self.stmt(st)
        self.emit_defers()
        if self.current_ret[:1] in ("?", "!"):
            self.emit("return v_opt_err(v_error(v_str(VMSG_OPT_MISSING_RETURN)));")
        else:
            self.emit("return v_void();")
        self.indent -= 1
        self.emit("}")
        self.pop_scope()
        self.current_ret = previous_ret
        self.current_str_type = previous_str
        self.func_defers = previous_defers
        self.var_types = saved_vars
        self.current_fn = previous_fn

    def structs_code(self) -> None:
        # C struct definitions
        value_structs = {m.struct for m in self.methods.values() if not m.mutable}
        for name, fields in self.struct_defs.items():
            sid = self.struct_ids[name]
            self.emit(f"typedef struct S_{sid} {{")
            self.indent += 1
            if not fields:
                self.emit("char _pad;")
            for fname, ftype in fields:
                self.emit(f"Value {self.c_field(fname)};")
            self.indent -= 1
            self.emit(f"}} S_{sid};")
        # Method and generated-helper prototypes. They only use `Value`, so they
        # can precede the struct constructors; this lets generated `.str()` call
        # an explicit method on a nested struct regardless of declaration order.
        for method in self.methods.values():
            sig = ", ".join(["Value"] * (1 + len(method.params)))
            self.emit(f"Value {self.c_method(method)}({sig});")
        for name in self.auto_str:
            self.emit(f"Value v_auto_str_{self.struct_ids[name]}(Value v);")
        for name in self.auto_del:
            self.emit(f"Value v_auto_del_{self.struct_ids[name]}(Value v);")
        for name in self.sum_types:
            self.emit(f"Value v_sum_str_{self.sum_ids[name]}(Value v);")
        # constructors
        for name, fields in self.struct_defs.items():
            sid = self.struct_ids[name]
            self.emit(f"Value v_new_{sid}(void) {{")
            self.indent += 1
            self.emit(f"S_{sid} *p = (S_{sid} *)calloc(1, sizeof(S_{sid}));")
            self.emit("if (!p) v_die(VMSG_OOM);")
            for fname, ftype in fields:
                self.emit(f"p->{self.c_field(fname)} = {self.zero_for(ftype)};")
            self.emit(f"return v_obj({T_OBJ + sid}, p);")
            self.indent -= 1
            self.emit("}")
            params = ", ".join(f"Value a{i}" for i in range(len(fields))) or "void"
            self.emit(f"Value v_make_{sid}({params}) {{")
            self.indent += 1
            self.emit(f"S_{sid} *p = (S_{sid} *)calloc(1, sizeof(S_{sid}));")
            self.emit("if (!p) v_die(VMSG_OOM);")
            for i, (fname, ftype) in enumerate(fields):
                tag = self.field_tag(ftype)
                self.emit(f"p->{self.c_field(fname)} = v_cast(a{i}, {tag});")
            self.emit(f"return v_obj({T_OBJ + sid}, p);")
            self.indent -= 1
            self.emit("}")
            if name in value_structs:
                self.emit(f"Value v_copy_{sid}(Value v) {{")
                self.indent += 1
                self.emit(f"S_{sid} *src = (S_{sid} *)v.u.p;")
                self.emit(f"S_{sid} *dst = (S_{sid} *)calloc(1, sizeof(S_{sid}));")
                self.emit("if (!dst) v_die(VMSG_OOM);")
                self.emit("if (src) *dst = *src;")
                self.emit(f"return v_obj({T_OBJ + sid}, dst);")
                self.indent -= 1
                self.emit("}")
        self.interfaces_code()
        self.generated_methods_code()
        self.struct_str_dispatch_code()
        self.enum_str_dispatch_code()
        self.sum_str_code()

    def bound_methods_code(self) -> None:
        """Emit uniform adapters so a bound method value has a stable signature."""
        for method in self.methods.values():
            if method.mutable:
                continue
            arity = len(method.params)
            self.emit(f"static Value {self.c_bind(method)}(Value recv, Value *args, long long argc) {{")
            self.indent += 1
            self.emit(f"if (argc != {arity}) return v_void();")
            if not arity:
                self.emit("(void)args;")
            values = ["recv"] + [f"args[{i}]" for i in range(arity)]
            self.emit(f"return {self.c_method(method)}({', '.join(values)});")
            self.indent -= 1
            self.emit("}")

    def enum_str_dispatch_code(self) -> None:
        self.emit("static Value v_enum_str_dispatch(long long eid, Value v) {")
        self.indent += 1
        self.emit("switch (eid) {")
        self.indent += 1
        for name, members in self.enums.items():
            eid = self.enum_ids[name]
            self.emit(f"case {eid}:")
            self.indent += 1
            self.emit("switch (v_to_i(v)) {")
            self.indent += 1
            for member, value in members:
                self.emit(f"case {int(value)}: return v_str({self.c_string(member)});")
            self.emit("default: break;")
            self.indent -= 1
            self.emit("}")
            self.emit("break;")
            self.indent -= 1
        self.emit('default: return v_str("<enum>");')
        self.indent -= 1
        self.emit("}")
        self.emit('return v_str("<enum>");')
        self.indent -= 1
        self.emit("}")

    def interfaces_code(self) -> None:
        """Emit tag-dispatched method tables for interface calls."""
        for iname, iface in self.interfaces.items():
            for want in iface.methods:
                sig = ", ".join(["Value recv"] +
                                [f"Value a{i}" for i in range(len(want.params))])
                fn = self.c_iface_method(iname, want.name)
                self.emit(f"static Value {fn}({sig}) {{")
                self.indent += 1
                self.emit("switch (recv.tag) {")
                self.indent += 1
                for sname in self.struct_defs:
                    if not sem.implements_interface(
                            sname, iface, self.methods, self.norm):
                        continue
                    sid = self.struct_ids[sname]
                    args = [f"a{i}" for i in range(len(want.params))]
                    recv = f"v_copy_{sid}(recv)"
                    call = (f"{self.c_method(self.methods[(sname, want.name)])}"
                            f"({', '.join([recv] + args)})")
                    self.emit(f"case {T_OBJ + sid}: return {call};")
                self.emit("default:")
                self.indent += 1
                self.emit("v_die(VMSG_IFACE_DISPATCH);")
                self.emit("return v_void();")
                self.indent -= 1
                self.indent -= 1
                self.emit("}")
                self.indent -= 1
                self.emit("}")

    def struct_str_dispatch_code(self) -> None:
        # Runtime bridge for values that only know their tag: arrays, maps and
        # nested container fields reach structs through `v_to_str`, which looks
        # up this dispatcher by sid. Explicit `str()` keeps precedence for a
        # read-only, zero-argument method returning `string`.
        self.emit("static Value v_struct_str_dispatch(long long sid, Value v) {")
        self.indent += 1
        self.emit("switch (sid) {")
        self.indent += 1
        for name in self.struct_defs:
            sid = self.struct_ids[name]
            self.emit(f"case {sid}: return {self.field_repr(name, 'v')};")
        self.emit('default: return v_str("<struct>");')
        self.indent -= 1
        self.emit("}")
        self.indent -= 1
        self.emit("}")

    def field_repr(self, ftype: str, expr: str, allow_explicit: bool = True) -> str:
        ftype = self.norm(ftype)
        if ftype in self.sum_types:
            return f"v_sum_str_{self.sum_ids[ftype]}({expr})"
        parts = fn_type_parts(ftype)
        if parts is not None:
            # Function values format as their signature, like official V.
            return f"v_str({self.c_string(fn_type_pretty(parts[0], parts[1]))})"
        if ftype in self.struct_defs:
            fsid = self.struct_ids[ftype]
            method = self.methods.get((ftype, "str"))
            if (allow_explicit and ftype != self.current_str_type
                    and method is not None and not method.mutable
                    and not method.params and method.ret == "string"):
                return f"fn_m_{fsid}_str({expr})"
            return f"v_auto_str_{fsid}({expr})"
        return f"v_to_str({expr})"

    def return_value(self, node: list) -> str:
        prefix = self.current_ret[:1] if self.current_ret[:1] in ("?", "!") else ""
        if not prefix:
            return self.value_for(self.current_ret, node)
        if self.type_of(node) == "none":
            return 'v_opt_err(v_str(""))'
        if self.type_of(node) == "error":
            return f"v_opt_err({self.expr(node)})"
        return f"v_opt_ok({self.value_for(self.current_ret[1:], node)})"

    def value_for(self, ftype: str, node: list) -> str:
        ftype = self.norm(ftype)
        if ftype.startswith("?") or ftype.startswith("!"):
            actual = self.type_of(node)
            if actual == "error":
                return f"v_opt_err({self.expr(node)})"
            if actual == "none":
                return self.expr(node)
            if actual[:1] in ("?", "!"):
                return self.expr(node)
            return f"v_opt_ok({self.value_for(ftype[1:], node)})"
        # Static string targets accept a struct operand and format it through
        # the same explicit-or-auto `.str()` selection used by print/str.
        if ftype == "string" and self.type_of(node) in self.struct_defs:
            return self.field_repr(self.type_of(node), self.expr(node))
        if ftype == "string" and self.type_of(node) in self.sum_types:
            return self.field_repr(self.type_of(node), self.expr(node))
        if ftype == "string":
            parts = fn_type_parts(self.norm(self.type_of(node)))
            if parts is not None:
                # Function values format as their signature, like official V.
                return f"v_str({self.c_string(fn_type_pretty(parts[0], parts[1]))})"
        return self.expr(node)

    def istr_part(self, node: list) -> str:
        """One interpolation part, always a string Value.

        A non-string part would otherwise fall through `value_for` unchanged,
        so `s := '${n}'` would store an int/float Value in a string variable and
        crash on the first `.len`/`.index`. Wrap everything that is not
        statically a string: `v_to_str` is the identity on strings.
        """
        rendered = self.value_for("string", node)
        if rendered != self.expr(node):
            return rendered
        if self.norm(self.type_of(node)) == "string":
            return rendered
        return f"v_to_str({rendered})"

    def istr_pure(self, node: list) -> bool:
        """True when a subexpression cannot call anything.

        Only effectful operands need pinning: where a literal or a variable
        read lands in the C expression makes no observable difference, so
        keeping it inline avoids a temporary per part.
        """
        tag = node[0] if node else ""
        if tag in ("str", "int", "bool", "float", "var", "enumval", "zero",
                   "fnzero", "none", "voidzero", "zeroopt", "zeroiface"):
            return True
        if tag in ("field", "len"):
            return self.istr_pure(node[1])
        return False

    def hoist(self, text: str, node: list, kind: str = "") -> str:
        """Pin an effectful operand into a statement of its own.

        C leaves the evaluation order of function arguments unspecified, so
        `v_add(f(), g())` may well call g() first (TinyCC goes left to right,
        GCC right to left).  Emitting `Value v_seq_1 = f();` before the
        enclosing statement fixes the source order, because the emitter
        appends lines where the expression is generated.  `kind` only labels
        the call site ("istr", "bin", "args", "elem", "values") for readers.

        The guard `no_hoist` covers the one position where an extra statement
        would change meaning: the right-hand side of `&&`/`||` is only
        evaluated when the left side allows it, so it stays inline.
        """
        if self.no_hoist or self.istr_pure(node):
            return text
        self.seq_id += 1
        temp = f"v_seq_{self.seq_id}"
        self.emit(f"Value {temp} = {text};")
        return temp

    def call_args(self, param_types: List[Tuple[str, str]], nodes: list,
                  defaults: Optional[Dict[int, list]] = None,
                  variadic: bool = False) -> List[str]:
        """Emit C arguments, filling omitted defaults and packing variadics.

        Variadic parameters are ordinary `[]T` arrays in the callee, so the
        extra arguments are packed into one with `v_arr_pack` (a Value array,
        not C varargs: `Value` is a 16-byte struct and TinyCC's Windows x64
        struct-varargs ABI is unreliable).  `xs...` passes the array through.
        """
        params = [ptype for _pname, ptype in param_types]
        defaults = defaults or {}
        nodes = list(nodes)
        spread = None
        if nodes and isinstance(nodes[-1], tuple) and nodes[-1] and nodes[-1][0] == "spread":
            spread = nodes.pop()[1]
        fixed = len(params) - (1 if variadic else 0)
        args: List[str] = []
        for index in range(fixed):
            if index < len(nodes):
                args.append(self.hoist(self.value_for(params[index], nodes[index]),
                                       nodes[index], "args"))
            else:
                expr = defaults.get(index)
                args.append(self.value_for(params[index], expr) if expr is not None
                            else self.zero_for(params[index]))
        if variadic:
            ptype = params[-1]
            elem = ptype[2:] if ptype.startswith("[]") else ptype
            if spread is not None:
                args.append(self.expr(spread))
            else:
                extra = nodes[fixed:]
                elems = [self.hoist(self.value_for(elem, node), node, "elem")
                         for node in extra]
                if elems:
                    args.append(f"v_arr_pack({len(elems)}, "
                                f"(Value[{len(elems)}]){{{', '.join(elems)}}})")
                else:
                    args.append("v_arr_pack(0, (Value *)0)")
        return args

    def args_for(self, param_types: List[Tuple[str, str]], nodes: list) -> List[str]:
        return [
            self.hoist(self.value_for(param_types[i][1] if i < len(param_types) else "", node),
                       node, "args")
            for i, node in enumerate(nodes)
        ]

    def declared_field_type(self, rtype: str, field: str) -> str:
        """Declared type of a direct field, or "" when there is none."""
        for fname, ftype in self.struct_defs.get(rtype, []):
            if fname == field:
                return ftype
        return ""

    def call_values(self, param_types: List[str], nodes: list) -> List[str]:
        """Emit call arguments for a signature known only as a type list."""
        return [self.hoist(self.value_for(ptype, arg), arg, "values")
                for ptype, arg in zip(param_types, nodes)]

    def string_arg(self, node: list) -> str:
        ftype = self.type_of(node)
        expr = self.expr(node)
        if ftype in self.struct_defs or ftype in self.sum_types:
            return self.field_repr(ftype, expr)
        parts = fn_type_parts(self.norm(ftype))
        if parts is not None:
            return f"v_str({self.c_string(fn_type_pretty(parts[0], parts[1]))})"
        return f"v_to_str({expr})"

    def print_arg(self, node: list) -> str:
        ftype = self.type_of(node)
        if ftype in self.struct_defs or ftype in self.sum_types:
            return self.field_repr(ftype, self.expr(node))
        parts = fn_type_parts(self.norm(ftype))
        if parts is not None:
            # Function values print as their signature, like official V.
            return f"v_str({self.c_string(fn_type_pretty(parts[0], parts[1]))})"
        return self.expr(node)

    def generated_methods_code(self) -> None:
        # Every struct gets an internal `.str()` helper. An explicit `str` method
        # shadows it for `p.str()`; nested fields use the explicit method only
        # when it is a read-only, zero-argument `string` function.
        for name, fields in self.struct_defs.items():
            if name not in self.auto_str:
                continue
            sid = self.struct_ids[name]
            label_name = self.struct_instances.display.get(name, name)
            empty = f"{label_name}{{}}"
            self.emit(f"Value v_auto_str_{sid}(Value v) {{")
            self.indent += 1
            self.emit(f"S_{sid} *p = (S_{sid} *)v.u.p;")
            self.emit(f"if (!p) return v_str({self.c_string(empty)});")
            if not fields:
                self.emit(f"return v_str({self.c_string(empty)});")
                self.indent -= 1
                self.emit("}")
                continue
            self.emit(f"Value out = v_str({self.c_string(label_name + '{')});")
            for index, (fname, ftype) in enumerate(fields):
                label = f"{fname}: "
                if index:
                    self.emit(f"out = v_add(out, v_str({self.c_string(', ')}));")
                self.emit(f"out = v_add(out, v_str({self.c_string(label)}));")
                self.emit(f"out = v_add(out, {self.field_repr(ftype, f'p->{self.c_field(fname)}')});")
            self.emit(f"return v_add(out, v_str({self.c_string('}')}));")
            self.indent -= 1
            self.emit("}")
        # Default `.del()`: reset every field to its type's zero value. This
        # releases the struct's references logically, but does not free the C
        # allocation itself: there is no ownership/GC yet and fields may alias.
        for name, fields in self.struct_defs.items():
            if name not in self.auto_del:
                continue
            sid = self.struct_ids[name]
            self.emit(f"Value v_auto_del_{sid}(Value v) {{")
            self.indent += 1
            self.emit(f"S_{sid} *p = (S_{sid} *)v.u.p;")
            self.emit("if (!p) return v_void();")
            for fname, ftype in fields:
                self.emit(f"p->{self.c_field(fname)} = {self.zero_for(ftype)};")
            self.emit("return v_void();")
            self.indent -= 1
            self.emit("}")

    def sum_str_code(self) -> None:
        """Per-sum-type formatter: `Name(Member{...})` built at runtime."""
        for name, variants in self.sum_types.items():
            sid = self.sum_ids[name]
            self.emit(f"Value v_sum_str_{sid}(Value v) {{")
            self.indent += 1
            self.emit(f"Value out = v_str({self.c_string(name + '(')});")
            self.emit("switch (v.tag) {")
            self.indent += 1
            for variant in variants:
                tag = self.field_tag(variant)
                self.emit(f"case {tag}: out = v_add(out, "
                          f"{self.field_repr(variant, 'v')}); break;")
            self.emit('default: out = v_add(out, v_to_str(v)); break;')
            self.indent -= 1
            self.emit("}")
            self.emit('return v_add(out, v_str(")"));')
            self.indent -= 1
            self.emit("}")

    def zero_code(self) -> None:
        self.emit("static Value v_zero(long long tag) {")
        self.indent += 1
        self.emit("switch (tag) {")
        self.indent += 1
        self.emit(f"case {T_ANYSUM}: return v_void();")
        self.emit("case 0: return v_int(0);")
        self.emit("case 1: return v_str(\"\");")
        self.emit("case 2: return v_bool(0);")
        self.emit("case 3: return v_arr_new();")
        self.emit("case 4: return v_map_new();")
        self.emit('case 5: return v_opt_err(v_str(""));')
        for tag in range(10, 18):
            self.emit(f"case {tag}: return v_int(0);")
        self.emit("case 18: return v_float_tag(0.0, 18);")
        self.emit("case 19: return v_float_tag(0.0, 19);")
        self.emit("case 22: return v_ptr(NULL);")
        for name, fields in self.struct_defs.items():
            sid = self.struct_ids[name]
            self.emit(f"case {T_OBJ + sid}: return v_new_{sid}();")
        for name, members in self.enums.items():
            tag = T_ENUM_BASE + self.enum_ids[name]
            first = members[0][1] if members else 0
            self.emit(f"case {tag}: return v_enum({tag}, {int(first)});")
        self.emit("default: return v_int(0);")
        self.indent -= 1
        self.emit("}")
        self.indent -= 1
        self.emit("}")

    def const_refs(self, node: object, out: List[str]) -> None:
        if isinstance(node, list):
            for item in node:
                self.const_refs(item, out)
            return
        if not isinstance(node, tuple):
            return
        if node[0] == "var" and str(node[1]) in self.const_exprs:
            out.append(str(node[1]))
        for item in node[1:]:
            if isinstance(item, (list, tuple)):
                self.const_refs(item, out)

    def const_order(self) -> List[str]:
        deps: Dict[str, List[str]] = {}
        for name, expr in self.const_exprs.items():
            refs: List[str] = []
            self.const_refs(expr, refs)
            deps[name] = [r for r in refs if r in self.const_exprs]
        pending = set(self.const_exprs)
        ready = sorted(n for n in pending if not deps[n])
        order: List[str] = []
        while pending and ready:
            name = ready.pop(0)
            if name not in pending:
                continue
            pending.remove(name)
            order.append(name)
            ready = sorted(n for n in pending
                           if all(d not in pending for d in deps[n]))
        if pending:
            self.err(msg("msg_const_cycle", chain=", ".join(sorted(pending))))
        return order

    def const_code(self) -> None:
        if not self.const_exprs:
            return
        order = self.const_order()
        for name in order:
            self.emit(f"static Value {self.c_name(name)};")
        self.emit("static void init_consts(void) {")
        self.indent += 1
        for name in order:
            self.emit(f"{self.c_name(name)} = {self.expr(self.const_exprs[name])};")
        self.indent -= 1
        self.emit("}")

    def fn_wrappers_code(self) -> None:
        """Emit one `(recv, args, argc)` adapter per user function."""
        for name, (params, _body) in self.funcs.items():
            if name.startswith("C."):
                continue
            if multi_return_types(self.func_returns.get(name, "")):
                continue
            self.emit(f"static Value {self.c_fnv(name)}(Value recv, Value *args, long long argc) {{")
            self.indent += 1
            self.emit("(void)recv;")
            self.emit("(void)argc;")
            call_args = ", ".join(f"args[{i}]" for i, _ in enumerate(params))
            self.emit(f"return {self.c_func(name)}({call_args});")
            self.indent -= 1
            self.emit("}")

    def program(self) -> str:
        # POSIX symbols (clock_gettime, getaddrinfo, pthread) need an explicit
        # request under strict -std=c99, which the test harness uses. These three
        # lines come before every include, so they also cover FFI headers.
        out = ["#if !defined(_WIN32) && !defined(_POSIX_C_SOURCE)",
               "#define _POSIX_C_SOURCE 200809L",
               "#endif",
               ""]
        out += [f"#include {inc}" for inc in self.includes]
        out.append('#include "funcs.c"')
        out.append("")
        # Forward declarations
        out.append("static Value v_zero(long long tag);")
        for name in self.struct_defs:
            sid = self.struct_ids[name]
            out.append(f"static Value v_new_{sid}(void);")
            out.append(f"static Value v_make_{sid}(" + ", ".join(f"Value a{i}" for i, _ in enumerate(self.struct_defs[name])) + ");")
        out.append("static Value v_cast(Value v, long long tag);")
        out.append("static Value v_to_str(Value v);")
        # Structs need runtime helpers, so they are emitted after the runtime
        # include; funcs.c provides all generic helpers and Value/Arr types.
        saved = self.out
        self.out = out
        self.structs_code()
        self.zero_code()
        self.const_code()
        # Function prototypes
        for name, (params, _) in self.funcs.items():
            sig = ", ".join("Value" for _ in params)
            outs = multi_return_types(self.func_returns.get(name, "")) or []
            sig = ", ".join(([sig] if sig else []) + [f"Value *" for _ in outs])
            self.emit(f"Value {self.c_func(name)}({sig or 'void'});")
        # Uniform function-value adapters, referenced from every function body.
        for name in self.funcs:
            if not name.startswith("C.") and not multi_return_types(
                    self.func_returns.get(name, "")):
                self.emit(f"static Value {self.c_fnv(name)}(Value, Value *, long long);")
        # Lambda thunks are discovered while their enclosing bodies are emitted,
        # so remember where their prototypes have to be spliced in.
        self.lambda_proto_at = len(self.out)
        # Bound-method adapters are defined after the method bodies but main
        # (an ordinary function) may reference them first.
        for method in self.methods.values():
            if not method.mutable:
                self.emit(f"static Value {self.c_bind(method)}(Value, Value *, long long);")
        # Functions
        for name, (params, body) in self.funcs.items():
            if name.startswith("C."):
                self.ffi_function(name, params)
            else:
                self.function(name, params, body)
        # Methods
        for method in self.methods.values():
            self.method_function(method)
        # Bound-method adapters need the method bodies declared above.
        self.bound_methods_code()
        # Lambda thunks only call functions already declared, so they can be
        # emitted after every user body and before main.
        protos = [f"static Value v_lam_{i}(Value, Value *, long long);"
                  for i in range(self.lambda_seq)]
        self.out[self.lambda_proto_at:self.lambda_proto_at] = protos
        self.out.extend(self.lambda_defs)
        self.fn_wrappers_code()
        # main wrapper
        self.emit("int main(int argc, char **argv) {")
        self.indent += 1
        self.emit("int i;")
        self.emit("g_argc = argc;")
        self.emit("g_argv = (char **)malloc(sizeof(char *) * (size_t)(g_argc + 1));")
        self.emit("if (!g_argv) return 2;")
        self.emit("g_argv[0] = argv[0];")
        self.emit("for (i = 1; i < argc; i++) g_argv[i] = argv[i];")
        self.emit("g_argv[g_argc] = 0;")
        self.emit("g_struct_str = v_struct_str_dispatch;")
        self.emit("g_enum_str = v_enum_str_dispatch;")
        if self.const_exprs:
            self.emit("init_consts();")
        self.emit("Value r = fn_main();")
        self.emit("return (int)v_to_i(r);")
        self.indent -= 1
        self.emit("}")
        text = "\n".join(self.out) + "\n"
        self.out = saved
        return text


def normalize_methods(methods: Dict[Tuple[str, str], MethodDecl],
                      aliases: Dict[str, str]) -> Dict[Tuple[str, str], MethodDecl]:
    out: Dict[Tuple[str, str], MethodDecl] = {}
    for (stype, name), method in methods.items():
        actual = resolve_type(stype, aliases)
        out[(actual, name)] = MethodDecl(
            actual, name, method.recv, method.mutable, method.params,
            [(p, resolve_type(t, aliases)) for p, t in method.param_types],
            resolve_type(method.ret, aliases), method.body,
            method.pointer, method.public, method.module,
            method.defaults, method.variadic,
        )
    return out


def normalize_interfaces(interfaces: Dict[str, InterfaceDecl],
                         aliases: Dict[str, str]) -> Dict[str, InterfaceDecl]:
    out: Dict[str, InterfaceDecl] = {}
    for name, iface in interfaces.items():
        out[name] = InterfaceDecl(
            name,
            [InterfaceMethod(m.name, m.params,
                             [(p, resolve_type(t, aliases))
                              for p, t in m.param_types],
                             resolve_type(m.ret, aliases))
             for m in iface.methods],
            iface.public, iface.module,
        )
    return out


def generate(src: str, source_path: str = "", optimize: bool = True,
             stats: Optional[viropt.Stats] = None,
             warnings: Optional[List[Tuple[Optional[Tuple[str, int]], str]]] = None,
             deps: Optional[List[str]] = None,
             ) -> str:
    source_name = source_path or "<input>"
    if source_path and Path(source_path).is_file():
        try:
            loaded = modules.load(source_path)
        except ValueError as exc:
            if not hasattr(exc, "pos"):
                exc.pos = (source_path, 0)
            raise
        if deps is not None:
            # Every file the front end actually read is a dependency of the
            # generated C; the build cache revalidates this list on a hit.
            deps.extend(str(Path(p).resolve()) for p in loaded.sources)
            root, has_vmod = modules.project_root(source_path)
            if has_vmod:
                deps.append(str((root / "v.mod").resolve()))
        funcs = loaded.funcs
        structs = loaded.structs
        func_params = loaded.func_params
        func_returns = loaded.func_returns
        methods = loaded.methods
        interfaces = loaded.interfaces
        const_exprs = loaded.const_exprs
        type_aliases = loaded.type_aliases
        enums = loaded.enums
        sum_types = loaded.sum_types
        generic_funcs = loaded.generic_funcs
        generic_structs = loaded.generic_structs
        generic_methods = loaded.generic_methods
        func_defaults = loaded.func_defaults
        func_variadic = loaded.func_variadic
        spans = loaded.spans
        sources = loaded.sources
        func_spans = loaded.func_spans
        method_spans = loaded.method_spans
        decl_spans = loaded.decl_spans
        imports = loaded.imports
        used_imports = loaded.used_imports
        field_meta = loaded.field_meta
        includes = loaded.includes
    else:
        parser = Parser(lex(src, source_name), source_name)
        funcs = parser.parse_program()
        structs = parser.structs
        func_params = parser.func_params
        func_returns = parser.func_returns
        methods = parser.methods
        interfaces = parser.interfaces
        const_exprs = parser.const_exprs
        type_aliases = parser.type_aliases
        enums = parser.enums
        sum_types = parser.sum_types
        generic_funcs = parser.generic_funcs
        generic_structs = parser.generic_structs
        generic_methods = parser.generic_methods
        func_defaults = parser.func_defaults
        func_variadic = parser.func_variadic
        spans = parser.spans
        sources = {source_name: src}
        func_spans = parser.func_spans
        method_spans = parser.method_spans
        decl_spans = parser.decl_spans
        imports = [
            (module, alias, parser.import_spans.get(alias, (source_name, 0)))
            for module, alias in parser.imports
        ]
        used_imports = {(source_name, alias) for alias in parser.used_imports}
        field_meta = parser.field_meta
        includes = parser.includes
    if "main" not in funcs:
        raise ValueError(msg("msg_nomain"))
    methods = normalize_methods(methods, type_aliases)
    interfaces = normalize_interfaces(interfaces, type_aliases)
    const_types, collected = sem.check_program(
        funcs, structs, func_params, func_returns,
        methods, const_exprs, type_aliases, enums,
        spans, sources, func_spans, method_spans,
        decl_spans, imports, used_imports, interfaces, field_meta, sum_types,
        generic_funcs, generic_structs, generic_methods,
        func_defaults, func_variadic)
    if warnings is not None:
        warnings.extend(collected)
    if optimize:
        funcs = viropt.optimize_functions(funcs, stats)
        methods = viropt.optimize_methods(methods, stats)
    return CGen(funcs, structs, source_path, methods,
                func_params, func_returns, const_exprs, const_types,
                type_aliases, enums, interfaces, field_meta,
                includes=includes, sum_types=sum_types,
                generics=generic_funcs,
                generic_structs=generic_structs,
                generic_methods=generic_methods,
                func_defaults=func_defaults,
                func_variadic=func_variadic).program()


def main() -> int:
    usage = ("usage: vtcc.py <file.v> [-o out.c] [--check] [--no-opt] [--stats] "
             "[--deps-out file] [--no-cache]")
    args = sys.argv[1:]
    if not args or args[0] in ("-h", "--help"):
        print(usage, file=sys.stderr)
        return 2
    src_path = args[0]
    out_path: Optional[str] = None
    deps_path: Optional[str] = None
    check = False
    optimize = True
    show_stats = False
    no_cache = False
    i = 1
    while i < len(args):
        if args[i] == "-o" and i + 1 < len(args):
            out_path = args[i + 1]
            i += 2
        elif args[i] == "--deps-out" and i + 1 < len(args):
            deps_path = args[i + 1]
            i += 2
        elif args[i] == "--check":
            check = True
            i += 1
        elif args[i] == "--no-opt":
            optimize = False
            i += 1
        elif args[i] == "--stats":
            show_stats = True
            i += 1
        elif args[i] == "--no-cache":
            no_cache = True
            i += 1
        else:
            print(usage, file=sys.stderr)
            return 2
    out = Path(out_path) if out_path else None
    # A hit cannot replay --stats output or a warning, so those runs bypass the
    # cache entirely (see vcache's docstring for the full rule).
    cache_on = (out is not None and not check and not show_stats
                and not no_cache and vcache.enabled())
    cache_root = vcache.cache_root()
    cache_key = ""
    if cache_on:
        cache_key = vcache.build_key(
            vcache.C_KIND, Path(src_path), {"opt": "1" if optimize else "0"})
        entry = vcache.lookup(cache_root, vcache.C_KIND, cache_key)
        if entry is not None:
            vcache.restore(entry, out)
            if deps_path:
                Path(deps_path).write_text(
                    "\n".join(vcache.deps_of(entry)) + "\n", encoding="utf-8")
            return 0
    try:
        with open(src_path, "r", encoding="utf-8") as f:
            src = f.read()
        stats = viropt.Stats()
        collected: List[Tuple[Optional[Tuple[str, int]], str]] = []
        deps: List[str] = []
        code = generate(src, src_path, optimize=optimize, stats=stats,
                        warnings=collected, deps=deps)
        warn_text = ""
        for pos, text in collected:
            line = format_position(pos) + msg("vc_warning") + text + "\n"
            warn_text += line
            sys.stderr.write(line)
        if show_stats:
            print(f"vtcc: ir {stats}", file=sys.stderr)
        if check:
            return 0
        if out is not None:
            out.parent.mkdir(parents=True, exist_ok=True)
            with open(out, "w", encoding="utf-8", newline="\n") as f:
                f.write(code)
            # Keep the include literal: generated C says #include "funcs.c".
            # The runtime is trimmed to the helpers this program can reach, so
            # TinyCC (which has no per-function dead code elimination) does not
            # drag the whole catalog into every binary.
            runtime = rt_trim.trim_runtime(
                FUNCS_C.read_text(encoding="utf-8"), code)[0]
            runtime_out = out.with_name("funcs.c")
            messages_out = out.with_name("messages.h")
            with open(runtime_out, "w", encoding="utf-8", newline="\n") as f:
                f.write(runtime)
            shutil.copyfile(MESSAGES_H, messages_out)
            if cache_on:
                vcache.store(cache_root, vcache.C_KIND, cache_key,
                             [(vcache.MAIN_ARTIFACT, out),
                              ("funcs.c", runtime_out),
                              ("messages.h", messages_out)],
                             deps, stderr=warn_text)
        else:
            sys.stdout.write(code)
        if deps_path and deps:
            Path(deps_path).write_text("\n".join(deps) + "\n", encoding="utf-8")
    except (ValueError, OSError) as exc:
        print(format_diagnostic(exc) + msg("vc_prefix") + str(exc), file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())

