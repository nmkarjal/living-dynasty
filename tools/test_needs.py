"""The needs page with a pretend village, against the real module files. Run: python -I tools/test_needs.py"""
import os
import re
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from mini_lua import STRINGS, LuaError, LuaTable, load, to_lua  # noqa: E402

STRINGS["lower"], STRINGS["upper"] = lambda s: [s.lower()], lambda s: [s.upper()]
SCRIPTS = os.path.join(ROOT, "mods", "LivingVillage", "Scripts")
failures, start = 0, time.time()


def check(name, ok, detail=""):
    global failures
    failures += not ok
    print(("ok    " if ok else "FAIL  ") + name + ("" if ok else f"   {detail}"))


def text(value):
    return LuaTable(ToString=lambda s: [value])


PRODUCTS = {  # kind of building: {key: (item, {ingredient: count})}
    "Woodshed": {"Log": ("Log", {}), "Plank": ("Plank", {"Log": 1}), "Stick": ("Stick", {}), "Firewood": ("Firewood", {"Log": 1})},
    "ExcavationShed": {"RockNoTool": ("RockNoTool", {}), "Clay": ("Clay", {})},
    "Smithy": {"StoneAxe": ("StoneAxe", {"Stick": 1, "Rock": 1}), "IronAxe": ("IronAxe", {"Iron": 1})},
    "HuntingLodge": {"Meat": ("Meat", {})}, "Well": {"BucketWithWater": ("BucketWithWater", {"Bucket": 1})},
}


class Village:
    def __init__(self, stock=None, buildings=(), demand=None, idle=(), people=12, hard=None, tools=None, manager=True, homeless=0, locked=(), modules=True):
        self.stock = dict(Meat=100000, BucketWithWater=1000, Firewood=10000, Bucket=10)
        self.stock.update(stock or {})
        self.demand, self.hard, self.tools, self.manager, self.locked = dict(demand or {}), hard, tools, manager, set(locked)
        self.season, self.log, self.lines, self.gone, self.reads, self.steps, self.modules = 0, [], [], False, 0, [], modules
        self.buildings = []
        for entry in buildings:
            kind, workers, on = entry[0], entry[1], entry[2] if len(entry) > 2 else None
            extra = entry[3] if len(entry) > 3 else {}
            keys = PRODUCTS.get(kind, {})
            self.buildings.append(LuaTable(valid=True, kind=kind, workers=workers, on=set(keys if on is None else on), notool=extra.get("notool", False), BuildingConstructed=extra.get("finished", True),
                                           CheckIsMaxPeople=lambda s, out, full=extra.get("full", False): out.put("IsFull", full) or []))
        job = LuaTable(valid=True, kind="Woodshed")
        home = LuaTable(valid=True, kind="House_1")
        self.villagers = []
        for index in range(people):
            name = idle[index] if index < len(idle) else f"P{index}"
            self.villagers.append(LuaTable(valid=True, HasInfant=False, Building=None if index < len(idle) else job,
                                           BP_CharacterStatsComponent=LuaTable(Name=text(name), Age=20.0, Dead=False), BP_RelationsComponent=LuaTable(HouseReference=None if index >= people - homeless else home)))
        self.boot()

    # ------------------------------------------------ the pretend game
    def products(self, b, season):
        self.reads += 1
        return [to_lua([dict(key=k, item=item, makes=1, costs=[dict(item=i, count=n) for i, n in costs.items()], power=[50 if k in b["on"] else 0] * 4, inSeason=True, noTool=b["notool"])
                        for k, (item, costs) in PRODUCTS.get(b["kind"], {}).items()])]

    def add_line(self, npc, name, words):
        self.lines.append(LuaTable(valid=True, name=name, text=words))
        return [self.lines[-1]]

    def show(self, line, opacity):
        if self.gone:
            line["valid"] = False
        return [line["valid"]]

    def remove(self, line):
        line["valid"] = False
        return []

    def boot(self):
        def attempt(fn, label=None):
            try:
                return [(fn() or [None])[0]]
            except Exception as error:
                if label:
                    self.log.append(f"ERROR {label}: {error}")
                return [None]

        self.mode = getattr(self, "mode", "free")

        core = LuaTable({"try": attempt, "log": lambda t: self.log.append(t) or [], "number": lambda k, d: [d], "text": lambda k, d=None: [self.mode if k == "manager" else d], "enabled": lambda k: [k == "hard_times" and self.hard is not None],
                         "isValid": lambda o: [isinstance(o, LuaTable) and o.get("valid") is True]})
        world = LuaTable(time=lambda: [LuaTable(hour=8, season=self.season, day=1)], villagers=lambda: [to_lua(self.villagers)], buildings=lambda: [to_lua(self.buildings)],
                         yesterday=lambda: [LuaTable(), LuaTable()], foods=lambda: [LuaTable(Meat=0.09)], stock=lambda i: [self.stock.get(i, 0)], workers=lambda b: [b["workers"]],
                         buildingName=lambda b: [b["kind"]], products=self.products, isLocked=lambda p: [p["key"] in self.locked], toolFamilies=lambda: [to_lua({1: ["IronAxe", "StoneAxe"]})])
        def workplace(npc):
            return [npc["Building"]["kind"] if npc.get("Building") else None]

        have = {"core": core, "world": world, "demand": LuaTable(all=lambda: [LuaTable(self.demand)]), "talk_game": LuaTable(add=self.add_line, show=self.show, remove=self.remove, workplace=workplace)}
        if self.modules:
            have["production"] = LuaTable(isOn=lambda: [self.manager], tools=lambda: [to_lua(self.tools or [])])
            have["hardtimes"] = LuaTable(needs=lambda: [to_lua(self.hard or [])])

        def require(name):
            if name not in have:
                raise LuaError("module not found: " + name)
            return [have[name]]

        for name in ("needs_plan", "needs_game", "needs"):
            have[name] = load(os.path.join(SCRIPTS, name + ".lua"), have, {})
        # needs.lua asks for the other modules through pcall(require, ...), so a missing one has to be a Lua error.
        have["needs"] = load_with(os.path.join(SCRIPTS, "needs.lua"), have, require)
        self.module = have["needs"]
        self.module["worldLoaded"]()

    def tick(self, count=1):
        for _ in range(count):
            self.module["tick"]()

    def page(self):
        """Opens the page when it is closed, and returns what is on the screen."""
        self.tick(400)
        if not self.seen():
            self.module["toggle"]()
        self.tick(400)
        return self.seen()

    def seen(self):
        return [(line["name"], line["text"]) for line in self.lines if line["valid"]]


def load_with(path, have, require):
    """Like load, but with our own require."""
    from mini_lua import Return, Scope, compile_lua, library
    scope = library()
    scope.vars["require"] = require
    try:
        compile_lua(open(path, encoding="utf-8").read())(Scope(scope))
    except Return as result:
        return result.values[0]


def errors(v):
    return [line for line in v.log if "ERROR" in line]


# ------------------------------------------------ nothing to say
v = Village(buildings=[("Woodshed", 1)])
page = v.page()
check("a village that has everything: one friendly line", page == [("Village needs", "Nothing is missing right now.")], page)
v.module["toggle"]()
v.tick(5)
check("the same key closes the page", v.seen() == [])
check("no errors", not errors(v), errors(v))

# ------------------------------------------------ the ladder: the easiest way that works
def step(name, words, **options):
    v = Village(**options)
    page = v.page()
    check(name, len(page) > 1 and all(w in page[1][1] for w in words) and len(page[1][1]) <= 190 and not errors(v), (page, errors(v)))
    return v


step("made already: wait", ["10 more are needed", "Woodshed is working on it", "a little time"], buildings=[("Woodshed", 1)], stock=dict(Log=50), demand=dict(Plank=10))
step("made already, and somebody is free", ["Lech has no job and could help there"], buildings=[("Woodshed", 1)], stock=dict(Log=50), demand=dict(Plank=10), idle=["Lech"])
step("made already, manager off: raise it", ["Raise planks in your Woodshed"], buildings=[("Woodshed", 1, None, dict(full=True))], stock=dict(Log=50), demand=dict(Plank=10), manager=False)
step("switched off: switch it on", ["Switch on planks in your Woodshed"], buildings=[("Woodshed", 1, ["Log"])], stock=dict(Log=50), demand=dict(Plank=10))
step("nobody works there: give somebody a job", ["Give Lech a job in your Woodshed"], buildings=[("Woodshed", 0)], demand=dict(Log=40), idle=["Lech"])
step("everybody has a job already: still say it", ["Give somebody a job in your Woodshed"], buildings=[("Woodshed", 0)], demand=dict(Log=40))
step("no workplace: build one", ["Build an Excavation Shed and give Lech a job there"], buildings=[("Woodshed", 1)], demand=dict(Rock=66), idle=["Lech"])
step("only a few stones: pick them up", ["Stones lie around", "12 are enough"], buildings=[("Woodshed", 1)], demand=dict(Rock=12))
step("the shed's own name for stones counts too", ["Excavation Shed is working on it"], buildings=[("ExcavationShed", 1)], demand=dict(Rock=66))
step("an ingredient is missing: say how to get that", ["Woodshed is out of logs", "Switch on logs"], buildings=[("Woodshed", 1, ["Plank"])], demand=dict(Plank=48))
step("no tool in the workplace", ["has no tool left"], buildings=[("Woodshed", 1, None, dict(notool=True))], stock=dict(Log=50), demand=dict(Log=90))
step("an unfinished workplace doesn't count", ["Build a Woodshed"], buildings=[("Woodshed", 0, None, dict(finished=False))], demand=dict(Log=90))
step("recipe still locked", ["still locked"], buildings=[("Woodshed", 1)], demand=dict(Plank=48), locked=["Plank"])
step("something unknown: buy it", ["Buy some from a vendor"], buildings=[("Woodshed", 1)], demand=dict(GoldenThing_A=2))

# ------------------------------------------------ order and number
hard = [dict(what="food", bad=3, why="The storages are empty.", helps="Build a Hunting Lodge."), dict(what="variety", bad=1, why="Only meat for 4 days.", helps="A Fishing Hut helps.")]
v = Village(buildings=[("Woodshed", 1)], demand=dict(Rock=66, Plank=10), hard=hard, tools=[dict(job=1, days=1.0)])
page = v.page()
check("survival, then tools, then material, and three at most", [p[0] for p in page] == ["Village needs", "Food", "Axes", "Stones"], page)
check("the heading tells that there is more", "5 things" in page[0][1] and "3 are the most urgent" in page[0][1], page[0])
check("tools: how long they last and who can make them", "about one more day" in page[2][1] and "Build a Smithy" in page[2][1], page[2])
v = Village(buildings=[("Woodshed", 1), ("Smithy", 1, ["IronAxe"])], stock=dict(Stick=5, Rock=5), hard=[], tools=[dict(job=1, days=3.0)])
page = v.page()
check("the easiest axe the Smithy can make", page[1][0] == "Axes" and "Switch on axes in your Smithy" in page[1][1], page)
v = Village(hard=[], tools=[dict(job=1, days=1.0, maker="StoneAxe")])
check("tools somebody makes already are no need", len(v.page()) == 1, v.seen())
v = Village(homeless=2)
check("people without a home", "2 villagers have no home" in v.page()[1][1], v.seen())

# ------------------------------------------------ without the other modules
v = Village(stock=dict(Meat=0, BucketWithWater=1), buildings=[("HuntingLodge", 0), ("Well", 1)], modules=False, idle=["Lech"])
page = v.page()
check("without hard times and manager: food and water are counted here", [p[0] for p in page[1:]] == ["Food", "Water"], page)
check("with the easiest step", "storages are empty" in page[1][1] and "Give Lech a job in your Hunting Lodge" in page[1][1], page)
check("no errors without them", not errors(v), errors(v))

# ------------------------------------------------ what can go wrong
v = Village(buildings=[("Woodshed", 1)], demand=dict(Rock=66))
v.module["toggle"]()
check("opened right after loading: one moment, please", "One moment" in v.seen()[0][1], v.seen())
v.tick(300)
check("and the list follows by itself", any("Stones" == p[0] for p in v.seen()), v.seen())
v.demand = {}
v.module["newHour"]()
v.tick(300)
check("an open page is renewed every hour", v.seen()[0][1].startswith("Nothing"), v.seen())
v.gone = True
before = len(v.lines)
v.tick(200)
check("the game removes our lines: a few tries, then no more", before < len(v.lines) <= before + 10, len(v.lines) - before)
v = Village(buildings=[("Woodshed", 1)], demand=dict(Rock=66))
v.page()
v.lines = []
v.module["worldLoaded"]()
v.tick(5)
check("another save was loaded: the page is closed", v.seen() == [])
v.module["toggle"]()
v.module["stop"]()
check("switching off takes the page away", v.seen() == [])
v = Village(demand=dict(Rock=66), buildings=[("Woodshed", 1)])
v.buildings[0]["valid"] = False
check("a building that was torn down meanwhile", "Build an Excavation Shed" in v.page()[1][1], v.seen())
v = Village(demand=dict(Rock=66), buildings=[("Woodshed", 1)])
v.mode = "spouse"
check("not married: no advice, only what people run out of", v.page() == [("Village needs", "Nothing is missing right now.")], v.seen())
check("F8 line", v.module["summary"]()[0] == "Missing: stones.", v.module["summary"]())

# ------------------------------------------------ a big village
v = Village(people=200, buildings=[("Woodshed", 1)] * 100 + [("Well", 1)] * 50, demand=dict(Plank=30), stock=dict(Log=500))
v.tick(400)
reads = v.reads
v.reads = 0
v.module["newHour"]()
worst = 0
for _ in range(400):
    before = v.reads
    v.tick()
    worst = max(worst, v.reads - before)
check("200 people, 150 buildings: one building per tick", worst == 1 and "Missing: planks" in v.module["summary"]()[0], worst)
check("and buildings that can't help are not read again", v.reads == 100, v.reads)
check("done within a minute", time.time() - start < 60)
print("all good" if not failures else f"{failures} FAILED")
LIST = os.path.join(ROOT, "dumps", "lab", "items.csv")  # the game's own item list, not part of the public source
if os.path.exists(LIST):
    with open(LIST, encoding="utf-8") as file:
        items = {row.split(",")[0] for row in file}
    with open(os.path.join(SCRIPTS, "needs_plan.lua"), encoding="utf-8") as file:
        source = file.read()
    used = set()
    for table in ("MADE_IN", "WORDS", "BY_HAND_HOW"):
        used |= set(re.findall(r"(\w+) = \"", re.search(rf"local {table} = {{(.*?)}}\n", source, re.S)[1]))
    check("every material in the advice is the game's own name", len(used) > 30 and not used - items, used - items)
sys.exit(failures > 0)
