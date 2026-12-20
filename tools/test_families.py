"""Runs the families module against pretend villagers. Run: python -I tools/test_families.py"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from mini_lua import LuaError, LuaTable, library, load  # noqa: E402

SCRIPTS = os.path.join(ROOT, "mods", "LivingVillage", "Scripts")
failures = 0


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


def obj(cls, **fields):
    o = Obj()
    o.update(_class=cls, **fields)
    return o


def text(value):
    return LuaTable(ToString=lambda self: [value])


class Array(list):
    __hash__ = object.__hash__


class Village:
    """vanilla: "counts" = the game counts down our pregnancies and does the birth, "ignores" = it does nothing for mothers with children."""

    def __init__(self, vanilla="counts", settings=None, luck=0.0, spawn="good"):
        self.vanilla, self.luck, self.spawn = vanilla, luck, spawn
        self.settings = {"families_test": "no"} if settings is None else settings
        self.people, self.says, self.log, self.saved, self.births, self.day, self.season, self.hour = [], [], [], LuaTable(), 0, 1, 0, 8
        self.module = self.boot()

    def person(self, name, sex, age, house=None):
        stats = obj("Stats", sex=sex, Dead=False, Name=text(name), Age=age)
        relations = obj("Relations", Partner=None, HouseReference=house, HouseID=text(house["_id"] if house else ""), ChildrenID=Array(), Children=Array(), IsPregnant=False, TimeToBirth=3,
                        OnRep_TimeToBirth=lambda s: [], OnRep_IsPregnant=lambda s: [], AddChild=lambda s, c, i: s["ChildrenID"].append(i) or s["Children"].append(c) or [])
        npc = obj("BP_NPC_C", ID=text(f"NPC_{name}"), BP_CharacterStatsComponent=stats, BP_RelationsComponent=relations, HasInfant=False, pos=(0, 0, 0),
                  AI_SetHasInfant=lambda s, v: s.put("HasInfant", v) or [])
        if house:
            house["People"].append(npc)
        self.people.append(npc)
        return npc

    def house(self, room=4):
        def full(house, out):
            out["IsFull"] = len(house["People"]) >= room
            return []
        self.houses = getattr(self, "houses", 0) + 1
        return obj("House", _id=f"H{self.houses}", ID=text(f"H{self.houses}"), People=Array(), CheckIsMaxPeople=full)

    def couple(self, name="Anna", husband="Jan", age=25, kids=(5,), room=4, you=False):
        home = self.house(room)
        mother, father = self.person(name, 1, age, home), self.person(husband, 0, age + 3, home)
        if you:
            father["_class"] = "BP_PlayerCharacter_C"
            self.people.remove(father)
        mother["BP_RelationsComponent"]["Partner"], father["BP_RelationsComponent"]["Partner"] = father, mother
        for i, kid in enumerate(kids):
            self.born(mother, kid, f"{name}Kid{i}", home if kid < 18 else None)
        return mother

    def born(self, mother, age, name, home):
        child = self.person(name, 0, age, home)
        for parent in (mother, mother["BP_RelationsComponent"]["Partner"]):
            parent["BP_RelationsComponent"]["AddChild"](parent["BP_RelationsComponent"], child, name)
        return child

    def spawn_child(self, manager, owner, place, mother_id, male, birth, success, out):
        assert owner == 0 and male is False and birth is True
        if self.spawn == "nothing":
            return []
        mother = next(p for p in self.people if p["ID"]["ToString"](None)[0] == mother_id)
        self.births += 1
        home = mother["BP_RelationsComponent"]["HouseReference"]
        child = self.born(mother, 0, f"Own{self.births}", home) if self.spawn == "good" else self.person(f"Own{self.births}", 0, 0, home)
        out["Child"] = child
        return []

    def boot(self):
        def attempt(fn, label=None):
            try:
                return [(fn() or [None])[0]]
            except LuaError as error:
                if label:
                    self.log.append(f"ERROR {label}: {error}")
                return [None]

        core = {"number": lambda k, d: [float(self.settings[k]) if k in self.settings else d], "text": lambda k, d: [self.settings.get(k, d)], "log": lambda t: self.log.append(t) or [],
                "say": lambda t: self.says.append(t) or [], "village": lambda n: [self.saved], "saveVillage": lambda n: [], "try": attempt, "isValid": lambda o: [isinstance(o, Obj)],
                "className": lambda o: [o["_class"]], "list": lambda a: [LuaTable(enumerate(a, 1))],
                "first": lambda c: [obj(c, SpawnChild=self.spawn_child)]}
        world = {"villagers": lambda: [LuaTable(enumerate(self.people, 1))], "place": lambda o: [LuaTable(X=0, Y=0, Z=0)]}
        numbers = LuaTable(library().vars["math"])
        numbers["random"] = lambda: [self.luck]
        extra = {"math": numbers}
        plan = load(os.path.join(SCRIPTS, "families_plan.lua"), None, extra)
        game = load(os.path.join(SCRIPTS, "families_game.lua"), {"core": LuaTable(core), "world": LuaTable(world)}, extra)
        self.plan = plan
        return load(os.path.join(SCRIPTS, "families.lua"), {"core": LuaTable(core), "world": LuaTable(world), "families_plan": plan, "families_game": game}, extra)

    def run(self):
        for _ in range(len(self.people) + 5):
            self.module["tick"]()

    def load(self):
        self.module["worldLoaded"]()
        self.run()
        self.module["newDay"](self.time())
        return self

    def time(self):
        return LuaTable(hour=self.hour, exact=self.hour, day=self.day, season=self.season)

    def next_season(self, count=1):
        for _ in range(count):
            self.season = (self.season + 1) % 4
            for p in list(self.people):
                p["BP_CharacterStatsComponent"]["Age"] += 0.25
                r = p["BP_RelationsComponent"]
                if r["IsPregnant"] and (self.vanilla == "counts" or not r["ChildrenID"]):
                    r["TimeToBirth"] -= 1
                    if r["TimeToBirth"] == 0:
                        self.born(p, 0, f"Vanilla{len(self.people)}", r["HouseReference"])
                        r["IsPregnant"], r["TimeToBirth"], p["HasInfant"] = False, 3, True
                if r["Children"] and all(c["BP_CharacterStatsComponent"]["Age"] >= 2 for c in r["Children"]):
                    p["HasInfant"] = False
            self.module["newDay"](self.time())
            for _ in range(4):
                self.hour = (self.hour + 1) % 24
                self.module["newHour"](self.time())
                self.run()


def kids(mother):
    return len(mother["BP_RelationsComponent"]["ChildrenID"])


def pregnant(mother):
    return mother["BP_RelationsComponent"]["IsPregnant"]


# ---------------------------------------------------- the rules
P = Village().plan
good = dict(motherAge=25, fatherAge=28, fatherAlive=True, children=1, youngest=5, hasInfant=False, pregnant=False, together=True, hasRoom=True)
why = lambda **change: P["reason"](LuaTable({**good, **change}), 4, 2)[0]  # noqa: E731
check("a normal couple with one child may get another", why() is None, why())
for name, change in {"childless couples belong to the game": dict(children=0), "four are enough": dict(children=4), "dead father": dict(fatherAlive=False), "too young": dict(motherAge=17),
                     "too old": dict(motherAge=46), "infant": dict(hasInfant=True), "last birth a year ago": dict(youngest=1), "living apart": dict(together=False), "full house": dict(hasRoom=False),
                     "pregnant already": dict(pregnant=True)}.items():
    check("not now: " + name, isinstance(why(**change), str))
check("a moved-out child with unknown age does not block", why(youngest=None) is None)
chance = lambda n, age=25: P["chance"](LuaTable({**good, "children": n, "motherAge": age}), 4)[0]  # noqa: E731
check("the chance falls with every child: 30, 20, 10 percent", [round(chance(n), 2) for n in (1, 2, 3, 4)] == [0.3, 0.2, 0.1, 0], [chance(n) for n in (1, 2, 3, 4)])
check("and with the mother's age", chance(1, 40) == chance(1) / 2 and chance(1, 45) == 0)

# ---------------------------------------------------- test mode
v = Village(settings={}); anna = v.couple(); v.load(); v.next_season(3)
check("without a setting it is test mode: nobody gets pregnant, but you are told who would", not pregnant(anna) and kids(anna) == 1 and any("would get another child" in s for s in v.says), v.says)
check("loading only reports, it never decides", "happens" not in v.log[0] and "30%" in v.log[0], v.log[:2])

# ---------------------------------------------------- the game counts
v = Village(); anna = v.couple(); v.load(); v.next_season()
check("a pregnancy like the game's own: pregnant, three seasons", pregnant(anna) and anna["BP_RelationsComponent"]["TimeToBirth"] == 3 and any("expecting" in s for s in v.says), v.says)
v.next_season(3)
check("the game counts and does the birth, we only watch", kids(anna) == 2 and v.births == 0 and not pregnant(anna), (kids(anna), v.log[-3:]))
check("nothing left to remember", not [k for k in v.saved if k.startswith("preg/")], v.saved)
v.next_season(7)
check("no new pregnancy for two years after a birth", not pregnant(anna) and kids(anna) == 2)
v.next_season(60)
check("never more than the maximum, and never more than fit in the house", kids(anna) <= 4 and kids(anna) == 2, kids(anna))
v = Village(); anna = v.couple(room=9); v.load(); v.next_season(60)
check("with room they stop at four", kids(anna) == 4, kids(anna))
v = Village(settings={"families_test": "no", "children_max": "2"}); anna = v.couple(room=9); v.load(); v.next_season(40)
check("the maximum comes from the settings", kids(anna) == 2, kids(anna))

# ---------------------------------------------------- the game forgets
v = Village("ignores"); anna = v.couple(); v.load(); v.next_season(3)
check("the game does not count: we do", pregnant(anna) and anna["BP_RelationsComponent"]["TimeToBirth"] == 1, (v.log[-3:]))
v.next_season()
check("and the birth happens with the game's function, exactly once", kids(anna) == 2 and v.births == 1 and not pregnant(anna) and anna["HasInfant"], (kids(anna), v.births))
v = Village("ignores", spawn="silent"); anna = v.couple(); v.load(); v.next_season(4)
check("if the parents were not told, they are now, both", kids(anna) == 2 and kids(anna["BP_RelationsComponent"]["Partner"]) == 2)
v = Village("ignores", spawn="nothing"); anna = v.couple(); v.load(); v.next_season(4)
check("a birth that fails ends the pregnancy, nobody stays pregnant for ever", not pregnant(anna) and kids(anna) == 1 and not [k for k in v.saved if k.startswith("preg/")])
v = Village("ignores"); anna = v.couple(); v.load(); v.next_season(3)
home = anna["BP_RelationsComponent"]["HouseReference"]; guest = v.person("Guest", 0, 40, home); v.next_season()
check("somebody moved in and the house is full: you are told, the birth waits", kids(anna) == 1 and pregnant(anna) and any("more room" in s for s in v.says), v.says)
home["People"].remove(guest); v.next_season()
check("and comes when there is room", kids(anna) == 2)

# ---------------------------------------------------- saves and you
v = Village("ignores"); anna = v.couple(); v.load(); v.next_season(2); v.module = v.boot(); v.load(); v.next_season(2)
check("restarting the game in the middle changes nothing", kids(anna) == 2 and v.births == 1, (kids(anna), v.births))
v = Village(); anna = v.couple(); v.load(); v.next_season()
v.saved = LuaTable(season=v.season); anna["BP_RelationsComponent"].update(IsPregnant=False, TimeToBirth=3); v.module = v.boot(); v.load()
check("an older save without the pregnancy: nothing happens on loading", not pregnant(anna) and kids(anna) == 1)
v = Village(); ola = v.couple("Ola", "Me", you=True); v.load(); v.next_season()
check("your own partner counts too", pregnant(ola) and any(s.startswith("You and Ola") for s in v.says), v.says)
v = Village(); anna = v.couple(kids=()); v.load(); v.next_season(5)
check("the first child is left to the game", not pregnant(anna))
v = Village(); anna = v.couple(); v.load(); v.people.remove(anna); v.next_season(5)
check("a mother who leaves causes no error", not [line for line in v.log if "ERROR" in line], v.log[-3:])
v = Village(luck=0.25); couples = [v.couple(f"W{i}", f"M{i}", kids=(5,) * (1 + i % 2)) for i in range(60)]; v.load(); v.next_season()
check("200 villagers, 25% luck: those with one child are lucky, those with two are not", [pregnant(c) for c in couples] == [i % 2 == 0 for i in range(60)])
print("      F8 says:", v.module["summary"]()[0])
print("      log:", v.log[-2])
sys.exit(failures > 0)
