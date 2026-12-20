"""Runs forestry.lua, forestry_game.lua and forestry_plan.lua together against a pretend forest. Run: python -I tools/test_forestry.py"""
import math
import os
import random
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from mini_lua import LuaError, LuaTable, load, to_lua  # noqa: E402

SCRIPTS = os.path.join(ROOT, "mods", "LivingVillage", "Scripts")
N = load(os.path.join(SCRIPTS, "names.lua"))
PLAN = load(os.path.join(SCRIPTS, "forestry_plan.lua"))
CLOCK = load(os.path.join(SCRIPTS, "buildplan.lua"))
GONE = -999000
failures, started = 0, time.time()


def check(name, ok, detail=""):
    global failures
    failures += not ok
    print(("ok    " if ok else "FAIL  ") + name + ("" if ok else f"   {detail}"))


class Obj(LuaTable):
    """A game object. Reading something it does not have is an error, so typing mistakes show up."""
    __hash__ = object.__hash__

    def __eq__(self, other):
        return self is other

    def get(self, key, default=None):
        if key not in self:
            raise LuaError(f"{self['_class']} has no {key!r}")
        return self[key]


class Array(list):
    __hash__ = object.__hash__


def obj(cls, **fields):
    o = Obj()
    o.update(_class=cls, alive=True, **fields)
    return o


def text(value):
    return LuaTable(ToString=lambda self: [value])


def vector(p):
    return LuaTable(X=p[0], Y=p[1], Z=p[2] if len(p) > 2 else 0)


def put(target, p):
    target.update(X=p[0], Y=p[1], Z=p[2])
    return []


class Forest:
    """One village with a woodshed at 0,0. The player stands at `you`. Options switch single game functions off."""
    seconds_per_hour = 155

    def __init__(self, trees=250, cutters=1, made=24, you=(0, 0), days=3, seed=5, broken=(), settings=None, extra_buildings=(), noisy=True):
        self.rng = random.Random(seed)
        self.made, self.you, self.days, self.broken, self.settings = made, you, days, set(broken), settings or {}
        self.day, self.season, self.hour = 1, 0, 9.0
        self.says, self.log, self.saved, self.disk, self.felled, self.trunks, self.planted = [], [], LuaTable(), LuaTable(), [], [], []
        self.progress, self.bodies, self.most, self.carried, self.restored, self.walk_blocked, self.talking = 0.0, 0, 0, 0, [], False, False
        self.spots, self.obstacles, self.forever = {}, [], set()
        self.components = {}
        for kind, names in PLAN["KINDS"].items():
            for what in ("tree", "stump"):
                self.components[kind, what] = self.component(names[what], kind, what)
        for n in range(trees):
            angle, far = self.rng.uniform(0, 6.283), 55 * math.sqrt(self.rng.uniform(0.05, 1))
            self.plant_wild(self.rng.choice((1, 2, 6, 7, 11, 12)), (far * 100 * math.cos(angle), far * 100 * math.sin(angle), 50))
        self.background = self.component("BP_ResourceFoliage_Pine_a_C", 6, "background")
        self.background["GetFullName"] = lambda s: ["X /Game/Maps/Map_Landscape_Background.Map_Landscape_Background:PersistentLevel.A.B"]
        self.people = [self.person(f"Cutter{i}", (300, 100 * i)) for i in range(cutters)]
        self.shed = self.woodshed()
        self.buildings = [self.shed] + [self.building(*b) for b in extra_buildings]
        self.module = self.boot()

    # ------------------------------------------------ the forest
    def plant_wild(self, kind, place):
        index = len(self.components[kind, "tree"]["_at"])
        for what, down in (("tree", False), ("stump", True)):
            self.components[kind, what]["_at"].append([place[0], place[1], GONE if down else place[2]])
        self.spots[kind, index] = place
        return kind, index

    def component(self, cls, kind, what):
        def transform(c, index, out, world):
            out["Translation"] = vector(c["_at"][index])
            return [True]

        def around(c, place, radius, world):
            return [to_lua([i for i, p in enumerate(c["_at"]) if math.dist(p, (place["X"], place["Y"], place["Z"])) <= radius])]

        def restricted(c, place, out):
            out["bLocked"] = "restricted" in self.broken
            return []
        return obj(cls, _at=[], _key=(kind, what), GetInstanceTransform=transform, GetInstancesOverlappingSphere=around, IsInRestrictedArea=restricted,
                   GetFullName=lambda s: [f"{cls} /Game/Maps/Map_Landscape.Map_Landscape:PersistentLevel.Foliage.{cls}_0"], ID=f"id_{cls}", UpdateInstanceTransform=self.redraw, ID_Replace="replace", StageClass=cls.replace("Resource", "Spawned"),
                   NumberOfSeasonsToReset=7)

    def redraw(self, component, index, where, world, dirty, teleport):
        """Only changes the picture. The game's own list of felled trees does not know about it."""
        v = where["Translation"]
        component["_at"][index] = [v["X"], v["Y"], v["Z"]]
        return []

    def room(self, manager, name, where, channel, furniture, ignore, out):
        at = where["Translation"]
        out["ObstacleDetected"] = "room" in self.broken or any(math.dist((at["X"], at["Y"]), o) < 100 for o in self.obstacles)
        return []

    def is_up(self, kind, index, what="tree"):
        return self.components[kind, what]["_at"][index][2] > -100000

    def move(self, kind, index, what, up):
        self.components[kind, what]["_at"][index][2] = self.spots[kind, index][2] if up else GONE

    def take_down(self, component, index, seasons, how):
        kind = component["_key"][0]
        assert self.is_up(kind, index), "felled twice"
        assert isinstance(seasons, int) and seasons >= 1
        self.move(kind, index, "tree", False)
        self.move(kind, index, "stump", True)
        self.felled.append(dict(kind=kind, index=index, place=self.spots[kind, index], seasons=seasons, how=how, day=self.total_day(), hour=self.hour, you=self.you))

    def fell(self, manager, component, index, replace, stage, npc, seasons):
        if "fell" in self.broken:
            return []
        assert npc["_class"] == "BP_NPC_C" and stage
        self.take_down(component, index, seasons, "axe")
        trunk = obj(stage, pos=(*self.spots[component["_key"]][:2], 60) if component["_key"] in self.spots else (*self.spots[component["_key"][0], index][:2], 60), Save=True, CrownCollider=obj("Sphere", SetCollisionEnabled=lambda s, v: []))
        trunk["K2_DestroyActor"] = lambda s: self.trunks.remove(s) or s.update(alive=False) or []
        self.trunks.append(trunk)
        return []

    def fell_quietly(self, manager, component, index, replace, seasons, out):
        if "quiet" not in self.broken and "fell" not in self.broken:
            self.take_down(component, index, seasons, "quiet")
        return []

    def move_instance(self, manager, component, index, away, seasons, forever, beginning, out):
        assert beginning is False
        if forever:
            assert away and seasons == -1
            if component["_key"][1] == "tree":
                self.forever.add((component["_key"][0], index))
        if "up" not in self.broken:
            kind, what = component["_key"]
            self.move(kind, index, what, not away)
            if what == "tree" and not away:
                self.restored.append((kind, index, self.total_day()))
        return []

    # ------------------------------------------------ people and buildings
    def person(self, name, place):
        hour = N["ST_Hour"]
        return obj("BP_NPC_C", ID=text(name), BP_CharacterStatsComponent=obj("Stats", Name=text(name)), StartWorkingTime=LuaTable({hour["Hour"]: 8}), StopWorkingTime=LuaTable({hour["Hour"]: 18}), pos=(*place, 90),
                   home=(*place, 90), FoliageTarget=LuaTable(), GetCurrentMontage=lambda s: [None], CapsuleComponent=obj("Capsule", GetScaledCapsuleHalfHeight=lambda s: [90]), K2_SetActorRotation=lambda s, r, t: [],
                   SpawnHeldItem_Server=lambda s, *a: s.put("HeldItem", obj("Axe", MontagesSettings_ByName_TP=LuaTable(ForEach=lambda m, f: []))) or [], HeldItem=None, PlayAnimMontage=lambda s, *a: [])

    def woodshed(self):
        P, R = N["ST_Production_Progress"], N["ST_Production_Recipe"]

        def entries():
            return [LuaTable({P["RecipeSettings"]: LuaTable({R["RecipeHandler"]: LuaTable(RowName=text("Log"))}), P["PowerOfProduction"]: Array([100] * 4), P["Progress"]: self.progress,
                              P["NoTool"]: "tool" in self.broken, P["Overflow"]: False})]
        shed = self.building("Woodshed", (0, 0), "Shed")
        shed["People"] = Array(self.people)
        shed["CurrentWorkersProduction"] = entries
        return shed

    def building(self, kind, place, name=None, owner=0):
        return obj(f"BP_Building_{kind}_C", ID=text(name or kind), pos=(*place, 0), Ownership=owner)

    def distance_to_you(self, o):
        return math.dist(o["pos"][:2], (self.you[0] * 100, self.you[1] * 100)) / 100

    # ------------------------------------------------ bodies
    def take(self, npc, name):
        self.bodies += 1
        self.most = max(self.most, self.bodies)
        body = obj("Body", npc=npc, id=name, sex="Male", hammering=False, blocked=False, ai=obj("AI", MoveToLocation=lambda s, p, *a: npc.update(pos=(p["X"], p["Y"], 90)) or [], StopMovement=lambda s: []),
                   brain=obj("Brain", IsRunning=lambda s: [False], StopLogic=lambda s, r: []))
        return [body]

    def give_back(self, body):
        self.bodies -= 1
        assert self.bodies >= 0
        body["npc"]["pos"] = body["npc"]["home"]
        return []

    def walk(self, body, goal):
        x, y, z = body["npc"]["pos"]
        dx, dy = goal["X"] - x, goal["Y"] - y
        far = math.hypot(dx, dy)
        if far <= 200:
            return [True]
        if self.walk_blocked:
            body["blocked"] = True
            return [False]
        step = min(far, 140)
        body["npc"]["pos"] = (x + dx / far * step, y + dy / far * step, z)
        return [False]

    # ------------------------------------------------ boot
    def search(self, cls):
        if cls == "BP_MasterFoliage_C":
            return [*self.components.values(), self.background]
        if cls == "BP_MasterBuilding_C":
            return self.buildings
        if cls == "BP_MasterSpawnedFoliage_C":
            return list(self.trunks)
        if cls == "BP_MasterInstancedFurniture_C":
            return list(self.planted)
        if cls == "BP_MasterField_C":
            def bounds(s, _, middle, size, __):
                return put(middle, (2500, 2500, 0)) or put(size, (500, 1000, 100))
            return [obj("BP_Field_C", GetActorBounds=bounds)]
        if cls == "BP_MasterRoadSpline_C":
            return [obj("BP_Road_Gravel_C", StartPoint=vector((-3000, 500)), EndPoint=vector((3000, 500)), pos=(0, 500, 0))]
        raise AssertionError(cls)

    def spawn(self, manager, place, turn, name, owner, tags, state, out):
        if "plant" in self.broken:
            return []
        assert owner == 0 and state["GrowthState"] == 1 and state["condition"] == 100
        tree = obj("BP_InstanceFurniture_" + name, pos=(place["X"], place["Y"], place["Z"]), name=name, instanceState=state, day=self.total_day(), calls=[])
        for call in ("UpdateInstanceMeshOnGrownChange", "OnRep_InstanceState", "DisableGhost", "OnConstructed"):
            tree[call] = lambda s, call=call: s["calls"].append(call) or []
        tree["UpdateInstanceState"] = lambda s, c, left, stage: s.put("instanceState", LuaTable(condition=c, seasonsTillGrowth=left, GrowthState=stage)) or []
        self.planted.append(tree)
        out["Furniture"] = tree
        return []

    def first(self, cls):
        if cls == "BP_LandscapeManager_C":
            return [obj(cls, ReplaceFoliageInstanceToAdditionalStage=self.fell, ReplaceFoliageInstanceToEmptyInstance=self.fell_quietly, MoveFoliageInstance=self.move_instance, CheckFoliageForAvailableSpace=self.room)]
        if cls == "GS_GameState_C":
            return [obj(cls, DaysPerSeason=self.days)]
        if cls == "BP_DataManager_C":
            return [obj(cls, SpawnInstanceFurniture=self.spawn)]
        if cls == "BP_RoadManager_C":
            near = obj("Spline", FindLocationClosestToWorldLocation=lambda s, p, space: [vector((p["X"], -2000))])
            return [obj(cls, Roads=Array([obj("Road", RoadSplineComponent=near)]))]
        raise AssertionError(cls)

    def static(self, path):
        if path.endswith("KismetSystemLibrary"):
            def trace(s, ctx, start, end, channel, deep, ignore, draw, hit, *rest):
                hit["ImpactPoint"] = LuaTable(X=start["X"], Y=start["Y"], Z=12)
                return [True]
            return [obj("Kismet", LineTraceSingle=trace, LoadClassAsset_Blocking=lambda s, c: [obj("Class", GetFullName=lambda s: ["BP_HoldableItem_Axe"])])]
        row = LuaTable({N["ST_ItemDetails"]["ToolSettings"]: LuaTable({N["ST_ItemTool"]["HoldableClass"]: "soft"})})
        return [obj("Table", FindRow=lambda s, n: [row])]

    def boot(self):
        def attempt(fn, label=None):
            try:
                return [(fn() or [None])[0]]
            except LuaError as error:
                if label:
                    self.log.append(f"ERROR {label}: {error}")
                return [None]

        def as_list(array, convert=None):
            values = array() if callable(array) else array
            return [LuaTable(enumerate([convert(v)[0] if convert else v for v in values], 1))]
        place = lambda o: [vector((self.you[0] * 100, self.you[1] * 100, 90)) if o == "you" else vector(o["pos"])]  # noqa: E731
        core = {"number": lambda k, d: [self.settings.get(k, d)], "store": lambda n: [self.disk], "save": lambda n: [], "log": lambda t: self.log.append(t) or [], "say": lambda t: self.says.append(t) or [],
                "village": lambda n: [self.saved], "saveVillage": lambda n: [], "try": attempt, "isValid": lambda o: [isinstance(o, Obj) and o["alive"]], "className": lambda o: [o["_class"]],
                "all": lambda c: [LuaTable(enumerate(self.search(c), 1))], "first": self.first, "list": as_list}
        world = {"player": lambda: ["you"], "place": place, "metersToPlayer": lambda o: [self.distance_to_you(o)], "yesterday": lambda: [LuaTable(), LuaTable(Log=self.made) if self.made else LuaTable()],
                 "time": lambda: [LuaTable(hour=int(self.hour), exact=self.hour, day=self.day, season=self.season)], "buildings": lambda: [LuaTable(enumerate(self.buildings, 1))],
                 "buildingId": lambda b: [b["ID"]["ToString"](None)[0]], "buildingName": lambda b: [b["_class"].replace("BP_Building_", "").replace("_C", "")]}
        actors = {"canTake": lambda n: [True], "take": self.take, "giveBack": self.give_back, "isUsable": lambda b: [b["npc"]["alive"]], "isBusy": lambda b: [self.talking], "walk": self.walk,
                  "pickUp": lambda b, i: setattr(self, "carried", self.carried + 1) or [], "stopHammering": lambda b: b.put("hammering", False) or [], "wakeUp": lambda n: self.says.append("woke") or []}
        extra = {"StaticFindObject": self.static, "FName": lambda n: [n], "type": lambda v: ["number" if isinstance(v, (int, float)) else "userdata"]}
        game = load(os.path.join(SCRIPTS, "forestry_game.lua"), {"core": LuaTable(core), "world": LuaTable(world), "forestry_plan": PLAN, "names": N, "sites": LuaTable(parts=lambda b: [to_lua({})], middle=lambda a: [None]), "actors": LuaTable(face=lambda body, target: [], asset=lambda path: [obj("Class")], pathOf=lambda o: ["/Game/Axe"], repeatMove=lambda body, move: [])}, extra)
        return load(os.path.join(SCRIPTS, "forestry.lua"), {"core": LuaTable(core), "world": LuaTable(world), "actors": LuaTable(actors), "buildplan": CLOCK, "forestry_plan": PLAN, "forestry_game": game}, extra)

    # ------------------------------------------------ time
    def total_day(self):
        return (self.season + 4 * getattr(self, "years", 0)) * self.days + self.day

    def pass_time(self, hours):
        self.hour += hours
        self.progress = round(self.progress + (0 if "progress" in self.broken else hours), 6)
        while self.hour >= 24:
            self.hour -= 24
            self.day += 1
            if self.day > self.days:
                self.day, self.season = 1, self.season + 1
                if self.season > 3:
                    self.season, self.years = 0, getattr(self, "years", 0) + 1
                self.vanilla_season()
            self.module["newDay"](LuaTable(hour=0, exact=self.hour, day=self.day, season=self.season))

    def vanilla_season(self):
        for f in self.felled:
            f["seasons"] -= 1
            if f["seasons"] == 0 and not self.is_up(f["kind"], f["index"]) and (f["kind"], f["index"]) not in self.forever \
                    and not any(math.dist(f["place"][:2], o) < 100 for o in self.obstacles):  # the game looks for obstacles itself
                self.move(f["kind"], f["index"], "tree", True)
                self.move(f["kind"], f["index"], "stump", False)
        for tree in self.planted:
            state = tree["instanceState"]
            if state["GrowthState"] == 1:
                state["seasonsTillGrowth"] -= 1
                if state["seasonsTillGrowth"] == 0:
                    state["GrowthState"] = 2

    def load(self):
        self.module["worldLoaded"]()
        return self

    def run(self, hours):
        for _ in range(int(hours * self.seconds_per_hour)):
            self.pass_time(1 / self.seconds_per_hour)
            for _ in range(5):
                self.module["tick"]()
        return self

    def owed(self):
        return self.saved["owed"]

    def errors(self):
        return [line for line in self.log if "ERROR" in line]


# ---------------------------------------------------- thinking
worth = lambda species, made, cutters: PLAN["worth"](species, made, cutters, 8)[0]  # noqa: E731
check("few logs: a tree stands for its own 2, 3 or 4", [worth(s, 16, 1) for s in ("Birch", "Pine", "Maple")] == [2, 3, 4])
check("118 logs a day: every tree stands for more, so 8 are enough", worth("Maple", 118, 1) * 8 >= 118)
for length in (1, 3, 7, 12, 30):
    late = []
    for day in range(1, length + 1):
        changes = PLAN["seasonsFor"](21, day, length)[0]
        late.append((length - day + 1) + (changes - 1) * length - 21)
    check(f"season of {length} days: the game's countdown never ends before 21 days, and at most one season later", min(late) >= 0 and max(late) < max(length, 10), late)
you = lambda x, y: LuaTable(X=x * 100, Y=y * 100)  # noqa: E731
safe = lambda p: PLAN["isSafe"](you(0, 0), you(-1, 0), p)[0]  # noqa: E731
check("a tree does not fall on you", not safe(you(8, 0)) and not safe(you(10, 5)) and not safe(you(1, 1)) and safe(you(-8, 0)) and safe(you(30, 0)) and safe(you(0, 12)))

# ---------------------------------------------------- watching one woodcutter
f = Forest().load().run(8.5)
trees = [x for x in f.felled if x["how"] == "axe"]
paid = sum(max(3, 2 + (x["kind"] - 1) // 5) for x in trees)
check("you watch: one woodcutter fells several trees in a day", 5 <= len(trees) <= 8, (len(trees), f.log[-5:]))
check("as many as the logs of 8.5 hours need, 20.4 of 24", 18 <= paid <= 25, paid)
check("no errors", not f.errors(), f.errors()[:3])
check("the trunks are cleared away, also from the records", not f.trunks and not [k for k in f.saved if k.startswith("trunk/")], len(f.trunks))
check("logs are carried home", f.carried >= len(trees) - 1)
check("never more than two people at once", f.most <= 2)
home = [x for x in trees if math.hypot(*x["place"][:2]) < 1000]
check("no tree right next to a building falls", not home, home)
f.run(3)
check("in the evening everybody is back", f.bodies == 0 and not [k for k in f.disk if k.startswith("body/")])
print("      F8 says:", f.module["summary"]()[0])

# --- not watching gives the same
far = Forest(you=(400, 0)).load().run(8.5)
check("far away: about the same number of trees, without anybody walking", abs(len(far.felled) - len(trees)) <= 2 and far.most == 0, (len(far.felled), len(trees)))
check("and they go without a falling trunk", {x["how"] for x in far.felled} == {"quiet"} and not far.trunks)
mid = Forest(you=(90, 0), made=40).load().run(9)
check("nothing disappears in front of your eyes", all(math.dist(x["place"][:2], (9000, 0)) / 100 > 90 for x in mid.felled if x["how"] == "quiet"), len(mid.felled))
busy = Forest(you=(400, 0), made=118, cutters=1).load().run(9)
check("118 logs a day: still at most 8 trees per woodcutter", 7 <= len(busy.felled) <= 8, len(busy.felled))
none = Forest(you=(400, 0), made=0).load().run(9)
check("no logs made, no tree felled", not none.felled)

# ---------------------------------------------------- protected trees
f = Forest(trees=400, you=(400, 0), made=80, cutters=2, extra_buildings=[("House_1", (2000, 2000)), ("House_2", (-5000, 0), "Neighbour", 5)]).load().run(9)
check("no tree falls near houses, and none near another village", f.felled and all(math.dist(x["place"][:2], (2000, 2000)) >= 2000 and math.dist(x["place"][:2], (-5000, 0)) >= 6000 for x in f.felled))
standing = [p for key, p in f.spots.items() if f.is_up(*key)]
check("some trees are always left around a felled one", all(sum(math.dist(x["place"][:2], p[:2]) < 1500 for p in standing) >= 1 for x in f.felled))
f = Forest(you=(400, 0), broken=["restricted"]).load().run(9)
check("quest places: the game says no, so nothing falls", not f.felled)
lonely = Forest(trees=2, you=(400, 0)).load().run(9)
check("two lonely trees stay", not lonely.felled)
check("a village without any forest causes no error", not Forest(trees=0, you=(400, 0)).load().run(4).errors())

# ---------------------------------------------------- things go wrong
f = Forest(broken=["fell"]).load().run(9)
check("felling does not work: you are told once, then everything is like before", not f.felled and sum("do not want to fall" in s for s in f.says) == 1 and f.bodies == 0, f.says)
f = Forest(broken=["quiet"], you=(400, 0)).load().run(9)
check("the quiet way does not work: the proven way, and no trunk is left", f.felled and {x["how"] for x in f.felled} == {"axe"} and not f.trunks, len(f.trunks))
f = Forest(); f.walk_blocked = True; f.load().run(6)
started, given_up = (sum(word in line for line in f.log) for word in (" goes to ", "no way to get there"))
check("no way to the tree: they give up every time and go back", not [x for x in f.felled if x["how"] == "axe"] and given_up > 3 and started - given_up == f.bodies <= 1, (started, given_up, f.bodies))
f = Forest(broken=["progress"], cutters=2).load().run(8)
check("if walking to the trees stopped the logs, nobody would go any more", any("cost you logs" in s for s in f.says) and f.bodies == 0, f.says)
check("and that is said once", sum("cost you logs" in s for s in f.says) == 1)
f = Forest(broken=["tool"]).load().run(4)
check("no axe, no felling", not f.felled)
f = Forest().load().run(0.9); start = len(f.felled); f.talking = True; f.run(1)
check("while you talk to them they wait", len(f.felled) <= start + 1)
f = Forest().load().run(1.2); took = f.most
f.you = (400, 0); f.run(0.1)
check("you walk away: they get their life back", took > 0 and f.bodies == 0)
f = Forest().load().run(1.2); f.module["stop"]()
check("switching off gives everybody back and leaves no trunk", f.bodies == 0 and not f.trunks)
f = Forest().load().run(1.2); f.people[0]["alive"] = False; f.run(1)
check("a woodcutter who disappears causes no error", not f.errors(), f.errors()[:2])
f = Forest(you=(400, 0)).load().run(2); before = len(f.felled); f.pass_time(16); f.run(0.3)
check("after a night you find only one day's worth of work, not more", len(f.felled) - before <= 8)

# ---------------------------------------------------- the game's own woodcutters
f = Forest(settings={"forestry_visible": 0}); kind, index = f.plant_wild(6, (1800, -1500, 50))
for dx in (300, 600, 900, 1200):
    f.plant_wild(6, (1800 + dx, -1500, 50))
f.load().run(1.2)
cutter, T = f.people[0], N["ST_FoliageTarget"]
f.felled.clear()
cutter["pos"] = (1700, -1500, 90)
cutter["FoliageTarget"] = LuaTable({T["FoliageType"]: f.components[kind, "tree"], T["ID"]: index})
cutter["GetCurrentMontage"] = lambda s: [obj("Montage")]
f.run(0.3)
check("a tree the game's woodcutter hits really falls", any((x["kind"], x["index"], x["how"]) == (kind, index, "axe") for x in f.felled), (f.felled, f.log[-4:]))
f.run(0.3)
check("and its trunk is cleared too", not f.trunks)

# ---------------------------------------------------- growing back
Forest.seconds_per_hour = 15
for length in (3, 30):
    f = Forest(you=(400, 0), made=12, days=length).load().run(10)
    first = [(x["kind"], x["index"], x["day"]) for x in f.felled]
    f.made = 0
    f.module["newDay"](LuaTable(hour=0, exact=f.hour, day=f.day, season=f.season))
    f.run(24 * 19)
    early = [x for x in first if f.is_up(x[0], x[1])]
    f.run(24 * 4)
    back = [x for x in first if f.is_up(x[0], x[1]) and not f.is_up(x[0], x[1], "stump")]
    check(f"seasons of {length} days: felled trees are back after 21 days, not before, and the stump is gone", first and not early and len(back) == len(first), (len(first), len(early), len(back), f.log[-3:]))
    check("and their records are gone", not [k for k in f.saved if k.startswith("cut/")])
f = Forest(you=(400, 0), made=12, days=3, broken=["up"]).load().run(10); first = [(x["kind"], x["index"]) for x in f.felled]; f.made = 0; f.run(24 * 26)
check("our way to bring them back does not work: the game's own countdown does", first and all(f.is_up(*x) for x in first), sum(f.is_up(*x) for x in first))
f = Forest(you=(400, 0), made=12).load().run(10)
stumps = [x for x in f.felled if f.is_up(x["kind"], x["index"], "stump")]
check("no stumps lie around", f.felled and not stumps, len(stumps))
gone, other = f.felled[0], f.felled[1]
f.buildings.append(f.building("House", (gone["place"][0] + 150, gone["place"][1]), "NewHouse")); f.made = 0; f.run(24 * 23)
check("you built a house there: that tree is gone for good", not f.is_up(gone["kind"], gone["index"]) and f"gone/{gone['kind']}/{gone['index']}" in f.saved and (gone["kind"], gone["index"]) in f.forever, f.log[-4:])
check("the others come back as usual", f.is_up(other["kind"], other["index"]))
f.move(gone["kind"], gone["index"], "tree", True); f.run(26)
check("the game brings it back inside the house anyway: it is taken away again", not f.is_up(gone["kind"], gone["index"]))
f = Forest(you=(400, 0), made=12).load().run(10); cart = f.felled[0]; f.obstacles.append(cart["place"][:2]); f.made = 0; f.run(24 * 23)
check("something else stands there: the tree waits", not f.is_up(cart["kind"], cart["index"]) and any("no room for" in x for x in f.log))
f.obstacles.clear(); f.run(26)
check("and comes back when it is gone", f.is_up(cart["kind"], cart["index"]))
f = Forest(you=(400, 0), made=12, broken=["room"]).load().run(10); first = [(x["kind"], x["index"]) for x in f.felled]; f.made = 0; f.run(24 * 23)
check("the game's room check always says no: it is not believed, trees still come back", first and all(f.is_up(*x) for x in first), sum(f.is_up(*x) for x in first))
f = Forest(you=(400, 0), made=12).load().run(10)
for key in [k for k in f.saved if k.startswith("cut/")]:
    f.saved[key] = ",".join(f.saved[key].split(",")[:3])
first = [(x["kind"], x["index"]) for x in f.felled]; f.made = 0; f.module = f.boot(); f.load().run(24 * 23)
check("a save from the first day, without the new details, works too", first and all(f.is_up(*x) for x in first) and not f.errors(), f.errors()[:2])

# ---------------------------------------------------- planting
Forest.seconds_per_hour = 155
f = Forest(made=12, extra_buildings=[("House_1", (2000, -2000))]).load().run(8.8)
for _ in range(3):
    f.pass_time(14.2); f.run(9.8)
check("young trees are planted", len(f.planted) >= 3, (len(f.planted), f.saved["young"], f.log[-5:]))
wild = [p for p in f.spots.values()]
places = [t["pos"] for t in f.planted]
check("with room around them", all(min(math.dist(p[:2], w[:2]) for w in wild) >= 340 for p in places) and all(math.dist(a[:2], b[:2]) >= 340 for i, a in enumerate(places) for b in places[:i]))
check("but close to older trees", all(min(math.dist(p[:2], w[:2]) for w in wild) <= 1210 for p in places))
check("not near houses, not in the field, not on your road or the old road", all(
    math.dist(p[:2], (2000, -2000)) >= 1750 and not (1600 < p[0] < 3400 and 1100 < p[1] < 3900 and abs(p[0] - 2500) < 990 and abs(p[1] - 2500) < 1490)
    and not (abs(p[0]) < 3000 and abs(p[1] - 500) < 395) and abs(p[1] + 2000) >= 495 for p in places), places)
check("standing on the measured ground", all(p[2] == 12 for p in places), places)
check("made visible with the proven calls", all(t["calls"][0] == "UpdateInstanceMeshOnGrownChange" and len(t["calls"]) == 4 for t in f.planted))
check("the right kinds", {t["name"] for t in f.planted} <= {"BirchTreeD", "SpruceTreeC", "MapleTreeD", "MapleTreeE"})
kinds = {"Birch": 0, "Pine": 0, "Maple": 0}
pines = to_lua([dict(place=dict(X=i * 700, Y=j * 700, Z=0), species="Pine" if i < 6 else "Birch", index=i * 10 + j, kind=6) for i in range(12) for j in range(10)])
seed, tree_map = LuaTable(seed=7), PLAN["newMap"](pines)[0]
spots = [PLAN["plantSpot"](pines, tree_map, LuaTable(), LuaTable(X=0, Y=0, Z=0), 25, seed)[0] for _ in range(40)]
check("species fit the surroundings: in the pine wood only pines", {s["species"] for s in spots if s} == {"Pine"}, {s["species"] for s in spots if s})
first = f.planted[0]
state = f.saved
f2_day = f.total_day()
f.you, f.made = (400, 0), 0
Forest.seconds_per_hour = 15
f.run(24 * 24)
check("after 21 days they are full trees", all(t["instanceState"]["GrowthState"] == 2 for t in f.planted if f.total_day() - t["day"] >= 23))
f.planted.remove(first); f.run(6)
check("a young tree you took away is forgotten", len([k for k in f.saved if k.startswith("young/")]) == len(f.planted), (len(f.planted), f.saved.keys()))
long = Forest(you=(400, 0), made=12, days=30).load().run(1); long.saved["young"] = 3; long.you = (0, 0); Forest.seconds_per_hour = 155; long.made = 0; long.saved["made"] = 0; long.saved["owed"] = 0; long.run(6)
grown_from = len(long.planted)
Forest.seconds_per_hour = 15; long.you = (400, 0); long.run(24 * 22)
check("with long seasons too, long before the game would do it", grown_from and all(t["instanceState"]["GrowthState"] == 2 for t in long.planted), [t["instanceState"] for t in long.planted])
Forest.seconds_per_hour = 155
full = Forest(made=0, settings={"forestry_planted_max": 1}); full.saved["young"] = 5; full.load().run(6)
check("never more planted trees than allowed", len(full.planted) == 1, len(full.planted))

# ---------------------------------------------------- saves
f = Forest(); f.load().run(1.5)
f.trunks.clear() if not f.trunks else None
cut = f.felled[-1]
trunk_key = [k for k in f.saved if k.startswith("trunk/")]
f.saved = LuaTable((k, float(v) if isinstance(v, float) else v) for k, v in f.saved.items())
if not trunk_key:
    f.saved[f"trunk/{int(cut['place'][0])}/{int(cut['place'][1])}"] = cut["kind"]
    f.trunks.append(obj(PLAN["KINDS"][cut["kind"]]["tree"].replace("Resource", "Spawned"), pos=(cut["place"][0] + 200, cut["place"][1], 0), K2_DestroyActor=lambda s: f.trunks.remove(s) or []))
f.bodies = 0; f.you = (400, 0); f.module = f.boot(); f.load().run(1)
check("saved with a trunk on the ground: it is cleared after loading", not f.trunks and not [k for k in f.saved if k.startswith("trunk/")], f.saved)
old = Forest(you=(400, 0), made=12).load().run(3)
assert old.felled
for x in old.felled:
    old.move(x["kind"], x["index"], "tree", True); old.move(x["kind"], x["index"], "stump", False)
old.saved = LuaTable(); old.felled.clear(); old.load().run(3)
check("loading an older save starts from that save", old.felled and len([k for k in old.saved if k.startswith("cut/")]) == len(old.felled) and not old.errors(), old.errors())
f = Forest().load().run(1.2); held = [k for k in f.disk if k.startswith("body/")]
f.bodies = 0; f.module = f.boot(); f.load().run(0.6)
check("after reloading the mod a borrowed woodcutter is woken up", not held or "woke" in f.says, (held, f.says))

# ---------------------------------------------------- big village
begin = time.time()
big = Forest(trees=900, cutters=20, made=500, you=(400, 0)).load().run(9)
check("20 woodcutters: 500 logs, at most 160 trees, no errors", 60 <= len(big.felled) <= 160 and not big.errors(), (len(big.felled), big.errors()[:2]))
print(f"      big village: {len(big.felled)} trees, {time.time() - begin:.0f} s; all tests {time.time() - started:.0f} s")
sys.exit(failures > 0)
