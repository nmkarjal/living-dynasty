"""Starts main.lua with pretend modules: loading, keys, clock, riding away, a broken module. Run: python -I tools/test_main.py"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from mini_lua import LuaError, LuaTable, load  # noqa: E402

failures = 0


def check(name, ok, detail=""):
    global failures
    failures += not ok
    print(("ok    " if ok else "FAIL  ") + name + ("" if ok else f"   {detail}"))


calls, says, logs, loops, later, keys = [], [], [], {}, [], {}
question = {"open": False}
window = {"open": False}
player = {"name": None}
time = LuaTable(hour=8, exact=8.0, day=1, season=0)
settings = dict(clear_out=True, visitors=True, ui=True, neighbours=True, merchants=True, roads=True, furnishing=True, production=True, storage_upgrades=True, builders=True, needs=True, talk=True, hauler=True, economy=True, events=True)


def note(what):
    return lambda *a: calls.append(what) or []


def broken(*_):
    raise LuaError("boom")


def module(name, **functions):
    return LuaTable(name=name, worldLoaded=note(name + " loaded"), **functions)


core = LuaTable({"text": lambda k, d=None: [settings.get(k, d)], "try": lambda f, label=None: [(f() or [None])[0]]}, enabled=lambda k: [settings.get(k, False)], log=lambda t: logs.append(t) or [], say=lambda t: says.append(t) or [], mayRun=lambda: [True],
                every=lambda ms, label, fn: loops.update({label: fn}) or [], after=lambda ms, label, fn: later.append(fn) or [], key=lambda k, label, fn: keys.update({k: fn}) or [])
co_op = {"host": True, "players": 1}
world = LuaTable(isHost=lambda: [co_op["host"]], playerCount=lambda: [co_op["players"]], time=lambda: [LuaTable(time)], player=lambda: [LuaTable(GetFName=lambda self: [LuaTable(ToString=lambda s: [player["name"]])]) if player["name"] else None])
modules = {"core": core, "world": world, "savedata": module("Save data", tick=note("save tick"), newHour=note("save hour")),
           "spouse": module("Your spouse", talk=note("talk"), hint=lambda: ["Press F7 next to her."]), "production": module("Production Manager", tick=note("production tick"), toggle=note("toggle"), toggleLock=note("lock"), report=lambda extra=None: says.append(f"report + {extra}") or []),
           "clearout": module("Clearing out", key=lambda: [question["open"] and (calls.append("question") or True)], refuse=lambda: [question["open"] and (calls.append("no") or True)]),
           "ui": module("Window", answering=lambda fn: fn() or [], press=lambda n: [window["open"] and (calls.append(f"window {n}") or True)], toggle=note("window")),
           "needs": module("Needs page", toggle=note("needs")), "talk": module("Conversations"), "hauler": module("Hauler"), "roads": module("Roads"), "events": module("Events"), "economy": module("Economy"), "neighbours": module("Neighbours"), "merchants": module("Merchants"), "visitors": module("Visitors"), "furnishing": module("Homes"), "balance": module("Production balance", summary=lambda: ["balanced"]), "storage": module("Storage upgrades", upgrade=note("upgrade")),
           "builders": module("Builders", tick=broken, stop=note("builders stop"), togglePause=note("pause"), summary=lambda: ["2 at work"], newDay=note("builders day"))}
KEYS = LuaTable({f"F{i}": f"F{i}" for i in range(1, 13)})
load(os.path.join(ROOT, "mods", "LivingVillage", "Scripts", "main.lua"), modules, {"Key": KEYS})

check("never uses the game's own quick save and quick load keys", not {"F1", "F5", "F9"} & set(keys), list(keys))
for fn in keys.values():
    fn()
loops["tick"]()
check("main menu: keys and ticks do nothing", not calls and not says, (calls, says))
player["name"] = "Character_5"; loops["watchWorld"]()
loops["tick"]()
check("nothing runs while the world is still starting", not calls, calls)
later.pop()()
check("then every module hears about it, save data first", calls[0] == "Save data loaded" and len(calls) == 18, calls)
calls.clear()
for _ in range(7):
    loops["tick"]()
check("a module that keeps failing is stopped and cleans up", calls.count("builders stop") == 1 and any("Builders had problems" in s for s in says), says)
check("the others go on, also those without a tick", calls.count("production tick") == 7 and calls.count("save tick") == 7)
calls.clear(); loops["clock"](); time["hour"] = 9; loops["clock"](); loops["clock"]()
check("a new hour is told once", calls == ["save hour"], calls)
check("and the log says how much time each module takes", any(t.startswith("TIME in ms") for t in logs), logs)
player["name"] = None; loops["watchWorld"](); player["name"] = "Character_5"; loops["watchWorld"]()
check("the same character again is not a new save", not later)
player["name"] = "Character_4"; loops["watchWorld"]()
check("a new character is", len(later) == 1)
later.pop()(); calls.clear()
for key in ("F3", "F4", "F6", "F7", "F10"):
    keys[key]()
check("keys reach their module", calls == ["window", "pause", "lock", "talk", "upgrade"], calls)
calls.clear(); question["open"] = True; keys["F7"](); keys["F6"](); question["open"] = False
check("while your spouse has a question, F7 and F6 are the answer", calls == ["question", "no"], calls)
calls.clear(); window["open"] = True; keys["F7"](); keys["F6"](); window["open"] = False
check("an open window gets F7 and F6 first", calls == ["window 1", "window 2"], calls)
keys["F8"]()
check("F8 reports on the village and the builders", says[-1] == "report + 2 at work", says[-1])
calls.clear(); says.clear(); co_op.update(host=False, players=2)
player["name"] = "Character_7"; loops["watchWorld"](); later.pop()()
for fn in keys.values():
    fn()
loops["tick"](); loops["clock"]()
check("a guest in somebody else's village: nothing runs, and you are told once", not calls and len(says) == 1 and "only works for the host" in says[0], (calls, says))
says.clear(); co_op.update(host=True)
player["name"] = "Character_8"; loops["watchWorld"](); later.pop()()
check("the host with a friend: it runs, with a warning", "Save data loaded" in calls and any("several players" in s for s in says), (calls[:2], says))
says.clear(); co_op.update(host=None, players=1)
player["name"] = "Character_9"; loops["watchWorld"](); calls.clear(); later.pop()()
check("the game can't say who is the host: it runs as always", "Save data loaded" in calls and not any("host" in s for s in says), says)
sys.exit(failures > 0)
