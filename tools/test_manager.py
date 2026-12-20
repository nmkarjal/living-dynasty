"""Runs the Production Manager with its calculated plan against a pretend village. The old simple rules are in test_production.py.
Run: python -I tools/test_manager.py"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
SOURCE = os.path.join(ROOT, "tools", "test_production.py")
with open(SOURCE, encoding="utf-8") as file:
    text = file.read()
exec(compile(text[:text.index("\nSTART = {")].replace("__" + "file__", repr(SOURCE)), SOURCE, "exec"))  # the pretend village, without its tests
from mini_lua import LuaError  # noqa: E402

Simple = Village  # noqa: F821
LEVEL = 3


class Managed(Simple):
    """The same village with rates, weights and more dishes, so the plan can be calculated."""

    #          item, makes, costs, crafts per hour and level, storage, tool
    BASE = dict(Log=("Log", 1, {}, 1.2, "resource"), Firewood=("Firewood", 4, {"Log": 1}, .8, "resource"), Plank=("Plank", 2, {"Log": 1}, .8, "resource"), Stick=("Stick", 1, {}, 3, "resource"),
                Meat=("Meat", 1, {}, 1.5, "food"), Leather=("Leather", 1, {}, .6, "resource"), Fish=("Fish", 1, {}, 1.8, "food"), Salt=("Salt", 2, {}, 1, "food"), Mushroom=("Mushroom", 3, {}, 1, "food"),
                RoastedMeat=("RoastedMeat", 1, {"Meat": 1}, 1.2, "food"), Stew=("Stew", 1, {"Meat": 1, "Mushroom": 2}, .9, "food"), FishSoup=("FishSoup", 1, {"Fish": 1, "Salt": 1}, 1, "food"), MushroomSoup=("MushroomSoup", 1, {"Mushroom": 4}, 1, "food"),
                SaltedFish=("SaltedFish", 1, {"Fish": 1, "Salt": 1}, 1.4, "food"), BucketWithWater=("BucketWithWater", 1, {"Bucket": 1}, 1.2, "food"), StoneAxe=("StoneAxe", 1, {"Stick": 2}, .5, "resource"))
    RECIPES = {k: (i, m, c, r * LEVEL * m, s) for k, (i, m, c, r, s) in BASE.items()}
    FOOD = dict(Meat=.03, Fish=.03, Mushroom=.01, RoastedMeat=.12, Stew=.22, FishSoup=.2, MushroomSoup=.16, SaltedFish=.08)
    EATEN = dict(Firewood=27, BucketWithWater=4, Leather=1)
    PRICE = dict(CopperAxe=220, StoneAxe=7)
    broken = False

    def boot(self):
        c = {"log": lambda t: self.log.append(t) or [], "say": lambda t, who=None: self.says.append(t) or [], "number": lambda k, d: [d], "numbersWithPrefix": lambda p: [LuaTable()], "store": lambda n: [self.store], "save": lambda n: [],
             "village": lambda n: [self.kept], "isValid": lambda b: [b is not None], "errors": 0}

        def attempt(fn, label=None):
            try:
                return [(fn() or [None])[0]]
            except LuaError as error:
                self.log.append(f"ERROR {label}: {error}")
                return [None]
        c["try"] = attempt
        self.kept = getattr(self, "kept", LuaTable())
        w = {"time": lambda: [to_lua(dict(hour=self.hour, day=self.day, season=self.season))], "buildings": lambda: [to_lua(list(self.buildings))], "buildingId": lambda b: [self.buildings[b]["id"]], "buildingName": lambda b: [b],
             "workers": lambda b: [self.buildings[b]["workers"]], "products": self.products, "isSeasonal": lambda b: [False], "setPower": self.set_power, "stock": lambda i: [int(self.stock.get(i, 0))],
             "yesterday": lambda: [to_lua({k: v * (10 if k == "BucketWithWater" else 1) for k, v in self.used.items()}), to_lua(self.made)], "chests": lambda: [to_lua(["chest"])], "countIn": lambda c, i: [self.chest.get(i, 0)],
             "isLocked": lambda p: [p["key"] in self.locked], "toolFamilies": lambda: [to_lua({1: ["CopperAxe", "StoneAxe"]})], "foods": lambda: [to_lua(self.FOOD)], "population": lambda: [self.people], "ownTotals": lambda: [""],
             "metersToPlayer": lambda b: [5 if b == self.near else 80], "storage": lambda k: [to_lua(dict(weight=self.weight(k), limit=self.limit[k]))],
             "item": lambda i: [to_lua(dict(hp=dict(CopperAxe=150, StoneAxe=50).get(i, 0), price=self.PRICE.get(i, 1), weight=.2, storage=next((r[4] for r in self.RECIPES.values() if r[0] == i), "resource")))]}
        g = {"strength": lambda b: [LEVEL * self.buildings[b]["workers"]], "daysLeft": lambda t: [10], "chests": lambda: [LuaTable()], "countIn": lambda chests, i: [0], "hasFarm": lambda: [False]}
        self.demand = load(os.path.join(SCRIPTS, "demand.lua"))  # noqa: F821
        plan = load(os.path.join(SCRIPTS, "villageplan.lua"))  # noqa: F821
        if self.broken:
            plan["prepare"] = plan["nothingThere"] if "nothingThere" in plan else self.fail
        modules = {"core": LuaTable(c), "world": LuaTable(w), "planner": load(os.path.join(SCRIPTS, "planner.lua")), "demand": self.demand, "villageplan": plan, "production_game": LuaTable(g)}  # noqa: F821
        modules["villageadvice"] = load(os.path.join(SCRIPTS, "villageadvice.lua"), modules)  # noqa: F821
        return load(os.path.join(SCRIPTS, "production.lua"), modules)  # noqa: F821

    @staticmethod
    def fail(*_):
        raise LuaError("the game has changed")

    def products(self, b, season):
        rows = []
        for key in self.buildings[b]["keys"]:
            item, makes, costs, _, _ = self.RECIPES[key]
            rows.append(dict(key=key, item=item, makes=makes, costs=[dict(item=i, count=n) for i, n in costs.items()], power=list(self.buildings[b]["power"][key]), active=[True] * 4, base=[self.BASE[key][3]] * 4, inSeason=True, noTool=False,
                             tool=1 if key == "Log" else 0, wear=1 if key == "Log" else 0))
        return [to_lua(rows)]

    def days(self, count):
        kinds = []
        for _ in range(count):
            before = dict(self.stock)
            self.hours(24)
            self.used = dict(self.EATEN)
            kinds.append(sum(self.stock.get(i, 0) > before.get(i, 0) - 1 and self.stock.get(i, 0) >= 1 for i in self.FOOD))
        return self


OFF = lambda *keys: {k: 0 for k in keys}  # noqa: E731
START = dict(Woodshed1=dict(Log=60, Plank=0, Firewood=40), Woodshed2=dict(Log=100, Plank=0, Firewood=0), Lodge=dict(Meat=80, Leather=10), Fisher=OFF("Fish"), Mine=OFF("Salt"), Herbalist=OFF("Mushroom"), Digger=OFF("Stick"),
             Kitchen=dict(RoastedMeat=100, Stew=0, FishSoup=0, MushroomSoup=0, SaltedFish=0), Well=dict(BucketWithWater=50), Smithy=OFF("StoneAxe"))
STOCK = dict(Log=80, Plank=10, Firewood=150, Stick=40, Meat=30, Leather=10, RoastedMeat=40, BucketWithWater=20, Bucket=50, Mushroom=0, Fish=0, Salt=0, StoneAxe=3)


def village(stock=None, start=None, **more):
    v = Managed(dict(STOCK, **(stock or {})), start or START, people=24)
    v.chest = {}
    for key, value in more.items():
        setattr(v, key, value)
    if v.broken:
        v.module = v.boot()
    v.module["worldLoaded"]()
    v.module["start"]("Radslawa")
    return v


# ---------------------------------------------------- a normal village
v = village(); v.hours(3)
cooking = [k for k, p in v.power("Kitchen").items() if p > 0]
check("the kitchen starts dishes you never switched on", len(cooking) >= 3, v.power("Kitchen"))  # noqa: F821
check("and the fisher, the mine and the herbalist start for them", v.power("Fisher")["Fish"] > 0 and v.power("Mine")["Salt"] > 0 and v.power("Herbalist")["Mushroom"] > 0, {b: v.power(b) for b in v.buildings})  # noqa: F821
check("no errors, and the plan is in the log", not any("ERROR" in x for x in v.log) and any(x.startswith("PLAN ") for x in v.log), [x for x in v.log if "ERROR" in x][:3])  # noqa: F821
sets = v.sets; v.days(16)
check("16 days: food, water and firewood never run out", v.stock["Firewood"] > 20 and v.stock["BucketWithWater"] > 2 and sum(v.stock.get(i, 0) * x for i, x in v.FOOD.items()) > 24 * .3, v.stock)  # noqa: F821
check("the kitchen is busy with at least three dishes", sum(p > 0 for p in v.power("Kitchen").values()) >= 3 and sum(v.power("Kitchen").values()) >= 80, v.power("Kitchen"))  # noqa: F821
check("few changes: at most one per workplace every two days", v.sets - sets <= 16 * 10 / 2, v.sets - sets)  # noqa: F821
check("no pointless piles", v.stock["Log"] < 400 and v.stock["BucketWithWater"] < 100, v.stock)  # noqa: F821
check("nobody has more than 100%", all(sum(p[v.season] for p in b["power"].values()) <= 100 for b in v.buildings.values()))  # noqa: F821
print("      after 16 days:", {k: round(n) for k, n in v.stock.items() if n >= 1}, "changes:", v.sets - sets)

# ---------------------------------------------------- the kitchen bug: her own zeros were taken for your settings
ZERO = {b: {k: 0 for k in p} for b, p in START.items()}
v = Managed(STOCK, ZERO, people=24); v.chest = {}
for b in ZERO:
    v.store[f"taken/Player_{b}_1"] = "1"
v.store["on"] = "1"; v.store["orig/Player_Kitchen_1/RoastedMeat"] = "0/0/0/0"
v.module["worldLoaded"](); v.hours(4)
check("after loading with everything at zero: the kitchen cooks again", sum(v.power("Kitchen").values()) >= 50, v.power("Kitchen"))  # noqa: F821
check("what was kept on this computer moves into the village's own data", not [k for k in v.store if k.startswith("taken/")] and [k for k in v.kept if k.startswith("taken/")], list(v.store))  # noqa: F821

# ---------------------------------------------------- buildings and planks
v = village(dict(Plank=0)); v.hours(5)
v.demand["set"]("builders", LuaTable(Plank=200, Log=40), True); v.hours(2)
check("a new building: planks are sawn within two hours", v.power("Woodshed1")["Plank"] + v.power("Woodshed2")["Plank"] >= 50, (v.power("Woodshed1"), v.power("Woodshed2")))  # noqa: F821
v.stock["Plank"] += 2000; v.hours(4)
check("2000 planks appear: sawing stops the same day", v.power("Woodshed1")["Plank"] + v.power("Woodshed2")["Plank"] == 0, (v.power("Woodshed1"), v.power("Woodshed2")))  # noqa: F821

# ---------------------------------------------------- you stay in charge
v = village(); v.hours(5)
v.buildings["Kitchen"]["power"] = {k: [20] * 4 for k in v.buildings["Kitchen"]["power"]}; v.hours(30)
check("your own change locks that workplace", all(p == 20 for p in v.power("Kitchen").values()) and any("You changed the Kitchen" in s for s in v.says), v.power("Kitchen"))  # noqa: F821
v.near = "Kitchen"; v.module["toggleLock"](); v.hours(26)
check("F6 gives it back", v.power("Kitchen") != {k: 20 for k in v.power("Kitchen")}, v.power("Kitchen"))  # noqa: F821
v = village(); v.hours(30); v.module["worldLoaded"](); v.hours(30); v.module["stop"]()
check("manager off, also after loading: your own settings are back", {b: v.power(b) for b in v.buildings} == START, {b: v.power(b) for b in v.buildings if v.power(b) != START[b]})  # noqa: F821

# ---------------------------------------------------- when something goes wrong
v = village(broken=True); v.hours(6)
check("the calculation fails: the simple rules take over, and the log says so", any("the calculation failed" in x for x in v.log) and v.sets > 0, v.log[-4:])  # noqa: F821
v = village(start={b: p for b, p in START.items() if b not in ("Mine", "Smithy")}, stock=dict(StoneAxe=0)); v.chest = {}; v.hours(60)
check("nobody can make axes: she says it once and how to fix it", sum(s.startswith("Axes ") for s in v.says) == 1, [s for s in v.says])  # noqa: F821
check("she doesn't nag: at most six messages in two and a half days", len(v.says) <= 6, v.says)  # noqa: F821
sys.exit(failures > 0)  # noqa: F821
