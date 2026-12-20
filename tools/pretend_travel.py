"""Pretend villages with people who can be moved, walk, rest, talk and put things on the ground, plus a market stall, for test_merchants.py
and test_visitors.py. The real travel, market, actors and neighbours files run on top."""
import math
import os
import random
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE) if os.path.basename(HERE) == "tools" else os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from mini_lua import LuaTable, library, load, to_lua  # noqa: E402
from pretend_goods import GAME, Inventory, N, Services, game_list, text  # noqa: E402
from pretend_goods import script as live_script  # noqa: E402

PLACES = {5: (203, -762), 6: (484, -418), 7: (403, -191), 8: (30, 40)}  # village 8 is next door and nobody should come from there
longest = [0.0]


def script(name):
    """The copy next to this file if there is one, otherwise the installed one."""
    here = os.path.join(HERE, name + ".lua")
    return here if os.path.exists(here) else live_script(name)


def vector(x, y, z=0.0):
    return LuaTable(X=float(x), Y=float(y), Z=float(z))


def turned(degrees):
    return LuaTable(X=0.0, Y=0.0, Z=math.sin(math.radians(degrees) / 2), W=math.cos(math.radians(degrees) / 2))


class Person(LuaTable):
    __hash__ = object.__hash__

    def __eq__(self, other):
        return self is other


class Valley(Services):
    """Metres outside, centimetres inside the modules, like the game. The world runs in seconds. The stall stands at 0 0 and is turned by 90
    degrees: its long side goes from west to east, customers stand north of it (y above 0)."""

    MODULES = ()

    def __init__(self, config, stores=None, save=None, seed=1, stall=True, holder=True, sold=True):
        super().__init__(config, stores)
        self.save = save if save is not None else {}
        self.rng, self.hour, self.day, self.season, self.player = random.Random(seed), 6.0, 1, 0, [10.0, 20.0]
        self.wakes, self.can_walk, self.teleports, self.flat, self.refuses_home, self.others, self.steals = True, True, True, True, False, 0, 0
        self.blocked, self.sold = [], sold  # blocked = circles (x, y, radius) at the height of the chest
        self.npcs, self.yours, groups = {}, [], []
        for owner, (x, y) in PLACES.items():
            people = [self.person(owner, n, x + 12 * n, y) for n in range(6)]
            groups.append(LuaTable({N["ST_CharacterList"]["Ownership"]: owner, N["ST_CharacterList"]["ListOfNPC"]: game_list(people)}))
        self.firsts["BP_DataManager_C"] = LuaTable(valid=True, ListOfNPC=game_list(groups))
        self.yours = [self.person(0, n, -15 + 3 * n, -8) for n in range(3)]
        self.yours[0]["Job"] = LuaTable(valid=True)
        self.house = LuaTable(valid=True, x=-20.0, y=0.0, name="House_1", BuildingConstructed=True)
        self.fire = LuaTable(valid=True, x=5.0, y=5.0, Ownership=0)
        self.keeper = self.person(0, 9, 0.0, -0.5)
        self.keeper["yaw"] = 80.0
        self.stall = self.build_stall(stall, holder)
        self.boot()

    def build_stall(self, constructed, holder):
        def slot(_self, index, found, where, first):
            where.update(Rotation=turned(95.0 if index else 85.0), Translation=vector(0, -50, 50))
            found["Success"] = True
            return []
        box = LuaTable(GetScaledBoxExtent=lambda s: [vector(150, 250, 150)], K2_GetComponentLocation=lambda s: [vector(0, 0, 150)], K2_GetComponentRotation=lambda s: [LuaTable(Yaw=90.0)])
        return LuaTable(valid=True, x=0.0, y=0.0, name="MarketStall", BuildingConstructed=constructed, InteriorVolume=box, WorkSlots=LuaTable({1: 1, 2: 1}), GetWorkSlotWorldTransforms=slot,
                        GetTeleportPointLocation=lambda s, out: out.update(X=0.0, Y=-400.0, Z=0.0) or [], People=game_list([self.keeper] if holder else []))

    def person(self, owner, number, x, y):
        """Numbers 0 to 2 of the neighbours are merchants, the others have no work."""
        name, is_vendor = f"NPC_{owner}_{number}", owner > 0 and number < 3
        work = LuaTable(valid=True, x=float(x), y=float(y))
        npc = Person(valid=True, ID=text(name), x=float(x), y=float(y), yaw=30.0, running=True, ticking=False, Ownership=owner, Vendor=is_vendor, Sleeping=False, Sitting=False, IsStoryNPC=False,
                     HasInfant=False, IsTargetOfTalkGoal=False, QuestNameID=text(""), QuestToGiveDTHandle=LuaTable(RowName=text("None")), TalkQuestReference=LuaTable(),
                     BehaviorTreeName=text("NPC"), VendorCat=LuaTable(RowName=text("Farmer1")), InventoryComponent=Inventory({}, 500.0, Coin=1000), bHidden=False,
                     MeshesRowName=text("Female" if number % 2 else "Male"), BP_CharacterStatsComponent=LuaTable(Name=text(f"Name{owner}{number}"), Dead=False, Age=30.0),
                     BP_RelationsComponent=LuaTable(WorkPlaceReference=work if is_vendor else None, HouseReference=work, IsPregnant=False, PartnerID=text(""), MotherID=text(""), FatherID=text("")),
                     HeldItem=None, talking=False, OutsideNPCType=2, job=14 if is_vendor else 0, parts=[], moves=[], montage=0)
        npc["home"] = (float(x), float(y))
        npc["InventoryComponent"]["GetFullName"] = lambda s, n=name: [f"Bag of {n}"]

        def teleport(s, to, turn, *rest):
            if self.teleports and not (self.refuses_home and math.hypot(to["X"], to["Y"]) > 10000):
                s.update(x=to["X"] / 100, y=to["Y"] / 100, yaw=turn["Yaw"])
                s.pop("goal", None)
            return [self.teleports]

        def move_to(s, point, *rest):
            npc["goal"] = (point["X"] / 100, point["Y"] / 100)
            return []

        def add_part(s, kind, manual, where, deferred):
            part = LuaTable(valid=True, manual=manual, where=where, mesh=None)
            part.update({"SetMobility": lambda p, v: [], "SetCollisionEnabled": lambda p, v: [], "SetStaticMesh": lambda p, mesh: p.update(mesh=mesh["name"], StaticMesh=mesh) or [],
                         "K2_AttachToComponent": lambda p, *a: p.put("manual", False) or [], "K2_SetRelativeTransform": lambda p, *a: [],
                         "K2_SetWorldTransform": lambda p, to, *a: p.put("where", to) or [], "K2_GetComponentLocation": lambda p: [p["where"]["Translation"]],
                         "K2_DestroyComponent": lambda p, owner: (npc["parts"].remove(part) if any(x is part for x in npc["parts"]) else None, p.put("valid", False)) and []})
            npc["parts"].append(part)
            return [part]

        def play(s, montage, rate, section):
            s["moves"].append(montage["name"])
            s["montage"], s["playing"] = 4, montage
            return [4.0]
        brain = LuaTable(valid=True, StopLogic=lambda s, why: npc.put("running", False) or [], RestartLogic=lambda s: npc.put("running", True) or [], IsRunning=lambda s: [npc["running"]])
        npc["Controller"] = LuaTable(valid=True, BrainComponent=brain, Blackboard=LuaTable(valid=True, GetValueAsBool=lambda s, key: [False]), MoveToLocation=move_to,
                                     StopMovement=lambda s: npc.pop("goal", None) and [] or [], K2_SetFocalPoint=lambda s, p: [], K2_ClearFocus=lambda s: [])
        npc.update({
            "K2_TeleportTo": teleport, "K2_SetActorLocation": lambda s, to, *rest: teleport(s, to, {"Yaw": s["yaw"]}), "K2_GetActorRotation": lambda s: [LuaTable(Yaw=s["yaw"])],
            "K2_SetActorRotation": lambda s, turn, tele: s.put("yaw", turn["Yaw"]) or [], "IsActorTickEnabled": lambda s: [s["ticking"]], "WasRecentlyRendered": lambda s, t: [self.metres(s) < 60],
            "GetIsInDialogue_BPI": lambda s, out: out.put("IsInDialogue", s["talking"]) or [], "AI_SetAnimationState": lambda s, *a: [], "K2_GetRootComponent": lambda s: [None],
            "GetCurrentMontage": lambda s: [s.get("playing")], "StopAnimMontage": lambda s, m: (s.pop("playing", None), []) [1], "PlayAnimMontage": play, "AddComponentByClass": add_part,
            "K2_GetComponentsByClass": lambda s, kind: [LuaTable(enumerate(list(s["parts"]), 1))],
            "GetProfession": lambda s, out: out.put("Profession", s["job"]) or [], "AI_CheckIsPlayerPartner": lambda s, out: out.put("IsPlayerPartner", s.get("spouse", False)) or [],
            "AI_TeleportToHouseOrWorkplace": lambda s, house, out: (s.update(x=work["x"], y=work["y"]), out.put("Success", True)) and [],
            "BP_BoostComponent": LuaTable(optimizationStage=3, RunOptimizationLogic=lambda s: npc.put("nudged", True) or [])})
        self.npcs[name] = npc
        return npc

    def metres(self, thing):
        return math.hypot(thing["x"] - self.player[0], thing["y"] - self.player[1])

    def trace(self, _system, pawn, top, bottom, *rest):
        hit = rest[4]
        if top["Z"] == bottom["Z"]:
            x, y = (top["X"] + bottom["X"]) / 200, (top["Y"] + bottom["Y"]) / 200
            return [any(math.hypot(x - a, y - b) < r for a, b, r in self.blocked)]
        hit["ImpactPoint"] = vector(top["X"], top["Y"], 5.0 if self.flat or math.hypot(top["X"], top["Y"]) < 1500 else (top["X"] * 7 + top["Y"] * 3) % 300)
        return [True]

    def boot(self):
        table = library().vars["math"]
        table["random"] = lambda: [self.rng.random()]
        self.me, self.controller = LuaTable(valid=True), LuaTable(valid=True)

        def place(thing):
            if thing is self.me:
                return [vector(self.player[0] * 100, self.player[1] * 100, 100)]
            return [vector(thing["x"] * 100, thing["y"] * 100, 100 if "yaw" in thing else 0) if thing else None]

        def far(a, b):
            return [math.dist((a["X"], a["Y"], a["Z"]), (b["X"], b["Y"], b["Z"])) / 100]
        mesh_box = LuaTable(Min=vector(-40, -40, 0), Max=vector(40, 40, 50))
        world = LuaTable(place=place, metres=far, player=lambda: [self.me, self.controller], metersToPlayer=lambda a: [self.metres(a)], buildingId=lambda b: [b["name"]],
                         buildings=lambda: [LuaTable({1: self.house, 2: self.stall})], buildingName=lambda b: [b["name"]], villagers=lambda: [LuaTable(enumerate(self.yours, 1))], item=lambda i: [None],
                         workers=lambda b: [1 if b is self.stall else 0], workplace=lambda n: [n.get("Job")],
                         time=lambda: [to_lua(dict(hour=int(self.hour), exact=float(self.hour), day=self.day, season=self.season))])
        ground = LuaTable(valid=True, K2_ProjectPointToNavigation=lambda s, npc, point, found, *rest: (found.update(X=point["X"], Y=point["Y"], Z=0.0), [True])[1])
        objects = {"/Script/Engine.Default__KismetSystemLibrary": LuaTable(valid=True, LineTraceSingle=self.trace), "/Script/NavigationSystem.Default__NavigationSystemV1": ground}

        def find(path):
            if path.startswith("/Game/"):
                objects.setdefault(path, LuaTable(valid=True, name=path.split(".")[-1], GetBoundingBox=lambda s: [mesh_box]))
            return [objects.get(path)]
        core = self.core()
        core["all"] = lambda c: [LuaTable({1: self.fire}) if "Campfire" in c else LuaTable()]
        core["say"] = lambda t, title=None, kind=None: self.says.append(t) or []
        core["enabled"] = lambda key: [False]
        core["className"] = lambda o=None: ["None"]
        core["nameOf"] = lambda o=None: [o.get("name") if isinstance(o, LuaTable) else None]
        stands = to_lua(dict(kinds=dict(food=True, clothing=True), sale=[dict(item="Meat"), dict(item="Plank"), dict(item="Wheat")]))
        self.lib = {"core": core, "world": world, "names": N, "economy_plan": LuaTable(clothesLevel=lambda p: [1]), "economy_game": LuaTable(readStall=lambda *a: [stands if self.sold else None]),
                    "neighbours": LuaTable(village=lambda owner: [to_lua(dict(name="Rolnica", word="struggling", lack="grain")) if owner == 7 else None], guests=lambda: [1.0])}
        extra = {**GAME, "math": table, "StaticFindObject": find, "LoadAsset": lambda path: []}
        for name in ("goods", "actors", "neighbours_plan", "neighbours_game", "travel_plan", "travel", "market", *self.MODULES):
            self.lib[name] = load(script(name), self.lib, extra)
        if self.others:
            self.lib["actors"]["count"] = lambda: [self.others]
        self.module = self.lib[self.MODULES[-1]]
        self.module["worldLoaded"]()

    def world_second(self):
        for npc in self.npcs.values():
            was = npc["ticking"]
            npc["ticking"] = self.wakes and self.metres(npc) < 100
            if npc["ticking"] and not was and self.steals > 0 and npc["Ownership"] > 0:  # the game puts them back while they wake up
                self.steals -= 1
                npc.update(x=npc["home"][0], y=npc["home"][1], ticking=False)
            npc["montage"] = max(0, npc["montage"] - 1)
            if npc["montage"] == 0:
                npc.pop("playing", None)
            if npc.get("goal") and npc["ticking"] and self.can_walk:
                dx, dy = npc["goal"][0] - npc["x"], npc["goal"][1] - npc["y"]
                far = math.hypot(dx, dy)
                step = min(far, 1.5)
                if far > 0:
                    npc.update(x=npc["x"] + dx / far * step, y=npc["y"] + dy / far * step)
                    if npc in self.yours or True:
                        npc["yaw"] = math.degrees(math.atan2(dy, dx))

    def seconds(self, count, per_hour=125, each=None):
        for _ in range(int(count)):
            self.hour += 1 / per_hour
            if self.hour >= 24:
                self.hour, self.day = self.hour - 24, self.day + 1
            self.world_second()
            if each:
                each(self)
            for _ in range(5):
                before = time.perf_counter()
                self.module["tick"]()
                longest[0] = max(longest[0], time.perf_counter() - before)

    def until(self, hour, per_hour=20, each=None):
        while self.hour < hour:
            self.seconds(1, per_hour, each)

    def away(self):
        """Who is not where they live."""
        return [name for name, npc in self.npcs.items() if math.dist((npc["x"], npc["y"]), npc["home"]) > 0.5]

    def here(self):
        return [self.npcs[n] for n in self.away() if self.metres(self.npcs[n]) < 120 and self.npcs[n]["Ownership"] > 0]

    def visitor(self):
        return next(iter(self.here()), None)

    def notes(self):
        return [k for table in (self.save.get("travel", {}), self.stores.get("travel_session", {}), self.save.get("merchants", {})) for k in table if k.startswith("away/")]

    def log_has(self, words):
        return [line for line in self.log if words in line]
