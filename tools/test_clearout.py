"""Tests for clearing out a full storage, with a pretend village. Run: python -I tools/test_clearout.py"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from mini_lua import LuaTable, load, to_lua  # noqa: E402

SCRIPTS = os.path.join(ROOT, "mods", "LivingVillage", "Scripts")
failures = 0
#          storage, weight, price, food
ITEMS = dict(BucketWithWater=("food", 4, 9, 0), Berry=("food", .05, .2, .02), FruitPie=("food", 1, 70, .5), BoleteMushroom=("food", .1, .6, .01), Rot=("food", .05, 0, 0),
             Firewood=("resource", .5, .9, 0), Rock=("resource", 1, .4, 0), Stick=("resource", .1, .3, 0), Straw=("resource", .04, .1, 0), Clay=("resource", .5, .4, 0), Manure=("resource", .25, .9, 0),
             Log=("resource", 2, 1, 0), Plank=("resource", 1, 2, 0), Bucket=("resource", 2, 8, 0), AnimalFeed=("resource", .2, 16, 0), IronAxe=("resource", 3.5, 880, 0), FlaxSeed=("resource", .05, .5, 0))


def check(name, ok, detail=""):
    global failures
    failures += not ok
    print(("ok    " if ok else "FAIL  ") + name + ("" if ok else f"   {detail}"))


class Village:
    def __init__(self, food=None, resource=None, season=1, day=3, people=39, demand=None, makes=("Firewood", "Rock", "Berry", "Stick", "Straw"), power=None, config=None, saved=None, puts=True, village_made=None, used=None, spouse="Radslawa", window=False):
        self.store = {"food": dict(food or {}), "resource": dict(resource or {})}
        self.limit = {"food": 2000, "resource": 4000}
        self.season, self.day, self.hour, self.people, self.demand, self.puts = season, day, 8, people, demand or {}, puts
        self.makes, self.power, self.config = makes, power or {}, config or {}
        self.used, self.made, self.says, self.log, self.entry, self.page, self.owed = used or {}, {}, [], [], None, [], {}
        self.on, self.near, self.now, self.spouse = True, False, 1000, spouse
        self.window, self.questions = window, {}
        self.saved = LuaTable(saved or {})
        for item, count in (village_made or {}).items():
            self.saved["made/" + item] = count
        self.module = self.boot()
        self.module["worldLoaded"]()

    def weight(self, kind):
        return sum(ITEMS[i][1] * n for i, n in self.store[kind].items())

    def count(self, item):
        return sum(s.get(item, 0) for s in self.store.values())

    def take(self, kind, item, amount):
        amount = min(int(amount), self.store[kind].get(item, 0))
        self.store[kind][item] = self.store[kind].get(item, 0) - amount
        return [amount, to_lua([dict(count=amount, freshness=.8, capacity=0, hp=100)] if amount else [])]

    def put(self, kind, item, parts):
        if not self.puts:
            return [0, parts]
        total = sum(p["count"] for p in parts.values())
        self.store[kind][item] = self.store[kind].get(item, 0) + total
        return [total, LuaTable()]

    def move(self, a, b, item, amount):
        taken, parts = self.take(a, item, amount)
        arrived, failed = self.put(b, item, parts)
        if failed:
            self.store[a][item] += taken
        return [arrived, LuaTable()]

    def boot(self):
        info = {k: to_lua(dict(storage=v[0], weight=v[1], price=v[2], food=v[3])) for k, v in ITEMS.items()}
        core = {"text": lambda k, d: [self.config.get(k, d)], "number": lambda k, d: [self.config.get(k, d)], "numbersWithPrefix": lambda p: [LuaTable()], "village": lambda n: [self.saved], "saveVillage": lambda n: [],
                "log": lambda t: self.log.append(t) or [], "say": lambda t, who=None: self.says.append(t) or [], "isValid": lambda o: [o is not None], "first": lambda c: [LuaTable(DaysPerSeason=30)],
                "try": lambda fn, label=None: [(fn() or [None])[0]]}
        world = {"item": lambda i: [info.get(i)], "stock": lambda i: [self.count(i)], "storage": lambda k: [LuaTable(weight=self.weight(k), limit=self.limit[k])], "population": lambda: [self.people],
                 "yesterday": lambda: [LuaTable(self.used), LuaTable(self.made)], "buildings": lambda: [to_lua(["shed"])], "workers": lambda b: [2], "buildingName": lambda b: ["Woodshed1"],
                 "products": lambda b, s: [to_lua([dict(item=i, inSeason=True, power=[self.power.get(i, 0)] * 4) for i in self.makes])],
                 "storageBuildings": lambda k: [to_lua([dict(building=k)])], "metersToPlayer": lambda b: [5 if self.near else 80]}
        goods = {"storage": lambda k: [k], "count": lambda k, i: [self.store[k].get(i, 0)], "take": self.take, "put": self.put, "move": self.move,
                 "owe": lambda s, i, parts: self.owed.update({i: self.owed.get(i, 0) + sum(p["count"] for p in parts.values())} if parts else {}) or [], "giveOwed": lambda s: [],
                 "new": lambda i, n: [to_lua([dict(count=n, freshness=1, capacity=0, hp=100)])], "giveToVillage": lambda i, parts: self.put(ITEMS[i][0], i, parts)}
        game = {"showEntry": lambda t, h: setattr(self, "entry", t) or [], "hideEntry": lambda: setattr(self, "entry", None) or [], "closePage": lambda: self.page.clear() or [],
                "openPage": lambda page: self.page.__setitem__(slice(None), [f"{x['name']}: {x['text']}" for x in page.values()]) or [True], "keepPage": lambda: [], "forget": lambda: []}
        ui = dict(ask=lambda q: self.questions.update({q["id"]: q}) or [], withdraw=lambda i: self.questions.pop(i, None) and [] or [])
        core["enabled"] = lambda key: [self.window and key == "ui"]
        self.plan = load(os.path.join(SCRIPTS, "clearout_plan.lua"))
        modules = {"core": LuaTable(core), "world": LuaTable(world), "goods": LuaTable(goods), "demand": LuaTable(all=lambda: [LuaTable(self.demand)]),
                   "production": LuaTable(speaker=self.spouse, isOn=lambda: [self.on]), "clearout_plan": self.plan, "clearout_game": LuaTable(game), "ui": LuaTable(ui)}
        return load(os.path.join(SCRIPTS, "clearout.lua"), modules, {"os": LuaTable(time=lambda: [self.now])})

    def ticks(self, count=12):
        for _ in range(count):
            self.module["tick"]()

    def hours(self, count):
        for _ in range(count):
            self.hour += 1
            new = self.hour >= 24
            if new:
                self.hour, self.day = 0, self.day + 1
            time = LuaTable(hour=self.hour, exact=self.hour, day=self.day, season=self.season)
            self.module["newHour"](time)
            if new:
                self.module["newDay"](time)
            self.ticks()
        return self


def line(v, what):
    return any(what in x for x in v.log)


# ---------------------------------------------------- firewood, the example
FULL = dict(Firewood=691, Plank=400, Log=1400, AnimalFeed=1000, Rock=200)   # 345 + 400 + 2800 + 200 + 200 = 3945 kg
v = Village(resource=FULL, demand=dict(Plank=468), village_made=dict(Firewood=691)); v.hours(2)
check("the first two hours after loading nothing happens", v.count("Firewood") == 691)
v.hours(2)
gone = 691 - v.count("Firewood")
check("691 firewood, planks have no room: just enough goes, by itself", 0 < gone <= 383 and 180 <= 4000 - v.weight("resource") <= 210, (gone, v.weight("resource"), v.says, v.log))
check("she says what and why", any("planks" in s and "firewood aside" in s for s in v.says) and not v.entry, v.says)
check("once a day at most", v.hours(6).count("Firewood") == 691 - gone)
check("nothing but firewood went", all(v.count(i) == n for i, n in FULL.items() if i != "Firewood"))
v.module["key"](); check("F7 somewhere else means something else", not v.module["key"]()[0])
v.near = True; v.module["key"]()
check("F7 at the storage asks once", v.count("Firewood") == 691 - gone and "bring back" in v.says[-1], v.says[-1])
v.module["key"]()
check("F7 twice: everything is back, and not touched again", v.count("Firewood") == 691 and v.hours(30).count("Firewood") == 691, (v.count("Firewood"), v.says))
v = Village(resource=FULL, demand=dict(Plank=468), village_made=dict(Firewood=691)).hours(4); gone = 691 - v.count("Firewood"); v.near = True
v.demand = {}; v.hours(24 * 3 + 1)
check("after two days it is gone for good", line(v, "gone for good") and not v.module["key"]()[0] and v.count("Firewood") == 691 - gone)

# ---------------------------------------------------- when she leaves it alone
calm = lambda **more: Village(**{**dict(resource=FULL, demand=dict(Plank=468), village_made=dict(Firewood=691)), **more}).hours(6)  # noqa: E731
check("nothing is missing: a full storage is no problem", calm(demand={}).count("Firewood") == 691)
check("not full: nothing goes", calm(resource=dict(FULL, Log=1200)).count("Firewood") == 691)
for season, name in ((2, "autumn"), (3, "winter")):
    w = calm(season=season)
    check(f"{name}: firewood stays", w.count("Firewood") == 691, w.log)
w = calm(day=28)
check("three days before autumn: more firewood stays", w.plan["keep"]("Firewood", to_lua(dict(people=39, season=1, daysLeft=3, demand={}, useADay={}, targets={}, keepDays=7)))[0] > 600 and w.count("Firewood") == 691)
w = calm(power=dict(Firewood=60))
check("the Woodshed still makes firewood: clearing would never end", w.count("Firewood") == 691 and line(w, "still makes it"), w.log)
check("somebody who makes 5% to keep busy doesn't count", calm(power=dict(Firewood=5)).count("Firewood") < 691)
v = calm(); v.on = False; before = v.count("Firewood"); v.hours(48)
check("nobody manages: nothing happens", v.count("Firewood") == before)
rich = dict(AnimalFeed=9000, IronAxe=400, Bucket=370, FlaxSeed=2000)
w = calm(resource=rich, village_made=dict(AnimalFeed=9000, IronAxe=400))
check("only valuable things and seeds: nothing goes, she says so once", w.store["resource"] == rich and sum("won't throw away" in s for s in w.says) == 1, (w.store, w.says))
check("log mode moves nothing", calm(config=dict(clear_out_mode="log")).count("Firewood") == 691)
w = calm(puts=False)
check("things can't be put back: she never starts", w.count("Firewood") == 689 and w.owed == dict(Firewood=2) and line(w, "ERROR CLEAR test") and w.hours(30).count("Firewood") == 689, (w.count("Firewood"), w.owed, w.log))

# ---------------------------------------------------- things you brought
STONES = dict(Rock=900, Log=1400, Plank=250)
v = Village(resource=STONES, demand=dict(Plank=468, Rock=328)).hours(4)
check("stones you brought: she asks, nothing is gone", v.count("Rock") == 900 and v.entry == "Radslawa needs your opinion", (v.entry, v.says, v.log))
check("the question is there only once", sum("opinion" in s for s in v.says) == 1 and sum("opinion" in s for s in v.hours(20).says) == 1)
for spouse, title in (("Dobromir", "Dobromir needs your opinion"), (None, "The village needs your opinion")):
    w = Village(resource=STONES, demand=dict(Plank=468, Rock=328), spouse=spouse).hours(4); w.module["key"]()
    check(f"married to {spouse}: the entry says '{title}'", w.entry == title and w.page[0].startswith(title.split(" needs")[0] + ":"), (w.entry, w.page))
v.module["key"]()
check("F7 opens the page and says what goes and why", len(v.page) == 4 and "stones" in v.page[1] and "you brought it" in v.page[1] and v.count("Rock") == 900, v.page)
saved = v.saved; v.module = v.boot(); v.module["worldLoaded"](); v.ticks()
check("the question is still there after loading", v.entry == "Radslawa needs your opinion")
v.page.clear(); v.module["key"](); v.module["key"]()
check("F7 again is yes", v.count("Rock") < 900 and v.count("Rock") >= 348 and not v.page and not v.entry, (v.count("Rock"), v.page, v.entry))
v.near = True; v.module["key"](); v.module["key"]()
check("and you can have them back", v.count("Rock") == 900)
v = Village(resource=STONES, demand=dict(Plank=468, Rock=328)).hours(4)
check("F6 without the page is not ours", not v.module["refuse"]()[0])
v.module["key"]()
check("F6 on the page is no", v.module["refuse"]()[0] is True and v.count("Rock") == 900 and not v.entry and not v.page)
v.hours(48); quiet = not v.entry; v.hours(30)
check("after a no she waits three days", quiet and v.entry is not None)
v.module["key"](); v.ticks(500)
check("a page you leave open closes, the question stays", not v.page and v.entry)
check("the favour menu has the answer too", v.module["choice"]()[0] == "Make room in the storage, then." and "stones went out" in v.module["agree"]()[0] and v.module["choice"]()[0] is None)

# ---------------------------------------------------- your village: water
YOURS = dict(BucketWithWater=234, FruitPie=1039, Berry=202)
room = dict(Rock=502, AnimalFeed=2842, Firewood=685)
v = Village(food=YOURS, resource=room).hours(4)
check("your water buckets: she asks before she moves them", v.entry and v.store["food"]["BucketWithWater"] in (234,) and v.count("FruitPie") == 1039, (v.store["food"], v.log))
v.module["key"](); page = list(v.page); v.module["key"]()
moved = 234 - v.store["food"]["BucketWithWater"]
check("yes: they go over, none is lost, the pies stay", 0 < moved < 60 and v.count("BucketWithWater") == 234 and v.store["food"]["FruitPie"] == 1039 and "Nothing is lost" in page[1], (moved, page))
check("and there is room again", 80 <= 2000 - v.weight("food") <= 110, v.weight("food"))
v.store["food"]["BucketWithWater"] = 5; v.hours(1)
check("the Food Storage runs low: water comes back", v.store["food"]["BucketWithWater"] > 15 and v.count("BucketWithWater") == 5 + moved, v.store["food"])
v = Village(food=YOURS, resource=room, village_made=dict(BucketWithWater=234)).hours(4)
check("water from your own well: no question", v.store["food"]["BucketWithWater"] < 234 and not v.entry and v.count("BucketWithWater") == 234)
v = Village(food=YOURS, resource=dict(Log=1800)).hours(4)
check("no room in the other storage either: water stays", v.store["food"]["BucketWithWater"] == 234)

# ---------------------------------------------------- whose is it
v = Village(resource=dict(Firewood=100)); v.made, v.used = dict(Firewood=264), dict(Firewood=40); v.hours(24 * 3 + 3)
check("the ledger: made minus used", v.saved["made/Firewood"] in (672, 896), v.saved.get("made/Firewood"))
v.made, v.used = {}, dict(Firewood=2000); v.hours(24)
check("and never below zero", v.saved["made/Firewood"] == 0)
print("      F8 says:", v.module["summary"]()[0])

# ---------------------------------------------------- with the window (ui.lua)
new = lambda **more: Village(resource=STONES, demand=dict(Plank=468, Rock=328), window=True, **more).hours(4)  # noqa: E731
v = new(); q = v.questions.get("clearout")
check("window: one question, with her name, no message and no old entry", q and q["title"] == "Radslawa needs your opinion" and not v.entry and not v.page and not any("opinion" in s for s in v.says), (v.questions, v.says))
check("it says what goes and why, and has yes and no", "stones" in str([x["text"] for x in q["lines"].values()]) and [c["id"] for c in q["choices"].values()] == ["yes", "no"])
check("F7 and F6 are the window's business now", not v.module["key"]()[0] and not v.module["refuse"]()[0])
reply = q["answer"]("yes")[0]; v.ticks()
check("yes: the stones go, she says so, and the question is gone", v.count("Rock") < 900 and "stones went out" in reply and not v.questions, (reply, v.questions))
v = new(); reply = v.questions["clearout"]["answer"]("no")[0]; v.ticks()
check("no: everything stays", v.count("Rock") == 900 and "stays" in reply and not v.questions)
v = new(); v.questions.clear(); v.module = v.boot(); v.module["worldLoaded"](); v.ticks()
check("after loading the question is asked again", "clearout" in v.questions)
v.on = False; v.ticks()
check("nobody manages any more: the question goes away", not v.questions)
sys.exit(failures > 0)
