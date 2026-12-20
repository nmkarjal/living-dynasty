"""Runs the whole roads module against a pretend village. Run: python -I tools/test_roads.py (or tools/run_parts.py roads 5)"""
import math
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE) if os.path.basename(HERE) == "tools" else os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(ROOT, "tools"))
import mini_lua  # noqa: E402
from mini_lua import LuaError, LuaTable, load  # noqa: E402

mini_lua.STRINGS.setdefault("byte", lambda s, i=1: [ord(s[int(i) - 1])])
LIVE = os.path.join(ROOT, "mods", "LivingVillage", "Scripts")
SCRIPTS = os.path.dirname(os.path.abspath(__file__)) if os.path.exists(os.path.join(os.path.dirname(os.path.abspath(__file__)), "roads.lua")) else LIVE
PLAN = load(os.path.join(SCRIPTS, "roads_plan.lua"))
OWNER, LIST = "Ownership_14_99DA961248E04F8682B44AB5E8C05CA5", "ListOfRoads_16_9F52855D41B0A66F620750B76CF003EE"
TICK = 0.2
failures = 0
reads = [0]


def check(name, ok, detail=""):
    global failures
    failures += not ok
    print(("ok    " if ok else "FAIL  ") + name + ("" if ok else f"   {detail}"))


def vector(x, y, z=0):
    return LuaTable(X=x, Y=y, Z=z)


def xy(v):
    return (v["X"], v["Y"])


def lua_list(values, convert=None):
    items = [values[k] for k in range(1, values.length() + 1)] if isinstance(values, LuaTable) else values
    return LuaTable({i: convert(v)[0] if convert else v for i, v in enumerate(items, 1)})


def text(value):
    return LuaTable(ToString=lambda self: [value])


def network(*lines):
    """Lines of (x, y) corners, cut into the pieces between them."""
    pieces = [LuaTable({"from": vector(*a), "to": vector(*b)}) for line in lines for a, b in zip(line, line[1:])]
    net = PLAN["newNetwork"](lua_list(pieces))[0]
    while not PLAN["buildSome"](net, 3)[0]:
        pass
    return net


def route(net, a, b, buildings=()):
    houses = lua_list([LuaTable(X=x, Y=y, radius=r) for x, y, r in buildings])
    return PLAN["route"](net, vector(*a), vector(*b), houses)[0]


def points(route_or_list):
    found = route_or_list["points"] if "points" in route_or_list else route_or_list
    return [xy(found[i]) for i in range(1, found.length() + 1)]


class Obj(LuaTable):
    """A game object. Reading something it does not have is an error, so typing mistakes show up. Every read is counted."""

    __hash__ = object.__hash__

    def __eq__(self, other):
        return self is other

    def get(self, key, default=None):
        reads[0] += 1
        if not self["alive"]:
            raise LuaError("touched an object that is gone")
        if key not in self:
            raise LuaError(f"{self['_class']} has no {key!r}")
        return self[key]


def obj(cls, **fields):
    o = Obj()
    o.update(_class=cls, alive=True, **fields)
    return o


FILTER = "/Script/NavigationSystem.NavigationQueryFilter"
AREA = "/Game/Blueprints/Characters/AI/Navigation/Areas/"
NONE = obj("None")
NONE["alive"] = False


def game_class(path):
    return obj("Class", GetFullName=lambda o: ["Class " + path], path=path)


class Controller(Obj):
    """UE4SS ignores nil for a class field, so writing nil does nothing."""

    def put(self, key, value):
        if key == "DefaultNavigationFilterClass" and (value is None or self["locked"] and not value["alive"]):
            return
        super().put(key, value)


class Filter(LuaTable):
    """The prices of the engine's filter. The engine reads them once, at the first search with it."""

    def __init__(self):
        super().__init__(Empty=self.empty)

    def empty(self, _=None):
        for key in [k for k in self if k != "Empty"]:
            del self[key]
        return []

    def get(self, key, default=None):
        assert not isinstance(key, int) or key in self, "reading past the end adds an element"
        return super().get(key, default)


class Person:
    """Asks the pretend engine for a way and walks it. odd: None, ignores (searches without the filter), stuck (stands still once it has the filter)"""

    def __init__(self, sim, index, at, goal, odd=None, tree="NPC", delay=0.0):
        self.sim, self.id, self.at, self.home, self.goal, self.odd = sim, f"NPC_{index}", at, at, goal, odd
        self.state, self.way, self.cost, self.trail, self.borrowed = 2 if delay == 0 else 4, None, 0, [at], False
        self.starts_at, person = sim.time + delay, self
        board = obj("Blackboard", GetValueAsEnum=lambda b, key: [person.state], GetValueAsVector=lambda b, key: [vector(*person.goal)])
        self.controller = Controller(_class="AIC_NPC_C", alive=True, Blackboard=board, DefaultNavigationFilterClass=NONE, locked=False)
        self.npc = obj("BP_NPC_C", ID=text(self.id), Controller=self.controller, BehaviorTreeName=text(tree), BP_CharacterStatsComponent=obj("Stats", Name=text(f"Anna{index}")),
                       K2_GetActorLocation=lambda n: [vector(*person.at)])
        self.npc["person"] = self

    @property
    def priced(self):
        return self.controller["DefaultNavigationFilterClass"]["alive"]

    def live(self, seconds):
        if self.state != 2:
            if self.sim.time >= self.starts_at:
                self.state, self.way = 2, None
            return
        if self.odd == "stuck" and self.priced:
            return
        if self.way is None:
            found = self.sim.search(self.at, self.goal, self.priced and self.odd != "ignores")
            self.way, self.cost, self.start = found[0][1:], found[1], self.at
            self.full = found[0]
        go = 150 * seconds
        while go > 0 and self.way:
            far = math.dist(self.at, self.way[0])
            if far <= go:
                self.at, go = self.way.pop(0), go - far
            else:
                self.at, go = (self.at[0] + (self.way[0][0] - self.at[0]) * go / far, self.at[1] + (self.way[0][1] - self.at[1]) * go / far), 0
        self.trail.append(self.at)
        if not self.way:
            self.state = 4
            self.goal, self.home, self.starts_at = self.home, self.goal, self.sim.time + 5


class Sim:
    """wrong: what the pretend engine does not do. prices, map, lost, undo, box"""

    def __init__(self, mode="test", lines=(((0, 1000), (2500, 1000), (5000, 1000), (7500, 1000), (10000, 1000)),), wrong=None, avoided=("NavArea_WildAnimals",), store=None):
        self.time, self.mode, self.you, self.wrong, self.avoided = 1000.0, mode, (5000, 0), wrong, avoided
        self.log, self.says, self.people, self.store = [], [], [], LuaTable() if store is None else store
        self.roads = [self.road(a, b) for line in lines for a, b in zip(line, line[1:])]
        self.changed, self.known, self.nets, self.made, self.searches = self.time, set(), {}, 0, 0
        self.prices, self.filter = None, obj("Filter", Areas=Filter())
        self.boot()

    # ------------------------------------------------ the pretend engine
    def road(self, a, b, **extra):
        road, sim = None, self

        def add(o, cls, loose, where, later):
            assert loose and later and cls["path"] == "/Script/Engine.BoxComponent"
            box = obj("BoxComponent", bDynamicObstacle=False, AreaClass=NONE, bCanEverAffectNavigation=False, done=False, where=where, solid=True)
            box["SetCollisionEnabled"] = lambda o, kind: o.update(solid=kind != 0) or []
            box["SetBoxExtent"] = lambda o, size, overlaps: o.update(size=size) or []
            box["K2_GetComponentLocation"] = lambda o: [vector(0, 0) if sim.wrong == "box" else where["Translation"]]

            def destroy(o, owner):
                road["parts"].remove(box)
                box["alive"], sim.changed = False, sim.time
                return []
            box["K2_DestroyComponent"] = destroy
            road["parts"].append(box)
            return [box]

        def finish(o, box, loose, where):
            assert not box["solid"] and box["bDynamicObstacle"] and box["AreaClass"]["alive"] and box["bCanEverAffectNavigation"], "a box was finished too early"
            box["done"], sim.changed, sim.made = True, sim.time, sim.made + 1
            return []

        own = obj("BoxComponent", bDynamicObstacle=False)
        fields = dict(StartPoint=vector(*a), EndPoint=vector(*b), Constructed=True, Ownership=0, parts=[own], GetFName=lambda o: [text(f"Road_{id(road)}")],
                      K2_GetComponentsByClass=lambda o, cls: [lua_list(road["parts"])], AddComponentByClass=add, FinishAddComponent=finish)
        road = obj("BP_Road_Gravel_C", **{**fields, **extra})
        return road

    def marked(self):
        return [r for r in self.roads if any(p.get("done") for p in r["parts"] if "done" in p)]

    def search(self, a, b, priced):
        """Points and cost. The map learns new boxes after 8 seconds."""
        if priced and self.prices is None:
            areas = self.filter["Areas"]
            self.prices = {areas[i]["AreaClass"]["path"].split(".")[-1]: areas[i]["TravelCostOverride"] for i in range(1, areas.length() + 1) if areas[i]["bOverrideTravelCost"]}
            if self.wrong == "prices":
                self.prices = {}
        grass = self.prices.get("NavArea_Default", 1) if priced else 1
        if self.time - self.changed > 8 and self.wrong != "map":
            self.known = {id(r): r for r in self.marked()}
        best = [a, b], grass * math.dist(a, b)
        if grass > 1 and self.known:
            key = tuple(sorted(self.known))
            if key not in self.nets:
                self.nets[key] = network(*[(xy(r["StartPoint"]), xy(r["EndPoint"])) for r in self.known.values()])
            found = route(self.nets[key], a, b)
            if found:
                best = [a, *points(found), b], found["onRoad"] + grass * (found["length"] - found["onRoad"])
        return best

    def path_object(self, way, cost, partial=False):
        self.searches += 1
        return obj("NavigationPath", PathPoints=lua_list([vector(*p) for p in way]), GetPathLength=lambda o: [sum(math.dist(a, b) for a, b in zip(way, way[1:]))],
                   GetPathCost=lambda o: [cost], IsPartial=lambda o: [partial])

    def boot(self):
        sim = self
        names = dict(NavArea_Default=1.0, NavArea_Null=3.4e38, NavArea_Obstacle=1e6)
        game = dict(NavArea_Caves=1.0, NavArea_WildAnimals=1.0, NavArea_Animals=1.0, NavArea_Water50=2.0, NavArea_Water100=8.0)
        paths = {"/Script/NavigationSystem." + n: c for n, c in names.items()} | {f"{AREA}{n}.{n}_C": c for n, c in game.items()}
        classes = {p: game_class(p) for p in [*paths, FILTER, "/Script/Engine.BoxComponent"]}
        areas = lua_list([LuaTable(AreaClass=classes[p]) for p in paths])
        system = obj("NavigationSystemV1", MainNavData=obj("RecastNavMesh", SupportedAreas=areas))

        def find(_, context, a, b, pawn, cls=None):
            way, cost = sim.search(xy(a), xy(b), cls is not None)
            return [sim.path_object(way, cost, sim.wrong == "lost" and cls is not None)]

        def current(_, controller):
            person = next(p for p in sim.people if p.controller is controller)
            return [sim.path_object(person.full, person.cost) if person.way else NONE]

        animals = Filter()
        for i, name in enumerate(self.avoided, 1):
            animals[i] = LuaTable(AreaClass=classes[f"{AREA}{name}.{name}_C"], bIsExcluded=True, bOverrideTravelCost=False, TravelCostOverride=0)
        objects = {
            "/Script/Engine.Default__KismetSystemLibrary": obj("Kismet", GetGameTimeInSeconds=lambda o, context: [self.time]),
            "/Script/AIModule.Default__AIBlueprintHelperLibrary": obj("Helper", GetCurrentPath=current),
            "/Script/AIModule.Default__AIController": obj("AIController", DefaultNavigationFilterClass=NONE),
            "/Script/NavigationSystem.Default__NavigationSystemV1": obj("Nav", GetNavigationSystem=lambda o, context: [system], FindPathToLocationSynchronously=find,
                                                                       IsNavigationBeingBuilt=lambda o, context: [False]),
            "/Script/NavigationSystem.Default__NavigationQueryFilter": self.filter,
            "/Game/Blueprints/Animals/AI/Navigation/NavFilter_AnimalSmall.Default__NavFilter_AnimalSmall_C": obj("Filter", Areas=animals),
            **classes, **{p.replace(".NavArea", ".Default__NavArea"): obj("Area", DefaultCost=c) for p, c in paths.items()},
        }

        def attempt(fn, label=None):
            try:
                return [(fn() or [None])[0]]
            except LuaError as error:
                if label:
                    self.log.append(f"ERROR {label}: {error}")
                return [None]

        core = LuaTable({"try": attempt, "isValid": lambda o=None: [isinstance(o, Obj) and o["alive"]], "className": lambda o: [o["_class"]], "list": lambda a, f=None: [lua_list(a, f)],
                         "log": lambda t: self.log.append(t) or [], "say": lambda t: self.says.append(t) or [], "all": lambda cls: [lua_list(self.roads)],
                         "first": lambda cls: [obj("BP_DataManager_C", ListOfRoads=lua_list([LuaTable({OWNER: 0, LIST: lua_list(self.roads)})]))],
                         "text": lambda key, default: [self.mode if key == "roads_mode" else default], "store": lambda name: [self.store], "save": lambda name: []})
        metres = lambda a, b: [math.dist((a["X"], a["Y"], a["Z"]), (b["X"], b["Y"], b["Z"])) / 100]  # noqa: E731
        world = LuaTable(player=lambda: [obj("Player")], place=lambda o: [o.get("K2_GetActorLocation")(o)[0]], metres=metres,
                         metersToPlayer=lambda npc: [math.dist(npc["person"].at, self.you) / 100], villagers=lambda: [lua_list([p.npc for p in self.people])],
                         buildings=lambda: [LuaTable()], buildingName=lambda b: ["House"])
        extra = {"StaticFindObject": lambda path: [objects.get(path, NONE)], "FName": lambda name: [name]}
        modules = {"core": core, "world": world, "actors": LuaTable(canTake=lambda npc: [not npc["person"].borrowed]), "roads_plan": PLAN}
        modules["roads_game"] = load(os.path.join(SCRIPTS, "roads_game.lua"), modules, extra)
        self.module = load(os.path.join(SCRIPTS, "roads.lua"), modules, extra)

    # ------------------------------------------------ the pretend session
    def commuters(self, count, **options):
        """People whose way can go along the road: from one side of the village to the other, all a little different."""
        for i in range(count):
            self.people.append(Person(self, len(self.people), (2000 + 40 * i, 300 - 5 * i), (7000 - 35 * i, 350 - 4 * i), delay=0.1 + i * 1.5, **options))
        return self.people[-count:]

    def start(self):
        self.module["worldLoaded"]()
        return self

    def run(self, seconds, until=None):
        for _ in range(int(seconds / TICK)):
            self.time += TICK
            for person in self.people:
                person.live(TICK)
            before = reads[0]
            self.module["tick"]()
            self.longest = max(getattr(self, "longest", 0), reads[0] - before)
            if until and until():
                return True
        return False

    def result(self):
        return self.module["testResult"]()[0]

    def has(self, words):
        return any(words in line for line in self.log)

    def untouched(self):
        """Everything is as it was: no box, no filter, no prices left in the engine's filter."""
        return not any("done" in p for r in self.roads for p in r["parts"]) and not any(p.priced for p in self.people) and self.filter["Areas"].length() == 0


straight = network(((0, 1000), (2500, 1000), (5000, 1000), (10000, 1000)))

# ---------------------------------------------------------------- which way is worth it
r = route(straight, (0, 300), (9000, 300))
check("a road beside the way is taken", r is not None and all(abs(p[1] - 1000) < 1 for p in points(r)), r)
check("the route knows its length", abs(r["length"] - (math.dist((0, 300), points(r)[0]) + math.dist(points(r)[0], points(r)[-1]) + math.dist(points(r)[-1], (9000, 300)))) < 1, r)
check("they walk to the road at an angle, not straight across", points(r)[0][0] > 200, points(r))
check("a road too far away is left alone", route(straight, (0, -4000), (5000, -4000)) is None)
check("a short walk stays as it is", route(straight, (0, 900), (1100, 900)) is None)
check("a very long walk is left to the game", route(straight, (0, 900), (16000, 900)) is None)
check("without roads there is no route", route(network(), (0, 0), (5000, 0)) is None)
check("across the road there is no route", route(straight, (5000, -2000), (5000, 4000)) is None)
around = network(((0, 0), (0, 6000), (6000, 6000), (6000, 0)))
bow = network(((0, 0), (0, 2000), (5000, 2000), (5000, 0)))
check("80% longer is too much, 40% is fine", route(bow, (0, 0), (5000, 0)) is None and route(network(((0, 0), (0, 1000), (5000, 1000), (5000, 0))), (0, 0), (5000, 0)) is not None)
check("nobody walks round the whole village", route(around, (0, -100), (6000, -100)) is None)
check("a house in the way makes the road worth it", route(network(((0, 900), (3000, 900))), (0, 0), (3000, 0)) is None
      and route(network(((0, 900), (3000, 900))), (0, 0), (3000, 0), [(1000, 0, 450), (2000, 0, 450)]) is not None)

# ---------------------------------------------------------------- joining the pieces
gap = network(((0, 1000), (4000, 1000)), ((4350, 1050), (9000, 1000)))
r = route(gap, (0, 800), (9000, 800))
check("a hole of a few metres belongs to the road", r is not None and r["onRoad"] > 8000, r)
far = network(((0, 1000), (4000, 1000)), ((5000, 1000), (9000, 1000)))
r = route(far, (0, 800), (9000, 800))
check("a bigger hole is crossed on the grass", r is not None and 7000 < r["onRoad"] < 8300, r)
tee = network(((0, 0), (8000, 0)), ((4000, 200), (4000, 6000)))
r = route(tee, (0, 300), (4200, 6000))
check("a side road starts in the middle of a piece", r is not None and any(abs(p[0] - 4000) < 10 for p in points(r)) and r["onRoad"] > 6000, r and points(r))
cross = network(((0, 3000), (6000, 3000)), ((3000, 0), (3000, 6000)))
r = route(cross, (100, 3300), (3300, 5900))
check("two roads that cross are joined", r is not None and (3000, 3000) in [(round(x), round(y)) for x, y in points(r)], r and points(r))
check("a piece without length does no harm", route(network(((0, 1000), (0, 1000), (9000, 1000))), (0, 800), (9000, 800)) is not None)

# ---------------------------------------------------------------- random villages: the route is the cheapest one, and never too long
random.seed(5)
worst, wrong, found = 0, [], 0
for _ in range(25):
    lines = []
    for _ in range(6):
        x, y = random.uniform(0, 8000), random.uniform(0, 8000)
        line = [(x, y)]
        for _ in range(3):
            x, y = x + random.uniform(-1500, 1500), y + random.uniform(-1500, 1500)
            line.append((x, y))
        lines.append(line)
    net = network(*lines)
    nodes = {}
    for k in range(1, net["pieces"].length() + 1):
        piece = net["pieces"][k]
        for j in range(1, piece["nodes"].length() + 1):
            nodes[piece["nodes"][j]["index"]] = piece["nodes"][j]
    for _ in range(4):
        a, b = [(random.uniform(0, 8000), random.uniform(0, 8000)) for _ in "ab"]
        r = route(net, a, b)
        if not r:
            continue
        found += 1
        direct = math.dist(a, b)
        worst = max(worst, r["length"] / direct)
        cost = r["onRoad"] + 2 * (r["length"] - r["onRoad"])
        # The cheapest way over the corners only, by brute force. The real one may also step on and off in between, so it is never dearer.
        best = {i: 2 * math.dist(a, xy(n)) for i, n in nodes.items()}
        for _ in range(len(nodes)):
            changed = False
            for i, n in nodes.items():
                near = [(m["index"], math.dist(xy(n), xy(m))) for m in [n["piece"]["nodes"][j] for j in range(1, n["piece"]["nodes"].length() + 1)]]
                near += [(j["node"]["index"], j["length"] * (1 if j["onRoad"] else 2)) for j in [n["joined"][k] for k in range(1, n["joined"].length() + 1)]]
                for m, length in near:
                    if best[i] + length < best[m] - 1e-6:
                        best[m], changed = best[i] + length, True
            if not changed:
                break
        cheapest = min(best[i] + 2 * math.dist(xy(n), b) for i, n in nodes.items())
        if cost > min(cheapest, 2 * direct) + 1:
            wrong.append((cost, cheapest))
check("in random villages the cheapest way is found", found > 20 and not wrong, (found, wrong[:3]))
check("no way is more than half as long again", worst <= 1.5 + 1e-6, worst)

# ---------------------------------------------------------------- how much of a way is on a road
check("half on the road is half", abs(PLAN["share"](straight, lua_list([vector(2000, 1000), vector(4000, 1000), vector(4000, 3160)]))[0] - 0.5) < 0.03)
check("a way on the grass is none", PLAN["share"](straight, lua_list([vector(0, 0), vector(9000, 0)]))[0] == 0)

# ---------------------------------------------------------------- the whole test, when the engine does what we think
sim = Sim().start()
people = sim.commuters(14)
guest = Person(sim, 99, (2000, 200), (7000, 200), tree="QuestNPC")
sim.people.append(guest)
check("first it only watches", sim.run(200, until=lambda: sim.has("STEP prices")) and sim.untouched() and sim.has("on a road until now: 0%"), sim.log[-3:])
check("an area no animal avoids is chosen", sim.has("Caves means road. Animals avoid: Small:WildAnimals=shut"), [x for x in sim.log if "area" in x])
sim.run(5, until=lambda: sim.has("STEP mark"))
check("the engine takes the prices, everything but the road doubles", sim.prices == dict(NavArea_Default=2, NavArea_Caves_C=1, NavArea_WildAnimals_C=2, NavArea_Animals_C=2,
      NavArea_Water50_C=4, NavArea_Water100_C=16), sim.prices)
check("and they are wiped at once", sim.filter["Areas"].length() == 0 and sim.has("cost x 2.00"), sim.log[-2:])
check("nobody uses them yet", not any(p.priced for p in sim.people))
sim.run(60, until=lambda: sim.has("STEP one"))
check("every piece gets one box", sim.made == 4 and len(sim.marked()) == 4, sim.made)
box = sim.roads[0]["parts"][-1]
check("the box covers the piece", (box["size"]["X"], box["size"]["Y"]) == (1300, 70) and xy(box["where"]["Translation"]) == (1250, 1000) and box["where"]["Rotation"]["W"] == 1, box["size"])
check("the map is checked until it knows the roads", sum("ROADS map:" in x for x in sim.log) >= 3 and sim.has("the map knows your roads"), [x for x in sim.log if "map:" in x])
most = []
sim.run(400, until=lambda: most.append(sum(p.priced for p in people)) or sim.has("STEP few"))
check("then one villager", sim.has("STEP few") and max(most[:-1]) == 1 and sim.has("searched the way with our prices"), (max(most), sim.log[-3:]))
most.clear()
sim.run(400, until=lambda: most.append(sum(p.priced for p in people)) or sim.has("STEP all"))
check("then a few", sim.has("STEP all") and max(most) == 8, max(most))
check("the test passes and says so", sim.run(400, until=lambda: sim.result()) and sim.result() == "passed" and sim.store.get("area") == "passed", (sim.result(), sim.log[-2:]))
check("everybody has the prices, guests don't", all(p.priced for p in people) and not guest.priced)
check("they are on the road more often", sim.has("ROADS RESULT on a road before 0%, now ") and sum(abs(p.at[1] - 1000) < 1 for p in people) > 3, [x for x in sim.log if "RESULT" in x])
check("no message on the screen", sim.says == [] and not sim.has("ERROR"), sim.says)
sim.roads.append(sim.road((10000, 1000), (12000, 1000)))
sim.roads.pop(0)
sim.run(40)
check("a new road gets a box too", len(sim.marked()) == 4)
sim.people.extend([Person(sim, 50, (2000, 250), (7000, 250))])
sim.run(70)
check("new villagers get the prices too", sim.people[-1].priced)
sim.module["stop"]()
check("switching off takes everything back", sim.untouched())
sim.run(30)
check("and nothing comes back", sim.untouched())

# ---------------------------------------------------------------- what can go wrong in the engine
for wrong, words, options in (("prices", "the engine did not take our prices", {}), ("lost", "ways got lost", {}), ("map", "the map did not learn the roads", {}), ("box", "the box is in the wrong place", {}),
                              ("area", "no area is free", dict(avoided=("NavArea_Caves", "NavArea_WildAnimals", "NavArea_Animals")))):
    sim = Sim(wrong=wrong, **options).start()
    people = sim.commuters(14)
    sim.run(400, until=lambda: sim.result())
    check(f"{wrong}: the test fails with a reason", (sim.result() or "").startswith("failed: ") and words in sim.result(), (sim.result(), sim.log[-2:]))
    check(f"{wrong}: everything is back, nobody ever had the prices", sim.untouched() and not sim.has("STEP one") and not sim.has("ERROR"), sim.log[-3:])

# ---------------------------------------------------------------- villagers who don't do what we think
sim = Sim().start()
people = sim.commuters(14, odd="ignores")
sim.run(700, until=lambda: sim.result())
check("their steps search without the prices: the test ends", sim.result() == "failed: the way was searched without our prices" and sim.untouched(), (sim.result(), sim.log[-3:]))
sim = Sim(store=LuaTable(area="passed"), mode="real").start()
good = sim.commuters(12)
stuck = Person(sim, 70, (2000, 320), (7000, 320), odd="stuck", delay=60)
sim.people.append(stuck)
sim.run(170)
check("somebody who stands still loses the prices", sim.has("stands still at") and not stuck.priced and stuck.at != (2000, 320), sim.log[-3:])
check("the others keep them", all(p.priced for p in good) and not sim.has("STEP failed"))
sim = Sim(store=LuaTable(area="passed"), mode="real").start()
people = sim.commuters(12, odd="stuck")
sim.run(300)
check("many who stand still end it", sim.has("STEP failed") and sim.untouched() and sim.store["area"].startswith("failed"), sim.log[-3:])
sim = Sim().start()
people = sim.commuters(14)
sim.run(300, until=lambda: sim.has("STEP one"))
for p in people:
    p.state, p.starts_at = 4, 1e9
check("nobody walks any more: the test doesn't wait for ever", sim.run(1000, until=lambda: sim.result()) and "nobody with the prices" in sim.result() and sim.untouched(), sim.result())
sim = Sim().start()
people = sim.commuters(14)
for p in people:
    p.controller["locked"] = True
sim.run(400, until=lambda: sim.result())
check("prices that can't be taken back: only one villager has them", "could not be taken back" in (sim.result() or "") and sum(p.priced for p in people) == 1, sim.result())

# ---------------------------------------------------------------- modes, loading, Ctrl+R
sim = Sim(mode="real", store=LuaTable(area="passed")).start()
people = sim.commuters(8)
sim.run(60)
check("real, after a passed test: no long trial", sim.has("STEP all") and not sim.has("STEP one") and all(p.priced for p in people), [x for x in sim.log if "STEP" in x])
sim.prices, sim.people = None, []
for r in sim.roads:
    r["parts"] = r["parts"][:1]
sim.log.clear()
sim.start()
people = sim.commuters(8)
sim.run(60)
check("another save: prices and boxes are made again", sim.prices and len(sim.marked()) == 4 and all(p.priced for p in people) and not sim.has("ERROR"), sim.log[-3:])
made = sim.made
sim.boot()
sim.log.clear()
sim.start()
sim.run(90)
check("after Ctrl+R the old boxes are replaced", sim.made == made + 4 and sum("done" in p for r in sim.roads for p in r["parts"]) == 4 and sim.has("STEP all"), (sim.made, sim.log[-3:]))
sim.module["stop"]()
check("and taken away at the end", sim.untouched())
sim = Sim(mode="real").start()
sim.commuters(10)
sim.run(300, until=lambda: sim.has("STEP few"))
check("real without a passed test runs the test first", sim.has("STEP few"))
sim = Sim(mode="off").start()
sim.commuters(10)
before = reads[0]
sim.run(20)
check("off means off", reads[0] == before and sim.module["summary"]()[0] == "off" and sim.result() is None)
sim.module["startTest"]()
check("a test can be started from outside", sim.run(700, until=lambda: sim.result()) and sim.result() == "passed", (sim.result(), sim.log[-3:]))
sim = Sim(mode="test", lines=()).start()
sim.commuters(5)
sim.run(60)
check("a village without roads: nothing happens", sim.untouched() and not sim.has("ERROR") and sim.result() is None)
sim.roads.append(sim.road((0, 1000), (10000, 1000), Constructed=False))
sim.run(40)
check("a road that is only being placed doesn't count", not sim.has("ROADS network: 1"))

# ---------------------------------------------------------------- 200 villagers, 300 pieces of road
sim = Sim(mode="real", store=LuaTable(area="passed"), lines=[[(x * 800, row * 1500) for x in range(26)] for row in range(12)])
sim.you = (10000, 8000)
random.seed(3)
place = lambda: (random.uniform(0, 20000), random.uniform(0, 16000))  # noqa: E731
sim.search = lambda a, b, priced, full=sim.search: full(a, b, priced) if sim.prices is None else ([a, b], (2 if priced else 1) * math.dist(a, b))
sim.people = [Person(sim, i, place(), place(), delay=random.uniform(0.1, 15)) for i in range(200)]
sim.start()
sim.run(8)
sim.longest, planned, plan_route, per_tick = 0, [0], PLAN["route"], []
PLAN["route"] = lambda *a: planned.append(planned.pop() + 1) or plan_route(*a)
sim.run(38, until=lambda: per_tick.append(planned[0]) or planned.__setitem__(0, 0))
PLAN["route"] = plan_route
check("300 pieces get their boxes, a few per tick", sim.made == 300, (sim.made, sim.log[-3:]))
check("at most one way is searched per tick", max(per_tick) == 1, max(per_tick))
check("never much at once", sim.longest < 1200, sim.longest)
check("no problems", not sim.has("ERROR") and not sim.has("PROBLEM"), sim.log[-3:])

print("\nall good" if failures == 0 else f"\n{failures} FAILED")

# ---------------------------------------------------------------- somebody the game has put away
sim = Sim(mode="real")
sim.people = [Person(sim, number, (2000, 200 + 20 * number), (7000, 200)) for number in range(1, 4)]
sim.start()
away, back, normal = sim.people
away.npc["Controller"] = obj("AIC_NPC_C")
away.npc["Controller"]["alive"] = False
sim.run(1)
old = back.controller["Blackboard"]
calls = {name: old[name] for name in ("GetValueAsEnum", "GetValueAsVector")}


def gone(board, key):
    raise AssertionError("asked an object that is gone: " + key)


old["alive"] = False
for name in calls:
    old[name] = gone
back.controller["Blackboard"] = obj("Blackboard", **calls)
sim.run(20)
check("somebody without a routine is left alone, and one that is gone is never asked again", not any("ERROR" in x for x in sim.log), [x for x in sim.log if "ERROR" in x][:3])

sys.exit(failures > 0)
