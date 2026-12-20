"""Pretend storages and chests that behave like the game's, plus the shared services, for test_hauler.py and test_economy.py. The real
goods.lua runs on top of them. Faults can be switched on: calls that do nothing, lose or double things."""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from mini_lua import STRINGS, LuaError, LuaTable, load  # noqa: E402

STRINGS["lower"] = lambda value: [value.lower()]
STRINGS["byte"] = lambda value, position=1: [ord(value[position - 1])]
SCRIPTS = os.path.join(ROOT, "mods", "LivingVillage", "Scripts")
N = load(os.path.join(SCRIPTS, "names.lua"))
COUNT, FRESH = "Count_5_C53A69004BB01EEBBA02CD86D4CBA6C6", "Freshness_32_16EF0F6B4BDB49968937E7818101A742"
CAPACITY, HP = "Capacity_23_50AE22D04A3D7347E4065A89669A08B5", "HP_26_6D4396FD41F514AABBF6B1AAFB9F4FF8"
STACKS = "Items_3_D270B57A4C1BFF2E48F4959E383134C8"


def text(value):
    return LuaTable(ToString=lambda s: [value])


def game_list(values):
    """A game array: ForEach(index, element) with element:get()."""
    def each(_self, fn):
        for index, value in enumerate(list(values), 1):
            fn(index, LuaTable(get=lambda s, v=value: [v]))
        return []
    return LuaTable(ForEach=each)


class Inventory(LuaTable):
    """stacks = { item: [[count, freshness, capacity, hp], ...] }. fault = None, "take" (nothing leaves), "put" (what is put vanishes) or "double"."""

    def __init__(self, weights, limit=1000.0, **stock):
        super().__init__()
        self.weights, self.stacks, self.fault, self.readable, self.between, self.calls = weights, {}, None, True, None, 0
        self.update({"valid": True, "FinalOverloadWeight": limit, "FindAllItemsOfID_InInventory": self.find, "RemoveItemFromInventory_ByName": self.remove,
                     "AddItemToInventory": self.add, "Inventory_New": LuaTable(Find=self.stacks_of)})
        for item, count in stock.items():
            self.fill(item, count)
        self.weigh()

    def fill(self, item, count, fresh=1.0, hp=100.0):
        if count:
            self.stacks.setdefault(item, []).append([int(count), fresh, 0, hp])
        self.weigh()

    def amount(self, item):
        return sum(s[0] for s in self.stacks.get(item, []))

    def weigh(self):
        self["CurrentTotalWeightOfInventory"] = float(sum(self.weights.get(i, 0) * s[0] for i, stacks in self.stacks.items() for s in stacks))

    def find(self, _self, item, a, b, c, found, count):
        n = self.amount(item)
        found["found"], count["Count"] = n > 0, n
        return []

    def stacks_of(self, _self, item):
        if item not in self.stacks or not self.readable:
            raise LuaError("no such key")
        return [LuaTable(get=lambda s: [LuaTable({STACKS: game_list([self.part(s) for s in self.stacks[item]])})])]

    @staticmethod
    def part(stack):
        return LuaTable({COUNT: stack[0], FRESH: stack[1], CAPACITY: stack[2], HP: stack[3]})

    def remove(self, _self, item, amount, left, removed):
        self.calls += 1
        if self.fault == "take":
            return []
        position, total = 1, amount
        for stack in self.stacks.get(item, []):
            part = min(stack[0], amount)
            if part:
                if self.readable:
                    removed[position] = self.part([part, *stack[1:]])
                    position += 1
                stack[0] -= part
                amount -= part
        left["CountLeft"] = amount
        self.stacks[item] = [s for s in self.stacks.get(item, []) if s[0] > 0]
        if self.between:  # production that happens in the same moment
            self.between(self, item)
        self.weigh()
        return []

    def add(self, _self, item, count, condition, hp, most, capacity, fresh, owner, show, update, pickup, delay, out):
        self.calls += 1
        assert count > 0 and count == int(count) and condition is True and show is False and pickup is False and hp <= most, (item, count, hp, most)
        if self.fault == "put":
            return []
        for stack in self.stacks.setdefault(item, []):
            if stack[1:] == [fresh, capacity, hp]:
                stack[0] += int(count)
                break
        else:
            self.stacks[item].append([int(count), fresh, capacity, hp])
        if self.fault == "double":
            self.stacks[item][-1][0] += int(count)
        self.weigh()
        return []


class Services:
    """core.lua without the game."""

    def __init__(self, config=None, store=None):
        self.config, self.says, self.log, self.stores, self.save, self.firsts = dict(config or {}), [], [], store if store is not None else {}, {}, {}

    def core(self):
        def attempt(fn, label=None):
            try:
                return [(fn() or [None])[0]]
            except Exception as error:  # like pcall in core.lua
                if label:
                    self.log.append(f"ERROR {label}: {error}")
                return [None]

        def as_list(array, convert=None):
            result = LuaTable()

            def one(index, element):
                value = element["get"](element)[0]
                value = (convert(value) or [None])[0] if convert else value
                if value is not None:
                    result[index] = value
                return []
            if isinstance(array, LuaTable) and "ForEach" in array:
                try:
                    array["ForEach"](array, one)
                except LuaError as error:
                    self.log.append(f"ERROR in a list: {error}")  # the real one stays silent, but a test should see it
            return [result]

        return LuaTable({
            "log": lambda t: self.log.append(t) or [], "say": lambda t: self.says.append(t) or [], "try": attempt, "list": as_list,
            "isValid": lambda o: [isinstance(o, LuaTable) and o.get("valid") is True], "first": lambda c: [self.firsts.get(c)],
            "number": lambda k, d: [self.config.get(k, d)], "text": lambda k, d: [self.config.get(k, d)],
            "store": lambda n: [self.stores.setdefault(n, LuaTable())], "save": lambda n: [], "village": lambda n: [self.save.setdefault(n, LuaTable())],
            "saveVillage": lambda n: [], "className": lambda o: [o.get("class", "None")]})

    def errors(self):
        return [line for line in self.log if "ERROR" in line]


class Checker:
    def __init__(self):
        self.failures = 0

    def __call__(self, name, ok, detail=""):
        self.failures += not ok
        print(("ok    " if ok else "FAIL  ") + name + ("" if ok else f"   {detail}"))

    def done(self):
        print("all good" if not self.failures else f"{self.failures} FAILED")
        sys.exit(1 if self.failures else 0)


def kind_of(value):
    return [{bool: "boolean", int: "number", float: "number", str: "string", type(None): "nil"}.get(type(value), "table" if isinstance(value, LuaTable) else "function")]


# Global functions of the game for load(..., extra).
GAME = {"FName": lambda n: [n], "type": kind_of}


def script(name):
    return os.path.join(SCRIPTS, name + ".lua")
