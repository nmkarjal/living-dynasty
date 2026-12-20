"""Homes: the real module files against a pretend village whose houses have the same walls and places as in our saves.
Run: python -I tools/test_furnishing.py      or faster: python -I tools/run_parts.py furnishing 8"""
import os
import random
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from mini_lua import LuaError, LuaTable, library, load, to_lua  # noqa: E402
from pretend_goods import GAME, Inventory, N, Services, game_list, script, text  # noqa: E402

failures = 0


def check(name, ok, detail=""):
    global failures
    failures += not ok
    print(("ok    " if ok else "FAIL  ") + name + ("" if ok else f"   {str(detail)[:600]}"))


class Live:
    """A value that is worked out every time the game object is asked."""

    def __init__(self, fn):
        self.fn = fn


class Obj(LuaTable):
    """A game object. Reading something it does not have is an error, so typing mistakes show up. Every reading is counted."""
    __hash__ = object.__hash__
    reads = 0

    def __eq__(self, other):
        return self is other

    def get(self, key, default=None):
        Obj.reads += 1
        if key not in self:
            raise LuaError(f"{dict.get(self, 'class')} has no {key!r}")
        value = self[key]
        return value.fn() if isinstance(value, Live) else value


def obj(cls, **fields):
    made = Obj()
    made.update({"class": cls, "valid": True, **fields})
    made["GetFName"] = lambda s: [text(dict.get(s, "pawn") or cls)]
    return made


PRICES = dict(Log=1.0, Plank=2.0, Rock=0.4, Clay=0.4, Straw=0.1, Leather=8.0, Feather=0.9, LinenThread=40.0, LinenFabric=80.0, WoolFabric=140.0, Iron=90.0, Copper=28.0, Coin=1.0)
PIECES = {  # material and what has to be learned, from a site that reads the game files. Doors, curtains and shelves as named in our saves
    "Shelf_A": ("1 Plank, 1 Log", "ShelfA"), "Shelf_B": ("2 Plank, 1 Log", "ShelfB"), "Shelf_B_Long": ("2 Plank, 1 Log", "ShelfBLong"), "Shelf_C": ("2 Plank, 2 Log", "ShelfC"),
    "Shelf_D": ("2 Plank, 4 LinenThread", "ShelfD"), "Rack_A": ("2 Log", "RackA"), "Rack_B": ("4 Log", "RackB"), "Candlestick": ("2 Iron", "Candlestick"),
    "WindowCurtain_A": ("1 LinenFabric, 2 LinenThread", "WindowCurtainA"), "WindowCurtain_B": ("1 LinenFabric, 3 LinenThread, 3 Leather", "WindowCurtainB"), "Door_A_Left": ("3 Plank", None),
    "Door_B_Left": ("6 Plank, 2 Log", "DoorB"), "Door_D_Left": ("10 Plank, 4 Log, 1 Iron", "DoorD"), "DeerTrophy": ("1 Log", "DeerTrophy"), "BasicBanner": ("1 LinenFabric", "BasicBanner"),
    "SturdyBed": ("4 Log, 10 Straw, 2 LinenFabric, 30 Feather", None), "ComfortableBed": ("4 Log, 2 WoolFabric, 2 Leather, 20 Feather", None), "RobustFireplace": ("20 Clay, 1 Iron, 10 Rock", None)}
SWAPS = {"SimpleBed": ("4 Log, 20 Straw, 2 Leather, 20 Feather", PIECES["SturdyBed"][0], PIECES["ComfortableBed"][0]),
         "DoubleSimpleBed": ("4 Log, 40 Straw, 4 Leather, 0 None", "4 Log, 20 Straw, 4 LinenFabric, 60 Feather", "4 Log, 4 WoolFabric, 4 Leather, 40 Feather"),
         "SimpleFireplace": ("8 Rock", "20 Clay, 1 Iron, 10 Rock", "6 Plank, 6 Clay"), "SimpleChest": ("8 Plank", "8 Plank, 3 Copper", "8 Plank, 6 Iron")}
INNER = ["Empty", "Candlestick", "Shelf_A", "Shelf_B", "Shelf_B_Long", "Shelf_C", "Shelf_D", "Rack_A", "Rack_B", "DeerTrophy", "BasicBanner"]
IVY, SHUTTERS, PLANTER, LANTERN, BANNERS = ["Empty", "LushIvy_Wall_A"], ["Empty", "Shutters_A", "Shutters_B"], ["Empty", "LargeWoodenPlanter"], ["Empty", "OutdoorHangingLantern"], ["Empty", "BasicBanner"]
CURTAINS, DOORS = ["Empty", "WindowCurtain_A", "WindowCurtain_B"], ["Door_A_Left", "Door_B_Left", "Door_D_Left"]
KINDS = {  # walls of a house: (what may hang there, the game's own mark)
    "Wooden_Wall_A_Door_A": [(INNER, 0), (DOORS, 2), (LANTERN, 1), (IVY, 1)], "Wooden_Wall_A_Window_A": [(CURTAINS, 0), (SHUTTERS, 1), (INNER, 0), (PLANTER, 1), (IVY, 1)],
    "Wooden_Wall_A": [(INNER, 0), (BANNERS, 1), (IVY, 1)], "Stone_Wall_A": [(INNER, 0), (BANNERS, 1), (IVY, 1)], "Roof_A": [(IVY, 1)]}
PLANS = {"House_1": ["Wooden_Wall_A_Door_A", "Wooden_Wall_A_Window_A", "Wooden_Wall_A", "Wooden_Wall_A", "Wooden_Wall_A", "Wooden_Wall_A", "Wooden_Wall_A", "Wooden_Wall_A_Window_A", "Roof_A", "Roof_A"]}
CLASSES = {"SimpleBed": "BP_FurnitureBed_SingleBed_C", "DoubleSimpleBed": "BP_FurnitureBed_DoubleBed_C", "SimpleFireplace": "BP_FurnitureWorkbench_Fireplace_C", "SimpleChest": "BP_FurnitureContainer_SimpleChest_C"}
F_ROW = dict(scheme="TechnologySchemeID_82_9CB1E476446F5B565B4693A22BEF06D3", name="Name_2_9176F3044DCF96898285B1B969D47957", resources="Resources_19_88356C944C31F9983BCB97B3918A68C5",
             locked="IsLockedByTechnology_69_B1B027B14A6D918DD767078D8D37CBC4")
F_SLOT = dict(pieces="Furniture_44_68CCAC5A4845EEDC3734F78BEE91B19D", side="Type_30_47109DC542A70D909EFEC4AA4F12CA67")
F_LIST = "ListOfFurniture_6_AF22061943970304796A188B8DCBC497"
PLENTY = dict(Log=900, Plank=900, Rock=900, Clay=900, Straw=900, Leather=300, Feather=900, LinenThread=300, LinenFabric=200, WoolFabric=200, Iron=200, Copper=100)
PASSED = {"wall": "wall", "swap": "piece", "passed/shelf": "yes", "passed/light": "yes", "passed/swap": "yes", "finished": "1"}
COSTS = {f"{row}/{v}": ", ".join(p for p in SWAPS[row][v].split(", ") if not p.startswith("0 ")) for row in SWAPS for v in range(3)}


def resources(line):
    rows = []
    for part in line.split(", "):
        count, item = part.split(" ")
        rows.append(LuaTable({N["ST_ItemResource"]["Item"]: LuaTable(RowName=text(item)), N["ST_ItemResource"]["Count"]: int(count)}))
    return game_list(rows)


def listed(things):
    """A Lua list of game objects as they are, without copying them."""
    return LuaTable(enumerate(things, 1))


def worth(line):
    return sum(int(p.split(" ")[0]) * PRICES.get(p.split(" ")[1], 0) for p in line.split(", "))


class Homes(Services):
    """One village. people = per house, coins and clothes for everybody. fault: "hang", "swap", "pay", "wrong place" """

    def __init__(self, houses=4, per_house=2, coins=300.0, wage=40.0, clothes=1, mode="real", money="real", stock=None, tested=True, locked=(), seed=1, marks=None, metres=100.0, economy=True, config=None,
                 store=None, costs=True):
        store = store if store is not None else {}
        if tested:
            store.setdefault("furnishing_tests", LuaTable(PASSED))
        if costs:
            store.setdefault("furnishing_costs", LuaTable(COSTS))
        super().__init__({"furnishing_mode": mode, "economy_mode": money, "economy": "yes" if economy else "no", **(config or {})}, store)
        self.rng, self.locked, self.marks, self.metres, self.fault, self.demand, self.wishes = random.Random(seed), set(locked), marks, metres, None, {}, {}
        self.hour, self.day, self.season, self.stamp, self.pawn, self.changes, self.paid, self.tools = 8, 1, 0, 1, "Player_1", [], [], []
        self.resource, self.food = Inventory({i: 1 for i in PRICES}, 1e9), Inventory({}, 1e9)
        for item, count in (PLENTY if stock is None else stock).items():
            self.resource.fill(item, count)
        self.purse, self.people, self.houses, self.next, self.saves = {}, [], [], 0, {}
        for _ in range(houses):
            house = self.house()
            for _ in range(per_house):
                self.person(house, coins, wage, clothes)
        self.mine = self.house()
        self.boot()

    # ---- what the game has
    def house(self, plan="House_1", beds=("SimpleBed", "DoubleSimpleBed")):
        number = len(self.houses)
        house = obj(f"BP_Building_{plan}_C", id=f"Player_House_{number:04d}", x=number * 5000.0, walls=[], furniture=[], BuildingConstructed=True, CurrentNumberOfDecorations=0)
        for kind in PLANS[plan]:
            house["walls"].append(self.wall(house, kind))
        for place, row in enumerate([*beds, "SimpleFireplace", "SimpleChest"]):
            house["furniture"].append(self.furniture(house, row, place))
        house.update(BuildingBaseModule=self.wall(house, "Roof_A"), BuildingModules=Live(lambda h=house: game_list(h["walls"])),
                     ListOfFurniture=Live(lambda h=house: game_list([LuaTable({F_LIST: game_list(h["furniture"][:2])}), LuaTable({F_LIST: game_list(h["furniture"][2:])})])),
                     UpdateNumberOfDecorations=lambda h: h.put("CurrentNumberOfDecorations", sum(n != "Empty" for w in h["walls"] for n in w["names"])) or [])
        self.houses.append(house)
        return house

    def wall(self, house, kind):
        names = [allowed[0] for allowed, _ in KINDS[kind]]
        wall = obj(f"BP_BuildModule_{kind}_C", house=house, names=names, kind=kind, Constructed=True)
        slots = [LuaTable({F_SLOT["pieces"]: game_list([LuaTable(RowName=text(n)) for n in allowed]), F_SLOT["side"]: mark if self.marks is None else self.marks}) for allowed, mark in KINDS[kind]]
        wall.update(DecorationSlots=game_list(slots), DecorationData=Live(lambda: game_list([text(n) for n in names])), UpdateDecoration=self.hang, BPI_UpdateModuleDecoration=self.hang,
                    ChildComponents=Live(lambda: game_list([obj(f"BP_Furniture_{n}_C", inside=self.fault != "outside", wall=wall) for n in names if n != "Empty"])))
        return wall

    def hang(self, wall, slot, overwrite, name):
        assert overwrite is True and isinstance(slot, int)
        if self.fault == "hang":
            return []
        allowed = KINDS[wall["kind"]][slot][0]
        assert name in allowed or name == "Empty", (name, wall["kind"], slot)
        self.changes.append((wall["house"]["id"], wall["kind"], slot, wall["names"][slot], name))
        wall["names"][(slot + 1) % len(wall["names"]) if self.fault == "wrong place" else slot] = name
        return []

    def furniture(self, house, row, place):
        def swap(item, overwrite, variant):
            assert overwrite is True and variant in (0, 1, 2)
            if self.fault != "swap":
                self.changes.append((house["id"], row, place, item["Variant"], variant))
                item["Variant"] = variant
            return []
        item = obj(CLASSES[row], row=row, x=house["x"] + 100 * place, Variant=0, Furniture=LuaTable(RowName=text(row)), BlockCustomisation=False, UpdateVariation=swap)
        item["FurnitureData"] = Live(lambda: LuaTable({F_ROW["resources"]: resources(SWAPS[row][item["Variant"]])}))
        if "Bed" in row:
            item.update(ChangedForInfant=False, IsInfant=False, InteractSlots_Occupied=Live(lambda: game_list([dict.get(item, "busy", False), False])))
        return item

    def person(self, house, coins=300.0, wage=40.0, clothes=1, age=30.0, partner=None):
        self.next += 1
        name = f"NPC_G_M{self.next:03d}"
        npc = obj("BP_NPC_C", ID=text(name), name=name, BP_CharacterStatsComponent=LuaTable(Name=text(f"Person{self.next}"), Age=age, NoFood=False, NoWater=False, NoWood=False),
                  BP_RelationsComponent=obj("Relations", HouseReference=house, Partner=partner, Mother=None, Father=None, PartnerID=text("Player" if partner else "")))
        self.people.append(npc)
        self.purse[name] = dict(coins=coins, wage=wage, clothes=clothes)
        return npc

    # ---- the mod
    def boot(self):
        self.player = obj("BP_PlayerCharacter_C", pawn=self.pawn, BP_RelationsComponent=LuaTable(HouseID=text(self.mine["id"]), HouseReference=self.mine),
                          UpdateDecorationServer=lambda s, wall, slot, over, name: self.hang(wall, slot, over, name), UpdateFurnitureDecorationVariationServer=lambda s, item, over, v: item["UpdateVariation"](item, over, v))
        self.firsts["BP_VillageManager_C"] = LuaTable(valid=True, FoodStorageInventory=self.food, ResourceStorageInventory=self.resource,
                                                      Technology_Furnitures_Locked=LuaTable(Contains=lambda s, n: [any(p[1] == n for p in PIECES.values())], Find=lambda s, n: [LuaTable(get=lambda t: [n in self.locked])]))
        core = self.core()
        core.update({"enabled": lambda k: [self.config.get(k) == "yes"], "all": lambda c: [listed([self.player])],
                     "nameOf": lambda o=None: [dict.get(o, "pawn") if o is not None else None]})

        def row(_table, name):
            if name not in PIECES:
                return [None]
            cost, scheme = PIECES[name]
            return [LuaTable({F_ROW["resources"]: resources(cost), F_ROW["scheme"]: text(scheme or "None"), F_ROW["locked"]: scheme is not None, F_ROW["name"]: text(name)})]
        self.row = row
        world = LuaTable(buildings=lambda thorough=None: [listed(self.houses)], buildingId=lambda b: [b["id"]], buildingName=lambda b: [b["class"].replace("BP_Building_", "")[:-2]],
                         villagers=lambda: [listed(self.people)], stock=lambda i: [self.resource.amount(i)], item=lambda i: [to_lua(dict(price=PRICES[i], storage="resource", hp=100.0)) if i in PRICES else None],
                         time=lambda: [to_lua(self.time())], metersToPlayer=lambda b: [self.metres(b) if callable(self.metres) else self.metres], player=lambda: [self.player],
                         place=self.place)
        sites = LuaTable(isFinished=lambda b: [b["BuildingConstructed"]], middle=lambda w: [to_lua(dict(X=w["house"]["x"] + 300.0 * (w["house"]["walls"].index(w) % 2 * 2 - 1), Y=0.0, Z=0.0))])
        numbers = LuaTable(library().vars["math"])
        numbers["random"] = lambda: [self.rng.random()]
        extra = {**GAME, "math": numbers, "StaticFindObject": lambda path: [LuaTable(FindRow=row)]}
        have = {"core": core, "world": world, "names": N, "sites": sites, "demand": LuaTable(all=self.all_wishes, set=self.ask, firewoodShort=False), "economy_game": LuaTable(lastSave=lambda: [str(self.stamp)]),
                "economy": LuaTable(person=self.person_money, pay=self.pay), "production": LuaTable(tools=lambda: [to_lua(self.tools)])}
        for name in ("goods", "furnishing_plan", "furnishing_game", "furnishing"):
            have[name] = load(script(name), have, extra)
        self.lib, self.module, self.plan = have, have["furnishing"], have["furnishing_plan"]
        self.module["worldLoaded"]()

    def place(self, thing):
        if dict.get(thing, "wall") is not None:
            middle = self.lib["sites"]["middle"](thing["wall"])[0]
            x = thing["wall"]["house"]["x"]
            return [to_lua(dict(X=x + (middle["X"] - x) * (0.9 if thing["inside"] else 1.1), Y=0.0, Z=0.0))]
        return [to_lua(dict(X=thing["x"], Y=0.0, Z=0.0))]

    def all_wishes(self):
        return [to_lua({i: self.demand.get(i, 0) + self.wishes.get(i, 0) for i in {*self.demand, *self.wishes}})]

    def ask(self, who, items, is_new):
        self.wishes = dict(items)
        return []

    def person_money(self, who, lacks):
        assert isinstance(lacks, bool)
        money = self.purse.get(who) if self.purse is not None else None
        return [to_lua(money) if money else None]

    def pay(self, bill):
        if self.fault == "pay":
            return [False]
        parts = [(bill[i]["id"], bill[i]["amount"]) for i in range(1, bill.length() + 1)]
        if any(self.purse[who]["coins"] * 10 < amount for who, amount in parts):
            return [False]
        for who, amount in parts:
            assert amount == int(amount) and amount > 0
            self.purse[who]["coins"] -= amount / 10
        self.paid.append(sum(a for _, a in parts) / 10)
        return [True]

    @property
    def data(self):
        return self.save.setdefault("furnishing", LuaTable())

    @property
    def trial(self):
        return self.save.setdefault("furnishing_trial", LuaTable())

    # ---- time
    def time(self):
        return dict(hour=self.hour, exact=self.hour + 0.0, day=self.day, season=self.season)

    def ticks(self, count):
        for _ in range(count):
            self.module["tick"]()

    def hours(self, *hours, ticks=60):
        for self.hour in hours:
            self.module["newHour"](to_lua(self.time()))
            self.ticks(ticks)

    def night(self, wages=True):
        self.hour, self.day = 0, self.day + 1
        if self.day > 30:
            self.day, self.season = 1, (self.season + 1) % 4
        self.module["newHour"](to_lua(self.time()))
        self.module["newDay"](to_lua(self.time()))
        for money in (self.purse or {}).values():
            if wages and money["coins"] < 400:
                money["coins"] += money["wage"]
        self.ticks(5)

    def days(self, count, each=None, ticks=60, hours=(8, 12, 16, 20)):
        for day in range(count):
            if each:
                each(day)
            self.hours(*hours, ticks=ticks)
            self.night()
        return self

    def count_days(self, count):
        """How much was bought on each day."""
        daily = []
        for _ in range(count):
            before = len(self.paid)
            self.days(1)
            daily.append(len(self.paid) - before)
        return daily

    # ---- counting on our own
    def hanging(self, house):
        return [(w["kind"], s, n) for w in house["walls"] for s, n in enumerate(w["names"]) if n not in ("Empty", "Door_A_Left") and "Ivy" not in n]

    def swapped(self, house):
        return [(f["row"], f["Variant"]) for f in house["furniture"] if f["Variant"]]

    def look(self, house):
        return self.hanging(house) + self.swapped(house)

    def value(self, house):
        return sum(worth(PIECES[n][0]) for *_x, n in self.hanging(house)) + sum(worth(SWAPS[r][v]) for r, v in self.swapped(house))

    def homes(self):
        return [h for h in self.houses if h is not self.mine]

    def taste(self, house, taste, data=None):
        """Gives a household a taste by hand, after it was looked at once."""
        data = self.data if data is None else data
        data["taste/" + data["head/" + house["id"]]] = taste
        data.put("wish/" + house["id"], None)

    def ready(self):
        for house in self.homes():
            self.data["ready/" + house["id"]] = 0


def game_test(fault=None, ticks=400, **options):
    village = Homes(houses=2, mode="test", tested=False, costs=False, metres=lambda b: 10.0 if b["id"].endswith("0000") else 200.0, **options)
    village.fault = fault
    village.ticks(ticks)
    return village


def plan_of(seed=1):
    rng = random.Random(seed)
    return load(script("furnishing_plan"), {}, GAME), lambda: [rng.random()]


# ---------------------------------------------------------------- thinking alone
plan, roll = plan_of()
side = lambda names: plan["side"](to_lua(names))[0]  # noqa: E731
check("the places of a real house are told apart", [side(x) for x in (INNER, IVY, SHUTTERS, PLANTER, LANTERN, BANNERS, CURTAINS, DOORS)] ==
      ["inside", "outside", "outside", "outside", "outside", None, "inside", "door"])
check("one outdoor piece is enough to stay away", side(INNER + ["OutdoorHangingLantern"]) == "outside")
check("trophies and banners are not offered to villagers", not {"DeerTrophy", "BasicBanner", "Empty"} & set(plan["side"](to_lua(INNER))[1].values()))
tastes = [plan["newTaste"](roll)[0] for _ in range(300)]
read = [plan["taste"](t)[0] for t in tastes]
check("all six tastes turn up", {t["name"] for t in read} == {"shelves", "light", "comfort", "tidy", "proud", "saver"})
check("two households with the same taste are still different", len({t["seed"] for t in read}) == 300 and len({round(t["full"], 3) for t in read if t["name"] == "light"}) > 10)
check("a taste stays the same when it is read again", all(dict(plan["taste"](t)[0]["weights"]) == dict(r["weights"]) for t, r in zip(tastes, read)))
check("broken notes give no taste instead of an error", plan["taste"]("nil")[0] is None and plan["taste"]("light")[0] is None)
member = lambda i, coins, clothes=1, wage=0: dict(id=i, coins=coins, clothes=clothes, wage=wage)  # noqa: E731
ok = True
for number in range(300):
    group = [member(f"p{i}", random.Random(number * 10 + i).choice([0, 12.3, 30, 31, 55.5, 200, 999.9])) for i in range(3)]
    price = random.Random(number).choice([3, 5.4, 14.4, 102, 180, 317.9])
    bill = plan["bill"](to_lua(group), price, True)[0]
    spare = sum(int(max(0, m["coins"] - 30) * 10 + 1e-9) for m in group)
    if bill is None:
        ok = ok and spare < price * 10
    else:
        parts = {p["id"]: p["amount"] for p in bill.values()}
        ok = ok and sum(parts.values()) == round(price * 10) and all(a == int(a) and a <= (m["coins"] - 30) * 10 + 1e-6 for m in group for i, a in parts.items() if i == m["id"])
check("a bill is paid to the tenth of a coin and nobody goes below the money for food", ok)
check("no money for homes before the first clothes, when clothes are for sale", plan["budget"](to_lua([member("a", 500, 0, 40)]), plan["taste"]("comfort:1")[0], True) == [0, 0])
check("without clothes for sale the money is free", plan["budget"](to_lua([member("a", 530, 0, 40)]), plan["taste"]("comfort:1")[0], False)[0] == 350)
head = lambda people, known, before: plan["head"](to_lua([dict(id=i, age=a) for i, a in people]), to_lua({k: True for k in known}), before)  # noqa: E731
check("the head stays the head", head([("a", 30), ("b", 50)], "ab", "a") == ["a", False])
check("when the head leaves, somebody who stayed takes over", head([("b", 20), ("c", 60)], "ab", "a") == ["b", False])
check("a new family is new", head([("c", 20), ("d", 60)], "ab", "a") == ["d", True])
check("costs survive being written down", plan["costText"](plan["readCost"]("4 Log, 2 WoolFabric")[0]) == ["4 Log, 2 WoolFabric"] and plan["readCost"]("nil")[0] is None)
check("at most an eighth of the homes per day", [plan["perDay"](n)[0] for n in (1, 8, 9, 100)] == [1, 1, 2, 13])

# ---------------------------------------------------------------- the trial touches nothing
v = Homes(mode="log", houses=6, tested=False)
before = [v.look(h) for h in v.houses], {i: v.resource.amount(i) for i in PRICES}
v.days(40)
check("trial: nothing in the game changes", before == ([v.look(h) for h in v.houses], {i: v.resource.amount(i) for i in PRICES}) and not v.changes and not v.paid)
check("trial: no wishes on the village's list and no messages", not v.wishes and not v.says, v.says)
got = [k for k in v.trial if k.startswith("got/")]
check("trial: but it is worked out who would buy what", len(got) >= 10 and any("Would get it today" in x for x in v.log), len(got))
check("trial: money spent on paper is missing on paper", any(k.startswith("spent/") for k in v.trial) or any("spent" in str(x) for x in v.log) or len(got) > 10)
check("trial: every household has its line in the log", all(any(h["id"] in x and "wants" in x for x in v.log) for h in v.homes()))
check("trial: your own house has none", not any(v.mine["id"] in x and "grown-ups" in x for x in v.log))
check("trial: no errors", not v.errors(), v.errors())
check("trial: the report says it is one", v.module["summary"]()[0].startswith("(trial)"), v.module["summary"]())

# ---------------------------------------------------------------- the full thing for a season and a half
v = Homes(houses=10, coins=350.0, wage=45.0)
v.houses[0]["walls"][2]["names"][0] = "Shelf_D"  # put up by you
v.houses[1]["walls"][1]["names"][4] = "LushIvy_Wall_A"
v.houses[2]["furniture"][0]["Variant"] = 1
start_stock = {i: v.resource.amount(i) for i in PRICES}
daily = v.count_days(45)
check("real: homes get something new", len(v.paid) >= 25, len(v.paid))
check("real: never the whole village at once", max(daily) <= 2, daily)
check("real: spread over the weeks", sum(1 for d in daily if d) >= 12, daily)
allowed = {(k, s) for k, places in KINDS.items() for s, (names, _m) in enumerate(places) if names in (INNER, CURTAINS, DOORS)}
check("real: only inner walls, windows and doors", all((k, s) in allowed for _h, k, s, *_x in v.changes if k in KINDS), v.changes)
check("real: your own house is never touched", not any(h == v.mine["id"] for h, *_x in v.changes) and not v.look(v.mine))
check("real: what you put up is still there", v.houses[0]["walls"][2]["names"][0] == "Shelf_D" and v.houses[1]["walls"][1]["names"][4] == "LushIvy_Wall_A" and v.houses[2]["furniture"][0]["Variant"] == 1)
check("real: every piece was paid, at the price of its material", abs(sum(v.paid) - sum(v.value(h) for h in v.homes()) + worth(PIECES["Shelf_D"][0]) + worth(SWAPS["SimpleBed"][1])) < 0.01,
      (sum(v.paid), [v.value(h) for h in v.homes()]))
used = {i: start_stock[i] - v.resource.amount(i) for i in PRICES}
wanted = {i: 0 for i in PRICES}
for h in v.homes():
    for line in [PIECES[n][0] for *_x, n in v.hanging(h)] + [SWAPS[r][x] for r, x in v.swapped(h)]:
        for part in line.split(", "):
            wanted[part.split(" ")[1]] += int(part.split(" ")[0])
wanted["Plank"] -= 2; wanted["LinenThread"] -= 4
for part in SWAPS["SimpleBed"][1].split(", "):
    wanted[part.split(" ")[1]] -= int(part.split(" ")[0])
check("real: exactly this material left the storage", used == wanted, (used, wanted))
looks = [sorted(map(str, v.look(h))) for h in v.homes()]
check("real: no two homes look the same", len({str(x) for x in looks}) == len(looks), looks)
check("real: the game counts the pieces again", all(h["CurrentNumberOfDecorations"] == len(v.hanging(h)) + 1 for h in v.homes() if v.hanging(h) and h not in v.houses[:3]), [(h["CurrentNumberOfDecorations"], len(v.hanging(h))) for h in v.homes()])
curtains = [{n for *_x, n in v.hanging(h) if "Curtain" in n} for h in v.homes()]
check("real: the same curtains in every window of a home", all(len(c) <= 1 for c in curtains), curtains)
check("real: at most three candlesticks in a home", max(sum(n == "Candlestick" for *_x, n in v.hanging(h)) for h in v.homes()) <= 3)
check("real: one message per day at most", len(v.says) <= 45 and any("New at home" in s for s in v.says), v.says[:2])
check("real: no errors", not v.errors(), v.errors()[:3])
facts = v.module["facts"]()[0]
check("real: something to talk about, in words the conversations accept", 0 < facts.length() <= 3 and all(set(f["text"]) <= set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 ,.!?'\";:-") for f in facts.values()), facts)
print("      ", v.module["summary"]()[0], "|", [len(v.look(h)) for h in v.homes()], "things per home")

# ---------------------------------------------------------------- rich and poor
rich, poor, broke = (Homes(houses=6, coins=c, wage=w, seed=5).days(40) for c, w in ((900.0, 90.0), (45.0, 4.0), (20.0, 0.0)))
values = [sum(x.value(h) for h in x.homes()) for x in (rich, poor, broke)]
check("rich homes are worth much more than poor ones", values[0] > 4 * values[1] > 0, values)
check("without money nothing happens", values[2] == 0 and not broke.changes, values)
check("poor people keep their money for food", all(m["coins"] >= 29.99 for m in poor.purse.values()), poor.purse)

# ---------------------------------------------------------------- needs come first
v = Homes(houses=3)
for npc in v.people[:2]:
    npc["BP_CharacterStatsComponent"]["NoFood"] = True
v.days(25)
check("a hungry household buys nothing, the others do", not v.look(v.houses[0]) and v.look(v.houses[1]) and v.look(v.houses[2]))
v = Homes(houses=3)
for npc in v.people[:2]:
    v.purse[npc["name"]]["clothes"] = 0
v.days(25)
check("no furniture before the first clothes", not v.look(v.houses[0]) and v.look(v.houses[1]))
v = Homes(houses=3, clothes=0).days(25)
check("where nobody sells clothes, homes don't wait for them", any(v.look(h) for h in v.homes()))

# ---------------------------------------------------------------- material that others need
short = {**PLENTY, "Log": 0, "Plank": 0, "Iron": 0}
v = Homes(houses=5, stock={**PLENTY, "Log": 60, "Plank": 60, "Iron": 12, "Clay": 60})
v.demand = {"Log": 50, "Plank": 50, "Iron": 12, "Clay": 50}
v.days(25)
check("what buildings have asked for stays in the storage", all(v.resource.amount(i) >= n for i, n in v.demand.items()), {i: v.resource.amount(i) for i in v.demand})
v = Homes(houses=5, stock={i: 25 for i in PRICES})
v.days(30)
check("the last ten pieces are never taken, of metal the last two", all(v.resource.amount(i) >= (2 if i in ("Iron", "Copper") else 10) for i in PRICES if i != "Coin"), {i: v.resource.amount(i) for i in PRICES})
v = Homes(houses=5)
v.tools = [dict(job=1, days=3)]
v.days(30)
check("no metal for homes while tools run out", v.resource.amount("Iron") == 200 and v.resource.amount("Copper") == 100 and v.paid)
v = Homes(houses=5)
v.lib["demand"]["firewoodShort"] = True
v.days(20)
check("no wood for homes while firewood is short", v.resource.amount("Log") == 900 and v.resource.amount("Plank") == 900)

# ---------------------------------------------------------------- no iron bars in the village
v = Homes(houses=1, stock={**PLENTY, "Iron": 0}, locked={p[1] for n, p in PIECES.items() if p[1] and n != "Candlestick"}, coins=2000.0, seed=3)
v.hours(8, 20)
v.taste(v.houses[0], "light:7")
v.ready()
for item in v.houses[0]["furniture"]:
    item["BlockCustomisation"] = True
v.night(); v.hours(8, 12, 20)
check("a wish without material waits", not v.changes and any("Waits: not enough iron bars" in x for x in v.log), v.log[-3:])
check("and its material is on the village's list", v.wishes == {"Iron": 2}, v.wishes)
needs = v.module["needs"]()[0]
check("the needs page knows why", needs.length() == 1 and "iron bars" in needs[1]["why"], needs)
check("people talk about it", any("would love a candlestick" in f["text"] for f in v.module["facts"]()[0].values()), v.module["facts"]())
check("so does the report", "iron bars" in v.module["summary"]()[0], v.module["summary"]())
v.resource.fill("Iron", 10)
v.night(); v.ready(); v.hours(8, 12, 20)
check("once there is iron, the candlestick hangs", [n for *_x, n in v.hanging(v.houses[0])] == ["Candlestick"] and v.resource.amount("Iron") == 8, v.look(v.houses[0]))
check("and the list is empty again", not v.wishes, v.wishes)
v = Homes(houses=3, locked={p[1] for p in PIECES.values() if p[1]}, coins=900.0).days(30)
check("what you have not unlocked is never hung up, beds and fireplaces are fine", not any(v.hanging(h) for h in v.homes()) and any(v.swapped(h) for h in v.homes()), [v.look(h) for h in v.homes()])
for h in v.homes():
    for item in h["furniture"]:
        item["BlockCustomisation"] = True
v.night(); v.hours(8, 12, 20)
check("then you are told what to unlock", "Technology" in v.module["needs"]()[0][1]["helps"], v.module["needs"]())

# ---------------------------------------------------------------- candles are limited
v = Homes(houses=8, coins=3000.0, config={"furnishing_lights": 5}, stock={**PLENTY, "Iron": 900})
v.hours(8, 20)
for number, h in enumerate(v.homes()):
    v.taste(h, f"light:{number}")
v.days(40)
lights = sum(n == "Candlestick" for h in v.homes() for *_x, n in v.hanging(h))
check("never more candlesticks than allowed in the whole village", lights == 5, lights)

# ---------------------------------------------------------------- you change or take away what they bought
v = Homes(houses=1, coins=3000.0)
v.hours(8, 20); v.taste(v.houses[0], "shelves:5")
home = v.houses[0]
while not v.hanging(home):
    v.ready(); v.night(); v.hours(8, 12, 16, 20)
wall, slot = next((w, s) for w in home["walls"] for s, n in enumerate(w["names"]) if n not in ("Empty", "Door_A_Left"))
wall["names"][slot] = "Empty"
for _ in range(40):
    v.ready(); v.night(); v.hours(8, 20)
check("what you take down never comes back there", wall["names"][slot] in ("Empty", "Door_A_Left") and any("that place is yours" in x for x in v.log), wall["names"])
check("the rest of the house goes on", len(v.look(home)) >= 3, v.look(home))
other, spot = next((w, s) for w in home["walls"] for s, n in enumerate(w["names"]) if n not in ("Empty", "Door_A_Left"))
other["names"][spot] = "DeerTrophy"
for _ in range(10):
    v.ready(); v.night(); v.hours(8, 20)
check("what you hang up instead stays", other["names"][spot] == "DeerTrophy")
bought = [k for k in v.data if k.startswith("got/")]
place = next(k for k in bought if "/m" in k)
number = int(place.split("/m")[1].split("s")[0]) - 1
home["walls"][number] = v.wall(home, "Stone_Wall_A")
v.ready(); v.night(); v.hours(8, 20)
check("a wall you rebuilt is not taken for a refusal", "no/" + place[4:] not in v.data, [k for k in v.data if k.startswith("no/")])

v = Homes(houses=1, coins=9000.0)
v.hours(8, 20)
home, late = v.houses[0], 0
for number in range(70):  # you throw out everything they bring home
    v.ready(); v.night(); v.hours(8, 20)
    for w in home["walls"]:
        w["names"][:] = [allowed[0] for allowed, _ in KINDS[w["kind"]]]
    for f in home["furniture"]:
        f["Variant"] = 0
    late = len(v.paid) if number == 50 else late
places = sum(names in (INNER, CURTAINS, DOORS) for w in home["walls"] for names, _m in KINDS[w["kind"]]) + len(home["furniture"])
check("whoever clears a place again and again is left in peace", 8 <= len(v.paid) <= places and len(v.paid) == late, (len(v.paid), late, places))

# ---------------------------------------------------------------- you are quicker than they are
v = Homes(houses=1, coins=3000.0, metres=20.0)
v.hours(8, 20); v.taste(v.houses[0], "shelves:5")
for item in v.houses[0]["furniture"]:
    item["BlockCustomisation"] = True
v.ready(); v.night(); v.hours(8, 20, ticks=100)
for w in v.houses[0]["walls"]:  # while they wait for you to leave, you fill every place yourself
    for s, (names, _m) in enumerate(KINDS[w["kind"]]):
        w["names"][s] = "DeerTrophy" if names is INNER else "WindowCurtain_B" if names is CURTAINS else "Door_D_Left" if names is DOORS else w["names"][s]
before = [list(w["names"]) for w in v.houses[0]["walls"]]
v.metres = 100.0
v.ticks(100)
check("what you put up in the meantime stays, and they keep their money", [w["names"] for w in v.houses[0]["walls"]] == before and not v.paid and any("not possible any more" in x for x in v.log), v.log[-2:])

# ---------------------------------------------------------------- when the game does not do what we expect
v = Homes(houses=4, coins=900.0)
stock = {i: v.resource.amount(i) for i in PRICES}
v.fault = "hang"
for item in (f for h in v.homes() for f in h["furniture"]):
    item["BlockCustomisation"] = True
v.days(25)
check("nothing can be put up: material back, nobody pays, the module stops after two tries", stock == {i: v.resource.amount(i) for i in PRICES} and not v.paid and any("stopped changing" in s for s in v.says), v.says)
check("it stops quietly, only once", len(v.says) == 1 and "Homes" not in v.says[0], v.says)
v = Homes(houses=4, coins=900.0)
v.fault = "pay"
v.days(25)
check("the money can't be booked: the piece goes away again and the material comes back", {i: v.resource.amount(i) for i in PRICES} == stock and not any(v.look(h) for h in v.homes()), [v.look(h) for h in v.homes()])
v = Homes(houses=4, coins=900.0)
v.fault = "wrong place"
for item in (f for h in v.homes() for f in h["furniture"]):
    item["BlockCustomisation"] = True
v.days(25)
check("a piece in the wrong place counts as failed", not v.paid and any("stopped changing" in s for s in v.says), v.says)
v = Homes(houses=4, coins=900.0)
v.resource.fault = "take"
v.days(25)
check("material that can't be taken: nothing is put up, nobody pays", not v.changes and not v.paid)

# ---------------------------------------------------------------- quiet, and never right after a save
v = Homes(houses=1, coins=900.0, metres=20.0)
v.hours(8, 20); v.ready(); v.night(); v.hours(8, 12, 20, ticks=300)
check("while you stand at the house nothing changes", not v.changes)
v.hours(20, ticks=3600)
check("after ten minutes it happens anyway, behind the wall", len(v.paid) == 1, v.log[-3:])
v = Homes(houses=1, coins=900.0, metres=5.0)
v.hours(8, 20); v.ready(); v.night(); v.hours(8, 12, 20, ticks=3600)
check("but never with you in the house", not v.changes)
v = Homes(houses=1, coins=900.0)
v.hours(8, 20); v.ready(); v.night()
v.hour = 8
v.module["newHour"](to_lua(v.time())); v.ticks(20)
v.hour = 20
v.module["newHour"](to_lua(v.time()))
for _ in range(30):
    v.stamp += 1
    v.ticks(10)
check("nothing is booked within three seconds after a save", not v.paid)
v.ticks(40)
check("but soon after", len(v.paid) == 1)

# ---------------------------------------------------------------- families move
v = Homes(houses=2, coins=900.0)
v.days(20)
home, kept = v.houses[0], v.look(v.houses[0])
taste = v.data["taste/" + v.data["head/" + home["id"]]]
v.people[0]["BP_RelationsComponent"]["HouseReference"] = None  # the head leaves, the other one stays
v.hours(8, 20)
check("who stays keeps the taste of the home", v.data["taste/" + v.data["head/" + home["id"]]] == taste and v.data["head/" + home["id"]] == v.people[1]["name"])
v.people[1]["BP_RelationsComponent"]["HouseReference"] = None
v.night(); v.hours(8, 20)
check("an empty house keeps its things", v.look(home) and all(x in v.look(home) for x in kept))
pieces = len(v.look(home))
new = v.person(home)
v.night(); v.hours(8, 20)
check("a new family brings its own taste and has to settle in first", v.data["head/" + home["id"]] == new["name"] and v.data["ready/" + home["id"]] > v.data["days"] and len(v.look(home)) == pieces)
v.houses.remove(v.houses[1])
v.people = [p for p in v.people if dict.get(p["BP_RelationsComponent"], "HouseReference") is home]
v.night(); v.hours(8, 20)
check("a house that is gone is forgotten", not any("Player_House_0001" in k for k in v.data), list(v.data))
v.houses.clear()
v.night(); v.hours(8)
check("when the list of buildings is empty nothing is forgotten", any(k.startswith("got/") for k in v.data))
v = Homes(houses=1)
v.person(v.houses[0], partner=v.player)
v.days(20)
check("a home you share with your wife or husband is yours", not v.changes)

# ---------------------------------------------------------------- an older save, and no money
v = Homes(houses=3, coins=900.0)
v.days(8)
older = LuaTable(v.data)
pieces = [v.look(h) for h in v.homes()]
v.days(15)
for h, look in zip(v.homes(), pieces):  # the game goes back, and so do our notes
    for w in h["walls"]:
        w["names"][:] = [allowed[0] for allowed, _ in KINDS[w["kind"]]]
    for f in h["furniture"]:
        f["Variant"] = 0
    for kind, slot, name in [x for x in look if len(x) == 3]:
        next(w for w in h["walls"] if w["kind"] == kind and w["names"][slot] in ("Empty", "Door_A_Left"))["names"][slot] = name
    for row, variant in [x for x in look if len(x) == 2]:
        next(f for f in h["furniture"] if f["row"] == row)["Variant"] = variant
v.save["furnishing"] = older
v.module["worldLoaded"]()
v.days(15)
check("after loading an older save it just goes on", not v.errors() and len(v.paid) > 5, v.errors()[:2])
v = Homes(houses=3, money="log")
v.days(20)
check("real without a real economy stays a trial and says why", not v.changes and any("economy_mode = real" in x for x in v.log) and not v.paid)
v = Homes(houses=3, economy=False, mode="log")
v.days(3)
check("no economy at all: wishes without money", any("nobody has money yet" in x for x in v.log) and not v.errors(), v.errors())
v = Homes(houses=3, tested=False)
v.days(20)
check("real without a passed test changes nothing", not v.changes and any("has to pass first" in x for x in v.log))
v = Homes(houses=3, mode="off")
v.log.clear()
v.days(5)
check("off is off", not v.changes and not v.log and not v.wishes)

# ---------------------------------------------------------------- inside and outside marked alike
v = Homes(houses=4, coins=900.0, marks=1)
v.days(30)
check("if the game marks inside and outside the same, walls are left alone", not any(k in KINDS and s != 1 for _h, k, s, *_x in v.changes) and any("left alone because they could be outside" in x for x in v.log), v.changes)

# ---------------------------------------------------------------- the test mode
v = game_test()
result = v.stores["furnishing_tests"]
check("test: shelf, candlestick and swaps pass", all(result.get("passed/" + x) == "yes" for x in ("shelf", "light", "swap")), dict(result))
check("test: you are told where to look and what to do", any("save under a NEW name" in s for s in v.says), v.says)
check("test: one shelf, one candlestick and one other fireplace are up", sorted(n for *_x, n in v.hanging(v.houses[0])) == ["Candlestick", "Shelf_A"] and v.swapped(v.houses[0]) == [("SimpleFireplace", 1)], v.look(v.houses[0]))
check("test: nothing is taken or paid", {i: v.resource.amount(i) for i in PLENTY} == PLENTY and not v.paid)
check("test: now all prices are known", {k: x for k, x in v.stores["furnishing_costs"].items()}.items() >= COSTS.items(), dict(v.stores["furnishing_costs"]))
v.pawn = "Player_2"
v.boot(); v.ticks(20)
check("test: after loading everything is checked and put back", result.get("passed/save") == "yes" and not v.look(v.houses[0]) and result.get("finished") == "1", (dict(result), v.look(v.houses[0])))
check("test: it doesn't start again", v.ticks(600) is None and not v.look(v.houses[0]))
v = game_test()
v.ticks(3200)
check("test: without saving it is all put back after ten minutes", not v.look(v.houses[0]) and v.stores["furnishing_tests"].get("finished") == "1" and "passed/save" not in v.stores["furnishing_tests"])
check("test: no note is left", not any(k.startswith("up/") for k in v.stores["furnishing_tests"]))
v = game_test()
v.boot()
check("test: after Ctrl+R it is put back, but says nothing about saving", not v.look(v.houses[0]) and "passed/save" not in v.stores["furnishing_tests"])
v = game_test()
for w in v.houses[0]["walls"]:
    w["names"][:] = [a[0] for a, _ in KINDS[w["kind"]]]
v.pawn = "Player_2"
v.boot()
check("test: pieces that don't survive saving are a failure", v.stores["furnishing_tests"].get("passed/save") == "no")
v = game_test()
v.config["furnishing_mode"] = "off"
v.boot()
check("test: even switched off afterwards, nothing of it is left", not v.look(v.houses[0]), v.look(v.houses[0]))
v = game_test()
v.module["stop"]()
check("test: stopping in the middle puts everything back", not v.look(v.houses[0]))
v = game_test("hang")
check("test: a wall that can't be changed fails, all three ways are tried", v.stores["furnishing_tests"]["passed/shelf"] == "no" and sum('"player": no' in x for x in v.log) >= 1, dict(v.stores["furnishing_tests"]))
v = game_test("swap")
check("test: so does a bed", v.stores["furnishing_tests"]["passed/swap"] == "no" and v.stores["furnishing_tests"]["passed/shelf"] == "yes")
v = game_test("outside")
check("test: a shelf on the outer side fails", v.stores["furnishing_tests"]["passed/shelf"] == "no")
v = Homes(houses=2, mode="test", tested=False, metres=200.0)
v.ticks(300)
check("test: far from any house it only asks once", len(v.says) == 1 and "go next to" in v.says[0], v.says)

# ---------------------------------------------------------------- a big village
v = Homes(houses=100, per_house=2, coins=500.0)
v.night()
worst, total, v.hour = 0, 0, 8
v.module["newHour"](to_lua(v.time()))
for hour in range(8, 21):
    v.hour = hour
    if hour > 8:
        v.module["newHour"](to_lua(v.time()))
    for _ in range(90 if hour == 8 else 25):
        Obj.reads = 0
        v.module["tick"]()
        worst, total = max(worst, Obj.reads), total + Obj.reads
thought = sum(v.data.get("seen/" + h["id"]) == v.data["days"] for h in v.homes())
check("200 people in 100 houses: everybody had a turn on the same day", thought == 100, thought)
check("200 people in 100 houses: never more than a few hundred readings per tick", worst < 400, worst)
check("200 people in 100 houses: no errors", not v.errors(), v.errors()[:2])
print(f"       most readings in one tick {worst}, {total} on the whole day")

# ---------------------------------------------------------------- the lines proposed for the economy, against the real economy files
PLAN_LINES = '''
-- Somebody pays for something that is not on a stall's list. The money goes the same way as at a stall.
function Plan.pay(saved, id, amount)
    payTill(saved, id, amount, { spent = 0, sales = 0 })
end

return Plan
'''
PAY_LINES = '''
-- People pay together for something that is not on a stall's list, for example a shelf for their home: a list of { id, amount in tenths of
-- a coin }. Everybody pays or nobody.
function Economy.pay(bill)
    if not real or broken or not saved.lastDay then return false end
    local new = Plan.copy(saved)
    for _, part in ipairs(bill) do Plan.pay(new, part.id, part.amount) end
    if Plan.problem(new) then return false end
    keep(new)
    return true
end

return Economy
'''
folder = tempfile.mkdtemp()
for file, lines, last in (("economy_plan", PLAN_LINES, "return Plan"), ("economy", PAY_LINES, "return Economy")):
    source = open(script(file), encoding="utf-8").read().rstrip()
    assert source.endswith(last)
    with open(os.path.join(folder, file + ".lua"), "w", encoding="utf-8") as out:
        out.write(source if f"function {'Plan' if 'plan' in file else 'Economy'}.pay(" in source else source[:-len(last)] + lines)
services = Services({"economy_mode": "real", "economy_walks": "no"})
books = services.save["economy"] = LuaTable({"lastDay": 1, "purse": 1000, "due": 50, "given": 0, "away": 0, "outside": 6050, "coins/a": 3000, "coins/b": 2000})
nothing = lambda *a: []  # noqa: E731
have = {"core": services.core(), "world": LuaTable(time=lambda: [None]), "demand": LuaTable(set=nothing, all=lambda: [LuaTable()]), "people": LuaTable(all=lambda: [LuaTable()], round=1),
        "influence": LuaTable(join=nothing, leave=nothing, tick=nothing), "goods": LuaTable(), "economy_game": LuaTable(lookAtOutfits=nothing), "economy_walk": LuaTable(worldLoaded=nothing, stop=nothing)}
have["economy_plan"] = load(os.path.join(folder, "economy_plan.lua"), have, GAME)
money = load(os.path.join(folder, "economy.lua"), have, GAME)
money["worldLoaded"]()
check("economy: a bill is paid like at a stall", money["pay"](to_lua([dict(id="a", amount=901), dict(id="b", amount=100)])) == [True] and (books["coins/a"], books["coins/b"], books["purse"], books["due"]) == (2099, 1900, 1501, 550), dict(books))
check("economy: the books still balance", have["economy_plan"]["problem"](books) == [None], have["economy_plan"]["problem"](books))
before = dict(books)
check("economy: too much is refused, and nobody pays a part of it", money["pay"](to_lua([dict(id="a", amount=100), dict(id="b", amount=99999)])) == [False] and dict(books) == before)
check("economy: strangers can't pay", money["pay"](to_lua([dict(id="nobody", amount=10)])) == [False] and dict(books) == before)

print("all good" if not failures else f"{failures} FAILED")
sys.exit(failures > 0)
