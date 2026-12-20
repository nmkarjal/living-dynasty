"""Hard times with a pretend village, against the real module files. Run: python -I tools/test_hardtimes.py"""
import os
import sys
import time

sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "tools"))
from mini_lua import LuaTable  # noqa: E402
from pretend_people import MOOD, SPEED, Checker, People  # noqa: E402

check = Checker()
JOBS = [("HuntingLodge", 5), ("Woodshed", 5), ("Well", 3), ("Workshop", 5), ("Sewing", 5), ("Smithy", 5)] + [(None, 3)] * 6  # 12 people
FULL = dict(Meat=100000, RyeBread=100000, BucketWithWater=100000, Firewood=100000)
NO_FOOD = dict(FULL, Meat=0, RyeBread=0)
PASSED = dict(mood="passed", sick="passed", leaves="passed", dies="passed", finished="1")
start = time.time()


def village(stock, jobs=JOBS, effects="real", level="normal", tests=PASSED, **options):
    store = {"hardtimes_tests": LuaTable(tests)}
    options.setdefault("quick", True)
    return People(jobs, stock=stock, config={"hard_times_effects": effects, "hard_times_level": level}, store=store, **options).boot("hardtimes")


def said(v, words):
    return [s for s in v.says if words in s]


def stage(v, name):
    return v.save["hardtimes"].get("stage/" + name, 0)


def errors(v):
    return [line for line in v.log if "ERROR" in line]


# ------------------------------------------------ normal life
v = village(FULL)
v.pass_hours(24 * 6, step=4)
check("a full village: no message, nobody touched", not v.says and all(v.speed(n) == 1 for n in v.npcs) and not errors(v), v.says + errors(v))
check("needs page: nothing to show", len(v.modules["hardtimes"]["needs"]()[0]) == 0)

# ------------------------------------------------ a hungry village, step by step (houses have food for 16 hours)
v = village(NO_FOOD)
v.pass_hours(17)
check("no food: a warning with the reason and what helps", said(v, "Running low: food") and "Hunting Lodge" in v.says[0], v.says)
v.pass_hours(3)
check("then: there is none left", len(said(v, "There is no food left")) == 1, v.says)
v.pass_hours(24 + 12)
check("a day and a half later nobody is weak yet", all(stage(v, n) == 1 for n in v.npcs) and v.speed("P004") == 1)
v.pass_hours(14)
check("after two days people are weak", all(stage(v, n) == 2 for n in v.npcs) and said(v, "weak"), v.says)
check("workshops work a quarter slower", abs(v.speed("P004") - 0.75) < 0.01, v.speed("P004"))
check("hunters, woodcutters and water carriers never do", all(v.speed(n) == 1 for n in ("P001", "P002", "P003")))
v.tick(60)  # everybody is read again in between
bad = v.modules["hardtimes"]["needs"]()[0]
check("needs page: food, empty, with a reason and advice", bad[1]["what"] == "food" and bad[1]["bad"] == 3 and bad[1]["why"] and "Hunting Lodge" in bad[1]["helps"], bad)
v.pass_hours(48, step=4)
check("after four days they are sick and hardly work", all(stage(v, n) == 3 and v.npcs[n]["IsSick"] for n in v.npcs) and abs(v.speed("P004") - 0.4) < 0.01, v.speed("P004"))
check("needs page: now it is as bad as it gets", v.modules["hardtimes"]["needs"]()[0][1]["bad"] == 4)
check("nobody left so far", len(v.npcs) == 12)
v.pass_hours(30, step=6)
check("a last call a day before the first one leaves", len(said(v, "People are giving up")) == 1 and len(v.npcs) == 12, v.says)
v.pass_hours(24, step=4)
check("then the first one leaves, somebody without a job", len(said(v, "leaves the village")) == 1 and len(v.npcs) == 11 and "P001" in v.npcs and "P004" in v.npcs, (v.says[-3:], len(v.npcs)))
check("with the reason", "because there was no food for 6 days" in said(v, "leaves the village")[0], v.says)
v.pass_hours(24 * 8, step=4)
check("at most a quarter of the village per season", len(v.npcs) == 9, len(v.npcs))
check("the same kind of message at most every 12 hours", len(said(v, "There is no food left")) <= 38, len(said(v, "There is no food left")))
v.stock.update(FULL)
v.pass_hours(24 * 7, step=4)
check("with food again everybody recovers within a week", all(stage(v, n) == 0 and not v.npcs[n]["IsSick"] and v.speed(n) == 1 for n in v.npcs), [stage(v, n) for n in v.npcs])
check("no errors on the way", not errors(v), errors(v))


# ------------------------------------------------ dying
def starving(level, hours, **options):
    v = village(NO_FOOD, level=level, **options)
    v.pass_hours(hours, step=4)
    return v


v = starving("normal", 24 * 25, jobs=[("Workshop", 3)] * 24)
check("normal: at most one death in a season, after the leaving", len(said(v, "died")) <= 1 and len(v.npcs) == 18, (len(v.npcs), v.says[-4:]))
v = starving("relaxed", 24 * 15)
check("relaxed: weak, but nobody sick, gone or dead", len(v.npcs) == 12 and all(stage(v, n) == 2 for n in v.npcs))
v.stock.update(FULL)
v.pass_hours(48, step=4)
check("and after a long hunger two days are enough to recover", all(stage(v, n) == 0 for n in v.npcs))
v = starving("hard", 24 * 10, jobs=[("Workshop", 3)] * 24)
check("hard: up to three deaths, still only a quarter gone", 1 <= len(said(v, "died")) <= 3 and len(v.npcs) >= 18, (len(v.npcs), v.says[-4:]))
v = starving("normal", 24 * 15, jobs=JOBS[:5])
check("five people or fewer always get the relaxed rules", len(v.npcs) == 5 and all(stage(v, n) == 2 for n in v.npcs))

# ------------------------------------------------ the standard setting only writes down what would happen
v = starving("normal", 24 * 16, effects="log", tests={})
check("trial: nobody leaves, dies or is marked sick", len(v.npcs) == 12 and not any(n["IsSick"] or n["AINPCReference"]["GetOut"] for n in v.npcs.values()))
check("trial: but it is written down and said, one a day, three in all", sum("HARD LOSS" in line for line in v.log) == 3 and said(v, "Only a trial"), [line for line in v.log if "LOSS" in line])
v = starving("normal", 24 * 9, tests={})
check("real, but the test was never run: still only a trial", len(v.npcs) == 12 and said(v, "Only a trial"))
v = village(NO_FOOD)
v.works = False
v.pass_hours(24 * 12, step=4)
check("a call that does nothing is noticed and never used again", v.stores["hardtimes_tests"]["leaves"] == "failed" and sum("leaves did not work" in line for line in v.log) == 1, errors(v))

# ------------------------------------------------ never by mistake
v = village(FULL)
v.feeding = False  # the game shows everybody as hungry although the storage is full
v.pass_hours(24 * 10, step=4)
check("hungry next to a full storage never counts", all(stage(v, n) == 0 for n in v.npcs) and any("HARD the game says" in line for line in v.log))
v = village(dict(NO_FOOD, Cabbage=5000))
v.allowed["Cabbage"] = False
v.boot("hardtimes")
v.pass_hours(24 * 6, step=4)
check("food they may not eat: told, but never counted", said(v, "may not use it") and all(stage(v, n) == 0 for n in v.npcs), v.says)
check("needs page says so too", any(x["why"].startswith("There is some in storage") for x in v.modules["hardtimes"]["needs"]()[0].values()))
v = village(NO_FOOD)
v.unreadable = {"Meat"}
v.pass_hours(24 * 8, step=4)
check("a storage that can't be read is not an empty one", all(stage(v, n) == 0 for n in v.npcs) and any("UNKNOWN" in line for line in v.log))
v = village(NO_FOOD)
v.manager["FoodItemsInOrder"] = None
v.pass_hours(24 * 8, step=4)
check("the same when the game's list is missing", all(stage(v, n) == 0 for n in v.npcs))
v = village(NO_FOOD)
v.flags_work = False  # the game never says anybody is hungry
v.pass_hours(24 * 12, step=4)
check("the game disagrees: sick at most, nobody is lost", len(v.npcs) == 12 and all(stage(v, n) >= 3 for n in v.npcs) and any("doesn't say they lack" in line for line in v.log))
v = village(dict(FULL, BucketWithWater=0, AppleJuice=100000))
v.pass_hours(24 * 6, step=4)
check("juice counts as water", all(stage(v, n) == 0 for n in v.npcs))
v = village(dict(FULL, Firewood=0, Log=100000), season=3)
v.pass_hours(24 * 6, step=4)
check("logs count as firewood", all(stage(v, n) == 0 for n in v.npcs))
v = village(NO_FOOD)
flip = {"n": 0}


def drip():
    flip["n"] += 1
    v.stock["Meat"] = 400 if flip["n"] % 3 == 0 else 0


v.pass_hours(24 * 5, each=drip)
check("something to eat every few hours: hungry at most", all(stage(v, n) <= 1 for n in v.npcs), [stage(v, n) for n in v.npcs])

v = village(FULL)
v.pass_hours(3)
v.stock.update(NO_FOOD)
v.npcs["P001"]["BP_RelationsComponent"]["HouseReference"]["FoodBuffer"] = 0.0
v.pass_hours(1)
v.single = [k for k in v.save["hardtimes"] if k.startswith("food/")]
check("a single empty hour doesn't count at all", v.npcs["P001"]["BP_CharacterStatsComponent"]["NoFood"] and not v.single, v.single)
v = village(NO_FOOD)
for n in v.npcs:
    v.save["hardtimes"]["food/" + n] = 8.0  # for example after changing the level
    v.npcs[n]["BP_RelationsComponent"]["HouseReference"]["FoodBuffer"] = 0.0
v.pass_hours(10)
check("nobody leaves without a last call at least half a day before", len(v.npcs) == 12 and said(v, "People are giving up"))
v.pass_hours(5)
check("after that they do", len(said(v, "leaves the village")) == 1, v.says)

# ------------------------------------------------ firewood
v = village(dict(FULL, Firewood=0), season=1)
v.pass_hours(24 * 14, step=4)
check("no firewood in summer: weak at most", len(v.npcs) == 12 and all(stage(v, n) == 2 for n in v.npcs))
v.season, v.day = 3, 1
v.pass_hours(24, step=4)
check("winter starts: nobody falls from weak to leaving in one go", all(stage(v, n) <= 2 for n in v.npcs))
v.pass_hours(24 * 2, step=4)
check("but the cold makes them sick", all(stage(v, n) == 3 for n in v.npcs), [stage(v, n) for n in v.npcs])
v.season, v.day = 0, 1
v.pass_hours(1)
check("spring comes: only weak again", all(stage(v, n) == 2 for n in v.npcs), [stage(v, n) for n in v.npcs])

# ------------------------------------------------ who is never lost
v = village(NO_FOOD, jobs=[(None, 3)] * 12)
player = LuaTable(kind="player", valid=True)
family = ["P001", "P002", "P003"]
v.npcs["P001"]["BP_RelationsComponent"]["Partner"] = player
v.npcs["P002"]["BP_RelationsComponent"]["Father"] = player
v.npcs["P002"]["BP_RelationsComponent"]["Partner"] = v.npcs["P003"]  # married to your child
v.npcs["P003"]["BP_RelationsComponent"]["Partner"] = v.npcs["P002"]
v.npcs["P004"]["IsStoryNPC"] = True
v.busy = {"P005"}
v.npcs["P012"]["BP_RelationsComponent"]["FatherID"] = LuaTable(ToString=lambda s: ["somebody who isn't there"])
v.npcs["P006"]["BP_RelationsComponent"] = LuaTable(v.npcs["P006"]["BP_RelationsComponent"], Children=LuaTable({1: v.npcs["P007"], 2: v.npcs["P008"], 3: v.npcs["P009"]}))
for child in ("P007", "P008", "P009"):
    v.npcs[child]["BP_CharacterStatsComponent"]["Age"] = 8.0
v.pass_hours(24 * 14, step=4)
gone = {f"P{i:03d}" for i in range(1, 13)} - set(v.npcs)
check("your family, special people and busy ones stay, large and unclear families too", gone == {"P010", "P011"}, (gone, v.log[-5:]))
check("children are hungry at most, and never sick", all(stage(v, c) == 1 and not v.npcs[c]["IsSick"] for c in ("P007", "P008", "P009")), [stage(v, c) for c in ("P007", "P008", "P009")])

# ------------------------------------------------ time, saving, loading, switching off
v = village(NO_FOOD)
v.pass_hours(24, step=4)
v.pass_hours(24 * 3, step=12)
check("slept hours count like any others", all(2 <= stage(v, n) <= 3 for n in v.npcs), [stage(v, n) for n in v.npcs])
v = village(NO_FOOD)
v.pass_hours(20)
days = v.save["hardtimes"]["food/P005"]
v.season, v.day, v.hour = 1, 1, 8
v.pass_hours(1)
check("a skipped season counts as half a day at most", v.save["hardtimes"]["food/P005"] - days <= 0.5 + 1e-6, v.save["hardtimes"]["food/P005"])
v = village(NO_FOOD)
v.pass_hours(24, step=4)
old = LuaTable(v.save["hardtimes"])
v.pass_hours(24 * 4, step=4)
v.save = {"hardtimes": old, "influence": v.save["influence"]}
v.loaded()
check("loading an older save: the old days are back", all(stage(v, n) <= 1 for n in v.npcs))
v.tick(60)
check("and nobody is slow any more", all(v.speed(n) == 1 for n in v.npcs), v.speed("P004"))
v = village(NO_FOOD)
v.pass_hours(24 * 5, step=4)
v.modules["hardtimes"]["stop"]()
check("switching off: normal speed, nobody sick", all(n["BP_CharacterStatsComponent"]["EventMultipliers"][SPEED] == 1 and not n["IsSick"] for n in v.npcs.values()))
v = People([], stock={}, config={}).boot("hardtimes")
v.pass_hours(30, step=6)
check("nobody there: no errors, no messages", not errors(v) and not v.says, errors(v) + v.says)

# ------------------------------------------------ both modules together
v = People([("Woodshed", 10), ("Workshop", 10), ("ExcavationShed", 10), (None, 3), (None, 3), (None, 3)], stock=NO_FOOD, config={"hard_times_effects": "log"}).boot("balance", "hardtimes")
v.pass_hours(24 * 3, step=4)
check("weak and slowed by the balance setting: both count", abs(v.speed("P003") - 0.65 * 0.75) < 0.01 and abs(v.speed("P002") - 0.75) < 0.01 and abs(v.speed("P001") - 0.65) < 0.01,
      (v.speed("P001"), v.speed("P002"), v.speed("P003")))
v.modules["balance"]["stop"]()
check("balance stops: hard times goes on", abs(v.speed("P003") - 0.75) < 0.01)
v.pass_hours(24 * 2, step=4)
check("and keeps working alone", abs(v.speed("P003") - 0.4) < 0.01, v.speed("P003"))

# ------------------------------------------------ variety
v = village(dict(FULL, RyeBread=0, Meat=100000))
v.pass_hours(24 * 4, step=4)
check("only meat: a message after three days", len(said(v, "Only meat for 3 days")) == 1, v.says)
v.pass_hours(24 * 4, step=4)
moods = [v.stats(n)["EventMultipliers"][MOOD] for n in v.npcs]
check("and the mood goes down, but never by more than 10", all(-10.1 < m < -5 for m in moods), moods[:3])
check("boring food makes nobody sick", all(stage(v, n) == 0 for n in v.npcs))
v.stock.update(RyeBread=100000, RoastedMeat=100000, Cabbage=100000, Pike=100000)
v.pass_hours(24 * 9, step=4)
check("five kinds: a small lasting bonus", all(abs(v.stats(n)["EventMultipliers"][MOOD] - 5) < 0.01 for n in v.npcs), v.stats("P001")["EventMultipliers"])
v = village(dict(FULL, RyeBread=0), tests={})
v.pass_hours(24 * 6, step=4)
check("without a passed mood test the mood is never touched", all(v.stats(n)["EventMultipliers"][MOOD] == 0 for n in v.npcs))


# ------------------------------------------------ the test that runs by itself in the game
def game_test(works=True, mood_works=True):
    v = village(FULL, effects="test", tests={}, quick=False)
    v.works = works

    def game(ticks):
        for _ in range(ticks // 10):
            v.tick(10)
            for name, npc in list(v.npcs.items()):
                stats = npc["BP_CharacterStatsComponent"]
                stats["TargetMood"] = 20.0 + (stats["EventMultipliers"][MOOD] if mood_works else 0)
                if npc.get("leaving"):
                    npc["leaving"] -= 0.02
                    if npc["leaving"] <= 0:
                        npc["valid"] = False
                        del v.npcs[name]
    for npc in v.npcs.values():
        npc["BP_CharacterStatsComponent"]["TargetMood"] = 20.0
    game(5 * 800)
    return v


v = game_test()
results = dict(v.stores["hardtimes_tests"])
check("game test: all four calls pass, and it stops", {k: results.get(k) for k in PASSED} == PASSED, (results, [line for line in v.log if "HARDTEST" in line or "ERROR" in line]))
check("game test: one left, one died, everybody else is as before", len(v.npcs) == 10 and not any(n["IsSick"] or n["BP_CharacterStatsComponent"]["EventMultipliers"][MOOD] for n in v.npcs.values()))
check("game test: tells you not to save", said(v, "don't save") and said(v, "Don't save this game"), v.says)
v = game_test(works=False, mood_works=False)
results = dict(v.stores["hardtimes_tests"])
check("game test: calls that do nothing fail", results.get("leaves") == results.get("dies") == results.get("mood") == "failed" and results.get("sick") == "passed", results)

# ------------------------------------------------ big villages
begin = time.time()
v = village(NO_FOOD, jobs=[("Workshop", 3)] * 200)
v.pass_hours(24 * 4, step=4)
check("200 starving villagers: short messages, no errors", not errors(v) and all(len(s) < 260 for s in v.says) and len(v.npcs) == 200, errors(v) + [s for s in v.says if len(s) > 200])
print(f"      200 villagers took {time.time() - begin:.0f} s, everything {time.time() - start:.0f} s")
for line in sorted(set(v.says), key=v.says.index)[:8]:
    print("      " + line)
check.done()
