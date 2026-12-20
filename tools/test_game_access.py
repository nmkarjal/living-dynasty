"""Runs sites.lua and actors.lua against pretend game objects. Run: python -I tools/test_game_access.py"""
import math
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from mini_lua import LuaError, LuaTable, load, to_lua  # noqa: E402

SCRIPTS = os.path.join(ROOT, "mods", "LivingVillage", "Scripts")
N = load(os.path.join(SCRIPTS, "names.lua"))
failures, errors, logs = 0, [], []


def check(name, ok, detail=""):
    global failures
    failures += not ok
    print(("ok    " if ok else "FAIL  ") + name + ("" if ok else f"   {detail}"))


class Obj(LuaTable):
    """A game object. Reading something it does not have is an error here, so typing mistakes show up."""

    __hash__ = object.__hash__

    def __eq__(self, other):
        return self is other

    def get(self, key, default=None):
        if key not in self:
            raise LuaError(f"{self['_class']} has no {key!r}")
        return self[key]


def obj(cls, **fields):
    o = Obj()
    o.update(_class=cls, **fields)
    return o


def text(value):
    return LuaTable(ToString=lambda self: [value])


def attempt(fn, label=None):
    try:
        return [(fn() or [None])[0]]
    except LuaError as error:
        if label:
            errors.append(f"{label}: {error}")
        return [None]


def vector(x, y, z=0):
    return LuaTable(X=x, Y=y, Z=z)


def put(target, x, y, z=0):
    target.update(X=x, Y=y, Z=z)


stock, storage_works = {}, [True]


def take(item, count):
    if not storage_works[0]:
        return [0]
    stock[item] -= count
    return [count]


buildings = []
timers = []
core = {"try": attempt, "isValid": lambda o: [isinstance(o, Obj) and o.setdefault("alive", True)], "className": lambda o: [o["_class"] if isinstance(o, Obj) else "None"],
        "list": lambda a, f=None: [to_lua_list(a, f)], "log": lambda t: logs.append(t) or [], "after": lambda ms, label, fn: timers.append((label, fn)) or []}
world = {"place": lambda o: [vector(*o["pos"])], "metres": lambda a, b: [math.dist((a["X"], a["Y"], a["Z"]), (b["X"], b["Y"], b["Z"])) / 100], "metersToPlayer": lambda o: [20],
         "stock": lambda i: [stock.get(i, 0)], "takeFromStorage": take, "buildings": lambda thorough=None: [to_lua_list(buildings)], "buildingId": lambda b: [b["id"]],
         "buildingName": lambda b: [b["_class"].replace("BP_Building_", "").replace("_C", "")], "storageBuildings": lambda k: [to_lua_list([LuaTable(building=b) for b in storages])]}


def to_lua_list(values, convert=None):
    result = LuaTable()
    for index, value in enumerate(values, 1):
        result[index] = convert(value)[0] if convert else value
    return result


def part(cls, needs, x, y, size=(200, 10)):
    def bounds(self, _, origin, extent, __):
        put(origin, x, y, 150); put(extent, size[0], size[1], 150)
        return []

    def construct(self, loading, upgrade):
        assert loading is False and upgrade is False
        self["Constructed"] = True
        return []

    resource = N["ST_ItemResource"]
    return obj(cls, Constructed=False, GetActorBounds=bounds, ConstructedModule=construct,
               BuildingRequiredResources=[LuaTable({resource["Item"]: LuaTable(RowName=text(i)), resource["Count"]: n}) for i, n in needs.items()])


def house(name="BP_Building_House_1_C", id="Player_House_00001102124351", at=(0, 0)):
    x, y = at
    walls = [part("BP_BuildModule_House_Stone_Wall_A_C", dict(Log=1, Rock=8), x + dx, y + dy) for dx, dy in ((400, 200), (-400, 200), (400, -200), (-400, -200), (0, 200))]
    walls.append(part("BP_BuildModule_House_Stone_Wall_A_Roof_A_C", dict(Log=1, Rock=4), x, y - 200))
    roof = part("BP_BuildModule_House_WoodenTile_Roof_B_C", dict(Log=1, Plank=12), x, y, (400, 400))
    return obj(name, id=id, pos=(x, y, 0), BuildingConstructed=False, Ghost=False, CheckIfBuildingIsConstructed=lambda self, load: [],
               BuildingBaseModule=part("BP_BuildModule_House1_Base_A_High_C", dict(Log=8), x, y, (400, 200)), BuildingFrameModule=part("BP_BuildModule_House1_Frame_A_C", dict(Log=8), x, y, (400, 200)),
               BuildingModules=walls + [roof])


# ------------------------------------------------------------ sites.lua
def entrances(*doors):
    return lambda self, out: out.update(enumerate((vector(*d) for d in doors), 1)) or []


storages = [obj("BP_Building_ResourceStorage_C", pos=(6000, 0, 0), GetEntrances=entrances((5600, 100, 0))), obj("BP_Building_ResourceStorage_C", pos=(9000, 0, 0), GetEntrances=entrances((10, 20, 0)))]
modules = {"core": LuaTable(core), "world": LuaTable(world), "names": N}
S = load(os.path.join(SCRIPTS, "sites.lua"), modules)
new, old, done, trader = house(), house("BP_Building_ResourceStorage_C", "Player_ResourceStorage_00001001155224"), house(id="Player_House_00001001000000"), house(id="")
done["BuildingConstructed"] = True
buildings[:] = [new, old, done, trader]
found = S["unfinished"]()[0]
check("unfinished buildings, oldest first", [f["id"] for f in found.values()] == [old["id"], new["id"]], found)
check("readable names", [f["title"] for f in found.values()] == ["Resource Storage", "House"], [f["title"] for f in found.values()])
parts = S["parts"](new)[0]
check("9 parts in the right stages", [p["stage"] for p in parts.values()] == [1, 2, 3, 3, 3, 3, 3, 3, 4], [p["stage"] for p in parts.values()])
check("with what they need", {n["item"]: n["count"] for n in parts[3]["needs"].values()} == dict(Log=1, Rock=8), parts[3])
places = S["storages"]()[0]
check("storage entrance is used, a strange one is ignored", (places[1]["X"], places[2]["X"]) == (5600, 9000), places)
check("closest storage", S["closest"](places, vector(0, 0))[0]["X"] == 5600)
site = LuaTable(place=vector(0, 0), storage=places[1])
for p in parts.values():
    spot, target = S["spot"](site, parts, p)
    outside = abs(spot["X"]) > 400 or abs(spot["Y"]) > 200
    check(f"part {p['index']}: you stand outside, about 1.3 m from a wall", outside and abs(math.dist((spot["X"], spot["Y"]), (target["X"], target["Y"])) - 130) < 1, (spot, target))
small = LuaTable({1: parts[1]})
spot, _ = S["spot"](site, small, parts[1])
check("a building without walls: stand beside it on the side of the storage", spot["X"] > 400, spot)
stock.update(Log=10, Rock=3)
check("not enough material: nothing is built or taken", S["finishPart"](parts[3])[0] == "missing" and stock == dict(Log=10, Rock=3))
stock.update(Rock=20)
check("enough: paid and built", S["finishPart"](parts[3])[0] == "built" and stock == dict(Log=9, Rock=12), stock)
check("twice does not cost twice", S["finishPart"](parts[3])[0] == "already built" and stock == dict(Log=9, Rock=12))
storage_works[0] = False
check("storage can't be emptied: no free wall", S["finishPart"](parts[4])[0] == "failed" and not parts[4]["actor"]["Constructed"])

# ------------------------------------------------------------ the game's own lists in world.lua
BL, BC, CL = N["ST_BuildingList"], N["ST_BuildingCategory"], N["ST_CharacterList"]
mine = [obj("BP_Building_House_C", Ownership=0, n=i) for i in range(5)]
others = [obj("BP_Building_House_C", Ownership=3) for _ in range(7)]
people = [obj("BP_NPC_C", Ownership=0) for _ in range(9)] + [obj("BP_NPC_C", Ownership=2) for _ in range(30)]
searches = []
data = obj("BP_DataManager_C", ListOfBuildings=[LuaTable({BL["Ownership"]: 3, BL["Categories"]: [LuaTable({BC["ListOfBuildings"]: others})]}),
                                               LuaTable({BL["Ownership"]: 0, BL["Categories"]: [LuaTable({BC["ListOfBuildings"]: mine[:2]}), LuaTable({BC["ListOfBuildings"]: mine[2:]})]})],
           ListOfNPC=[LuaTable({CL["Ownership"]: 0, CL["ListOfNPC"]: people[:9]}), LuaTable({CL["Ownership"]: 2, CL["ListOfNPC"]: people[9:]})])
everything = {"BP_MasterBuilding_C": mine + others, "BP_NPC_C": people}
core2 = LuaTable(core, first=lambda c: [data], all=lambda c: searches.append(c) or [to_lua_list(everything[c])])
W = load(os.path.join(SCRIPTS, "world.lua"), {"core": core2, "names": N})
check("first time: searched and compared", W["buildings"]()[0].length() == 5 and len(searches) == 1)
check("after that: the game's list, no search", [W["buildings"]()[0].length() for _ in range(9)] == [5] * 9 and len(searches) == 1, searches)
check("same for the people, other villages don't count", [W["population"]()[0] for _ in range(3)] == [9] * 3 and len(searches) == 2, searches)
everything["BP_MasterBuilding_C"] = everything["BP_MasterBuilding_C"] + [obj("BP_Building_House_C", Ownership=0)]
check("a building missing on the list is still found", W["buildings"](True)[0].length() == 6)
check("and the list is not trusted any more", W["buildings"]()[0].length() == 6)

kept = dict(core)
def shop(name, **more):
    return obj(f"BP_Building_{name}_C", GetChestLimit=lambda s, out: put_limit(out, 4000), **more)


def put_limit(out, value):
    out["Limit"] = value
    return []


SW = load(os.path.join(SCRIPTS, "world.lua"), {"core": LuaTable(core), "names": N})
SW["buildings"] = lambda thorough=None: [to_lua([shop("ResourceStorage", BuildingConstructed=True), shop("ResourceStorage", BuildingConstructed=False), shop("ResourceStorage")])]
SW["buildingId"] = lambda b: ["x"]
SW["buildingName"] = lambda b: [b["_class"].replace("BP_Building_", "").replace("_C", "")]
check("a storage that is still being built is not a storage", len(SW["storageBuildings"]("resource")[0]) == 2, len(SW["storageBuildings"]("resource")[0]))
calls = []
control = obj("PC_Player_C", Pawn=character if "character" in globals() else obj("BP_PlayerCharacter_C", GetFName=lambda self: [text("P")]),
              Server_UpdateProductionActiveSeasons=lambda s, b, i, on: calls.append(("on", i, [on[k] for k in range(1, 5)])) or [],
              Server_UpdateProductionPower=lambda s, b, i, p: calls.append(("power", i, [p[k] for k in range(1, 5)])) or [],
              Server_IncreaseSeasonalProductionPowerInBuilding=lambda s, *a: [], Server_DecreaseSeasonalProductionPowerInBuilding=lambda s, *a: [])
PW = load(os.path.join(SCRIPTS, "world.lua"), {"core": LuaTable(core, first=lambda c: [control]), "names": N})
ON, OFF = [True] * 4, [False] * 4
made = to_lua([dict(key="Log", power=[100] * 4, active=ON, base=[0.9] * 4), dict(key="Plank", power=[0] * 4, active=OFF, base=[0.56] * 4), dict(key="Berry", power=[0] * 4, active=OFF, base=[0, 4.5, 0, 0])])
work = obj("BP_Building_Woodshed_C", SeasonalProductionPower=[100] * 4)
PW["setPower"](work, made, to_lua({1: [30] * 4, 2: [70] * 4, 3: [0, 10, 0, 0]}))
check("planks nobody ever made are switched on before they get work", calls.index(("on", 1, ON)) < calls.index(("power", 1, [70] * 4)), calls)
check("berries only in the season they grow in", ("on", 2, [False, True, False, False]) in calls, calls)
check("logs were on already, nothing to do", not [c for c in calls if c[0] == "on" and c[1] == 0])

shed, home = obj("BP_Building_Woodshed_C"), obj("BP_Building_House_2_C")
for when, building in (("at work", shed), ("in the evening, when the game puts the house there", home)):
    npc = obj("BP_NPC_C", Building=building, BP_RelationsComponent=obj("Relations", WorkPlaceReference=shed))
    check("the workplace is known " + when, W["workplace"](npc)[0] is shed)
npc = obj("BP_NPC_C", Building=home, BP_RelationsComponent=obj("Relations", WorkPlaceReference=None))
check("a house is not a workplace", W["workplace"](npc)[0] is None)
npc = obj("BP_NPC_C", Building=shed, BP_RelationsComponent=obj("Relations", WorkPlaceReference=None))
check("without the first answer the second one counts", W["workplace"](npc)[0] is shed)

character = obj("BP_PlayerCharacter_C", GetFName=lambda self: [text("BP_PlayerCharacter_C_5")])
horse = obj("BP_Horse_C")
controller = obj("PC_Player_C", Pawn=horse)
core3 = LuaTable(core, first=lambda c: [controller if c == "PC_Player_C" else character])
W = load(os.path.join(SCRIPTS, "world.lua"), {"core": core3, "names": N})
check("main menu or loading: no player", W["player"]()[0] is None)
controller["Pawn"] = character
check("on foot: the player", W["player"]()[0] is character)
controller["Pawn"] = horse
check("on a horse: still the same player", W["player"]()[0] is character)
character = obj("BP_PlayerCharacter_C", GetFName=lambda self: [text("BP_PlayerCharacter_C_4")])
check("another save is loading: not the old player", W["player"]()[0] is None)

# ------------------------------------------------------------ actors.lua
assets, loaded = {}, []
SWING = "/Game/GFX/Characters/Male/Mature/Animations/BuildingHammer/TP/AM_Building_Hammer_2_TP.AM_Building_Hammer_2_TP"  # there is none for women
swing = obj("AnimMontage", GetFName=lambda self: [text("AM_Building_Hammer_2_TP")], GetFullName=lambda self: ["AnimMontage " + SWING])
assets[SWING] = swing
looped = []


def find_object(path):
    return [assets.get(path)]


def load_asset(path):
    loaded.append(path)
    if "AM_Building_Hammer" in path:
        if path == SWING:
            assets[path] = swing
    elif "Hammer" in path and "Montage" not in path:
        assets[path] = obj("Class", path=path)
    elif "/S_" in path:
        size = (30, 160, 30) if "S_Log" in path else (20, 25, 20)
        assets[path] = obj("StaticMesh", path=path, GetBoundingBox=lambda self: [LuaTable(Min=vector(0, 0), Max=vector(*size))])
    return []


def project(self, owner, point, out, nav, filter_class, extent):
    put(out, point["X"], point["Y"], 5)
    return [True]


assets["/Script/NavigationSystem.Default__NavigationSystemV1"] = obj("Nav", K2_ProjectPointToNavigation=project)
assets["/Script/Engine.StaticMeshComponent"] = obj("Class")


def villager(female=False, loops=True):
    npc, hits = None, LuaTable()

    def move(self, hop, *rest):
        npc["goal"] = (hop["X"], hop["Y"], 0)
        return [2]

    def spawn(self, cls, where, capacity, hp, owner, update, attach):
        E, A, M = N["ST_MontagesSettingsEnum"], N["ST_MontagesSettingsArray"], N["ST_MontagesSettings"]

        def wrap(value):
            return LuaTable(get=lambda self: [value])

        def each(value, key=None):
            return LuaTable(ForEach=lambda self, fn: fn(key, wrap(value)) and [] or [])

        swings = each(LuaTable({E["MontageSettings"]: each(LuaTable({A["MontageSettings"]: each(LuaTable({M["Montage"]: swing}))}))}), wrap(text("Build")))
        self["HeldItem"] = obj("BP_HoldableItem_WoodenBuildingHammer_C", MontagesSettings_ByName_TP=swings, MontagesSettings_ByName_Female_TP=swings)
        return []

    def add(self, cls, manual, where, deferred):
        component = obj("StaticMeshComponent", SetMobility=lambda s, v: [], SetCollisionEnabled=lambda s, v: [], SetStaticMesh=lambda s, m: s.update(mesh=m) or [],
                        K2_AttachToComponent=lambda s, *a: [], K2_SetRelativeTransform=lambda s, *a: [], K2_DestroyComponent=lambda s, owner: npc["parts"].remove(s) or [])
        npc["parts"].append(component)
        return [component]

    def set_brain(value):
        return lambda self, *a: self.update(running=value) or []

    brain = obj("Brain", running=True, StopLogic=set_brain(False), RestartLogic=set_brain(True), IsRunning=lambda self: [self["running"]])
    ai = obj("AIC_NPC_C", BrainComponent=brain, MoveToLocation=move, StopMovement=lambda self: npc.update(goal=None) or [], K2_SetFocalPoint=lambda self, p: npc.update(focus=(p["X"], p["Y"])) or [], K2_ClearFocus=lambda self: npc.update(focus=None) or [])
    npc = obj("BP_NPC_C", pos=(0, 0, 0), goal=None, parts=[], Controller=ai, Sitting=False, HeldItem=obj("BP_AnimHoldable_Broom_C"), Sleeping=False, montage=None, yaw=None, talking=False, MeshesRowName=text("Female_01" if female else "Male_01"),
              ID=text("NPC_1"), AI_SetAnimationState=lambda self, *a: [], GetCurrentMontage=lambda self: [self["montage"]], StopAnimMontage=lambda self, m: self.update(montage=None) or [],
              PlayAnimMontage=lambda self, m, rate, section: self.update(montage=m) or [2.0], DestroyHeldItem_Server=lambda self: self.update(HeldItem=obj("BP_HoldableItem_Hands_Main_C")) or [], SpawnHeldItem_Server=spawn,
              GetIsInDialogue_BPI=lambda self, out: out.update(IsInDialogue=self["talking"]) or [], AddComponentByClass=add, K2_GetRootComponent=lambda self: [obj("Capsule")], K2_GetComponentsByClass=lambda self, cls: [to_lua_list(self["parts"])],
              K2_SetActorRotation=lambda self, r, t: self.update(yaw=r["Yaw"]) or [], K2_GetActorRotation=lambda self: [LuaTable(Yaw=self["yaw"] or 0)], K2_TeleportTo=lambda self, at, r: self.update(pos=(at["X"], at["Y"], 0), goal=None) or [True])
    animation = obj("Animation", Montage_GetCurrentSection=lambda s, m: [text("Default")], Montage_SetNextSection=lambda s, a, b, m: looped.append((a, b)) or [])
    npc["Mesh"] = obj("Mesh", GetAnimInstance=lambda s: [animation])
    return npc


def live(npc, speed=140):
    if npc["goal"]:
        x, y, _ = npc["pos"]
        dx, dy = npc["goal"][0] - x, npc["goal"][1] - y
        far = math.hypot(dx, dy) or 1
        step = min(far, speed)
        npc["pos"] = (x + dx / far * step, y + dy / far * step, 0)


def fire(label):
    """Lets the waiting timers with this name go off."""
    for entry in [x for x in timers if x[0] == label]:
        timers.remove(entry); entry[1]()


A = load(os.path.join(SCRIPTS, "actors.lua"), modules, {"StaticFindObject": find_object, "LoadAsset": load_asset, "FName": lambda t: [t]})
npc = villager(); npc["Sitting"] = True
check("somebody who sits is left alone until they get up", A["canTake"](npc)[0] is False)
for female in (False, True):
    who, npc = "woman" if female else "man", villager(female)
    check(f"{who}: can be taken", A["canTake"](npc)[0] is True)
    body = A["take"](npc, "Test")[0]
    check(f"{who}: routine stopped, broom gone", not npc["Controller"]["BrainComponent"]["running"] and npc["HeldItem"]["_class"] == "BP_HoldableItem_Hands_Main_C" and body["sex"] == ("Female" if female else "Male"))
    goal, seconds = vector(9000, 3000), 0
    while not A["walk"](body, goal)[0] and seconds < 300:
        live(npc); seconds += 1
    check(f"{who}: walks 95 m in pieces and arrives", 60 <= seconds <= 80 and math.dist(npc["pos"][:2], (9000, 3000)) <= 200, (seconds, npc["pos"]))
    A["pickUp"](body, "Log")
    check(f"{who}: carries three logs", len(npc["parts"]) == 3 and all("S_Log" in c["mesh"]["path"] for c in npc["parts"]))
    A["pickUp"](body, "Rock")
    check(f"{who}: or one stone, never both", len(npc["parts"]) == 1)
    A["putDown"](body)
    check(f"{who}: and puts it down", not npc["parts"])
    plays = []
    npc["PlayAnimMontage"] = lambda self, m, rate, section: plays.append(self["HeldItem"]) or self.update(montage=m) or [2.0]
    A["hammer"](body, vector(9000, 3200)); fire("take the hammer"); A["hammer"](body, vector(9000, 3200))
    check(f"{who}: hammer in hand, swinging, facing the wall", npc["HeldItem"]["_class"].endswith("Hammer_C") and npc["montage"] is swing and 60 < npc["yaw"] < 120, npc["yaw"])
    check(f"{who}: the swing is followed by itself and started once", looped and len(plays) == 1, (looped, len(plays)))
    npc["yaw"] = -100
    A["hammer"](body, vector(9000, 3200))
    check(f"{who}: the game turns them away: they turn back to the wall and keep looking at it", 60 < npc["yaw"] < 120 and npc["focus"] == (9000, 3200), (npc["yaw"], npc["focus"]))
    fire("does it repeat")
    npc["montage"] = obj("AnimMontage", GetFName=lambda self: [text("AM_Bump_BL_NPC")])
    A["hammer"](body, vector(9000, 3200))
    check(f"{who}: somebody bumps into them: the swing starts again", npc["montage"] is swing and len(plays) == 2)
    assets.pop(SWING); npc["montage"] = None
    A["hammer"](body, vector(9000, 3200))
    check(f"{who}: the game has cleared the swing from memory: it is loaded again", npc["montage"] is swing and len(plays) == 3)
    assets[SWING] = swing
    A["giveBack"](body)
    fire("next swing")
    check(f"{who}: given back, so no more swinging", npc["montage"] is None and npc["focus"] is None)
    check(f"{who}: given back with empty hands", npc["Controller"]["BrainComponent"]["running"] and npc["HeldItem"]["_class"] == "BP_HoldableItem_Hands_Main_C" and npc["montage"] is None and not npc["parts"])
for label, fn in timers:
    attempt(fn, label)
A2 = load(os.path.join(SCRIPTS, "actors.lua"), modules, {"StaticFindObject": find_object, "LoadAsset": load_asset, "FName": lambda t: [t]})
timers.clear()
npc = villager(); body = A2["take"](npc, "Old way")[0]
A2["hammer"](body, vector(900, 0)); A2["hammer"](body, vector(900, 0)); npc["montage"] = None; fire("does it repeat")
A2["hammer"](body, vector(900, 0)); chain = [x for x in timers if x[0] == "next swing"]; fire("next swing")
check("the game doesn't repeat moves: the next one starts early, in one chain", len(chain) == 1 and len([x for x in timers if x[0] == "next swing"]) == 1 and npc["montage"] is swing, len(chain))
A2["stopHammering"](body); fire("next swing")
check("and that stops too", npc["montage"] is None and not [x for x in timers if x[0] == "next swing"])
timers.clear()
npc = villager(); body = A["take"](npc, "Stuck")[0]
tries = 0
while not body.get("blocked") and tries < 60:
    A["walk"](body, vector(5000, 0)); tries += 1
check("somebody who can't move is noticed within 20 seconds", tries <= 20, tries)
A["jump"](body, vector(5000, 0))
check("and can be moved", A["walk"](body, vector(5000, 0))[0] is True and not body.get("blocked"))
npc["talking"] = True
check("talking to you: busy, and can't be taken", A["isBusy"](body)[0] is True and A["canTake"](npc)[0] is False)
npc["talking"], npc["Sleeping"] = False, True
check("asleep: can't be taken", A["canTake"](npc)[0] is False)
npc["Controller"]["BrainComponent"]["running"] = False
for name in ("S_Log", "S_Hat"):
    mesh = obj("StaticMesh", GetFName=lambda self, name=name: [text(name)])
    npc["parts"].append(obj("StaticMeshComponent", name=name, StaticMesh=mesh, K2_DestroyComponent=lambda s, owner: npc["parts"].remove(s) or []))
A["wakeUp"](npc)
check("after Ctrl+R a forgotten log is taken off the shoulder, the hat stays", [p["name"] for p in npc["parts"]] == ["S_Hat"], [p["name"] for p in npc["parts"]])
check("waking up restarts the routine", npc["Controller"]["BrainComponent"]["running"])
npc["alive"] = False
check("gone after loading: not usable", A["isUsable"](body)[0] is False)
A["giveBack"](body)
check("no hidden errors on the way", not errors, errors)
print("      log sample:", *logs[:7], sep="\n        ")
sys.exit(failures > 0)
