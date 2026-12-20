"""Runs the whole builders module against a pretend village. Run: python -I tools/test_builders.py"""
import math
import re
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LIVE = ROOT if os.path.isdir(os.path.join(ROOT, "mods")) else os.path.dirname(os.path.dirname(ROOT))
sys.path.insert(0, os.path.join(LIVE, "tools"))
from mini_lua import LuaTable, load, to_lua  # noqa: E402



def script(name):
    """This test also runs inside staging/events/tools. Then the files next to it are used before the live ones."""
    staged = os.path.join(ROOT, name + ".lua")
    return staged if os.path.exists(staged) else os.path.join(LIVE, "mods", "LivingVillage", "Scripts", name + ".lua")


WEIGHT = dict(Log=2, Plank=1, Rock=1, Stick=0.1, Straw=0.04)
SECONDS_PER_HOUR = 125
failures = 0


def check(name, ok, detail=""):
    global failures
    failures += not ok
    print(("ok    " if ok else "FAIL  ") + name + ("" if ok else f"   {detail}"))


# stage and needs, from the game's own tables
SMALL = [(1, dict(Log=8)), (2, dict(Log=8))] + [(3, dict(Log=1, Stick=8))] * 5 + [(3, dict(Log=2, Stick=6))] * 2 + [(3, dict(Log=1, Stick=7))] * 2 + [(4, dict(Log=1, Straw=8))] * 4 + [(4, dict(Log=2))]
STONE = [(1, dict(Log=8)), (2, dict(Log=8))] + [(3, dict(Log=2, Rock=6))] * 3 + [(3, dict(Log=1, Rock=8))] * 5 + [(3, dict(Log=1, Rock=4))] * 2 + [(4, dict(Log=1, Plank=12))] * 4 + [(4, dict(Log=2))]
PLENTY = dict(Log=500, Plank=500, Rock=500, Stick=500, Straw=500)


def total(house):
    result = {}
    for _, needs in house:
        for item, count in needs.items():
            result[item] = result.get(item, 0) + count
    return result


class Village:
    def __init__(self, stock, builders=1, level=3, metres=60, near=False, speed=1.4, stuck=False, broken=False, hour=8.0):
        self.stock, self.level, self.near, self.speed, self.stuck, self.broken = dict(stock), level, near, speed, stuck, broken
        self.store_at = (metres * 100, 0)
        self.day, self.hour, self.season = 1, hour, 0
        self.sites, self.says, self.log, self.store, self.kept, self.order = {}, [], [], LuaTable(), LuaTable(), []
        self.people = {f"NPC_{i}": dict(pos=(0.0, 3000.0), awake=True) for i in range(1, builders + 1)}
        self.bodies, self.most, self.jumps, self.hammered, self.talking, self.away = 0, 0, 0, 0, False, False
        self.full, self.no_repair = set(), False
        self.module = self.boot()
        self.module["worldLoaded"]()

    def place(self, name, house, at=(0, 0)):
        self.sites[name] = dict(parts=[dict(stage=s, needs=dict(n), done=False) for s, n in house], at=at)

    def damage(self, name, parts, at=(0, 0), burnt=True):
        """A finished house (SMALL) where the parts with these numbers are damaged. A repair costs half."""
        self.sites[name] = dict(parts=[dict(stage=s, needs={k: max(1, c // 2) for k, c in n.items()}, done=i not in parts) for i, (s, n) in enumerate(SMALL, 1)], at=at, burnt=burnt)

    # ------------------------------------------------ the game
    def parts(self, name):
        return [to_lua([dict(index=i, stage=p["stage"], done=p["done"], actor=f"{name}|{i}", needs=[] if p["done"] else [dict(item=k, count=n) for k, n in p["needs"].items()])
                        for i, p in enumerate(self.sites[name]["parts"], 1)])]

    def finish(self, part):
        name, index = part["actor"].split("|")
        index = int(index)
        mine = self.sites[name]["parts"][index - 1]
        if mine["done"]:
            return ["already built"]
        if any(self.stock.get(i, 0) < n for i, n in mine["needs"].items()):
            return ["missing"]
        if self.broken:
            return ["failed"]
        if "burnt" in self.sites[name] and self.no_repair:
            return ["no repair"]
        if "burnt" not in self.sites[name] and any(not p["done"] and p["stage"] < mine["stage"] for p in self.sites[name]["parts"]):
            self.order.append("WRONG ORDER")
        for i, n in mine["needs"].items():
            self.stock[i] -= n
        mine["done"] = True
        self.order.append((name, index, self.day, self.hour))
        return ["built" if "burnt" not in self.sites[name] else "repaired"]

    def is_done(self, name):
        return name in self.sites and all(p["done"] for p in self.sites[name]["parts"])

    def unfinished(self):
        return [to_lua([dict(building=n, id="Player_" + n, title=n, place=dict(X=s["at"][0], Y=s["at"][1], Z=0), isPreview=s.get("preview", False))
                        for n, s in self.sites.items() if not self.is_done(n) and "burnt" not in s])]

    def damaged(self):
        return [to_lua([dict(building=n, id="Player_" + n, title=n, place=dict(X=s["at"][0], Y=s["at"][1], Z=0), isRepair=True, isBurnt=s["burnt"])
                        for n, s in sorted(self.sites.items(), key=lambda x: not x[1].get("burnt")) if "burnt" in s and not self.is_done(n) and not self.no_repair])]

    def repair_parts(self, name):
        parts = self.parts(name)[0]
        for part in parts.values():
            part["isRepair"] = None if part["done"] else True
        return [parts]

    def distance(self, a, b):
        return math.hypot(a["X"] - b["X"], a["Y"] - b["Y"]) / 100

    # ------------------------------------------------ bodies
    def take(self, npc, name):
        self.bodies += 1
        self.most = max(self.most, self.bodies)
        self.people[npc]["awake"] = False
        return [LuaTable(npc=npc, name=name, hammering=False)]

    def give_back(self, body):
        self.bodies -= 1
        self.people[body["npc"]]["awake"] = True
        body["hammering"] = False
        return []

    def walk(self, body, goal):
        x, y = self.people[body["npc"]]["pos"]
        dx, dy = goal["X"] - x, goal["Y"] - y
        far = math.hypot(dx, dy)
        if far <= 200:
            return [True]
        if self.stuck:
            self.still = getattr(self, "still", 0) + 1
            body["blocked"] = self.still >= 12
        else:
            step = min(far, self.speed * 100 * self.step * SECONDS_PER_HOUR)
            self.people[body["npc"]]["pos"] = (x + dx / far * step, y + dy / far * step)
        return [False]

    def jump(self, body, goal):
        self.jumps += 1
        self.still = 0
        body["blocked"] = False
        self.people[body["npc"]]["pos"] = (goal["X"], goal["Y"])
        return []

    def hammer(self, body, target):
        body["hammering"] = True
        self.hammered += 1
        return []

    def stop_hammer(self, body):
        body["hammering"] = False
        return []

    def boot(self):
        def lua(d):
            return LuaTable(d)

        def closest(places, to):
            return [min((p for p in places.values()), key=lambda p: self.distance(p, to), default=None)]

        core = {"number": lambda k, d: [d], "store": lambda n: [self.store], "save": lambda n: [], "village": lambda n: [self.kept], "saveVillage": lambda n: [], "log": lambda t: self.log.append(t) or [],
                "say": lambda t: self.says.append(t) or [], "isValid": lambda o: [o in self.sites or o in self.people]}
        world = {"item": lambda i: [LuaTable(weight=WEIGHT[i])], "stock": lambda i: [self.stock.get(i, 0)], "storage": lambda k: [LuaTable(weight=1990 if k in self.full else 10, limit=2000)],
                 "metersToPlayer": lambda o: [5 if self.near else 500], "metres": lambda a, b: [self.distance(a, b)], "player": lambda: ["you"],
                 "place": lambda o: [LuaTable(X=0, Y=500, Z=0) if o == "you" else LuaTable(X=self.people[o]["pos"][0], Y=self.people[o]["pos"][1], Z=0)],
                 "time": lambda: [LuaTable(hour=int(self.hour), exact=self.hour, day=self.day, season=self.season)],
                 "builders": lambda: [to_lua([dict(npc=n, id=n, name=n, level=self.level, start=8, stop=18) for n in self.people])]}
        sites = {"parts": self.parts, "finishPart": self.finish, "isFinished": lambda n: [self.is_done(n)], "unfinished": self.unfinished,
                 "checkFinished": lambda n: [], "storages": lambda: [to_lua([dict(X=self.store_at[0], Y=self.store_at[1], Z=0)] if self.store_at else [])], "closest": closest,
                 "spot": lambda site, parts, part: [LuaTable(X=site["place"]["X"] + 400 * math.cos(part["index"]), Y=site["place"]["Y"] + 400 * math.sin(part["index"]), Z=0), LuaTable(X=0, Y=0, Z=0)]}
        actors = {"canTake": lambda n: [not self.away], "take": self.take, "giveBack": self.give_back, "isUsable": lambda b: [True], "isBusy": lambda b: [self.talking],
                  "walk": self.walk, "jump": self.jump, "pickUp": lambda b, i: [], "putDown": lambda b: [], "hammer": self.hammer, "stopHammering": self.stop_hammer,
                  "wakeUp": lambda n: self.people[n].update(awake=True) or []}
        self.demand = load(script("demand"))
        self.plan = load(script("buildplan"))
        repairs = {"sites": self.damaged, "parts": self.repair_parts, "finishPart": lambda part, building: self.finish(part), "isOn": lambda: [not self.no_repair], "look": lambda: [], "forget": lambda: []}
        return load(script("builders"), {"repairs": lua(repairs), "core": lua(core), "world": lua(world), "demand": self.demand, "buildplan": self.plan, "sites": lua(sites), "actors": lua(actors)})

    # ------------------------------------------------ time
    step = 1 / SECONDS_PER_HOUR

    def pass_time(self, hours):
        self.hour += hours
        while self.hour >= 24:
            self.hour -= 24
            self.day += 1

    def run(self, hours, until=None):
        """Runs real seconds, five ticks each. Returns the working hours until a building was finished."""
        worked = 0.0
        for _ in range(int(hours * SECONDS_PER_HOUR)):
            self.pass_time(self.step)
            if 8 <= self.hour < 18:
                worked += self.step
            for _ in range(5):
                self.module["tick"]()
            if until and self.is_done(until):
                return worked
        return worked if not until else None


def build(house=SMALL, stock=PLENTY, hours=60, **options):
    v = Village(stock, **options)
    v.place("House", house)
    return v, v.run(hours, "House")


# ---------------------------------------------------- speed
v, one = build()
check("one builder finishes a small house", one is not None, v.says)
check("in a third to half a working day", 3.0 <= one <= 5.5, one)
used = {i: PLENTY[i] - v.stock[i] for i in PLENTY if PLENTY[i] != v.stock[i]}
check("and uses exactly its material", used == total(SMALL), used)
check("base, frame, walls, roof, always in that order", "WRONG ORDER" not in v.order)
check("far away nobody is controlled", v.most == 0)
v2, two = build(builders=2)
v3, three = build(builders=3)
check("two builders are clearly faster, three even more", three < two < one * 0.8, (one, two, three))
_, good = build(level=10)
_, poor = build(level=1)
check("a better builder is faster", good < one <= poor, (good, one, poor))
_, stone = build(STONE)
_, stone3 = build(STONE, builders=3)
print(f"      working hours at 60 m: small house {one:.1f}, two builders {two:.1f}, three {three:.1f}, level 10 {good:.1f}; stone house {stone:.1f}, three builders {stone3:.1f}")
plan, loads, taken, brought = v.plan, [], set(), LuaTable()
while True:
    parts = to_lua([dict(index=i, stage=s, done=False, needs=[dict(item=k, count=n) for k, n in needs.items()]) for i, (s, needs) in enumerate(STONE, 1)])
    picked, _, extra = plan["load"](parts, lambda p: [p["index"] in taken], lambda i: [500], lambda i: [WEIGHT[i]], brought)
    if not picked:
        break
    loads.append(sum(WEIGHT[n["item"]] * n["count"] for p in picked.values() for n in p["needs"].values()) - sum(brought.get(p["index"], 0) for p in picked.values()) + (extra["kilos"] if extra else 0))
    if extra:
        brought[extra["index"]] = brought.get(extra["index"], 0) + extra["kilos"]
    taken |= {p["index"] for p in picked.values()}
check("a stone house is carried in loads of up to 25 kg", max(loads) <= 25 and len(loads) == 8 and abs(sum(loads) - 184) < 0.1, loads)

# ---------------------------------------------------- watching
v, seen = build(near=True)
check("watched: the house gets finished too", seen is not None, v.log[-4:])
check("watching costs at most a fifth more time", seen <= one * 1.2, (one, seen))
check("the builder really hammered, and nobody had to be moved", v.hammered > 30 and v.jumps == 0, (v.hammered, v.jumps))
v.run(0.3)
check("afterwards they go back to their own life", v.bodies == 0 and v.people["NPC_1"]["awake"] and not [k for k in v.store if k.startswith("body/")])
v, late = build(near=True, stuck=True)
check("a builder who gets stuck still finishes", late is not None and v.jumps > 0, v.log[-3:])
check("and not much later", late <= one * 2, (one, late))
v = Village(PLENTY, near=True, builders=12)
for n in "ABC":
    v.place(n, STONE)
check("never more than 8 visible builders, and the others work too", v.run(40, "C") is not None and v.most == 8, v.most)
v = Village(PLENTY, near=True, hour=17.5); v.place("House", SMALL); v.run(1.5)
check("at the end of the working day they go home", v.bodies == 0 and not v.is_done("House"))
built = len(v.order); v.run(12.5)
check("and nobody builds at night", len(v.order) == built)
v.run(12)
check("the next day they go on", v.is_done("House"))
v = Village(PLENTY, near=True); v.place("House", SMALL); v.run(1); v.talking = True; built = len(v.order); v.run(2)
check("while you talk to a builder the work waits", len(v.order) == built)
v.talking = False
check("and goes on afterwards", v.run(30, "House") is not None)
v, _ = build(near=True, hours=1); v.near = False; v.run(0.2)
check("you walk away: the villager is given back, the work goes on", v.bodies == 0 and v.run(30, "House") is not None)

# ---------------------------------------------------- material
v = Village(dict(PLENTY, Log=20)); v.place("House", SMALL); v.run(40)
check("too few logs: they build as far as it goes", not v.is_done("House") and v.stock["Log"] < 2 and len(v.order) > 3, (v.stock, len(v.order)))
check("storage never goes below zero", min(v.stock.values()) >= 0, v.stock)
said = [s for s in v.says if "builders wait" in s]
check("and say what is missing, but don't nag", 1 <= len(said) <= 4, v.says)
print("      they say:", said[0] if said else "-")
v.stock["Log"] += 50
check("new logs arrive: they finish", v.run(40, "House") is not None, v.says[-2:])
v = Village(PLENTY); v.demand["firewoodShort"] = True; v.place("House", SMALL); v.run(10)
check("no firewood in the village: no logs for building", v.stock["Log"] == 500 and any("firewood" in s for s in v.says), v.says)
v = Village(PLENTY); v.place("House", SMALL); v.run(0.5)
check("the wish list has the material of the house", v.demand["all"]()[0] == total(SMALL), v.demand["all"]()[0])
v.run(30, "House"); v.run(0.5)
check("and is empty when it is finished", not v.demand["all"]()[0] and any("House is finished" in s for s in v.says), v.says)
v = Village(PLENTY, broken=True); v.place("House", SMALL); v.run(20)
check("storage can't be emptied: they stop and say so, nothing is free", not v.order and sum("stop here" in s for s in v.says) == 1, v.says)
v = Village(PLENTY); v.store_at = None; v.place("House", SMALL); v.run(5)
check("no Resource Storage: nothing happens, no error", not v.order)

# ---------------------------------------------------- you
v = Village(PLENTY, builders=2); v.place("House", SMALL); v.run(0.5)
for p in v.sites["House"]["parts"][:9]:
    if not p["done"]:
        p["done"] = True
before = dict(v.stock); left = total([(p["stage"], p["needs"]) for p in v.sites["House"]["parts"] if not p["done"]])
v.run(30, "House")
check("parts you build yourself are not paid twice", {i: before[i] - v.stock[i] for i in left} == left, (left, before, v.stock))
v = Village(PLENTY, near=True); v.place("House", SMALL); v.run(1); v.module["togglePause"](); v.run(0.3); built = len(v.order); v.run(5)
check("F5 pauses a building", len(v.order) == built and v.bodies == 0 and "alone" in v.says[-1], v.says[-1])
check("a paused building is not on the wish list", not v.demand["all"]()[0])
v.module["togglePause"]()
check("F5 again: they go on", v.run(30, "House") is not None)
v = Village(PLENTY); v.place("Hut", SMALL, at=(0, 0))
for i in range(40):
    v.sites["Hut"]["at"] = (i * 100, 0); v.run(0.1)
check("a building you are still moving around is left alone", not v.order)
v = Village(PLENTY); v.place("Player_A", SMALL); v.place("Player_B", STONE, at=(3000, 0))
v.run(60, "Player_B")
check("two buildings: the first one comes first", v.is_done("Player_A") and [o[0] for o in v.order].index("Player_B") > 10, [o[0] for o in v.order])
first = lambda v, n: list(dict.fromkeys(o[0] for o in v.order))[:n]  # noqa: E731
v = Village(PLENTY); v.full = {"food"}; v.place("House", SMALL); v.place("House2", SMALL, at=(3000, 0)); v.place("Food Storage", STONE, at=(6000, 0)); v.run(60, "Food Storage")
check("the food storage is full: the new one is built before the houses", first(v, 1) == ["Food Storage"], first(v, 3))
v = Village(PLENTY); v.full = {"resource"}; v.place("House", SMALL); v.place("Food Storage", STONE, at=(6000, 0)); v.run(60, "House")
check("another kind of storage is full: the oldest first as always", first(v, 1) == ["House"], first(v, 3))
v = Village(PLENTY, builders=4)
for i in range(6):
    v.place(f"House{i}", SMALL, at=(i * 2000, 0))
v.place("Resource Storage", SMALL, at=(14000, 0)); v.run(24, "Resource Storage")
check("four builders, six houses first: somebody works on the storage from the start", "Resource Storage" in {o[0] for o in v.order[:12]}, [o[0] for o in v.order[:12]])
check("the others go on with the houses", "House0" in {o[0] for o in v.order[:12]} and "WRONG ORDER" not in v.order)
v = Village(dict(PLENTY, Plank=0)); v.full = {"food"}; v.place("House", [(1, dict(Log=2)), (4, dict(Plank=6))]); v.place("Food Storage", [(1, dict(Log=2)), (4, dict(Plank=24))], at=(6000, 0))
for i in range(40):
    v.stock["Plank"] += 2; v.run(0.5)
check("few planks: they are saved up for the storage, the house doesn't eat them", v.is_done("Food Storage") and not any(o[0] == "House" and o[1] == 2 for o in v.order[:[x[0:2] for x in v.order].index(("Food Storage", 2))]), v.order)


def shares(v):
    """Who is at which building each time somebody takes a load: the largest group, and how often somebody changed buildings."""
    at, most, moves = {}, 0, 0
    for line in v.log:
        m = re.match(r"JOB (\S+) .* to (\S+) for", line)
        if m:
            moves += at.get(m[1], m[2]) != m[2]
            at[m[1]] = m[2]
            most = max(most, max(list(at.values()).count(x) for x in at.values()))
    return most, moves, at


for crew, houses, expected in ((2, 3, 1), (5, 6, 1), (4, 2, 2), (5, 3, 2), (4, 4, 1)):
    v = Village({k: 5000 for k in PLENTY}, builders=crew)
    for i in range(houses):
        v.place(f"House{i}", STONE, at=(i * 3000, 0))
    v.run(3)
    most, moves, at = shares(v)
    check(f"{crew} builders, {houses} buildings: at most {expected} at one, and everybody stays there", most == expected and moves == 0 and len(set(at.values())) == min(crew, houses), (most, moves, at))
v = Village(dict(PLENTY, Rock=0), builders=2); v.place("HouseA", STONE); v.place("HouseB", SMALL + [(3, dict(Log=4))] * 24, at=(3000, 0)); v.run(60, "HouseB")
check("no stones for the first house: both help at the other one", v.is_done("HouseB") and shares(v)[0] == 2, shares(v))
v = Village(PLENTY, builders=0); v.place("House", SMALL); v.run(1)
check("no builders: you are told once", sum("Builder's Hut" in s for s in v.says) == 1, v.says)

# ---------------------------------------------------- repairs
v = Village(PLENTY); v.damage("House", {4, 12, 14}); v.run(6, "House")
repair = {"Log": 3, "Stick": 4, "Straw": 8}
used = {i: PLENTY[i] - v.stock[i] for i in PLENTY if PLENTY[i] != v.stock[i]}
check("a burnt house: exactly the damaged parts are repaired and paid for", [o[1] for o in v.order] == [4, 12, 14] and used == repair, (v.order, used))
v.run(0.5)
check("you hear about it twice: at the start and when it is repaired", len(v.says) == 2 and "repair your House" in v.says[0] and "is repaired!" in v.says[1], v.says)
check("and the material is off the wish list again", not v.demand["all"]()[0])
v = Village(PLENTY, near=True); v.damage("House", {12}); v.run(6, "House")
check("watched: they walk there and hammer", v.is_done("House") and v.hammered > 5 and v.jumps == 0, (v.hammered, v.jumps))
v = Village(dict(PLENTY, Stick=0)); v.damage("House", {4, 12}); v.run(5)
check("no sticks for a wall: the roof is repaired anyway, they stand on their own", [o[1] for o in v.order] == [12] and any("builders wait" in s for s in v.says), (v.order, v.says))
v = Village(PLENTY); v.place("HouseA", STONE); v.run(0.5); v.damage("HouseB", {4, 5, 12}, at=(3000, 0)); v.run(30, "HouseA")
first_b = [o[0] for o in v.order].index("HouseB")
check("one builder: a burnt house comes before the new one, after the load they carry", first_b <= 3 and [o[0] for o in v.order[first_b:first_b + 3]] == ["HouseB"] * 3, [o[0] for o in v.order[:9]])
v = Village(PLENTY); v.place("HouseA", SMALL); v.damage("HouseB", {4, 5}, at=(3000, 0), burnt=False); v.run(30, "HouseB")
check("one that is only worn down waits until the new one stands", [o[0] for o in v.order].index("HouseB") >= len(SMALL), [o[0] for o in v.order])
v = Village(PLENTY); v.full = {"food"}; v.place("Food Storage", SMALL); v.damage("House", {4, 5}, at=(3000, 0)); v.run(30, "House")
check("only a new storage comes first, when that kind is full", [o[0] for o in v.order].index("House") >= len(SMALL), [o[0] for o in v.order])
v = Village(PLENTY); v.full = {"food"}; v.place("House", SMALL); v.damage("Food Storage", {4, 5}, at=(3000, 0), burnt=False); v.run(30, "Food Storage")
check("repairing a full storage makes no room, so that isn't urgent", [o[0] for o in v.order].index("Food Storage") >= len(SMALL), [o[0] for o in v.order])
v = Village({k: 5000 for k in PLENTY}, builders=4)
v.damage("HouseB", set(range(3, 17))); v.place("HouseA", STONE, at=(3000, 0)); v.run(0.5)
check("four builders, one burnt and one new house: two each, and they stay there", shares(v)[:2] == (2, 0) and len(set(shares(v)[2].values())) == 2, shares(v))
v = Village({k: 5000 for k in PLENTY}, builders=3)
v.damage("HouseB", set(range(3, 17)))
for i in range(3):
    v.place(f"House{i}", STONE, at=(3000 + i * 3000, 0))
v.run(1.2)
check("three builders, four buildings: one each, and the burnt one isn't left out", shares(v)[0] == 1 and "HouseB" in {o[0] for o in v.order}, shares(v))
v = Village(PLENTY); v.damage("House", {4, 5}); v.no_repair = False; v.run(0.2); v.no_repair = True; v.run(3)
check("the game's repair does nothing: nothing is paid, and they go on with other work", v.stock == PLENTY and not v.order and v.module["summary"]()[0].startswith("Nothing to build"), (v.stock, v.log[-3:]))
v = Village(PLENTY, near=True); v.damage("House", {4, 5, 12}); v.run(0.1); v.module["togglePause"](); v.run(3)
check("F4 pauses a repair too", not v.order and "alone" in v.says[-1], (v.order, v.says))
v = Village(PLENTY, builders=0); v.damage("House", {4}); v.run(1)
check("no builders: you are told what a repair needs", len(v.says) == 1 and "Builder's Hut" in v.says[0], v.says)

# ---------------------------------------------------- time
v = Village(PLENTY); v.place("House", SMALL); v.run(0.5); v.pass_time(24); v.run(0.1)
check("a skipped day counts as work", v.is_done("House"), len(v.order))
v = Village(PLENTY, hour=19.0); v.place("House", SMALL); v.run(0.5); v.pass_time(12); v.run(0.1)
check("a slept night does not", not v.order)
v = Village(PLENTY, near=True); v.place("House", SMALL); v.run(1)
v.bodies = 0; v.people["NPC_1"]["awake"] = False; v.module = v.boot(); v.module["worldLoaded"](); v.run(0.02)
check("after reloading the mod a controlled villager is woken up", v.people["NPC_1"]["awake"] or v.bodies == 1)
check("and the house still gets finished", v.run(40, "House") is not None)
v.module["togglePause"]()
v = Village(dict(PLENTY, Rock=0), builders=3); v.place("House", SMALL); v.place("Tower", STONE); v.run(60)
print("      F8 says:", v.module["summary"]()[0])
check("the report names what is missing", "stones" in v.module["summary"]()[0])
sys.exit(failures > 0)
