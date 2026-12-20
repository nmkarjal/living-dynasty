"""The hauler with a pretend village, against the real module files. Run: python -I tools/test_hauler.py"""
import os
import sys
import time

sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "tools"))
from mini_lua import LuaTable, load, to_lua  # noqa: E402
from pretend_goods import GAME, Checker, Inventory, Services, script, text  # noqa: E402

check = Checker()
start = time.time()
ITEMS = {  # weight, storage, food, tool job
    "Berry": (0.1, "food", 0.01, 0), "DriedMeat": (0.2, "food", 0.12, 0), "SaltedMeat": (0.3, "food", 0.12, 0), "Meat": (0.5, "food", 0.09, 0),
    "Onion": (0.1, "food", 0.1, 0), "Salt": (0.1, "food", 0, 0), "RoastedMeat": (0.4, "food", 0.12, 0), "Log": (2.0, "resource", 0, 0), "Stick": (0.1, "resource", 0, 0),
    "Firewood": (0.5, "resource", 0, 0), "CopperSkinningKnife": (0.5, "resource", 0, 3), "CopperAxe": (2.0, "resource", 0, 1), "OnionSeed": (0.1, "resource", 0, 0),
    "WheatGrain": (0.1, "resource", 0, 0), "Anvil": (40.0, "resource", 0, 0)}
WEIGHTS = {name: row[0] for name, row in ITEMS.items()}
LODGE = [("Meat", []), ("SaltedMeat", ["Meat", "Salt"]), ("DriedMeat", ["Meat"])]
real_files = {name: load(script(name)) for name in ("hauler_plan", "buildplan")}


class Village(Services):
    """shops = list of (building name, products, chest contents, x in metres). The storages stand at 0."""

    def __init__(self, shops, food=0.0, resource=0.0, mode="real", villagers=0, player=9999.0, limit=2000.0, store=None, storages=("food", "resource")):
        super().__init__({"hauler_mode": mode}, store)
        self.hour, self.day, self.season, self.player, self.storages = 8.0, 1, 0, player, storages
        self.food, self.resource = Inventory(WEIGHTS, limit), Inventory(WEIGHTS, limit)
        if food:
            self.food.fill("Salt", food / 0.1)
        if resource:
            self.resource.fill("Stick", resource / 0.1)
        self.demand, self.used, self.buildings, self.chests, self.walks, self.carried, self.taken = {}, {}, [], [], 0, [], {}
        self.borrowed = set()
        for number, (name, products, contents, x) in enumerate(shops):
            building = LuaTable(valid=True, name=name, id=f"{name}{number}", x=float(x), products=products, power=100)
            building["class"] = f"BP_Building_{name}_C"
            chest = LuaTable(valid=True, GetFName=lambda s, n=number: [text(f"Chest{n}")], InventoryComponent=Inventory(WEIGHTS, 500.0, **contents), x=float(x),
                             GetAttachParentActor=lambda s, b=building: [b])
            self.buildings.append(building)
            self.chests.append(chest)
        self.npcs = []
        for number in range(villagers):
            self.npcs.append(LuaTable(valid=True, ID=text(f"N{number}"), HasInfant=False, x=20.0, Building=None, Work=None, busy=False,
                                      BP_CharacterStatsComponent=LuaTable(Age=30.0 if number else 8.0, Name=text(f"Name{number}"))))
        self.boot()

    def chest(self, number=0):
        return self.chests[number]["InventoryComponent"]

    def boot(self):
        self.firsts["BP_VillageManager_C"] = LuaTable(valid=True, FoodStorageInventory=self.food, ResourceStorageInventory=self.resource)

        def item(name):
            if name not in ITEMS:
                return [None]
            weight, storage, food, tool = ITEMS[name]
            return [to_lua(dict(weight=weight, storage=storage, food=food, tool=tool, hp=100.0))]

        def storage(kind):
            inventory = self.food if kind == "food" else self.resource
            return [to_lua(dict(weight=inventory["CurrentTotalWeightOfInventory"], limit=inventory["FinalOverloadWeight"])) if kind in self.storages else None]

        def place(thing):
            return [to_lua(dict(X=thing["x"] * 100.0, Y=0.0, Z=0.0))]

        def products(building, season):
            return [to_lua([dict(item=i, key=i, costs=[dict(item=c, count=1) for c in costs], power=[building["power"]] * 4) for i, costs in building["products"]])]

        world = {"item": item, "stock": lambda i: [self.food.amount(i) + self.resource.amount(i)], "storage": storage, "foods": lambda: [to_lua({"Berry": 0.01, "DriedMeat": 0.12})],
                 "population": lambda: [len(self.npcs)], "yesterday": lambda: [to_lua(self.used), to_lua({})], "buildings": lambda: [LuaTable(enumerate(self.buildings, 1))],
                 "chests": lambda: [LuaTable(enumerate([c for c in self.chests if c["InventoryComponent"]["CurrentTotalWeightOfInventory"] > 0], 1))],
                 "countIn": lambda c, i: [c["InventoryComponent"].amount(i)], "buildingName": lambda b: [b["name"]], "buildingId": lambda b: [b["id"]],
                 "place": place, "metres": lambda a, b: [abs(a["X"] - b["X"]) / 100.0], "metersToPlayer": lambda a: [abs(a["x"] - self.player)], "products": products,
                 "storageBuildings": lambda k: [to_lua([dict(building=LuaTable(valid=True, name="Storage", x=0.0))]) if k in self.storages else LuaTable()],
                 "villagers": lambda: [LuaTable(enumerate(self.npcs, 1))],
                 "workplace": lambda n: [n.get("Work")],
                 "time": lambda: [to_lua(dict(hour=int(self.hour), exact=self.hour, day=self.day, season=self.season))]}

        def take(npc, name):
            body = LuaTable(npc=npc, id=npc["ID"]["ToString"](None)[0], name=name, blocked=False)
            self.borrowed.add(name)
            self.taken[body["id"]] = body
            return [body]

        def walk(body, goal):
            self.walks += 1
            x, step = body["npc"]["x"], 1.5
            target = goal["X"] / 100.0
            body["npc"]["x"] = target if abs(target - x) <= step else x + (step if target > x else -step)
            return [abs(body["npc"]["x"] - target) < 2]

        actors = {"canTake": lambda n: [not n["busy"] and n["ID"]["ToString"](None)[0] not in self.taken], "take": take, "walk": walk,
                  "giveBack": lambda b: self.taken.pop(b["id"], None) and [] or [], "isUsable": lambda b: [True], "isBusy": lambda b: [False],
                  "pickUp": lambda b, i: self.carried.append(i) or [], "putDown": lambda b: [], "wakeUp": lambda n: self.log.append("woke up") or []}
        have = {"core": self.core(), "world": LuaTable(world), "names": LuaTable(), "actors": LuaTable(actors),
                "demand": LuaTable(all=lambda: [to_lua(self.demand)]), **real_files}
        have["goods"] = load(script("goods"), have, GAME)
        have["hauler_game"] = load(script("hauler_game"), have, GAME)
        self.module = load(script("hauler"), have, GAME)
        self.module["worldLoaded"]()
        self.ticks(30)

    def ticks(self, count):
        for _ in range(count):
            self.module["tick"]()

    def go(self, hours, step=0.1, ticks=10):
        """Time goes by. step = how far the clock jumps at once, in hours."""
        done = 0.0
        while done < hours - 1e-9:
            before = int(self.hour)
            self.hour, done = self.hour + step, done + step
            if self.hour >= 24:
                self.hour, self.day = self.hour - 24, self.day + 1
            if int(self.hour) != before:
                self.module["newHour"](None)
            self.ticks(ticks)

    def total(self, item):
        owed = self.save.get("hauler", {}).get("owed/" + item, 0)
        return self.food.amount(item) + self.resource.amount(item) + sum(c["InventoryComponent"].amount(item) for c in self.chests) + owed


# ------------------------------------------------ what is carried and what stays
MIX = dict(Meat=8, SaltedMeat=37, DriedMeat=76, Salt=286, CopperSkinningKnife=15, OnionSeed=5)
v = Village([("HuntingLodge", LODGE, MIX, 60)])
v.go(10)
check("own goods go to the food storage", v.food.amount("DriedMeat") == 76 and v.food.amount("SaltedMeat") == 37, v.log)
check("tools, ingredients and other things stay", {i: v.chest().amount(i) for i in ("Meat", "Salt", "CopperSkinningKnife", "OnionSeed")}
      == dict(Meat=8, Salt=286, CopperSkinningKnife=15, OnionSeed=5), v.chest().stacks)
check("nothing lost, no errors", all(v.total(i) == n for i, n in MIX.items()) and not v.errors(), v.errors())
v = Village([("FarmShed", [], dict(Onion=264, OnionSeed=183, WheatGrain=209), 60)])
v.go(10)
check("a farm: vegetables go, seeds and grain stay", v.food.amount("Onion") == 264 and v.chest().amount("OnionSeed") == 183 and v.chest().amount("WheatGrain") == 209, v.log)
v = Village([("Woodshed", [("Stick", [])], dict(Stick=10), 60)], mode="log")
v.go(10)
check("trial: nothing is moved, the log says what would be", v.chest().amount("Stick") == 10 and v.chest().calls == 0 and any("trial" in l for l in v.log) and not v.taken, v.log)

# ------------------------------------------------ room, order, weight
v = Village([("HerbalistsHut", [("Berry", [])], dict(Berry=300), 60)], food=1960.0)
v.go(10)
check("a full storage: nothing is carried", v.food.amount("Berry") == 0 and v.chest().amount("Berry") == 300 and "no room" in v.module["summary"]()[0], v.module["summary"]())
v.food.stacks["Salt"][0][0] -= 800; v.food.weigh()  # 80 kg eaten
v.go(24)
check("room again: it is filled up to 95%, the rest waits", 1890 < v.food["CurrentTotalWeightOfInventory"] <= 1900.01 and v.total("Berry") == 300, v.food["CurrentTotalWeightOfInventory"])
v = Village([("HerbalistsHut", [("Berry", [])], dict(Berry=300), 60)], food=1960.0)
v.used = {"Berry": 50}
v.go(10)
check("short goods may use the last room too", v.food.amount("Berry") == 300, v.food.amount("Berry"))
v = Village([("Woodshed", [("Log", [])], dict(Log=30), 60), ("Kitchen", [("RoastedMeat", [])], dict(RoastedMeat=40), 60)])
v.demand = {"RoastedMeat": 30}
v.module["worldLoaded"](); v.ticks(30); v.go(0.2)
first = next(l for l in v.log if "HAUL trip" in l)
check("shortages first", "Kitchen" in first, first)
check("25 kg at most: 12 logs", "12 Log, 24.0 kg" in "\n".join(l for l in v.log if "Woodshed" in l) or v.go(10) or any("12 Log, 24.0 kg" in l for l in v.log), v.log)
v = Village([("Smithy", [("Anvil", [])], dict(Anvil=2), 60)])
v.go(10)
check("one heavy piece is always a trip", v.resource.amount("Anvil") == 2, v.log)
v = Village([("Woodshed", [("Stick", [])], dict(Stick=10), 60)], storages=("food",))
v.go(10)
check("no resource storage: nothing happens", v.chest().amount("Stick") == 10 and not v.errors(), v.errors())
v = Village([])
v.go(10)
check("no workplaces at all", not v.errors() and "Nothing" in v.module["summary"]()[0], v.errors())

# ------------------------------------------------ nothing vanishes, nothing is doubled
SHOP = [("HerbalistsHut", [("Berry", [])], dict(Berry=120), 60)]
for fault, where in (("take", "chest"), ("put", "food"), ("double", "food")):
    v = Village(SHOP)
    (v.chest() if where == "chest" else v.food).fault = fault
    v.go(30)
    stops = any("stops" in s for s in v.says)
    check(f"broken call '{fault}': still 120 berries" + ("" if fault == "double" else ", and it stops with one message"),
          v.total("Berry") == 120 and (fault == "double" or stops and len(v.says) == 1), (v.total("Berry"), v.says, v.errors()))
v = Village(SHOP)
v.food.fault = v.chest().fault_put = "put"
real_add = v.chest()["AddItemToInventory"]
v.chest()["AddItemToInventory"] = lambda *a: []  # going back fails as well
v.go(10)
check("nowhere to put it: it is owed, not lost", v.total("Berry") == 120 and v.save["hauler"].get("owed/Berry", 0) > 0, v.log)
v.food.fault, v.chest()["AddItemToInventory"] = None, real_add
v.module["worldLoaded"](); v.ticks(30); v.go(30)
check("later it is given back", v.food.amount("Berry") == 120 and "owed/Berry" not in v.save["hauler"], (v.food.amount("Berry"), v.save))
v = Village(SHOP)
v.chest().readable = False
v.chest().stacks["Berry"] = [[60, 1.0, 0, 100.0], [60, 0.4, 0, 100.0]]
v.go(10)
check("unknown freshness: all arrive", v.food.amount("Berry") == 120, v.log)
v = Village(SHOP)
v.chest().stacks["Berry"] = [[60, 1.0, 0, 100.0], [60, 0.4, 0, 100.0]]
v.go(10)
check("freshness travels along", sorted((s[1], s[0]) for s in v.food.stacks["Berry"]) == [(0.4, 60), (1.0, 60)], v.food.stacks)
v = Village(SHOP)
v.chest().between = lambda inventory, item: inventory.fill(item, 1)  # the hut makes one more in the same moment
v.go(0.5)
made = v.chest().calls
check("production in the same moment is no mistake", v.total("Berry") == 120 + made and not v.errors(), (v.total("Berry"), made, v.errors()))

# ------------------------------------------------ the player, time and other saves
v = Village(SHOP)
v.go(0.5)
v.chest().stacks["Berry"] = []; v.chest().weigh()
v.go(5)
check("you emptied the chest yourself", not v.errors() and not v.says, v.errors())
v = Village(SHOP)
v.chests[0]["valid"] = False
v.go(5)
check("the building is gone", not v.errors(), v.errors())
v = Village(SHOP)
v.hour = 22.0
v.module["worldLoaded"](); v.ticks(30); v.go(8, step=8)
check("at night nobody carries", v.food.amount("Berry") == 0)
v = Village([("Woodshed", [("Log", [])], dict(Log=60), 60)])
v.go(9, step=9)
check("skipped hours count: five trips", v.resource.amount("Log") == 60, v.resource.amount("Log"))
v = Village(SHOP)
v.go(10)
v.food.stacks.pop("Berry"); v.chest().stacks["Berry"] = [[50, 1.0, 0, 100.0]]; v.chest().weigh(); v.food.weigh(); v.hour = 8.0
v.module["worldLoaded"](); v.ticks(30); v.go(10)
check("an older save: simply carries what lies there now", v.food.amount("Berry") == 50 and not v.errors(), v.errors())

# ------------------------------------------------ near you
v = Village([("Woodshed", [("Log", [])], dict(Log=60), 60)], villagers=4, player=60.0)
v.go(3, step=1 / 155, ticks=5)
far = Village([("Woodshed", [("Log", [])], dict(Log=60), 60)], villagers=4)
far.go(3, step=1 / 155, ticks=5)
check("near you somebody carries it visibly, never a child", v.walks > 20 and "Log" in v.carried and "Name0" not in v.borrowed, v.borrowed)
check("watching costs at most one trip", far.resource.amount("Log") - v.resource.amount("Log") <= 12 and v.resource.amount("Log") > 0, (far.resource.amount("Log"), v.resource.amount("Log")))
check("at most two at once", len(v.taken) <= 2)
v.module["stop"]()
check("switching off halfway: everybody is free, nothing lost", not v.taken and v.total("Log") == 60 and not v.stores["hauler"], v.stores)
v = Village([("Woodshed", [("Log", [])], dict(Log=60), 60)], villagers=1, player=60.0)  # only a child
v.go(3)
check("nobody has time: it still gets done", v.resource.amount("Log") > 0 and not v.walks)
v = Village([("Woodshed", [("Log", [])], dict(Log=60), 60)], villagers=3, player=60.0)
v.go(0.1)
busy = list(v.taken)
v.module["worldLoaded"]()
check("after Ctrl+R whoever was borrowed is woken up", busy and "woke up" in v.log and not v.stores["hauler"], (busy, v.stores))

v = Village([("Woodshed", [("Log", [])], dict(Log=60), 60), ("Kitchen", [("RoastedMeat", [])], {}, 90)], villagers=4, player=60.0)
house = LuaTable(valid=True, name="House_1", id="house", x=10.0)
for npc in v.npcs[1:]:
    npc["Building"], npc["Work"] = house, v.buildings[1]  # cooks on their way home: the game shows the house there, but they have a job
v.go(3)
check("somebody with a job is never borrowed, also when the game shows the house as their building", not v.borrowed and v.resource.amount("Log") > 0, v.borrowed)
v.npcs[2]["Work"], v.buildings[0]["power"] = v.buildings[0], 0
v.chest().stacks["Log"] = [[60, 1.0, 0, 100.0]]; v.chest().weigh(); v.hour = 8.0
v.module["worldLoaded"](); v.ticks(30); v.go(2)
check("a woodcutter with nothing to make carries their own logs", v.borrowed == {"Name2"}, v.borrowed)

# ------------------------------------------------ a big village
v = Village([("HerbalistsHut", [("Berry", [])], dict(Berry=100), 30 + i) for i in range(150)], villagers=200)
v.ticks(200); v.go(20)
check("150 workplaces: nothing lost, all in time", v.total("Berry") == 15000 and v.food.amount("Berry") > 1000 and not v.errors(), v.errors()[:3])
print(f"{time.time() - start:.1f} s")
check.done()
