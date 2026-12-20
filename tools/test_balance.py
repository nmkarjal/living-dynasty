"""Production balance and the shared place for work speed, with a pretend village. Run: python -I tools/test_balance.py"""
import os
import sys
import time

sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "tools"))
from mini_lua import LuaError, LuaTable  # noqa: E402
from pretend_people import MOOD, SPEED, Checker, People  # noqa: E402

check = Checker()
JOBS = [("Woodshed", 3), ("Woodshed", 7), ("Woodshed", 10), ("ExcavationShed", 10), ("HuntingLodge", 7), ("Well", 5), ("Sewing", 10), ("Kitchen", 10), ("FarmShed", 10), (None, 10)]


def output(village, name, level):
    """The game's own formula, without the base and the talent."""
    stats = village.stats(name)
    return level * (stats["EventMultipliers"][SPEED] + 0.2 * stats["CurrentMood"] / 100)


def ran(setting="balanced", mood=0.0, jobs=JOBS, **options):
    village = People(jobs, config={"production_balance": setting}, mood=mood, **options).boot("balance")
    village.tick(10 + len(jobs))
    return village


# ------------------------------------------------ the numbers of the design
for setting, expected in (("vanilla", [3, 7, 10, 10, 7, 5, 10, 10, 10]), ("balanced", [3, 5, 6.5, 6.5, 5, 4, 10, 10, 10]), ("realistic", [3, 4, 4.75, 4.75, 5, 4, 10, 10, 10])):
    village = ran(setting)
    got = [output(village, f"P{i:03d}", JOBS[i - 1][1]) for i in range(1, 10)]
    check(f"{setting}: output as designed", all(abs(a - b) < 0.02 for a, b in zip(got, expected)), got)
logs = [round(9.04 * output(ran(s), "P003", 10)) for s in ("vanilla", "balanced", "realistic")]
check("level 10 woodcutter: 90, 59 and 43 logs", logs == [90, 59, 43], logs)
village = ran(mood=71.0)
check("the mood bonus stays right: 65% of vanilla at mood 71", abs(output(village, "P003", 10) / (10 * 1.142) - 0.65) < 0.002, output(village, "P003", 10))
check("a normal recruit is never touched", village.speed("P001") == 1.0)
check("a wrong setting falls back to balanced", abs(ran("banana").speed("P003") - ran().speed("P003")) < 1e-6)
check("a mine counts as stone", abs(ran(jobs=[("Mine", 10)]).speed("P001") - 0.65) < 0.001)

# ------------------------------------------------ the mood changes
village = ran(mood=0.0)
village.stats("P003")["CurrentMood"] = -80.0
before = village.speed("P003")
village.tick(200)
check("the speed follows the mood", village.speed("P003") != before and abs(output(village, "P003", 10) / (10 * (1 - 0.16)) - 0.65) < 0.015, village.speed("P003"))
writes = village.speed("P003")
village.tick(800)
check("and then stays where it is", village.speed("P003") == writes)

# ------------------------------------------------ the game uses the same value for its events
village = ran()
village.stats("P003")["EventMultipliers"][SPEED] = 0.8
village.tick(200)
check("an event that sets 0.8 is respected: 65% on top of it", abs(village.speed("P003") - 0.52) < 0.001, village.speed("P003"))
village.tick(600)
check("and not applied again and again", abs(village.speed("P003") - 0.52) < 0.001, village.speed("P003"))
village.modules["balance"]["stop"]()
check("switching off gives the event's value back", abs(village.speed("P003") - 0.8) < 1e-6, village.speed("P003"))
check("and everybody else the normal one", all(village.speed(n) == 1.0 for n in village.npcs if n != "P003"))
village = ran()
village.stats("P003")["EventMultipliers"][SPEED] *= 0.8
village.tick(200)
check("an event that multiplies our value by 0.8: the same result", abs(village.speed("P003") - 0.52) < 0.001, village.speed("P003"))
village.stats("P003")["EventMultipliers"][SPEED] = 1.0
village.tick(200)
check("a new season resets it, and we start again from normal", abs(village.speed("P003") - 0.65) < 0.001, village.speed("P003"))
village = ran()
village.stats("P001")["EventMultipliers"][SPEED] = 1.2
village.tick(200)
check("somebody we don't slow down keeps an event's value", village.speed("P001") == 1.2)

# ------------------------------------------------ saving, loading, switching
village = ran()
village.boot("balance")
village.tick(30)
check("after loading, our own value is not mistaken for an event", abs(village.speed("P003") - 0.65) < 0.001, village.speed("P003"))
village.save = {}
village.boot("balance")
village.tick(30)
check("not even when our data is lost", abs(village.speed("P003") - 0.65) < 0.001, village.speed("P003"))
village.config["production_balance"] = "vanilla"
village.boot("balance")
village.tick(30)
check("switching to vanilla cleans up what was saved", all(village.speed(n) == 1.0 for n in village.npcs))
searches = village.searches
village.tick(1000)
check("and then does nothing at all", village.searches == searches)
village = ran()
village.stats("P003")["EventMultipliers"][SPEED] = 0.8
village.tick(200)
village.boot("balance")
village.tick(30)
village.modules["balance"]["stop"]()
check("an event's value survives saving and loading", abs(village.speed("P003") - 0.8) < 1e-6, village.speed("P003"))

# ------------------------------------------------ what goes wrong
village = People([], config={}).boot("balance")
village.tick(400)
check("nobody there: no error", not [line for line in village.log if "ERROR" in line], village.log)
village = ran()
village.npcs["P002"]["valid"] = False
village.npcs["P004"]["BP_CharacterStatsComponent"] = None
village.tick(400)
check("a vanished and a broken villager don't stop the rest", abs(village.speed("P003") - 0.65) < 0.001 and sum("ERROR" in line for line in village.log) == 1, village.log)


def broken(person):
    raise LuaError("broken module")


village = ran()
village.lib["influence"]["join"]("broken", LuaTable(speed=broken))
village.tick(200)
check("a broken module is left out, the others go on", abs(village.speed("P003") - 0.65) < 0.001 and sum("ERROR broken" in line for line in village.log) == 1, village.log[-3:])
village = ran()
lib = village.lib["influence"]
lib["join"]("other", LuaTable(speed=lambda p: [0.5], mood=lambda p: [5]))
village.tick(200)
check("two modules are multiplied", abs(village.speed("P003") - 0.325) < 0.001, village.speed("P003"))
check("a mood wish is added", abs(village.stats("P003")["EventMultipliers"][MOOD] - 5) < 0.001)
village.stats("P003")["EventMultipliers"][MOOD] += 10
village.tick(800)
check("an event that adds 10 to ours stays, and is not added again", abs(village.stats("P003")["EventMultipliers"][MOOD] - 15) < 0.001, village.stats("P003")["EventMultipliers"][MOOD])
village.stats("P003")["EventMultipliers"][MOOD] = 0.0
village.tick(200)
lib["leave"]("balance")
check("one leaves: only its part goes", abs(village.speed("P003") - 0.5) < 0.001 and abs(village.speed("P001") - 0.5) < 0.001, village.speed("P003"))
lib["leave"]("other")
check("both gone: everything is normal", village.speed("P003") == 1.0 and village.stats("P003")["EventMultipliers"][MOOD] == 0)

# ------------------------------------------------ big villages
start = time.time()
village = People([("Woodshed", 1 + i % 10) for i in range(200)]).boot("balance")
village.tick(40)
check("200 villagers are done within 8 seconds of play, one search", village.searches == 1 and abs(village.speed("P200") - 0.65) < 0.001, village.speed("P200"))
print(f"      took {time.time() - start:.1f} s")
check.done()
