"""Tests for the calculated plan of the whole village (villageplan.lua). Run: python -I tools/test_villageplan.py"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from mini_lua import LuaTable, load, to_lua  # noqa: E402

PLAN = load(os.path.join(ROOT, "mods", "LivingVillage", "Scripts", "villageplan.lua"))
failures = 0
PEOPLE = 30


def check(name, ok, detail=""):
    global failures
    failures += not ok
    print(("ok    " if ok else "FAIL  ") + name + ("" if ok else f"   {detail}"))


#          storage, kg, price, hp
INFO = dict(Log=("resource", 2, 1, 0), Plank=("resource", 1, 2, 0), Firewood=("resource", .5, .9, 0), Stick=("resource", .1, .3, 0), Rock=("resource", 1, .4, 0), Straw=("resource", .04, .1, 0),
            Meat=("food", .5, 6, 0), Fish=("food", .5, 5, 0), Salt=("food", .4, 7, 0), BoleteMushroom=("food", .1, .6, 0), Cabbage=("food", .2, 3, 0), BucketWithWater=("food", 4, 9, 0), Bucket=("resource", 2, 8, 0),
            RoastedMeat=("food", .4, 12, 0), FishSoup=("food", .5, 20, 0), Stew=("food", .5, 25, 0), CabbageSoup=("food", .5, 14, 0), MushroomSoup=("food", .5, 16, 0), SaltedFish=("food", .5, 8, 0),
            WoodenBowl=("resource", .2, 2, 0), StoneAxe=("resource", 2.5, 7, 50), IronAxe=("resource", 3.5, 880, 250), Iron=("resource", 1, 90, 0), StoneKnife=("resource", .5, 4, 40), RyeGrain=("food", .1, 1, 0), Flour=("food", .1, 2, 0), Bread=("food", .4, 20, 0))
FOODS = dict(Meat=.03, Fish=.03, BoleteMushroom=.01, Cabbage=.02, RoastedMeat=.12, FishSoup=.2, Stew=.25, CabbageSoup=.18, MushroomSoup=.16, SaltedFish=.06, Bread=.15)
#               item, makes, costs, per hour and level, tool job, wear
RECIPES = dict(Log=("Log", 1, {}, 1.0, 1, 1), Plank=("Plank", 2, dict(Log=1), .7, 1, .5), Firewood=("Firewood", 4, dict(Log=1), .9, 1, .5), Stick=("Stick", 2, {}, 2.0, 0, 0), Rock=("Rock", 1, {}, 1.2, 0, 0), Straw=("Straw", 4, {}, 1.0, 0, 0),
               Meat=("Meat", 1, {}, 1.2, 3, .5), Fish=("Fish", 1, {}, 1.5, 0, 0), Salt=("Salt", 2, {}, .8, 0, 0), BoleteMushroom=("BoleteMushroom", 3, {}, 1.0, 0, 0), BucketWithWater=("BucketWithWater", 1, dict(Bucket=1), 1.0, 0, 0),
               RoastedMeat=("RoastedMeat", 1, dict(Meat=1), 1.2, 0, 0), FishSoup=("FishSoup", 1, dict(Fish=2, Salt=1, WoodenBowl=1, BucketWithWater=.1), .8, 0, 0), Stew=("Stew", 1, dict(Meat=2, Cabbage=2, WoodenBowl=1), .6, 0, 0),
               CabbageSoup=("CabbageSoup", 1, dict(Cabbage=3, BucketWithWater=.1, WoodenBowl=1), .8, 0, 0), MushroomSoup=("MushroomSoup", 1, dict(BoleteMushroom=4, BucketWithWater=.1, WoodenBowl=1), .8, 0, 0), SaltedFish=("SaltedFish", 1, dict(Fish=1, Salt=1), 1.5, 0, 0),
               WoodenBowl=("WoodenBowl", 2, dict(Log=1), 1.5, 0, 0), StoneAxe=("StoneAxe", 1, dict(Stick=1, Rock=1), .6, 0, 0), IronAxe=("IronAxe", 1, dict(Log=1, Iron=1), .3, 4, 1), StoneKnife=("StoneKnife", 1, dict(Stick=1, Rock=1), .8, 0, 0),
               Flour=("Flour", 1, dict(RyeGrain=1), 3.0, 0, 0), Bread=("Bread", 1, dict(Flour=2, BucketWithWater=.1), 1.0, 0, 0))
PLACES = dict(Woodshed1=["Log", "Plank", "Firewood"], Woodshed2=["Log", "Plank", "Firewood"], Hunter=["Meat"], Fisher=["Fish"], Mine=["Salt"], Herbalist=["BoleteMushroom"], Well=["BucketWithWater"], Digger=["Rock", "Stick", "Straw"],
              Kitchen=["RoastedMeat", "FishSoup", "Stew", "CabbageSoup", "MushroomSoup", "SaltedFish", "Bread"], Workshop=["WoodenBowl"], Smithy=["StoneAxe", "IronAxe", "StoneKnife"], Windmill=["Flour"])
PLENTY = dict(Log=100, Plank=20, Firewood=400, Stick=60, Rock=60, Straw=60, Meat=20, Fish=20, Salt=10, BoleteMushroom=20, Cabbage=200, BucketWithWater=60, Bucket=40, RoastedMeat=60, WoodenBowl=20, StoneAxe=8, StoneKnife=8, RyeGrain=100)


class Village:
    def __init__(self, stock=None, places=None, people=PEOPLE, **more):
        self.stock, self.places, self.people = {**PLENTY, **(stock or {})}, PLACES if places is None else places, people
        self.more, self.now, self.menu, self.ago = more, {}, [], {}

    def describe(self):
        s, m = self.stock, self.more
        per_day = self.people * .3
        groups = dict(food=sum(s.get(i, 0) * v for i, v in FOODS.items()) / per_day, water=s.get("BucketWithWater", 0) * 2 / per_day, firewood=s.get("Firewood", 0) / (self.people * 3.5))
        tools = {1: dict(left=s.get("StoneAxe", 0) * 50 + s.get("IronAxe", 0) * 250, wear=12), 3: dict(left=s.get("StoneKnife", 0) * 40, wear=5)}
        tools.update(m.get("tools", {}))
        for tool in tools.values():
            tool["days"] = tool["left"] / tool["wear"] if tool["wear"] else 1e9
        works = [dict(id=n, name=n, hours=m.get("hours", {}).get(n, 30), chest=m.get("chests", {}).get(n, {}),
                      products=[dict(key=k, item=RECIPES[k][0], makes=RECIPES[k][1], costs=[dict(item=i, count=c) for i, c in RECIPES[k][2].items()], rate=RECIPES[k][3], tool=RECIPES[k][4], wear=RECIPES[k][5], inSeason=k not in m.get("off", ()),
                                     locked=k in m.get("locked", ()), noTool=False, isYours=False, now=self.now.get((n, k), 0)) for k in keys]) for n, keys in self.places.items()]
        return to_lua(dict(season=1, stock=dict(s), info={k: dict(storage=v[0], weight=v[1], price=v[2], hp=v[3]) for k, v in INFO.items()}, foods=FOODS, foodPerDay=per_day, waterPerDay=per_day / 2, firewoodPerDay=self.people * 3.5, groups=groups,
                           use=m.get("use", {}), demand=m.get("demand", {}), room=m.get("room", dict(food=500, resource=2000)), spareRoom=m.get("spare_room", dict(food=200, resource=800)), tools=tools,
                           toolItems={1: ["IronAxe", "StoneAxe"], 3: ["StoneKnife"], 4: ["StoneHammer"]}, spare=m.get("spare", {}), keep=m.get("keep", {}), menu=self.menu, lastOnMenu=self.ago, idle=m.get("idle", {}), works=works))

    def plan(self, **settings):
        p = PLAN["start"](self.describe(), to_lua({**dict(reserveDays=3, minStock=10, defaultStock=20, toolDays=7, keepBusy=5, targets={}, dishes=6), **settings}))[0]
        PLAN["prepare"](p)
        steps = 0
        while not PLAN["step"](p, 25)[0]:
            steps += 1
            assert steps < 200, "never done"
        self.result = PLAN["finish"](p)[0]
        self.percent = {(n, k): self.result["percent"][i][j] for i, (n, keys) in enumerate(self.places.items(), 1) for j, k in enumerate(keys, 1)}
        return self

    def at(self, place, key):
        return self.percent[place, key]

    def made(self, key):
        return sum(v / 100 * 30 * RECIPES[key][3] * RECIPES[key][1] for (n, k), v in self.percent.items() if k == key)

    def on_menu(self):
        return list(self.result["menu"].values())

    def problems(self):
        return [(x["reason"]["item"], x["reason"]["why"], list(x["dishes"].values())) for x in PLAN["problems"](self.result)[0].values()]


# ---------------------------------------------------- the menu pulls its chains
v = Village().plan()
check("six different dishes are on the menu", len(set(v.on_menu())) == 6, v.on_menu())
check("the fisher, the mine and the herbalist work for it", v.at("Fisher", "Fish") > 0 and v.at("Mine", "Salt") > 0 and v.at("Herbalist", "BoleteMushroom") > 0, v.percent)
check("bowls are made when soups take more than there are", Village(dict(WoodenBowl=0)).plan().at("Workshop", "WoodenBowl") > 0)
check("no workplace has more than 100%, all in steps of five", all(sum(x for (n, _), x in v.percent.items() if n == place) <= 100 for place in PLACES) and all(x % 5 == 0 for x in v.percent.values()), v.percent)
check("the same village always gets the same plan", v.percent == Village().plan().percent)
taken, free = v.result["taken"], v.stock
check("nothing is promised twice", all(n <= free.get(i, 0) + 1e-6 for i, n in taken.items()), {i: (n, free.get(i)) for i, n in taken.items()})
v = Village(dict(Salt=0), places={k: x for k, x in PLACES.items() if k != "Mine"}, idle=dict(Salt="Mine")).plan()
check("no miner: no salted fish, and salt is named as the one thing missing", "FishSoup" not in v.on_menu() and any(p[0] == "Salt" and p[1] == "idle" and "FishSoup" in p[2] for p in v.problems()), (v.on_menu(), v.problems()))
check("the other dishes go on", len(v.on_menu()) >= 4, v.on_menu())
v = Village(dict(Cabbage=0, Meat=0), off=("Meat",)).plan()
check("the wrong season is given as the reason", any(p[0] == "Meat" and p[1] == "season" for p in v.problems()), v.problems())
check("cabbage nobody makes is missing, not made", any(p[0] == "Cabbage" and p[1] == "nobody" for p in v.problems()) and "Stew" not in v.on_menu(), v.problems())
v = Village(locked=("Stew", "FishSoup")).plan()
check("dishes you have not learned are never cooked", not {"Stew", "FishSoup"} & set(v.on_menu()) and v.at("Kitchen", "Stew") == 0)
eaten, v = set(), Village()
for day in range(24):
    v.plan(dishes=3)
    menu = v.on_menu()
    eaten |= set(menu)
    for dish in FOODS:
        v.ago[dish] = 0 if dish in menu else v.ago.get(dish, 3) + 1
    v.menu = menu[1:] if day % 3 == 2 else menu  # production.lua drops the oldest dish every three days
check("with three dishes at a time all seven come around within 24 days", len(eaten) >= 7, eaten)

# ---------------------------------------------------- buildings
v = Village(dict(Plank=0), demand=dict(Plank=200)).plan()
planks = [v.at("Woodshed1", "Plank"), v.at("Woodshed2", "Plank")]
check("planks for a building are sawn", v.made("Plank") >= 30, planks)
much = [round(Village(dict(Plank=0), demand=dict(Plank=n)).plan().made("Plank")) for n in (200, 2000, 8000)]
check("ten times as many wanted: never fewer", much[0] > 0 and much[1] >= much[0] and much[2] >= much[0], much)
check("and the logs for them are felled", v.made("Log") + 100 >= v.made("Plank") / 2 + v.made("Firewood") / 4, v.percent)
v = Village(dict(Plank=2000), demand=dict(Plank=200)).plan()
check("2000 planks in storage: no more are sawn", v.made("Plank") == 0, v.percent)
v = Village(dict(Plank=0, Firewood=0), demand=dict(Plank=200)).plan()
check("a cold village heats first", v.made("Firewood") >= 100, v.percent)
v = Village(dict(Plank=0), demand=dict(Plank=60)); v.now = {("Woodshed2", "Plank"): 60, ("Woodshed1", "Log"): 100}; v.plan()
check("whoever saws already goes on sawing", v.at("Woodshed2", "Plank") >= v.at("Woodshed1", "Plank") and v.at("Woodshed2", "Plank") > 0, v.percent)

# ---------------------------------------------------- food, water, tools, seeds
v = Village(dict(BucketWithWater=0)).plan()
check("no water: the well works for everybody's day", v.made("BucketWithWater") >= PEOPLE * .15, v.percent)
for people in (10, 60, 200):
    v = Village({i: 0 for i in FOODS}, people=people).plan()
    check(f"nothing to eat for {people}: hunters, fishers and the kitchen work flat out", v.at("Hunter", "Meat") >= 90 and v.at("Fisher", "Fish") >= 90 and sum(x for (n, _), x in v.percent.items() if n == "Kitchen") >= 90, v.percent)
v = Village(dict(StoneAxe=0)).plan()
check("no axe left: one is made before anything is felled", v.at("Smithy", "StoneAxe") > 0 and v.made("Firewood") + v.made("Log") > 0, v.percent)
v = Village(dict(StoneAxe=0, Stick=0, Rock=0), places={k: x for k, x in PLACES.items() if k not in ("Digger", "Smithy")}).plan()
check("no axe and nobody to make one: nothing is felled, and it says why", v.made("Log") == 0 and any(p[1] == "tool" or p[0] in ("StoneAxe", "IronAxe") for p in v.problems()), v.problems())
v = Village(dict(StoneAxe=1, Iron=10)).plan()
check("an iron axe needs a hammer nobody makes, so it is a stone axe", v.at("Smithy", "IronAxe") == 0 and v.at("Smithy", "StoneAxe") > 0, v.percent)
v = Village(dict(RyeGrain=60), keep=dict(RyeGrain=60)).plan()
check("the last grain stays for sowing", v.made("Flour") == 0 and v.result["taken"].get("RyeGrain", 0) == 0, v.percent)
v = Village(dict(Cabbage=0), chests=dict(Kitchen=dict(Cabbage=60))).plan()
check("cabbage in the kitchen's own chest counts", {"Stew", "CabbageSoup"} & set(v.on_menu()), v.on_menu())

# ---------------------------------------------------- a full storage
v = Village(dict(RoastedMeat=20), room=dict(food=0, resource=2000)).plan()
heavier = sum(v.percent[n, k] / 100 * 30 * RECIPES[k][3] * (INFO[RECIPES[k][0]][1] * RECIPES[k][1] if INFO[RECIPES[k][0]][0] == "food" else 0)
              - v.percent[n, k] / 100 * 30 * RECIPES[k][3] * sum(INFO[i][1] * c for i, c in RECIPES[k][2].items() if INFO[i][0] == "food") for n, k in v.percent)
check("food storage full: cooking goes on, but the storage doesn't get heavier", v.made("CabbageSoup") + v.made("Stew") + v.made("FishSoup") > 0 and heavier < 25, (heavier, v.percent))
v = Village(room=dict(food=500, resource=0), spare=dict(Rock=500)).plan()
check("resource storage full: no stones in spare time", v.made("Rock") <= 5, v.percent)
v = Village(spare=dict(Rock=300, Plank=300)).plan()
check("time left: some material for the next house", v.made("Rock") > 0 and v.made("Plank") > 0, v.percent)
v = Village({i: 5000 for i in ("Rock", "Stick", "Straw")}).plan()
check("nothing to do at all: one small task, so nobody complains", sum(x for (n, _), x in v.percent.items() if n == "Digger") == 5, v.percent)
check("no workplaces at all is no error", not Village(places=dict()).plan(dishes=1).problems() is None)
print(f"all good" if not failures else f"{failures} FAILED")
sys.exit(failures > 0)
