"""Runs the whole Production Manager module against a pretend village. Run: python -I tools/test_production.py"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from mini_lua import LuaTable, load, to_lua  # noqa: E402

SCRIPTS = os.path.join(ROOT, "mods", "LivingVillage", "Scripts")
failures = 0


def check(name, ok, detail=""):
    global failures
    failures += not ok
    print(("ok    " if ok else "FAIL  ") + name + ("" if ok else f"   {detail}"))


class Village:
    """Woodshed, hunting lodge, kitchen and well. Percentages, totals and stocks behave like in the game."""

    RECIPES = {  # key: item, makes, costs, per working hour at 100%, storage
        "Log": ("Log", 1, {}, 8.5, "resource"), "Firewood": ("Firewood", 4, {"Log": 1}, 8.0, "resource"), "Stick": ("Stick", 1, {}, 20, "resource"),
        "Meat": ("Meat", 1, {}, 13, "food"), "DriedMeat": ("DriedMeat", 1, {"Meat": 1}, 15, "food"), "Leather": ("Leather", 1, {}, 6, "resource"),
        "RoastedMeat_RawMeat": ("RoastedMeat", 1, {"Meat": 1}, 12, "food"), "BucketWithWater": ("BucketWithWater", 1, {"Bucket": 1}, 5, "food"),
    }
    FOOD = {"Meat": 0.09, "DriedMeat": 0.10, "RoastedMeat": 0.12}
    EATEN = {"Firewood": 18, "BucketWithWater": 8, "Log": 12, "Leather": 2}

    def __init__(self, stock, start, food_limit=2000, people=24):
        self.stock, self.people, self.limit = dict(stock), people, {"food": food_limit, "resource": 4000}
        self.buildings = {n: {"id": f"Player_{n}_1", "keys": list(p), "power": {k: [v] * 4 for k, v in p.items()}, "total": [sum(p.values())] * 4, "workers": 1}
                          for n, p in start.items()}
        self.hour, self.day, self.season, self.used, self.says, self.log, self.store, self.sets = 8, 1, 1, dict(self.EATEN), [], [], LuaTable(), 0
        self.near, self.made, self.chest, self.locked = "Woodshed", dict(Log=100), dict(CopperAxe=20), ()
        self.module = self.boot()

    def boot(self):
        w = {
            "time": lambda: [to_lua(dict(hour=self.hour, day=self.day, season=self.season))],
            "buildings": lambda: [to_lua(list(self.buildings))], "buildingId": lambda b: [self.buildings[b]["id"]], "buildingName": lambda b: [b],
            "workers": lambda b: [self.buildings[b]["workers"]], "products": self.products, "isSeasonal": lambda b: [False], "setPower": self.set_power,
            "stock": lambda i: [int(self.stock.get(i, 0))], "yesterday": lambda: [to_lua(self.used), to_lua(self.made)],
            "chests": lambda: [to_lua(["chest"])], "countIn": lambda c, i: [self.chest.get(i, 0)], "isLocked": lambda p: [p["key"] in self.locked],
            "toolFamilies": lambda: [to_lua({1: ["CopperAxe", "StoneAxe"]})], "foods": lambda: [to_lua(self.FOOD)],
            "population": lambda: [self.people], "ownTotals": lambda: [""], "metersToPlayer": lambda b: [5 if b == self.near else 80],
            "item": lambda i: [to_lua(dict(hp={"CopperAxe": 150, "StoneAxe": 50}.get(i, 0), price={"CopperAxe": 220, "StoneAxe": 7}.get(i, 1), storage=next((r[4] for r in self.RECIPES.values() if r[0] == i), "resource")))],
            "storage": lambda k: [to_lua(dict(weight=self.weight(k), limit=self.limit[k]))],
        }

        def attempt(fn, label=None):
            return [(fn() or [None])[0]]

        c = {"log": lambda t: self.log.append(t) or [], "say": lambda t, who=None: self.says.append(t) or [], "number": lambda k, d: [d], "try": attempt,
             "numbersWithPrefix": lambda p: [LuaTable()], "store": lambda n: [self.store], "save": lambda n: [], "isValid": lambda b: [True], "errors": 0}
        planner = load(os.path.join(SCRIPTS, "planner.lua"))
        lua = lambda d: LuaTable(d)  # noqa: E731
        self.demand = load(os.path.join(SCRIPTS, "demand.lua"))
        return load(os.path.join(SCRIPTS, "production.lua"), {"core": lua(c), "world": lua(w), "planner": planner, "demand": self.demand})

    def weight(self, kind):
        return sum(n * 0.2 for i, n in self.stock.items() if any(r[0] == i and r[4] == kind for r in self.RECIPES.values()))

    def products(self, b, season):
        rows = []
        for key in self.buildings[b]["keys"]:
            item, makes, costs, _, _ = self.RECIPES[key]
            rows.append(dict(key=key, item=item, makes=makes, costs=[dict(item=i, count=n) for i, n in costs.items()],
                             power=list(self.buildings[b]["power"][key]), inSeason=True, noTool=False, tool=1 if key == "Log" else 0, wear=2 if key == "Log" else 0))
        return [to_lua(rows)]

    def set_power(self, b, products, wanted):
        place = self.buildings[b]
        for index, values in wanted.items():
            key = place["keys"][index - 1]
            place["power"][key] = [values[s] for s in range(1, 5)]
            products[index]["power"] = values
        place["total"] = [sum(place["power"][k][s] for k in place["keys"]) for s in range(4)]
        self.sets += 1
        return []

    def power(self, b):
        return {k: v[self.season] for k, v in self.buildings[b]["power"].items()}

    def hours(self, count):
        for _ in range(count):
            for _ in range(60):
                self.module["tick"]()
            if 8 <= self.hour < 18:
                for place in self.buildings.values():
                    for key, power in place["power"].items():
                        item, makes, costs, rate, storage = self.RECIPES[key]
                        crafts = rate * place["workers"] * power[self.season] / 100 / makes
                        for i, n in costs.items():
                            if i != "Bucket":
                                crafts = min(crafts, self.stock.get(i, 0) / n)
                        if self.weight(storage) >= self.limit[storage]:
                            crafts = 0
                        for i, n in costs.items():
                            self.stock[i] = self.stock.get(i, 0) - crafts * n * (i != "Bucket")
                        self.stock[item] = self.stock.get(item, 0) + crafts * makes
                for i, n in self.EATEN.items():
                    self.stock[i] = max(0, self.stock.get(i, 0) - n / 10)
                need = self.people * 0.03
                for i, value in sorted(self.FOOD.items(), key=lambda x: -x[1]):
                    eaten = min(self.stock.get(i, 0), need / value)
                    self.stock[i] = self.stock.get(i, 0) - eaten; need -= eaten * value
            self.hour += 1
            if self.hour == 24:
                self.hour, self.day = 0, self.day + 1


START = {"Woodshed": {"Log": 60, "Stick": 0, "Firewood": 40}, "Lodge": {"Meat": 80, "DriedMeat": 10, "Leather": 10}, "Kitchen": {"RoastedMeat_RawMeat": 100}, "Well": {"BucketWithWater": 50}}
NORMAL = dict(Log=40, Firewood=60, Stick=0, Meat=60, DriedMeat=40, RoastedMeat=40, Leather=10, BucketWithWater=40, Bucket=50)

v = Village(NORMAL, START)
v.hours(48)
check("off by default: nothing is touched", v.sets == 0)
v.module["toggle"]()
v.hours(24 * 30)
check("30 days: food, water and firewood stay above zero", all(v.stock[i] > 0 for i in ("Firewood", "BucketWithWater")) and v.stock["RoastedMeat"] + v.stock["DriedMeat"] > 0, v.stock)
check("30 days: no pointless piles", v.stock["Log"] < 200 and v.stock["Firewood"] < 250 and v.stock["BucketWithWater"] < 120, v.stock)
check("sticks stay off, because you never switched them on", v.power("Woodshed")["Stick"] == 0)
check("totals always match the products", all(p["total"][s] == sum(x[s] for x in p["power"].values()) and p["total"][s] <= 100 for p in v.buildings.values() for s in range(4)))
check("about one change per workplace and day at most", v.sets <= 30 * 4 * 1.5, v.sets)
print("      stocks after 30 days:", {k: round(n) for k, n in v.stock.items()}, "changes:", v.sets)

v.buildings["Woodshed"]["power"]["Log"] = [35] * 4
v.hours(3)
check("your own change locks that workplace", v.power("Woodshed")["Log"] == 35 and any("You changed the Woodshed" in s for s in v.says), v.says[-3:])
v.hours(48)
check("and it stays yours", v.power("Woodshed")["Log"] == 35)
v.buildings["Woodshed"]["power"]["Stick"] = [5] * 4
yours = v.power("Woodshed")
v.module["toggleLock"]()
v.hours(30)
check("F6 gives it back", not any(k.startswith("lock/") for k in v.store) and v.power("Woodshed") != yours, v.says[-2:])
check("never above 100 after giving back", sum(v.power("Woodshed").values()) <= 100, v.power("Woodshed"))
v.module["toggle"]()
check("switching off restores your settings", {b: {k: p[0] for k, p in d["power"].items()} for b, d in v.buildings.items()} == dict(START, Woodshed=yours), {b: v.power(b) for b in v.buildings})
check("and cleans up after itself", not [k for k in v.store if k != "on"], list(v.store))
before = v.sets
v.hours(48)
check("off means off", v.sets == before)

v = Village(dict(NORMAL, Firewood=0, Log=30), dict(START, Woodshed={"Log": 100, "Stick": 0, "Firewood": 0}))
v.module["toggle"](); v.hours(2)
check("no firewood at all: switched on even though you had it off", v.power("Woodshed")["Firewood"] >= 50, v.power("Woodshed"))
check("and you are warned", any("firewood left" in s for s in v.says), v.says)
v.module["toggle"]()
check("switching off takes it away again", v.power("Woodshed") == {"Log": 100, "Stick": 0, "Firewood": 0}, v.power("Woodshed"))

v = Village(dict(NORMAL, Meat=9001.3, DriedMeat=2000, Leather=0), START)
v.module["toggle"](); v.hours(2)
check("full food storage: hunters stop meat and do leather", v.power("Lodge")["Meat"] == 0 and v.power("Lodge")["Leather"] >= 95, v.power("Lodge"))
check("and you are told once, not every hour", sum("Food Storage is full" in s for s in v.says) == 1, v.says)

v = Village(NORMAL, START)
v.module["toggle"](); v.hours(5)
managed = {b: v.power(b) for b in v.buildings}
for b, d in v.buildings.items():
    d["power"] = {k: [p] * 4 for k, p in START[b].items()}
v.module = v.boot(); v.module["worldLoaded"](); v.hours(2)
check("loading an older save is not mistaken for your change", not any("You changed" in s for s in v.says), v.says)
v.module["toggle"]()
check("and switching off afterwards still restores", {b: {k: p[0] for k, p in d["power"].items()} for b, d in v.buildings.items()} == START)

Village.RECIPES = dict(Village.RECIPES, Stew=("Stew", 1, {"Meat": 1}, 6, "food"), Soup=("Soup", 1, {"Meat": 1}, 6, "food"))
Village.FOOD = dict(Village.FOOD, Stew=0.3, Soup=0.3)
v = Village(dict(NORMAL, Stew=0, Soup=0, RoastedMeat=150), dict(START, Kitchen={"RoastedMeat_RawMeat": 100, "Stew": 0, "Soup": 0}))
v.module["toggle"](); v.hours(24 * 6)
check("food you never switched on stays off", v.power("Kitchen")["Stew"] == 0)
v = Village(dict(NORMAL, Stew=0, Soup=0, RoastedMeat=150), dict(START, Kitchen={"RoastedMeat_RawMeat": 90, "Stew": 5, "Soup": 5}))
v.module["toggle"](); v.hours(24 * 15)
made = [k for k in ("RoastedMeat", "Stew", "Soup", "DriedMeat", "Meat") if v.stock[k] * v.FOOD[k] > 1]
check("15 days with five foods: at least four kinds in storage", len(made) >= 4, v.stock)
v.module["report"]()
check("the report counts the kinds", "kinds)" in v.says[-1], v.says[-1]); print("      F8 says:", v.says[-1])

Village.RECIPES = dict(Village.RECIPES, StoneAxe=("StoneAxe", 1, {"Stick": 2}, 1, "resource"), CopperAxe=("CopperAxe", 1, {"CopperBar": 1}, 1, "resource"))
SMITHY = dict(START, Smithy={"StoneAxe": 0, "CopperAxe": 0})
v = Village(dict(NORMAL, Stick=100, CopperBar=20), SMITHY); v.chest = dict(CopperAxe=1)
v.module["toggle"](); v.hours(2)
check("axes run out: the smithy makes the best one by itself", v.power("Smithy") == {"StoneAxe": 0, "CopperAxe": 100}, v.power("Smithy"))
v.hours(72)
check("and stops when there are enough", v.power("Smithy")["CopperAxe"] <= 5 and 5 <= v.stock["CopperAxe"] <= 25, (v.power("Smithy"), v.stock.get("CopperAxe")))
v.module["toggle"]()
check("switching off takes the axes away again", v.power("Smithy") == {"StoneAxe": 0, "CopperAxe": 0}, v.power("Smithy"))
v = Village(dict(NORMAL, Stick=100, CopperBar=20), SMITHY); v.chest, v.locked = dict(StoneAxe=1), ("CopperAxe",)
v.module["toggle"](); v.hours(2)
check("copper axe not learned yet: stone axe", v.power("Smithy") == {"StoneAxe": 100, "CopperAxe": 0}, v.power("Smithy"))
v = Village(NORMAL, START); v.chest = dict(StoneAxe=2)
v.module["toggle"](); v.hours(30)
check("nobody can make axes: one clear message", sum(s.startswith("Axes ") for s in v.says) == 1, v.says)

PLANKS = dict(Village.RECIPES, Plank=("Plank", 2, {"Log": 1}, 6, "resource"))
Village.RECIPES = PLANKS
WOOD = dict(START, Woodshed={"Log": 60, "Stick": 0, "Firewood": 30, "Plank": 10})
v = Village(dict(NORMAL, Plank=30, Log=60), WOOD)
v.module["toggle"](); v.hours(30)
before = v.power("Woodshed")
v.demand["set"]("builders", to_lua(dict(Log=63, Plank=36, Rock=12)), True)
v.hours(2)
now = v.power("Woodshed")
check("a placed house: the woodshed reacts within two hours", before["Plank"] == 0 and now["Plank"] >= 30 and now["Log"] >= 30, (before, now))
check("stones that nobody makes: you are told once", sum("needs 12 stones" in s for s in v.says) == 1, v.says)
v.hours(24 * 6)
check("after a week the material for the house is there", v.stock["Log"] >= 63 and v.stock["Plank"] >= 36, v.stock)
check("and the village still has firewood, water and food", v.stock["Firewood"] > 20 and v.stock["BucketWithWater"] > 5 and v.stock["RoastedMeat"] + v.stock["DriedMeat"] > 5, v.stock)
NOLEATHER = dict(START, Lodge={"Meat": 90, "DriedMeat": 10, "Leather": 0})
v = Village(dict(NORMAL, Leather=0), NOLEATHER)
v.module["toggle"](); v.hours(2)
check("people use leather, there is none and nobody makes it: it starts", v.power("Lodge")["Leather"] > 0, v.power("Lodge"))
v.EATEN = {k: n for k, n in v.EATEN.items() if k != "Leather"}; v.used = dict(v.EATEN); v.hours(24 * 5)
check("nobody needs it any more: it stops", v.power("Lodge")["Leather"] == 0, (v.power("Lodge"), v.stock["Leather"]))
v = Village(dict(NORMAL, Leather=50), NOLEATHER)
v.module["toggle"](); v.hours(30)
check("enough leather: it is never started", v.power("Lodge")["Leather"] == 0, v.power("Lodge"))
v = Village(dict(NORMAL, DriedMeat=0, RoastedMeat=0, Meat=20), dict(START, Kitchen={"RoastedMeat_RawMeat": 0}))
v.module["toggle"](); v.hours(2)
check("people go hungry: the kitchen starts cooking although you had it off", v.power("Kitchen")["RoastedMeat_RawMeat"] > 0, v.power("Kitchen"))
NOPLANKS = dict(START, Woodshed={"Log": 60, "Stick": 0, "Firewood": 40, "Plank": 0})
v = Village(dict(NORMAL, Plank=0, Log=200), NOPLANKS)
v.module["toggle"](); v.hours(5)
check("planks you never switched on stay off", v.power("Woodshed")["Plank"] == 0)
v.demand["set"]("builders", to_lua(dict(Log=73, Plank=36)), True)
for _ in range(60):
    v.module["tick"]()
check("a building needs planks: they start by themselves, at once", v.power("Woodshed")["Plank"] >= 50, v.power("Woodshed"))
check("and nobody complains that they are missing", not any("nobody makes them" in s for s in v.says), v.says)
v.hours(24 * 3)
check("soon there are enough", v.stock["Plank"] >= 36, v.stock["Plank"])
v.demand["set"]("builders", to_lua({}), False)
v.hours(30)
check("the building is done: no more planks", v.power("Woodshed")["Plank"] == 0, v.power("Woodshed"))
v.module["toggle"]()
check("manager off: your own settings are back", v.power("Woodshed") == NOPLANKS["Woodshed"], v.power("Woodshed"))
v = Village(dict(NORMAL, Plank=0, Log=200), NOPLANKS); v.locked = ("Plank",)
v.module["toggle"](); v.demand["set"]("builders", to_lua(dict(Plank=36)), True); v.hours(2)
check("planks not learned yet: you are told instead", v.power("Woodshed")["Plank"] == 0 and any("36 planks" in s for s in v.says), v.says)
v = Village(dict(NORMAL, Firewood=0, Log=30), WOOD)
v.module["toggle"](); v.hours(1)
check("no firewood: builders may not touch the logs", v.demand["firewoodShort"] is True)
v.module["toggle"]()
check("manager off: that block is gone", v.demand["firewoodShort"] is False)

v = Village(NORMAL, START); v.buildings["Well"]["workers"] = 0
v.module["toggle"](); v.hours(5)
check("a workplace without workers is ignored", v.power("Well") == START["Well"])
v.module["report"]()
print("      F8 says:", v.says[-1]); print("      last log:", next(l for l in reversed(v.log) if l.startswith("SET")))
sys.exit(failures > 0)
