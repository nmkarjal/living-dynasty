"""Plays the real test village for a year, once with the old Production Manager and once with the new one, and compares them.

    python -I tools/sim/manager_year.py                        what both do on the first morning, under a minute
    python -I tools/sim/manager_year.py run new 0 30           days 0 to 29 with the new one, about a minute. The next part goes on from there
    python -I tools/sim/manager_year.py table                  compares everything that was played

Who: "new" = staging/manager (or mods/ once it is installed), "old" = the version of 2026-12-20, "old-on" = the same, but with everything switched on
that was on before the manager lost those settings. Options: a save file, --hauler (goods in chests are carried to the storages), --hourly (a round
every hour like in the game, about 8 times slower, keeps its own result).

The decisions come from the real Lua files. Around them is a simple village: workers, recipes, rates, storages and tools from the newest save.
[save], [log], [file] = read from the game. [guess] = not proven: firewood in spring and winter, how often you build, when crops are ripe (taken from
the season plans of the fields in the save), and how long iron and bronze tools last. People, moods and buildings stay the same all year.
"""
import csv
import json
import os
import pickle
import re
import shutil
import sys
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, "tools"))
import gvas  # noqa: E402  our own save parser
from mini_lua import LuaError, LuaTable, load, to_lua  # noqa: E402

STAGING = os.path.join(ROOT, "staging", "manager")
SCRIPTS = os.path.join(ROOT, "mods", "LivingVillage", "Scripts")
WORK = os.path.join(tempfile.gettempdir(), "living-village-manager-year")
DAYS_PER_SEASON = 30           # [save]
ROUNDS = (6, 13)               # the manager looks twice a day instead of every hour, otherwise a year takes hours to calculate
HOURLY = "--hourly" in sys.argv   # like in the game, to see whether the plan goes back and forth
PEOPLE = 39                    # [log]
SKILL = {"Woodshed": "E", "ExcavationShed": "E", "Well": "E", "Workshop": "C", "Sewing": "C", "Smithy": "C", "Kitchen": "C", "HuntingLodge": "H", "FishingHut": "S",
         "HerbalistsHut": "S"}  # the others use farming
GATHERING = ("Woodshed", "ExcavationShed", "HuntingLodge", "FishingHut", "HerbalistsHut", "Well")   # Balanced: levels above 3 count half
TALENT = 1.15                  # Inspiring Speech, level 3 [save]. The manager can't read it
EATS = 0.267                   # food and water per person and day [save: 50 servings for 25 people in 1.5 days]
WOOD = (28, 6.5, 28, 56)       # firewood points per person and day: [guess, save, save, guess]
DRINKS = {"BucketWithWater": (10, 2.0, "Bucket"), "WaterskinWithWater": (4, 1.0, "Waterskin")}   # servings, value, what comes back [save]
HP = {"StoneAxe": 50, "CopperAxe": 150, "BronzeAxe": 300, "IronAxe": 600, "StoneSkinningKnife": 40, "CopperSkinningKnife": 120, "BronzeSkinningKnife": 240, "IronSkinningKnife": 480,
      "FishingSpear": 20, "Pickaxe": 800, "BronzePickaxe": 400, "StonePickaxe": 50, "CopperHoe": 128, "StoneHoe": 50, "WoodenHoe": 30, "BronzeHoe": 256, "IronHoe": 512, "Bag": 120,
      "SimpleSack": 40, "WoodenBuildingHammer": 50, "CopperBuildingHammer": 400, "BronzeBuildingHammer": 600, "IronBuildingHammer": 800, "Shovel": 50, "CopperShovel": 150,
      "BronzeShovel": 300, "IronShovel": 600}   # [save] for stone and copper tools, pickaxe, hoe and bag, the rest [guess]
FAMILIES = {1: ["IronAxe", "BronzeAxe", "CopperAxe", "StoneAxe"], 2: ["Pickaxe", "BronzePickaxe", "StonePickaxe"],
            3: ["IronSkinningKnife", "BronzeSkinningKnife", "CopperSkinningKnife", "StoneSkinningKnife"],
            4: ["IronBuildingHammer", "BronzeBuildingHammer", "CopperBuildingHammer", "WoodenBuildingHammer"], 5: ["IronHoe", "BronzeHoe", "CopperHoe", "StoneHoe", "WoodenHoe"],
            10: ["Waterskin"], 11: ["Bag", "SimpleSack"], 12: ["IronShovel", "BronzeShovel", "CopperShovel", "Shovel"], 14: ["Bucket"], 19: ["FishingSpear"]}
# Nobody in the village uses these up, and leaving them out saves a lot of time.
NEVER = re.compile(r"Potion|Poisoned|Dye|Decolour|FlowerVase|Mace|Sword|Pick$|BattleAxe|Dagger|Shield|Helmet|Armour|Bracers|Legwear|Greaves|Collar|Arrow|Bolt|Pike$|Bow$|Cudgel"
                   r"|Crossbow|Horse|Saddle|Backpack|Pouch|Basket|Crate|Torch|Ladle|Spoon|Wheel|Cup$|Throwing")
SEWN = ("LinenThread", "WoolThread", "LinenFabric", "WoolFabric", "SimpleSack", "Bag", "Waterskin")
# crop: item, sown in, ripe in, pieces per square, squares [save]. One seed and one fertilizer per square [save]. Sown [file], ripe [guess]
CROPS = [("Onion", 0, 1, 10, 28), ("Cabbage", 0, 1, 8, 28), ("Cabbage", 1, 2, 8, 84), ("Carrot", 0, 2, 10, 28), ("Beetroot", 0, 2, 8, 28), ("Wheat", 0, 2, 6, 28), ("Wheat", 2, 1, 6, 28),
         ("Rye", 2, 0, 6, 140)]
STALL = 4.47 * 10              # coins of goods a day for each thing that is on sale at 10% [log]
ON_SALE = ("Meat", "RoastedMeat", "SaltedMeat", "DriedMeat", "Fish", "RoastedFish", "SaltedFish", "DriedFish")   # [save]
HOUSES = [dict(Log=63, Plank=36, Rock=12), dict(Log=32, Stick=80, Rock=12, Straw=48)]   # wooden and wattle house [file]
HOUSE_EVERY = 12               # days [guess]
BUILT_PER_DAY = 60             # pieces that four builders put in place [rule]
# What was switched on before the manager lost it [log of 2026-12-20, 01:21]
SWITCHED_ON = {"FishingHut": dict(Roach=12, Perch=20, Pike=35, DriedFish=10, Fish_Roach=2, Fish_Perch=16, Fish_Pike=5), "Well": dict(BucketWithWater=50, WaterskinWithWater=50),
               "Woodshed": dict(Log=60, Firewood=40), "Sewing": dict(Waterskin=20), "HuntingLodge": dict(Meat=40, SaltedMeat=20, DriedMeat=20, Leather=10, Fur=10),
               "HerbalistsHut": dict(Berry=50, MorelMushroom=40), "Kitchen": dict(RoastedMeat_RawMeat=10, RoastedMeat_SaltedMeat=10, RoastedFish_RawFish=10, RoastedFish_SaltedFish=10)}


class Tables:
    def __init__(self):
        with open(os.path.join(ROOT, "dumps/lab/items.csv"), encoding="utf-8") as file:
            self.items = {row["name"]: row for row in csv.DictReader(file)}
        with open(os.path.join(ROOT, "dumps/run4/tables.json"), encoding="utf-8") as file:
            rates = json.load(file)["rates"]
        self.rates = {name.split("_")[2].lower(): row for name, row in rates.items()}
        self.recipes = {}
        for path in ("dumps/run4/test_log.txt", "mods/LivingVillage/data/log.txt"):
            with open(os.path.join(ROOT, path), encoding="utf-8", errors="replace") as file:
                for m in re.finditer(r"recipe (\w+) = (\d+) (\w+) from \[([^\]]*)\] tool=(\d+) wear=([\d.]+)", file.read()):
                    costs = [(part.split()[1], int(part.split()[0])) for part in m[4].split(", ") if part]
                    self.recipes[m[1]] = (m[3], int(m[2]), costs, int(m[5]), float(m[6]))

    def number(self, item, key):
        return float(self.items[item][key]) if item in self.items else 0.0

    def products(self, kind, tier):
        table = self.rates.get((kind + str(tier)).lower()) or self.rates.get((kind + "1").lower()) or self.rates.get(kind.lower()) or {}
        rows = []
        for key, base in table.items():
            if kind == "ExcavationShed":
                key = {"RockNoTool": "Rock", "Straw": "ReedStraw"}.get(key, key)
            elif kind == "Windmill":
                key += "_More"
            if key in self.recipes and not NEVER.search(key) and (kind != "Sewing" or key in SEWN):
                item, makes, costs, tool, wear = self.recipes[key]
                rows.append(dict(key=key, item=item, makes=makes, costs=costs, tool=tool, wear=wear, base=base))
        return rows


def read_save(path):
    """Works on a copy, because the game may be writing."""
    if not path:
        folder = os.path.join(ROOT, "testprofile", "Saved", "SaveGames")
        files = [os.path.join(folder, name) for name in os.listdir(folder) if re.match(r"LV_Lab.*\.sav$", name) and "Label" not in name]
        path = max(files, key=os.path.getmtime)
    with tempfile.TemporaryDirectory() as folder:
        copy = os.path.join(folder, "copy.sav")
        shutil.copy(path, copy)
        return gvas.parse(gvas.load(copy))["properties"]


def counted(entries):
    total = {}
    for entry in entries or []:
        name, count = entry.split()[:2]
        total[name] = total.get(name, 0) + int(count)
    return total


class Village:
    def __init__(self, save, who, hauler=False, people=PEOPLE):
        self.who, self.hauler, self.people, self.t = who, hauler, people, Tables()
        self.day, self.season, self.hour, self.total_days = save["Time"]["Day"], save["Time"]["Season"], ROUNDS[0], 0
        self.stock = counted(save["ResourceStorage_Data"] + save["FoodStorage_Data"])
        self.limit = {"food": 2000.0, "resource": 4000.0}    # [log]
        self.order = [name for name, allowed in save["FoodOrder"] if allowed]
        self.foods = {name: self.t.number(name, "food") for name in self.order if self.t.number(name, "food") > 0}
        workers = {}
        for npc in save["NPCs"]:
            if "Player" in str(npc.get("WorkID")):
                workers.setdefault(npc["WorkID"], []).append(npc)
        self.buildings = {}
        for b in save["Buildings"]:
            kind, tier = re.match(r"(\D+)(\d?)", b["Name"]).groups()
            rows, staff = self.t.products(kind, tier or 1), workers.get(b["ID"], [])
            if not rows and kind != "FarmShed":
                continue
            power = {p["Name"]: list(p["Power"]) for p in b.get("SeasonalProduction", [])}
            active = {p["Name"]: list(p["Seasons"]) for p in b.get("SeasonalProduction", [])}
            strength = 0
            for npc in staff:
                level = npc["Skills"][SKILL.get(kind, "F") + "_L"]
                strength += (3 + (level - 3) * 0.5 if level > 3 and kind in GATHERING else level) * (1 + 0.2 * npc["Mood"] / 100)
            self.buildings[b["ID"]] = dict(name=kind, workers=len(staff), strength=strength, rows=rows, worn={}, table=None,
                                           chest=counted([e for box in b.get("Containers", []) for e in box.get("EQ_Data") or []]),
                                           power={r["key"]: [int(x) for x in power.get(r["key"], [0] * 4)] for r in rows},
                                           active={r["key"]: active.get(r["key"], [False] * 4) for r in rows})
        if who == "old-on":
            for b in self.buildings.values():
                for row in b["rows"]:
                    percent = SWITCHED_ON.get(b["name"], {}).get(row["key"], 0)
                    if percent:
                        b["power"][row["key"]], b["active"][row["key"]] = [percent] * 4, [x > 0 for x in row["base"]]
        self.used, self.made, self.today_used, self.today_made = {}, {}, {}, {}
        need = {}
        for b in save["Buildings"]:
            for part in [m for key in ("BaseModules", "FrameModules", "Modules") for m in b.get(key, []) if not m["FIN"]]:
                for entry in part["BRes"]:
                    need[entry["Name"]] = need.get(entry["Name"], 0) + entry["Count"]
        self.sites = [dict(left=need, since=0)]              # what is placed and not finished [save]
        self.store, self.village_data, self.says, self.log = LuaTable(on="1"), LuaTable(), [], []
        self.sets, self.done, self.rows, self.helps = 0, 0, [], []
        self.boot()

    # ------------------------------------------------------------ the Lua side
    def boot(self):
        is_old = self.who.startswith("old")
        folder = os.path.join(STAGING, "before") if is_old else STAGING if os.path.exists(os.path.join(STAGING, "production.lua")) else SCRIPTS

        def attempt(fn, label=None):
            try:
                return [(fn() or [None])[0]]
            except LuaError as error:
                if label:
                    self.log.append(f"ERROR {label}: {error}")
                return [None]

        def item(name):
            row = self.t.items.get(name)
            return [row and LuaTable(storage="food" if row["storage"] == "0" else "resource", food=float(row["food"]), hp=HP.get(name, 0), price=float(row["price"]),
                                     weight=float(row["weight_kg"]), tool=0)]

        known, families = {}, to_lua(FAMILIES)
        core = LuaTable({"log": lambda t: self.log.append(t) or [], "say": lambda t, who=None: self.says.append((self.total_days, t)) or [], "number": lambda k, d: [d], "try": attempt,
                         "errors": 0, "numbersWithPrefix": lambda p: [LuaTable()], "store": lambda n: [self.store], "save": lambda n: [], "isValid": lambda b: [True],
                         "village": lambda n: [self.village_data]})
        world = LuaTable({
            "time": lambda: [to_lua(dict(hour=self.hour, day=self.day, season=self.season))], "buildings": lambda: [to_lua(list(self.buildings))], "buildingId": lambda b: [b],
            "buildingName": lambda b: [self.buildings[b]["name"]], "workers": lambda b: [self.buildings[b]["workers"]], "products": self.products, "isSeasonal": lambda b: [False],
            "setPower": self.set_power, "stock": lambda i: [int(self.stock.get(i, 0))],
            "yesterday": lambda: [to_lua({k: int(v) for k, v in self.used.items()}), to_lua({k: int(v) for k, v in self.made.items()})],
            "chests": lambda: [to_lua([b for b in self.buildings if self.buildings[b]["chest"]])], "countIn": lambda c, i: [int(self.buildings[c]["chest"].get(i, 0))],
            "isLocked": lambda p: [False], "toolFamilies": lambda: [families], "foods": lambda: [to_lua(self.foods)], "population": lambda: [self.people], "ownTotals": lambda: [""],
            "metersToPlayer": lambda b: [99], "item": lambda i: known.setdefault(i, item(i)), "storage": lambda k: [LuaTable(weight=self.weight(k), limit=self.limit[k])]})
        self.demand = load(os.path.join(SCRIPTS, "demand.lua"))
        have = {"core": core, "world": world, "demand": self.demand, "planner": load(os.path.join(folder, "planner.lua")), "production_game": LuaTable(
            strength=lambda b: [self.buildings[b]["strength"]], daysLeft=lambda t: [DAYS_PER_SEASON - self.day + 1], hasFarm=lambda: [True],
            chests=lambda: [to_lua({b: [dict(chest=b, place=self.buildings[b]["name"])] for b in self.buildings if self.buildings[b]["chest"]})],
            countIn=lambda chests=None, i=None: [sum(int(self.buildings[c["chest"]]["chest"].get(i, 0)) for c in (chests or {}).values())])}
        for name in ("villageplan", "villageadvice"):
            if os.path.exists(os.path.join(folder, name + ".lua")):
                have[name] = load(os.path.join(folder, name + ".lua"))
        source = os.path.join(folder, "production.lua")
        if is_old:                                           # it counts rounds instead of hours, and here there are 12 hours between two rounds
            with open(source, encoding="utf-8") as file:
                text = file.read().replace("hours = hours + 1", "hours = hours + 1" if HOURLY else "hours = hours + 12")
            source = os.path.join(tempfile.gettempdir(), f"manager_year_{self.who}.lua")
            with open(source, "w", encoding="utf-8") as file:
                file.write(text)
        self.module = load(source, have)
        self.module["worldLoaded"]()

    def products(self, b, season):
        place = self.buildings[b]
        if place["table"] is None:
            place["table"] = to_lua([dict(r, costs=[dict(item=i, count=n) for i, n in r["costs"]], noTool=False, needsUnlock=False) for r in place["rows"]])
        rows = LuaTable()
        for index, row in place["table"].items():
            copy, active = LuaTable(row), place["active"][row["key"]]
            copy["power"], copy["active"] = to_lua(place["power"][row["key"]]), to_lua(active)
            copy["inSeason"] = (active[self.season] or not any(active)) and row["base"][self.season + 1] > 0
            rows[index] = copy
        return [rows]

    def set_power(self, b, products, wanted):
        place = self.buildings[b]
        for index, values in wanted.items():
            row = place["rows"][index - 1]
            place["power"][row["key"]] = [values[s] for s in range(1, 5)]
            products[index]["power"] = values
            if any(place["power"][row["key"]]):
                place["active"][row["key"]] = [x > 0 for x in row["base"]]
        self.sets += 1
        return []

    # ------------------------------------------------------------ the village
    def kind(self, item):
        return "food" if item in self.t.items and self.t.items[item]["storage"] == "0" else "resource"

    def weight(self, kind):
        return sum(n * self.t.number(i, "weight_kg") for i, n in self.stock.items() if self.kind(i) == kind)

    def use(self, item, amount):
        self.today_used[item] = self.today_used.get(item, 0) + amount

    def put(self, item, amount, place):
        """Into the storage. When that is full, it stays in the chest of the workplace [save]."""
        self.today_made[item] = self.today_made.get(item, 0) + amount
        kind = self.kind(item)
        goal = place["chest"] if self.full[kind] >= self.limit[kind] else self.stock
        goal[item] = goal.get(item, 0) + amount
        if goal is self.stock:
            self.full[kind] += amount * self.t.number(item, "weight_kg")

    def work_hour(self):
        self.full = {k: self.weight(k) for k in ("food", "resource")}
        for place in self.buildings.values():
            for row in place["rows"]:
                percent = place["power"][row["key"]][self.season]
                if not percent or not place["active"][row["key"]][self.season] or not place["workers"]:
                    continue
                self.planned += percent
                wanted = crafts = row["base"][self.season] * place["strength"] * TALENT * percent / 100
                for item, count in row["costs"]:
                    crafts = min(crafts, (self.stock.get(item, 0) + place["chest"].get(item, 0)) / count)
                if row["tool"] and crafts > 0 and not self.has_tool(place, row["tool"], crafts * row["wear"]):
                    crafts = 0
                    self.missing_tools.add(row["tool"])
                if crafts < wanted * 0.5:
                    self.idle += percent * (1 - crafts / wanted)
                    self.empty.add(row["key"])
                if crafts <= 0:
                    continue
                for item, count in row["costs"]:
                    inside = min(place["chest"].get(item, 0), crafts * count)
                    place["chest"][item] = place["chest"].get(item, 0) - inside
                    self.stock[item] = max(0, self.stock.get(item, 0) - (crafts * count - inside))
                    self.use(item, crafts * count)
                    if item == "BucketWithWater":
                        self.stock["Bucket"] = self.stock.get("Bucket", 0) + crafts * count
                self.put(row["item"], crafts * row["makes"], place)
                if row["item"] in self.foods:
                    self.cooked[row["item"]] = self.cooked.get(row["item"], 0) + crafts * row["makes"] * self.foods[row["item"]]

    def has_tool(self, place, job, wear):
        left = place["worn"].get(job, 0)
        while left < wear:
            tool = next((x for x in reversed(FAMILIES.get(job, [])) if place["chest"].get(x, 0) >= 1 or self.stock.get(x, 0) >= 1), None)
            if not tool:
                place["worn"][job] = left
                return False
            source = place["chest"] if place["chest"].get(tool, 0) >= 1 else self.stock
            source[tool] -= 1
            self.use(tool, 1)
            left += HP[tool]
        place["worn"][job] = left - wear
        return True

    def evening(self):
        day = need = self.people * EATS
        for food in self.order:                              # they eat from the top of the game's list [save]
            if need > 0.001 and self.stock.get(food, 0) > 0 and food in self.foods:
                pieces = min(self.stock[food], need / self.foods[food])
                self.stock[food] -= pieces
                need -= pieces * self.foods[food]
                self.use(food, pieces)
                self.eaten[food] = self.eaten.get(food, 0) + pieces * self.foods[food]
        self.hungry, need = need / day, day
        for item, (servings, value, empty) in DRINKS.items():
            pieces = min(self.stock.get(item, 0), need / value)
            self.stock[item] = self.stock.get(item, 0) - pieces
            self.stock[empty] = self.stock.get(empty, 0) + pieces
            need -= pieces * value
            self.use(item, pieces * servings)
        self.thirsty = need / day
        day = need = self.people * WOOD[self.season]
        for item in ("Firewood", "Stick", "Log", "Plank"):   # the game's own list [save]
            pieces = min(self.stock.get(item, 0), need / self.t.number(item, "wood"))
            self.stock[item] = self.stock.get(item, 0) - pieces
            need -= pieces * self.t.number(item, "wood")
            self.use(item, pieces)
            self.burned += pieces if item != "Firewood" else 0
        self.cold = need / day
        for item in ON_SALE:
            pieces = min(self.stock.get(item, 0), STALL / self.t.number(item, "price"))
            self.stock[item] = self.stock.get(item, 0) - pieces
            self.use(item, pieces)

    def farm(self):
        """The first five days of a season bring in what is ripe and sow again. Straw from grain is left out."""
        if self.day > 5 or self.total_days < 5:                  # the harvest of this season is already in the save
            return
        shed = next(b for b in self.buildings.values() if b["name"] == "FarmShed" and b["workers"])
        self.full = {k: self.weight(k) for k in ("food", "resource")}
        for item, sown, ripe, pieces, squares in CROPS:
            if ripe == self.season:
                self.put(item, squares * pieces / 5, shed)
            if sown == self.season:
                inside = min(shed["chest"].get("Fertilizer", 0), squares / 5)
                shed["chest"]["Fertilizer"] = shed["chest"].get("Fertilizer", 0) - inside
                self.stock["Fertilizer"] = max(0, self.stock.get("Fertilizer", 0) - (squares / 5 - inside))
                self.use("Fertilizer", squares / 5)

    def build(self):
        hands = BUILT_PER_DAY
        for site in self.sites:
            for item in sorted(site["left"], key=lambda i: -self.stock.get(i, 0) / site["left"][i]):     # first what is there
                if item == "Log" and self.demand["firewoodShort"]:
                    continue
                pieces = int(min(site["left"][item], self.stock.get(item, 0), hands))
                self.stock[item] = self.stock.get(item, 0) - pieces
                site["left"][item] -= pieces
                hands -= pieces
                if not site["left"][item]:
                    del site["left"][item]
        self.done += sum(not site["left"] for site in self.sites)
        self.sites = [site for site in self.sites if site["left"]]

    def carry(self):
        """The hauler in real mode: empties chests of what the workplace makes or grows, while there is room."""
        crops = {crop[0] for crop in CROPS}
        for place in self.buildings.values():
            own = {r["item"] for r in place["rows"]} | (crops if place["name"] == "FarmShed" else set())
            for item in sorted(own & set(place["chest"])):
                room = self.limit[self.kind(item)] * 0.95 - self.weight(self.kind(item))
                count = min(place["chest"][item], max(0, room) / max(self.t.number(item, "weight_kg"), 0.001))
                place["chest"][item] -= count
                self.stock[item] = self.stock.get(item, 0) + count

    def help(self):
        """When something has run out and the manager didn't get it, the player steps in with enough for ten days."""
        def step_in(what, item, count):
            self.helps.append((self.total_days, what))
            self.stock[item] = self.stock.get(item, 0) + count
        if self.hungry > 0.2:
            step_in("food", "RoastedMeat", self.people * EATS * 10 / 0.12)
        if self.thirsty > 0.2:
            step_in("water", "BucketWithWater", self.people * EATS * 10 / 2)
        if self.cold > 0.2 or self.burned > 20:              # nobody wants to see planks burn
            step_in("firewood", "Firewood", self.people * WOOD[self.season] / 8 * 10)
        for site in self.sites:
            if self.total_days - site["since"] > 15:         # a building has waited for more than two weeks
                for item, count in site["left"].items():
                    step_in("material: " + item, item, count)
                site["since"] = self.total_days
        for job, name in ((1, "CopperAxe"), (3, "CopperSkinningKnife"), (19, "FishingSpear")):
            if job in self.missing_tools:
                step_in("tools: " + name, name, 5)

    def round(self, hour):
        self.hour, start = hour, len(self.log)
        for _ in range(3000):
            self.module["tick"]()
            if len(self.log) > start and self.log[-1].startswith("ROUND"):
                return
        raise SystemExit("the round never ended: " + str(self.log[-3:]))

    def play_day(self):
        self.planned = self.idle = self.burned = 0
        self.empty, self.missing_tools, self.cooked, self.eaten, sets = set(), set(), {}, {}, self.sets
        is_new = self.total_days == 0
        if self.total_days and self.total_days % HOUSE_EVERY == 0:
            self.sites.append(dict(left=dict(HOUSES[self.total_days // HOUSE_EVERY % 2]), since=self.total_days))
            is_new = True
        self.farm()
        if self.hauler:
            self.carry()
        total = {}
        for site in self.sites:
            for item, count in site["left"].items():
                total[item] = total.get(item, 0) + count
        self.demand["set"]("builders", to_lua(total), is_new)
        if HOURLY:
            for hour in range(5, 20):
                self.round(hour)
                if 8 <= hour < 18:
                    self.work_hour()
        else:
            for hour in ROUNDS:
                self.round(hour)
                for _ in range(5):
                    self.work_hour()
        self.build()
        self.evening()
        self.help()
        day, staffed = self.people * EATS, len([b for b in self.buildings.values() if b["workers"] and b["rows"]])
        self.rows.append(dict(
            day=self.total_days, season=self.season, food=sum(self.stock.get(i, 0) * v for i, v in self.foods.items()) / day, kinds=sum(self.stock.get(i, 0) * v >= day * 0.2 for i, v in self.foods.items()),
            cooked=sum(v >= 0.02 * day for v in self.cooked.values()), eaten=sum(v >= 0.02 * day for v in self.eaten.values()), names=sorted(self.cooked), ate=sorted(self.eaten),
            water=self.stock.get("BucketWithWater", 0) * 2 / day, firewood=self.stock.get("Firewood", 0) * 8 / (self.people * WOOD[self.season]), weight=self.weight("food"),
            resource=self.weight("resource"), full=self.weight("food") >= self.limit["food"] * 0.98, changes=self.sets - sets, wasted=self.idle / max(self.planned, 1), empty=sorted(self.empty),
            done=self.done, busy=self.planned / 10 / staffed, burned=self.burned))
        self.used, self.made, self.today_used, self.today_made = self.today_used, self.today_made, {}, {}
        self.day, self.total_days = self.day + 1, self.total_days + 1
        if self.day > DAYS_PER_SEASON:
            self.day, self.season = 1, (self.season + 1) % 4

    def __getstate__(self):
        state = {k: v for k, v in self.__dict__.items() if k not in ("module", "demand")}
        return dict(state, buildings={b: dict(v, table=None) for b, v in self.buildings.items()})


def run(save, who, start, stop, hauler):
    os.makedirs(WORK, exist_ok=True)
    path = os.path.join(WORK, who + ("-hauler" if hauler else "") + ("-hourly" if HOURLY else "") + ".pickle")
    if start == 0:
        village = Village(read_save(save), who, hauler)
    else:
        with open(path, "rb") as file:
            village = pickle.load(file)
        village.boot()
    begun = time.time()
    while village.total_days < stop:
        village.play_day()
    with open(path, "wb") as file:
        pickle.dump(village, file)
    print(f"{who}{' with hauler' if hauler else ''}: day {start} to {stop - 1} took {time.time() - begun:.0f} s")
    return village


def mean(rows, key):
    return sum(r[key] for r in rows) / max(1, len(rows))


LINES = [("days played", lambda v, r: len(r)), ("days of food, average", lambda v, r: f"{mean(r, 'food'):.0f}"), ("days of food, lowest", lambda v, r: f"{min(x['food'] for x in r):.1f}"),
         ("days of firewood, lowest", lambda v, r: f"{min(x['firewood'] for x in r):.1f}"), ("days of water, lowest", lambda v, r: f"{min(x['water'] for x in r):.1f}"),
         ("different foods made in the year", lambda v, r: len({n for x in r for n in x["names"]})), ("different foods made on a day", lambda v, r: f"{mean(r, 'cooked'):.1f}"),
         ("different foods eaten in the year", lambda v, r: len({n for x in r for n in x["ate"]})), ("different foods eaten on a day", lambda v, r: f"{mean(r, 'eaten'):.1f}"),
         ("kinds of food in storage", lambda v, r: f"{mean(r, 'kinds'):.1f}"), ("days with a full Food Storage", lambda v, r: sum(x["full"] for x in r)),
         ("share of the work that waited for something", lambda v, r: f"{mean(r, 'wasted'):.0%}"), ("chains without an ingredient, per day", lambda v, r: f"{sum(len(x['empty']) for x in r) / len(r):.1f}"),
         ("how busy the workplaces are", lambda v, r: f"{mean(r, 'busy'):.0f}%"), ("changes per day, all workplaces together", lambda v, r: f"{mean(r, 'changes'):.1f}"),
         ("buildings finished", lambda v, r: r[-1]["done"]), ("logs, sticks and planks burned as firewood", lambda v, r: f"{sum(x['burned'] for x in r):.0f}"),
         ("times the player had to step in", lambda v, r: len(v.helps)), ("messages on the screen", lambda v, r: len(v.says))]


def table():
    villages = []
    for name in sorted(os.listdir(WORK)):
        if name.endswith(".pickle"):
            with open(os.path.join(WORK, name), "rb") as file:
                villages.append((name[:-7], pickle.load(file)))
    print(f"{'':48}" + "".join(f"{name:>16}" for name, _ in villages))
    for label, fn in LINES:
        print(f"{label:48}" + "".join(f"{fn(v, v.rows):>16}" for _, v in villages))
    for name, v in villages:
        counts = {}
        for _, what in v.helps:
            counts[what] = counts.get(what, 0) + 1
        print(f"{name}: the player stepped in for " + (", ".join(f"{k} {n}x" for k, n in sorted(counts.items(), key=lambda x: -x[1])) or "nothing"))


def main():
    options = [a for a in sys.argv[1:] if not a.startswith("--") and not a.endswith(".sav")]
    save = next((a for a in sys.argv[1:] if a.endswith(".sav")), None)
    if options[:1] == ["run"]:
        run(save, options[1], int(options[2]), int(options[3]), "--hauler" in sys.argv)
    elif options[:1] == ["table"]:
        table()
    else:
        for who in ("old", "new"):
            village = run(save, who, 0, 1, "--hauler" in sys.argv)
            print("\n".join("   " + line[:700] for line in village.log if line.startswith(("SET", "PLAN", "MISSING", "ROUND", "ERROR", "TOOLS job 1 "))))
            print("\n".join("   says: " + text for _, text in village.says))


if __name__ == "__main__":
    main()
