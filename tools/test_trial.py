"""The trial session (trial.lua) with pretend modules. Run: python -I tools/test_trial.py"""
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


class Session:
    hour = 9

    def __init__(self, takes, kept=None, missing=()):
        self.takes, self.kept, self.missing = takes, kept if kept is not None else LuaTable(), missing
        self.boot()

    def boot(self):
        self.log, self.says, self.set, self.ran, self.at_once = [], [], {}, {}, 0
        self.core = LuaTable(store=lambda n: [self.kept], save=lambda n: [], log=lambda t: self.log.append(t) or [], say=lambda t, who=None, kind=None: self.says.append(t) or [], override=lambda k, v: self.set.update({k: v}) or [])
        self.core["try"] = self.attempt
        modules = {"core": self.core, "world": LuaTable(time=lambda: [LuaTable(hour=self.hour)])}
        for name, (seconds, result) in self.takes.items():
            if name not in self.missing:
                modules[name] = LuaTable(testResult=lambda n=name, s=seconds, r=result: [self.result(n, s, r)], **({"startTest": lambda n=name: self.ran.setdefault(n, 0) and [] or []} if name != "hardtimes" else {}))
        self.m = load(os.path.join(ROOT, "mods", "LivingVillage", "Scripts", "trial.lua"), modules)
        self.m["prepare"](); self.m["worldLoaded"]()

    def attempt(self, fn, label=None):
        try:
            return [(fn() or [None])[0]]
        except LuaError as error:
            self.core["log"](f"ERROR {label}: {error}")
            return [None]

    def result(self, name, seconds, result):
        if not self.core["mayTest"](name)[0]:
            raise AssertionError(name + " asked out of turn")
        self.ran[name] = self.ran.get(name, 0) + 1
        self.at_once = max(self.at_once, sum(bool(self.core["mayTest"](n)[0]) for n in self.takes))
        if result == "crash":
            raise LuaError("boom")
        return result if self.ran[name] >= seconds else None

    def run(self, seconds):
        for _ in range(seconds * 5):
            self.m["tick"]()
        return self


ALL = dict(events=(60, "passed"), neighbours=(20, "passed"), merchants=(40, "failed: did not arrive"), visitors=(20, "passed"), roads=(20, "passed"), furnishing=(30, "passed"), hardtimes=(50, "passed"))
s = Session(ALL)
check("homes and hard times are set to test, the others to real", s.set["events_mode"] == "real" and s.set["furnishing_mode"] == "test" and s.set["hard_times_effects"] == "test" and s.set["hauler_mode"] == s.set["economy_mode"] == s.set["merchants_mode"] == "real", s.set)
check("you are told first that this is only a copy", "copy of your village" in s.says[0])
s.run(30)
check("fire comes first, the others wait", s.core["mayTest"]("events")[0] and not s.core["mayTest"]("hardtimes")[0] and list(s.ran) == ["events"], s.ran)
s.run(300)
check("all of them one after the other, never two at once", list(s.ran) == list(ALL) and s.at_once == 1, s.ran)
check("the results are kept", s.kept["merchants"] == "failed: did not arrive" and s.kept["hardtimes"] == "passed", dict(s.kept))
check("then you are asked to play one day", any("play until" in t for t in s.says), s.says)
check("no test may run any more", not any(s.core["mayTest"](n)[0] for n in ALL))
s.core["log"]("ERROR GOODS 3 Log could be put nowhere"); s.core["log"]("HAUL fine")
for _ in range(24):
    s.m["newHour"]()
s.run(3)
check("after a day it is finished, with the errors counted", s.kept["done"] == "1" and s.kept["errors"] == 1 and "GOODS" in s.kept["error1"] and "finished" in s.says[-1], (s.says[-1], dict(s.kept)))
said = len(s.says); s.run(30)
check("and it says so only once", len(s.says) == said)
s = Session(ALL).run(90); kept = s.kept; before = s.ran["events"]
s = Session(ALL, kept)
s.run(30)
check("saved and loaded in the middle: what is done is not done again", "events" not in s.ran, (s.ran, dict(kept)))
s = Session(dict(ALL, events=(10**6, "passed"))).run(26 * 60)
check("a test that never ends: the next one starts after 25 minutes", "no result" in s.kept["events"] and "neighbours" in s.ran, dict(s.kept))
s = Session(ALL, missing=("neighbours",)).run(100)
check("a module without a test is skipped", "no test" in s.kept["neighbours"] and "merchants" in s.ran, dict(s.kept))
s = Session(dict(ALL, events=(5, "crash"))).run(20)
check("a test that breaks is written down as an error", s.kept["errors"] >= 1 and s.kept["errors"] < 40, dict(s.kept))
s = Session(ALL); s.hour = 7; s.run(200)
check("before work starts: the others go first", "events" not in s.ran and "merchants" in s.kept and "hardtimes" in s.kept and not any("play until" in t for t in s.says), (s.ran, s.says[-1]))
s.hour = 8; s.run(70)
check("the fire test follows when the builders work, then comes the day of watching", s.kept["events"] == "passed" and any("play until" in t for t in s.says), dict(s.kept))
s = Session(ALL, LuaTable(furnishing="failed: save not tried", hardtimes="passed"))
check("the session after the test: homes and hard times are real too", s.set["furnishing_mode"] == "real" and s.set["hard_times_effects"] == "real", s.set)
s = Session(ALL, LuaTable(events="failed: builder (no builder with enough working hours left today)", merchants="passed"))
s.run(70)
check("no builder was at work the last time: that test gets another try, the others don't", s.kept["events"] == "passed" and "merchants" not in s.ran, dict(s.kept))
sys.exit(failures > 0)
