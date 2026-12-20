"""Travelling merchants with pretend villages, against the real module files, actors.lua too. Run: python -I tools/test_merchants.py"""
import math
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import pretend_travel  # noqa: E402
from pretend_travel import LuaTable, load, script, text, to_lua  # noqa: E402
from pretend_goods import Checker  # noqa: E402

check = Checker()
start = time.time()
DONE = dict(bring="passed", walk="passed", trade="passed", home="passed")


class Valley(pretend_travel.Valley):
    MODULES = ("merchants_plan", "merchants_game", "merchants")

    def __init__(self, mode="real", done=DONE, store=None, **options):
        stores = store if store is not None else {}
        if done:
            stores.setdefault("merchants_tests", LuaTable(done))
        super().__init__({"merchants_mode": mode, "merchants_days": 2}, stores, **options)

    def answer(self, window=True):
        """What the player does in the test: walks up, talks, trades, closes."""
        def each(valley):
            npc = valley.visitor()
            if not npc or math.hypot(npc["x"] - valley.spot[0], npc["y"] - valley.spot[1]) > 6:
                return
            valley.waited = getattr(valley, "waited", 0) + 1
            npc["talking"] = 3 <= valley.waited < 8
            if window and valley.waited == 5:
                valley.controller["UI_TradingMenuReference"] = LuaTable(valid=True, OtherInventoryComponentReference=npc["InventoryComponent"], IsVisible=lambda s: [valley.waited < 12])
                valley.player = [npc["x"], npc["y"] + 2]
        return each

    spot = (0.0, 0.0)


# ---------------------------------------------------------------- the rules
plan = load(script("travel_plan"))
check("the nearest village is two to three hours away", 2 < plan["hours"](446)[0] < 3.2, plan["hours"](446))
check("who lives close comes today, who lives far tomorrow morning", plan["arrival"](446)[0] < 12 and plan["arrival"](1500)[0] == 33)
check("everybody is gone in the evening", plan["leaves"](13.9)[0] == 18 and plan["leaves"](33)[0] == 38)
flat = lambda *z: plan["standingHeight"](to_lua(list(z)), 0.0, 1500, 60)[0]  # noqa: E731
check("a slope, a roof or a hole is no place to stand", flat(0.0, 0.0, 90.0, 0.0, 0.0) is None and flat(*[10.0] * 5) == 10 and flat(*[2000.0] * 5) is None and flat(*[0.0] * 4) is None)
middle = dict(X=0.0, Y=0.0, Z=0.0)
front = lambda **facts: plan["front"](to_lua(dict(dict(middle=middle, yaw=73.6, slots=[]), **facts)))  # noqa: E731
check("customers stand where the stallholder looks, straight before one side", round(front(holder=-20.0, slots=[160.0])[0], 1) == -16.4, front(holder=-20.0, slots=[160.0]))
check("without a stallholder the places behind the counter decide", round(front(slots=[160.0, 170.0, 75.0])[0], 1) == 163.6)
check("then the way in, and without any clue nothing", round(front(door=dict(X=100.0, Y=300.0, Z=0.0))[0], 1) == 73.6 and front()[0] is None)
spots = plan["merchantSpots"](to_lua(dict(middle=middle, front=90.0, depth=150, width=250)))[0]
check("the merchant's place is beside the counter, in line with it", abs(spots[1]["Y"] - 140) < 1 and abs(abs(spots[1]["X"]) - 330) < 1 and spots[1]["yaw"] == 90, spots[1])

# ---------------------------------------------------------------- one day with a visit
v = Valley(seed=2)
v.until(7.5)
trip = v.save["merchants"]
check("somebody sets off in the morning", "trip/id" in trip and v.log_has("sets off") and not v.away(), v.log)
check("not from next door", trip["trip/village"] != 8)
seen = []
first = trip["trip/arrive"] - trip["clock"] + v.hour
v.until(first - 0.1)
check("until they arrive they are at home", not v.away())
v.seconds(60, each=lambda s: seen.append(s.metres(s.visitor())) if s.visitor() else None)
check("they walk in from outside", seen and max(seen) > 45 and v.visitor() is not None, (seen[:3], v.log[-6:]))
check("where they belong is written down twice", len(v.notes()) == 2, v.notes())
v.seconds(60)
guest = v.visitor()
check("then they stand beside the counter, in line with it", guest and abs(guest["y"] - 1.4) < 0.6 and abs(abs(guest["x"]) - 3.3) < 0.6, guest and (guest["x"], guest["y"]))
turn = (guest["yaw"] - 90 + 180) % 360 - 180
check("they look the way the stallholder looks, more or less", abs(turn) <= 45, guest["yaw"])
lying = [(p["where"]["Translation"]["X"] / 100, p["where"]["Translation"]["Y"] / 100) for p in guest["parts"]]
check("their things stand on the ground, on the side away from the counter", len(lying) == 2 and all(p["manual"] for p in guest["parts"]) and all(abs(x) > abs(guest["x"]) + 0.5 for x, _ in lying), (lying, guest["x"]))
looks = []
v.seconds(120, each=lambda s: looks.append(round(guest["yaw"])))
check("they look around and make a move now and then", len(set(looks)) > 5 and guest["moves"] and set(guest["moves"]) <= {"AM_Idle_Rest1_NPC", "AM_Idle_Rest2_NPC", "AM_Idle_Rest3_NPC"}, (len(set(looks)), guest["moves"]))
check("without jerks", all(abs((b - a + 180) % 360 - 180) <= 60 for a, b in zip(looks, looks[1:])), looks)
v.player = [guest["x"], guest["y"] - 3]
v.seconds(8)
check("they turn to you when you come close", abs((guest["yaw"] + 90 + 180) % 360 - 180) < 13, guest["yaw"])
v.player = [10.0, 20.0]
check("you hear about it once", len(v.says) == 1 and "has come to your market" in v.says[0], v.says)
check("conversations hear about it", v.module["facts"]()[0].length() == 1)
guest["running"] = True
v.seconds(2)
check("their own routine doesn't take them away", guest["running"] is False)
guest["talking"] = True
v.until(18.6)
check("somebody you talk to is never sent away", v.visitor() is guest)
guest["talking"] = False
v.seconds(90)
check("in the evening they go home, where and how they stood before", not v.away() and guest["yaw"] == 30.0 and guest["running"] and not v.notes() and not guest["parts"], (v.away(), v.notes(), v.log[-4:]))
v.until(23.9)
count = len(v.log_has("sets off"))
v.hour, v.day = 6.0, 2
v.seconds(60, 40)
check("nobody the next day, somebody again after two days", count == 1 and len(v.log_has("sets off")) == 1)
v.hour, v.day = 6.0, 3
v.seconds(60, 40)
check("the next one comes from another village", len(v.log_has("sets off")) == 2 and v.save["merchants"]["trip/id"].split("_")[1] != guest["ID"]["ToString"](None)[0].split("_")[1])
check("no errors in the log", not v.errors(), v.errors()[:3])

# ---------------------------------------------------------------- going away, sleeping, saving, stopping, getting lost
def visiting(seconds=150, **options):
    valley = Valley(**{"seed": 2, **options})
    valley.until(7.5)
    valley.until(valley.save["merchants"]["trip/arrive"] - valley.save["merchants"]["clock"] + valley.hour + 0.01)
    valley.seconds(seconds)
    return valley


v = visiting()
check("the visit is on", v.visitor() is not None, v.log[-5:])
v.player = [400.0, 400.0]
v.seconds(3)
check("when you go away they are at home again", not v.away() and not v.notes())
v.player = [60.0, 0.0]
v.seconds(150)
check("when you come back they are there again", v.visitor() is not None)
v.hour += 3
v.seconds(3)
check("when you sleep they go home", not v.away())
v = visiting(20)
v.module["stop"]()
check("stopping the mod on their way in sends them home", not v.away() and not v.notes())
v = visiting()
saved, old = {name: LuaTable(v.save[name]) for name in ("merchants", "travel")}, v
for label, keep in (("from the save", "save"), ("from the file on disk", "session"), ("from the first version's data", "old"), ("with no data at all", "none")):
    w = Valley(seed=2, save={name: LuaTable(t) for name, t in saved.items()} if keep == "save" else {"merchants": LuaTable(saved["travel"])} if keep == "old" else {},
               store={"merchants_tests": LuaTable(DONE), "travel_session": LuaTable(old.stores["travel_session"]) if keep == "session" else LuaTable()})
    guest = old.visitor()["ID"]["ToString"](None)[0]
    w.npcs[guest].update(x=4.0, y=0.0, running=False)
    w.hour = 12.0
    w.seconds(10)
    check(f"saved in the middle: after loading they are sent home, {label}", not w.away() and not w.notes(), (w.away(), w.log))
v = visiting()
guest = v.visitor()
check("things are on the ground", len(guest["parts"]) == 2)
v.save["travel"].clear()
v.boot()
v.seconds(10)
check("Ctrl+R in the middle: home again, and nothing stays on the ground", not v.away() and not guest["parts"] and guest["running"], (v.away(), guest["parts"], v.log[-3:]))
v = visiting()
v.refuses_home = True
v.module["stop"]()
check("when moving them back fails the game's own way is used, and it stays written down", not v.away() and len(v.notes()) == 2 and v.log_has("the way home failed"), v.log[-3:])
v = visiting()
v.visitor()["valid"] = False
v.seconds(5)
check("a merchant who vanishes is no disaster", v.log_has("gone") and len(v.errors()) == 0, v.errors()[:2])
v = visiting(10, stall=False)
check("without a stall they come to the fire", "has come to your fire" in " ".join(v.says), v.says)
v = Valley(seed=2)
v.can_walk = False
v.until(13)
check("somebody who can't get through is put at the stall", v.log_has("got stuck") and v.visitor() and math.hypot(v.visitor()["x"], v.visitor()["y"]) < 5, v.log[-4:])
v = Valley(seed=2)
v.flat = False
v.until(13)
check("no flat ground to start from: they begin next to the stall", v.log_has("no good place") and v.visitor() is not None, v.log[-6:])
v = Valley(seed=2)
v.seconds(2)
v.steals = 1
v.until(13)
check("the game puts them back while they wake up: fetched again", v.log_has("fetching them again") and v.visitor() is not None and not v.log_has("problem"), v.log[-6:])
v = Valley(seed=2)
v.seconds(2)
v.steals = 99
v.until(16)
check("again and again: they stay at home", v.log_has("away again") and not v.away() and not v.notes(), v.log[-4:])
v = visiting(stall=True, holder=False)
check("without a stallholder the stall's own places say where the front is", v.log_has("because of the places behind the counter") and abs(v.visitor()["y"] - 1.4) < 0.6)
v = Valley(seed=2)
v.blocked = [(3.3, 1.4, 1.0), (-3.3, 1.4, 1.0)]
v.until(13)
v.seconds(60)
check("something stands beside the counter: they stand before the corner", v.log_has("at place 3") and v.visitor()["y"] > 2, v.log_has("MARKET"))
v = Valley(seed=2)
v.others = 8
v.boot()
v.until(15)
check("nobody is fetched while eight people are borrowed", not v.away() and not v.says)

# ---------------------------------------------------------------- who is left alone
for label, change in (("asleep", dict(Sleeping=True)), ("in a quest", dict(QuestNameID=text("Q1"))), ("with a quest to give", dict(QuestToGiveDTHandle=LuaTable(RowName=text("MissingBow")))),
                      ("wanted for a talk", dict(IsTargetOfTalkGoal=True)), ("talking", dict(talking=True)), ("with a small child", dict(HasInfant=True)), ("of a special kind", dict(BehaviorTreeName=text("HeraldNPC")))):
    v = Valley(seed=2)
    for npc in v.npcs.values():
        npc.update(change)
    v.until(9.5)
    check(f"somebody {label} doesn't travel", v.log_has("nobody has time") and not v.log_has("sets off"), v.log[-3:])

# ---------------------------------------------------------------- trial, off, missing test
for label, options in (("log", dict(mode="log")), ("off", dict(mode="off")), ("real without a passed test", dict(done=None)), ("real with a failed trade", dict(done=dict(DONE, trade="failed")))):
    v = Valley(seed=2, **options)
    moved = []
    v.until(18.5, each=lambda s: moved.extend(s.away()))
    check(f"{label}: nobody is moved, nothing is said", not moved and not v.says and bool(v.log_has("sets off")) == (label != "off"), (moved[:2], v.says))

# ---------------------------------------------------------------- the test in the game
v = Valley(mode="log", done=None)
v.module["startTest"]()
v.seconds(2)
check("the test says that it is running", v.module["testResult"]()[0] is None)
v.seconds(150, each=v.answer())
check("the test passes when you trade once, at the stall when one is close", v.module["testResult"]()[0] == "passed" and v.log_has("MARKET the merchant stands") and len(v.log_has("MERCHANTS TEST step")) == 5 and not v.away() and not v.notes(), v.log[-12:])
check("its results are kept", dict(v.stores["merchants_tests"]) == DONE, v.stores["merchants_tests"])
check("no errors in the log", not v.errors(), v.errors()[:3])
v = Valley(mode="test", done=None)
v.seconds(240)
check("nobody trades: failed, everybody at home", v.module["testResult"]()[0] == "failed: trade, nobody opened the trade window" and not v.away() and v.stores["merchants_tests"]["home"] == "passed", v.log[-5:])
v = Valley(mode="test", done=None)
v.seconds(240, each=v.answer(window=False))
check("only talking: the result says so", "you talked to them but no trade window" in (v.module["testResult"]()[0] or ""), v.log[-5:])
v = Valley(mode="test", done=None)
v.teleports = False
v.seconds(60)
check("moving doesn't work: failed at once", (v.module["testResult"]()[0] or "").startswith("failed: bring") and not v.away(), v.log[-5:])
v = Valley(mode="test", done=None)
v.player = [100.0, 100.0]
v.spot = (100.0, 100.0)
v.seconds(150, each=v.answer())
check("without a stall close by they walk up to you", v.module["testResult"]()[0] == "passed" and not v.log_has("MARKET the merchant stands"), v.log[-6:])
v = Valley(mode="test", done=None)
v.wakes = False
v.seconds(300, each=v.answer())
check("they never wake up: the walk fails, the trade is still tried", v.stores["merchants_tests"]["walk"] == "failed" and v.module["testResult"]()[0] == "passed" and not v.away(), v.log[-6:])
v = Valley(mode="test", done=None)
for npc in v.npcs.values():
    npc["Sleeping"] = True
v.seconds(30)
check("nobody has time: the result says so", v.module["testResult"]()[0] == "failed: find, no merchant has time", v.log[-3:])
v = Valley(mode="log", done=None)
v.module["startTest"]()
v.seconds(15)
v.module["stop"]()
check("stopping in the middle puts them back", v.module["testResult"]()[0] == "failed: stopped" and not v.away())
print(f"slowest tick {pretend_travel.longest[0] * 1000:.1f} ms in the pretend Lua, {time.time() - start:.0f} s in all")
check.done()
