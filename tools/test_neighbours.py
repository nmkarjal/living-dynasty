"""The neighbours' year with pretend villages, against the real module files. Run: python -I tools/test_neighbours.py"""
import os
import random
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from pretend_travel import GAME, Inventory, LuaTable, N, Services, game_list, library, load, script, text, to_lua  # noqa: E402
from pretend_goods import Checker  # noqa: E402

check = Checker()
start = time.time()
PRICES = dict(Wheat=6, Rye=6, Oat=6, Flour=4, Meat=3, DriedMeat=6, SaltedMeat=8, Plank=2, Log=1, Firewood=0.9, Stick=0.3, Copper=28, OreCopper=7, RyeBread=27, Coin=1)
WEIGHTS = {name: 0.5 for name in PRICES}
PLACES = {3: (-449, -814), 4: (-102, -863), 5: (203, -762), 6: (484, -418), 7: (403, -191), 8: (-423, -146), 9: (-449, 773), 10: (471, 688), 11: (-725, -725), 12: (-921, 55)}
NAMES = {3: "Rolnica", 4: "Hornica", 5: "Branica", 6: "Lesnica", 7: "Gostovia", 8: "Denica", 9: "Borowo", 10: "Baranica", 11: "Tutki", 12: "Jezerica"}
KINDS = [("Farmer1", dict(Wheat=60, Rye=40, Oat=50, Flour=80)), ("Hunter1", dict(Meat=60, DriedMeat=30, SaltedMeat=30)), ("Lumberjack1", dict(Plank=48, Log=40, Firewood=38, Stick=60)),
         ("Miner1", dict(Copper=80, OreCopper=85)), ("AnimalBreederStable1", {})]


class FloatBag(Inventory):
    """Notes who the added goods belong to."""

    def add(self, _self, item, count, condition, hp, most, capacity, fresh, owner, *rest):
        self.owners = getattr(self, "owners", set()) | {(item, owner)}
        return super().add(_self, item, count, condition, hp, most, capacity, fresh, owner, *rest)


class Valley(Services):
    def __init__(self, mode="real", tested=True, store=None, save=None, seed=1, markers=True, config=None, days=3, size=2):
        super().__init__({"neighbours_mode": mode, "events": "yes", "hard_times": "yes", **(config or {})}, store)
        self.rng, self.hour, self.day, self.season, self.days = random.Random(seed), 8, 1, 0, days
        self.save = save if save is not None else {}
        if tested:
            self.stores["neighbours_tests"] = LuaTable(coins="passed", goods="passed")
        self.player, self.food, self.resource, self.burnt, self.hunger, self.longest = (0.0, 0.0), Inventory(WEIGHTS), Inventory(WEIGHTS), [], [], 0
        self.npcs, groups = {}, []
        for owner in (0, 1, *PLACES):
            people = []
            for number in range(6):
                person = self.person(owner, number, *PLACES.get(owner, (0, 0)), size)
                people.append(person)
            groups.append(LuaTable({N["ST_CharacterList"]["Ownership"]: owner, N["ST_CharacterList"]["ListOfNPC"]: game_list(people)}))
        self.firsts["BP_DataManager_C"] = LuaTable(valid=True, ListOfNPC=game_list(groups))
        self.firsts["GS_GameState_C"] = LuaTable(valid=True, DaysPerSeason=days)
        self.firsts["BP_VillageManager_C"] = LuaTable(valid=True, FoodStorageInventory=self.food, ResourceStorageInventory=self.resource)
        # The map has its own scale and is turned.
        self.markers = [LuaTable(valid=True, txt_VillageName=LuaTable(GetText=lambda s, n=NAMES[o]: [text(n)]), Location=LuaTable(X=y * 0.4 + 700 + 1, Y=-x * 0.4 + 650)) for o, (x, y) in PLACES.items()]
        if not markers:
            self.markers = []
        self.boot()

    def person(self, owner, number, x, y, size):
        is_vendor = owner > 0 and number < size
        category, stock = KINDS[(owner + number) % len(KINDS)]
        identity = f"NPC_{owner}_{number}"
        place = LuaTable(valid=True, x=float(x + number * 10), y=float(y))
        bag = FloatBag(WEIGHTS, 500.0, Coin=1000 + 100 * number + owner, **stock) if is_vendor else Inventory(WEIGHTS)
        npc = LuaTable(valid=True, Vendor=is_vendor, ID=text(identity), x=place["x"], y=place["y"], Ownership=owner, InventoryComponent=bag, talking=False,
                       VendorCat=LuaTable(RowName=text(category if is_vendor else "None")), BP_CharacterStatsComponent=LuaTable(Name=text(f"Name{owner}{number}")),
                       BP_RelationsComponent=LuaTable(WorkPlaceReference=place, HouseReference=None))
        npc["GetIsInDialogue_BPI"] = lambda s, out: out.put("IsInDialogue", s["talking"]) or []
        self.npcs[identity] = npc
        return npc

    def bag(self, owner, number=0):
        return self.npcs[f"NPC_{owner}_{number}"]["InventoryComponent"]

    def bags(self):
        return {name: {item: npc["InventoryComponent"].amount(item) for item in PRICES} for name, npc in self.npcs.items() if npc["Vendor"]}

    def refill(self):
        for npc in self.npcs.values():
            if npc["Vendor"]:
                bag = npc["InventoryComponent"]
                for item in list(bag.stacks):
                    bag.stacks[item] = []
                _, stock = KINDS[(npc["Ownership"] + int(npc["ID"]["ToString"](None)[0][-1])) % len(KINDS)]
                for item, count in dict(stock, Coin=self.rng.randint(1000, 2500)).items():
                    bag.fill(item, count + self.rng.randint(0, 9))

    def boot(self):
        table = library().vars["math"]
        table["random"] = lambda: [self.rng.random()]
        item = lambda i: [to_lua(dict(price=PRICES.get(i, 0), hp=100.0, weight=0.5, storage="food" if i == "RyeBread" else "resource"))]  # noqa: E731
        place = lambda a: [to_lua(dict(X=a["x"] * 100.0, Y=a["y"] * 100.0, Z=0.0)) if a else None]  # noqa: E731
        metres = lambda a, b: [((a["X"] - b["X"]) ** 2 + (a["Y"] - b["Y"]) ** 2) ** 0.5 / 100]  # noqa: E731
        me = LuaTable(valid=True)

        def world_place(thing):
            return [to_lua(dict(X=self.player[0] * 100.0, Y=self.player[1] * 100.0, Z=0.0))] if thing is me else place(thing)
        world = LuaTable(item=item, place=world_place, metres=metres, player=lambda: [me], metersToPlayer=lambda a: metres(world_place(a)[0], world_place(me)[0]),
                         time=lambda: [to_lua(dict(hour=self.hour, exact=float(self.hour), day=self.day, season=self.season))])
        core = self.core()
        core["enabled"] = lambda key: [self.config.get(key) == "yes"]
        core["all"] = lambda c: [LuaTable(enumerate(self.markers, 1))]
        core["say"] = lambda t, title=None, kind=None: self.says.append(t) or []
        self.lib = {"core": core, "world": world, "names": N, "events": LuaTable(damage=lambda: [to_lua(self.burnt)]), "hardtimes": LuaTable(needs=lambda: [to_lua(self.hunger)])}
        extra = {**GAME, "math": table, "StaticFindObject": lambda path: [LuaTable(GetRowNames=lambda s: [to_lua(["Row1"])], FindRow=lambda s, r: [LuaTable({"Village_6_E36CDDCA4601595C84224B9CA7CE20F0": 3})])]}
        for name in ("goods", "neighbours_plan", "neighbours_game", "neighbours"):
            self.lib[name] = load(script(name), self.lib, extra)
        self.module = self.lib["neighbours"]
        self.module["worldLoaded"]()

    def ticks(self, count=150):
        for _ in range(count):
            before = time.perf_counter()
            self.module["tick"]()
            self.longest = max(self.longest, time.perf_counter() - before)

    def hours(self, count=1, ticks=150, each=None):
        for _ in range(count):
            self.hour += 1
            if self.hour == 24:
                self.hour, self.day = 0, self.day + 1
                if self.day > self.days:
                    self.day, self.season = 1, (self.season + 1) % 4
                    self.refill()
            if each:
                each()
            self.module["newHour"](to_lua(dict(hour=self.hour, exact=float(self.hour), day=self.day, season=self.season)))
            self.ticks(ticks)

    def set(self, owner, **fields):
        village = self.module["village"](owner)[0]
        for key, value in fields.items():
            village[key] = value
            self.save["neighbours"][f"v/{owner}/{key}"] = value
        return village

    def log_has(self, words):
        return [line for line in self.log if words in line]


# ---------------------------------------------------------------- the rules alone
plan = load(script("neighbours_plan"))
check("a farmer stands for grain, a blacksmith for metal, a waggoner for nothing", [plan["kindOf"](c)[0] for c in ("Farmer1", "Blacksmith3", "None", "AnimalBreederStable1")] == ["grain", "metal", None, None])
rng = random.Random(4)
count, worst, together, turns = {}, 0, 0, 0
for _ in range(25):
    villages = to_lua([dict(name=f"V{i}", kinds=["grain", "wood"], metres=float(i)) for i in range(10)])
    for _ in range(32):
        plan["turn"](villages, lambda: [rng.random()])
        words = [villages[i]["word"] for i in range(1, 11)]
        for word in words:
            count[word] = count.get(word, 0) + 1
        worst, together = max(worst, *[villages[i]["poorFor"] for i in range(1, 11)]), max(together, words.count("struggling"))
        turns += 1
share = {word: n / sum(count.values()) for word, n in count.items()}
check("about as many struggling and doing well as in the design (9 and 16 percent)", 0.04 < share["struggling"] < 0.15 and 0.10 < share["doing well"] < 0.24, share)
check("no village is lost, and never half the valley at once", worst <= 6 and together <= 6, (worst, together))
check("a purse loses and wins 40 percent, missing goods are halved", [plan["difference"](*a)[0] for a in (("struggling", "Coin", 1000), ("doing well", "Coin", 1000), ("struggling", "Wheat", 61), ("fine", "Wheat", 61))] == [-400, 400, -31, 0])
places = [dict(X=x * 100.0, Y=y * 100.0) for x, y in PLACES.values()]
turned = [dict(X=-p["Y"] / 900 + 5, Y=p["X"] / 900) for p in reversed(places)]
match = plan["matchMap"](to_lua(places), to_lua(turned))[0]
check("villages are found on a turned map in another order", match and [match[i] for i in range(1, 11)] == list(range(10, 0, -1)))
check("no guess when a marker is missing or somewhere else", plan["matchMap"](to_lua(places), to_lua(turned[1:]))[0] is None and plan["matchMap"](to_lua(places), to_lua([dict(X=0.0, Y=0.0)] + turned[1:]))[0] is None)

# ---------------------------------------------------------------- the real thing: a bad year, help, a friend
v = Valley()
v.hours(1)
check("ten villages with their names from the map", len(v.log_has("NEIGHBOURS 10 villages with 18 merchants")) + len(v.log_has("10 villages with 20 merchants")) == 1 and v.module["village"](7)[0]["name"] == "Gostovia", v.log)
check("the first turn is drawn", v.save["neighbours"].get("turn") == "0/1" and len(v.log_has("NEIGHBOURS turn")) == 1)
for owner in PLACES:
    v.set(owner, word="fine", lack=None, plenty=None, state=50.0)
v.hours(1)
normal = v.bags()
v.set(5, word="struggling", lack="grain", state=20.0)   # 5: Farmer and Hunter
v.set(8, word="doing well", plenty="metal", state=80.0)  # 8: Miner and stable
v.hours(2)
now = v.bags()
check("a struggling village has less money and half the grain", now["NPC_5_0"]["Coin"] == round(normal["NPC_5_0"]["Coin"] * 0.6) and now["NPC_5_0"]["Wheat"] == 30 and now["NPC_5_1"]["Coin"] < normal["NPC_5_1"]["Coin"], (normal["NPC_5_0"], now["NPC_5_0"]))
check("what they don't lack stays", now["NPC_5_1"]["Meat"] == normal["NPC_5_1"]["Meat"])
check("a rich village has more money and more of its own goods", now["NPC_8_0"]["Coin"] == round(normal["NPC_8_0"]["Coin"] * 1.4) and now["NPC_8_0"]["Copper"] == 112, now["NPC_8_0"])
check("added goods belong to that village, coins to nobody", {("Copper", 8), ("Coin", 0)} <= v.bag(8).owners)
check("all others are as before", all(now[n] == normal[n] for n in now if not n.startswith(("NPC_5", "NPC_8"))))
bags = v.bags()
v.hours(10)
check("it happens only once", v.bags() == bags)
v.bag(5).fill("Wheat", 10)
v.hours(1)
check("selling them grain is help and gets a thank you", v.module["village"](5)[0]["help"] == 6 and any("won't forget" in s for s in v.says), (v.module["village"](5)[0].get("help"), v.says))
v.bag(5).stacks["Wheat"] = [[20, 1.0, 0, 100.0]]
v.hours(1)
v.bag(5).stacks["Wheat"] = [[40, 1.0, 0, 100.0]]
v.hours(1)
check("buying it back and selling it again is no more help", v.module["village"](5)[0]["help"] == 6)
lines = v.module["lines"]()[0]
check("the needs page has a line for them", lines[1]["name"] == "Branica" and "grain" in lines[1]["text"], lines[1])
v.set(5, friend=20.0)
v.set(5, word="fine", lack=None)
v.hours(2)
check("back to fine: the bag gets its grain and coins back, and keeps what you sold", v.bag(5).amount("Wheat") == 70 and v.bag(5).amount("Coin") == normal["NPC_5_0"]["Coin"], (v.bag(5).stacks, normal["NPC_5_0"]))
v.burnt = [dict(id="x")]
v.hours(10)
check("a friend needs a day to hear of a fire", v.resource.amount("Plank") == 0)
v.hours(14)
check("then 20 planks arrive, once", v.resource.amount("Plank") == 20 and v.module["village"](5)[0]["friend"] == 10, (v.resource.stacks, v.log[-5:]))
v.hours(40)
check("not again for the same fire", v.resource.amount("Plank") == 20)
check("no errors in the log", not v.errors(), v.errors()[:3])

# ---------------------------------------------------------------- seasons, saving, switching off
v = Valley(seed=3)
v.hours(1)
v.hours(24 * 3 * 5, ticks=130)
check("every season one turn, after the game has filled the bags", len(v.log_has("NEIGHBOURS turn")) == 6 and len(v.log_has("has filled the bags")) == 5 and not v.log_has("got nothing new"), (len(v.log_has("NEIGHBOURS turn")), len(v.log_has("has filled the bags"))))
check("at most one piece of news per turn", len([s for s in v.says if "won't forget" not in s]) <= 6, v.says)
v.save["neighbours"].update(news="Rolnica lost a third of its grain.", newsKind="bad")
check("conversations hear about it", v.module["facts"]()[0][1]["flag"] == "valleybad")
changed = [k for k in v.save["neighbours"] if k.startswith("as/")]
check("some bags are changed now", len(changed) > 0)
saved = {"neighbours": LuaTable(v.save["neighbours"])}
bags = v.bags()
old = v
w = Valley(seed=3, save=saved, store=v.stores)
w.npcs, w.season, w.day, w.hour = old.npcs, old.season, old.day, old.hour
w.firsts["BP_DataManager_C"] = old.firsts["BP_DataManager_C"]
w.module["worldLoaded"]()
w.hours(5)
check("loading changes nothing in the bags", w.bags() == bags and not w.log_has("has filled the bags"))
w.config["neighbours_mode"] = "off"
deltas = {}
for key, value in w.save["neighbours"].items():
    if key.startswith("did/"):
        _, who, item = key.split("/")
        deltas[who, item] = value
w.boot()
w.hours(4)
check("switching off puts everything back", all(w.bags()[who][item] == bags[who][item] - value for (who, item), value in deltas.items()) and deltas
      and not [k for k in w.save["neighbours"] if k.startswith(("did/", "as/"))], deltas)
check("no errors in the log", not v.errors() and not w.errors(), v.errors()[:3] + w.errors()[:3])

# ---------------------------------------------------------------- trial, missing test, somebody in the way
v = Valley(mode="log")
bags = v.bags()
v.hours(60)
check("log changes nothing and says nothing", v.bags() == bags and not v.says and v.log_has("would say"), v.says)
check("log tells other modules nothing", v.module["lines"]()[0].length() == 0 and v.module["facts"]()[0].length() == 0 and v.module["guests"]()[0] == 1)
v = Valley(tested=False)
bags = v.bags()
v.hours(40)
check("without a passed test the bags stay as they are", v.bags() == bags)
v = Valley(markers=False)
v.hours(1)
check("without the map a village is called after a merchant", v.module["village"](7)[0]["name"] == "the village of Name70")
v.set(5, word="struggling", lack="grain", plenty=None, state=20.0)
before = v.bag(5).amount("Coin")
for key in [k for k in v.save["neighbours"] if "NPC_5_0" in k]:
    del v.save["neighbours"][key]
v.player = (203.0, -760.0)
v.hours(2)
check("nobody changes a bag while you stand there", v.bag(5).amount("Coin") == before)
v.player = (0.0, 0.0)
v.npcs["NPC_5_0"]["valid"] = False
v.hours(2)
check("somebody who is gone is left alone", not v.errors(), v.errors()[:3])

# ---------------------------------------------------------------- the test in the game
v = Valley(mode="test", tested=False)
bags = v.bags()
v.ticks(200)
check("the test passes by itself and leaves everything as it was", v.module["testResult"]()[0] == "passed" and v.bags() == bags and v.log_has("NEIGHBOURS TEST passed"), v.log[-8:])
check("its result is kept", v.stores["neighbours_tests"]["coins"] == "passed" and v.stores["neighbours_tests"]["goods"] == "passed")
for fault in ("take", "put"):
    v = Valley(mode="log", tested=False)
    for npc in v.npcs.values():
        npc["InventoryComponent"].fault = fault
    v.module["startTest"]()
    v.ticks(200)
    result = v.module["testResult"]()[0]
    check(f"a game that ignores '{fault}' fails the test", result and result.startswith("failed: coins") and v.stores["neighbours_tests"]["coins"] == "failed", result)
v = Valley(mode="log", tested=False)
v.firsts["BP_DataManager_C"]["ListOfNPC"] = game_list([])
v.module["startTest"]()
v.ticks(100)
check("no merchants at all: the test says so", v.module["testResult"]()[0] == "failed: no merchant found", v.module["testResult"]())
print(f"slowest tick {v.longest * 1000:.1f} ms in the pretend Lua, {time.time() - start:.0f} s in all")
check.done()
