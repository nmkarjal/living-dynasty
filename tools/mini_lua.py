"""A very small Lua interpreter, just enough to run the mod's pure logic in tests. Not a general Lua: no metatables, patterns, goto or coroutines.

Lua tables become LuaTable, functions become Python callables that take and return lists of values.
"""
import functools
import math
import re

TOKEN = re.compile(r"""(?P<ws>\s+|--\[\[.*?\]\]|--[^\n]*)|(?P<str>"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*')
|(?P<num>\d+\.?\d*(?:[eE][+-]?\d+)?)|(?P<name>[A-Za-z_]\w*)|(?P<op>\.\.\.|\.\.|==|~=|<=|>=|//|[-+*/%^\#<>=(){}\[\];:,.])""", re.S | re.X)
KEYWORDS = set("and break do else elseif end false for function if in local nil not or repeat return then true until while".split())
BINARY = {"or": 1, "and": 2, "<": 3, ">": 3, "<=": 3, ">=": 3, "~=": 3, "==": 3, "..": 5, "+": 6, "-": 6, "*": 7, "/": 7, "//": 7, "%": 7, "^": 9}


class LuaError(Exception):
    pass


class LuaTable(dict):
    """Keys follow Lua: floats with an integer value are integers, and assigning nil removes a key."""

    def put(self, key, value):
        key = int(key) if isinstance(key, float) and key.is_integer() else key
        if key is None:
            raise LuaError("table index is nil")
        if value is None:
            self.pop(key, None)
        else:
            self[key] = value

    def length(self):
        n = 0
        while n + 1 in self:
            n += 1
        return n


class Break(Exception):
    pass


class Return(Exception):
    def __init__(self, values):
        self.values = values


class Scope:
    def __init__(self, parent=None):
        self.vars, self.parent = {}, parent

    def find(self, name):
        scope = self
        while scope:
            if name in scope.vars:
                return scope
            scope = scope.parent
        return None


def truthy(value):
    return value is not None and value is not False


def compile_lua(text):
    """Turns source text into a function(scope) that runs it."""
    tokens, pos, line = [], 0, 1
    while pos < len(text):
        m = TOKEN.match(text, pos)
        if not m:
            raise SyntaxError(f"line {line}: {text[pos]!r}")
        if m.lastgroup != "ws":
            tokens.append(("kw" if m.group() in KEYWORDS else m.lastgroup, m.group(), line))
        line += m.group().count("\n")
        pos = m.end()
    tokens.append(("eof", "", line))
    i = 0

    def peek(*values):
        return tokens[i][0] in ("kw", "op") and tokens[i][1] in values

    def take():
        nonlocal i
        i += 1
        return tokens[i - 1]

    def accept(value):
        return take() if peek(value) else None

    def expect(value):
        if not peek(value):
            raise SyntaxError(f"line {tokens[i][2]}: expected {value!r}, found {tokens[i][1]!r}")
        return take()

    def block(*ends):
        body = []
        while not peek(*ends) and tokens[i][0] != "eof":
            if accept(";"):
                continue
            body.append(statement())

        def run(scope):
            for step in body:
                step(scope)
        return run

    def names():
        found = [take()[1]]
        while accept(","):
            found.append(take()[1])
        return found

    def statement():
        at = tokens[i][2]
        if accept("if"):
            cases, otherwise = [], None
            condition = expr(); expect("then")
            cases.append((condition, block("elseif", "else", "end")))
            while accept("elseif"):
                condition = expr(); expect("then")
                cases.append((condition, block("elseif", "else", "end")))
            if accept("else"):
                otherwise = block("end")
            expect("end")

            def run_if(scope):
                for test, body in cases:
                    if truthy(one(test, scope)):
                        return body(Scope(scope))
                if otherwise:
                    otherwise(Scope(scope))
            return run_if
        if accept("while"):
            condition = expr(); expect("do"); body = block("end"); expect("end")

            def run_while(scope):
                try:
                    while truthy(one(condition, scope)):
                        body(Scope(scope))
                except Break:
                    pass
            return run_while
        if accept("for"):
            loop = names()
            numeric = accept("=")
            if not numeric:
                expect("in")
            sources = exprs(); expect("do"); body = block("end"); expect("end")

            def run_for(scope):
                values = many(sources, scope)
                if numeric:
                    start, stop, step = values[0], values[1], values[2] if len(values) > 2 else 1
                    series = []
                    while (start <= stop) if step > 0 else (start >= stop):
                        series.append([start]); start += step
                else:
                    series = values[0]  # pairs and ipairs return a ready list of rows
                try:
                    for row in series:
                        inner = Scope(scope)
                        for index, name in enumerate(loop):
                            inner.vars[name] = row[index] if index < len(row) else None
                        body(inner)
                except Break:
                    pass
            return run_for
        if accept("local"):
            if accept("function"):
                name = take()[1]; make = function()

                def run_local_function(scope):
                    scope.vars[name] = None
                    scope.vars[name] = make(scope)[0]
                return run_local_function
            targets = names()
            sources = exprs() if accept("=") else []

            def run_local(scope):
                values = many(sources, scope)
                for index, name in enumerate(targets):
                    scope.vars[name] = values[index] if index < len(values) else None
            return run_local
        if accept("function"):
            path = [take()[1]]
            while accept("."):
                path.append(take()[1])
            make = function()

            def run_function(scope):
                value = make(scope)[0]
                if len(path) == 1:
                    (scope.find(path[0]) or scope).vars[path[0]] = value
                else:
                    holder = scope.find(path[0]).vars[path[0]]
                    for key in path[1:-1]:
                        holder = holder[key]
                    holder.put(path[-1], value)
            return run_function
        if accept("return"):
            sources = [] if peek("end", "else", "elseif") or tokens[i][0] == "eof" else exprs()
            accept(";")

            def run_return(scope):
                raise Return(many(sources, scope))
            return run_return
        if accept("break"):
            def run_break(scope):
                raise Break()
            return run_break
        first, target = suffixed()
        if not peek("=", ","):
            return lambda scope: first(scope)
        targets = [target]
        while accept(","):
            targets.append(suffixed()[1])
        expect("="); sources = exprs()

        def run_assign(scope):
            values = many(sources, scope)
            for index, assign in enumerate(targets):
                assign(scope, values[index] if index < len(values) else None, at)
        return run_assign

    def function():
        expect("(")
        params = []
        while not accept(")"):
            params.append(take()[1]); accept(",")
        body = block("end"); expect("end")

        def make(scope):
            def call(*args):
                inner = Scope(scope)
                for index, name in enumerate(params):
                    inner.vars[name] = args[index] if index < len(args) else None
                try:
                    body(inner)
                except Return as result:
                    return result.values
                return []
            return [call]
        return make

    def exprs():
        found = [expr()]
        while accept(","):
            found.append(expr())
        return found

    def one(node, scope):
        values = node(scope)
        return values[0] if values else None

    def many(nodes, scope):
        values = []
        for index, node in enumerate(nodes):
            result = node(scope)
            values += result if index == len(nodes) - 1 else [result[0] if result else None]
        return values

    def expr(limit=0):
        at = tokens[i][2]
        if peek("not", "-", "#"):
            sign = take()[1]; inner = expr(8)

            def unary(scope):
                value = one(inner, scope)
                if sign == "not":
                    return [not truthy(value)]
                if sign == "-":
                    return [-value]
                return [value.length() if isinstance(value, LuaTable) else len(value)]
            left = unary
        else:
            left = simple()
        while peek(*BINARY) and BINARY[tokens[i][1]] > limit:
            op = take()[1]
            left = binary(op, left, expr(BINARY[op] - (1 if op in ("..", "^") else 0)), at)
        return left

    def binary(op, left, right, at):
        if op in ("and", "or"):
            def choose(scope):
                value = one(left, scope)  # only once, it may be a call that does something
                return [one(right, scope)] if truthy(value) == (op == "and") else [value]
            return choose

        def run(scope):
            a, b = one(left, scope), one(right, scope)
            if op == "==":
                return [a is b if isinstance(a, LuaTable) else a == b and isinstance(a, bool) == isinstance(b, bool)]
            if op == "~=":
                return [a is not b if isinstance(a, LuaTable) else a != b or isinstance(a, bool) != isinstance(b, bool)]
            if a is None or b is None or isinstance(a, (bool, LuaTable)) or isinstance(b, (bool, LuaTable)):
                raise LuaError(f"line {at}: cannot do {a!r} {op} {b!r}")
            if op == "..":
                return [to_string(a) + to_string(b)]
            return [{"<": lambda: a < b, ">": lambda: a > b, "<=": lambda: a <= b, ">=": lambda: a >= b, "+": lambda: a + b,
                     "-": lambda: a - b, "*": lambda: a * b, "/": lambda: a / b, "//": lambda: a // b, "%": lambda: a % b,
                     "^": lambda: float(a) ** b}[op]()]
        return run

    def simple():
        kind, value, _ = tokens[i]
        if kind == "num":
            take(); number = float(value) if any(c in value for c in ".eE") else int(value)
            return lambda scope: [number]
        if kind == "str":
            take(); text_value = value[1:-1].replace("\\n", "\n").replace('\\"', '"').replace("\\\\", "\\")
            return lambda scope: [text_value]
        if peek("nil", "true", "false"):
            constant = {"nil": None, "true": True, "false": False}[take()[1]]
            return lambda scope: [constant]
        if accept("function"):
            return function()
        if peek("{"):
            return table()
        return suffixed()[0]

    def table():
        expect("{")
        items = []
        while not accept("}"):
            if accept("["):
                key = expr(); expect("]"); expect("="); items.append((key, expr()))
            elif tokens[i][0] == "name" and tokens[i + 1][1] == "=" and tokens[i + 1][0] == "op":
                name = take()[1]; take(); items.append((lambda scope, name=name: [name], expr()))
            else:
                items.append((None, expr()))
            accept(",") or accept(";")

        def run(scope):
            result, position = LuaTable(), 1
            for index, (key, node) in enumerate(items):
                if key:
                    result.put(one(key, scope), one(node, scope))
                else:
                    values = node(scope) if index == len(items) - 1 else [one(node, scope)]
                    for value in values:
                        result.put(position, value); position += 1
            return [result]
        return run

    def suffixed():
        at = tokens[i][2]
        if accept("("):
            inner = expr(); expect(")")
            node, assign = (lambda scope: [one(inner, scope)]), None
        else:
            kind, name, _ = take()
            if kind != "name":
                raise SyntaxError(f"line {at}: unexpected {name!r}")

            def node(scope):
                owner = scope.find(name)
                if not owner:
                    raise LuaError(f"line {at}: unknown variable {name}")
                return [owner.vars[name]]

            def assign(scope, value, _at):
                owner = scope.find(name)
                if not owner:
                    raise LuaError(f"line {at}: assignment to undeclared variable {name}")
                owner.vars[name] = value
        while True:
            if peek(".", "["):
                if take()[1] == ".":
                    field = take()[1]; key = lambda scope, field=field: [field]
                else:
                    key = expr(); expect("]")
                node, assign = index(node, key, at)
            elif accept(":"):
                method = take()[1]; expect("("); args = [] if peek(")") else exprs(); expect(")")
                node, assign = method_call(node, method, args, at), None
            elif peek("("):
                take(); args = [] if peek(")") else exprs(); expect(")")
                node, assign = call(node, args, at), None
            else:
                return node, assign

    def index(holder, key, at):
        def get(scope):
            table_value, k = one(holder, scope), one(key, scope)
            if not isinstance(table_value, LuaTable):
                raise LuaError(f"line {at}: index {k!r} on {table_value!r}")
            return [table_value.get(int(k) if isinstance(k, float) and k.is_integer() else k)]

        def put(scope, value, _at):
            one(holder, scope).put(one(key, scope), value)
        return get, put

    def call(target, args, at):
        def run(scope):
            function_value = one(target, scope)
            if not callable(function_value):
                raise LuaError(f"line {at}: attempt to call {function_value!r}")
            return list(function_value(*many(args, scope)))
        return run

    def method_call(target, method, args, at):
        def run(scope):
            holder = one(target, scope)
            function_value = STRINGS.get(method) if isinstance(holder, str) else holder.get(method) if isinstance(holder, LuaTable) else None
            if not callable(function_value):
                raise LuaError(f"line {at}: no method {method!r} on {holder!r}")
            return list(function_value(holder, *many(args, scope)))
        return run

    return block()


def pattern(text):
    """Translates the simple Lua patterns our code uses."""
    text = text.replace("\\", "\\\\")  # a backslash is nothing special in Lua patterns
    for lua, regex in (("%d", r"\d"), ("%S", r"\S"), ("%w", r"\w"), ("%s", r"\s"), ("%l", "[a-z]"), ("%u", "[A-Z]"), ("%.", r"\."), ("|", r"\|")):
        text = text.replace(lua, regex)
    return text


def substitute(text, find, replacement):
    result, count = re.subn(pattern(find), re.sub(r"%(\d)", r"\\\1", replacement), text)
    return [result, count]


def match(text, find):
    found = re.search(pattern(find), text)
    return (list(found.groups()) or [found.group()]) if found else [None]


def find(text, wanted, start=1, plain=None):
    found = re.search(re.escape(wanted) if plain else pattern(wanted), text[start - 1:])
    return [found.start() + start, found.end() + start - 1] if found else [None]


def format_text(template, values):
    """Like real Lua: %d refuses 3.5, and %s takes anything."""
    converted = []
    for kind, value in zip(re.findall(r"%[-+ 0-9.]*([a-zA-Z])", template), values):
        if kind == "d":
            if not isinstance(value, (int, float)) or isinstance(value, bool) or value != int(value):
                raise LuaError(f"bad argument to 'format' (number has no integer representation): {value!r}")
            value = int(value)
        converted.append(to_string(value) if kind == "s" else value)
    return template % tuple(converted)


STRINGS = {
    "sub": lambda s, i, j=-1: [s[i - 1 if i > 0 else len(s) + i:j if j >= 0 else len(s) + j + 1]],
    "gmatch": lambda s, p: [[list(m.groups()) or [m.group()] for m in re.finditer(pattern(p), s)]],
    "format": lambda f, *a: [format_text(f, a)],
    "find": find, "gsub": substitute, "match": match, "lower": lambda s: [s.lower()], "upper": lambda s: [s.upper()],
}


def protected(function_value, *args):
    try:
        return [True, *function_value(*args)]
    except LuaError as error:
        return [False, str(error)]


def to_number(value):
    try:
        return None if value is None else float(value) if "." in str(value) else int(value)
    except ValueError:
        return None


def to_string(value):
    if isinstance(value, bool) or value is None:
        return {True: "true", False: "false", None: "nil"}[value]
    return str(value)


def library():
    scope = Scope()

    def lua(values):
        result = LuaTable()
        for key, value in values.items():
            result[key] = value
        return result

    def sort(table, compare=None):
        values = [table[k] for k in range(1, table.length() + 1)]
        if compare:
            values.sort(key=functools.cmp_to_key(lambda a, b: -1 if truthy((compare(a, b) or [None])[0]) else 1 if truthy((compare(b, a) or [None])[0]) else 0))
        else:
            values.sort()
        for position, value in enumerate(values, 1):
            table[position] = value
        return []

    def remove(table, position=None):
        n = table.length()
        position = position or n
        if not 1 <= position <= n:
            return [None]
        value = table[position]
        for k in range(position, n):
            table[k] = table[k + 1]
        del table[n]
        return [value]

    scope.vars.update(
        ipairs=lambda t: [[[k, t[k]] for k in range(1, t.length() + 1)]],
        pairs=lambda t: [[[k, v] for k, v in list(t.items())]],
        tostring=lambda v=None: [to_string(v)],
        tonumber=lambda v=None: [to_number(v)],
        pcall=protected,
        next=lambda t: [next(iter(t), None)],
        string=lua(STRINGS),
        os=lua({"clock": lambda: [0.0], "time": lambda: [0]}),
        math=lua({"floor": lambda v: [math.floor(v)], "ceil": lambda v: [math.ceil(v)], "max": lambda *v: [max(v)], "min": lambda *v: [min(v)],
                  "abs": lambda v: [abs(v)], "sqrt": lambda v: [math.sqrt(v)], "sin": lambda v: [math.sin(v)], "cos": lambda v: [math.cos(v)], "deg": lambda v: [math.degrees(v)],
                  "atan": lambda y, x=1: [math.atan2(y, x)], "huge": math.inf}),
        table=lua({"sort": sort, "insert": lambda t, v: t.put(t.length() + 1, v) or [], "remove": remove, "concat": lambda t, sep="": [sep.join(to_string(t[k]) for k in range(1, t.length() + 1))]}),
    )
    return scope


def to_lua(value):
    if isinstance(value, dict):
        result = LuaTable()
        for key, item in value.items():
            result.put(key, to_lua(item))
        return result
    if isinstance(value, (list, tuple)):
        return to_lua(dict(enumerate(value, 1)))
    return value


def ask(thing, method):
    """What Core.nameOf and Core.fullName do: a missing object has no name, and that is fine."""
    if not isinstance(thing, LuaTable) or dict.get(thing, "alive", True) is False or dict.get(thing, method) is None:
        return None
    result = dict.get(thing, method)(thing)[0]
    return dict.get(result, "ToString")(result)[0] if isinstance(result, LuaTable) else result


def load(path, modules=None, extra=None):
    """Runs a module file and returns its table. modules replaces what require() would load, extra adds global functions."""
    scope = library()
    scope.vars.update(extra or {})

    def require(name):
        if name not in (modules or {}):
            raise LuaError(f"module '{name}' not found")  # pcall(require, ...) can catch it, like in the game
        return [modules[name]]
    scope.vars["require"] = require
    core = (modules or {}).get("core")
    if core is not None:  # every pretend core gets these, unless it brings its own
        core.setdefault("nameOf", lambda thing=None: [ask(thing, "GetFName")])
        core.setdefault("fullName", lambda thing=None: [ask(thing, "GetFullName") or ""])
        core.setdefault("mayTest", lambda file=None: [True])
        core.setdefault("enabled", lambda key=None: [False])
        core.setdefault("isTrial", lambda: [False])
    try:
        compile_lua(open(path, encoding="utf-8").read())(Scope(scope))
    except Return as result:
        return result.values[0]
    return None
