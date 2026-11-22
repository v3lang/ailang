#!/usr/bin/env python3
"""Experimental TCC/C backend for the vlang V subset.

This backend reuses the parser from `vc.py` and emits a single self-contained C
file.  It is intentionally separate from the existing freestanding GAS backend:
the C backend is the first step toward the hosted runtime described in
`roadmap.md`, where libc and C libraries (SQLite/TLS) become available.

Usage:
    python vtcc.py file.v                 # emit C to stdout
    python vtcc.py file.v -o out.c        # write C to a file
    python vtcc.py file.v --check         # parse only

The generated C is C99 and uses only the standard C library, so it can be
compiled with TinyCC (tcc), gcc, or clang.
"""

from __future__ import annotations

import os
import sys
from typing import Dict, List, Optional, Tuple

from vc import TYPE_TAGS, Parser, lex, msg

# Value tags are shared with the interpreter/AOT backend.
T_INT = 0
T_STR = 1
T_BOOL = 2
T_ARR = 3
T_F32 = 18
T_F64 = 19
T_OBJ = 100
T_VOID = -1

# Tags that are stored as an integer payload.
INT_TAGS = {0, 10, 11, 12, 13, 14, 15, 16, 17}

RUNTIME = r'''
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdarg.h>

typedef struct Value {
    long long tag;
    union { long long i; double f; void *p; } u;
} Value;

typedef struct Arr {
    long long len;
    long long cap;
    Value *data;
} Arr;

static long long g_argc;
static char **g_argv;
static const char *g_source_path;

static void v_die(const char *what) {
    fprintf(stderr, "vlang: %s\n", what);
    exit(2);
}

static Value v_void(void) {
    Value v;
    v.tag = -1;
    v.u.i = 0;
    return v;
}

static Value v_int(long long x) {
    Value v;
    v.tag = 0;
    v.u.i = x;
    return v;
}

static Value v_bool(int x) {
    Value v;
    v.tag = 2;
    v.u.i = x ? 1 : 0;
    return v;
}

static Value v_str(const char *s) {
    Value v;
    v.tag = 1;
    v.u.p = (void *)s;
    return v;
}

static Value v_obj(long long tag, void *p) {
    Value v;
    v.tag = tag;
    v.u.p = p;
    return v;
}

static Value v_float_tag(double x, long long tag) {
    Value v;
    v.tag = tag;
    v.u.f = x;
    return v;
}

static Value v_float(double x) {
    return v_float_tag(x, 19);
}

static long long v_to_i(Value v) {
    if (v.tag == 18 || v.tag == 19) return (long long)v.u.f;
    if (v.tag == 1) return atoll((const char *)v.u.p);
    return v.u.i;
}

static double v_to_d(Value v) {
    if (v.tag == 18 || v.tag == 19) return v.u.f;
    return (double)v.u.i;
}

static int v_truth(Value v) {
    if (v.tag == 1) return ((const char *)v.u.p)[0] != 0;
    if (v.tag == 18 || v.tag == 19) return v.u.f != 0.0;
    return v.u.i != 0;
}

static char *v_strdup_len(const char *s, long long n) {
    char *p = (char *)malloc((size_t)n + 1);
    if (!p) v_die("out of memory");
    if (n) memcpy(p, s, (size_t)n);
    p[n] = 0;
    return p;
}

static char *v_strdup(const char *s) {
    return v_strdup_len(s, (long long)strlen(s));
}

static char *v_float_text(double x) {
    char buf[96];
    int i;
    int n = snprintf(buf, sizeof(buf), "%.6f", x);
    if (n < 0) return v_strdup("0.0");
    while (n > 0 && buf[n - 1] == '0') n--;
    if (n > 0 && buf[n - 1] == '.') {
        buf[n++] = '0';
    } else {
        for (i = 0; i < n; i++) if (buf[i] == '.') break;
        if (i == n) {
            buf[n++] = '.';
            buf[n++] = '0';
        }
    }
    buf[n] = 0;
    return v_strdup(buf);
}
'''

# The C runtime continues after the struct prototypes, because it needs a
# forward declaration of v_zero() for generated struct constructors.
RUNTIME2 = r'''
static Value v_to_str(Value v) {
    if (v.tag == 1) return v;
    if (v.tag == 2) return v_str(v.u.i ? "true" : "false");
    if (v.tag == 18 || v.tag == 19) return v_str(v_float_text(v.u.f));
    if (v.tag == 0 || (v.tag >= 10 && v.tag <= 17)) {
        char buf[64];
        snprintf(buf, sizeof(buf), "%lld", v.u.i);
        return v_str(v_strdup(buf));
    }
    if (v.tag == 3) {
        Arr *a = (Arr *)v.u.p;
        if (!a || a->len == 0) return v_str("[]");
        {
            long long i;
            char *out = v_strdup("[");
            for (i = 0; i < a->len; i++) {
                Value item = a->data[i];
                Value s = v_to_str(item);
                const char *si = (const char *)s.u.p;
                char *n = (char *)malloc(strlen(out) + strlen(si) + 4);
                if (!n) v_die("out of memory");
                strcpy(n, out);
                if (i) strcat(n, ", ");
                strcat(n, si);
                strcat(n, "]");
                out = n;
            }
            return v_str(out);
        }
    }
    if (v.tag >= 100) return v_str("<struct>");
    return v_str("void");
}

static Value v_cast(Value v, long long tag) {
    if (v.tag == tag) return v;
    switch (tag) {
        case 0: return v_int(v_to_i(v));
        case 1: return v_to_str(v);
        case 2: return v_bool(v_truth(v));
        case 3: return v;
        case 10: { signed char x = (signed char)v_to_i(v); return v_int((long long)x); }
        case 11: { short x = (short)v_to_i(v); return v_int((long long)x); }
        case 12: { int x = (int)v_to_i(v); return v_int((long long)x); }
        case 13: return v_int(v_to_i(v));
        case 14: { unsigned char x = (unsigned char)v_to_i(v); return v_int((long long)x); }
        case 15: { unsigned short x = (unsigned short)v_to_i(v); return v_int((long long)x); }
        case 16: { unsigned int x = (unsigned int)v_to_i(v); return v_int((long long)x); }
        case 17: return v_int(v_to_i(v));
        case 18: return v_float_tag((double)(float)v_to_d(v), 18);
        case 19: return v_float_tag(v_to_d(v), 19);
        default: return v;
    }
}

static Value v_zero(long long tag);

static Value v_add(Value a, Value b) {
    if (a.tag == 1 || b.tag == 1) {
        Value sa = v_to_str(a), sb = v_to_str(b);
        const char *x = (const char *)sa.u.p, *y = (const char *)sb.u.p;
        char *p = (char *)malloc(strlen(x) + strlen(y) + 1);
        if (!p) v_die("out of memory");
        strcpy(p, x); strcat(p, y);
        return v_str(p);
    }
    if (a.tag == 18 || a.tag == 19 || b.tag == 18 || b.tag == 19)
        return v_float(v_to_d(a) + v_to_d(b));
    return v_int(v_to_i(a) + v_to_i(b));
}

static Value v_sub(Value a, Value b) {
    if (a.tag == 18 || a.tag == 19 || b.tag == 18 || b.tag == 19)
        return v_float(v_to_d(a) - v_to_d(b));
    return v_int(v_to_i(a) - v_to_i(b));
}

static Value v_mul(Value a, Value b) {
    if (a.tag == 18 || a.tag == 19 || b.tag == 18 || b.tag == 19)
        return v_float(v_to_d(a) * v_to_d(b));
    return v_int(v_to_i(a) * v_to_i(b));
}

static Value v_div(Value a, Value b) {
    long long d = v_to_i(b);
    if (d == 0) v_die("division by zero");
    if (a.tag == 18 || a.tag == 19 || b.tag == 18 || b.tag == 19)
        return v_float(v_to_d(a) / (double)d);
    return v_int(v_to_i(a) / d);
}

static Value v_mod(Value a, Value b) {
    long long d = v_to_i(b);
    if (d == 0) v_die("division by zero");
    return v_int(v_to_i(a) % d);
}

static Value v_neg(Value a) {
    if (a.tag == 18 || a.tag == 19) return v_float(-a.u.f);
    return v_int(-v_to_i(a));
}

static Value v_not(Value a) {
    return v_bool(!v_truth(a));
}

static Value v_eq(Value a, Value b) {
    if (a.tag == 1 || b.tag == 1) {
        if (a.tag != 1 || b.tag != 1) return v_bool(0);
        return v_bool(strcmp((const char *)a.u.p, (const char *)b.u.p) == 0);
    }
    if (a.tag == 18 || a.tag == 19 || b.tag == 18 || b.tag == 19)
        return v_bool(v_to_d(a) == v_to_d(b));
    return v_bool(v_to_i(a) == v_to_i(b));
}

static Value v_ne(Value a, Value b) { return v_bool(!v_truth(v_eq(a, b))); }

static int v_cmp(Value a, Value b, int *ok) {
    *ok = 1;
    if (a.tag == 1 && b.tag == 1) {
        int c = strcmp((const char *)a.u.p, (const char *)b.u.p);
        return c < 0 ? -1 : (c > 0 ? 1 : 0);
    }
    if (a.tag == 1 || b.tag == 1) { *ok = 0; return 0; }
    if (a.tag == 18 || a.tag == 19 || b.tag == 18 || b.tag == 19) {
        double x = v_to_d(a), y = v_to_d(b);
        return x < y ? -1 : (x > y ? 1 : 0);
    }
    long long x = v_to_i(a), y = v_to_i(b);
    return x < y ? -1 : (x > y ? 1 : 0);
}

static Value v_lt(Value a, Value b) { int ok; int c = v_cmp(a, b, &ok); if (!ok) v_die("type mismatch"); return v_bool(c < 0); }
static Value v_le(Value a, Value b) { int ok; int c = v_cmp(a, b, &ok); if (!ok) v_die("type mismatch"); return v_bool(c <= 0); }
static Value v_gt(Value a, Value b) { int ok; int c = v_cmp(a, b, &ok); if (!ok) v_die("type mismatch"); return v_bool(c > 0); }
static Value v_ge(Value a, Value b) { int ok; int c = v_cmp(a, b, &ok); if (!ok) v_die("type mismatch"); return v_bool(c >= 0); }

static Value v_inc(Value a, long long d) {
    Value r = v_add(a, v_int(d));
    r.tag = a.tag;
    return r;
}

static Value v_arr_new(void) {
    Arr *a = (Arr *)malloc(sizeof(Arr));
    if (!a) v_die("out of memory");
    a->len = 0;
    a->cap = 0;
    a->data = NULL;
    return v_obj(3, a);
}

static Value v_arr_pushv(Value arr, Value item) {
    Arr *a;
    if (arr.tag != 3 || !arr.u.p) v_die("push on non-array");
    a = (Arr *)arr.u.p;
    if (a->len == a->cap) {
        long long nc = a->cap ? a->cap * 2 : 8;
        Value *nd = (Value *)realloc(a->data, (size_t)nc * sizeof(Value));
        if (!nd) v_die("out of memory");
        a->data = nd;
        a->cap = nc;
    }
    a->data[a->len++] = item;
    return arr;
}

static Value v_arr_make(long long n, ...) {
    Value arr = v_arr_new();
    va_list ap;
    long long i;
    va_start(ap, n);
    for (i = 0; i < n; i++) v_arr_pushv(arr, va_arg(ap, Value));
    va_end(ap);
    return arr;
}

static Value v_index(Value base, Value idx) {
    long long i = v_to_i(idx);
    if (base.tag == 1) {
        const char *s = (const char *)base.u.p;
        long long n = (long long)strlen(s);
        if (i < 0 || i >= n) v_die("array index out of bounds");
        return v_str(v_strdup_len(s + i, 1));
    }
    if (base.tag == 3 && base.u.p) {
        Arr *a = (Arr *)base.u.p;
        if (i < 0 || i >= a->len) v_die("array index out of bounds");
        return a->data[i];
    }
    v_die("index on non-array");
    return v_int(0);
}

static Value v_set_index(Value base, Value idx, Value item) {
    long long i = v_to_i(idx);
    if (base.tag != 3 || !base.u.p) v_die("index on non-array");
    Arr *a = (Arr *)base.u.p;
    if (i < 0 || i >= a->len) v_die("array index out of bounds");
    a->data[i] = item;
    return item;
}

static Value v_len(Value v) {
    if (v.tag == 1) return v_int((long long)strlen((const char *)v.u.p));
    if (v.tag == 3 && v.u.p) return v_int(((Arr *)v.u.p)->len);
    return v_int(0);
}

static void v_print_value(Value v, FILE *f) {
    if (v.tag == 1) {
        fputs((const char *)v.u.p, f);
    } else if (v.tag == 2) {
        fputs(v.u.i ? "true" : "false", f);
    } else if (v.tag == 18 || v.tag == 19) {
        char *s = v_float_text(v.u.f);
        fputs(s, f);
        free(s);
    } else if (v.tag == 3 && v.u.p) {
        Arr *a = (Arr *)v.u.p;
        fputc('[', f);
        for (long long i = 0; i < a->len; i++) {
            if (i) fputs(", ", f);
            v_print_value(a->data[i], f);
        }
        fputc(']', f);
    } else if (v.tag >= 100) {
        fputs("<struct>", f);
    } else {
        fprintf(f, "%lld", v.u.i);
    }
}

static void v_print_n(int n, Value *args) {
    for (int i = 0; i < n; i++) {
        if (i) fputc(' ', stdout);
        v_print_value(args[i], stdout);
    }
}

static void v_println_n(int n, Value *args) {
    for (int i = 0; i < n; i++) {
        if (i) fputc(' ', stdout);
        v_print_value(args[i], stdout);
    }
    fputc('\n', stdout);
}

static void v_eprintln_n(int n, Value *args) {
    for (int i = 0; i < n; i++) {
        if (i) fputc(' ', stderr);
        v_print_value(args[i], stderr);
    }
    fputc('\n', stderr);
}

static Value v_argc(void) { return v_int(g_argc); }

static Value v_arg(Value n) {
    long long i = v_to_i(n);
    if (i < 0 || i >= g_argc || !g_argv[i]) return v_str("");
    return v_str(g_argv[i]);
}

static Value v_chr(Value n) {
    char *p = (char *)malloc(2);
    if (!p) v_die("out of memory");
    p[0] = (char)v_to_i(n);
    p[1] = 0;
    return v_str(p);
}

static Value v_exit(Value n) {
    exit((int)v_to_i(n));
    return v_void();
}

static Value v_read_file(Value path) {
    const char *p = (const char *)v_to_str(path).u.p;
    FILE *f = fopen(p, "rb");
    long n;
    char *buf;
    if (!f) return v_str("");
    fseek(f, 0, SEEK_END);
    n = ftell(f);
    fseek(f, 0, SEEK_SET);
    buf = (char *)malloc((size_t)n + 1);
    if (!buf) { fclose(f); v_die("out of memory"); }
    if (n > 0) fread(buf, 1, (size_t)n, f);
    buf[n] = 0;
    fclose(f);
    return v_str(buf);
}

static Value v_write_file(Value path, Value data, int append_mode) {
    const char *p = (const char *)v_to_str(path).u.p;
    const char *d = (const char *)v_to_str(data).u.p;
    FILE *f = fopen(p, append_mode ? "ab" : "wb");
    if (!f) return v_bool(0);
    fwrite(d, 1, strlen(d), f);
    fclose(f);
    return v_bool(1);
}
'''

class CGen:
    def __init__(self, funcs: Dict[str, Tuple[List[str], list]],
                 structs: Dict[str, List[Tuple[str, str]]],
                 source_path: str = "") -> None:
        self.funcs = funcs
        self.struct_defs = structs
        self.source_path = source_path
        self.struct_ids = {name: i for i, name in enumerate(structs)}
        self.out: List[str] = []
        self.indent = 0
        self.scopes: List[Dict[str, bool]] = [{}]
        self.var_types: Dict[str, str] = {}
        self.loop_stack: List[Tuple[str, str]] = []
        self.uid = 0
        self.label_id = 0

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
        return "v_" + name

    def c_field(self, name: str) -> str:
        return "f_" + name

    def c_func(self, name: str) -> str:
        return "fn_" + name

    def push_scope(self) -> None:
        self.scopes.append({})

    def pop_scope(self) -> None:
        self.scopes.pop()

    def declare(self, name: str, mutable: bool, stype: str = "") -> None:
        if name in self.scopes[-1]:
            self.err(msg("msg_syntax") + ": duplicate variable " + name)
        self.scopes[-1][name] = mutable
        if stype:
            self.var_types[name] = stype

    def lookup(self, name: str) -> bool:
        for s in reversed(self.scopes):
            if name in s:
                return s[name]
        self.err(msg("msg_undef_var") + ": " + name)
        return False

    def has_var(self, name: str) -> bool:
        return any(name in s for s in self.scopes)

    def field_tag(self, ftype: str) -> int:
        if ftype.startswith("[]"):
            return T_ARR
        if ftype in TYPE_TAGS:
            return TYPE_TAGS[ftype]
        if ftype not in self.struct_ids:
            self.err(msg("msg_aot_fieldtype", type=ftype))
        return T_OBJ + self.struct_ids[ftype]

    def type_of(self, node: list) -> str:
        kind = node[0]
        if kind == "var":
            return self.var_types.get(str(node[1]), "")
        if kind == "structlit":
            return str(node[1])
        if kind == "field":
            parent = self.type_of(node[1])
            if parent in self.struct_defs:
                for fname, ftype in self.struct_defs[parent]:
                    if fname == node[2]:
                        return ftype
            return ""
        return ""

    # ---------------------------------------------------------------- exprs
    def expr(self, node: list) -> str:
        kind = node[0]
        if kind == "int":
            return f"v_int({int(node[1])})"
        if kind == "bool":
            return f"v_bool({'1' if node[1] else '0'})"
        if kind == "str":
            return f"v_str({self.c_string(str(node[1]))})"
        if kind == "float":
            ip, frac, digits = node[1], node[2], node[3]
            if digits:
                text = f"{ip}.{str(frac).rjust(digits, '0')}"
            else:
                text = f"{ip}.{frac}"
            return f"v_float({text})"
        if kind == "zero":
            return f"v_zero({int(node[1])})"
        if kind == "var":
            name = str(node[1])
            self.lookup(name)
            return self.c_name(name)
        if kind == "array":
            items = [self.expr(x) for x in node[1]]
            return f"v_arr_make({len(items)}{', ' if items else ''}{', '.join(items)})"
        if kind == "structlit":
            return self.struct_lit(node)
        if kind == "bin":
            op = str(node[1])
            left = self.expr(node[2])
            right = self.expr(node[3])
            if op == "+":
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
            self.err("unsupported operator: " + op)
        if kind == "un":
            op = str(node[1])
            val = self.expr(node[2])
            if op == "-":
                return f"v_neg({val})"
            if op == "!":
                return f"v_not({val})"
            self.err("unsupported unary operator: " + op)
        if kind == "len":
            return f"v_len({self.expr(node[1])})"
        if kind == "index":
            return f"v_index({self.expr(node[1])}, {self.expr(node[2])})"
        if kind == "field":
            return self.field_get(node)
        if kind == "push":
            return f"v_arr_pushv({self.expr(node[1])}, {self.expr(node[2])})"
        if kind == "call":
            return self.call(node)
        self.err("unsupported expression node: " + kind)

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
        parent = self.type_of(node[1])
        if parent not in self.struct_defs:
            self.err(msg("msg_aot_infer_struct", field=node[2]))
        ftype = ""
        for fname, ft in self.struct_defs[parent]:
            if fname == str(node[2]):
                ftype = ft
                break
        if not ftype:
            self.err(msg("msg_aot_unknown_field", field=node[2], parent=parent))
        tag = self.field_tag(ftype)
        sid = self.struct_ids[parent]
        p = self.expr(node[1])
        return f"v_cast(((S_{sid} *)({p}).u.p)->{self.c_field(str(node[2]))}, {tag})"

    def struct_lit(self, node: list) -> str:
        name = str(node[1])
        if name not in self.struct_defs:
            self.err("unknown struct: " + name)
        fields = self.struct_defs[name]
        inits = {str(k): v for k, v in node[2]}
        for key in inits:
            if key not in [f[0] for f in fields]:
                self.err(msg("msg_aot_unknown_field", field=key, parent=name))
        args: List[str] = []
        for fname, ftype in fields:
            if fname in inits:
                args.append(self.expr(inits[fname]))
            else:
                args.append(f"v_zero({self.field_tag(ftype)})")
        sid = self.struct_ids[name]
        return f"v_make_{sid}({', '.join(args)})"

    def call(self, node: list) -> str:
        name = str(node[1])
        args = [self.expr(a) for a in node[2]]
        if name in ("println", "print", "eprintln"):
            fn = {"println": "v_println_n", "print": "v_print_n", "eprintln": "v_eprintln_n"}[name]
            # Pass a Value array instead of varargs. This avoids the Windows
            # x64 struct-varargs ABI gap in TinyCC 0.9.27.
            if args:
                call = f"{fn}({len(args)}, (Value[]){{{', '.join(args)}}})"
            else:
                call = f"{fn}(0, (Value *)0)"
            return f"({call}, v_void())"
        if name in ("str", "string"):
            if len(args) != 1:
                self.err("str/string expects one argument")
            return f"v_to_str({args[0]})"
        if name == "int":
            return f"v_int(v_to_i({args[0]}))"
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
        if name in self.funcs:
            return f"{self.c_func(name)}({', '.join(args)})"
        self.err(msg("msg_undef_fn") + ": " + name)
        return "v_void()"

    # ---------------------------------------------------------------- stmts
    def block(self, stmts: list) -> None:
        self.push_scope()
        for st in stmts:
            self.stmt(st)
        self.pop_scope()

    def stmt(self, st: list) -> None:
        kind = st[0]
        if kind == "vardecl":
            name, expr, mutable = str(st[1]), self.expr(st[2]), bool(st[3])
            self.declare(name, mutable, self.type_of(st[2]))
            self.emit(f"Value {self.c_name(name)} = {expr};")
            return
        if kind == "assign":
            name = str(st[1])
            if self.has_var(name):
                mutable = self.lookup(name)
                if not mutable:
                    self.err(msg("msg_immut") + ": " + name)
            else:
                self.declare(name, False, self.type_of(st[2]))
            self.emit(f"{self.c_name(name)} = {self.expr(st[2])};")
            return
        if kind == "inc":
            name = str(st[1])
            mutable = self.lookup(name)
            if not mutable:
                self.err(msg("msg_immut") + ": " + name)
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
        if kind == "if":
            self.emit(f"if (v_truth({self.expr(st[1])})) {{")
            self.indent += 1
            self.block(st[2])
            self.indent -= 1
            self.emit("}")
            if st[3] is not None:
                self.emit("else {")
                self.indent += 1
                self.stmt(st[3])
                self.indent -= 1
                self.emit("}")
            return
        if kind == "for":
            self.for_stmt(st)
            return
        if kind == "return":
            if st[1] is None:
                self.emit("return v_void();")
            else:
                self.emit(f"return {self.expr(st[1])};")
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
        self.err("unsupported statement node: " + kind)

    def set_stmt(self, target: list, value: list) -> None:
        tkind = target[0]
        val = self.expr(value)
        if tkind == "var":
            name = str(target[1])
            if self.has_var(name):
                mutable = self.lookup(name)
                if not mutable:
                    self.err(msg("msg_immut") + ": " + name)
                self.emit(f"{self.c_name(name)} = {val};")
            else:
                self.declare(name, False, self.type_of(value))
                self.emit(f"Value {self.c_name(name)} = {val};")
            return
        if tkind == "field":
            parent = self.type_of(target[1])
            if parent not in self.struct_defs:
                self.err(msg("msg_aot_infer_struct", field=target[2]))
            ftype = ""
            for fname, ft in self.struct_defs[parent]:
                if fname == str(target[2]):
                    ftype = ft
                    break
            if not ftype:
                self.err(msg("msg_aot_unknown_field", field=target[2], parent=parent))
            sid = self.struct_ids[parent]
            p = self.expr(target[1])
            tag = self.field_tag(ftype)
            self.emit(f"((S_{sid} *)({p}).u.p)->{self.c_field(str(target[2]))} = v_cast({val}, {tag});")
            return
        if tkind == "index":
            base = self.expr(target[1])
            idx = self.expr(target[2])
            self.emit(f"v_set_index({base}, {idx}, {val});")
            return
        self.err("unsupported assignment target")

    def for_stmt(self, st: list) -> None:
        init, cond, post, body = st[1], st[2], st[3], st[4]
        self.emit("{")
        self.indent += 1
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
        self.indent -= 1
        self.emit("}")

    # ---------------------------------------------------------------- program
    def function(self, name: str, params: List[str], body: list) -> None:
        self.push_scope()
        decl = ", ".join(f"Value {self.c_name(p)}" for p in params) or "void"
        self.emit(f"Value {self.c_func(name)}({decl}) {{")
        self.indent += 1
        for p in params:
            self.declare(p, False)
        for st in body:
            self.stmt(st)
        self.emit("return v_void();")
        self.indent -= 1
        self.emit("}")
        self.pop_scope()

    def structs_code(self) -> None:
        # C struct definitions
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
        # constructors
        for name, fields in self.struct_defs.items():
            sid = self.struct_ids[name]
            self.emit(f"Value v_new_{sid}(void) {{")
            self.indent += 1
            self.emit(f"S_{sid} *p = (S_{sid} *)calloc(1, sizeof(S_{sid}));")
            self.emit("if (!p) v_die(\"out of memory\");")
            for fname, ftype in fields:
                tag = self.field_tag(ftype)
                self.emit(f"p->{self.c_field(fname)} = v_zero({tag});")
            self.emit(f"return v_obj({T_OBJ + sid}, p);")
            self.indent -= 1
            self.emit("}")
            params = ", ".join(f"Value a{i}" for i in range(len(fields))) or "void"
            self.emit(f"Value v_make_{sid}({params}) {{")
            self.indent += 1
            self.emit(f"S_{sid} *p = (S_{sid} *)calloc(1, sizeof(S_{sid}));")
            self.emit("if (!p) v_die(\"out of memory\");")
            for i, (fname, ftype) in enumerate(fields):
                tag = self.field_tag(ftype)
                self.emit(f"p->{self.c_field(fname)} = v_cast(a{i}, {tag});")
            self.emit(f"return v_obj({T_OBJ + sid}, p);")
            self.indent -= 1
            self.emit("}")

    def zero_code(self) -> None:
        self.emit("static Value v_zero(long long tag) {")
        self.indent += 1
        self.emit("switch (tag) {")
        self.indent += 1
        self.emit("case 0: return v_int(0);")
        self.emit("case 1: return v_str(\"\");")
        self.emit("case 2: return v_bool(0);")
        self.emit("case 3: return v_arr_new();")
        for tag in range(10, 18):
            self.emit(f"case {tag}: return v_int(0);")
        self.emit("case 18: return v_float_tag(0.0, 18);")
        self.emit("case 19: return v_float_tag(0.0, 19);")
        for name, fields in self.struct_defs.items():
            sid = self.struct_ids[name]
            self.emit(f"case {T_OBJ + sid}: return v_new_{sid}();")
        self.emit("default: return v_int(0);")
        self.indent -= 1
        self.emit("}")
        self.indent -= 1
        self.emit("}")

    def program(self) -> str:
        out = [RUNTIME]
        # Forward declarations
        out.append("static Value v_zero(long long tag);")
        for name in self.struct_defs:
            sid = self.struct_ids[name]
            out.append(f"static Value v_new_{sid}(void);")
            out.append(f"static Value v_make_{sid}(" + ", ".join(f"Value a{i}" for i, _ in enumerate(self.struct_defs[name])) + ");")
        out.append("static Value v_cast(Value v, long long tag);")
        out.append("static Value v_to_str(Value v);")
        out.append(RUNTIME2)
        # Structs need runtime helpers, so they are emitted after RUNTIME2.
        saved = self.out
        self.out = out
        self.structs_code()
        self.zero_code()
        # Function prototypes
        for name, (params, _) in self.funcs.items():
            sig = ", ".join("Value" for _ in params) if params else "void"
            self.emit(f"Value {self.c_func(name)}({sig});")
        # Functions
        for name, (params, body) in self.funcs.items():
            self.function(name, params, body)
        # main wrapper
        self.emit("int main(int argc, char **argv) {")
        self.indent += 1
        self.emit("int i;")
        self.emit("g_argc = argc + 1;")
        self.emit("g_argv = (char **)malloc(sizeof(char *) * (size_t)(g_argc + 1));")
        self.emit("if (!g_argv) return 2;")
        self.emit("g_argv[0] = argv[0];")
        self.emit(f"g_argv[1] = (char *){self.c_string(self.source_path)};")
        self.emit("for (i = 1; i < argc; i++) g_argv[i + 1] = argv[i];")
        self.emit("g_argv[g_argc] = 0;")
        self.emit("Value r = fn_main();")
        self.emit("return (int)v_to_i(r);")
        self.indent -= 1
        self.emit("}")
        text = "\n".join(self.out) + "\n"
        self.out = saved
        return text


def generate(src: str, source_path: str = "") -> str:
    parser = Parser(lex(src))
    funcs = parser.parse_program()
    if "main" not in funcs:
        raise ValueError(msg("msg_nomain"))
    return CGen(funcs, parser.structs, source_path).program()


def main() -> int:
    args = sys.argv[1:]
    if not args or args[0] in ("-h", "--help"):
        print("usage: vtcc.py <file.v> [-o out.c] [--check]", file=sys.stderr)
        return 2
    src_path = args[0]
    out_path: Optional[str] = None
    check = False
    i = 1
    while i < len(args):
        if args[i] == "-o" and i + 1 < len(args):
            out_path = args[i + 1]
            i += 2
        elif args[i] == "--check":
            check = True
            i += 1
        else:
            print("usage: vtcc.py <file.v> [-o out.c] [--check]", file=sys.stderr)
            return 2
    try:
        with open(src_path, "r", encoding="utf-8") as f:
            src = f.read()
        code = generate(src, src_path)
        if check:
            return 0
        if out_path:
            with open(out_path, "w", encoding="utf-8", newline="\n") as f:
                f.write(code)
        else:
            sys.stdout.write(code)
    except (ValueError, OSError) as exc:
        print(msg("vc_prefix") + str(exc), file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
