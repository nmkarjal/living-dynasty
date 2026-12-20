"""Tests for the Production Manager's planning logic. Run: python -I tools/test_planner.py"""
import os
import random
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from mini_lua import load, to_lua  # noqa: E402

P = load(os.path.join(ROOT, "mods", "LivingVillage", "Scripts", "planner.lua"))
SETTINGS = dict(toolDays=7, reserveDays=3, minStock=10, defaultStock=20, keepBusy=5, targets={})


def product(item, costs=(), makes=1, in_season=True, tool=0, no_tool=False):
    return dict(tool=tool, noTool=no_tool, key=item, item=item, costs=[dict(item=i, count=c) for i, c in costs], makes=makes, inSeason=in_season)


def state(stock=None, used=None, groups=None, group_of=None, full=(), extra=None, share=None, tools=None, jobs=None, best=(), demand=None):
    return dict(demand=demand or {}, fairShare=share or {}, toolDays=tools or {}, jobOf=jobs or {}, bestTool={i: True for i in best}, stock=stock or {}, used=used or {}, groups=groups or {}, groupOf=group_of or {}, storageFull={i: True for i in full}, extra=extra or {})


def plan(products, st, settings=SETTINGS, ingredients=True):
    products, st, settings = to_lua(products), to_lua(st), to_lua(settings)
    if ingredients:
        P["addIngredientDemand"](products, settings, st)
    percent, reasons, _ = P["planWorkplace"](products, settings, st)
    n = products.length()
    return [percent[i] for i in range(1, n + 1)], [reasons[i] for i in range(1, n + 1)]


LOG, FIREWOOD, PLANK = product("Log"), product("Firewood", [("Log", 1)], 4), product("Plank", [("Log", 1)], 2)
WOOD = dict(Firewood="wood")
failures = 0


def check(name, ok, detail=""):
    global failures
    failures += not ok
    print(("ok    " if ok else "FAIL  ") + name + ("" if ok else f"   {detail}"))


r = plan([LOG, FIREWOOD], state(dict(Log=50, Firewood=5), dict(Firewood=20, Log=10), dict(wood=0.25), WOOD))
check("winter is coming: firewood first", r[0][1] >= 90 and sum(r[0]) == 100, r)
r = plan([LOG, FIREWOOD], state(dict(Log=0, Firewood=5), dict(Firewood=20, Log=10), dict(wood=0.25), WOOD))
check("no logs: make logs, say what firewood needs", r[0] == [100, 0] and r[1][1] == "needs Log", r)
r = plan([LOG, FIREWOOD], state(dict(Log=500, Firewood=500), dict(Firewood=20, Log=10), dict(wood=25), WOOD))
check("enough of everything: only kept busy", sorted(r[0]) == [0, 5], r)
r = plan([LOG, FIREWOOD], state(dict(Log=0, Firewood=500), dict(Firewood=20, Log=10), dict(wood=25), WOOD))
check("enough firewood, logs low: logs", r[0] == [100, 0], r)
r = plan([LOG, PLANK], state(dict(Log=500, Plank=0), dict(Log=10)))
check("planks get work when logs are plenty", r[0] == [0, 100], r)
r = plan([LOG, FIREWOOD], state(dict(Log=0, Firewood=0), full=("Log", "Firewood")))
check("storage full: nothing at all", r[0] == [0, 0], r)
r = plan([product("Berry", in_season=False), product("Morel")], state())
check("wrong season is skipped", r[0] == [0, 100], r)
r = plan([LOG], state(dict(Log=60)), dict(SETTINGS, targets=dict(Log=200)))
check("a fixed target wins", r[0] == [100], r)
r = plan([product("Meat"), product("DriedMeat", [("Meat", 1)]), product("Leather"), product("Fur")],
         state(dict(Meat=0, DriedMeat=40, Leather=0, Fur=50), dict(Meat=100), dict(food=0.5), dict(Meat="food", DriedMeat="food")))
check("hunger: meat before leather", r[0][0] >= 95 and r[0][1] == 0, r)
r = plan([product(f"Item{i}") for i in range(40)], state())
check("40 products: at most 6, sum 100, none negative", sum(r[0]) == 100 and min(r[0]) >= 0 and sum(p > 0 for p in r[0]) <= 6, r[0])
FOOD3, SHARE3 = {i: "food" for i in ("Meat", "Bread", "Pie")}, dict(Meat=80, Bread=10, Pie=7)
r = plan([product(i) for i in FOOD3], state(dict(Meat=400), {}, dict(food=5), FOOD3, share=SHARE3))
check("plenty of meat only: make the other kinds", r[0][0] == 0 and r[0][1] == r[0][2] == 50 and r[1][1] == "more variety", r)
r = plan([product(i) for i in FOOD3], state(dict(Meat=80, Bread=0, Pie=7), {}, dict(food=2.5), FOOD3, share=SHARE3))
check("a bit low: the missing kind gets most", r[0][1] >= 60 and r[0][0] > 0, r)
r = plan([product(i) for i in FOOD3], state(dict(Meat=80, Bread=0, Pie=7), {}, dict(food=0.5), FOOD3, share=SHARE3))
check("hungry: everything at once, the rare kind a bit more", min(r[0]) >= 20 and r[0][1] == max(r[0]), r)
r = plan([product("Meat")], state(dict(Meat=20), {}, dict(food=1), dict(Meat="food"), share=dict(Meat=240)))
check("only meat possible: then only meat", r[0] == [100], r)
AXES, SMITHY = dict(StoneAxe=1, CopperAxe=1), [product("StoneAxe"), product("CopperAxe"), product("Plate")]
r = plan(SMITHY, state(dict(StoneAxe=0, CopperAxe=0, Plate=0), dict(Plate=5), tools={1: 2}, jobs=AXES, best=("CopperAxe",)))
check("axes wear out: the best axe first", r[0][1] >= 80 and r[0][0] == 0 and r[1][0] == "a better tool can be made", r)
r = plan(SMITHY, state(dict(StoneAxe=0, CopperAxe=0, Plate=0), dict(Plate=5), tools={1: 30}, jobs=AXES, best=("CopperAxe",)))
check("axes last a month: no new ones", r[0] == [0, 0, 100], r)
r = plan([product("Log", tool=1, no_tool=True), product("Stick")], state(tools={1: 0}))
check("no axe left: logs wait for a tool", r[0] == [0, 100] and r[1][0] == "needs a tool", r)
check("small changes are ignored", P["worthChanging"](to_lua([60, 40]), to_lua([55, 45])) == [False])
check("real changes are made", P["worthChanging"](to_lua([60, 40]), to_lua([40, 60])) == [True] and P["worthChanging"](to_lua([100, 0]), to_lua([95, 5])) == [True])

rng, bad = random.Random(1), []
for _ in range(3000):
    items = [f"I{i}" for i in range(rng.randint(1, 12))]
    ps = [product(i, [(rng.choice(items), rng.randint(1, 4))] if rng.random() < .4 else (), rng.randint(1, 4), rng.random() > .1) for i in items]
    st = state({i: rng.choice([0, 0, 3, 30, 900]) for i in items}, {i: rng.choice([0, 0, 5, 60]) for i in items}, dict(food=rng.random() * 6),
               {i: "food" for i in items if rng.random() < .3}, [i for i in items if rng.random() < .1])
    percent, reasons = plan(ps, st)
    if min(percent) < 0 or sum(percent) not in (0, 5, 100) or any(p % 5 for p in percent) or None in reasons:
        bad.append((percent, reasons))
check("3000 random workplaces: always 0, 5 or 100 in total, steps of 5", not bad, bad[:1])

# A small woodshed over 40 days: 2 workers, 24 villagers burning 18 firewood and using 12 logs a day, checked every hour.
stock, percent, lowest, changes, changed_at = dict(Log=30, Firewood=40), [0, 0], 999, 0, -99
for hour in range(40 * 10):
    days = stock["Firewood"] / 18
    wanted, _ = plan([LOG, FIREWOOD], state(stock, dict(Firewood=18, Log=12), dict(wood=days), WOOD))
    # Same rule as in production.lua: a workplace is left alone for a working day, unless survival is in trouble.
    if (hour - changed_at >= 10 or days < 2) and P["worthChanging"](to_lua(percent), to_lua(wanted))[0]:
        percent, changes, changed_at = wanted, changes + 1, hour
    stock["Log"] += 8.5 * percent[0] / 100
    crafts = min(8 * percent[1] / 100 / 4, stock["Log"])
    stock["Log"] -= crafts
    stock["Firewood"] += crafts * 4 - 1.8
    stock["Log"] = max(0, stock["Log"] - 1.2)
    lowest = min(lowest, stock["Firewood"])
check("40 days of a woodshed: firewood never runs out, no overproduction", lowest > 0 and stock["Firewood"] < 120 and stock["Log"] < 150, (lowest, stock, changes))
check("it does not fiddle: at most one change per in-game day on average", changes <= 40, changes)
print(f"      firewood lowest {lowest:.0f}, at the end {stock['Firewood']:.0f}, logs {stock['Log']:.0f}, {changes} changes in 400 hours")
sys.exit(failures > 0)
