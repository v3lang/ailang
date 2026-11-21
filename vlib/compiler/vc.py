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

import sys
from dataclasses import dataclass
from typing import Dict, List, Optional, Tuple

FRAME_SLOTS = 64        # locals per function
TEMP_SLOTS = 64         # expression temporaries per frame
FRAME_BYTES = (FRAME_SLOTS + TEMP_SLOTS) * 16

# ---------------------------------------------------------------- lexer

MULTI_OPS = (":=", "==", "!=", "<=", ">=", "&&", "||", "++", "--")
KEYWORDS = {
    "fn", "if", "else", "for", "return", "mut", "true", "false",
    "break", "continue",
}


@dataclass
class Tok:
    kind: str
    val: object
    pos: int


def lex(src: str) -> List[Tok]:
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
            quote = c
            i += 1
            buf: List[str] = []
            while i < n and src[i] != quote:
                ch = src[i]
                if ch == "\\" and i + 1 < n:
                    nxt = src[i + 1]
                    mapping = {"n": "\n", "t": "\t", "r": "\r", "0": "\0",
                               "\\": "\\", "'": "'", '"': '"'}
                    buf.append(mapping.get(nxt, nxt))
                    i += 2
                    continue
                buf.append(ch)
                i += 1
            if i >= n:
                raise ValueError("unterminated string")
            i += 1
            toks.append(Tok("str", "".join(buf), i))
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
            toks.append(Tok("int", value, start))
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
    return toks


# --------------------------------------------------------------- parser
# AST nodes are tuples: (kind, ...)

class Parser:
    def __init__(self, toks: List[Tok]) -> None:
        self.toks = toks
        self.pos = 0

    # helpers -----------------------------------------------------
    def cur(self) -> Tok:
        return self.toks[self.pos]

    def at(self, kind: str, val: Optional[str] = None) -> bool:
        tok = self.cur()
        return tok.kind == kind and (val is None or tok.val == val)

    def take(self, kind: str, val: Optional[str] = None) -> Tok:
        if not self.at(kind, val):
            raise ValueError(f"expected {val or kind}, got {self.cur().val!r}")
        tok = self.cur()
        self.pos += 1
        return tok

    def take_p(self, val: str) -> None:
        self.take("p", val)

    # program -----------------------------------------------------
    def parse_program(self) -> Dict[str, Tuple[List[str], list]]:
        funcs: Dict[str, Tuple[List[str], list]] = {}
        while not self.at("eof"):
            self.take("kw", "fn")
            name = str(self.take("id").val)
            self.take_p("(")
            params: List[str] = []
            while not self.at("p", ")"):
                params.append(str(self.take("id").val))
                if self.at("id"):          # optional type
                    self.pos += 1
                if self.at("p", ","):
                    self.pos += 1
            self.take_p(")")
            if self.at("id"):             # optional return type
                self.pos += 1
            body = self.parse_block()
            funcs[name] = (params, body)
        return funcs

    def parse_block(self) -> list:
        self.take_p("{")
        stmts: List[list] = []
        while not self.at("p", "}"):
            if self.at("eof"):
                raise ValueError("unexpected EOF in block")
            stmts.append(self.parse_stmt())
        self.take_p("}")
        return stmts

    def parse_stmt(self) -> list:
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
        if self.at("kw", "for"):
            self.pos += 1
            if self.at("p", "{"):
                return ("for", None, ("bool", True), None, self.parse_block())
            first = self.parse_simple()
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
                raise ValueError("for-condition must be an expression")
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
            self.take_p(":=" if self.at("p", ":=") else "=")
            return ("vardecl", name, self.parse_expr(), True)
        return self.parse_simple()

    def parse_simple(self) -> list:
        if self.at("id"):
            nxt = self.toks[self.pos + 1] if self.pos + 1 < len(self.toks) else None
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
        node = self.parse_sum()
        while self.at("p", "<") or self.at("p", "<=") or self.at("p", ">") or self.at("p", ">="):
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

    def parse_postfix(self) -> list:
        node = self.parse_primary()
        while True:
            if self.at("p", "."):
                self.pos += 1
                if str(self.take("id").val) != "len":
                    raise ValueError("only .len is supported")
                node = ("len", node)
            elif self.at("p", "["):
                self.pos += 1
                idx = self.parse_expr()
                self.take_p("]")
                node = ("index", node, idx)
            else:
                return node

    def parse_primary(self) -> list:
        tok = self.cur()
        if tok.kind == "int":
            self.pos += 1
            return ("int", int(tok.val))
        if tok.kind == "str":
            self.pos += 1
            return ("str", str(tok.val))
        if tok.kind == "kw" and tok.val in ("true", "false"):
            self.pos += 1
            return ("bool", tok.val == "true")
        if tok.kind == "id":
            self.pos += 1
            name = str(tok.val)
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
        raise ValueError(f"unexpected token {tok.val!r}")


# ------------------------------------------------------------- codegen

class Codegen:
    def __init__(self, funcs: Dict[str, Tuple[List[str], list]]) -> None:
        self.funcs = funcs
        self.out: List[str] = []
        self.strings: List[Tuple[str, str]] = []
        self.lab = 0
        self.vars: Dict[str, Tuple[int, bool]] = {}
        self.ret_label = ""
        self.loops: List[Tuple[str, str]] = []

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
            self.err(f"undefined variable: {name}")
        return self.vars[name]

    def declare(self, name: str, mutable: bool) -> int:
        if name in self.vars:
            return self.vars[name][0]
        if len(self.vars) >= FRAME_SLOTS:
            self.err("AOT: too many local variables")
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
        elif kind == "str":
            lab = self.string_lit(str(node[1]))
            self.emit(f"lea rdx, [rip + {lab}]")
            self.tagged(d, 1)
            self.emit(f"mov qword ptr {self.tmp_data(d)}, rdx")
        elif kind == "bool":
            self.emit(f"mov edx, {1 if node[1] else 0}")
            self.tagged(d, 2)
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
            self.expr(node[1], d + 1)
            self.emit(f"cmp qword ptr {self.tmp_tag(d + 1)}, 1")
            self.emit("jne .Ltyperr")
            self.emit(f"mov rdi, qword ptr {self.tmp_data(d + 1)}")
            self.emit("call rt_strlen")
            self.emit("mov rdx, rax")
            self.tagged(d, 0)
            self.emit(f"mov qword ptr {self.tmp_data(d)}, rdx")
        elif kind == "index":
            self.index(node, d)
        elif kind == "call":
            self.call(node, d)
        else:
            self.err(f"unsupported expression: {kind}")

    def index(self, node: list, d: int) -> None:
        self.expr(node[1], d + 1)
        self.expr(node[2], d + 2)
        self.emit(f"cmp qword ptr {self.tmp_tag(d + 1)}, 1")
        self.emit("jne .Ltyperr")
        self.emit(f"cmp qword ptr {self.tmp_tag(d + 2)}, 0")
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

    def binop(self, node: list, d: int) -> None:
        op = str(node[1])
        if op in ("&&", "||"):
            self.logical(op, node, d)
            return
        self.expr(node[2], d)
        self.expr(node[3], d + 1)
        self.emit(f"mov rax, qword ptr {self.tmp_tag(d)}")
        self.emit(f"mov rdx, qword ptr {self.tmp_tag(d + 1)}")
        if op == "+":
            self.bin_add(d)
            return
        if op in ("==", "!="):
            self.bin_equality(op, d)
            return
        # numeric-only operators
        self.emit("cmp rax, 0")
        self.emit("jne .Ltyperr")
        self.emit("cmp rdx, 0")
        self.emit("jne .Ltyperr")
        self.emit(f"mov rax, qword ptr {self.tmp_data(d)}")
        self.emit(f"mov rcx, qword ptr {self.tmp_data(d + 1)}")
        if op == "-":
            self.emit("sub rax, rcx")
            self.emit("mov rdx, rax")
            self.tagged(d, 0)
        elif op == "*":
            self.emit("imul rax, rcx")
            self.emit("mov rdx, rax")
            self.tagged(d, 0)
        elif op in ("/", "%"):
            self.emit("cqo")
            self.emit("idiv rcx")
            if op == "%":
                self.emit("mov rax, rdx")
            self.emit("mov rdx, rax")
            self.tagged(d, 0)
        else:
            cc = {"<": "setl", "<=": "setle", ">": "setg", ">=": "setge"}[op]
            self.emit("cmp rax, rcx")
            self.emit(f"{cc} al")
            self.emit("movzx eax, al")
            self.emit("mov rdx, rax")
            self.tagged(d, 2)
        self.emit(f"mov qword ptr {self.tmp_data(d)}, rdx")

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
            self.emit(f"cmp qword ptr {self.tmp_tag(d + 1)}, 0")
            self.emit("jne .Ltyperr")
            self.emit(f"mov rax, qword ptr {self.tmp_data(d + 1)}")
            self.emit("neg rax")
            self.emit("mov rdx, rax")
            self.tagged(d, 0)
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
        if name == "str":
            if len(args) != 1:
                self.err("str() takes exactly one argument")
            self.str_builtin(args[0], d)
            return
        if name == "exit":
            if len(args) != 1:
                self.err("exit() takes exactly one argument")
            self.expr(args[0], d + 1)
            self.emit(f"mov rdi, qword ptr {self.tmp_data(d + 1)}")
            self.emit("call rt_exit")
            return
        if name == "argc":
            if len(args) != 0:
                self.err("argc() takes no arguments")
            self.emit("mov rdx, qword ptr [rip + g_argc]")
            self.tagged(d, 0)
            self.emit(f"mov qword ptr {self.tmp_data(d)}, rdx")
            return
        if name == "chr":
            if len(args) != 1:
                self.err("chr() takes exactly one argument")
            self.expr(args[0], d + 1)
            self.emit(f"cmp qword ptr {self.tmp_tag(d + 1)}, 0")
            self.emit("jne .Ltyperr")
            self.emit(f"mov rdi, qword ptr {self.tmp_data(d + 1)}")
            self.emit("call rt_chr")
            self.emit("mov rdx, rax")
            self.tagged(d, 1)
            self.emit(f"mov qword ptr {self.tmp_data(d)}, rdx")
            return
        if name in ("arg", "read_file"):
            if len(args) != 1:
                self.err(f"{name}() takes exactly one argument")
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
            self.err(f"undefined function: {name}")
        params, _ = self.funcs[name]
        if len(args) != len(params):
            self.err(f"wrong number of arguments for {name}")
        if len(args) > 3:
            self.err("AOT backend supports at most 3 parameters")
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
        keep = self.label("sk")
        isint = self.label("si")
        isbool = self.label("sb")
        done = self.label("sd")
        self.emit(f"mov rax, qword ptr {self.tmp_tag(d + 1)}")
        self.emit("cmp rax, 1")
        self.emit(f"je {keep}")
        self.emit("cmp rax, 0")
        self.emit(f"je {isint}")
        self.emit("cmp rax, 2")
        self.emit(f"je {isbool}")
        self.emit("jmp .Ltyperr")
        self.emit(f"{isint}:")
        self.emit(f"mov rdi, qword ptr {self.tmp_data(d + 1)}")
        self.emit("call rt_itoa")
        self.emit("mov rdx, rax")
        self.tagged(d, 1)
        self.emit(f"jmp {done}")
        self.emit(f"{keep}:")
        self.emit(f"mov rdx, qword ptr {self.tmp_data(d + 1)}")
        self.tagged(d, 1)
        self.emit(f"jmp {done}")
        self.emit(f"{isbool}:")
        self.emit(f"mov rax, qword ptr {self.tmp_data(d + 1)}")
        self.emit("test rax, rax")
        f = self.label("sf")
        s = self.label("ss")
        self.emit(f"jz {f}")
        self.emit("lea rdx, [rip + .Lmsg_true]")
        self.emit(f"jmp {s}")
        self.emit(f"{f}:")
        self.emit("lea rdx, [rip + .Lmsg_false]")
        self.emit(f"{s}:")
        self.tagged(d, 1)
        self.emit(f"{done}:")
        self.emit(f"mov qword ptr {self.tmp_data(d)}, rdx")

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
        elif kind == "assign":
            name, expr = str(st[1]), st[2]
            if name in self.vars:
                vid, mutable = self.vars[name]
                if not mutable:
                    self.err(f"cannot assign to immutable variable: {name}")
            else:
                vid = self.declare(name, False)   # `x = e` declares immutable
            self.expr(expr, 0)
            self.load_tmp(0)
            self.store_var(vid)
        elif kind == "inc":
            name, delta = str(st[1]), int(st[2])
            vid, mutable = self.lookup(name)
            if not mutable:
                self.err(f"cannot assign to immutable variable: {name}")
            self.emit(f"cmp qword ptr {self.var_tag(vid)}, 0")
            self.emit("jne .Ltyperr")
            self.emit(f"mov rax, qword ptr {self.var_data(vid)}")
            self.emit(f"add rax, {delta}")
            self.emit(f"mov qword ptr {self.var_data(vid)}, rax")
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
                self.err("break outside loop")
            self.emit(f"jmp {self.loops[-1][0]}")
        elif kind == "cont":
            if not self.loops:
                self.err("continue outside loop")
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
            self.err(f"unsupported statement: {kind}")

    # ---- functions / program ------------------------------------
    def function(self, name: str, params: List[str], body: list) -> None:
        self.vars = {}
        self.ret_label = f".Lret_{name}"
        self.emit(f"fn_{name}:")
        self.emit("push rbp")
        self.emit("mov rbp, rsp")
        self.emit(f"sub rsp, {FRAME_BYTES}")
        regs = (("rdi", "rsi"), ("rdx", "rcx"), ("r8", "r9"))
        if len(params) > 3:
            self.err("AOT backend supports at most 3 parameters")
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
            self.err("no fn main() found")
        self.emit(".intel_syntax noprefix")
        self.emit(".section .text")
        self.emit(".globl _start")
        self.emit("_start:")
        self.emit("mov rax, qword ptr [rsp]")
        self.emit("mov qword ptr [rip + g_argc], rax")
        self.emit("lea rax, [rsp + 8]")
        self.emit("mov qword ptr [rip + g_argv], rax")
        self.emit("call rt_init")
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
        self.emit('.Lmsg_type: .asciz "type mismatch"')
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
        elif 32 <= ord(ch) <= 126:
            out.append(ch)
        else:
            out.append("?")
    return "".join(out)


def main() -> int:
    if len(sys.argv) != 2:
        print("usage: vc.py <file.v>   (assembly goes to stdout)", file=sys.stderr)
        return 2
    try:
        with open(sys.argv[1], "r", encoding="utf-8") as fh:
            src = fh.read()
        funcs = Parser(lex(src)).parse_program()
        asm = Codegen(funcs).program()
        sys.stdout.write(asm)
    except (ValueError, OSError) as exc:
        print(f"vc: error: {exc}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
