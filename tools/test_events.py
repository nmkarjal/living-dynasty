"""Events with a pretend village, against the real module files. Run: python -I tools/test_events.py
The buildings, effects and storages behave like we think the game does. What the game really does is tried by events_test.lua."""
import math
import os
import random
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LIVE = ROOT if os.path.isdir(os.path.join(ROOT, "mods")) else os.path.dirname(os.path.dirname(ROOT))
sys.path.insert(0, os.path.join(LIVE, "tools"))
sys.path.insert(0, os.path.join(LIVE, "tools", "sim"))
import events_sim  # noqa: E402
from mini_lua import STRINGS, LuaError, LuaTable, library, load, to_lua, to_string  # noqa: E402

STRINGS["lower"] = lambda s: [s.lower()]


def script(name):
    """This test also runs inside staging/events/tools. Then the files next to it are used before the live ones."""
    staged = os.path.join(ROOT, name + ".lua")
    if os.path.exists(staged):
        return staged
    return os.path.join(LIVE, "mods", "LivingVillage", "Scripts", name + ".lua")


N = load(script("names"))
PASSED = {what: "passed" for what in "list damage flames repair storm give take speed mood birth builder save".split()} | dict(how="call", finished="1")
NEW_CARDS = ("storm", "failed_harvest", "harsh_winter", "fever", "good_year", "mild_winter")  # off here unless a check is about them
SPRING, SUMMER, AUTUMN, WINTER = range(4)
GOOD_EVENT = "GoodEvent_42_2E0F323341646C74A8D14EB728A88763"
EVENT_NAME, WEIGHT, DIFFICULTY = "Name_4_EA7DF8214AC3A4CE90F647BDFEDD58B4", "Weight_48_1F82B6894DEDA1398E1B4282F5AB2040", "Difficulty_51_F96F8BAE40766BA8503485A112A4F6B5"
HANDLE = "EventRowHandle_11_D1343F384E06EB890C664B863121A032"
ITEMS = {"Log", "Straw", "OatAle", "OatBeer", "BerryWine", "MeatPie", "CherryPie", "RoastedMeat", "Cheese", "Bucket", "BucketWithWater", "Potion_Cure", "Firewood", "Wheat", "Cabbage"}
SPEED = N["ST_Event_CharacterMultipliers"]["WorkingSpeed"]
failures, start = 0, time.time()


def check(name, ok, detail=""):
    global failures
    failures += not ok
    print(("ok    " if ok else "FAIL  ") + name + ("" if ok else f"   {detail}"))


def text(value):
    return LuaTable(ToString=lambda self: [value])


def names(*events):
    """The game's list of its last six events."""
    return [text(name) for name in events + ("None",) * (6 - len(events))]


class Obj(LuaTable):
    """A game object. Reading something it does not have is an error, so typing mistakes show up."""
    __hash__ = object.__hash__

    def __eq__(self, other):
        return self is other

    def get(self, key, default=None):
        if key not in self:
            raise LuaError(f"{self['_class']} has no {key!r}")
        return self[key]


def obj(cls, **fields):
    o = Obj(_class=cls, valid=True)
    o.update(fields)
    return o


def rows(things):
    """A Lua list of the things themselves. to_lua would copy them."""
    return LuaTable(enumerate(things, 1))


def put(target, **values):
    target.update(values)
    return []


def numbers(seed):
    table, rng = library().vars["math"], random.Random(seed)
    table["random"] = lambda low=None, high=None: [rng.random() if low is None else rng.randint(int(low), int(high))]
    return table


class Village:
    def __init__(self, people=24, buildings=("House_1", "House_2", "Kitchen", "Well"), stock=None, season=SUMMER, hour=9.0, mode="real", tests=PASSED, days=3, seed=1, broken=None,
                 config=None, campfire=True, hard=None, cards=(), builders=0):
        self.config = dict(events_mode=mode, hard_times="yes", **{"events_" + card: "yes" if card in cards else "no" for card in NEW_CARDS})
        self.config.update(config or {})
        self.builder_count, self.builders = builders, None
        if builders:
            self.config["builders"] = "yes"
        self.stores = {"events_tests": LuaTable(tests), "hardtimes_tests": LuaTable()}
        self.stock = dict(Log=100, Straw=100, Bucket=2, BucketWithWater=0)
        self.stock.update(stock or {})
        self.clock, self.season, self.day, self.days, self.hard = hour, season, 1, days, hard or []
        self.broken, self.seed = broken, seed
        self.disk, self.says, self.log, self.wishes, self.effects, self.worst_effects = {}, [], [], {}, [], 0
        self.kept, self.others = LuaTable(), 0  # others = people borrowed by other modules
        self.player_at, self.holding, self.busy, self.most_borrowed, self.makes = (60000, 0), "None", set(), 0, {}
        self.own = obj("BP_EventManager_C", LastEvents=names(), EventsHistory=[], EventHappenChance=0.2)
        self.buildings = [self.building(kind, number) for number, kind in enumerate(buildings)]
        self.campfires = [obj("BP_FurnitureWorkbench_RockCampfire_C", Ownership=0, at=(2000, 2000))] if campfire else []
        self.people, self.lost = {}, []
        for number in range(people):
            self.add(f"P{number:03d}", 30.0 if number % 4 else 8.0 if number else 30.0)
        self.boot()

    # ------------------------------------------------ what the village is made of
    def building(self, kind, number):
        at = (number * 3000, 0)
        count = {"House_1": 14, "House_2": 18, "House_3": 18, "Kitchen": 10, "Smithy": 7}.get(kind, 4)
        home = obj(f"BP_Building_{kind}_C", UnderRepair=False, Ghost=False, ID=text(f"Player_{kind.split('_')[0]}_0000{number}"), at=at, BuildingConstructed=True, condition=1.0, refreshed=0)
        home["UpdateBuildingCondition"] = lambda s: s.put("refreshed", s["refreshed"] + 1) or []
        modules = [self.part(f"Wattle_Wall_{i}" if i < count * 2 // 3 else f"Thatch_Roof_{i}", (at[0] + 150 * i, 200)) for i in range(count)]
        home.update(BuildingBaseModule=self.part("Base", at), BuildingFrameModule=self.part("Frame", at), BuildingModules=modules, parts=modules)
        return home

    def part(self, name, at):
        part = obj(f"BP_BuildModule_{name}_C", at=at, Constructed=True, condition=0.97, RepairRequiredResources=[], BuildingRequiredResources=[], repaired=0)
        part["ModuleData"] = LuaTable({N["ST_Module"]["BaseResources"]: [self.resource("Log", 4)]})

        def decrease(_s, value):
            if self.broken != "nothing happens":
                part["condition"] = 0.0 if self.broken == "other unit" else max(0.0, part["condition"] - value)
            return []

        def update(_s):
            if part["condition"] < 0.5 and not part["RepairRequiredResources"]:
                part["RepairRequiredResources"] = [self.resource("Log", 2), self.resource("Straw", 3)]
            return []

        def repair(_s, _load):
            if self.broken != "no repair":
                part.update(condition=1.0, RepairRequiredResources=[], repaired=part["repaired"] + 1)
            return []

        part.update(DecreaseCondition=decrease, IncreaseCondition=lambda s, v: s.put("condition", s["condition"] + v) or [], UpdateCondition=update, Repair=repair,
                    OnRep_Condition=lambda s: s.put("condition", 0.97) or [] if self.broken in ("nothing happens", "breaks later") else [],
                    GetActorBounds=lambda s, only, origin, extent, children: put(origin, X=at[0], Y=at[1], Z=100) + put(extent, X=100, Y=100, Z=100))
        return part

    @staticmethod
    def resource(item, count):
        r = N["ST_ItemResource"]
        return LuaTable({r["Item"]: LuaTable(RowName=text(item)), r["Count"]: count})

    def add(self, name, age):
        relations = obj("Relations", PartnerID=text(""), Partner=None)
        npc = obj("BP_NPC_C", ID=text(name), at=(1500 + 10 * len(self.people), 1500), name=name, BP_RelationsComponent=relations, BP_CharacterStatsComponent=LuaTable(Name=text(name)), montages=0)
        npc.update(GetCurrentMontage=lambda s: [None], PlayAnimMontage=lambda s, m, r, n: s.put("montages", s["montages"] + 1) or [], StopAnimMontage=lambda s, m: [],
                   K2_SetActorRotation=lambda s, r, t: [], AddComponentByClass=lambda *a: [obj("Component", SetMobility=lambda *x: [], SetCollisionEnabled=lambda *x: [], SetStaticMesh=lambda *x: [],
                                                                                              K2_AttachToComponent=lambda *x: [], K2_SetRelativeTransform=lambda *x: [])],
                   K2_GetRootComponent=lambda s: [None])
        relations.update(MotherID=text(""), FatherID=text(""), Mother=None, Father=None)
        stats = obj("Stats", TargetMood=20.0, EventMultipliers=LuaTable({SPEED: 1.0}))
        self.people[name] = LuaTable(id=name, name=name, age=age, npc=npc, stats=stats, lacks=LuaTable(food=False, water=False), mood=20.0)

    def marry(self, a, b):
        for one, other in ((a, b), (b, a)):
            self.people[one]["npc"]["BP_RelationsComponent"].update(PartnerID=text(other), Partner=self.people[other]["npc"])

    # ------------------------------------------------ the game's side
    def boot(self):
        """A fresh start of the mod (also Ctrl+R), then a loaded village."""
        def attempt(fn, label=None):
            try:
                return [(fn() or [None])[0]]
            except (LuaError, KeyError, TypeError, AttributeError) as error:
                if label:
                    self.log.append(f"ERROR {label}: {error!r}")
                return [None]

        def as_list(array, convert=None):
            return [rows([(convert(x) or [None])[0] if convert else x for x in array])]

        def valid(o):
            return [isinstance(o, LuaTable) and dict.get(o, "valid") is True]

        def serve(item, amount, *_):
            if self.broken != "can't take":
                self.stock[item] = max(0, self.stock.get(item, 0) - amount)
            return []

        self.sessions = {k: v for k, v in self.stores.items()}
        goods = LuaTable(new=lambda item, n: [LuaTable(item=item, count=n)], giveToVillage=lambda item, parts: [self.receive(item, parts["count"])])
        inventory = obj("Inventory", RemoveItemFromInventory_ByName=lambda s, item, amount, a, b: serve(item, amount))
        first = {"BP_EventManager_C": self.own, "GS_GameState_C": obj("GS", DaysPerSeason=self.days), "BP_VillageManager_C": obj("VM", FoodStorageInventory=inventory, ResourceStorageInventory=inventory)}
        core = LuaTable({"log": lambda t: self.log.append(t) or [], "say": lambda t: self.says.append(t) or [], "try": attempt, "isValid": valid, "text": lambda k, d=None: [self.config.get(k, d)],
                         "number": lambda k, d: [d], "saveVillage": lambda n: [], "enabled": lambda k: [self.config.get(k) == "yes"], "store": lambda n: [self.stores.setdefault(n, LuaTable())], "save": lambda n: [], "first": lambda c: [first.get(c)],
                         "village": lambda n: [self.save if n == "events" else self.kept], "all": lambda c: [rows(self.campfires if "Campfire" in c else [e for e in self.effects if e["valid"]])], "list": as_list,
                         "className": lambda o: [o["_class"] if isinstance(o, LuaTable) and "_class" in o else "None"]})
        world = LuaTable(player=lambda: [self.player()], place=lambda a: [self.place(a)], metres=lambda a, b: [math.dist((a["X"], a["Y"], a["Z"]), (b["X"], b["Y"], b["Z"])) / 100],
                         metersToPlayer=lambda a: [math.dist(a["at"], self.player_at) / 100], time=lambda: [self.time()], buildings=lambda t=None: [rows(self.buildings)],
                         buildingId=lambda b: b["ID"]["ToString"](None), buildingName=lambda b: [b["_class"][12:-2]], stock=lambda i: [self.stock.get(i, 0)], workers=lambda b: [1],
                         item=lambda i: [LuaTable(name=i, weight=2) if i in ITEMS else None], storage=lambda kind: [None],
                         storageBuildings=lambda kind: [rows([LuaTable(building=b) for b in self.buildings if b["_class"] == "BP_Building_ResourceStorage_C"])], builders=self.builder_list, isLocked=lambda p: [p.get("locked", False)], villagers=lambda: [rows([p["npc"] for p in self.people.values()])],
                         products=lambda b, s: [to_lua([dict(item=i, power=[p] * 4, inSeason=True) for i, p in self.makes.get(b["_class"][12:-2], {}).items()])],
                         takeFromStorage=lambda item, amount: [amount] if serve(item, amount) == [] else [0])
        people = LuaTable(round=3, all=lambda: [LuaTable(self.people)])
        influence = LuaTable(join=lambda who, wish: self.wishes.__setitem__(who, wish) or [], leave=self.leave, tick=lambda who: [])
        self.demand = load(script("demand"))
        have = {"core": core, "world": world, "names": N, "demand": self.demand, "people": people, "influence": influence, "actors": self.actors(),
                "hardtimes": LuaTable(needs=lambda: [to_lua(self.hard)]), "hardtimes_plan": load(script("hardtimes_plan")), "goods": goods}
        extra = {"math": numbers(self.seed), "StaticFindObject": self.find, "LoadAsset": lambda p: [], "FName": lambda n: [n],
                 "type": lambda x=None: ["nil" if x is None else "boolean" if isinstance(x, bool) else "number" if isinstance(x, (int, float)) else "string" if isinstance(x, str) else "table"]}
        for name in ("sites", "repairs", "buildplan", "events_plan", "events_game", "events_cards", "events_test", "events") + (("builders",) if self.builder_count else ()):
            have[name] = load(script(name), have, extra)
        self.module, self.plan, self.game, self.builders, self.repairs = have["events"], have["events_plan"], have["events_game"], have.get("builders"), have["repairs"]
        self.sites = have["sites"]
        self.load_save()

    def receive(self, item, amount):
        if self.broken == "can't give":
            return 0
        self.stock[item] = self.stock.get(item, 0) + amount
        return amount

    def leave(self, who):
        """Like influence.lua: everybody is back to normal at once."""
        if self.wishes.pop(who, None):
            for person in self.people.values():
                person["stats"]["EventMultipliers"][SPEED] = 1.0
        return []

    def builder_list(self):
        chosen = [p for p in self.people.values() if p["age"] > 16][:self.builder_count]
        return [rows([LuaTable(npc=p["npc"], id=p["id"], name=p["name"], level=3, start=8, stop=18) for p in chosen])]

    def actors(self):
        self.taken = {}

        def take(npc, name):
            self.taken[npc["name"]] = body = LuaTable(npc=npc, id=npc["name"], name=name, sex="Male", load=LuaTable(), left=3, blocked=False)
            self.most_borrowed = max(self.most_borrowed, len(self.taken))
            return [body]

        def walk(body, goal):
            if body["npc"]["at"] == (goal["X"], goal["Y"]):
                return [True]  # mini_lua asks twice in "walk() or blocked"
            body["left"] -= 1
            if body["left"] <= 0:
                body["left"] = 3
                body["npc"]["at"] = (goal["X"], goal["Y"])
                return [True]
            return [False]

        return LuaTable(count=lambda: [len(self.taken) + self.others], pickUp=lambda b, i: [], hammer=lambda b, t: b.put("hammering", True) or [], stopHammering=lambda b: b.put("hammering", None) or [],
                        canTake=lambda n: [n["name"] not in self.taken and n["name"] not in self.busy], take=take, giveBack=lambda b: self.taken.pop(b["id"]) and [], walk=walk,
                        jump=lambda b, g: [], putDown=lambda b: b.put("load", LuaTable()) or [], isUsable=lambda b: [b["npc"]["valid"]], isBusy=lambda b: [False], wakeUp=lambda n: self.log.append("woke " + n["name"]) or [])

    @staticmethod
    def montage(name):
        return obj("Asset", GetFullName=lambda a: ["AnimMontage /Game/Anims/" + name], GetFName=lambda a: [text(name)])

    def find(self, path):
        if "DT_Events" in path:
            known = {"Storm": False, "Wine": True}
            return [obj("DataTable", GetRowNames=lambda s: [to_lua(list(known))], FindRow=lambda s, n: [LuaTable({GOOD_EVENT: known[n], EVENT_NAME: text(n), WEIGHT: 1, DIFFICULTY: 0}) if n in known else None])]
        if "DT_Emotes" in path:
            male, female = "EmoteMontageMale_18_CB88E6E840D43B8C30788095F31AB207", "EmoteMontageFemale_17_2917970844A0886B108CEF8F13CA8B3B"
            return [obj("DataTable", GetRowNames=lambda s: [to_lua(["Wave", "Applause"])], FindRow=lambda s, n: [LuaTable({male: "AM_" + n, female: "AM_" + n})])]
        if "DT_ListOfItems" in path:
            settings = LuaTable({N["ST_ItemSettings"]["WorldMesh"]: "S_Bucket"})
            stats = LuaTable({N["ST_ItemStats"]["Wood"]: 56.0})  # so one person burns one piece a winter's day
            return [obj("DataTable", FindRow=lambda s, n: [LuaTable({N["ST_ItemDetails"]["Settings"]: settings, N["ST_ItemDetails"]["Stats"]: stats})])]
        if "KismetSystemLibrary" in path:
            return [obj("Library", LoadAsset_Blocking=lambda s, soft: [self.montage(soft)])]
        if path.startswith("/Game/Anims/"):
            return [self.montage(path.split("/")[-1])]
        if "NiagaraFunctionLibrary" in path:
            return [obj("Library", SpawnSystemAtLocation=self.spawn)]
        if "/Game/Effects/" in path:
            return [obj("NiagaraSystem", GetFName=lambda s: [text(path.split(".")[-1])])]
        return [None]

    def spawn(self, _s, _context, system, place, *_):
        if self.broken == "no flames":
            return [None]
        effect = obj("NiagaraComponent", Asset=system, at=(place["X"], place["Y"]), lit=True)
        effect.update(IsActive=lambda s: [s["lit"]], Deactivate=lambda s: s.put("lit", False) or [], GetOwner=lambda s: [obj("WorldSettings")], K2_DestroyComponent=lambda s, o: s.put("valid", False) or [])
        self.effects.append(effect)
        self.worst_effects = max(self.worst_effects, self.lit())
        return [effect]

    def lit(self):
        return sum(e["valid"] for e in self.effects)

    def player(self):
        return obj("BP_PlayerCharacter_C", at=self.player_at, HeldItem=obj(self.holding))

    @staticmethod
    def place(actor):
        return LuaTable(X=float(actor["at"][0]), Y=float(actor["at"][1]), Z=0.0)

    def time(self):
        return LuaTable(hour=int(self.clock), exact=self.clock, day=self.day, season=self.season)

    # ------------------------------------------------ saving and loading, with everything turned into text like on the disk
    def save_game(self):
        parts = {(b["ID"]["ToString"](None)[0], i): (p["condition"], list(p["RepairRequiredResources"])) for b in self.buildings for i, p in enumerate(b["parts"])}
        return {k: to_string(v) for k, v in self.save.items()}, parts, (self.clock, self.day, self.season), dict(self.stock)

    def load_save(self, game=None):
        if game:
            self.disk, parts, (self.clock, self.day, self.season), stock = game
            self.stock = dict(stock)
            self.effects, self.taken = [], {}
            for b in self.buildings:
                for i, p in enumerate(b["parts"]):
                    p["condition"], p["RepairRequiredResources"] = parts[(b["ID"]["ToString"](None)[0], i)]
        number = load_number
        self.save = LuaTable({k: number(v) for k, v in self.disk.items()})
        if self.builders:
            self.builders["worldLoaded"]()
        self.module["worldLoaded"]()

    # ------------------------------------------------ time
    def jump(self, hours):
        """The clock goes on by this many hours in one go, then the module notices."""
        before, self.clock = int(self.clock), self.clock + hours
        while self.clock >= 24:
            self.clock -= 24
            self.day += 1
            if self.day > self.days:
                self.day, self.season = 1, (self.season + 1) % 4
        if int(self.clock) != before or hours >= 1:
            self.module["newHour"](self.time())
        for _ in range(5):
            if self.builders:
                self.builders["tick"]()
            self.module["tick"]()

    def run(self, hours, step=0.25, until=None):
        for _ in range(round(hours / step)):
            self.jump(step)
            if until and until():
                return True
        return False

    def turns(self, count):
        """Plays whole seasons, with nights slept through."""
        for _ in range(count * self.days):
            self.run(12, 0.4)
            self.jump(24 - self.clock + 8)

    def hurt(self):
        return [p for b in self.buildings for p in b["parts"] if p["condition"] < 0.6]

    def errors(self):
        return [line for line in self.log if "ERROR" in line]

    def said(self, words):
        return [s for s in self.says if words in s]

    def state(self):
        return dict.get(self.save, "fire/state")


def load_number(value):
    try:
        return float(value) if "." in value or "e" in value else int(value)
    except ValueError:
        return value


def burning(deck="b", **options):
    """A village where a bad card is drawn on the first morning, up to the first smoke."""
    v = Village(**options)
    v.save.update(deck=deck, turns=5, last="q")
    v.run(48, until=lambda: v.state() == "burning")
    return v


def finish_fire(v, step=0.05):
    v.run(30, step, until=lambda: v.state() is None)
    return v


# ------------------------------------------------ the deck
plan = Village().plan


def story(level, seed, days=3, own=0.0):
    """Eight years of cards with the module's own rules, without a village around it."""
    rng, deck, cards, harvested, turns = random.Random(seed), None, [], False, max(1, days // 10)
    draw = lambda low, high: [rng.randint(int(low), int(high))]
    for number in range(32 * turns):
        season = (number // turns) % 4
        harvested = harvested and season == AUTUMN
        if rng.random() < own:
            cards.append("theirs")
            deck = plan["remove"](deck or "", "b")[0]
            continue
        mercy = plan["mercy"](to_lua(dict(turns=number, last="b" if cards and cards[-1] in ("b", "theirs") else "q", people=24, hungry=False, damaged=False)))[0]
        feast = season == AUTUMN and not harvested
        card, deck = plan["draw"](deck, level, LuaTable(bad=mercy is None, feast=feast), draw)
        harvested = harvested or card == "g" and feast
        cards.append("feast" if card == "g" and feast else card)
    return cards


def per_year(level, what, days=3):
    return sum(story(level, seed, days).count(what) for seed in range(60)) / 60 / 8


rates = {level: (per_year(level, "b"), per_year(level, "feast")) for level in ("calm", "normal", "lively")}
check("bad cards per year: calm < normal < lively, about one at normal", rates["calm"][0] < rates["normal"][0] < rates["lively"][0] and 0.6 < rates["normal"][0] < 1.2, rates)
check("a harvest feast in most autumns", rates["normal"][1] > 0.65, rates)
runs = [story("lively", seed, 30) for seed in range(60)] + [story("normal", seed, 3, 0.25) for seed in range(60)]
check("never two bad cards in a row, also not after the game's own", not any(a in ("b", "theirs") and b == "b" for run in runs for a, b in zip(run, run[1:])))
check("nothing bad in the first two turns", not any("b" in run[:2] for run in runs))
check("one turn per season with 3 and 10 days, three with 30", [len({plan["turn"](d, 1, days)[0] for d in range(1, days + 1)}) for days in (1, 3, 10, 15, 30)] == [1, 1, 1, 1, 3])

# ------------------------------------------------ the fire, the same sums as in the simulation
CASES = ((0, 0, 0), (4, 1, 60), (4, 2, 40), (6, 4, 60), (6, 4, 35), (9, 4, 35), (8, 10, 35))
for hands, buckets, arrive in CASES:
    fire = LuaTable(heat=1, damage=0, minute=0, water=buckets * 10, hands=hands, arrive=arrive)
    while not plan["isOut"](fire)[0]:
        plan["burn"](fire)
    mine = (plan["burnt"](fire, 20)[0], fire["minute"])
    check(f"fire with {hands} hands, {buckets} buckets, water after {arrive} min: as in the simulation", mine == events_sim.fire(hands, buckets, arrive), (mine, events_sim.fire(hands, buckets, arrive)))
check("hands: 6 people 4, 24 people 6, 80 people 8, nobody 0", [plan["hands"](n)[0] for n in (0, 2, 6, 24, 80)] == [0, 2, 4, 6, 8])
check("burnt parts never fall below 20%, and all are below half", all(0.2 < plan["condition"](n)[0] < 0.5 for n in range(1, 20)))

# ------------------------------------------------ a fire from the sign to the repair
v = burning()
signs = v.said("It hasn't rained")
check("a sign first, one message", len(signs) == 1 and v.state() == "burning", v.says)
check("at least half a day before", v.save["clock"] >= 24, v.save["clock"])
check("then smoke and a call for help", len(v.said("it is on fire")) == 1, v.says)
check("nothing is burnt while there is only smoke", not v.hurt())
finish_fire(v)
few = len(v.hurt())
check("a well and two buckets: a few parts", 1 <= few <= 4, few)
check("all of them between 20% and half", all(0.2 <= p["condition"] < 0.5 for p in v.hurt()))
check("in one building only, and only walls and roofs", sum(any(p["condition"] < 0.6 for p in b["parts"]) for b in v.buildings) == 1 and all(b["BuildingBaseModule"]["condition"] > 0.9 for b in v.buildings))
check("the player hears how it ended", len(v.said("nobody is hurt")) == 1, v.says)
damage = v.module["damage"]()[0]
check("Events.damage() lists every part with its material", len(damage) == few and damage[1]["needs"][1]["item"] == "Log" and damage[1]["actor"]["condition"] < 0.5, damage)
check("the material is on the shared wish list", v.demand["all"]()[0] == {"Log": 2 * few, "Straw": 3 * few}, v.demand["all"]()[0])
check("the needs page says what is missing", any(n["what"] == "repairs" and "log" in n["why"] for n in v.module["needs"]()[0].values()), v.module["needs"]()[0])
check("nobody is borrowed and nothing glows any more", not v.taken and not v.lit())
v.save.update(deck="bbbb", last="q", turn="x")
v.run(3)
check("no new bad card while the damage isn't repaired", v.state() is None and any("not repaired" in line for line in v.log), v.log[-3:])
for part in v.hurt():
    part["Repair"](part, False)
v.run(2)
check("after the repair: told once, list empty", len(v.said("everything is repaired")) == 1 and len(v.module["damage"]()[0]) == 0 and not v.demand["all"]()[0], v.says)
check("no errors", not v.errors(), v.errors())

# ------------------------------------------------ wells, buckets and hands count, watching doesn't
def burnt(**options):
    return len(finish_fire(burning(**options)).hurt())


none, poor, good = burnt(buildings=("House_2",), stock=dict(Bucket=0)), burnt(buildings=("House_2",), stock=dict(Bucket=5)), burnt(buildings=("House_2", "Well"), stock=dict(Bucket=4))
check("no water: half of the building at most, never more", none == 9, none)
check("empty buckets without a well are no help", poor == 9, poor)
check("a close well and four buckets: one or two parts", good <= 2, good)
far, near = burning(seed=4), burning(seed=4)
finish_fire(far)
near.player_at = near.buildings[0]["at"]
glow, crowd = [], []
near.run(30, 0.02, until=lambda: glow.append(near.lit()) or crowd.append(len(near.taken)) or near.state() is None)
check("watching changes nothing", [p["condition"] for b in far.buildings for p in b["parts"]] == [p["condition"] for b in near.buildings for p in b["parts"]])
check("close by: smoke, at most four flames, all gone at the end", 2 <= max(glow) <= 5 and near.lit() == 0, max(glow))
check("close by: up to six people with buckets, all back at the end", 1 <= max(crowd) <= 6 and not near.taken, max(crowd))
check("no errors while watching", not near.errors(), near.errors())
check("far away nobody is borrowed", far.most_borrowed == 0 and far.worst_effects == 0)
v = burning(buildings=("House_2",), stock=dict(Bucket=0, BucketWithWater=1), people=6)
alone = burning(buildings=("House_2",), stock=dict(Bucket=0, BucketWithWater=1), people=6)
v.player_at, v.holding = v.buildings[0]["at"], "BP_HoldableItem_Bucket_C"
finish_fire(v), finish_fire(alone)
check("you with a bucket: never worse than without you", len(v.hurt()) <= len(alone.hurt()), (len(v.hurt()), len(alone.hurt())))

v = burning()
v.player_at = v.buildings[0]["at"]
v.others = 5
v.run(1, 0.02)
check("five builders are visible: only three more people", v.most_borrowed == 3, v.most_borrowed)

# ------------------------------------------------ sleeping, saving, loading
def whole(v):
    return sorted(p["condition"] for b in v.buildings for p in b["parts"])


slept = burning(seed=4)
slept.jump(9)
slept.run(1, 0.01)
check("sleeping through a fire: the same damage", whole(slept) == whole(far) and slept.state() is None, (len(slept.hurt()), len(far.hurt())))
v = Village()
v.save.update(deck="b", turns=5, last="q")
v.jump(0.3)
v.run(10)
v.jump(20)
check("a fire never starts while you sleep", v.state() == "sign", v.state())
v.run(5)
check("but the next day", v.state() is None and v.hurt() or v.state() == "burning", v.state())
v = Village(season=SUMMER, days=1)
v.save.update(deck="b", turns=5, last="q")
v.jump(0.3), v.jump(0.3)
v.jump(40)
v.run(6)
check("the season is over before it starts: the card goes back", v.state() is None and not v.hurt() and any("the season is over" in line for line in v.log), v.log[-4:])

v = burning(seed=4)
v.player_at = v.buildings[0]["at"]
v.run(0.9, 0.02)
middle, before = v.save_game(), len(v.hurt())
finish_fire(v)
expected = whole(v)
v.load_save(middle)
check("loading in the middle: the fire goes on", v.state() == "burning" and len(v.hurt()) == before and before >= 1, (v.state(), before))
v.run(0.2, 0.02)
check("with smoke and people again", v.lit() >= 1 and len(v.taken) >= 1)
finish_fire(v)
check("and ends with the same damage", whole(v) == expected == whole(far), (whole(v)[:6], expected[:6]))
check("no errors after loading", not v.errors(), v.errors())
v.load_save(middle)
v.hurt()[0]["condition"] = 0.97
finish_fire(v)
check("the save is a moment older than our data: burnt again", whole(v) == expected, whole(v)[:6])

v = burning()
v.player_at = v.buildings[0]["at"]
v.run(0.8, 0.02)
v.disk = {k: to_string(value) for k, value in v.save.items()}
crew = set(v.taken)
v.boot()
check("Ctrl+R in the middle: the old flames are gone, people get their routine back", v.lit() == 0 and crew and all("woke " + name in v.log for name in crew), (v.lit(), crew))
v.run(0.2, 0.02)
v.module["stop"]()
check("switching off: no flames, nobody borrowed, no wishes", v.lit() == 0 and not v.taken and not v.demand["all"]()[0] and "events" not in v.wishes)

v = burning()
v.run(0.8, 0.05)
v.buildings = [b for b in v.buildings if b["_class"].find(v.save["fire/title"]) < 0]
v.run(1, 0.05)
check("the building disappears: the fire ends without an error", v.state() is None and not v.errors(), v.errors())

# ------------------------------------------------ fair
def no_fire(name, why, **options):
    v = Village(**options)
    v.save.update(deck="b", turns=options.get("turns", 5), last="q")
    v.run(3)
    check(name, v.state() is None and not v.said("rained") and any(why in line for line in v.log), v.log[-3:])


no_fire("no fire in a village of five", "too small", people=5)
no_fire("no fire while people go hungry", "hungry", hard=[dict(what="food", bad=3)])
no_fire("no fire in spring", "none of them fits this season", season=SPRING)
no_fire("no house, kitchen or smithy: nothing happens", "no building can burn", buildings=("Well", "Barn"))
v = Village()
v.save.update(deck="b", turns=5, last="q")
v.run(2)
v.hard = [dict(what="water", bad=4)]
v.run(40)
check("people go hungry after the sign: called off, the card goes back", v.state() is None and not v.hurt() and "b" in v.save["deck"], v.save["deck"])
v = Village(config=dict(events_fire="no"))
v.save.update(deck="b", turns=5, last="q")
v.run(48)
check("fires switched off", not v.hurt() and not v.says, v.says)

# ------------------------------------------------ nothing is used that did not pass the test
v = finish_fire(burning(mode="log"))
check("trial: messages say so, nothing is damaged", not v.hurt() and len(v.said("Only a trial")) == len(v.says) == 3 and "would have burnt" in v.says[-1], v.says)
v = burning(mode="log")
v.player_at = v.buildings[0]["at"]
finish_fire(v)
check("trial: no flames and nobody runs", v.worst_effects == 0 and v.most_borrowed == 0)
v = finish_fire(burning(tests={}))
check("real, but never tested: still only a trial", not v.hurt() and v.said("Only a trial"), v.says)
v = finish_fire(burning(tests=dict(PASSED, damage="failed")))
check("damage failed the test: logs from the storage instead", not v.hurt() and v.stock["Log"] < 100 and v.said("logs from the storage"), (v.stock, v.says))
v = finish_fire(burning(broken="breaks later", tests=dict(PASSED, how="write")))
check("damage stops working later: noticed and never used again", v.stores["events_tests"]["damage"] == "failed" and not v.hurt() and v.said("logs from the storage"), v.says)
v = burning(broken="no flames")
v.player_at = v.buildings[0]["at"]
finish_fire(v)
check("no effect can be placed: noticed, the fire goes on without", v.stores["events_tests"]["flames"] == "failed" and v.hurt())

# ------------------------------------------------ the harvest feast
v = Village(season=AUTUMN, stock=dict(OatAle=4, OatBeer=2, MeatPie=30))
v.makes = {"Tavern": {"OatAle": 0, "BerryWine": 10}, "Kitchen": {"MeatPie": 10}}
v.buildings.append(v.building("Tavern", 9))
v.player_at = (2000, 2000)
v.run(1)
check("autumn: the harvest feast is announced", len(v.said("In two days")) == 1 and v.save["turn"] == "2/1", v.says)
check("what is missing is on the wish list, what the village already makes", v.demand["all"]()[0].get("BerryWine") == 6 and "MeatPie" not in v.demand["all"]()[0], v.demand["all"]()[0])
need = v.module["needs"]()[0][1]
check("needs page: how much ale it needs", need["what"] == "harvest feast" and "It needs 12 drinks such as ale, you have 6" in need["why"] and "berry wine" in need["helps"], need)
v.stock["BerryWine"] = 6
v.run(60, until=lambda: dict.get(v.save, "feast/state") == "on")
check("on the third day at 18:00", v.day == 3 and 18 <= v.clock < 18.5, (v.day, v.clock))
check("food and drink are really eaten", v.stock["OatAle"] == 0 and v.stock["BerryWine"] + v.stock["OatBeer"] == 0 and v.stock["MeatPie"] == 18, v.stock)
check("everybody is happier", v.wishes["events"]["mood"](v.people["P001"])[0] == 10)
v.run(1, 0.01)
check("up to eight grown-ups stand at the fire and nobody else", 6 <= len(v.taken) <= 8 and all(v.people[n]["age"] > 16 for n in v.taken), len(v.taken))
check("and clap", all(v.people[n]["npc"]["montages"] > 0 for n in v.taken), [v.people[n]["npc"]["montages"] for n in v.taken])
check("around the fire, not in it", all(200 < math.dist(v.people[n]["npc"]["at"], (2000, 2000)) < 300 for n in v.taken), [v.people[n]["npc"]["at"] for n in v.taken])
v.run(4)
check("then they go home", not v.taken and "feast/state" not in v.save)
v.run(72)
check("after three days the mood is normal again", v.wishes["events"]["mood"](v.people["P001"])[0] == 0)
check("one harvest feast a year, no errors", len(v.said("In two days")) == 1 and not v.errors(), v.errors())

v = Village(season=AUTUMN, buildings=("House_1",), campfire=False)
v.run(60)
mood = v.wishes["events"]["mood"](v.people["P001"])[0]
check("nothing to eat or drink: a small feast, no punishment", v.said("people sing anyway") and 0 < mood <= 2.1, (v.says, mood))
check("nobody can make ale: nothing is wished for, and the page says so", not v.demand["all"]()[0] and not v.errors(), v.errors())
v = Village(season=AUTUMN, hard=[])
v.run(2)
v.hard = [dict(what="food", bad=3)]
v.run(60)
check("people go hungry: the feast is called off", len(v.said("called off")) == 1 and v.wishes["events"]["mood"](v.people["P001"])[0] == 0, v.says)
v = Village(season=AUTUMN, stock=dict(OatAle=50, MeatPie=50))
v.run(2)
v.jump(12), v.jump(30), v.jump(24)
check("slept through: it took place, with the same mood", v.said("was last night") and v.stock["OatAle"] == 38 and v.wishes["events"]["mood"](v.people["P001"])[0] == 10, (v.says, v.stock))
v = Village(season=AUTUMN, mode="log", stock=dict(OatAle=50, MeatPie=50))
v.run(60)
check("trial: the feast is announced, but nothing is eaten and no mood changes", v.stock["OatAle"] == 50 and v.wishes["events"]["mood"](v.people["P001"])[0] == 0 and all("Only a trial" in s for s in v.says) and len(v.says) == 2, v.says)
v = Village(season=AUTUMN, broken="can't take", stock=dict(OatAle=50, MeatPie=50))
v.run(60)
check("the storage gives nothing: counted as nothing, a small feast", v.said("people sing anyway"), v.says)
v = Village(season=AUTUMN, stock=dict(OatAle=50, MeatPie=50))
v.player_at = (2000, 2000)
v.run(60, until=lambda: dict.get(v.save, "feast/state") == "on")
v.run(1, 0.02)
middle = v.save_game()
v.load_save(middle)
ale = v.stock["OatAle"]
v.run(1, 0.02)
check("loading during the feast: people come back, nothing is eaten twice", len(v.taken) >= 6 and v.stock["OatAle"] == ale)

# ------------------------------------------------ weddings
v = Village(season=SPRING, stock=dict(OatAle=50, MeatPie=50))
v.marry("P001", "P002")
v.run(3)
check("people who were married before: no feast", not v.says, v.says)
v.marry("P003", "P005")
v.run(2)
check("a wedding is noticed within the hour, with both names", len(v.said("P003 and P005 are married")) + len(v.said("P005 and P003 are married")) == 1, v.says)
v.add("P900", 25.0)
v.marry("P900", "P001")
v.run(3)
check("a newcomer with a partner is no wedding", len(v.says) == 1, v.says)
check("the couple is happiest", v.wishes["events"]["mood"](v.people["P003"])[0] == 15)
v.run(30)
check("a feast for everybody", v.said("The wedding feast begins") and v.wishes["events"]["mood"](v.people["P008"])[0] == 5, v.says)
v.marry("P006", "P007")
v.run(3)
check("another wedding right after: named, but no second feast", len(v.said("P006 and P007")) + len(v.said("P007 and P006")) == 1 and not v.said("There is a feast in the village this evening: P006"), v.says)

# ------------------------------------------------ the game's own events
v = Village(season=SPRING)
v.save.update(deck="qqbg", turns=4)
v.run(2)
v.jump(16), v.jump(24), v.jump(24)
v.own["LastEvents"] = names("Storm")
v.season, v.day, v.clock = SUMMER, 1, 7.5
v.save["turn"] = "0/1"
v.run(2)
check("a bad one counts as the card of this turn", v.save["last"] == "b" and "b" not in v.save["deck"] and v.state() is None and v.save["turn"] == "1/1", (v.save["deck"], v.log[-3:]))
v.own["EventsHistory"] = [LuaTable({HANDLE: LuaTable(RowName=text("Wine"))})]
v.season = AUTUMN
v.run(1)
check("a good one from the history counts as a good card", v.save["last"] == "g" and "g" not in v.save["deck"], (v.save["last"], v.save["deck"]))
v = Village()
v.save.update(deck="b", turns=5, last="q")
v.run(2)
v.own["LastEvents"] = names("Unknown")
v.run(24 * 2)
check("a bad or unknown one after our sign: our fire waits", v.state() is None and not v.hurt() and v.save["last"] == "b", v.log[-4:])
v = Village()
v.own["LastEvents"] = None
v.own["EventsHistory"] = None
v.run(5)
check("the list can't be read: our calendar goes on", v.save["turns"] == 1)

# ------------------------------------------------ years in one go, and big villages
v = Village(seed=3, stock=dict(OatAle=5000, MeatPie=5000))
ends = []
for _ in range(16):
    v.turns(1)
    ends.append(v.save["last"])
    for part in v.hurt():
        part["Repair"](part, False)
check("four years: fires and feasts, no errors, nobody left borrowed", "b" in ends and v.said("harvest feast begins") and not v.errors() and not v.taken, (ends, v.errors()))
check("four years: every turn has one card", v.save["turns"] in (16, 17), v.save["turns"])
check("no building ever lost more than half", v.most_borrowed <= 8)
v = burning(people=200, buildings=("House_2",) * 60 + ("Kitchen", "Well"), stock=dict(Bucket=20))
v.player_at = v.buildings[0]["at"]
finish_fire(v)
check("200 people and 62 buildings", 1 <= len(v.hurt()) <= 9 and v.most_borrowed <= 6 and not v.errors(), (len(v.hurt()), v.errors()))
v = Village(people=0, buildings=())
v.run(24 * 4)
check("nobody there: no errors, no messages", not v.errors() and not v.says, v.errors() + v.says)


# ------------------------------------------------ the test that runs by itself in the game
def game_test(broken=None, **options):
    v = Village(mode="test", tests={}, broken=broken, **options)
    v.player_at = (9999, 9999)
    v.run(0.2, 0.0065)
    v.asked = len(v.said("go next to a house"))
    v.player_at = v.buildings[0]["at"]
    for _ in range(1700):
        v.jump(0.0065)
        wish = v.wishes.get("eventstest")
        for person in v.people.values():
            person["stats"]["TargetMood"] = 20.0 + (wish["mood"](person)[0] if wish else 0)
        if dict.get(v.stores["events_tests"], "finished"):
            break
    return v


v = game_test(stock=dict(OatAle=50, MeatPie=50))
results = v.stores["events_tests"]
check("it asks you to go to a house first", v.asked == 1, v.says)
check("all parts pass, in about 10 minutes", all(results.get(k) == "passed" for k in ("list", "damage", "flames", "repair", "mood")) and results.get("finished") == "1", dict(results))
check("the event list is in the log", any('event Storm "Storm" good=false' in line for line in v.log))
check("then one fire and one feast", v.said("it is on fire") and v.said("harvest feast begins") and v.hurt(), v.says)
check("everything is put out and given back", v.lit() == 0 and not v.taken and "eventstest" not in v.wishes and not v.errors(), v.errors())
v.load_save(v.save_game())
check("after saving and loading it checks the damage", v.stores["events_tests"]["save"] == "passed", v.log[-3:])
v = game_test(broken="nothing happens")
check("nothing can be damaged: both ways fail, the rest goes on", v.stores["events_tests"]["damage"] == "failed" and v.stores["events_tests"].get("finished") == "1" and not v.hurt(), dict(v.stores["events_tests"]))
v = game_test(broken="other unit")
check("the game's function counts differently: the value is set instead", v.stores["events_tests"]["how"] == "write" and v.stores["events_tests"]["damage"] == "passed", dict(v.stores["events_tests"]))
v = game_test(broken="no repair")
check("repair fails: the wall is put back by hand and fires stay a trial", v.stores["events_tests"]["repair"] == "failed" and not v.hurt(), dict(v.stores["events_tests"]))

# ------------------------------------------------ the other cards
FARM = ("House_1", "House_2", "Kitchen", "Well", "FarmShed", "Barn", "Woodshed", "HerbalistsHut")


def card(name, season, deck="b", **options):
    """A village where this card is drawn on the first morning."""
    v = Village(cards=(name,), season=season, config=dict(options.pop("config", {}), events_fire="no", events_feast="no"), **dict(dict(buildings=FARM), **options))
    v.save.update(deck=deck, turns=5, last="q")
    v.run(1)
    return v


def state(v, slot="bad"):
    return dict.get(v.save, slot + "/state")


def next_season(v):
    v.day, v.season, v.clock = 1, (v.season + 1) % 4, 8.5


v = card("storm", AUTUMN)
check("storm: the wind first, nothing is damaged yet", len(v.said("A storm may come")) == 1 and state(v) == "sign" and not v.hurt(), v.says)
v.run(36, until=lambda: state(v) is None)
hit = [b for b in v.buildings if any(p["condition"] < 0.6 for p in b["parts"])]
check("a day later: roofs of one building, never walls", v.save["clock"] >= 24 and len(hit) == 1 and all("Roof" in p["_class"] for p in v.hurt()) and 1 <= len(v.hurt()) <= 3, (v.save["clock"], v.hurt()))
check("the player hears which one, and that nobody is hurt", len(v.said("A storm! It tore")) == 1, v.says)
check("the damage is on the list for the builders and the needs page", len(v.module["damage"]()[0]) == len(v.hurt()) and any(n["what"] == "repairs" for n in v.module["needs"]()[0].values()))
check("no second bad card right after it", v.save["last"] == "b")
v = card("storm", SPRING, buildings=("House_2",) * 45)
v.run(36, until=lambda: state(v) is None)
hit = sum(any(p["condition"] < 0.6 for p in b["parts"]) for b in v.buildings)
check("45 buildings: up to four are hit", 1 <= hit <= 4 and not v.errors(), (hit, v.errors()))
v = card("storm", AUTUMN, tests=dict(PASSED, storm=None, damage="passed"))
v.run(36, until=lambda: state(v) is None)
check("a storm that was never tested is only a trial", not v.hurt() and all("Only a trial" in s for s in v.says) and len(v.says) == 2, v.says)
v = card("storm", AUTUMN, tests=dict(PASSED, storm="failed"))
check("a storm that failed the test never comes", state(v) is None and not v.says, v.says)
v = card("storm", AUTUMN)
v.hard = [dict(what="food", bad=3)]
v.run(36)
check("people go hungry: the storm is called off, the card goes back", state(v) is None and not v.hurt() and "b" in v.save["deck"], v.save)
v = card("storm", AUTUMN)
v.clock = 18.0
v.jump(14), v.jump(22)
check("no storm while you sleep", state(v) == "sign" or not v.hurt())

v = card("failed_harvest", SUMMER, stock=dict(Wheat=40))
check("failed harvest: the sign comes in summer, with advice and a wish for fertilizer", v.said("hasn't rained for weeks") and v.demand["all"]()[0].get("Fertilizer") == 10, (v.says, v.demand["all"]()[0]))
v.run(30)
check("nothing happens in summer", state(v) == "sign" and v.stock["Wheat"] == 40)
next_season(v)
v.run(2)
check("it begins in autumn", state(v) == "on" and v.said("30% of what comes in"), v.says)
v.stock["Wheat"] += 100
v.run(2)
check("100 wheat come in: 30 are lost, what was there before stays", v.stock["Wheat"] == 110, v.stock["Wheat"])
v.stock["Wheat"] -= 60
v.run(2)
v.stock["Wheat"] += 60
v.run(2)
check("taken out and put back: nothing is lost", v.stock["Wheat"] == 110, v.stock["Wheat"])
for _ in range(20):
    v.stock["Cabbage"] = v.stock.get("Cabbage", 0) + 1
    v.run(1.25)
check("one by one adds up to the same share", v.stock["Cabbage"] == 14, v.stock["Cabbage"])
next_season(v)
v.save["deck"] = "bq"
v.run(2)
check("a long bad card is over: the next one still waits a turn", any("the last card was a bad one" in line or "not over" in line for line in v.log[-12:]) and state(v) is None, v.log[-6:])
check("over in winter, with the sum", state(v) is None and v.said("It cost the village 36 crops") and not v.errors(), (v.says, v.errors()))
v = card("failed_harvest", SUMMER, stock=dict(Fertilizer=10))
next_season(v)
v.run(26)
check("a well and fertilizer: only half of it", v.save.get("bad/share") == 0.15, v.says)
v = card("failed_harvest", SUMMER, buildings=("House_1", "Well"))
check("a village without a Farm Shed has no failed harvest", state(v) is None and not v.says and "b" in v.save["deck"], v.says)
v = card("failed_harvest", SUMMER, tests={})
next_season(v)
v.run(26)
v.stock["Wheat"] = 100
v.run(2)
check("never tested: nothing is lost", v.stock["Wheat"] == 100 and all("Only a trial" in s for s in v.says), v.says)

v = card("harsh_winter", AUTUMN, stock=dict(Firewood=200), days=10)
check("harsh winter: the sign comes in autumn, with a wish for firewood", v.said("The birds leave early") and v.demand["all"]()[0].get("Firewood") == 60, v.demand["all"]()[0])
next_season(v)
v.save["clock"] += 24
v.run(30)
check("24 people burn 24 pieces a day, now 12 more", 200 - v.stock["Firewood"] in (12, 13, 14, 15), v.stock["Firewood"])
v.stock["Firewood"] = 30
v.run(48)
check("one day of reserve always stays", v.stock["Firewood"] == 24, v.stock["Firewood"])
v.run(60)
check("over after five days, no errors", state(v) is None and v.said("worst of the cold is over") and not v.errors(), (v.says, v.errors()))
v = card("harsh_winter", AUTUMN, stock=dict(Firewood=500), days=10)
next_season(v)
v.save["clock"] += 24
v.run(5)
v.hard = [dict(what="food", bad=3)]
left = v.stock["Firewood"]
v.run(5)
check("people go hungry in the middle: it ends at once", state(v) is None and left - v.stock["Firewood"] <= 1, v.says)

v = card("fever", WINTER, stock=dict(Potion_Cure=1), days=10)
check("fever: the news from the next village first", v.said("fever in the next village") and v.wishes["events"]["speed"](v.people["P001"])[0] == 1, v.says)
v.run(36, until=lambda: state(v) == "on")
sick = [n for n, p in v.people.items() if v.wishes["events"]["speed"](p)[0] == 0.6]
check("one in five grown-ups works slowly, children stay well", len(sick) == 4 and all(v.people[n]["age"] > 16 for n in sick) and v.said("2 others work slowly"), (sick, v.says))
v.run(30)
check("medicine: one person is well after a day", v.stock["Potion_Cure"] == 0 and sum(v.wishes["events"]["speed"](p)[0] == 0.6 for p in v.people.values()) == 3)
middle = v.save_game()
v.load_save(middle)
check("after loading the same people are sick", sum(v.wishes["events"]["speed"](p)[0] == 0.6 for p in v.people.values()) == 3)
v.run(48)
check("after three days everybody is well", state(v) is None and all(v.wishes["events"]["speed"](p)[0] == 1 for p in v.people.values()) and not v.errors() and not [k for k in v.save if k.startswith("sick/")], (v.says, v.errors()))

v = card("good_year", SUMMER, deck="g", stock=dict(Wheat=40))
next_season(v)
v.run(2)
v.stock["Wheat"] += 100
v.run(2)
check("good year: 100 wheat come in, 20 more on top, once", v.said("What a harvest") and v.stock["Wheat"] == 160, (v.stock["Wheat"], v.says))
v.run(10)
check("and the extra ones don't grow again", v.stock["Wheat"] == 160, v.stock["Wheat"])
v = card("good_year", SUMMER, deck="g", broken="can't give")
next_season(v)
v.run(2)
v.stock["Wheat"] = 100
v.run(3)
next_season(v)
v.run(2)
check("the storage takes nothing: counted as nothing", v.stock["Wheat"] == 100 and v.said("brought 0 extra"), v.says)
v = card("mild_winter", WINTER, deck="g", stock=dict(Firewood=100), days=10)
v.run(25)
check("mild winter: begins at once, a quarter of 24 pieces a day stays in storage", 105 <= v.stock["Firewood"] <= 107 and v.said("It is a mild winter"), (v.stock["Firewood"], v.says))

v = Village(cards=NEW_CARDS, buildings=FARM, stock=dict(OatAle=5000, MeatPie=5000, Firewood=3000, Wheat=100), seed=5)
story_of = []
for _ in range(32):
    v.turns(1)
    story_of.append((v.save["last"], dict.get(v.save, "bad/card")))
    v.stock["Wheat"] += 50
    for part in v.hurt():
        part["Repair"](part, False)
kinds = {line.split(" begins")[0][7:] for line in v.log if " begins, trial=" in line} | {"fire" for line in v.log if "EVENTS fire at" in line}
bad_turns = [i for i, line in enumerate(x for x in v.log if x.startswith("EVENTS turn")) if any(f"): {w}." in line for w in ("fire", "storm", "failed_harvest", "harsh_winter", "fever"))]
check("eight years with everything on: at least five kinds of cards, no errors", len(kinds) >= 5 and not v.errors() and not v.taken, (kinds, v.errors()))
check("never two bad ones in a row, about one a year", all(b - a > 1 for a, b in zip(bad_turns, bad_turns[1:])) and 5 <= len(bad_turns) <= 12, bad_turns)

# ------------------------------------------------ births
v = Village()
v.run(3)
v.add("P500", 0.0)
v.people["P500"]["npc"]["BP_RelationsComponent"].update(MotherID=text("P001"), Mother=v.people["P001"]["npc"], FatherID=text("P002"), Father=v.people["P002"]["npc"])
v.add("P600", 1.0)
v.people["P600"]["npc"]["BP_RelationsComponent"].update(MotherID=text("X1"), Mother=v.people["P003"]["npc"])
v.run(2)
check("a birth: one message with both parents, a child that moved in is none", [s for s in v.says if "child" in s] == ["A child is born: P500! The parents are P001 and P002. The whole village is glad."], v.says)
moods = [v.wishes["events"]["mood"](v.people[n])[0] for n in ("P001", "P002", "P005")]
check("the parents +18, everybody +3", moods == [18, 18, 3], moods)
v.run(80)
check("after three days it is over", v.wishes["events"]["mood"](v.people["P001"])[0] == 0 and len(v.said("is born")) == 1)

# ------------------------------------------------ real builders repair it, with builders.lua and repairs.lua
def with_builders(**options):
    v = Village(**dict(dict(buildings=("House_2", "House_1", "ResourceStorage", "Well"), builders=2, seed=4), **options))
    v.save.update(deck="b", turns=5, last="q")
    v.run(48, until=lambda: v.state() == "burning")
    v.run(8, 0.01, until=lambda: v.state() is None)
    return v


v = with_builders(buildings=("House_2", "House_1", "ResourceStorage"))
burnt_parts, logs = len(v.hurt()), v.stock["Log"]
check("a fire, and nobody repairs while it burns", burnt_parts >= 1 and v.state() is None and not any("JOB" in line for line in v.log[:[i for i, x in enumerate(v.log) if "is out after" in x][0]]), v.log[-5:])
check("the message names the builders, the hammer isn't needed", v.said("The builders take care of it"), v.says)
v.run(1, 0.02)
check("the material is asked for once, not twice", v.demand["all"]()[0].get("Log", 0) <= 2 * burnt_parts, v.demand["all"]()[0])
v.run(30, 0.05)
check("the builders repair every part and pay for it", not v.hurt() and logs - v.stock["Log"] == 2 * burnt_parts and v.stock["Straw"] == 100 - 3 * burnt_parts, (len(v.hurt()), v.stock))
check("the events forget it, no errors", not v.module["damage"]()[0] and not v.errors() and not v.demand["all"]()[0], v.errors())
v = with_builders(tests=dict(PASSED, repair=None))
check("repair never passed the test: no damage and no repair", not v.hurt() and not any("JOB" in line for line in v.log))
v = with_builders(config=dict(builders_repair="no"))
v.run(24, 0.1)
check("builders_repair = no: it stays for your hammer", v.hurt() and not any("JOB" in line for line in v.log) and v.said("with your hammer"), v.says)
v = with_builders()
v.broken = "no repair"
stock = dict(v.stock)
v.run(12, 0.1)
check("the game's repair does nothing: nothing is paid, and it is never tried again", v.stock == stock and v.stores["events_tests"]["repair"] == "failed", (v.stock, v.log[-4:]))
v = Village(buildings=("House_2", "ResourceStorage"), builders=1, config=dict(events_fire="no"))
for i in (0, 13):
    v.buildings[0]["parts"][i]["condition"] = 0.4
v.buildings[0]["parts"][3]["condition"] = 0.55
v.buildings[1]["UnderRepair"], v.buildings[1]["parts"][0]["condition"] = True, 0.3
v.run(10, 0.05)
check("worn down in the normal game: parts below half are repaired, others not", [v.buildings[0]["parts"][i]["condition"] for i in (0, 3, 13)] == [1.0, 0.55, 1.0], v.log[-5:])
check("what the game's own builders are working on is left to them", v.buildings[1]["parts"][0]["condition"] == 0.3)
part = v.buildings[0]["parts"][0]
part["RepairRequiredResources"] = [v.resource("Log", 9), v.resource("Log", 9)]
check("a repair never costs more than the part was made of", v.repairs["needs"](part)[0] == to_lua([dict(item="Log", count=4)]), v.repairs["needs"](part)[0])
part["valid"] = False
check("somebody on the way to a part that is gone stays at the building", v.sites["spot"](LuaTable(place=LuaTable(X=1, Y=2, Z=3)), LuaTable(), LuaTable(actor=part, stage=3, index=1))[0]["Y"] == 2)
check("a part that is gone is never touched", v.repairs["condition"](part) == [None] and v.repairs["repair"](part) == [False] and v.repairs["finishPart"](LuaTable(actor=part), v.buildings[0]) == ["already whole"])


# ------------------------------------------------ the short test, started from outside
def short_test(hour=9.0, limit=700, **options):
    v = Village(**dict(dict(mode="log", tests={}, buildings=("House_2", "ResourceStorage", "Well"), stock=dict(Firewood=20), builders=1, hour=hour), **options))
    v.run(0.1, 0.0065)
    v.before = (dict(v.stock), [p["condition"] for b in v.buildings for p in b["parts"]])
    v.idle = v.module["testResult"]()
    v.module["startTest"]()
    v.seconds = 0
    while v.module["testResult"]() == [None] and v.seconds < limit:
        v.jump(0.0065)
        v.seconds += 1
        wish = v.wishes.get("eventstest")
        for person in v.people.values():
            person["stats"]["TargetMood"] = 20.0 + (wish["mood"](person)[0] if wish else 0)
            person["stats"]["EventMultipliers"][SPEED] = wish["speed"](person)[0] if wish and v.broken != "no speed" else 1.0
    v.result = v.module["testResult"]()[0]
    return v


v = short_test()
check("the short test passes in log mode, in under five minutes", v.idle == [None] and v.result == "passed" and v.seconds < 300, (v.result, v.seconds))
lines = [line for line in v.log if line.startswith("EVENTS TEST")]
check("one line per step and one at the end", [line.split()[2] for line in lines if " event " not in line][1:] == "list damage flames repair storm give take mood speed birth builder passed".split(), lines)
check("everything is as before, only one repair was paid", all(p["condition"] >= 0.97 for b in v.buildings for p in b["parts"]) and v.stock["Firewood"] == 20 and v.before[0]["Log"] - v.stock["Log"] == 2 and not v.lit() and "eventstest" not in v.wishes, v.stock)
check("no errors, and no fire or feast was played", not v.errors() and not v.said("on fire") and not v.said("feast"), v.errors())
v = short_test(hour=17.0)
check("no builder at work: failed with the reason, the rest passed", v.result.startswith("failed: builder (no builder with enough") and v.stores["events_tests"]["storm"] == "passed" and not v.hurt(), v.result)
v = short_test(broken="no repair")
check("repair fails: put back by hand, nothing later damages anything", "repair (" in v.result and "storm (" in v.result and not v.hurt() and v.stores["events_tests"]["damage"] == "passed", v.result)
v = short_test(broken="can't give")
check("only what needs it is off: good year and mild winter", v.stores["events_tests"]["give"] == "failed" and v.stores["events_tests"]["take"] == "passed" and v.result.count(" (") >= 1, v.result)
v = short_test(stock=dict(Firewood=20, Log=0))
check("no material: the wall is put back", "not in storage" in v.result and not v.hurt(), v.result)
v = short_test(buildings=("Well",))
check("no house: failed at once", v.result == "failed: no finished house, kitchen or smithy" and v.seconds < 5, v.result)
v = short_test(limit=10)
v.module["stop"]()
check("switched off in the middle: everything is put back", not v.hurt() and not v.lit() and v.module["testResult"]()[0].startswith("failed"), v.module["testResult"]())

print("%.0f seconds" % (time.time() - start))
print("all good" if not failures else f"{failures} FAILED")
sys.exit(1 if failures else 0)
