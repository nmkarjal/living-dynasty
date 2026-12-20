"""Tests for the storage upgrades. Run: python -I tools/test_storage.py"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from mini_lua import LuaTable, load, to_lua  # noqa: E402

failures = 0


def check(name, ok, detail=""):
    global failures
    failures += not ok
    print(("ok    " if ok else "FAIL  ") + name + ("" if ok else f"   {detail}"))


class Game:
    def __init__(self, stock, food=(2000,), resource=(4000,), broken=False):
        self.stock, self.says, self.store, self.broken, self.near = dict(stock), [], LuaTable(), broken, "food1"
        self.places = {f"{k}{i}": (k, size) for k, sizes in (("food", food), ("resource", resource)) for i, size in enumerate(sizes, 1)}
        self.limit = {"food": sum(food), "resource": sum(resource)}
        core = {"number": lambda k, d: [d], "text": lambda k, d: [d], "store": lambda n: [self.store], "village": lambda n: [self.store], "saveVillage": lambda n: [], "log": lambda t: [], "say": lambda t: self.says.append(t) or []}
        world = {"storageBuildings": lambda k: [to_lua([dict(building=n, id="id" + n, limit=s) for n, (kind, s) in self.places.items() if kind == k])],
                 "storage": lambda k: [to_lua(dict(weight=100.5, limit=self.limit[k]))], "setStorageLimit": lambda k, v: self.limit.update({k: v}) or [],
                 "metersToPlayer": lambda b: [5 if b == self.near else 90], "stock": lambda i: [self.stock.get(i, 0)], "takeFromStorage": self.take}
        self.m = load(os.path.join(ROOT, "mods", "LivingVillage", "Scripts", "storage.lua"), {"core": LuaTable(core), "world": LuaTable(world)})
        self.m["worldLoaded"]()

    def take(self, item, amount):
        if self.broken:
            return [0]
        self.stock[item] -= amount
        return [amount]

    def ticks(self):
        for _ in range(20):
            self.m["tick"]()


RICH = dict(Log=500, Plank=500, Rock=500)


def buy(game, times=1):
    for _ in range(times):
        game.m["upgrade"](); game.m["upgrade"]()


g = Game(RICH)
g.m["upgrade"]()
check("first press only asks", g.limit["food"] == 2000 and g.stock == RICH and "from 2000 to 3000" in g.says[-1], g.says)
g.m["upgrade"]()
check("second press builds one step and pays", g.limit["food"] == 3000 and g.stock == dict(Log=485, Plank=490, Rock=480), (g.limit, g.stock))
buy(g)
check("the second step costs twice as much", g.limit["food"] == 4000 and g.stock["Log"] == 455, (g.limit, g.stock))
buy(g)
check("the third three times: 5000 kg", g.limit["food"] == 5000 and g.stock["Log"] == 410, (g.limit, g.stock))
buy(g)
check("then it is full size", "as big as it gets" in g.says[-1] and g.limit["food"] == 5000 and g.stock["Log"] == 410, g.says[-1])
g.limit["food"] = 2000; g.ticks()
check("the game resets the limit: it comes back", g.limit["food"] == 5000)
check("the other storage is untouched", g.limit["resource"] == 4000)
g.near = "resource1"; buy(g, 4)
check("resource storage goes to 8000 in four steps", g.limit["resource"] == 8000 and g.stock["Log"] == 260, (g.limit, g.stock))
g = Game(RICH, food=(2000, 2000))
buy(g, 3)
check("two food storages, one full size: 7000", g.limit["food"] == 7000)
g.near = "food2"; buy(g, 3)
check("both full size: 10000", g.limit["food"] == 10000)
g = Game(dict(Log=500, Plank=5)); buy(g)
check("too little material: says what is missing, takes nothing", g.limit["food"] == 2000 and g.stock["Log"] == 500 and "5/10 Plank" in g.says[-1], g.says[-1])
g = Game(RICH, food=(1000,)); g.m["upgrade"]()
check("small storage has to be built up first", "first" in g.says[-1], g.says)
g = Game(RICH, broken=True); buy(g)
check("if paying fails, nothing is upgraded", g.limit["food"] == 2000 and "Nothing was upgraded" in g.says[-1], g.says[-1])
g = Game(RICH); g.ticks()
check("without upgrades the limit is never touched", g.limit == dict(food=2000, resource=4000))
g.m["upgrade"](); print("      it says:", g.says[-1])
sys.exit(failures > 0)
