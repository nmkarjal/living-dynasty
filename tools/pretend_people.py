"""A pretend village for test_balance.py and test_hardtimes.py: villagers, houses and storages that behave like the game's, for
the real people.lua, influence.lua, balance and hard times files."""
import os
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from mini_lua import STRINGS, LuaTable, load, to_lua  # noqa: E402

STRINGS["lower"] = lambda value: [value.lower()]

SCRIPTS = os.path.join(ROOT, "mods", "LivingVillage", "Scripts")
N = load(os.path.join(SCRIPTS, "names.lua"))
SPEED, MOOD = N["ST_Event_CharacterMultipliers"]["WorkingSpeed"], N["ST_Event_CharacterMultipliers"]["Mood"]
# The same file with hardly any pause between two rounds, so that months go by quickly. test_balance.py uses the real one.
QUICK = os.path.join(tempfile.mkdtemp(), "people.lua")
with open(os.path.join(SCRIPTS, "people.lua"), encoding="utf-8") as real, open(QUICK, "w", encoding="utf-8") as quick:
    source = real.read()
    assert "TICKS_BETWEEN_ROUNDS = 150" in source
    quick.write(source.replace("TICKS_BETWEEN_ROUNDS = 150", "TICKS_BETWEEN_ROUNDS = 3"))
NEED_FIELD = dict(food="NoFood", water="NoWater", firewood="NoWood")
BUFFER = dict(food="FoodBuffer", water="WaterBuffer", firewood="WoodBuffer")
ITEMS = {  # food, water, wood, servings
    "Meat": (0.09, 0, 0, 1), "RoastedMeat": (0.12, 0, 0, 1), "RyeBread": (0.6, 0, 0, 1), "Berry": (0.01, 0.02, 0, 1), "Pike": (0.67, 0.05, 0, 1),
    "Cabbage": (0.2, 0, 0, 1), "Rot": (0, 0, 0, 1), "BucketWithWater": (0, 0.2, 0, 10), "AppleJuice": (0, 0.5, 0, 1), "Firewood": (0, 0, 8, 1), "Log": (0, 0, 10, 1),
}
DAILY_WOOD = (28, 9, 28, 56)


def text(value):
    return LuaTable(ToString=lambda s: [value])


class Map(LuaTable):
    """A game map: ForEach(key, value), both with get()."""

    def __init__(self, values):
        super().__init__()
        self.values_ = values
        self["ForEach"] = self.each

    def each(self, _self, fn):
        for key, value in list(self.values_.items()):
            fn(LuaTable(get=lambda s, k=key: [text(k)]), LuaTable(get=lambda s, v=value: [v]))
        return []


class People:
    """jobs = list of (job, level). Options: stock, config, level of mood, broken calls."""

    def __init__(self, jobs, stock=None, config=None, mood=0.0, season=0, store=None, per_house=3, quick=False):
        self.config, self.stock = dict(config or {}), dict(stock or {})
        self.says, self.log, self.stores = [], [], store if store is not None else {}
        self.hour, self.day, self.season, self.allowed, self.unreadable = 8, 1, season, {}, set()
        self.save = {}  # what Core.village gives
        self.npcs, self.buildings, self.next_id = {}, {}, 0
        self.feeding, self.works, self.flags_work, self.searches, self.lies = True, True, True, 0, set()
        self.busy, self.quick, self.judged = set(), quick, 0
        for job, level in jobs:
            self.add(job, level, mood, per_house)
        self.modules = {}

    def add(self, job, level=3, mood=0.0, per_house=3, age=30.0):
        self.next_id += 1
        name = f"P{self.next_id:03d}"
        house = self.building(f"House{(self.next_id - 1) // per_house}")
        for buffer in BUFFER.values():
            house.setdefault(buffer, 20.0 * per_house)  # food and water for 16 hours
        stats = LuaTable(Name=text(name), CurrentMood=float(mood), TargetMood=float(mood), Age=age, NoFood=False, NoWater=False, NoWood=False, Dead=False,
                         EventMultipliers=LuaTable({SPEED: 1.0, MOOD: 0.0}), GetSkillLevel=lambda s, skill, out, lv=level: out.put("Level", lv) or [])
        npc = LuaTable(kind="NPC", valid=True, ID=text(name), BP_CharacterStatsComponent=stats, Ownership=0, BehaviorTreeName=text("NPC"), IsStoryNPC=False, HasInfant=False, IsSick=False,
                       ProfessionData=LuaTable({N["ST_Profession"]["Skill"]: 1}), Building=self.building(job) if job else None,
                       BP_RelationsComponent=LuaTable(HouseReference=house, Children=LuaTable(), Siblings=LuaTable(), IsPregnant=False,
                                                       PartnerID=text(""), MotherID=text(""), FatherID=text("")))
        npc["AINPCReference"] = LuaTable(valid=True, GetOut=False, AI_GetOut=lambda s, check, n=name: self.leave(n))
        npc["AI_EnableDeadMethods"] = lambda s, n=name: self.die(n)
        npc["SetIsSick"] = lambda s, sick: s.put("IsSick", sick) or []
        self.npcs[name] = npc
        return name

    def building(self, name):
        return self.buildings.setdefault(name, LuaTable(valid=True, name=name))

    def leave(self, name):
        if self.works:
            self.npcs[name]["AINPCReference"]["GetOut"] = True
            self.npcs[name]["leaving"] = 2
        return []

    def die(self, name):
        if self.works:
            self.npcs[name]["BP_CharacterStatsComponent"]["Dead"] = True
            self.npcs[name]["leaving"] = 1
        return []

    def stats(self, name):
        return self.npcs[name]["BP_CharacterStatsComponent"]

    def speed(self, name):
        return self.stats(name)["EventMultipliers"][SPEED]

    # ------------------------------------------------ the game's side of the modules
    def boot(self, *wanted):
        """A fresh start of the mod, then a loaded village."""
        def valid(thing):
            return [isinstance(thing, LuaTable) and thing.get("valid") is True]

        def attempt(fn, label=None):
            try:
                return [(fn() or [None])[0]]
            except Exception as error:  # like pcall in core.lua
                if label:
                    self.log.append(f"ERROR {label}: {error}")
                return [None]

        def found(name, _self, item, a, b, c, out, count):
            if item in self.unreadable:
                raise KeyError(item)
            out["found"], count["Count"] = self.stock.get(item, 0) > 0 and name == "main", int(self.stock.get(item, 0))
            return []

        manager = LuaTable(valid=True, FoodItemsInOrder=Map({i: self.allowed.get(i, True) for i in ITEMS if ITEMS[i][0] or i == "Rot"}),
                           WaterItemsInOrder=Map({i: self.allowed.get(i, True) for i in ITEMS if ITEMS[i][1]}), WoodItemsInOrder=Map({i: self.allowed.get(i, True) for i in ITEMS if ITEMS[i][2]}),
                           FoodStorageInventory=LuaTable(FindAllItemsOfID_InInventory=lambda *a: found("main", *a)),
                           ResourceStorageInventory=LuaTable(FindAllItemsOfID_InInventory=lambda *a: found("other", *a)))
        self.manager = manager
        details, settings, stats = N["ST_ItemDetails"], N["ST_ItemSettings"], N["ST_ItemStats"]

        def row(_table, name):
            f, w, wood, servings = ITEMS[name]
            return [LuaTable({details["Settings"]: LuaTable({settings["UseCapacity"]: servings > 1, settings["Capacity"]: servings}),
                              details["Stats"]: LuaTable({stats["Food"]: f, stats["Water"]: w, stats["Wood"]: wood})})]

        def villagers():
            self.searches += 1
            return [LuaTable(enumerate(list(self.npcs.values()), 1))]

        core = LuaTable({"log": self.write, "say": lambda t: self.says.append(t) or [], "try": attempt, "isValid": valid,
                         "number": lambda k, d: [self.config.get(k, d)], "text": lambda k, d: [self.config.get(k, d)], "first": lambda c: [manager],
                         "store": lambda n: [self.stores.setdefault(n, LuaTable())], "save": lambda n: [], "village": lambda n: [self.save.setdefault(n, LuaTable())],
                         "saveVillage": lambda n: [], "className": lambda o: ["BP_PlayerCharacter_C" if o["kind"] == "player" else "BP_NPC_C"],
                         "list": lambda a: [a]})
        world = LuaTable(villagers=villagers, buildingName=lambda b: [b["name"]], workplace=lambda npc: [npc["Building"]])
        actors = LuaTable(canTake=lambda n: [n not in self.busy_npcs()])
        found_object = {"StaticFindObject": lambda path: [LuaTable(FindRow=row)], "FName": lambda n: [n]}
        have = {"core": core, "world": world, "names": N, "actors": actors}
        for name in ("people", "influence", "balance_plan", "balance", "hardtimes_plan", "hardtimes_game", "hardtimes_test", "hardtimes"):
            if name.startswith("balance") and "balance" not in wanted or name.startswith("hardtimes") and "hardtimes" not in wanted:
                continue
            path = QUICK if name == "people" and self.quick else os.path.join(SCRIPTS, name + ".lua")
            have[name] = load(path, have, found_object)
        self.modules = {name: have[name] for name in ("balance", "hardtimes") if name in wanted}
        self.lib = have
        self.loaded()
        return self

    def write(self, line):
        self.log.append(line)
        self.judged += line.startswith("HARD hour")
        return []

    def busy_npcs(self):
        return [self.npcs[n] for n in self.busy if n in self.npcs]

    def loaded(self):
        for module in self.modules.values():
            module["worldLoaded"]()

    def tick(self, count):
        for _ in range(count):
            for module in self.modules.values():
                module["tick"]()

    # ------------------------------------------------ time, like vanilla: everybody uses what they need every hour
    def consume(self, hours):
        for column, (need, field) in enumerate(NEED_FIELD.items()):
            daily = DAILY_WOOD[self.season] if need == "firewood" else 30
            scale = 1 if need == "firewood" else 100
            usable = [i for i, v in ITEMS.items() if v[column] > 0 and self.allowed.get(i, True)]
            for npc in list(self.npcs.values()):
                house = npc["BP_RelationsComponent"]["HouseReference"]
                want = daily / 24 * hours
                while house[BUFFER[need]] < want:
                    item = next((i for i in usable if self.stock.get(i, 0) > 0), None) if self.feeding else None
                    if not item:
                        break
                    self.stock[item] -= 1
                    house[BUFFER[need]] += ITEMS[item][column] * ITEMS[item][3] * scale
                npc["BP_CharacterStatsComponent"][field] = (house[BUFFER[need]] < want) == self.flags_work
                house[BUFFER[need]] = max(0.0, house[BUFFER[need]] - want)

    def pass_hours(self, count, each=None, ticks=700, step=1):
        """Lets hours pass. step > 1 = sleeping, the clock jumps. each() runs before every hour."""
        for _ in range(0, count, step):
            if each:
                each()
            self.consume(step)
            for name, npc in list(self.npcs.items()):
                if npc.get("leaving"):
                    npc["leaving"] -= 1
                    if npc["leaving"] <= 0:
                        npc["valid"] = False
                        del self.npcs[name]
            self.hour += step
            new_day = self.hour >= 24
            if new_day:
                self.hour, self.day = self.hour - 24, self.day + 1
            time = to_lua(dict(hour=self.hour, exact=self.hour + 0.0, day=self.day, season=self.season))
            for module in self.modules.values():
                if "newHour" in module:
                    module["newHour"](time)
                if new_day and "newDay" in module:
                    module["newDay"](time)
            judged = self.judged
            for _ in range(ticks // 10):
                self.tick(10)
                if self.judged > judged:
                    break


class Checker:
    def __init__(self):
        self.failures = 0

    def __call__(self, name, ok, detail=""):
        self.failures += not ok
        print(("ok    " if ok else "FAIL  ") + name + ("" if ok else f"   {detail}"))

    def done(self):
        print("all good" if not self.failures else f"{self.failures} FAILED")
        sys.exit(1 if self.failures else 0)
