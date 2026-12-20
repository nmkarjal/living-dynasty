"""Saves, loads and branches: does every save get its own mod data back? Run: python -I tools/test_savedata.py"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from mini_lua import LuaError, LuaTable, load  # noqa: E402

SCRIPTS = os.path.join(ROOT, "mods", "LivingVillage", "Scripts")
N = load(os.path.join(SCRIPTS, "names.lua"))
failures, disk, logs = 0, {}, []


def check(name, ok, detail=""):
    global failures
    failures += not ok
    print(("ok    " if ok else "FAIL  ") + name + ("" if ok else f"   {detail}"))


def attempt(function, label=None):
    try:
        return [(function() or [None])[0]]
    except LuaError:
        return [None]


class Game:
    """One start of the game. The disk stays."""

    def __init__(self):
        self.memory = {name: LuaTable(data) for name, data in disk.items()}
        self.clock, self.saved, self.has_reference = [1, 1, 1, 8, 0, 0], None, True
        core = {"store": self.store, "save": lambda n: disk.update({n: dict(self.memory[n])}) or [], "forget": lambda n: [self.memory.pop(n, None), disk.pop(n, None)] and [],
                "log": lambda t: logs.append(t) or [], "try": attempt, "first": self.first}
        self.core = LuaTable(core)
        self.module = load(os.path.join(SCRIPTS, "savedata.lua"), {"core": self.core, "world": LuaTable(), "names": N})

    def store(self, name):
        return [self.memory.setdefault(name, LuaTable())]

    def time(self, clock):
        T = N["ST_Time"]
        return LuaTable({T[k]: v for k, v in zip(("Year", "Season", "Day", "Hour", "Minute", "Second"), clock)})

    def first(self, cls):
        if cls == "BP_TimeManager_C":
            return [LuaTable(Time=self.time(self.clock))]
        return [LuaTable(SaveGameReference=LuaTable(Time=self.time(self.saved))) if self.saved and self.has_reference else None]

    def load(self, clock):
        self.clock, self.saved = list(clock), list(clock)
        self.module["worldLoaded"]()
        return self.data()

    def data(self):
        return self.core["village"]("purse")[0]

    def play(self, hours):
        for _ in range(hours):
            self.clock[3] += 1
            if self.clock[3] == 24:
                self.clock[3], self.clock[2] = 0, self.clock[2] + 1
            self.module["newHour"](None)

    def save(self):
        self.saved = list(self.clock)
        for _ in range(10):
            self.module["tick"]()
        return list(self.clock)


g = Game()
purse = g.load([1, 1, 1, 8, 0, 5])
check("a new village starts empty", not purse)
purse["coins"] = 100; purse["name"] = "the author's purse"
g.play(3); first = g.save()
purse["coins"] = 250
g.play(30); second = g.save()
purse["coins"] = 999
g = Game()
check("the second save has its own data", g.load(second)["coins"] == 250, g.data())
check("so does the first", g.load(first)["coins"] == 100, g.data())
check("text survives too", g.data()["name"] == "the author's purse")
g.data()["coins"] = 120; g.play(2); third = g.save()
g = Game()
check("playing on from the first save doesn't hurt the second", g.load(second)["coins"] == 250 and g.load(third)["coins"] == 120)
check("what was never saved is gone, like in the game", 999 not in [v for d in disk.values() for k, v in d.items() if d is disk.get("village_" + "-".join(map(str, second)))])
g.load([3, 0, 7, 12, 0, 0])
check("an unknown save gets nothing from somebody else", not g.data(), g.data())
g.load(second); g.data()["coins"] = 300; g.play(60)
check("only a few hourly copies stay on disk", sum(v == "hour" for v in disk["villages"].values()) <= 5 and len([k for k in disk if k.startswith("village_")]) == len(disk["villages"]), disk["villages"])
clock = list(g.clock); clock[4] = 30
g = Game(); g.has_reference = False
check("no save moment from the game: the copy from the same hour is used", g.load(clock)["coins"] == 300, logs[-1])
g.has_reference = True
check("the copies of real saves are still there", g.load(first)["coins"] == 100 and g.load(second)["coins"] == 250)
print("      log:", logs[-1])
sys.exit(failures > 0)
