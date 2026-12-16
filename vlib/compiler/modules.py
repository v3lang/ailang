"""C-only module loader and name resolver.

The parser still produces one AST per source file.  This module discovers the
import graph, parses every file, qualifies declarations by module, rewrites
references, and hands the merged program to sem/CGen.  The legacy interpreter,
AOT and `vgen` intentionally do not use this path.
"""

from __future__ import annotations

import re
from dataclasses import dataclass, field
from pathlib import Path
from typing import Dict, List, Optional, Set, Tuple

import front as vc


@dataclass
class ParsedFile:
    path: Path
    parser: vc.Parser
    funcs: Dict[str, Tuple[List[str], list]]


@dataclass
class ModuleInfo:
    name: str
    files: List[ParsedFile] = field(default_factory=list)


@dataclass
class LoadedProgram:
    funcs: Dict[str, Tuple[List[str], list]]
    structs: Dict[str, List[Tuple[str, str]]]
    func_params: Dict[str, List[Tuple[str, str]]]
    func_returns: Dict[str, str]
    methods: Dict[Tuple[str, str], vc.MethodDecl]
    module: str
    modules: List[str]
    const_exprs: Dict[str, list] = field(default_factory=dict)
    type_aliases: Dict[str, str] = field(default_factory=dict)
    enums: Dict[str, List[Tuple[str, int]]] = field(default_factory=dict)
    spans: Dict[int, Tuple[str, int]] = field(default_factory=dict)
    sources: Dict[str, str] = field(default_factory=dict)
    func_spans: Dict[str, Tuple[str, int]] = field(default_factory=dict)
    method_spans: Dict[Tuple[str, str], Tuple[str, int]] = field(default_factory=dict)
    decl_spans: Dict[Tuple[str, str], Tuple[str, int]] = field(default_factory=dict)
    imports: List[Tuple[str, str, Tuple[str, int]]] = field(default_factory=list)
    used_imports: set = field(default_factory=set)
    interfaces: Dict[str, vc.InterfaceDecl] = field(default_factory=dict)
    field_meta: Dict[Tuple[str, str], vc.FieldMeta] = field(default_factory=dict)
    includes: List[str] = field(default_factory=list)
    sum_types: Dict[str, List[str]] = field(default_factory=dict)
    generic_funcs: Dict[str, vc.GenericFunc] = field(default_factory=dict)
    generic_structs: Dict[str, vc.GenericStruct] = field(default_factory=dict)
    generic_methods: Dict[Tuple[str, str], vc.MethodDecl] = field(default_factory=dict)
    func_defaults: Dict[str, Dict[int, list]] = field(default_factory=dict)
    func_variadic: Dict[str, bool] = field(default_factory=dict)


def _split_map_type(t: str) -> Optional[Tuple[str, str]]:
    if not t.startswith("map[") or not t.endswith("]"):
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


def _static_type_text(node: object) -> str:
    """Return `Point` or `foo.Point` for a type-qualified call receiver."""
    while isinstance(node, tuple):
        if node[0] == "var":
            return str(node[1])
        if node[0] == "field":
            base = _static_type_text(node[1])
            if base:
                return base + "." + str(node[2])
            return ""
        return ""
    return ""


def _find_project_root(entry: Path) -> Tuple[Path, bool]:
    for parent in (entry.parent, *entry.parent.parents):
        vmod = parent / "v.mod"
        if vmod.is_file():
            return parent, True
    return entry.parent, False


def _check_vmod(root: Path) -> None:
    vmod = root / "v.mod"
    if not vmod.is_file():
        return
    text = vmod.read_text(encoding="utf-8")
    match = re.search(r"name\s*:\s*['\"]([^'\"]*)['\"]", text)
    if match is None:
        raise ValueError(vc.msg("msg_module_vmod"))
    if not match.group(1).strip():
        raise ValueError(vc.msg("msg_module_vmod_name"))


def project_root(entry_path: str) -> Tuple[Path, bool]:
    """Project root of an entry file and whether that root has a `v.mod`.

    Public wrapper used by the build cache to track `v.mod` as a dependency.
    """
    return _find_project_root(Path(entry_path).resolve())


class Loader:
    def __init__(self, entry_path: str, stdlib_root: Optional[Path] = None,
                 cwd: Optional[Path] = None) -> None:
        self.entry_arg = entry_path
        self.entry = Path(entry_path).resolve()
        self.root, self.has_vmod = _find_project_root(self.entry)
        self.module_root = self.root / "modules"
        self.stdlib_root = (
            Path(stdlib_root).resolve() if stdlib_root is not None
            else Path(__file__).resolve().parents[1]
        )
        self.cwd = Path(cwd).resolve() if cwd is not None else Path.cwd().resolve()
        self.modules: Dict[str, ModuleInfo] = {}
        self.status: Dict[str, str] = {}
        self.stack: List[str] = []
        self.parse_cache: Dict[Path, ParsedFile] = {}
        self.sources: Dict[str, str] = {}

    # ---------------------------------------------------------------- discovery
    def _module_files(self, name: str) -> List[Path]:
        rel = Path(*name.split("."))
        # Lookup order: stdlib vlib, current directory, project root. The
        # modules/ subdirectories and the entry directory are retained as
        # compatibility fallbacks after the three primary roots.
        candidates = [
            self.stdlib_root / rel,
            self.cwd / rel,
            self.root / rel,
            self.entry.parent / rel,
            self.module_root / rel,
            self.entry.parent / "modules" / rel,
            self.cwd / "modules" / rel,
        ]
        seen: Set[Path] = set()
        found_dir = False
        for directory in candidates:
            directory = directory.resolve()
            if not directory.is_dir() or directory in seen:
                continue
            seen.add(directory)
            found_dir = True
            files = sorted(p for p in directory.glob("*.v") if p.is_file())
            if files:
                return files
        for base in (self.stdlib_root, self.cwd, self.root, self.entry.parent):
            single = base / (str(rel) + ".v")
            if single.is_file():
                return [single]
        if found_dir:
            raise ValueError(vc.msg("msg_module_empty", name=name))
        raise ValueError(vc.msg("msg_module_missing", name=name))

    def _parse_file(self, path: Path) -> ParsedFile:
        path = path.resolve()
        cached = self.parse_cache.get(path)
        if cached is not None:
            return cached
        src = path.read_text(encoding="utf-8")
        self.sources[str(path)] = src
        parser = vc.Parser(vc.lex(src, str(path)), str(path))
        funcs = parser.parse_program()
        parsed = ParsedFile(path, parser, funcs)
        self.parse_cache[path] = parsed
        return parsed

    def _load_module(self, name: str, files: Optional[List[Path]] = None) -> ModuleInfo:
        if self.status.get(name) == "visiting":
            chain = " -> ".join(self.stack + [name])
            raise ValueError(vc.msg("msg_module_cycle", chain=chain))
        if self.status.get(name) == "loaded":
            return self.modules[name]
        self.status[name] = "visiting"
        self.stack.append(name)
        if files is None:
            files = self._module_files(name)
        info = ModuleInfo(name)
        self.modules[name] = info
        for path in files:
            parsed = self._parse_file(path)
            if parsed.parser.module != name:
                raise ValueError(vc.msg("msg_module_mixed", name=name,
                                        file=str(path), actual=parsed.parser.module))
            info.files.append(parsed)
            for dep, _alias in parsed.parser.imports:
                self._load_module(dep)
        self.stack.pop()
        self.status[name] = "loaded"
        return info

    def load(self) -> LoadedProgram:
        if self.has_vmod:
            _check_vmod(self.root)
        entry_file = self._parse_file(self.entry)
        if entry_file.parser.module != "main":
            raise ValueError(vc.msg("msg_module_entry_main"))
        main_files = [self.entry]
        if self.has_vmod:
            for path in sorted(self.entry.parent.glob("*.v")):
                if path.resolve() != self.entry:
                    main_files.append(path)
        main = self._load_module("main", main_files)
        if not any("main" in parsed.funcs for parsed in main.files):
            raise ValueError(vc.msg("msg_nomain"))
        return self._merge()

    # ---------------------------------------------------------------- merge/resolve
    def _qualify(self, module: str, name: str) -> str:
        if name.startswith("C."):
            return name
        return name if module == "main" else f"{module}.{name}"

    def _merge(self) -> LoadedProgram:
        module_names: Dict[str, Set[str]] = {}
        module_structs: Dict[str, Set[str]] = {}
        module_enums: Dict[str, Set[str]] = {}
        module_types: Dict[str, Set[str]] = {}
        module_consts: Dict[str, Set[str]] = {}
        module_interfaces: Dict[str, Set[str]] = {}
        exports: Dict[str, Set[str]] = {}
        export_structs: Dict[str, Set[str]] = {}
        export_enums: Dict[str, Set[str]] = {}
        export_types: Dict[str, Set[str]] = {}
        export_consts: Dict[str, Set[str]] = {}
        export_interfaces: Dict[str, Set[str]] = {}
        includes_all: List[str] = []
        for name, info in self.modules.items():
            funcs: Set[str] = set()
            structs: Set[str] = set()
            enums: Set[str] = set()
            types: Set[str] = set()
            consts: Set[str] = set()
            interfaces: Set[str] = set()
            for parsed in info.files:
                funcs.update(parsed.funcs)
                funcs.update(parsed.parser.generic_funcs)
                structs.update(parsed.parser.structs)
                structs.update(parsed.parser.generic_structs)
                enums.update(parsed.parser.enums)
                types.update(parsed.parser.type_aliases)
                types.update(parsed.parser.sum_types)
                consts.update(parsed.parser.const_exprs)
                interfaces.update(parsed.parser.interfaces)
                for inc in parsed.parser.includes:
                    if inc not in includes_all:
                        includes_all.append(inc)
            module_names[name] = funcs
            module_structs[name] = structs
            module_enums[name] = enums
            module_types[name] = types
            module_consts[name] = consts
            module_interfaces[name] = interfaces
            exports[name] = set()
            export_structs[name] = set()
            export_enums[name] = set()
            export_types[name] = set()
            export_consts[name] = set()
            export_interfaces[name] = set()
            for parsed in info.files:
                exports[name].update(parsed.parser.pub_funcs)
                export_structs[name].update(parsed.parser.pub_structs)
                export_enums[name].update(parsed.parser.pub_enums)
                export_types[name].update(parsed.parser.pub_types)
                export_consts[name].update(parsed.parser.pub_consts)
                export_interfaces[name].update(parsed.parser.pub_interfaces)

        funcs_all: Dict[str, Tuple[List[str], list]] = {}
        func_defaults_all: Dict[str, Dict[int, list]] = {}
        func_variadic_all: Dict[str, bool] = {}
        structs_all: Dict[str, List[Tuple[str, str]]] = {}
        params_all: Dict[str, List[Tuple[str, str]]] = {}
        returns_all: Dict[str, str] = {}
        methods_all: Dict[Tuple[str, str], vc.MethodDecl] = {}
        consts_all: Dict[str, list] = {}
        aliases_all: Dict[str, str] = {}
        sum_types_all: Dict[str, List[str]] = {}
        generics_all: Dict[str, vc.GenericFunc] = {}
        generic_structs_all: Dict[str, vc.GenericStruct] = {}
        generic_methods_all: Dict[Tuple[str, str], vc.MethodDecl] = {}
        enums_all: Dict[str, List[Tuple[str, int]]] = {}
        interfaces_all: Dict[str, vc.InterfaceDecl] = {}
        field_meta_all: Dict[Tuple[str, str], vc.FieldMeta] = {}
        spans_all: Dict[int, Tuple[str, int]] = {}
        func_spans_all: Dict[str, Tuple[str, int]] = {}
        method_spans_all: Dict[Tuple[str, str], Tuple[str, int]] = {}
        decl_spans_all: Dict[Tuple[str, str], Tuple[str, int]] = {}
        imports_all: List[Tuple[str, str, Tuple[str, int]]] = []
        used_imports_all: set = set()

        for module, info in self.modules.items():
            local_funcs = module_names[module]
            local_structs = module_structs[module]
            local_enums = module_enums[module]
            local_types = module_types[module]
            local_consts = module_consts[module]
            for parsed in info.files:
                for imported, alias in parsed.parser.imports:
                    span = parsed.parser.import_spans.get(
                        alias, (str(parsed.path), 0))
                    imports_all.append((imported, alias, span))
                used_imports_all.update(
                    (str(parsed.path), alias)
                    for alias in parsed.parser.used_imports
                )
                resolver = Resolver(module, parsed.parser.import_aliases,
                                    local_funcs, local_structs, local_enums,
                                    local_types, local_consts, exports,
                                    export_structs, export_enums, export_types,
                                    export_consts, module_structs, module_enums,
                                    module_types, module_consts,
                                    parsed.parser.spans, spans_all,
                                    local_interfaces=module_interfaces[module],
                                    export_interfaces=export_interfaces,
                                    all_interfaces=module_interfaces,
                                    all_funcs=module_names)
                for cname, cexpr in parsed.parser.const_exprs.items():
                    qname = self._qualify(module, cname)
                    if qname in consts_all:
                        raise ValueError(vc.msg("msg_module_dup_decl", name=qname,
                                                module=module))
                    consts_all[qname] = resolver.expr(cexpr)
                    span = parsed.parser.decl_spans.get(("const", cname))
                    if span:
                        decl_spans_all[("const", qname)] = span
                for tname, target in parsed.parser.type_aliases.items():
                    qname = self._qualify(module, tname)
                    if qname in aliases_all:
                        raise ValueError(vc.msg("msg_module_dup_decl", name=qname,
                                                module=module))
                    aliases_all[qname] = resolver.type_name(target)
                    span = parsed.parser.decl_spans.get(("type", tname))
                    if span:
                        decl_spans_all[("type", qname)] = span
                for tname, variants in parsed.parser.sum_types.items():
                    qname = self._qualify(module, tname)
                    if qname in sum_types_all or qname in aliases_all:
                        raise ValueError(vc.msg("msg_module_dup_decl", name=qname,
                                                module=module))
                    sum_types_all[qname] = [
                        resolver.type_name(variant) for variant in variants
                    ]
                    span = parsed.parser.decl_spans.get(("type", tname))
                    if span:
                        decl_spans_all[("type", qname)] = span
                for ename, members in parsed.parser.enums.items():
                    qname = self._qualify(module, ename)
                    if qname in enums_all:
                        raise ValueError(vc.msg("msg_module_dup_decl", name=qname,
                                                module=module))
                    enums_all[qname] = members
                    span = parsed.parser.decl_spans.get(("enum", ename))
                    if span:
                        decl_spans_all[("enum", qname)] = span
                for iname, iface in parsed.parser.interfaces.items():
                    qname = self._qualify(module, iname)
                    if qname in interfaces_all:
                        raise ValueError(vc.msg("msg_module_dup_decl", name=qname,
                                                module=module))
                    interfaces_all[qname] = vc.InterfaceDecl(
                        qname,
                        [vc.InterfaceMethod(
                            method.name,
                            list(method.params),
                            [(pname, resolver.type_name(ptype))
                             for pname, ptype in method.param_types],
                            resolver.type_name(method.ret),
                        ) for method in iface.methods],
                        iface.public,
                        module,
                    )
                    span = parsed.parser.decl_spans.get(("interface", iname))
                    if span:
                        decl_spans_all[("interface", qname)] = span
                for name, (params, body) in parsed.funcs.items():
                    qname = self._qualify(module, name)
                    if qname in funcs_all:
                        raise ValueError(vc.msg("msg_module_dup_decl", name=qname,
                                                module=module))
                    span = parsed.parser.func_spans.get(name)
                    if span:
                        func_spans_all[qname] = span
                    typed = parsed.parser.func_params.get(name, [(p, "") for p in params])
                    params_all[qname] = [
                        (pname, resolver.type_name(ptype)) for pname, ptype in typed
                    ]
                    returns_all[qname] = resolver.type_name(
                        parsed.parser.func_returns.get(name, "")
                    )
                    funcs_all[qname] = (params, resolver.expr(body))
                    defaults = parsed.parser.func_defaults.get(name)
                    if defaults:
                        func_defaults_all[qname] = {
                            index: resolver.expr(expr)
                            for index, expr in defaults.items()
                        }
                    if parsed.parser.func_variadic.get(name):
                        func_variadic_all[qname] = True
                for gname, gen in parsed.parser.generic_funcs.items():
                    qname = self._qualify(module, gname)
                    if qname in generics_all or qname in funcs_all:
                        raise ValueError(vc.msg("msg_module_dup_decl", name=qname,
                                                module=module))
                    generics_all[qname] = vc.GenericFunc(
                        qname,
                        list(gen.tparams),
                        list(gen.params),
                        [(pname, resolver.type_name(ptype))
                         for pname, ptype in gen.param_types],
                        resolver.type_name(gen.ret),
                        resolver.expr(gen.body),
                        gen.public,
                        module,
                    )
                for sname, fields in parsed.parser.structs.items():
                    qname = self._qualify(module, sname)
                    if qname in structs_all:
                        raise ValueError(vc.msg("msg_module_dup_decl", name=qname,
                                                module=module))
                    structs_all[qname] = [
                        (fname, resolver.type_name(ftype)) for fname, ftype in fields
                    ]
                    for fname, _ftype in fields:
                        meta = parsed.parser.field_meta.get((sname, fname))
                        if meta is not None:
                            field_meta_all[(qname, fname)] = vc.FieldMeta(
                                meta.public, meta.mutable, meta.embed, module)
                    span = parsed.parser.decl_spans.get(("struct", sname))
                    if span:
                        decl_spans_all[("struct", qname)] = span
                for gsname, gstruct in parsed.parser.generic_structs.items():
                    qname = self._qualify(module, gsname)
                    if qname in generic_structs_all or qname in structs_all:
                        raise ValueError(vc.msg("msg_module_dup_decl", name=qname,
                                                module=module))
                    generic_structs_all[qname] = vc.GenericStruct(
                        qname,
                        list(gstruct.tparams),
                        [(fname, resolver.type_name(ftype))
                         for fname, ftype in gstruct.fields],
                        gstruct.public,
                        module,
                    )
                    for fname, _ftype in gstruct.fields:
                        meta = parsed.parser.field_meta.get((gsname, fname))
                        if meta is not None:
                            field_meta_all[(qname, fname)] = vc.FieldMeta(
                                meta.public, meta.mutable, meta.embed, module)
                    span = parsed.parser.decl_spans.get(("struct", gsname))
                    if span:
                        decl_spans_all[("struct", qname)] = span
                for key, method in parsed.parser.methods.items():
                    stype, mname = key
                    qstruct = resolver.type_name(stype)
                    qkey = (qstruct, mname)
                    if qkey in methods_all:
                        raise ValueError(vc.msg("msg_module_dup_decl",
                                                name=f"{qstruct}.{mname}",
                                                module=module))
                    span = parsed.parser.method_spans.get(key)
                    if span:
                        method_spans_all[qkey] = span
                        decl_spans_all[("method", f"{qstruct}.{mname}")] = span
                    params_all[f"{qstruct}.{mname}"] = [
                        (pname, resolver.type_name(ptype))
                        for pname, ptype in method.param_types
                    ]
                    method_defaults = {
                        index: resolver.expr(expr)
                        for index, expr in (method.defaults or {}).items()
                    }
                    methods_all[qkey] = vc.MethodDecl(
                        qstruct, mname, method.recv, method.mutable,
                        method.params,
                        [(p, resolver.type_name(t)) for p, t in method.param_types],
                        resolver.type_name(method.ret),
                        resolver.expr(method.body),
                        method.pointer,
                        method.public,
                        module,
                        method_defaults,
                        method.variadic,
                    )
                for key, method in parsed.parser.generic_methods.items():
                    gbase, mname = key
                    qstruct = resolver.type_name(method.struct)
                    qkey = (qstruct, mname)
                    if qkey in generic_methods_all or qkey in methods_all:
                        raise ValueError(vc.msg("msg_module_dup_decl",
                                                name=f"{qstruct}.{mname}",
                                                module=module))
                    span = parsed.parser.method_spans.get(key)
                    if span:
                        method_spans_all[qkey] = span
                        decl_spans_all[("method", f"{qstruct}.{mname}")] = span
                    generic_methods_all[qkey] = vc.MethodDecl(
                        qstruct, mname, method.recv, method.mutable,
                        method.params,
                        [(p, resolver.type_name(t)) for p, t in method.param_types],
                        resolver.type_name(method.ret),
                        resolver.expr(method.body),
                        method.pointer,
                        method.public,
                        module,
                    )
        return LoadedProgram(funcs_all, structs_all, params_all, returns_all,
                             methods_all, self.modules["main"].files[0].parser.module,
                             sorted(self.modules), consts_all, aliases_all,
                             enums_all, spans_all, dict(self.sources),
                             func_spans_all, method_spans_all, decl_spans_all,
                             imports_all, used_imports_all, interfaces_all,
                             field_meta_all, includes=includes_all,
                             sum_types=sum_types_all,
                             generic_funcs=generics_all,
                             generic_structs=generic_structs_all,
                             generic_methods=generic_methods_all,
                             func_defaults=func_defaults_all,
                             func_variadic=func_variadic_all)


class Resolver:
    def __init__(self, module: str, aliases: Dict[str, str],
                 local_funcs: Set[str], local_structs: Set[str],
                 local_enums: Set[str], local_types: Set[str],
                 local_consts: Set[str],
                 exports: Dict[str, Set[str]],
                 export_structs: Dict[str, Set[str]],
                 export_enums: Dict[str, Set[str]],
                 export_types: Dict[str, Set[str]],
                 export_consts: Dict[str, Set[str]],
                 all_structs: Dict[str, Set[str]],
                 all_enums: Dict[str, Set[str]],
                 all_types: Dict[str, Set[str]],
                 all_consts: Dict[str, Set[str]],
                 spans_in: Optional[Dict[int, Tuple[str, int]]] = None,
                 spans_out: Optional[Dict[int, Tuple[str, int]]] = None,
                 local_interfaces: Optional[Set[str]] = None,
                 export_interfaces: Optional[Dict[str, Set[str]]] = None,
                 all_interfaces: Optional[Dict[str, Set[str]]] = None,
                 all_funcs: Optional[Dict[str, Set[str]]] = None) -> None:
        self.module = module
        self.aliases = aliases
        self.local_funcs = local_funcs
        self.local_structs = local_structs
        self.local_enums = local_enums
        self.local_types = local_types
        self.local_consts = local_consts
        self.local_interfaces = local_interfaces or set()
        self.exports = exports
        self.export_structs = export_structs
        self.export_enums = export_enums
        self.export_types = export_types
        self.export_consts = export_consts
        self.export_interfaces = export_interfaces or {}
        self.all_structs = all_structs
        self.all_enums = all_enums
        self.all_types = all_types
        self.all_consts = all_consts
        self.all_interfaces = all_interfaces or {}
        self.all_funcs = all_funcs or {}
        self.spans_in = spans_in or {}
        self.spans_out = spans_out if spans_out is not None else {}

    def qualified_name(self, module: str, name: str) -> str:
        return name if module == "main" else f"{module}.{name}"

    def _module_for(self, prefix: str) -> str:
        actual = self.aliases.get(prefix)
        if actual is None:
            raise ValueError(vc.msg("msg_module_not_imported", name=prefix))
        return actual

    def type_name(self, t: str) -> str:
        if not t:
            return t
        multi = vc.multi_return_types(t)
        if multi is not None:
            return vc.multi_return_text([self.type_name(part) for part in multi])
        fn_parts = vc.fn_type_parts(t)
        if fn_parts is not None:
            # `fn(veb.Ctx)http.Response`：函数类型要先递归到参数与返回值，
            # 否则下游会把它当成带点的类型名，报 "module `fn(veb` is not imported"。
            fn_params, fn_ret = fn_parts
            return vc.fn_type_text([self.type_name(p) for p in fn_params],
                                   self.type_name(fn_ret))
        if t.startswith("[]"):
            return "[]" + self.type_name(t[2:])
        fixed = vc.fixed_array_parts(t)
        if fixed:
            return f"[{fixed[0]}]{self.type_name(fixed[1])}"
        mapped = _split_map_type(t)
        if mapped:
            return f"map[{self.type_name(mapped[0])}]{self.type_name(mapped[1])}"
        args_at = -1
        for i, ch in enumerate(t):
            if ch == "[":
                args_at = i
                break
        if args_at > 0:
            parsed_args = vc.type_args_at(t, args_at)
            if parsed_args is not None and parsed_args[1] == len(t):
                base = self.type_name(t[:args_at])
                args = ",".join(self.type_name(arg) for arg in parsed_args[0])
                return f"{base}[{args}]"
        if "." in t:
            if t.startswith(self.module + "."):
                leaf = t[len(self.module) + 1:]
                return self.qualified_name(self.module, leaf)
            for alias, actual in self.aliases.items():
                if t.startswith(alias + "."):
                    leaf = t[len(alias) + 1:]
                    if leaf in self.export_structs.get(actual, set()):
                        return f"{actual}.{leaf}"
                    if leaf in self.all_structs.get(actual, set()):
                        raise ValueError(vc.msg("msg_module_private_struct",
                                                module=actual, name=leaf))
                    if leaf in self.export_enums.get(actual, set()):
                        return f"{actual}.{leaf}"
                    if leaf in self.all_enums.get(actual, set()):
                        raise ValueError(vc.msg("msg_module_private_enum",
                                                module=actual, name=leaf))
                    if leaf in self.export_types.get(actual, set()):
                        return f"{actual}.{leaf}"
                    if leaf in self.all_types.get(actual, set()):
                        raise ValueError(vc.msg("msg_module_private_type",
                                                module=actual, name=leaf))
                    if leaf in self.export_interfaces.get(actual, set()):
                        return f"{actual}.{leaf}"
                    if leaf in self.all_interfaces.get(actual, set()):
                        raise ValueError(vc.msg("msg_module_private_interface",
                                                module=actual, name=leaf))
                    raise ValueError(vc.msg("msg_module_private_type",
                                            module=actual, name=leaf))
            raise ValueError(vc.msg("msg_module_not_imported",
                                    name=t.split(".", 1)[0]))
        if t in self.local_structs or t in self.local_enums or t in self.local_types:
            return self.qualified_name(self.module, t)
        if t in self.local_interfaces:
            return self.qualified_name(self.module, t)
        return t

    def call_name(self, name: str) -> str:
        if name.startswith("C."):
            return name
        if "." in name:
            if name.startswith(self.module + "."):
                member = name[len(self.module) + 1:]
                return self.qualified_name(self.module, member)
            for alias, actual in self.aliases.items():
                if name.startswith(alias + "."):
                    member = name[len(alias) + 1:]
                    if actual == self.module:
                        return self.qualified_name(actual, member)
                    if member in self.export_types.get(actual, set()):
                        # Sum type constructors are declared with `pub type`.
                        return f"{actual}.{member}"
                    if member in self.all_types.get(actual, set()):
                        raise ValueError(vc.msg("msg_module_private_type",
                                                module=actual, name=member))
                    if member not in self.exports.get(actual, set()):
                        raise ValueError(vc.msg("msg_module_private_fn",
                                                module=actual, name=member))
                    return f"{actual}.{member}"
            raise ValueError(vc.msg("msg_module_not_imported",
                                    name=name.split(".", 1)[0]))
        if name in self.local_funcs:
            return self.qualified_name(self.module, name)
        if name in self.local_types:
            # Sum type constructors live in the type namespace, not the
            # function namespace, but still need module qualification.
            return self.qualified_name(self.module, name)
        return name

    def expr(self, node: object) -> object:
        """Resolve names while carrying the parser's source span forward."""
        try:
            result = self._expr(node)
        except ValueError as exc:
            if not hasattr(exc, "pos") and isinstance(node, tuple):
                span = self.spans_in.get(id(node))
                if span:
                    exc.pos = span
            raise
        if isinstance(node, tuple) and isinstance(result, tuple):
            span = self.spans_in.get(id(node))
            if span:
                self.spans_out[id(result)] = span
        return result

    def _expr(self, node: object) -> object:
        if isinstance(node, list):
            return [self.expr(item) for item in node]
        if not isinstance(node, tuple):
            return node
        kind = node[0]
        if kind == "var":
            name = str(node[1])
            if name in self.local_consts:
                return ("var", self.qualified_name(self.module, name))
            return node
        if kind == "enumval":
            return ("enumval", self.type_name(str(node[1])), node[2])
        if kind == "field":
            # `foo.MAX` is an imported constant; `foo.Color.red` is an
            # imported enum member. Both arrive as chains of field nodes.
            base = node[1]
            if base[0] == "var":
                prefix = str(base[1])
                if prefix in self.aliases:
                    actual = self.aliases[prefix]
                    member = str(node[2])
                    if member in self.export_consts.get(actual, set()):
                        return ("var", self.qualified_name(actual, member))
                    if member in self.all_consts.get(actual, set()):
                        raise ValueError(vc.msg("msg_module_private_const",
                                                module=actual, name=member))
                    if member in self.exports.get(actual, set()):
                        # `mod.fn` used as a value: rewrite to the qualified
                        # function name so the callee can be wrapped.
                        return ("var", self.qualified_name(actual, member))
                    if member in self.all_funcs.get(actual, set()):
                        raise ValueError(vc.msg("msg_module_private_fn",
                                                module=actual, name=member))
            if (base[0] == "field" and base[1][0] == "var"
                    and str(base[1][1]) in self.aliases):
                prefix = str(base[1][1])
                actual = self.aliases[prefix]
                enum_name = str(base[2])
                if enum_name in self.export_enums.get(actual, set()):
                    member = str(node[2])
                    enum = f"{actual}.{enum_name}"
                    return ("enumval", enum, member)
                if enum_name in self.all_enums.get(actual, set()):
                    raise ValueError(vc.msg("msg_module_private_enum",
                                            module=actual, name=enum_name))
            return ("field", self.expr(node[1]), node[2])
        if kind == "is" or kind == "as":
            return (kind, self.expr(node[1]), self.type_name(str(node[2])))
        if kind == "call":
            if not isinstance(node[1], str):
                # Call through a value (`fns[0](x)`): the callee is an
                # expression, not a name to resolve.
                return ("call", self.expr(node[1]), self.expr(node[2]))
            return ("call", self.call_name(str(node[1])), self.expr(node[2]))
        if kind == "gcall":
            return ("gcall", self.call_name(str(node[1])),
                    [self.type_name(str(t)) for t in node[2]],
                    self.expr(node[3]))
        if kind == "methodcall":
            receiver = self.expr(node[1])
            name = node[2]
            if name == "new":
                raw = _static_type_text(receiver)
                parts = raw.split(".") if raw else []
                if parts and parts[-1][:1].isupper():
                    if len(parts) > 1 and parts[0] in self.aliases:
                        receiver = ("var", self.type_name(raw))
                    elif len(parts) == 1 and raw in self.local_structs:
                        receiver = ("var", self.qualified_name(self.module, raw))
            return ("methodcall", receiver, name, self.expr(node[3]))
        if kind == "structlit":
            return ("structlit", self.type_name(str(node[1])),
                    [(fname, self.expr(value)) for fname, value in node[2]])
        if kind == "positionalstructlit":
            return ("positionalstructlit", self.type_name(str(node[1])),
                    self.expr(node[2]))
        if kind == "zeroiface":
            return ("zeroiface", self.type_name(str(node[1])))
        if kind == "ctif":
            # `$if T is Type`: the compared type needs module qualification so
            # it can be matched against the specialised type argument.
            other = node[4]
            return ("ctif", node[1], self.type_name(str(node[2])),
                    self.expr(node[3]),
                    None if other is None else self.expr(other))
        if kind in ("mvardecl", "massign"):
            return (kind, list(node[1]), self.expr(node[2]))
        if kind == "mtuple":
            return ("mtuple", [self.expr(item) for item in node[1]])
        if kind == "vardecl":
            parts = ["vardecl", node[1], self.expr(node[2]), node[3]]
            if len(node) > 4:
                parts.append(self.type_name(str(node[4])))
            return tuple(parts)
        if kind == "typedarray":
            return ("typedarray", self.type_name(str(node[1])), self.expr(node[2]))
        if kind == "lambda":
            # Lambda annotations are types too: `fn [next] (c veb.Ctx) http.Response`
            # must qualify `http.Response` before the checker compares it with the
            # value it returns, otherwise it fails as "cannot return
            # net.http.Response from http.Response function". `param_types` holds
            # `(name, type)` pairs, so both slots of each pair are preserved.
            lam_types = []
            for item in node[2]:
                if isinstance(item, tuple):
                    lam_types.append((item[0], self.type_name(str(item[1]))))
                else:
                    lam_types.append(self.type_name(str(item)))
            return ("lambda", node[1], lam_types,
                    self.type_name(str(node[3])),
                    self.expr(node[4]), node[5], node[6])
        if kind == "fixedarray":
            return ("fixedarray", node[1], self.type_name(str(node[2])),
                    self.expr(node[3]))
        return tuple(self.expr(item) for item in node)


def load(entry_path: str) -> LoadedProgram:
    return Loader(entry_path).load()
