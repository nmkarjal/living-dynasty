"""What could the production manager clear out of a full storage? Scores every item of a real save. Design: docs/design/clear-out.md

Usage: python -I tools/sim/clearout.py [save.sav] [--short]
Without a file it takes the newest LV_Lab or autosave of the test profile. It copies the save first and only reads the copy.
--short leaves out the long table and only prints the plans.

Every number below is marked: [save], [items], [log], [file] = read from the game, [rule] = our own choice, [guess] = not proven.
"""
import copy
import csv
import json
import math
import os
import re
import shutil
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, "tools"))
import gvas  # noqa: E402  our own save parser

SEASONS = ("spring", "summer", "autumn", "winter")
WINTER = 3
NAMES = {"Rock": "Stone"}

# ---------------------------------------------------------------- the rules
KEEP_DAYS = 7                     # a week of everything the village uses [rule]
KEEP_PIECES = 40                  # never below this many of anything: twice default_stock, so nothing is made again at once [rule]
CRAFTS_AHEAD = 20                 # ingredients: the same 20 crafts ahead as planner.lua [log]
WORKING_HOURS = 10.5              # 8:00 to 18:30 [save]
LEVEL = 3                         # a normal recruit, only to turn work into days [rule]
FULL, ROOM = 0.98, 0.05           # full from here on, and how much room to make, as a share of the storage. At most once a day [rule]
OTHER_STORAGE = 0.85              # the other storage may be filled up to here [rule]
WORTHLESS = 1.0                   # coins a piece. More expensive things are never thrown away, not even after a yes [rule]
NOT_WORTH_IT = 0.10               # an item that frees less than this share of the room she needs is left alone [rule]
# The list the author would approve. Only these may go without asking, only what the village made itself, and only what it can make again now.
APPROVED = ["Rot", "Firewood", "Rock", "Clay", "BucketWithWater", "Stick", "Straw", "Berry", "Manure", "BitterBoleteMushroom", "BoleteMushroom",
            "FlyAgaricMushroom", "ParasolMushroom", "RedPineMushroom", "WoolyMilkcapMushroom", "MorelMushroom"]
BACK = {"BucketWithWater": "Bucket", "WaterskinWithWater": "Waterskin"}   # what stays when it is poured out [save]
SERVINGS = {"BucketWithWater": 10, "WaterskinWithWater": 4}               # the statistics count servings, not buckets [save]
WOOD = (28, 9, 28, 56)            # firewood points per person and day. Summer [save], autumn [save], spring and winter [guess]
FOOD = WATER = 0.3                # per person and day [save]
UPGRADE = {"Log": 15, "Plank": 10, "Rock": 20}                            # F10, first step, from config.txt
STALL = 22.5                      # coins of goods a stall sells per hour and level [log], the step to other levels is a [guess]


def number(value):
    return f"{value:,.0f}"


def name(item):
    return NAMES.get(item, item)


# ---------------------------------------------------------------- the game's tables
class Tables:
    def __init__(self):
        with open(os.path.join(ROOT, "dumps/lab/items.csv"), encoding="utf-8") as file:
            self.items = {row["name"]: row for row in csv.DictReader(file)}
        for row in self.items.values():
            for key in ("price", "weight_kg", "food", "water", "wood", "freshness_per_season"):
                row[key] = float(row[key])
        with open(os.path.join(ROOT, "dumps/run4/tables.json"), encoding="utf-8") as file:
            self.rates = json.load(file)["rates"]
        self.recipes = {}         # recipe -> (item, pieces, [(ingredient, count)])
        for path in ("dumps/run4/test_log.txt", "mods/LivingVillage/data/log.txt"):
            with open(os.path.join(ROOT, path), encoding="utf-8", errors="replace") as file:
                for found in re.finditer(r"recipe (\w+) = (\d+) (\w+) from \[([^\]]*)\]", file.read()):
                    costs = [(part.split()[1], int(part.split()[0])) for part in found[4].split(", ") if part]
                    self.recipes[found[1]] = (found[3], int(found[2]), costs)
        self.recipes["RockNoTool"] = ("Rock", 1, [])

    def makers(self, buildings):
        """item -> [(pieces per hour and level in each season, costs per piece)], only where somebody works."""
        found = {}
        for building in buildings:
            base, tier = re.match(r"(\D+)(\d?)", building).groups()
            tables = []
            for table in self.rates:
                match = re.match(rf"DT_Production_{base}(\d?)_", table)
                if match and int(match[1] or 1) <= int(tier or 1):
                    tables.append((int(match[1] or 1), table))
            for recipe, rates in (self.rates[max(tables)[1]] if tables else {}).items():
                item, pieces, costs = self.recipes.get(recipe, (recipe, 1, []))
                found.setdefault(item, []).append(([rate * pieces for rate in rates], [(i, n / pieces) for i, n in costs]))
        return found


# ---------------------------------------------------------------- the village
class Village:
    """One village. Comes from a save, or is made up for a hard case."""

    def __init__(self, title):
        self.title = title
        self.people, self.season, self.day, self.season_days = 0, 1, 1, 30
        self.stock = {"food": {}, "resource": {}}
        self.limit = {"food": 2000, "resource": 4000}
        self.fresh, self.made, self.used, self.chests = {}, {}, {}, {}    # made and used since the village began
        self.used_daily = {}                                              # used per day, this season
        self.sites = []           # (building, {item: missing})
        self.staffed = []         # names of buildings with workers
        self.making = {}          # item -> buildings that make it right now
        self.locked = set()       # buildings the player runs, the manager may not stop them
        self.stalls = []          # (shop type, level, free percent)
        self.waiting = {}         # goods in workplace chests that only wait for room, like in hauler_plan.lua

    def total(self, item):
        return sum(stock.get(item, 0) for stock in self.stock.values())

    def weight(self, kind, tables):
        return sum(count * tables.items[item]["weight_kg"] for item, count in self.stock[kind].items() if item in tables.items)

    def season_of(self, days_ahead):
        return (self.season + (self.day - 1 + days_ahead) // self.season_days) % 4

    def wood_for(self, days):
        return sum(self.people * WOOD[self.season_of(day)] for day in range(days)) / 8

    def is_cold(self):
        """From autumn to the end of winter, or when winter starts within the week."""
        return self.season >= 2 or any(self.season_of(day) == WINTER for day in range(KEEP_DAYS + 1))


def stacks(lines):
    for line in lines:
        part = line.split()
        yield part[0], int(part[1]), int(part[4]) / 1000


def read_save(path, tables):
    folder = tempfile.mkdtemp(prefix="clearout_")
    try:
        target = os.path.join(folder, "copy.sav")
        shutil.copyfile(path, target)
        save = gvas.parse(gvas.load(target))["properties"]
    finally:
        shutil.rmtree(folder, ignore_errors=True)

    village = Village(f"{os.path.basename(path)}, {SEASONS[save['Time']['Season']]} day {save['Time']['Day']}, {save['Time']['Hour']}:00")
    village.season, village.day, village.season_days = save["Time"]["Season"], save["Time"]["Day"], save["DaysPerSeason"]
    for kind, key in (("food", "FoodStorage_Data"), ("resource", "ResourceStorage_Data")):
        for item, count, fresh in stacks(save.get(key, [])):
            village.stock[kind][item] = village.stock[kind].get(item, 0) + count
            village.fresh[item] = min(village.fresh.get(item, 1), fresh)
    for line in save.get("TotalProduction", []):
        item, made, used = line.split("/")
        village.made[item], village.used[item] = int(made), int(used) / SERVINGS.get(item, 1)
    worked = village.day - 1 + min(1, max(0, (save["Time"]["Hour"] - 8) / WORKING_HOURS))
    for line in save.get(SEASONS[village.season].capitalize() + "Production", []):
        item, _, used = line.split("/")
        village.used_daily[item] = int(used) / SERVINGS.get(item, 1) / max(1, worked)
    villagers = [npc for npc in save["NPCs"] if npc.get("Ownership", 0) == 0 and npc["BT_Name"] == "NPC"]
    village.people = len(villagers)
    jobs = [npc.get("WorkID", "") for npc in villagers]

    for building in save["Buildings"]:
        missing, parts = {}, 0
        for group in ("BaseModules", "FrameModules", "Modules"):
            for module in building.get(group) or []:
                if not module["FIN"]:
                    parts += 1
                    for need in module["BRes"]:
                        missing[need["Name"]] = missing.get(need["Name"], 0) + need["Count"]
        if parts:
            village.sites.append((building["Name"], missing))
        if building["ID"] not in jobs:
            continue
        village.staffed.append(building["Name"])
        for product in building["SeasonalProduction"]:
            if product["Power"][village.season] > 0:
                village.making.setdefault(product["Name"], set()).add(building["Name"])
        makers = tables.makers([building["Name"]])
        used_there = {ingredient for ways in makers.values() for _, costs in ways for ingredient, _ in costs}
        for chest in building["Containers"]:
            for item, count, _ in stacks(chest["EQ_Data"]):
                village.chests[item] = village.chests.get(item, 0) + count
                harvest = building["Name"] == "FarmShed" and item in tables.items and tables.items[item]["food"] > 0
                if (item in makers or harvest) and item not in used_there:
                    village.waiting[item] = village.waiting.get(item, 0) + count
        if building["SeasonalTrading"]:
            level = max([npc["Skills"]["D_L"] for npc in villagers if npc.get("WorkID") == building["ID"]] or [1])
            busy = sum(line["Power"][village.season] for line in building["SeasonalTrading"])
            village.stalls.append((int(building["Shop"]), level, max(0, 100 - busy)))
    return village


# ---------------------------------------------------------------- what one item is worth keeping
class Judge:
    def __init__(self, village, tables):
        self.v, self.t = village, tables
        self.makers = tables.makers(village.staffed)
        self.hours_known = {}
        self.needs = self.count_needs()

    def count_needs(self):
        """item -> {reason: count}. They add up, like in planner.lua."""
        v, needs = self.v, {}

        def add(item, reason, count):
            if count > 0:
                needs.setdefault(item, {})[reason] = needs.get(item, {}).get(reason, 0) + count

        sites = {}
        for _, missing in v.sites:
            for item, count in missing.items():
                sites[item] = sites.get(item, 0) + count
        for item, count in sites.items():
            add(item, "buildings", count)
        planks = max(0, sites.get("Plank", 0) - v.total("Plank"))
        add("Log", "logs for planks", math.ceil(planks / 2))
        for item, count in UPGRADE.items():
            add(item, "storage upgrade", count)
        for recipe, (item, pieces, costs) in self.t.recipes.items():
            if item in self.makers and v.made.get(item, 0) > 0:
                for ingredient, count in costs:
                    have = needs.get(ingredient, {}).get("recipes", 0)
                    add(ingredient, "recipes", max(0, CRAFTS_AHEAD * count - have))
        for item, used in v.used_daily.items():
            if item not in ("Firewood", "BucketWithWater"):
                add(item, "a week of use", math.ceil(used * KEEP_DAYS))
        add("Firewood", "a week of heating", math.ceil(v.wood_for(KEEP_DAYS)))
        add("BucketWithWater", "a week of drinking", math.ceil(v.people * WATER * KEEP_DAYS / (0.2 * SERVINGS["BucketWithWater"])))
        # Food: a week for everybody, out of the food that is worth least. So the best food is the first that could be sold.
        missing = v.people * FOOD * KEEP_DAYS
        foods = [i for i in v.stock["food"] if i in self.t.items and self.t.items[i]["food"] > 0]
        for item in sorted(foods, key=lambda i: self.t.items[i]["price"] / self.t.items[i]["food"]):
            count = min(v.stock["food"][item], math.ceil(max(0, missing) / self.t.items[item]["food"]))
            add(item, "a week of food", count)
            missing -= count * self.t.items[item]["food"]
        return needs

    def keep(self, item):
        return max(KEEP_PIECES, sum(self.needs.get(item, {}).values()))

    def brought(self, item):
        """How many the player put in by hand. Made and used come from the game's own statistics, so whatever is left over is yours [save]."""
        v = self.v
        extra = v.total(item) + v.chests.get(item, 0) + v.used.get(item, 0) - v.made.get(item, 0)
        return min(v.total(item), max(0, round(extra)))

    def hours(self, item, depth=0):
        """Working hours at level 1 to make one again, ingredients included, or None when nobody in the village can."""
        if item in self.hours_known:
            return self.hours_known[item]
        best = None
        for rates, costs in self.makers.get(item, []):
            rate = max(rates)
            if rate <= 0 or depth > 4:
                continue
            total = 1 / rate
            for ingredient, count in costs:
                if BACK.get(item) == ingredient:
                    continue      # the bucket comes back
                more = self.hours(ingredient, depth + 1)
                total = total + more * count if more is not None else math.inf
            if total < math.inf and (best is None or total < best):
                best = total
        self.hours_known[item] = best
        return best

    def net_price(self, item):
        price = self.t.items[item]["price"]
        return price - self.t.items[BACK[item]]["price"] if item in BACK else price

    def can_make_now(self, item):
        return any(rates[self.v.season] > 0 for rates, _ in self.makers.get(item, []))

    def loss(self, item):
        """Coins lost per kg of room. The worth of a piece is its price or the work to make it again, whichever is higher."""
        info = self.t.items[item]
        worth = max(self.net_price(item), self.hours(item) or 0)
        if item != "Rot" and not self.can_make_now(item):
            worth *= 2            # can't be replaced before another season, or not at all
        if info["uses_freshness"] == "true":
            worth *= max(0.2, self.v.fresh.get(item, 1))
        return worth / max(info["weight_kg"], 0.001)

    def never(self, item):
        """Why this item is never touched, or None."""
        info = self.t.items[item]
        if item == "Rot":
            return None
        if item == "Coin":
            return "money"
        if info["shop"] == "0":
            return "quest, gift or named item (no stall sells it)"
        if re.search(r"(Seed|Grain|Seedling)$", item):
            return "seeds"
        if info["category"] == "2":
            return "clothes"
        if info["category"] == "1" and item not in BACK.values():
            return "tool or weapon"
        if self.v.is_cold() and (info["wood"] > 0 or info["food"] > 0):
            return "winter is here or close: food and fuel stay"
        return None

    def verdict(self, item, kind):
        """(what to do, why, pieces)"""
        v = self.v
        elsewhere = v.total(item) - v.stock[kind][item]
        spare = max(0, v.stock[kind][item] - max(0, self.keep(item) - elsewhere))
        why_not = self.never(item)
        if why_not:
            return "never", why_not, 0
        if spare == 0:
            return "keep", "all of it is needed", 0
        kilos = spare * self.t.items[item]["weight_kg"]
        if kilos < NOT_WORTH_IT * ROOM * v.limit[kind]:
            return "keep", f"would only free {kilos:.0f} kg", 0
        if self.net_price(item) > WORTHLESS:
            return "sell", "too good to throw away, at most offered for sale", spare
        locked = [place for place in v.making.get(item, ()) if place in v.locked]
        if locked:
            return "stop", f"your {locked[0]} still makes it, so clearing would never end", 0
        if item == "Rot":
            return "clear", "worth nothing. A barn makes fertilizer of it first", spare
        mine = min(spare, v.total(item) - self.brought(item))
        if item not in APPROVED:
            return "ask", "cheap, but not on the list", spare
        if not self.can_make_now(item):
            return "ask", "nobody can make more of it this season", spare
        if mine <= 0:
            return "ask", "you put it there yourself", spare
        return "clear", "cheap, on the list, and the village can make more", mine


# ---------------------------------------------------------------- the plan for one full storage
def needed_and_waiting(judge, kind):
    """What the village needs and can't put into this storage: goods in workplace chests, and what buildings still wait for."""
    v, items, waits = judge.v, judge.t.items, []
    home = "0" if kind == "food" else "1"
    for item, count in sorted(v.waiting.items()):
        if item in items and items[item]["storage"] == home and not judge.never(item):
            count = min(count, sum(judge.needs.get(item, {}).values()) - v.total(item))
            if count > 0:
                waits.append(f"{number(count)} {name(item)} in a workplace")
    for item, needs in sorted(judge.needs.items()):
        count = needs.get("buildings", 0) - v.total(item)
        if count > 0 and items[item]["storage"] == home:
            waits.append(f"{number(count)} {name(item)} for buildings")
    return waits


def plan(village, tables):
    judge = Judge(village, tables)
    print(f"\n=== {village.title}: {village.people} people")
    for kind, title in (("food", "Food Storage"), ("resource", "Resource Storage")):
        weight, limit = village.weight(kind, tables), village.limit[kind]
        waits = needed_and_waiting(judge, kind)
        print(f"\n{title}: {number(weight)} of {number(limit)} kg ({100 * weight / limit:.0f}%). Needed and waiting: {', '.join(waits) or 'nothing'}.")
        if weight < FULL * limit:
            print("  Not full, so nothing happens.")
            continue
        missing = ROOM * limit - (limit - weight)
        print(f"  Room wanted: {number(ROOM * limit)} kg, so {number(missing)} kg have to go somewhere.")
        steps(judge, kind, missing, bool(waits))


def steps(judge, kind, missing, is_needed):
    v, items = judge.v, judge.t.items
    verdicts = {item: judge.verdict(item, kind) for item in v.stock[kind] if item in items}
    order = sorted(verdicts, key=judge.loss)

    made = [name(item) for item in order if verdicts[item][0] in ("clear", "ask", "sell") and item in v.making]
    print(f"  1 Stop making: {', '.join(made) or 'nothing that there is plenty of is being made'}")
    for item in order:
        if verdicts[item][0] == "stop":
            print(f"    {name(item)}: {verdicts[item][1]}")

    # Only drinks, and only this way round: builders and workers look for material in the Resource Storage alone.
    water, count = "BucketWithWater", verdicts.get("BucketWithWater", ("", "", 0))[2]
    if kind == "food" and count:
        room, each = OTHER_STORAGE * v.limit["resource"] - v.weight("resource", judge.t), items[water]["weight_kg"]
        count = min(count, math.ceil(missing / each), max(0, int(room / each)))
        if count:
            print(f"  2 Carry over, nothing is lost: {number(count)} {water} ({number(count * each)} kg) into the Resource Storage")
            missing -= count * each

    def price_list(needs):
        lacks = [f"{number(n - v.total(i))} {name(i)}" for i, n in needs.items() if n > v.total(i)]
        return f"{', '.join(f'{n} {name(i)}' for i, n in needs.items())} (missing now: {', '.join(lacks) or 'nothing'})"

    for building, needs in v.sites:
        if building.startswith("FoodStorage" if kind == "food" else "ResourceStorage"):
            print(f"  3 Build this first: the {building} you placed still needs {price_list(needs)}")
    print(f"  3 Or upgrade with F10, +1,000 kg: {price_list(UPGRADE)}")

    for shop, level, free in v.stalls:
        # A stall sells the same value per hour whatever it is, so the cheapest goods per kg make the most room.
        goods = [item for item in order if verdicts[item][2] and verdicts[item][0] in ("clear", "ask", "sell") and items[item]["shop"] == str(shop)]
        if goods and free > 0:
            best = min(goods, key=lambda i: items[i]["price"] / items[i]["weight_kg"])
            daily = min(verdicts[best][2], STALL * level * WORKING_HOURS * free / 100 / items[best]["price"])
            print(f"  4 Sell: {name(best)}, about {number(daily)} a day ({number(daily * items[best]['weight_kg'])} kg) with the {free}% the stall has free")
    sale = [name(item) for item in order if verdicts[item][0] == "sell"]
    if sale:
        print(f"    Never thrown away, only sold if you agree: {', '.join(sale)}")

    if missing <= 0 or not is_needed:
        print("  5 Throw away: nothing" + (", because nothing the village needs is waiting." if missing > 0 else "."))
        return
    done = False
    for wanted, label in (("clear", "5 Set aside"), ("ask", "6 Ask first, then set aside")):
        for item in order:
            what, why, count = verdicts[item]
            each = items[item]["weight_kg"] - (items[BACK[item]]["weight_kg"] if item in BACK and kind != "food" else 0)
            if missing <= 0 or what != wanted or each <= 0:
                continue
            count = min(count, math.ceil(missing / each))
            if count * each < NOT_WORTH_IT * missing:
                continue
            days = count * (judge.hours(item) or 0) / LEVEL / WORKING_HOURS
            print(f"  {label}: {number(count)} {name(item)} = {number(count * each)} kg, {number(count * judge.net_price(item))} coins, "
                  f"{days:.1f} days of work for one level {LEVEL} person. {why[0].upper() + why[1:]}")
            missing, done = missing - count * each, True
    if missing > 0:
        print(f"  7 {'Still' if done else 'Nothing may go, so'} {number(missing)} kg short. She throws nothing else away and says what helps: build, upgrade or sell.")


def table(village, tables):
    judge = Judge(village, tables)
    print(f"\n{'':2}{'item':20}{'count':>7}{'kg':>7}{'coins':>8}{'needed':>8}{'spare':>7}{'yours':>7}{'loss/kg':>9}  what she would do if the storage were full")
    for kind in ("food", "resource"):
        print(f"{kind} storage")
        for item in sorted((i for i in village.stock[kind] if i in tables.items), key=judge.loss):
            info, count = tables.items[item], village.stock[kind][item]
            what, why, _ = judge.verdict(item, kind)
            need = 0 if what == "never" else judge.keep(item)
            coins = count * info["price"] / (10 if item == "Coin" else 1)      # coins are stored in tenths
            print(f"  {name(item):20}{number(count):>7}{number(count * info['weight_kg']):>7}{number(coins):>8}{number(need) if need else 'all':>8}"
                  f"{number(max(0, count - need)) if need else 0:>7}{number(judge.brought(item)):>7}{judge.loss(item):>9.1f}  {what}: {why}")
    print("\nNeeded, in detail:")
    for item, needs in sorted(judge.needs.items()):
        if village.total(item) > 0 and not judge.never(item):
            print(f"  {name(item):20}" + ", ".join(f"{number(count)} {reason}" for reason, count in needs.items()))
    winter = village.people * WOOD[WINTER] * village.season_days / 8
    print(f"  One whole winter would burn about {number(winter)} firewood (a guess: twice autumn). In store: {number(village.total('Firewood'))}.")


# ---------------------------------------------------------------- made-up hard cases
def hard_cases(real, tables):
    full = copy.deepcopy(real)
    full.title = "CASE 1, the same village, but firewood filled the Resource Storage while planks are needed"
    extra = int((full.limit["resource"] - full.weight("resource", tables)) / tables.items["Firewood"]["weight_kg"])
    full.stock["resource"]["Firewood"] = full.stock["resource"].get("Firewood", 0) + extra
    full.made["Firewood"] = full.made.get("Firewood", 0) + extra
    full.stalls = []
    yield full

    locked = copy.deepcopy(full)
    locked.title = "CASE 2, the same, but you run the Woodshed yourself and it keeps making firewood"
    locked.making["Firewood"], locked.locked = {"Woodshed1"}, {"Woodshed1"}
    yield locked

    rich = Village("CASE 3, everything in the storage is valuable")
    rich.people, rich.limit, rich.staffed = 20, {"food": 2000, "resource": 4000}, ["Woodshed1", "Smithy3", "Sewing1"]
    rich.stock["resource"] = {"Iron": 1500, "Bronze": 900, "IronAxe": 60, "Waterskin": 800, "Leather": 2000, "GoldenRing": 2, "LinenFabric": 300,
                              "BronzeSword": 30, "Log": 60, "Firewood": 180, "Plank": 12, "AmberNecklace": 1}
    rich.made = {item: count for item, count in rich.stock["resource"].items() if item not in ("GoldenRing", "AmberNecklace")}
    rich.limit["resource"] = round(rich.weight("resource", tables))
    rich.sites = [("House1", {"Plank": 48, "Log": 27})]
    yield rich

    small = Village("CASE 4, six people, three days before winter, a small storage")
    small.people, small.season, small.day = 6, 2, 28
    small.limit, small.staffed = {"food": 1000, "resource": 1000}, ["Woodshed1", "ExcavationShed1", "HerbalistsHut1"]
    small.stock["resource"] = {"Firewood": 830, "Rock": 330, "Log": 80, "Stick": 400, "Straw": 900, "OnionSeed": 90, "StoneAxe": 3, "Fur": 25}
    small.stock["food"] = {"Berry": 900, "DriedMeat": 260, "BucketWithWater": 14}
    small.made = {item: count for stock in small.stock.values() for item, count in stock.items()}
    small.sites = [("House1", {"Plank": 36, "Log": 20, "Rock": 60})]
    yield small


# ---------------------------------------------------------------- does it go back and forth?
def back_and_forth(village, tables, days=30):
    """Firewood in case 1 for a month. Only the order differs: first stop making, or only throw away."""
    use, per_day = village.people * WOOD[1] / 8, 264
    keep, start = Judge(village, tables).keep("Firewood"), village.total("Firewood")
    print(f"\n=== {days} summer days of firewood in case 1. Used per day: {use:.0f}, a Woodshed can make {per_day} a day")
    for title, stops in (("Stop making first (this design)", True), ("Only throw away, nobody stops making", False)):
        stock, gone, times, making = start, 0, 0, not stops
        for _ in range(days):
            if stops:             # planner.lua: starts below 3 days, stops when there is enough
                making = stock < 3 * use or making and stock < 4 * use
            stock += (per_day if making else 0) - use
            if stock > start - 400 and stock > keep:      # the 200 kg that planks need are taken again
                out = min(400, stock - keep)
                stock, gone, times = stock - out, gone + out, times + 1
        print(f"  {title:40} {number(gone):>6} firewood thrown away, on {times:>2} of {days} days. Left: {number(stock)}")


def newest_save():
    folder = os.path.join(ROOT, "testprofile/Saved/SaveGames")
    names = [n for n in os.listdir(folder) if re.match(r"(LV_Lab.*|Autosave\d*)\.sav$", n) and "Label" not in n]
    return max((os.path.join(folder, n) for n in names), key=os.path.getmtime)


def main():
    sys.stdout.reconfigure(encoding="utf-8")
    paths = [a for a in sys.argv[1:] if not a.startswith("--")]
    path = os.path.abspath(paths[0]) if paths else newest_save()
    local = os.environ.get("LOCALAPPDATA", "")
    if local and os.path.realpath(path).lower().startswith(os.path.realpath(os.path.join(local, "Medieval_Dynasty")).lower()):
        raise SystemExit("That is the real co-op save. This script only reads the test profile.")
    tables = Tables()
    village = read_save(path, tables)
    if "--short" not in sys.argv:
        print(f"{village.title}: {village.people} people")
        table(village, tables)
    plan(village, tables)
    cases = list(hard_cases(village, tables))
    for case in cases:
        plan(case, tables)
    back_and_forth(cases[0], tables)


if __name__ == "__main__":
    main()
