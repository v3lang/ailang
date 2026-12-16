"""Mid-level IR optimizer for the vlang C backend.

This is the first IR layer for `vtcc.py`.  Expressions are lowered to a small
three-address IR (one result temporary per operation), optimized, and then
rebuilt as the AST consumed by the existing C code generator.  Statements are
optimized in program order with a lightweight constant environment; constant
branches are pruned and code after `return`/`break`/`continue` is removed.

The pass is deliberately conservative:

* only integer/bool/string literals are folded;
* division/modulo by zero is never folded;
* arithmetic that would overflow signed 64-bit is left to the runtime;
* short-circuit `&&`/`||` is only folded when both sides are literal;
* no type is assumed for non-literal operands, so `x + 0` is not rewritten.

A later phase can replace the AST rebuild with a CFG/SSA code generator, but the
IR and the folding rules are already in place.
"""

from __future__ import annotations

from dataclasses import dataclass, field, replace
from typing import Dict, List, Optional, Tuple

from front import MethodDecl

Node = tuple
Stmt = tuple

INT_MIN = -(1 << 63)
INT_MAX = (1 << 63) - 1


@dataclass
class Stats:
    folded: int = 0
    propagated: int = 0
    branches: int = 0
    unreachable: int = 0
    dropped: int = 0

    def merge(self, other: "Stats") -> None:
        self.folded += other.folded
        self.propagated += other.propagated
        self.branches += other.branches
        self.unreachable += other.unreachable
        self.dropped += other.dropped

    def __str__(self) -> str:
        return (
            f"folded={self.folded} propagated={self.propagated} "
            f"branches={self.branches} unreachable={self.unreachable} "
            f"dropped={self.dropped}"
        )


def _literal(node: Node) -> Optional[Node]:
    """Return a scalar literal node, or None if it is not one."""
    if not isinstance(node, tuple) or not node:
        return None
    if node[0] in ("int", "bool", "str"):
        return node
    return None


def _int(node: Node) -> Optional[int]:
    if node[0] == "int":
        return int(node[1])
    if node[0] == "bool":
        return 1 if node[1] else 0
    return None


def _trunc_div(a: int, b: int) -> int:
    """C-style signed division (truncate toward zero)."""
    q = abs(a) // abs(b)
    return -q if (a < 0) != (b < 0) else q


def _fold_int(op: str, a: int, b: int) -> Optional[int]:
    if op == "+":
        value = a + b
    elif op == "-":
        value = a - b
    elif op == "*":
        value = a * b
    elif op == "/":
        if b == 0:
            return None
        value = _trunc_div(a, b)
    elif op == "%":
        if b == 0:
            return None
        value = a - _trunc_div(a, b) * b
    elif op == "==":
        return int(a == b)
    elif op == "!=":
        return int(a != b)
    elif op == "<":
        return int(a < b)
    elif op == "<=":
        return int(a <= b)
    elif op == ">":
        return int(a > b)
    elif op == ">=":
        return int(a >= b)
    else:
        return None
    if value < INT_MIN or value > INT_MAX:
        return None
    return value


def _fold_bin(node: Node, stats: Stats) -> Optional[Node]:
    op = str(node[1])
    left = _literal(node[2])
    right = _literal(node[3])
    if left is None or right is None:
        return None

    lk, rk = left[0], right[0]

    if lk == "int" and rk == "int":
        value = _fold_int(op, int(left[1]), int(right[1]))
        if value is None:
            return None
        stats.folded += 1
        if op in ("==", "!=", "<", "<=", ">", ">="):
            return ("bool", bool(value))
        return ("int", value)

    if lk == "bool" and rk == "bool":
        if op == "&&":
            stats.folded += 1
            return ("bool", bool(left[1] and right[1]))
        if op == "||":
            stats.folded += 1
            return ("bool", bool(left[1] or right[1]))
        if op in ("==", "!="):
            stats.folded += 1
            if op == "==":
                return ("bool", bool(left[1]) == bool(right[1]))
            return ("bool", bool(left[1]) != bool(right[1]))
        # Relational bools go through v_cmp as 0/1 integers.
        value = _fold_int(op, 1 if left[1] else 0, 1 if right[1] else 0)
        if value is None:
            return None
        stats.folded += 1
        return ("bool", bool(value))

    if lk == "str" and rk == "str":
        a, b = str(left[1]), str(right[1])
        if op == "+":
            stats.folded += 1
            return ("str", a + b)
        if op in ("==", "!="):
            stats.folded += 1
            return ("bool", (a == b) if op == "==" else (a != b))
        if op in ("<", "<=", ">", ">="):
            # v_cmp uses strcmp, i.e. UTF-8 byte order.
            ab, bb = a.encode("utf-8"), b.encode("utf-8")
            value = {"<": ab < bb, "<=": ab <= bb, ">": ab > bb, ">=": ab >= bb}[op]
            stats.folded += 1
            return ("bool", value)

    return None


def _fold_un(node: Node, stats: Stats) -> Optional[Node]:
    op = str(node[1])
    value = _literal(node[2])
    if value is None:
        return None
    if op == "-" and value[0] == "int":
        n = int(value[1])
        if n == INT_MIN:
            return None
        stats.folded += 1
        return ("int", -n)
    if op == "!":
        if value[0] == "bool":
            stats.folded += 1
            return ("bool", not value[1])
        if value[0] == "int":
            stats.folded += 1
            return ("bool", int(value[1]) == 0)
        if value[0] == "str":
            stats.folded += 1
            return ("bool", str(value[1]) == "")
    return None


def _fold_len(node: Node, stats: Stats) -> Optional[Node]:
    value = _literal(node[1])
    if value is not None and value[0] == "str":
        stats.folded += 1
        return ("int", len(str(value[1]).encode("utf-8")))
    return None


class ExprIR:
    """Expression-only three-address IR.

    Each non-leaf operation gets a temporary; `values` maps temporaries back to
    rebuilt AST nodes.  Folding a temporary to a literal removes its original
    operation from the final tree automatically, because nothing else refers to
    it.
    """

    def __init__(self, env: Dict[str, Node], stats: Stats) -> None:
        self.env = env
        self.stats = stats
        self.insts: List[Tuple[str, str, tuple]] = []
        self.values: Dict[str, Node] = {}
        self.next_temp = 0

    def _temp(self) -> str:
        self.next_temp += 1
        return f"%{self.next_temp}"

    def leaf(self, node: Node) -> str:
        temp = self._temp()
        self.values[temp] = node
        return temp

    def emit(self, op: str, args: tuple) -> str:
        temp = self._temp()
        self.insts.append((temp, op, args))
        return temp

    def lower(self, node: Node) -> str:
        kind = node[0]
        if kind in ("int", "bool", "str", "float", "zero"):
            return self.leaf(node)
        if kind == "var":
            name = str(node[1])
            const = self.env.get(name)
            if const is not None:
                self.stats.propagated += 1
                return self.leaf(const)
            return self.leaf(node)
        if kind == "bin":
            left = self.lower(node[2])
            right = self.lower(node[3])
            return self.emit("bin", (str(node[1]), left, right))
        if kind == "un":
            value = self.lower(node[2])
            return self.emit("un", (str(node[1]), value))
        if kind == "len":
            value = self.lower(node[1])
            return self.emit("len", (value,))
        if kind == "index":
            base = self.lower(node[1])
            index = self.lower(node[2])
            return self.emit("index", (base, index))
        if kind == "field":
            parent = self.lower(node[1])
            return self.emit("field", (parent, str(node[2])))
        if kind == "push":
            base = self.lower(node[1])
            item = self.lower(node[2])
            return self.emit("push", (base, item))
        if kind == "call":
            args = tuple(self.lower(a) for a in node[2])
            if isinstance(node[1], str):
                return self.emit("call", (node[1], args))
            # Call through a value: keep the lowered callee expression.
            return self.emit("call", (self.lower(node[1]), args))
        if kind == "methodcall":
            receiver = self.lower(node[1])
            args = tuple(self.lower(a) for a in node[3])
            return self.emit("methodcall", (receiver, str(node[2]), args))
        if kind == "array":
            items = tuple(self.lower(a) for a in node[1])
            return self.emit("array", (items,))
        if kind == "map":
            pairs = tuple((self.lower(k), self.lower(v)) for k, v in node[1])
            return self.emit("map", (pairs,))
        if kind == "maptyped":
            pairs = tuple((self.lower(k), self.lower(v)) for k, v in node[2])
            return self.emit("maptyped", (str(node[1]), pairs))
        if kind == "slice":
            base = self.lower(node[1])
            start = self.lower(node[2])
            end = self.lower(node[3])
            return self.emit("slice", (base, start, end))
        if kind == "in":
            needle = self.lower(node[1])
            container = self.lower(node[2])
            return self.emit("in", (needle, container))
        if kind == "structlit":
            inits = tuple((str(k), self.lower(v)) for k, v in node[2])
            return self.emit("structlit", (str(node[1]), inits))
        if kind == "propagate":
            return self.emit("propagate", (self.lower(node[1]), str(node[2])))
        if kind == "orblock":
            return self.emit("orblock", (self.lower(node[1]), self.lower(node[2])))
        # Unknown nodes are passed through as leaves rather than failing here;
        # the C generator will report unsupported syntax with its own message.
        return self.leaf(node)

    def _rebuild(self, op: str, args: tuple) -> Node:
        def r(temp: str) -> Node:
            return self.values[temp]

        if op == "bin":
            return ("bin", args[0], r(args[1]), r(args[2]))
        if op == "un":
            return ("un", args[0], r(args[1]))
        if op == "len":
            return ("len", r(args[0]))
        if op == "index":
            return ("index", r(args[0]), r(args[1]))
        if op == "field":
            return ("field", r(args[0]), args[1])
        if op == "push":
            return ("push", r(args[0]), r(args[1]))
        if op == "call":
            # A leading `%` marks a lowered callee expression; anything else is
            # a plain function name.
            callee = r(args[0]) if args[0].startswith("%") else args[0]
            return ("call", callee, [r(a) for a in args[1]])
        if op == "methodcall":
            return ("methodcall", r(args[0]), args[1], [r(a) for a in args[2]])
        if op == "array":
            return ("array", [r(a) for a in args[0]])
        if op == "map":
            return ("map", [(r(k), r(v)) for k, v in args[0]])
        if op == "maptyped":
            return ("maptyped", args[0], [(r(k), r(v)) for k, v in args[1]])
        if op == "slice":
            return ("slice", r(args[0]), r(args[1]), r(args[2]))
        if op == "in":
            return ("in", r(args[0]), r(args[1]))
        if op == "structlit":
            return ("structlit", args[0], [(k, r(v)) for k, v in args[1]])
        if op == "propagate":
            return ("propagate", r(args[0]), args[1])
        if op == "orblock":
            return ("orblock", r(args[0]), r(args[1]))
        raise AssertionError("unknown IR op: " + op)

    def finish(self, root: str) -> Node:
        for temp, op, args in self.insts:
            node = self._rebuild(op, args)
            if op == "bin":
                folded = _fold_bin(node, self.stats)
            elif op == "un":
                folded = _fold_un(node, self.stats)
            elif op == "len":
                folded = _fold_len(node, self.stats)
            else:
                folded = None
            if folded is not None:
                node = folded
            self.values[temp] = node
        return self.values[root]


class StmtOpt:
    def __init__(self, stats: Stats) -> None:
        self.stats = stats
        self.env: Dict[str, Node] = {}
        # Variables declared from a non-literal expression (notably `?T` zero
        # values) must never be constant-propagated after a later literal
        # assignment: codegen still has to wrap the value for their declared
        # type.
        self.unknown: set = set()

    def expr(self, node: Node) -> Node:
        ir = ExprIR(self.env, self.stats)
        root = ir.lower(node)
        return ir.finish(root)

    def _forget(self, name: str) -> None:
        self.env.pop(name, None)

    def _root_name(self, node: Node) -> Optional[str]:
        kind = node[0]
        if kind == "var":
            return str(node[1])
        if kind in ("field", "index"):
            return self._root_name(node[1])
        return None

    def _remember(self, name: str, value: Node) -> None:
        if name in self.unknown:
            self._forget(name)
            return
        if _literal(value) is not None:
            self.env[name] = value
        else:
            self._forget(name)

    def block(self, stmts: list) -> list:
        out: List[Stmt] = []
        for st in stmts:
            if out and self._terminates(out[-1]):
                self.stats.unreachable += 1
                continue
            new = self.stmt(st)
            if new is not None:
                out.append(new)
        return out

    @staticmethod
    def _terminates(st: Optional[Stmt]) -> bool:
        return bool(st) and st[0] in ("return", "break", "cont")

    def stmt(self, st: Stmt) -> Optional[Stmt]:
        kind = st[0]
        if kind in ("mvardecl", "massign"):
            value = self.expr(st[2])
            names = [str(n) for n in st[1]]
            for name in names:
                self._forget(name)
            return (kind, names, value)
        if kind == "vardecl":
            name = str(st[1])
            value = self.expr(st[2])
            if _literal(value) is None:
                self.unknown.add(name)
            else:
                self.unknown.discard(name)
            self._remember(name, value)
            parts = ["vardecl", name, value, bool(st[3])]
            if len(st) > 4:
                parts.append(st[4])
            return tuple(parts)
        if kind == "assign":
            name = str(st[1])
            value = self.expr(st[2])
            self._remember(name, value)
            return ("assign", name, value)
        if kind == "inc":
            self._forget(str(st[1]))
            return st
        if kind == "set":
            value = self.expr(st[2])
            root = self._root_name(st[1])
            if root is not None:
                self._forget(root)
                if st[1][0] == "var":
                    self._remember(root, value)
            return ("set", st[1], value)
        if kind == "expr":
            return ("expr", self.expr(st[1]))
        if kind == "block":
            saved = dict(self.env)
            body = self.block(st[1])
            # A nested block may shadow names and assign outer variables; only
            # facts that still hold afterwards are safe to keep.
            self.env = {n: v for n, v in saved.items() if self.env.get(n) == v}
            return ("block", body)
        if kind == "if":
            cond = self.expr(st[1])
            if cond[0] == "bool":
                self.stats.branches += 1
                saved = dict(self.env)
                chosen = st[2] if cond[1] else st[3]
                if chosen is None:
                    new = None
                elif isinstance(chosen, list):
                    new = ("block", self.block(chosen))
                else:
                    new = self.stmt(chosen)
                self.env = {n: v for n, v in saved.items() if self.env.get(n) == v}
                return new
            then_env = dict(self.env)
            saved = self.env
            self.env = then_env
            then_body = self.block(st[2])
            # `block` may rebind `self.env` (a nested `if` replaces it), so the
            # post-state has to be read back instead of trusting `then_env`:
            # aliasing it here made a `dir = up` inside a nested `if` land in
            # the wrong dict and the old constant survived the merge.
            then_env = self.env
            else_env = dict(saved)
            self.env = else_env
            other = self.stmt(st[3]) if st[3] is not None else None
            else_env = self.env
            # Merge only constants that agree on both sides and existed before.
            merged: Dict[str, Node] = {}
            for name, value in saved.items():
                if then_env.get(name) == value and else_env.get(name) == value:
                    merged[name] = value
            self.env = merged
            return ("if", cond, then_body, other)
        if kind == "for":
            first = st[1]
            if first is not None:
                saved = dict(self.env)
                self.env = saved
                first = self.stmt(first)
            # Loop conditions and bodies run many times, so constants from the
            # surrounding scope must not be propagated into them: `i := 0;
            # for i < 5 { i++ }` would otherwise fold the condition forever.
            self.env = {}
            cond = self.expr(st[2])
            body = self.block(st[4])
            post = self.stmt(st[3]) if st[3] is not None else None
            # A loop may execute zero or many times; nothing learned before or
            # inside it survives the loop.
            self.env = {}
            return ("for", first, cond, post, body)
        if kind == "forin":
            iterable = self.expr(st[2])
            # The loop variable is not a constant and the body may run zero or
            # many times, so no outer constant facts are valid inside it.
            self.env = {}
            body = self.block(st[3])
            self.env = {}
            return ("forin", list(st[1]), iterable, body)
        if kind == "matchstmt":
            subject = self.expr(st[1])
            branches = []
            for branch in st[2]:
                # Any branch may assign outer variables; no fact survives a
                # match, and each branch starts from an empty environment.
                self.env = {}
                branches.append(("branch", branch[1], self.block(branch[2])))
                self.env = {}
            return ("matchstmt", subject, branches)
        if kind == "defer":
            # Defer bodies run after the surrounding statements; do not let
            # outer constants leak in or out.
            self.env = {}
            body = self.block(st[1])
            self.env = {}
            return ("defer", body)
        if kind == "assert":
            return ("assert", self.expr(st[1]), self.expr(st[2]) if st[2] is not None else None)
        if kind == "return":
            return ("return", self.expr(st[1]) if st[1] is not None else None)
        if kind in ("break", "cont"):
            return st
        return st

    def run(self, body: list) -> list:
        return self.block(body)


def optimize_functions(funcs: Dict[str, Tuple[List[str], list]], stats: Optional[Stats] = None) -> Dict[str, Tuple[List[str], list]]:
    stats = stats or Stats()
    out: Dict[str, Tuple[List[str], list]] = {}
    for name, (params, body) in funcs.items():
        opt = StmtOpt(stats)
        out[name] = (list(params), opt.run(body))
    return out


def optimize_methods(methods: Dict[Tuple[str, str], MethodDecl], stats: Optional[Stats] = None) -> Dict[Tuple[str, str], MethodDecl]:
    """Optimize method bodies with the same statement/expression pass as functions."""
    stats = stats or Stats()
    out: Dict[Tuple[str, str], MethodDecl] = {}
    for key, method in methods.items():
        opt = StmtOpt(stats)
        out[key] = replace(method, body=opt.run(method.body))
    return out


def optimize_program(funcs: Dict[str, Tuple[List[str], list]], stats: Optional[Stats] = None) -> Tuple[Dict[str, Tuple[List[str], list]], Stats]:
    stats = stats or Stats()
    return optimize_functions(funcs, stats), stats
