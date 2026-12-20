"""People from other villages who come to buy, and one of yours who visits them. Run: python -I tools/test_visitors.py"""
import math
import os
import random
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import pretend_travel  # noqa: E402
from pretend_travel import LuaTable, load, script, text, to_lua  # noqa: E402
from pretend_goods import Checker  # noqa: E402

check = Checker()
start = time.time()
DONE = dict(bring="passed", walk="passed", home="passed")


class Valley(pretend_travel.Valley):
    MODULES = ("visitors_plan", "visitors")

    def __init__(self, mode="real", done=DONE, store=None, outings=False, **options):
        stores = store if store is not None else {}
        if done:
            stores.setdefault("visitors_tests", LuaTable(done))
        super().__init__({"visitors_mode": mode}, stores, **options)
        if not outings:
            self.save["visitors"]["nextOuting"] = 9999

    def plan(self, text_):
        """Skips to the plan of the day we want."""
        self.save["visitors"].update(day=f"{self.season}/{self.day}", plan=text_)


# ---------------------------------------------------------------- the rules
ways = load(script("travel_plan"))
plan = load(script("visitors_plan"), {"travel_plan": ways})
check("no open stall, no visitors. More kinds and better years bring more, never a crowd", [plan["howMany"](*a)[0] for a in ((0, 1), (1, 1), (2, 1), (2, 0.5), (4, 1.5))] == [0, 3, 5, 3, 8])
rng, hours, where, most = random.Random(3), [], {}, 0
villages = to_lua([dict(id=5, metres=790.0, word="fine", people=5), dict(id=6, metres=640.0, word="struggling", people=5), dict(id=7, metres=450.0, word="doing well", people=5), dict(id=8, metres=3000.0, word="fine", people=5),
                   dict(id=9, metres=300.0, word="fine", people=0)])
for _ in range(200):
    groups = plan["day"](villages, 5, lambda: [rng.random()])[0]
    day = [groups[i] for i in range(1, groups.length() + 1)]
    hours += [b["hour"] - a["hour"] for a, b in zip(day, day[1:])]
    most = max(most, *[g["count"] for g in day])
    for g in day:
        where[g["village"]] = where.get(g["village"], 0) + g["count"]
    assert sum(g["count"] for g in day) == 5 and all(g["count"] == 1 or g["count"] == 2 for g in day) and day[0]["hour"] >= 8.5 and day[-1]["hour"] <= 16
check("they come alone or in twos, spread over the day", most == 2 and sum(h < 0.2 for h in hours) / len(hours) < 0.1 and sum(hours) / len(hours) > 1, sum(h < 0.2 for h in hours) / len(hours))
check("a close village that does well sends most, a far or empty one nobody", where[7] > where[5] > where[6] and set(where) == {5, 6, 7}, where)
groups = plan["read"](plan["write"](to_lua([dict(hour=9.4, village=7, count=2), dict(hour=11.25, village=6, count=1)]))[0])[0]
check("the plan survives the save", groups.length() == 2 and groups[1]["village"] == 7 and groups[2]["hour"] == 11.25 and plan["read"]("")[0].length() == 0)
sale = to_lua([dict(item="Meat"), dict(item="Plank"), dict(item="Wheat")])
check("a village that lacks grain buys grain when there is some", plan["purchase"](sale, to_lua(["Rye", "Wheat"]), lambda: [0.0])[0] == "Wheat" and plan["purchase"](sale, None, lambda: [0.5])[0] == "Plank")
spots = ways["customerSpots"](to_lua(dict(middle=dict(X=0.0, Y=0.0, Z=0.0), front=90.0, depth=150, width=250)))[0]
check("customers stand before the counter and look at it, an arm's length apart", all(spots[i]["Y"] > 260 and abs(spots[i]["yaw"]) == 90 for i in range(1, 6))
      and min(math.dist((spots[i]["X"], spots[i]["Y"]), (spots[j]["X"], spots[j]["Y"])) for i in range(1, 6) for j in range(1, i)) > 100)

# ---------------------------------------------------------------- two people come, look, buy and go home
v = Valley(seed=5)
v.until(7.1)
check("a plan for the day is made in the morning", v.log_has("VISITORS plan for the day: 5 people") and v.save["visitors"]["plan"], v.log[-3:])
v.plan("9.00 7 2")
v.until(8.95, 60)
check("before their time nobody is moved", not v.away())
seen, crowd, at_stall, gone = [], 0, {}, {}


def watch(valley):
    global crowd
    here = valley.here()
    crowd = max(crowd, len(here))
    for npc in here:
        name = npc["ID"]["ToString"](None)[0]
        seen.append((name, valley.metres(npc)))
        metres = math.hypot(npc["x"], npc["y"])
        if metres < 6:
            at_stall.setdefault(name, []).append((npc["x"], npc["y"], npc["yaw"]))
        gone[name] = [p["mesh"] for p in npc["parts"]]


v.seconds(190, each=watch)
names = sorted(at_stall)
check("two people without work come from the village that was planned", len(names) == 2 and all(n.startswith("NPC_7_") and int(n[-1]) >= 3 for n in names), names)
check("they walk in from outside, not on one spot", max(m for _, m in seen) > 45 and crowd == 2, crowd)
check("they stand north of the stall where the customers stand, and look at it", all(all(y > 1.5 for _, y, _ in at_stall[n][8:-3]) and any(abs((yaw + 90 + 180) % 360 - 180) < 45 for *_, yaw in at_stall[n]) for n in names), [at_stall[n][-1] for n in names])
check("never two on the same spot", min(math.dist(a[:2], b[:2]) for a, b in zip(at_stall[names[0]][14:22], at_stall[names[1]][6:14])) > 0.8)
check("they go home with something in the hands", v.log_has("goes home with Wheat") or v.log_has("goes home with"), v.log[-5:])
v.seconds(120, each=watch)
check("then everybody is at home, and nothing is left", not v.away() and not v.notes() and not any(n["parts"] for n in v.npcs.values()) and v.save["visitors"]["plan"] == "", (v.away(), v.notes()))
check("nothing is said about it on the screen", not v.says, v.says)
check("no errors in the log", not v.errors(), v.errors()[:3])

# ---------------------------------------------------------------- what can go wrong


def visiting(seconds=75, **options):
    valley = Valley(**{"seed": 5, **options})
    valley.until(7.1)
    valley.plan("9.00 7 2")
    valley.until(9.0, 60)
    valley.seconds(seconds)
    return valley


v = visiting()
check("two are here", len(v.here()) == 2, v.log[-4:])
check("conversations hear about it", v.module["facts"]()[0][1]["flag"] == "visitors")
guest = v.here()[0]
guest["talking"] = True
v.seconds(200)
check("somebody you talk to stays", v.here() == [guest])
guest["talking"] = False
v.seconds(150)
check("and goes home afterwards", not v.away())
v = visiting()
v.player = [400.0, 400.0]
v.seconds(3)
check("when you go away they are at home", not v.away() and not v.notes())
v = visiting()
v.hour += 2
v.seconds(2)
check("when you sleep they are at home", not v.away())
v = visiting()
v.module["stop"]()
check("stopping the mod sends them home", not v.away() and not v.notes() and all(n["running"] for n in v.npcs.values()))
v = visiting()
w = Valley(seed=5, save={name: LuaTable(t) for name, t in v.save.items()})
for guest in v.here():
    w.npcs[guest["ID"]["ToString"](None)[0]].update(x=guest["x"], y=guest["y"], running=False)
w.hour = 9.5
w.seconds(15)
check("saved in the middle: after loading they are sent home", not w.away() and not w.notes(), (w.away(), w.log[-4:]))
v = visiting()
v.here()[0]["valid"] = False
v.seconds(5)
check("somebody who vanishes is no disaster", v.log_has("is gone") and not v.errors(), v.errors()[:2])
v = Valley(seed=5)
v.until(7.1)
v.steals = 1
v.plan("9.00 7 1")
v.until(9.0, 60)
v.seconds(75)
check("the game puts them back while they wake up: fetched again", v.log_has("fetching them again") and len(v.here()) == 1)
for label, options in (("the stall is closed", dict(sold=False)), ("there is no stall", dict(stall=False)), ("log", dict(mode="log")), ("off", dict(mode="off")), ("the test has not passed", dict(done=None))):
    v, moved = Valley(seed=5, **options), []
    v.until(7.1)
    v.plan("9.00 7 2;11.00 6 1")
    v.until(14, 30, each=lambda s: moved.extend(s.away()))
    check(f"{label}: nobody is moved", not moved and not v.errors(), (moved[:2], v.errors()[:2]))
v = Valley(seed=5)
v.until(7.1)
v.player = [300.0, 300.0]
v.plan("9.00 7 2")
v.until(13, 30)
check("you were not there: nobody is fetched, and nobody makes up for it later", not v.log_has("comes to buy") and v.save["visitors"]["plan"] == "")
v = Valley(seed=5)
v.others = 7
v.boot()
v.until(7.1)
v.plan("9.00 7 2")
v.until(12, 30)
check("nobody is fetched while too many people are borrowed", not v.log_has("comes to buy") and not v.away())
for label, change in (("a worker", dict(job=7)), ("a child", dict(BP_CharacterStatsComponent=LuaTable(Name=text("Kid"), Dead=False, Age=9.0))), ("somebody in a quest", dict(QuestNameID=text("Q1"))), ("a herald or recruit", dict(OutsideNPCType=4))):
    v = Valley(seed=5)
    for npc in v.npcs.values():
        npc.update(change)
    v.until(7.1)
    v.plan("9.00 7 2")
    v.until(11, 30)
    check(f"{label} doesn't come to buy", not v.log_has("comes to buy") and not v.away())

# ---------------------------------------------------------------- one of yours visits a neighbour
v = Valley(seed=5, outings=True)
v.yours[1]["spouse"] = True
v.until(7.1)
v.plan("")
v.until(10.5, 60)
me = v.yours[2]
check("somebody without work goes, not your spouse and nobody with a job", v.away() == ["NPC_0_2"] and v.log_has("sets off to visit Rolnica"), (v.away(), v.log[-3:]))
check("they really are in the other village", math.hypot(me["x"] - 403, me["y"] + 191) < 20, (me["x"], me["y"]))
v.until(15, 60)
check("back in the afternoon, where they were, with something to tell", not v.away() and not v.notes() and any("is back from Rolnica" in s and "grain" in s for s in v.says), (v.away(), v.says, v.log[-5:]))
v.hour, v.day = 7.2, 2
v.seconds(2, 60)
v.plan("")
v.until(12.5, 60)
check("not again the next day", len(v.log_has("sets off to visit")) == 1)
v = Valley(seed=5, outings=True)
v.until(7.1)
v.plan("")
v.until(10.5, 60)
name = v.away()
v.player = [300.0, -100.0]
v.until(15, 60)
check("you were away: they are back without a word", name and not v.away() and not v.says, (v.away(), v.says))
v = Valley(seed=5, outings=True)
v.until(7.1)
v.plan("")
v.until(10.5, 60)
w = Valley(seed=5, save={n: LuaTable(t) for n, t in v.save.items()})
who = v.away()[0]
w.npcs[who].update(x=v.npcs[who]["x"], y=v.npcs[who]["y"], running=False)
w.hour = 10.6
w.seconds(20)
check("saved while one of yours was out: after loading they are home", not w.away() and not w.notes(), (w.away(), w.log[-5:]))
check("no errors in the log", not v.errors() and not w.errors(), v.errors()[:3] + w.errors()[:3])

# ---------------------------------------------------------------- the test in the game
v = Valley(mode="log", done=None)
v.hour = 9.0
v.module["startTest"]()
v.seconds(2)
check("the test says that it is running", v.module["testResult"]()[0] is None)
v.seconds(150)
check("it passes by itself at the stall", v.module["testResult"]()[0] == "passed" and len(v.log_has("VISITORS TEST step")) == 4 and not v.away() and not v.notes(), v.log[-8:])
check("its results are kept", dict(v.stores["visitors_tests"]) == DONE, v.stores["visitors_tests"])
v = Valley(mode="test", done=None)
v.hour, v.player = 9.0, [100.0, 100.0]
v.seconds(150)
check("without a stall close by they come to you", v.module["testResult"]()[0] == "passed" and not v.log_has("MARKET"), v.log[-6:])
v = Valley(mode="test", done=None)
v.hour, v.teleports = 9.0, False
v.seconds(80)
check("moving doesn't work: failed, everybody at home", (v.module["testResult"]()[0] or "").startswith("failed: bring") and not v.away(), v.log[-5:])
v = Valley(mode="test", done=None)
v.hour = 9.0
for npc in v.npcs.values():
    npc["Sleeping"] = True
v.seconds(40)
check("nobody has time: the result says so", v.module["testResult"]()[0] == "failed: find, nobody has time", v.log[-3:])
v = Valley(mode="log", done=None)
v.hour = 9.0
v.module["startTest"]()
v.seconds(20)
v.module["stop"]()
check("stopping in the middle puts them back", v.module["testResult"]()[0] == "failed: stopped" and not v.away())
print(f"slowest tick {pretend_travel.longest[0] * 1000:.1f} ms in the pretend Lua, {time.time() - start:.0f} s in all")
check.done()
