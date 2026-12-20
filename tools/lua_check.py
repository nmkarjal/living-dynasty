"""Static check of a Lua mod without running it: syntax, undefined globals, use before definition, and game names missing from the dump.

Usage: python -I tools/lua_check.py <file.lua> [more.lua ...] [UE4SS_ObjectDump.txt]
"""
import re
import sys

TOKEN = re.compile(r"""(?P<ws>\s+|--\[\[.*?\]\]|--[^\n]*)|(?P<str>"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'|\[\[.*?\]\])
|(?P<num>0[xX][0-9a-fA-F]+|\d+\.?\d*(?:[eE][+-]?\d+)?|\.\d+)|(?P<name>[A-Za-z_]\w*)
|(?P<op>\.\.\.|\.\.|==|~=|<=|>=|//|::|<<|>>|[-+*/%^\#&~|<>=(){}\[\];:,.])""", re.S | re.X)
KEYWORDS = set("and break do else elseif end false for function goto if in local nil not or repeat return then true until while".split())
BINARY = {"or": 1, "and": 2, "<": 3, ">": 3, "<=": 3, ">=": 3, "~=": 3, "==": 3, "..": 5, "+": 6, "-": 6, "*": 7, "/": 7, "//": 7, "%": 7, "^": 9}
GLOBALS = set("""package StaticConstructObject dofile LIVING_VILLAGE_FOLDER io os debug math string table pcall type tostring tonumber pairs ipairs error assert select print require next
FindFirstOf FindAllOf StaticFindObject LoadAsset RegisterHook RegisterKeyBind Key ModifierKey FName FText ExecuteInGameThread
ExecuteInGameThreadWithDelay LoopInGameThreadWithDelay LAB_ROOT GenerateSDK GenerateLuaTypes DumpAllObjects""".split())


class Parser:
    def __init__(self, text):
        self.toks, pos, line = [], 0, 1
        while pos < len(text):
            m = TOKEN.match(text, pos)
            if not m:
                raise SyntaxError(f"line {line}: unexpected character {text[pos]!r}")
            kind, value = m.lastgroup, m.group()
            if kind != "ws":
                self.toks.append(("kw" if value in KEYWORDS and kind == "name" else kind, value, line))
            line += value.count("\n")
            pos = m.end()
        self.toks.append(("eof", "<eof>", line))
        self.i, self.scopes, self.problems, self.members, self.locals = 0, [set()], [], {}, [0]

    def peek(self, *values):
        t = self.toks[self.i]
        return t[0] in ("kw", "op") and t[1] in values

    def next(self):
        self.i += 1
        return self.toks[self.i - 1]

    def accept(self, value):
        if self.peek(value):
            return self.next()
        return None

    def expect(self, value):
        t = self.toks[self.i]
        if not self.peek(value):
            raise SyntaxError(f"line {t[2]}: expected {value!r}, found {t[1]!r}")
        return self.next()

    def name(self):
        t = self.next()
        if t[0] != "name":
            raise SyntaxError(f"line {t[2]}: expected a name, found {t[1]!r}")
        return t[1]

    def declare(self, *names):
        self.scopes[-1].update(names)
        self.locals[-1] += len(names)

    def use(self, name, line):
        if not any(name in s for s in self.scopes) and name not in GLOBALS:
            self.problems.append(f"line {line}: '{name}' is not defined at this point")

    def block(self, *ends, declare=()):
        self.scopes.append(set())
        self.declare(*declare)
        while not self.peek(*ends) and self.toks[self.i][0] != "eof":
            if self.statement():
                break
        self.scopes.pop()

    def statement(self):
        t = self.toks[self.i]
        if self.accept(";"):
            return False
        if self.accept("if"):
            self.expr(); self.expect("then"); self.block("elseif", "else", "end")
            while self.accept("elseif"):
                self.expr(); self.expect("then"); self.block("elseif", "else", "end")
            if self.accept("else"):
                self.block("end")
            self.expect("end")
        elif self.accept("while"):
            self.expr(); self.expect("do"); self.block("end"); self.expect("end")
        elif self.accept("do"):
            self.block("end"); self.expect("end")
        elif self.accept("for"):
            names = [self.name()]
            if self.accept("="):
                self.exprs()
            else:
                while self.accept(","):
                    names.append(self.name())
                self.expect("in"); self.exprs()
            self.expect("do"); self.block("end", declare=names); self.expect("end")
        elif self.accept("repeat"):
            self.block("until"); self.expect("until"); self.expr()
        elif self.accept("function"):
            line = self.toks[self.i][2]
            self.use(self.name(), line)
            method = False
            while self.peek(".", ":"):
                method = self.next()[1] == ":"
                self.name()
            self.body(method)
        elif self.accept("local"):
            if self.accept("function"):
                self.declare(self.name()); self.body(False)
            else:
                names = [self.name()]
                while self.accept(","):
                    names.append(self.name())
                if self.accept("="):
                    self.exprs()
                self.declare(*names)
        elif self.accept("return"):
            if not self.peek("end", "else", "elseif", "until", ";") and self.toks[self.i][0] != "eof":
                self.exprs()
            self.accept(";")
            return True
        elif self.accept("break"):
            pass
        else:
            kind = self.suffixed()
            if self.peek("=", ","):
                while self.accept(","):
                    self.suffixed()
                self.expect("="); self.exprs()
            elif kind != "call":
                raise SyntaxError(f"line {t[2]}: statement is not a call or assignment")
        return False

    def body(self, method):
        self.expect("(")
        params = ["self"] if method else []
        while not self.accept(")"):
            if self.accept("..."):
                params.append("...")
            else:
                params.append(self.name())
            self.accept(",")
        self.locals.append(0)
        self.block("end", declare=params)
        count = self.locals.pop()
        if count > 200:
            self.problems.append("more than 200 locals in one function")
        self.expect("end")

    def exprs(self):
        self.expr()
        while self.accept(","):
            self.expr()

    def expr(self, limit=0):
        if self.peek("not", "-", "#", "~"):
            self.next(); self.expr(8)
        else:
            self.simple()
        while self.toks[self.i][1] in BINARY and self.toks[self.i][0] in ("kw", "op") and BINARY[self.toks[self.i][1]] > limit:
            op = self.next()[1]
            self.expr(BINARY[op] - (1 if op in ("..", "^") else 0))

    def simple(self):
        t = self.toks[self.i]
        if t[0] in ("num", "str") or self.peek("nil", "true", "false", "..."):
            self.next()
        elif self.accept("function"):
            self.body(False)
        elif self.peek("{"):
            self.table()
        else:
            self.suffixed()

    def table(self):
        self.expect("{")
        while not self.accept("}"):
            if self.accept("["):
                self.expr(); self.expect("]"); self.expect("="); self.expr()
            elif self.toks[self.i][0] == "name" and self.toks[self.i + 1][1] == "=" and self.toks[self.i + 1][0] == "op":
                self.next(); self.next(); self.expr()
            else:
                self.expr()
            if not self.peek("}") and not (self.accept(",") or self.accept(";")):
                raise SyntaxError(f"line {self.toks[self.i][2]}: missing comma in table, found {self.toks[self.i][1]!r}")

    def suffixed(self):
        t = self.next()
        if t[1] == "(" and t[0] == "op":
            self.expr(); self.expect(")"); kind = "paren"
        elif t[0] == "name":
            self.use(t[1], t[2]); kind = "name"
        else:
            raise SyntaxError(f"line {t[2]}: unexpected {t[1]!r}")
        base = t[1]
        while True:
            line = self.toks[self.i][2]
            if self.accept("."):
                self.members.setdefault(self.name(), (line, base)); kind = "index"
            elif self.accept("["):
                self.expr(); self.expect("]"); kind = "index"
            elif self.accept(":"):
                self.members.setdefault(self.name(), (line, base)); self.args(); kind = "call"
            elif self.peek("(", "{") or self.toks[self.i][0] == "str":
                self.args(); kind = "call"
            else:
                return kind

    def args(self):
        if self.toks[self.i][0] == "str":
            self.next()
        elif self.peek("{"):
            self.table()
        else:
            self.expect("(")
            if not self.peek(")"):
                self.exprs()
            self.expect(")")


def check(path, dump, known):
    text = open(path, encoding="utf-8").read()
    parser = Parser(text)
    while parser.toks[parser.i][0] != "eof":
        parser.statement()
    print(f"{path}: syntax ok, {parser.locals[0]} top-level locals")
    for problem in parser.problems:
        print("  PROBLEM", problem)
    if "core.lua" not in path:  # these crash the game when the object does not exist, see Core.nameOf
        for number, line in enumerate(text.splitlines(), 1):
            for call in re.findall(r":(GetFName|GetFullName|GetClass|GetOuter)\(", line.split("--")[0]):
                print(f"  PROBLEM line {number}: {call} crashes on a missing object, use Core.nameOf, Core.fullName or Core.className")
    if dump:
        missing = {m: w for m, w in parser.members.items() if m not in known}
        print("  names not in the dump (must all be ours or UE4SS's): " + ", ".join(f"{m} ({line})" for m, (line, _) in sorted(missing.items(), key=lambda x: x[1][0])))
        for asset in sorted(set(re.findall(r'"(/(?:Game|Script)/[^"]+)"', text))):
            if asset not in dump:
                print("  MISSING  " + asset)


def main():
    files = [a for a in sys.argv[1:] if a.endswith(".lua")]
    dumps = [a for a in sys.argv[1:] if not a.endswith(".lua")]
    dump = open(dumps[0], encoding="utf-8", errors="replace").read() if dumps else ""
    known = set(re.findall(r"[:.]([A-Za-z_]\w*)", dump))
    for path in files:
        check(path, dump, known)


main()
