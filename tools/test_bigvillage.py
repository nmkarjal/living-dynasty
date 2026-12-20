"""Runs the whole big village module, with the real actors.lua, against a pretend village. Run: python -I tools/test_bigvillage.py"""
import math
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from mini_lua import LuaError, LuaTable, load  # noqa: E402

SCRIPTS = os.path.join(ROOT, "mods", "LivingVillage", "Scripts")
N = load(os.path.join(SCRIPTS, "names.lua"))
PLAN = load(os.path.join(SCRIPTS, "bigvillage_plan.lua"))
STAGE_TYPE, STAGE_LIMIT = "Type_10_516F173644E7F4378BD4F1A713967AA6", "BuildingLimit_7_2B383F2A4DCCF3415AD797A3B00A4043"
FIELD = "Field_28_DB0F6D89450FE553DDE6618319FC7170"
TICK = 0.2
failures = 0
reads = [0]


def check(name, ok, detail=""):
    global failures
    failures += not ok
    print(("ok    " if ok else "FAIL  ") + name + ("" if ok else f"   {detail}"))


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


def text(value):
    return LuaTable(ToString=lambda self: [value])


def vector(x, y, z=0):
    return LuaTable(X=x, Y=y, Z=z)


def lua_list(values, convert=None):
    items = [values[k] for k in range(1, values.length() + 1)] if isinstance(values, LuaTable) else values
    return LuaTable({i: convert(v)[0] if convert else v for i, v in enumerate(items, 1)})


class Person:
    """freeze: None, or what is wrong: map, waiting, off, blocked, hard (only bringing them home helps)"""

    def __init__(self, sim, index, job="Woodshed", at=(0, 0), state=4, freeze=None, goal=None, partner="", **extra):
        self.sim, self.id, self.at, self.state, self.task, self.freeze = sim, f"NPC_{index}", at, state, 1, freeze
        self.running, self.map, self.talking, self.goal = freeze != "off", True, False, goal or (at[0] + 100000, at[1])
        self.sent, self.stops, self.board = [], 0, dict(QuestBlocking=False, Follow=False, Optimization=False)
        person = self

        def stop(brain, reason):
            person.running, person.stops = False, person.stops + 1
            return []

        def restart(brain):
            person.running = True
            if person.freeze in ("waiting", "off"):
                person.freeze = None
            return []

        def enum(board, key):
            values = dict(ResourceState=person.state, TaskState=2, Task=person.task, CurrentTask=12, CurrentResourceState=1, DailyCycle=0, NPCBehavior=1, Talk=0)
            return [values[key]]

        def teleport(npc, place, turn):
            person.at = (place["X"], place["Y"])
            if person.freeze == "map":
                person.freeze = None
            return [True]

        def send(npc, home, out):
            person.sent.append(home)
            person.at = (500, 0) if home else (900, 0)
            person.freeze, person.state = None, 4
            out.update(Success=True)
            return []

        brain = obj("Brain", StopLogic=stop, RestartLogic=restart, IsRunning=lambda b: [person.running])
        board = obj("Blackboard", GetValueAsEnum=enum, GetValueAsBool=lambda b, key: [person.board[key]], GetValueAsVector=lambda b, key: [vector(*person.goal)])
        controller = obj("AIC_NPC_C", BrainComponent=brain, Blackboard=board, NavInvokerRadius=3000.0, GetOut=False, StopMovement=lambda c: [],
                         GetMoveStatus=lambda c: [0 if person.freeze == "waiting" else 3], IsActorTickEnabled=lambda c: [True])
        stats = obj("Stats", Name=text(f"Anna{index}"), Dead=False)
        relations = obj("Relations", PartnerID=text(partner), MotherID=text(""), FatherID=text(""), SiblingsID=[])
        numbers = ("activeRadius farRadiusForDisplay mediumRadiusForDisplay closeRadiusForDisplay IsBoostEnabled ignoreRenderVisibility TimeLoopingFunctionCheck TickInterval_Base "
                   "TickInterval_Close TickInterval_Medium TickInterval_Far TickInterval_OutOfSight TickInterval_OutOfSight_Movement")
        boost = obj("Boost", **{k: 1.0 for k in numbers.split()})
        self.npc = obj("BP_NPC_C", Ownership=0, ID=text(self.id), Controller=controller, BP_CharacterStatsComponent=stats, BP_RelationsComponent=relations, BP_BoostComponent=boost,
                       Building=obj(f"BP_Building_{job}_C") if job else None, NavigationInvoker=obj("Circle", TileGenerationRadius=3000.0, TileRemovalRadius=5000.0),
                       Paths=lua_list([vector(*self.goal)]), FieldTask=LuaTable({FIELD: None}), IsStoryNPC=False, BehaviorTreeName=text("NPC"), QuestNameID=text(""),
                       IsTargetOfTalkGoal=False, ReplicatedGetOut=False, Sleeping=False, HeldItem=None, MeshesRowName=text("Female"),
                       AI_GetOptimizationStage=lambda n, out: out.update(optimizationStage=3) or [], IsActorTickEnabled=lambda n: [True], GetCurrentMontage=lambda n: [None],
                       WasRecentlyRendered=lambda n, seconds: [sim.looking], AI_CheckIsWorkHours=lambda n, out: out.update(Success=8 <= sim.hour < 18) or [],
                       AI_TeleportToHouseOrWorkplace=send, AI_SetAnimationState=lambda n, *a: [], AI_CanBeOptimized=lambda n, out: out.update(CanBeOptimized=False) or [],
                       AI_CheckIsPlayerPartner=lambda n, out: out.update(IsPlayerPartner=False) or [], GetIsInDialogue_BPI=lambda n, out: out.update(IsInDialogue=person.talking) or [],
                       K2_TeleportTo=teleport, K2_GetActorLocation=lambda n: [vector(*person.at)])
        self.npc.update(extra)
        self.npc["person"] = self

    def live(self, seconds):
        if self.running and self.freeze is None and self.state in (0, 2):
            self.at = (self.at[0] + 130 * seconds, self.at[1])


class Sim:
    def __init__(self, buildings=41, base=70, times=1.0, hour=9.0, config=None):
        self.config, self.hour, self.day, self.time, self.clock, self.frame = dict(config or {}), hour, 1, 1000.0, 1000.0, 5000
        self.you, self.looking, self.frame_rate, self.paused = (0, 0), False, 60, False
        self.log, self.says, self.store, self.kept = [], [], LuaTable(), LuaTable()
        self.people, self.made, self.workplaces, self.searches = [], LuaTable(), [], 0
        self.village = obj("BP_VillageManager_C", NumberOfBuildings=buildings, Population=25, CurrentVillageStage=LuaTable({STAGE_TYPE: 3, STAGE_LIMIT: 10}),
                           UnlockedVillageStage=LuaTable({STAGE_TYPE: 9, STAGE_LIMIT: base}))
        self.mode, self.state = obj("GM", BuildingsLimitMultiplier=times), obj("GS", BuildingLimitMultiplier=times)
        self.village["SystemsManagerReference"] = obj("Systems", GameModeReference=self.mode, GameStateReference=self.state, DataManagerReference=obj("Data", NPCsPerTick=5))
        self.pawn_name = "Player_1"
        self.pawn = obj("BP_PlayerCharacter_C", GetFName=lambda p: [text(self.pawn_name)], K2_GetActorLocation=lambda p: [vector(*self.you)])
        self.book = obj("Book", ManagementTabReference=None)
        self.boot()

    def add(self, count, **options):
        """Values that are functions of the index are worked out per person."""
        for _ in range(count):
            if callable(options.get("at")):
                extra = dict(options, at=options["at"](len(self.people)))
            else:
                extra = options
            self.people.append(Person(self, len(self.people), **extra))
        return self.people[-count:]

    # ------------------------------------------------ the game
    def project(self, _, owner, point, out, nav, kind, box):
        person = owner["person"]
        if not person.map or person.freeze == "map" and point["Y"] == person.at[1]:
            return [False]
        out.update(X=point["X"], Y=point["Y"], Z=0)
        return [True]

    def register(self, _, npc, radius, removal):
        assert radius == 3000 and removal == 5000
        npc["person"].map = True
        return []

    def unregister(self, _, npc):
        npc["person"].map = False
        return []

    def boot(self):
        """Loads the scripts, like starting the game or pressing Ctrl+R."""
        mesh = obj("Mesh", **{k: 1 for k in ("bFixedTilePoolSize TilePoolSize TileNumberHardLimit TileSizeUU CellSize MaxSimultaneousTileGenerationJobsCount "
                                             "bDoFullyAsyncNavDataGathering TileSetUpdateInterval RuntimeGeneration").split()})
        system = obj("NavigationSystemV1", RegisterNavigationInvoker=self.register, UnregisterNavigationInvoker=self.unregister, MainNavData=mesh,
                     **{k: 1 for k in "bGenerateNavigationOnlyAroundNavigationInvokers ActiveTilesUpdateInterval DirtyAreasUpdateFreq DataGatheringMode".split()})
        stages = {"Village": LuaTable({STAGE_TYPE: 6, STAGE_LIMIT: 35}), "City": LuaTable({STAGE_TYPE: 9, STAGE_LIMIT: 70})}
        objects = {
            "/Script/NavigationSystem.Default__NavigationSystemV1": obj("Nav", K2_ProjectPointToNavigation=self.project, GetNavigationSystem=lambda o, context: [system]),
            "/Script/Engine.Default__KismetSystemLibrary": obj("Kismet", GetGameTimeInSeconds=lambda o, context: [self.time], GetFrameCount=lambda o: [int(self.frame)]),
            "/Game/Blueprints/Economy/DT_ListOfDevelopmentStages.DT_ListOfDevelopmentStages": obj("Table", GetRowNames=lambda o: [lua_list(list(stages))], FindRow=lambda o, name: [stages[name]]),
        }
        controller = obj("PC", UI_PlayerHUDReference=obj("HUD", UI_Book=self.book), GameInstanceReference=obj("GI", BuildingsLimitMultiplier=1.0))

        def attempt(fn, label=None):
            try:
                return [(fn() or [None])[0]]
            except LuaError as error:
                if label:
                    self.log.append(f"ERROR {label}: {error}")
                return [None]

        def first(cls):
            self.searches += 1
            return [self.village if cls == "BP_VillageManager_C" else None]

        def is_valid(o):
            return [isinstance(o, Obj) and o["alive"]]

        core = LuaTable({"try": attempt, "isValid": is_valid, "className": lambda o: [o["_class"] if isinstance(o, Obj) else "None"], "list": lambda a, f=None: [lua_list(a, f)],
                         "log": lambda t: self.log.append(t) or [], "say": lambda t: self.says.append(t) or [], "after": lambda ms, label, fn: [], "first": first,
                         "enabled": lambda key: [self.config.get(key) == "yes"], "text": lambda key, default: [self.config.get(key, default)], "number": lambda key, default: [self.config.get(key, default)],
                         "store": lambda name: [self.store], "save": lambda name: [], "village": lambda name: [self.kept], "saveVillage": lambda name: []})
        world = LuaTable(player=lambda: [self.pawn, controller], place=lambda o: [o.get("K2_GetActorLocation")(o)[0]],
                         metres=lambda a, b: [math.dist((a["X"], a["Y"], a["Z"]), (b["X"], b["Y"], b["Z"])) / 100], metersToPlayer=lambda o: [0],
                         villagers=lambda: [lua_list([p.npc for p in self.people])], buildings=lambda: [lua_list(self.workplaces)],
                         workplace=lambda npc: [npc["Building"]], buildingName=lambda b: [b["_class"].replace("BP_Building_", "").replace("_C", "")], yesterday=lambda: [LuaTable(), self.made],
                         time=lambda: [LuaTable(hour=int(self.hour), exact=self.hour, day=self.day, season=0)])
        extra = {"StaticFindObject": lambda path: [objects.get(path)], "FName": lambda name: [name], "LoadAsset": lambda path: [], "os": LuaTable(clock=lambda: [self.clock])}
        modules = {"core": core, "world": world, "names": N, "bigvillage_plan": PLAN}
        self.actors = modules["actors"] = load(os.path.join(SCRIPTS, "actors.lua"), modules, extra)
        modules["bigvillage_game"] = load(os.path.join(SCRIPTS, "bigvillage_game.lua"), modules, extra)
        self.module = load(os.path.join(SCRIPTS, "bigvillage.lua"), modules, extra)

    def start(self):
        self.module["worldLoaded"]()
        return self

    def open_book(self, words):
        self.book["ManagementTabReference"] = obj("Page", txt_Buildings=obj("Text", GetText=lambda t: [text(words)]))

    def run(self, seconds):
        self.worst, total, ticks = 0, 0, max(1, round(seconds / TICK))
        for _ in range(ticks):
            self.clock += TICK
            if not self.paused:
                self.time += TICK
                for p in self.people:
                    p.live(TICK)
            self.frame += self.frame_rate * TICK
            before = reads[0]
            self.module["tick"]()
            used = reads[0] - before
            total += used
            self.worst = max(self.worst, used)
        self.average = total / ticks
        return self

    def new_hour(self, hour, new_day=False):
        self.hour = float(hour)
        self.day += new_day
        time = LuaTable(hour=hour, exact=float(hour), day=self.day, season=0)
        self.module["newHour"](time)
        if new_day:
            self.module["newDay"](time)

    def lines(self, *words):
        return [line for line in self.log if all(w in line for w in words)]

    def resting(self):
        return [p for p in self.people if not p.running]


# ------------------------------------------------------------ the recorder
sim = Sim()
sim.add(15); sim.add(6, state=2, at=lambda i: (i * 3000, 5000)); sim.add(4, state=1, at=lambda i: (i * 2000, -9000))
sim.start().run(220)
check("a healthy village: nobody is called frozen", not sim.lines("FROZEN") and len(sim.lines("25 villagers", "6 should walk", "0 frozen")) >= 5, sim.log[-3:])
check("one line every 30 seconds", 6 <= len(sim.lines("per tick")) <= 8, len(sim.lines("per tick")))
check("60 FPS is measured as 60 FPS without slow frames", len(sim.lines("60 FPS", " 0 slow")) >= 6, sim.lines("per tick"))
check("all unknown numbers are read once", len(sim.lines("BIG NUMBERS")) == 8, len(sim.lines("BIG NUMBERS")))
check("people who wait for minutes are written down, once each", len(sim.lines("BIG WAITING")) == 4, len(sim.lines("BIG WAITING")))
check("watching changes nobody", all(p.stops == 0 and p.running and not p.sent for p in sim.people) and sim.mode["BuildingsLimitMultiplier"] == 1.0)
check("only one search", sim.searches == 1, sim.searches)
check("no hidden errors", not sim.lines("ERROR"), sim.lines("ERROR")[:3])

for why, letter in (("map", "A"), ("waiting", "B"), ("off", "C"), ("crowd", "D"), ("blocked", "E")):
    sim = Sim()
    sim.add(10, at=lambda i: (i * 2000, 9000))
    bad = sim.add(1, state=2, freeze="waiting" if why == "crowd" else why, at=(30000, 0))[0]
    if why == "crowd":
        sim.add(1, at=(30090, 0))
    sim.start().run(120)
    found = sim.lines("BIG FROZEN", bad.id + " ")
    check(f"frozen because of '{why}' is recognised as {letter}", len(found) == 1 and f"suspect {letter}," in found[0], found or sim.log[-2:])
    check("  and counted", sim.lines(" 1 frozen"), sim.log[-1])
print("      sample:", *sim.lines("BIG FROZEN")[:1], sim.lines("per tick")[-1], sep="\n        ")
bad.freeze = None
sim.run(30)
check("and it is noticed when they walk again", sim.lines("fine again"), sim.log[-2:])

sim = Sim(); sim.add(1, state=2, freeze="waiting"); sim.start().run(20); sim.paused = True; sim.run(300)
check("pausing the game freezes nobody", not sim.lines("BIG FROZEN"))
sim = Sim(); bad = sim.add(2, state=2, freeze="waiting"); bad[0].talking = True; bad[1].npc["Sleeping"] = True; sim.start().run(120)
check("talking to you or sleeping is not frozen", not sim.lines("BIG FROZEN"), sim.lines("BIG FROZEN"))
sim = Sim(); bad = sim.add(1, state=2, freeze="waiting")[0]; sim.start()
for second in range(120):
    bad.state = 2 if second % 4 else 5
    sim.run(1)
check("somebody who keeps trying still counts as frozen", sim.lines("BIG FROZEN"))
sim = Sim(); sim.add(3); sim.add(1, Controller=None); sim.start().run(120)
check("a villager without a routine stops nothing and is no error", sim.lines("4 villagers") and not sim.lines("BIG ERROR"), (sim.log[-2:], sim.lines("BIG ERROR")))

sim = Sim(); sim.add(5); sim.start().run(40)
for _ in range(3):
    sim.run(5); sim.clock += 0.15; sim.frame += 1
sim.run(30)
check("three long frames are seen as three slow frames", sim.lines(" 3 slow frames"), [line[-90:] for line in sim.lines("slow frames")])
sim.new_hour(10)
check("every hour gets a summary", sim.lines("BIG HOUR"))

# ------------------------------------------------------------ 200 and 600 villagers
sim = Sim(config=dict(bigvillage_cap="yes", bigvillage_doctor="yes", bigvillage_rest="yes"))
sim.add(150, at=lambda i: (i * 100, 0)); sim.add(50, state=2, at=lambda i: (i * 100, 7000)); sim.start().run(30)
sim.run(100)
check("200 villagers: few reads of the game per tick", sim.average < 60 and sim.worst < 250, (sim.average, sim.worst))
print(f"      200 villagers: {sim.average:.0f} reads of the game per tick, at most {sim.worst}")
for p in sim.people[:8]:
    p.state, p.freeze = 2, "blocked"
sim.run(100)
check("  all 8 frozen ones are found within 100 seconds", len({line.split()[3] for line in sim.lines("BIG FROZEN")}) == 8, len(sim.lines("BIG FROZEN")))
sim = Sim(); sim.add(590, at=lambda i: (i * 100, 0)); sim.add(10, state=2, freeze="waiting", at=lambda i: (i * 100, 7000)); sim.start().run(240)
check("600 villagers: frozen ones are still found", len(sim.lines("BIG FROZEN")) == 10 and sim.average < 60, (len(sim.lines("BIG FROZEN")), sim.average))

# ------------------------------------------------------------ the village doctor
DOCTOR = dict(bigvillage_doctor="yes")
sim = Sim(); bad = sim.add(1, state=2, freeze="waiting")[0]; sim.start().run(300)
check("doctor off: nobody is touched", bad.stops == 0 and bad.freeze == "waiting")
sim = Sim(config=DOCTOR); bad = sim.add(1, state=2, freeze="waiting", at=(2000, 0))[0]; sim.looking = True; sim.start().run(150)
check("step 1 helps somebody who waits, even when you look", bad.freeze is None and bad.stops == 1 and sim.lines("DOCTOR step 1 helped"), sim.log[-4:])
check("  and they are free for other modules again", sim.actors["canTake"](bad.npc)[0] is True)
sim = Sim(config=DOCTOR); bad = sim.add(1, state=2, freeze="map", at=(5000, 0))[0]; sim.looking = True; sim.start().run(400)
check("nobody is moved while you look", bad.at == (5000, 0) and bad.stops == 1, (bad.at, bad.stops))
sim.looking = False; sim.run(60)
check("step 2 puts them on good ground when you look away", bad.freeze is None and sim.lines("DOCTOR step 2 helped") and not bad.sent, sim.log[-3:])
sim = Sim(config=DOCTOR); bad = sim.add(1, state=2, freeze="hard", at=(5000, 0))[0]; sim.start().run(400)
check("step 3 brings them to work", bad.sent == [False] and sim.lines("DOCTOR step 3 helped"), (bad.sent, sim.log[-3:]))
sim = Sim(config=DOCTOR, hour=21.0); bad = sim.add(1, state=2, freeze="hard", at=(5000, 0))[0]; sim.start().run(400)
check("  or home, at night", bad.sent == [True], bad.sent)
sim = Sim(config=DOCTOR); bad = sim.add(1, state=2, freeze="hard", at=(5000, 0))[0]
bad.npc["AI_TeleportToHouseOrWorkplace"] = lambda n, home, out: out.update(Success=False) or []
sim.start().run(700)
check("if nothing helps, the doctor stops for a while", sim.lines("can't help") and bad.stops == 3, (bad.stops, sim.log[-2:]))
sim = Sim(config=DOCTOR); bad = sim.add(1, state=2, freeze="hard")[0]; sim.start().run(60); sim.actors["take"](bad.npc, "builders"); stops = bad.stops; sim.run(300)
check("somebody another module uses is left alone", bad.stops == stops, bad.stops)
sim = Sim(config=DOCTOR); bad = sim.add(1, state=2, freeze="waiting")[0]; sim.start()
for _ in range(1000):
    if not bad.running:
        break
    sim.run(TICK)
treated = not bad.running
sim.module["stop"]()
check("stopping in the middle of a treatment gives them back", treated and bad.running and sim.actors["canTake"](bad.npc)[0] is True)

# ------------------------------------------------------------ far villagers rest
REST = dict(bigvillage_rest="yes")
FAR = 30000


def far_village(config=None, **options):
    s = Sim(config=REST if config is None else config, **options)
    s.add(20, at=lambda i: (FAR + i * 100, 0))
    return s


sim = far_village(config={}); sim.start().run(120)
check("rest off: far villagers go on as before", not sim.resting())
sim = far_village()
near = sim.add(5, at=(5000, 0))
special = dict(farmer=dict(job="FarmShed"), barn=dict(job="Barn"), builder=dict(job="BuildersHut"), partner=dict(partner="Player"), leaving=dict(ReplicatedGetOut=True),
               story=dict(IsStoryNPC=True), quest=dict(QuestNameID=text("Quest_7")), field=dict(FieldTask=LuaTable({FIELD: obj("Field")})), unreadable=dict(BP_RelationsComponent=None),
               talking={}, follower={}, chatting={})
special = {name: sim.add(1, at=(FAR, 0), **options)[0] for name, options in special.items()}
special["talking"].talking = True; special["follower"].board["Follow"] = True; special["chatting"].task = 22
used = sim.add(1, at=(FAR, 0))[0]
sim.actors["take"](used.npc, "builders")
sim.start().run(120)
rest = [p for p in sim.resting() if p is not used]
check("all 20 normal far villagers rest, and nobody else", rest == sim.people[:20], [p.id for p in rest])
for name, person in special.items():
    check(f"  never: {name}", person.running and person.stops == 0 and person.map)
check("  never: somebody another module uses", used.stops == 1 and used.map)
check("no walking map is built around them", all(not p.map for p in rest) and all(p.map for p in near))
check("the reason is in the log", sim.lines("stays awake", "works by hand") and sim.lines("stays awake", "your family"))
check("one of them is checked after a while", len(sim.lines("rest check", "switched off=true", "=false")) == 1, sim.lines("rest check"))
check("and nobody counts as frozen or switched off", not sim.lines("BIG FROZEN") and sim.lines("20 resting"), sim.lines("BIG FROZEN")[:2])
sim.you = (FAR - 15000, 0)
sim.run(TICK * 8)
awake = [p for p in rest if p.running]
check("coming closer: they don't all wake at once", len(awake) < 10, len(awake))
sim.run(30)
check("but soon everybody within 160 m is awake, with their map", all(p.running and p.map for p in rest if p.at[0] <= FAR + 900), [p.id for p in rest if not p.running])
check("nobody was moved for that", not any(p.sent for p in rest))
sim.you = (0, 0); sim.run(120)
check("going away again: they rest again", len([p for p in sim.resting() if p is not used]) == 20)
sim.hour = 21.0; sim.you = (FAR, 0); sim.run(60)
check("the time of day changed: they wake up at home", all(p.sent == [True] for p in rest) and sim.lines("wakes up home, the game says true"), [p.sent for p in rest][:4])

sim = far_village(); sim.start().run(90); one = sim.people[3]; one.npc["Controller"]["GetOut"] = True; sim.run(30)
check("somebody who has to leave the village is woken", one.running and len(sim.resting()) == 19)
sim = far_village(); sim.start().run(90); one = sim.people[3]
for _ in range(200):
    one.running = True
    sim.run(1)
check("if the game starts a routine again and again, we give in", one.running and one.stops <= 3 and len(sim.resting()) == 19, one.stops)
sim = far_village(); sim.start().run(90); rested = len(sim.resting()); sim.module["stop"]()
check("stopping the module wakes everybody at once", rested == 20 and not sim.resting() and all(p.map for p in sim.people) and not sim.store)
sim.run(60)
check("and nothing happens after that", not sim.resting())
for title, config in (("still on", REST), ("switched off", {})):
    sim = far_village(); sim.start().run(90); sim.config = config; sim.you = (FAR, 0); sim.boot(); sim.start().run(60)
    check(f"Ctrl+R with resting {title}: nobody is left behind", not sim.resting() and all(p.map for p in sim.people) and not sim.store, (len(sim.resting()), sim.store))
sim = far_village(); sim.start().run(90)
for p in sim.people:
    for part in (p.npc, p.npc["Controller"]):
        part["alive"] = False
sim.pawn_name = "Player_2"; sim.people = []; sim.add(20, at=(5000, 0)); sim.run(5)
check("another save is being loaded: the old villagers are not touched", not sim.lines("ERROR"), sim.lines("ERROR")[:2])
sim.start().run(120)
check("and the new ones live normally", not sim.resting() and not sim.lines("ERROR") and sim.lines("before loading") and sim.lines("after loading"), sim.lines("ERROR")[:2])
sim = Sim(config=REST); sim.add(200, at=lambda i: (FAR + i * 10, 0)); sim.start().run(240)
check("200 far villagers: all rest after 4 minutes", len(sim.resting()) == 200, len(sim.resting()))
sim.run(60)
check("  and that costs little", sim.average < 60 and sim.worst < 250, (sim.average, sim.worst))
sim.you = (FAR, 0); sim.run(90)
check("  all awake again within 90 seconds, without a tick that does much", not sim.resting() and sim.worst < 250, (len(sim.resting()), sim.worst))
sim = far_village(config=dict(bigvillage_rest="test")); sim.start().run(1000)
check("the test switches resting on and off and measures both", sim.lines("TEST resting ON", "20 of 20", "60 FPS") and sim.lines("TEST resting OFF", "0 of 20"), sim.lines("TEST"))

# ------------------------------------------------------------ the building limit
CAP = dict(bigvillage_cap="yes")


def limit(s):
    return PLAN["limit"](s.village["UnlockedVillageStage"][STAGE_LIMIT], s.mode["BuildingsLimitMultiplier"])[0]


def cap_village(config=None, **options):
    s = Sim(config=CAP if config is None else config, **options)
    s.add(3)
    return s.start()


sim = cap_village(buildings=41, base=5, times=1000.0).run(60)
check("the test save with 1000: nothing is changed or said", sim.mode["BuildingsLimitMultiplier"] == 1000.0 and not sim.says and not sim.kept and sim.lines("BIG LIMIT 41 buildings"), sim.kept)
sim = cap_village(buildings=10).run(60)
check("enough room: nothing is changed", sim.mode["BuildingsLimitMultiplier"] == 1.0 and not sim.kept)
sim = cap_village(config={}, buildings=70).run(60)
check("switched off: nothing is changed", sim.mode["BuildingsLimitMultiplier"] == 1.0)
sim = cap_village(buildings=60)
seen, stuck = [], 0
for count in range(60, 260):
    sim.village["NumberOfBuildings"] = count
    sim.run(12)
    stuck += limit(sim) <= count
    seen.append(sim.mode["BuildingsLimitMultiplier"])
check("building up to 259: there is always room", stuck == 0 and limit(sim) - 259 >= 5, (stuck, limit(sim)))
check("only ever up, in small steps", seen == sorted(seen) and limit(sim) <= 259 + 11, limit(sim))
check("rules and screen agree", sim.state["BuildingLimitMultiplier"] == sim.mode["BuildingsLimitMultiplier"])
check("the player hears about it once", len(sim.says) == 1, sim.says)
check("the original is remembered", sim.kept["cap.mode"] == 1.0)
sim.config = {}; sim.boot(); sim.start().run(20)
check("switching off puts the original back", sim.mode["BuildingsLimitMultiplier"] == 1.0 and sim.state["BuildingLimitMultiplier"] == 1.0 and "cap.ours" not in sim.kept, sim.kept)
sim = cap_village(buildings=70).run(30); raised = sim.mode["BuildingsLimitMultiplier"]; sim.module["stop"]()
check("stopping puts the original back", raised > 1 and sim.mode["BuildingsLimitMultiplier"] == 1.0, raised)
sim = cap_village(buildings=70).run(30); sim.mode["BuildingsLimitMultiplier"] = 2.0; sim.run(30); sim.module["stop"]()
check("if you change the number yourself, yours is the original", sim.mode["BuildingsLimitMultiplier"] == 2.0 and sim.lines("not by me"))
sim = cap_village(buildings=0, base=0).run(30)
check("no numbers yet: nothing is changed", sim.mode["BuildingsLimitMultiplier"] == 1.0 and not sim.lines("ERROR"), sim.lines("ERROR"))
sim = cap_village(buildings=33); sim.open_book("Buildings: 33/35"); sim.run(40)
check("if the book shows a smaller limit than our sum, the book is right", sim.mode["BuildingsLimitMultiplier"] * 35 >= 33 + 5 and sim.lines("the book says"), sim.lines("LIMIT"))


# ------------------------------------------------------------ is everything made
def workplace(rate, blocked=False):
    P, R = N["ST_Production_Progress"], N["ST_Production_Recipe"]
    entry = LuaTable({P["NumberPerHour"]: lua_list([rate, 0, 0, 0]), P["Overflow"]: False, P["NoResources"]: blocked, P["NoTool"]: False,
                      P["RecipeSettings"]: LuaTable({R["RecipeHandler"]: LuaTable(RowName=text("Log_Tree"))})})
    return obj("BP_Building_Woodshed_C", CurrentWorkersProduction=lua_list([entry] * 10))


sim = Sim(); sim.add(5); sim.workplaces = [workplace(0.5), workplace(0.5), workplace(7, blocked=True)]; sim.start().run(20)
for hour in range(8, 18):
    sim.new_hour(hour); sim.run(20)
sim.made = LuaTable(Log=98); sim.new_hour(0, new_day=True); sim.run(5); sim.new_hour(1)
check("the next day says how much was made of what should be made", sim.lines("BIG WORK", "98% on average", "Log 98 of 100"), sim.lines("BIG WORK") or sim.log[-3:])
sim = Sim(); sim.add(5); sim.workplaces = [workplace(0.5)]; sim.start(); sim.new_hour(7, new_day=True); sim.new_hour(8); sim.run(10)
check("after a skipped day it says nothing", not sim.lines("BIG WORK"))
check("the report is one short line", sim.module["summary"]()[0].startswith("5 villagers"), sim.module["summary"]())
print(f"      {failures} failed")
sys.exit(failures > 0)
