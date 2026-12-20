"""The village economy with a pretend village, against the real module files. Run: python -I tools/test_economy.py"""
import os
import sys
import time

sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "tools"))
from mini_lua import LuaTable, load, to_lua  # noqa: E402
from pretend_goods import GAME, Checker, Inventory, N, Services, game_list, script, text  # noqa: E402

check = Checker()
start = time.time()
ITEMS = {  # price in coins, shop, food, water, storage, weight
    "Boots": (220, 2, 0, 0, "resource", 1), "Shirt_A": (300, 2, 0, 0, "resource", 1), "LightDress": (720, 2, 0, 0, "resource", 1), "NobleDress": (1410, 2, 0, 0, "resource", 1),
    "EliteArmour": (6050, 2, 0, 0, "resource", 9), "Pouch": (180, 2, 0, 0, "resource", 1), "Meat": (3, 4, 0.09, 0, "food", 0.5), "RyeBread": (27, 4, 0.6, 0, "food", 0.5),
    "FruitPie": (70, 4, 1.0, 0, "food", 1), "OatAle": (100, 4, 0, 0.5, "food", 1), "Leather": (8, 3, 0, 0, "resource", 0.5), "Plank": (2, 3, 0, 0, "resource", 1), "Coin": (1, 0, 0, 0, "resource", 0)}
WEIGHTS = {name: row[5] for name, row in ITEMS.items()}
TRADE = dict(item="Item_76_81F832E3403405B7B4B76DB5CFBAB39A", power="PowerOfProduction_88_68B9577C417A9A794ADA18B161ADE903",
             perHour="NumberPerHour_93_6BF1231F4CA10AD5757A7CAA2EC29DCF", seasons="ActiveSeasons_87_D50CF9C7449FC1010DC83EBD208450F0")
CLOTHES, FOOD, GOODS = dict(Boots=30, LightDress=30, NobleDress=30), dict(Meat=20, RyeBread=20, FruitPie=40), dict(Leather=100)
HOURS = 10.4
plan = load(script("economy_plan"), {}, GAME)


class Village(Services):
    """people = how many, stalls = list of ({item: percent}, coins of goods sold per hour). makes = what the workshops make per day."""

    def __init__(self, people=24, stalls=(), makes=None, stock=None, dps=3, mode="real", tax=20, children=0, idle=4, walks="no", store=None):
        super().__init__({"economy_mode": mode, "village_tax": tax, "economy_walks": walks}, store)
        self.day, self.season, self.hour, self.dps = 1, 0, 8, dps
        self.resource, self.food = Inventory(WEIGHTS, 1e9), Inventory(WEIGHTS, 1e9)
        self.makes, self.demand, self.ours, self.revision = dict(makes or {}), {}, {}, 0
        self.today, self.yesterday, self.rotates, self.vanilla, self.made_total, self.sold_total = {}, {}, True, 0, {}, {}
        self.people, self.next = {}, 0
        for number in range(people):
            self.join(None if number >= people - idle else "Workshop", 8.0 if number < children else 30.0)
        self.stalls = []
        for goods, value in stalls:
            self.open(goods, value)
        for item, count in (stock or {}).items():
            self.add(item, count)
        self.start_stock = {i: self.amount(i) for i in ITEMS}
        self.boot()

    # ---- people and stalls
    def join(self, job="Workshop", age=30.0):
        self.next += 1
        name = f"NPC_C_F{self.next:03d}"
        house = LuaTable(valid=True, FoodBuffer=30.0, WaterBuffer=30.0)
        npc = LuaTable(valid=True, ID=text(name), BP_RelationsComponent=LuaTable(HouseReference=house), BP_CharacterStatsComponent=LuaTable(Age=age, Name=text(name)),
                       Building=LuaTable(valid=True, name="House_1"), Work=LuaTable(valid=True, name=job) if job else None, x=30.0)
        self.people[name] = to_lua(dict(id=name, name=name, age=age, job=job, mood=20.0, lacks=dict(food=False, water=False, firewood=False), house=dict(food=30.0)))
        self.people[name]["npc"] = npc
        return name

    def open(self, goods, value):
        self.stalls.append(LuaTable(valid=True, name="MarketStall", workers=1, goods=dict(goods), value=float(value), x=0.0))

    def trade(self, stall):
        rows = []
        for item, (price, *_rest) in ITEMS.items():
            percent = stall["goods"].get(item, 0)
            rows.append(LuaTable({TRADE["item"]: LuaTable(RowName=text(item)), TRADE["power"]: game_list([percent] * 4), TRADE["seasons"]: game_list([True] * 4),
                                  TRADE["perHour"]: game_list([stall["value"] * percent / 100 / price] * 4)}))
        return game_list(rows)

    # ---- storages
    def where(self, item):
        return self.food if ITEMS[item][4] == "food" else self.resource

    def amount(self, item):
        return self.resource.amount(item) + self.food.amount(item)

    def add(self, item, count):
        self.where(item).add(None, item, count, True, 100.0, 100.0, 0, 1.0, 0, False, True, False, 0, None)

    def drop(self, item, count):
        self.where(item).remove(None, item, count, {}, {})

    # ---- the mod
    def boot(self):
        self.firsts.update(BP_VillageManager_C=LuaTable(valid=True, FoodStorageInventory=self.food, ResourceStorageInventory=self.resource), BP_NPC_Manager_C=LuaTable(valid=True))
        T = N["ST_Time"]
        self.save_time = LuaTable({T[k]: 1 for k in ("Year", "Season", "Day", "Hour", "Minute", "Second")})
        self.firsts["GM_MedievalDynasty_C"] = LuaTable(valid=True, SaveGameReference=LuaTable(Time=self.save_time))
        details, settings, stats = N["ST_ItemDetails"], N["ST_ItemSettings"], N["ST_ItemStats"]

        def row(_table, name):
            price, shop, food, water, *_rest = ITEMS[name]
            return [LuaTable({details["Settings"]: LuaTable({settings["ShopType"]: shop, settings["UseCapacity"]: False}),
                              details["Stats"]: LuaTable({stats["Price"]: float(price), stats["Food"]: food, stats["Water"]: water})})]

        def stalls():
            for stall in self.stalls:
                stall["CurrentTrade"] = self.trade(stall)
            return [LuaTable(enumerate(self.stalls, 1))]

        world = {"buildings": stalls, "buildingName": lambda b: [b["name"]], "buildingId": lambda b: ["id"], "workers": lambda b: [b["workers"]],
                 "stock": lambda i: [self.amount(i)], "item": lambda i: [to_lua(dict(price=ITEMS[i][0], storage=ITEMS[i][4], hp=100.0))],
                 "foods": lambda: [to_lua({i: r[2] for i, r in ITEMS.items() if r[2] > 0})],
                 "yesterday": lambda: [to_lua({k: v[1] for k, v in self.yesterday.items()}), to_lua({k: v[0] for k, v in self.yesterday.items()})],
                 "workplace": lambda n: [n.get("Work")], "time": lambda: [to_lua(self.time())], "products": lambda b, s: [LuaTable()],
                 "villagers": lambda: [LuaTable(enumerate([p["npc"] for p in self.people.values()], 1))],
                 "metersToPlayer": lambda a: [abs(a["x"] - 5.0)], "place": lambda a: [to_lua(dict(X=a["x"], Y=0.0, Z=0.0))], "metres": lambda a, b: [abs(a["X"] - b["X"])]}
        self.taken, self.walked = {}, set()

        def take(npc, name):
            body = LuaTable(npc=npc, id=name, name=name, blocked=False, ai=LuaTable(StopMovement=lambda s: []))
            self.taken[name] = body
            self.walked.add(name)
            return [body]

        def walk(body, goal):
            body["npc"]["x"] -= 1.5 if body["npc"]["x"] > goal["X"] else -1.5
            return [False]
        actors = LuaTable({"take": take, "walk": walk, "canTake": lambda n: [True], "isUsable": lambda b: [True], "isBusy": lambda b: [False], "wakeUp": lambda n: [],
                           "giveBack": lambda b: self.taken.pop(b["id"], None) and [] or []})
        self.moods = None
        # People and influence are stand-ins here. test_hardtimes.py and test_balance.py run the real ones.
        have = {"core": self.core(), "world": LuaTable(world), "names": N, "actors": actors,
                "demand": LuaTable(all=lambda: [to_lua({**self.demand, **{k: v + self.demand.get(k, 0) for k, v in self.ours.items()}})], set=self.wish),
                "people": LuaTable(all=lambda: [LuaTable(self.people)], round=1),
                "influence": LuaTable({"join": lambda w, wish: setattr(self, "moods", wish) or [], "leave": lambda w: setattr(self, "moods", None) or [], "tick": lambda w: []})}
        extra = {**GAME, "StaticFindObject": lambda path: [LuaTable(FindRow=row)]}
        for name in ("goods", "economy_plan", "economy_game", "economy_walk", "economy"):
            have[name] = plan if name == "economy_plan" else load(script(name), have, extra)
        self.module = have["economy"]
        self.module["worldLoaded"]()
        self.ticks(60)

    def wish(self, who, items, is_new):
        self.ours = dict(items)
        self.revision += is_new is True
        return []

    def time(self):
        return dict(hour=self.hour, exact=self.hour + 0.0, day=self.day, season=self.season)

    def ticks(self, count):
        for _ in range(count):
            self.module["tick"]()

    @property
    def data(self):
        return self.save.setdefault("economy" if self.config["economy_mode"] == "real" else "economy_trial", LuaTable())

    # ---- a day in the life
    def count(self, item, made=0, used=0):
        row = self.today.setdefault(item, [0, 0])
        row[0], row[1] = row[0] + made, row[1] + used

    def work(self):
        for item, count in self.makes.items():
            self.add(item, count)
            self.count(item, made=count)
            self.made_total[item] = self.made_total.get(item, 0) + count
        for stall in self.stalls:
            for item, percent in stall["goods"].items() if stall["workers"] else ():
                sold = min(int(stall["value"] * percent / 100 * HOURS / ITEMS[item][0]), self.amount(item))
                if sold:
                    self.drop(item, sold)
                    self.count(item, used=sold)
                    self.sold_total[item] = self.sold_total.get(item, 0) + sold
                    coins = int(sold * ITEMS[item][0] * 10 * 0.5)
                    self.add("Coin", coins)
                    self.count("Coin", made=coins)
                    self.vanilla += coins

    def hour_passes(self, hour):
        self.hour = hour
        self.module["newHour"](to_lua(self.time()))
        self.ticks(15)

    def next_morning(self, ticks=130):
        """Midnight or sleep: the clock jumps to 6 and the game turns its statistics over."""
        self.hour, self.day = 6, self.day + 1
        if self.day > self.dps:
            self.day, self.season = 1, (self.season + 1) % 4
        if self.rotates:
            self.yesterday, self.today = self.today, {}
        clock = to_lua(self.time())
        self.module["newHour"](clock)
        self.module["newDay"](clock)
        self.ticks(ticks)

    def whole_day(self, ticks=130):
        self.hour_passes(8)
        self.work()
        self.hour_passes(19)
        self.next_morning(ticks)

    def run(self, days, each=None):
        for day in range(days):
            if each:
                each(day)
            self.whole_day()
        return self

    # ---- counting, on our own and not with the module's functions
    def pockets(self):
        return [v for k, v in self.data.items() if k.startswith("coins/")]

    def held(self):
        return sum(self.pockets()) + sum(self.data.get(k, 0) for k in ("purse", "due", "given", "away"))

    def balanced(self):
        """Every coin: the module's own sum, and the real coins in the storage."""
        real = self.config["economy_mode"] == "real"
        return self.held() == self.data.get("outside", 0) and self.amount("Coin") == self.vanilla + (self.data.get("given", 0) if real else 0)

    def sold(self, item):
        return sum(int(x.split()[2]) for x in self.log if x.startswith("ECONOMY sold ") and x.endswith(" " + item))

    def pieces(self):
        """Every garment and pie: what came in, minus what stalls sold and what the module says it sold, is what is there."""
        return all(self.start_stock[i] + self.made_total.get(i, 0) - self.sold_total.get(i, 0) - self.sold(i) == self.amount(i) for i in ITEMS if i != "Coin")

    def average(self, what):
        people = [i for i in self.people if f"coins/{i}" in self.data]
        return sum(self.data.get(f"{what}/{i}", 0) for i in people) / max(1, len(people))

    def days(self):
        return self.data.get("days", 0)

    def last_day(self):
        return [x for x in self.log if x.startswith("ECONOMY DAY")][-1]


NORMAL = dict(stalls=[(FOOD, 90), (CLOTHES, 90)], makes=dict(Boots=2, LightDress=1, FruitPie=6, RyeBread=40, Meat=60), stock=dict(RyeBread=600, Boots=4, Leather=200))
RICH = dict(stalls=[(FOOD, 180)] * 2 + [(CLOTHES, 200)] * 2 + [(GOODS, 180)] * 2,
            makes=dict(Boots=8, LightDress=6, NobleDress=4, FruitPie=30, RyeBread=400, Leather=500), stock=dict(RyeBread=3000, Boots=30, Leather=2000))


def line(v):
    return f"purse {v.data.get('purse', 0) / 10:.0f}, pocket {v.average('coins') / 10:.0f}, clothes {v.average('level'):.1f}, wage {v.average('wage') / 10:.0f}, you got {v.data.get('given', 0) / 10:.0f}"


# ------------------------------------------------ a year in every size of village, with short and long seasons
def daily(v, wrong):
    return lambda day: None if v.balanced() else wrong.append(day)


for people, dps, setup in ((2, 3, NORMAL), (2, 30, NORMAL), (24, 3, NORMAL), (24, 30, NORMAL), (200, 3, RICH), (200, 30, RICH)):
    v, wrong = Village(people, dps=dps, idle=people // 6, children=people // 8, **setup), []
    v.run(4 * dps, daily(v, wrong))
    check(f"{people} people, {dps}-day seasons, one year: every coin and every piece accounted for", not wrong and v.balanced() and v.pieces() and not v.errors()
          and v.days() == 4 * dps, (wrong[:3], v.balanced(), v.pieces(), v.errors()[:3], v.days()))
    print("      " + line(v))
    if (people, dps) == (24, 30):
        normal = v
check("normal village: people earn, spend and dress better", normal.average("level") >= 1 and normal.average("wage") > 50, line(normal))
check("the purse stays below its limit, and nobody piles up more than a wish needs", normal.data["purse"] <= 4000 * 24 and max(normal.pockets()) <= 10 * (1410 * 1.5 + 200), line(normal))
check("at most one market message a day, and it names the coins", 0 < len([s for s in normal.says if s.startswith("Market day")]) <= 120 and "coins" in normal.says[0], normal.says[:2])

brought = [plan["savings"](f"NPC_C_F{n:03d}")[0] / 10 for n in range(1, 201)]
check("savings are spread from 0 to 300", min(brought) < 10 and max(brought) > 290 and 130 < sum(brought) / 200 < 170, (min(brought), max(brought), sum(brought) / 200))

# ------------------------------------------------ no stall, no economy
v = Village(24, stock=dict(RyeBread=500)).run(12)
check("no stall: nothing happens at all", not v.days() and not v.says and v.amount("Coin") == 0 and not v.pockets(), v.data)
v = Village(6, stalls=[(GOODS, 40)], makes=dict(Leather=60)).run(30)
check("only a goods stall: wages stop by themselves, no useless piles", v.average("coins") <= 2000 and v.balanced(), line(v))
check("and you are told why, not every day", 1 <= len([s for s in v.says if "nothing to spend" in s]) <= 15, v.says[-3:])
v = Village(24, **NORMAL).run(20)
v.stalls.clear()
v.run(20)
check("the stalls burn down: wages fade, books still balance", v.average("wage") < 60 and v.balanced() and not v.errors(), line(v))
v = Village(24, makes=NORMAL["makes"], stock=NORMAL["stock"])
v.open(CLOTHES, 90)
v.stalls[0]["workers"] = 0
v.run(6)
check("stalls without a worker count as none", not v.days(), v.days())

# ------------------------------------------------ trial: nothing is touched
v = Village(24, mode="log", **NORMAL).run(15)
check("trial: no coin and no piece is touched, only worked out", v.balanced() and v.pieces() and v.amount("Coin") == v.vanilla and v.days() == 15 and not v.says
      and any("would sell" in x for x in v.log), (v.says, v.amount("Coin"), v.vanilla))
check("trial: no wishes on the shared list, no mood", not v.ours and all(v.moods["mood"](p)[0] == 0 for p in v.people.values()))
check("trial and real never share their books", not v.save.get("economy"))

# ------------------------------------------------ loading, saving, sleeping
v = Village(24, **NORMAL).run(10)
old = dict(data=dict(v.data), stock={i: v.amount(i) for i in ITEMS}, vanilla=v.vanilla, made=dict(v.made_total), sold=dict(v.sold_total), when=(v.day, v.season, dict(v.yesterday)), log=list(v.log))
v.run(10)
# Like the game and savedata.lua: everything is as it was.
v.save["economy"] = LuaTable(old["data"])
for item in ITEMS:
    v.where(item).stacks.pop(item, None)
    if old["stock"][item]:
        v.add(item, old["stock"][item])
v.vanilla, v.today, v.made_total, v.sold_total, v.log[:] = old["vanilla"], {}, old["made"], old["sold"], old["log"]
v.day, v.season, v.yesterday = old["when"]
v.module["worldLoaded"](); v.ticks(60)
check("an older save: the older books are back", v.days() == 10 and v.balanced() and v.pieces(), (v.days(), v.balanced(), v.pieces()))
v.run(10)
check("and it goes on from there without a gap", v.days() == 20 and v.balanced() and v.pieces() and not v.errors(), (v.days(), v.errors()))
v.save["economy"] = LuaTable()  # a copied save without our data
v.vanilla = v.amount("Coin")
v.module["worldLoaded"](); v.ticks(60); v.run(5)
check("a save without our data starts fresh and balances", v.days() == 5 and v.balanced(), (v.days(), v.held(), v.data.get("outside")))

v = Village(24, **NORMAL).run(3)
v.whole_day(ticks=3)  # saved right after waking up, before the day was booked
days = v.days()
v.module["worldLoaded"](); v.ticks(120)
check("saved between midnight and the booking: the day is booked after loading", days == 3 and v.days() == 4 and v.balanced(), (days, v.days()))
v.module["worldLoaded"](); v.ticks(120)
check("loading again does not book it twice", v.days() == 4 and v.balanced(), v.days())
v.whole_day(ticks=20)
v.save_time[N["ST_Time"]["Second"]] = 30  # the autosave after sleeping
calls = v.resource.calls
v.ticks(12)
check("right after a save nothing is booked yet", v.days() == 4 and v.resource.calls == calls, v.days())
v.ticks(90)
check("but soon after", v.days() == 5 and v.balanced(), v.days())
v = Village(24, **NORMAL).run(3)
v.rotates = False  # the game did not turn its statistics over, for example when a season changes
v.whole_day(ticks=300)
told = [x for x in v.log if "ECONOMY income" in x][-1]
check("statistics that did not turn over: the storage tells what came in", v.days() == 4 and "from the storage" in told and "income: 0 " not in told and v.balanced(), told)

# ------------------------------------------------ things that go wrong
v = Village(24, **NORMAL).run(2)
v.makes = {}
v.drop("Boots", v.amount("Boots")); v.start_stock["Boots"] -= v.start_stock["Boots"] + v.made_total["Boots"] - v.sold_total.get("Boots", 0) - v.sold("Boots")
broken_put, v.resource.fault = v.resource["AddItemToInventory"], None
v.hour_passes(8); v.work(); v.hour_passes(19)
v.resource.fault = "put"
v.next_morning()
check("your coins don't arrive: they are kept, nothing is lost", v.data.get("due", 0) > 0 and v.balanced() and v.moods, (v.data.get("due"), v.errors()))
v.resource.fault = None
v.run(1)
check("and paid the next day", v.data["due"] == 0 and v.balanced(), v.data["due"])
v = Village(24, **NORMAL).run(3)
for _ in range(6):
    v.hour_passes(8); v.work(); v.hour_passes(19)
    v.resource.fault = v.food.fault = "take"
    v.next_morning()
    v.resource.fault = v.food.fault = None
check("goods that can't be taken: stops with a message, nobody paid for nothing", any("stopped itself" in s for s in v.says) and v.held() == v.data["outside"]
      and v.moods is None and v.pieces(), (v.says[-1:], v.errors()[-2:], v.pieces()))
said = len(v.says)
v.run(3)
check("a stopped economy stays quiet", len(v.says) == said and "stopped" in v.module["summary"]()[0], v.says[said:])
v = Village(24, **NORMAL).run(5)
v.data["purse"] += 7
calls = v.data["given"]
v.whole_day()
check("books that don't balance: it stops itself before touching anything", any("don't balance" in s for s in v.says) and v.amount("Coin") == v.vanilla + calls and v.pieces(), v.says[-1:])
v = Village(24, **{**NORMAL, "makes": {**NORMAL["makes"], "Boots": 9}})
v.hour_passes(8); v.work(); v.hour_passes(19)
real_take, robbed = v.resource["RemoveItemFromInventory_ByName"], []


def robbing(inventory, item, amount, left, removed):
    """You take all but one pair of boots in the moment before."""
    if item == "Boots" and not robbed:
        robbed.append((amount, v.amount("Boots") - 1))
        v.resource.stacks["Boots"] = [[1, 1.0, 0, 100.0]]
        v.start_stock["Boots"] -= robbed[0][1]
    return real_take(inventory, item, amount, left, removed)


v.resource["RemoveItemFromInventory_ByName"] = robbing
v.next_morning()
check("fewer goods than planned: worked out again, nobody pays for air", robbed and robbed[0][0] > 1 and v.sold("Boots") == 1 and v.balanced() and v.pieces() and v.days() == 1,
      (robbed, v.balanced(), v.pieces(), v.days(), v.errors()))
v = Village(24, **NORMAL)
for person in v.people.values():
    person["npc"]["BP_RelationsComponent"]["HouseReference"] = None
v.run(10)
check("houses can't be filled: no more treats, the rest goes on", v.data.get("noTreats") == 1 and v.days() == 10 and v.balanced(), v.data.get("noTreats"))
v = Village(24, **NORMAL).run(4)
everyone = dict(v.people)
for name in list(v.people)[2:]:
    del v.people[name]
v.run(1)
check("most of the village can't be read: nothing is booked, nobody loses coins", v.days() == 4 and len(v.pockets()) == 24, v.days())
v.people.update(everyone)
v.run(1)
check("readable again: the day is booked after all, and it goes on", v.days() == 6 and v.balanced(), v.days())

# ------------------------------------------------ people come and go
v = Village(24, **NORMAL).run(5)
gone = list(v.people)[3]
v.people.pop(gone)
new = v.join()
v.run(1)
check("away for a day: the coins wait", "coins/" + gone in v.data and v.balanced())
v.run(1)
check("gone for good: takes the coins along, the newcomer brought some", "coins/" + gone not in v.data and v.data["away"] > 0 and "coins/" + new in v.data and v.balanced(), v.data.get("away"))
child = v.join(age=8.0)
v.run(2)
check("children have no money", "coins/" + child not in v.data)
v.people[child]["age"] = 18.0
v.run(1)
check("and start with their first wage when they grow up, not with savings", v.data["coins/" + child] == v.data["wage/" + child] - min(100, v.data["wage/" + child] // 3)
      and "kid/" + child not in v.data and v.balanced(), (v.data["coins/" + child], v.data["wage/" + child]))

# ------------------------------------------------ food is never tied to money
v = Village(24, **NORMAL).run(8)
houses = sum(p["npc"]["BP_RelationsComponent"]["HouseReference"]["FoodBuffer"] for p in v.people.values()) - 30 * 24
fed = sum(int(x.split("treats ")[1].split()[0]) for x in v.log if x.startswith("ECONOMY DAY"))
check("a pie replaces a meal: its food goes to the family", fed > 0 and abs(houses - fed * 100) < 1 and v.sold("FruitPie") >= fed, (houses, fed, v.sold("FruitPie")))
v = Village(24, stalls=NORMAL["stalls"], stock=dict(FruitPie=15)).run(1)
check("little food in storage: no treats are sold", "treats 0 " in v.last_day(), v.last_day())
check("everyday food is never sold by us", not normal.sold("RyeBread") and not normal.sold("Meat"))
v = Village(24, **NORMAL)
v.demand = {"Boots": 1000}
v.run(6)
check("what the village needs itself is not sold", not v.sold("Boots"))
v = Village(24, stalls=[(dict(Pouch=50, EliteArmour=50), 10)], stock=dict(Pouch=50, EliteArmour=50), makes={}).run(4)
check("a pouch or armour is not an outfit", v.average("level") == 0, v.average("level"))


# ------------------------------------------------ tax and mood
def moods(tax, hungry=False, change=None, days=12):
    v = Village(24, tax=tax, **NORMAL).run(days)
    for person in list(v.people.values())[:6 if hungry else 0]:
        person["lacks"]["food"] = True
    if change is not None:
        v.data["tax"] = change
    v.run(1)
    return v, [v.moods["mood"](p)[0] for p in v.people.values()]


v0, none = moods(0, days=30)
v20, some = moods(20, days=30)
v40, much = moods(40, days=30)
print(f"      mood at 0, 20 and 40% tax: {sum(none) / 24:+.1f}, {sum(some) / 24:+.1f}, {sum(much) / 24:+.1f}")
check("more tax: less mood, more coins for you", sum(none) > sum(some) > sum(much) and v0.data["given"] < v20.data["given"] < v40.data["given"], (v0.data["given"], v20.data["given"], v40.data["given"]))
_, jump = moods(40, change=0.1)
check("a sudden raise hurts more than the same tax people are used to", sum(jump) < sum(much) - 24, (sum(jump), sum(much)))
hungry_village, hard = moods(40, hungry=True)
check("high tax while people go hungry hurts most, but never more than 10", sum(hard) < sum(much) and min(hard) >= -10, (min(hard), sum(hard), sum(much)))
someone = hungry_village.module["person"](next(iter(hungry_village.people)), True)[0]
check("the reasons are there in words", any("go without" in r["text"] for r in someone["reasons"].values()) and hungry_village.module["needs"]()[0].length() > 0, someone)
check("no visitors come while people go hungry", "visitors 0," in hungry_village.last_day(), hungry_village.last_day())
v = Village(24, **NORMAL)
v.stores["hardtimes_tests"] = LuaTable(mood="failed")
v.run(12)
check("if the mood value turned out not to work, it is left alone", all(v.moods["mood"](p)[0] == 0 for p in v.people.values()))


def spiral(tax):
    """Mood changes the working speed (20% at 100 mood, proven), that changes sales, wages and again the mood."""
    v = Village(24, tax=tax, **NORMAL)
    values, low = [s["value"] for s in v.stalls], []

    def feel(day):
        mean = sum(v.moods["mood"](p)[0] for p in v.people.values()) / 24
        for person in list(v.people.values())[:12]:
            person["lacks"]["food"] = 15 <= day < 30
        for stall, value in zip(v.stalls, values):
            stall["value"] = value * (1 + 0.2 * mean / 100)
        low.append(mean)
    v.run(38, feel)
    return v, low


v, low = spiral(40)
check("a bad mood can't spiral: 40% tax and two weeks of hunger, and it recovers", min(low) >= -10 and low[-1] > low[25] + 2 and v.balanced(), [round(x, 1) for x in low[::5]])


# ------------------------------------------------ what the stalls earned, when sources disagree
def income(**facts):
    return plan["income"](to_lua({**dict(made=5000, isNew=True, expected=5200.0, gain=5000, deposit=0), **facts}))[0]


check("normal: the statistics count", income() == 5000)
check("the statistics also counted our own coins: taken out again", income(made=8000, deposit=3000) == 5000)
check("you took coins out of the storage: no difference", income(gain=0) == 5000)
check("far too many coins: capped", income(made=900000) == 5200 * 2 + 200)
check("an old list with no sales: nothing is made up", income(isNew=False, gain=0) == 0)
check("you put your own coins in and the list is old: capped at what stalls can sell", income(isNew=False, gain=10 ** 7) == 6240)

# ------------------------------------------------ shoppers you can see
v = Village(24, idle=3, walks="yes", **NORMAL).run(4)
v.walked.clear()
for person in v.people.values():
    person["npc"]["x"] = 30.0
v.hour = 11
v.ticks(1500)
without = {p["name"] for p in v.people.values() if not p.get("job")}
check("in the morning only people without a job come, although the game shows a house for everybody", v.walked and v.walked <= without, v.walked)
v = Village(24, walks="yes", **NORMAL).run(4)
v.hour, peak = 20, 0
for _ in range(1500):
    v.ticks(1)
    peak = max(peak, len(v.taken))
check("after work people walk to a stall near you, at most two at once", 1 <= peak <= 2 and len(v.walked) >= 3, (peak, len(v.walked)))
v.module["stop"]()
check("switched off: everybody is free, mood and wishes are gone", not v.taken and v.moods is None and not v.ours and v.balanced())

print(f"{time.time() - start:.1f} s")
check.done()
