"""Conversations with a pretend village, against the real files. Run: python -I tools/test_talk.py"""
import math
import os
import re
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = HERE
while not os.path.exists(os.path.join(ROOT, "tools", "mini_lua.py")):
    ROOT = os.path.dirname(ROOT)
sys.path.insert(0, os.path.join(ROOT, "tools"))
from mini_lua import STRINGS, LuaError, LuaTable, Return, Scope, ask, compile_lua, library, to_lua  # noqa: E402

STRINGS["lower"], STRINGS["upper"] = lambda s: [s.lower()], lambda s: [s.upper()]
STRINGS["byte"] = lambda s, i: [ord(s[i - 1]) % 256]
SCRIPTS = os.path.join(ROOT, "mods", "LivingVillage", "Scripts")
failures, start = 0, time.time()


def check(name, ok, detail=""):
    global failures
    failures += not ok
    print(("ok    " if ok else "FAIL  ") + name + ("" if ok else f"   {detail!a}"))


def load(name, have=None, extra=None):
    """Like mini_lua.load, but understands tabs and byte codes in texts, and a module that doesn't exist."""
    text = open(os.path.join(SCRIPTS, name + ".lua"), encoding="utf-8").read().replace("\\t", "\t").replace("\\r", "\r")
    text = re.sub(r"(?:\\\d{3})+", lambda m: bytes(int(n) for n in re.findall(r"\d{3}", m.group())).decode("utf-8"), text)

    def require(wanted):
        if wanted not in (have or {}):
            raise LuaError("module not found: " + wanted)
        return [have[wanted]]
    scope = library()
    scope.vars.update(extra or {})
    scope.vars["require"] = require
    scope.vars["type"] = (extra or {}).get("type") or (lambda v=None: ["nil" if v is None else "string" if isinstance(v, str) else "userdata" if isinstance(v, LuaTable) else "number"])
    try:
        compile_lua(text)(Scope(scope))
    except Return as result:
        return result.values[0]


PLAN = load("talk_plan")

# ================================================ the thinking
check("fully visible up to 8 m, gone at 14 m, like the game's own lines", [PLAN["opacity"](m)[0] for m in (2, 8, 11, 14, 30)] == [1, 1, 0.5, 0, 0])
pauses = [PLAN["pause"]("x" * n)[0] for n in (5, 40, 120)]
check("two to four seconds between lines", 2 <= min(pauses) and max(pauses) <= 4, pauses)
written = [PLAN["WRITTEN"][i] for i in range(1, PLAN["WRITTEN"].length() + 1)]
own_lines = {t[i] for t in written for i in range(1, t.length() + 1)}
check("hand-written: 40 or more, 3 or 4 lines each, all of them fit to show", len(written) >= 75 and all(3 <= t.length() <= 4 for t in written) and all(PLAN["isFine"](line)[0] for line in own_lines),
      [line for line in own_lines if not PLAN["isFine"](line)[0]])
check("curly quotes of the game become plain ones", PLAN["plain"]("I don\u2019t know\u2026")[0] == "I don't know...")


def someone(number, **more):
    values = dict(id=number, name=number, female=False, age=30.0, mood=20.0, partner="", mother="", father="", lacks={})
    values.update(more)
    return to_lua(values)


def bond(a, b, score=0, sore=False):
    return PLAN["bond"](a, b, score, sore)[0]


check("couples, parents, siblings, friends, rivals, neighbours", [bond(someone("A", partner="B"), someone("B")), bond(someone("A"), someone("B", mother="A")), bond(someone("A", father="C"), someone("B", father="C")),
      bond(someone("A"), someone("B"), 50), bond(someone("A"), someone("B"), -40), bond(someone("A"), someone("B"))] == ["couple", "family", "family", "friends", "rivals", "neighbours"])
check("after a quarrel even friends snipe", bond(someone("A"), someone("B"), 50, True) == "rivals")
firsts = [PLAN["firstScore"](someone(f"NPC_{i}"), someone(f"NPC_{i + 7}"))[0] for i in range(300)]
check("strangers: most are neutral, some like each other, some don't", 5 < sum(s <= -25 for s in firsts) < 90 and 5 < sum(s >= 35 for s in firsts) < 90, (sum(s <= -25 for s in firsts), sum(s >= 35 for s in firsts)))
scores, quarrels = {i: 0 for i in range(60)}, 0
for pair in scores:
    for number in range(60):
        one, other = someone(f"A{pair}"), someone(f"B{pair}")
        scores[pair], sore = PLAN["afterTalk"](scores[pair], bond(one, other, scores[pair]), one, other, PLAN["hash"](f"{pair}/{number}")[0])
        quarrels += bool(sore)
check("over time some become friends and some rivals, within limits",
      any(s >= 35 for s in scores.values()) and any(s <= -25 for s in scores.values()) and all(-60 <= s <= 100 for s in scores.values()) and quarrels > 10, (list(scores.values()), quarrels))


# ================================================ the module in a village
class Village:
    def __init__(self, people, hard=None):
        """people: {name: dict(at=(x, y) in metres, doing=None, "talk", "sit" or "asleep", ...)}. The player stands at 0, 0. slow in ticks."""
        self.people, self.player = {}, [0.0, 0.0]
        self.log, self.shown, self.sounds, self.save, self.saves = [], [], [], {}, []
        self.hour, self.day, self.season, self.tax, self.hard = 9, 1, 1, 100.0, hard
        self.now, self.most_looks, self.looks = 0, 0, 0
        self.buildings = [LuaTable(valid=True, id="Player_Well_1", name="Well", done=True)]
        for name, values in people.items():
            self.add(name, **values)
        self.boot()

    def add(self, name, at=(0, 0), doing=None, free=True, **about):
        person = someone("NPC_" + name, **about)
        person["name"] = name
        person["npc"] = LuaTable(valid=True, who=name)
        self.people[name] = dict(npc=person["npc"], at=list(at), doing=doing, free=free, person=person)

    def who(self, npc):
        return self.people[npc["who"]]

    # ------------------------------------------------ the pretend game
    def look(self, npc):
        self.looks += 1
        p = self.who(npc)
        return [LuaTable(isTalking=p["doing"] == "talk", isSitting=p["doing"] == "sit", isFree=p["free"] and p["doing"] != "asleep")]

    def add_line(self, npc, name, words):
        widget = LuaTable(valid=True, name=name, text=words, at=self.now, opacity=None)
        self.shown.append(widget)
        return [widget]

    def show(self, widget, opacity):
        widget["opacity"] = opacity
        return [widget["valid"]]

    def remove(self, widget):
        widget["valid"], widget["end"] = False, self.now
        return []

    def heard(self):
        sounds, self.sounds = self.sounds, []
        return [LuaTable(enumerate(sounds, 1))]

    def boot(self):
        def attempt(fn, label=None):
            try:
                return [(fn() or [None])[0]]
            except Exception as error:
                if label:
                    self.log.append(f"ERROR {label}: {error}")
                return [None]

        def metres(a, b):
            return [math.hypot(a["X"] - b["X"], a["Y"] - b["Y"])]

        def place(npc):
            return [LuaTable(X=self.who(npc)["at"][0], Y=self.who(npc)["at"][1], Z=0)]

        def villagers():
            return [LuaTable(enumerate([p["npc"] for p in self.people.values() if p["npc"]["valid"]], 1))]

        core = LuaTable({"enabled": lambda k: [False], "try": attempt, "log": lambda t: self.log.append(t) or [], "number": lambda k, d: [d], "isValid": lambda o: [isinstance(o, LuaTable) and o.get("valid") is True],
                         "village": lambda n: [self.save.setdefault(n, LuaTable())], "saveVillage": lambda n: self.saves.append(n) or []})
        world = LuaTable(time=lambda: [LuaTable(hour=self.hour, season=self.season, day=self.day)], villagers=villagers, place=place, metres=metres,
                         metersToPlayer=lambda n: [math.hypot(self.who(n)["at"][0] - self.player[0], self.who(n)["at"][1] - self.player[1])],
                         buildings=lambda: [LuaTable(enumerate(self.buildings, 1))], buildingId=lambda b: [b["id"]], buildingName=lambda b: [b["name"]])
        game = LuaTable(add=self.add_line, show=self.show, remove=self.remove, look=self.look, heard=self.heard, listen=lambda on: [], isWet=lambda: [False],
                        tax=lambda: [self.tax], id=lambda n: ["NPC_" + n["who"] if n["valid"] else None], person=lambda n: [LuaTable(self.who(n)["person"])],
                        nameAndAge=lambda n: [LuaTable(name=n["who"], age=self.who(n)["person"]["age"])], isFinished=lambda b: [b["done"]])
        have = {"core": core, "world": world, "talk_plan": PLAN, "talk_game": game}
        if self.hard is not None:
            have["hardtimes"] = LuaTable(needs=lambda: [to_lua(self.hard)])
        self.module = load("talk", have, {"os": LuaTable(time=lambda: [1000], clock=lambda: [0.0])})
        self.module["worldLoaded"]()

    def tick(self, seconds, each=None):
        for _ in range(round(seconds * 5)):
            self.now += 1
            if each:
                each()
            before = self.looks
            self.module["tick"]()
            self.most_looks = max(self.most_looks, self.looks - before)

    def until(self, count):
        """Runs until so many lines were said."""
        for _ in range(500):
            if len(self.shown) >= count:
                return
            self.tick(0.2)

    def next_hour(self, hours=1):
        self.hour += hours
        new_day = self.hour >= 24
        if new_day:
            self.hour, self.day = self.hour % 24, self.day + 1
        now = LuaTable(hour=self.hour, season=self.season, day=self.day)
        self.module["newHour"](now)
        if new_day:
            self.module["newDay"](now)

    def bark(self, name, words, key="King_08_M", source="NPCChatter_Situational", quest=False):
        self.sounds.append(LuaTable(npc=self.people[name]["npc"], source=source, key=key, isQuest=quest, text=words))

    def said(self):
        return [(w["name"], w["text"]) for w in self.shown]

    def talks(self):
        return [line for line in self.log if re.match(r"TALK \d", line)]

    def errors(self):
        return [line for line in self.log if "ERROR" in line]


def two(doing="sit"):
    return {"Lech": dict(at=(3, 0), doing=doing), "Radslawa": dict(at=(3.7, 0), doing=doing, female=True)}


def is_own(v):
    return bool(v.said()) and all(words in own_lines for _, words in v.said())


# ------------------------------------------------ silent talks and sitting
v = Village(two("talk"))
v.tick(40)
said = v.said()
check("a silent talk gets 3 or 4 hand-written lines, turn by turn", 3 <= len(said) <= 4 and is_own(v) and said[0][0] != said[1][0] and said[0][0] == said[2][0], said)
gaps = [(b["at"] - a["at"]) / 5 for a, b in zip(v.shown, v.shown[1:])]
check("2 to 4 seconds apart", gaps and all(1.9 <= g <= 4.1 for g in gaps), gaps)
stays = [(w["end"] - w["at"]) / 5 for w in v.shown if "end" in w]
check("every line goes away again after 5 to 10 seconds", len(stays) == len(said) and all(5 <= s <= 10.5 for s in stays), stays)
v.tick(200)
check("then they rest, and later they talk again", 6 <= len(v.said()) <= 25 and not v.errors(), (len(v.said()), v.errors()))
check("the log tells the whole conversation in one line", v.talks() and v.talks()[0].startswith("TALK 1 (talk") and " / " in v.talks()[0], v.log)
v = Village(two("sit"))
v.tick(40)
check("two who sit next to each other talk too", len(v.said()) >= 3 and is_own(v), v.said())
v = Village({"Lech": dict(at=(3, 0), doing="sit"), "Radslawa": dict(at=(6, 0), doing="sit"), "Kid": dict(at=(6.5, 0), doing="sit", age=8.0)})
v.tick(60)
check("not three metres apart, and not with small children", not v.said(), v.said())

# ------------------------------------------------ near and far
v = Village({"Lech": dict(at=(25, 0), doing="sit"), "Radslawa": dict(at=(25.7, 0), doing="sit")})
v.tick(40)
check("25 m away: nobody talks", not v.said(), v.said())
v.player = [20.0, 0.0]
v.tick(3)
check("you come closer: they start at once", len(v.said()) >= 1, v.said())
v.player = [14.0, 0.0]
v.tick(1)
check("at 11 m the line is half faded", 0.3 < v.shown[-1]["opacity"] < 0.6, v.shown[-1]["opacity"])
v.player = [-50.0, 0.0]
before = len(v.said())
v.tick(10)
check("you walk away: it ends without a goodbye", len(v.said()) <= before + 1 and is_own(v), v.said())
v = Village({"Lech": dict(at=(200, 0), doing="sit"), "Radslawa": dict(at=(200.7, 0), doing="sit")})
v.tick(40)
check("far away nothing is read or shown", not v.said() and not v.looks, v.looks)

# ------------------------------------------------ somebody leaves
v = Village(two("talk"))
v.until(2)
v.people["Radslawa"]["doing"], v.people["Radslawa"]["at"] = None, [6, 0]
v.tick(12)
check("somebody leaves: a short goodbye from them and nothing more", len(v.said()) == 3 and v.said()[2][0] == "Radslawa" and v.said()[2][1] not in own_lines, v.said())
check("the log says so", any("Radslawa left" in line for line in v.log), v.log)
v = Village(two("sit"))
v.until(2)
v.people["Lech"]["npc"]["valid"] = False
v.tick(20)
check("somebody disappears for good: it simply stops", len(v.said()) <= 3 and not v.errors(), (v.said(), v.errors()))
v = Village(two("sit"))
v.until(1)
v.people["Lech"]["free"] = False
v.tick(20)
check("you start talking to one of them: they stop at once", len(v.said()) <= 2, v.said())

# ------------------------------------------------ barks
crowd = {"Lech": dict(at=(3, 0)), "Radslawa": dict(at=(5, 0)), "Snowid": dict(at=(8.5, 0)), "Far": dict(at=(60, 0))}
kings = [[t[i] for i in range(1, t.length() + 1)] for t in written if t.get("on") == "King"]
v = Village(crowd)
v.tick(12)
check("people who only stand around don't start by themselves", not v.said())
v.bark("Lech", "I can\u2019t say a bad word about our king.")
v.tick(1)
check("the voiced line first gets its time", not v.said())
v.tick(25)
check("then the nearest one answers the bark, and the barker goes on", len(v.said()) >= 3 and v.said()[0][0] == "Radslawa" and v.said()[1][0] == "Lech", v.said())
first = [words for _, words in v.said()]
check("the answer fits what was said", first in kings, (first, kings))
v.tick(100)
v.bark("Lech", "I can\u2019t say a bad word about our king.")
v.tick(20)
second = [words for _, words in v.said()][len(first):]
check("the same bark the next time gets the other answer", second in kings and second != first, second)
cases = {"a line meant for you": dict(key="NoOccupation_02_MTM"), "a quest": dict(quest=True), "a reaction to you": dict(source="NPCChatter_ReactToPlayer"),
         "an unsuitable line": dict(key="Universal_11_F", source="NPCChatter_Generic")}
for name, options in cases.items():
    v = Village(crowd)
    v.tick(12)
    v.bark("Lech", "Hello there.", **options)
    v.tick(20)
    check("not answered: " + name, not v.said(), v.said())
v = Village({"Lech": dict(at=(3, 0)), "Radslawa": dict(at=(5, 0))})


def walking():
    v.people["Radslawa"]["at"][1] = -2 + v.now * 0.28 % 4


v.tick(12, walking)
v.bark("Lech", "Looks like rain.")
v.tick(10, walking)
check("somebody who walks past doesn't answer", not v.said(), v.said())

# ------------------------------------------------ pacing
v = Village({f"P{i}": dict(at=(1 + i % 8, i // 8), doing="sit") for i in range(40)})
for second in range(600):
    v.tick(1)
    if second % 8 == 0:
        v.bark(f"P{second % 40}", "Looks like rain.", key=f"Rain_0{second % 7}_M")
talks = v.talks()
check("in a crowd of 40 for ten minutes: not more than two talks a minute", 8 <= len(talks) <= 20, len(talks))
pairs = [tuple(sorted({part.split(":")[0].strip() for part in line.split(") ", 1)[-1].split(" / ")})) for line in talks]
check("and nearly always another pair", len(set(pairs)) >= len(pairs) * 0.7, pairs)
check("no errors in the crowd", not v.errors(), v.errors())
v = Village({f"P{i}": dict(at=(i % 20 * 10 - 100, i // 20 * 10 - 50), doing="sit" if i % 3 else None) for i in range(200)})
v.tick(30)
check("200 villagers: at most a dozen are looked at per tick", v.most_looks <= 12, v.most_looks)

# ------------------------------------------------ nothing said twice
v = Village(two("sit"))
for _ in range(45):
    v.tick(125)
heard = [line.split(") ", 1)[1] for line in v.talks()]
check("none is heard again soon", len(heard) >= 12 and all(heard[i] not in heard[max(0, i - 20):i] for i in range(len(heard))), len(heard))
v = Village(crowd)
v.tick(12)
v.bark("Lech", "Looks like rain.", key="Rain_01_M")
v.tick(20)
check("there is a fitting answer to common barks", len(v.said()) == 3 and any("roof" in t or "cabbages" in t for _, t in v.said()), v.said())
v.tick(100)
v.bark("Lech", "Cough.", key="Cough_01_M")
v.tick(20)
check("but not to every one", len(v.said()) == 3, v.said())


# ------------------------------------------------ the conversation fits the moment
def moment(season=1, hour=9, wet=False, kind="talk", bond_name="neighbours", flags=(), hungry=False, cold=False, opener=None):
    talk = dict(a=someone("A", name="A", lacks=dict(food=hungry, firewood=cold)), b=someone("B", name="B", lacks={}), kind=kind, time=dict(hour=hour, season=season, day=1), wet=wet,
                bond=bond_name, facts=[dict(flag=f) for f in flags])
    if opener:
        talk.update(opener=opener, openerKey=opener)
    return to_lua(talk)


def chosen(**situation):
    """Every hand-written conversation picked over 120 conversations, as positions."""
    found = set()
    for number in range(1, 121):
        result = PLAN["written"](moment(**situation), LuaTable(), number)
        if len(result) > 1:
            found.add(result[1])
    return found


def flag_of(position):
    return written[position - 1].get("flag")


plain_only = chosen()
check("an ordinary moment: only conversations that need nothing special", plain_only and all(flag_of(p) in (None, "neighbours", "summer") for p in plain_only), {flag_of(p) for p in plain_only})
tax = chosen(flags=("tax",))
check("when the king wants more tax they talk about it", any(flag_of(p) == "tax" for p in tax) and all(flag_of(p) in (None, "tax", "neighbours", "summer") for p in tax), {flag_of(p) for p in tax})
rough = chosen(season=3, hour=20, wet=True, kind="sit", bond_name="couple", flags=("firewood", "water"), hungry=True, cold=True)
check("winter evening, wet, sitting, a couple who are hungry and cold: only what fits", {"winter", "wet", "sit", "evening", "couple", "hungry", "cold", "firewood", "water"} >= {flag_of(p) for p in rough if flag_of(p)} and
      {"couple", "winter", "wet", "sit", "evening", "hungry", "cold", "firewood", "water"} & {flag_of(p) for p in rough if flag_of(p)}, {flag_of(p) for p in rough})
check("a bark gets a conversation about that bark only", all(written[p - 1].get("on") == "Rain" for p in chosen(opener="Rain_01_M")) and not chosen(opener="Cough_01_M"), chosen(opener="Rain_01_M"))
used = LuaTable({str(p): 1 for p in plain_only})
again = PLAN["written"](moment(), used, 5)
check("nothing said lately comes again", len(again) < 2 or again[1] not in plain_only, again)
check("it comes again after a while", PLAN["written"](moment(), used, 40)[1] in plain_only)

# ------------------------------------------------ what it is based on
v = Village({"Lech": dict(at=(3, 0), doing="sit", partner="NPC_Radslawa", job="Sewing", lacks=dict(food=True)), "Radslawa": dict(at=(3.7, 0), doing="sit", female=True, mood=-50.0)},
            hard=[dict(what="firewood", bad=2, why="", helps="")])
v.next_hour()
v.tick(5)
v.add("Bogna", at=(100, 0))
v.add("Baby", at=(100, 0), age=0.1)
v.buildings.append(LuaTable(valid=True, id="Player_Sewing_1", name="Sewing", done=True))
v.next_hour()
v.tick(10)
v.save["talk"]["tax"], v.tax = 100.0, 140.0
v.next_hour(20)
v.tick(250)
news = [line for line in v.log if "news" in line]
check("news: somebody new, a baby, a new building, higher tax", len(news) == 4 and "Bogna is new" in str(news) and "Baby" in str(news) and "Sewing" in str(news) and "tax" in str(news), news)
check("a couple and a village without firewood: they talked, with no error", v.talks() and "couple" in v.talks()[0] and not v.errors(), (v.talks(), v.errors()))
kept = v.save["talk"]
check("the relationship is kept in the save", any(k.startswith("rel/") for k in kept), list(kept))
check("and which conversations were heard", any(k.startswith("own/") for k in kept), list(kept))
check("everything in the save is text or a number on one line", all(isinstance(x, (str, int, float)) and "\t" not in f"{k}{x}" and "\n" not in f"{k}{x}" for k, x in kept.items()), kept)
v.people["Radslawa"]["npc"]["valid"] = False
v.next_hour()
v.tick(10)
v.next_hour(24)
check("who left the village is forgotten", not any("Radslawa" in k for k in kept if k.startswith("rel/")), list(kept))

# ------------------------------------------------ quarrels and making up
v = Village(two("sit"))
for _ in range(60):
    v.tick(125)
rels = [k for k in v.save["talk"] if k.startswith("rel/")]
check("a pair's score is kept and stays within limits", len(rels) == 1 and -60 <= v.save["talk"][rels[0]] <= 100, {k: v.save["talk"][k] for k in rels})
v = Village(two("sit"))
v.save["talk"]["sore/NPC_Lech+NPC_Radslawa"], v.save["talk"]["clock"] = 50, 10
v.module["worldLoaded"]()
v.tick(40)
check("after a quarrel they talk as rivals", v.talks() and "rivals" in v.talks()[0], v.talks())

# ------------------------------------------------ loading and switching off
v = Village(two("sit"))
v.until(2)
v.save["talk"] = LuaTable()
v.module["worldLoaded"]()
v.tick(8)
check("an older save is loaded in the middle of a talk: forgotten, no error", len(v.said()) == 2 and not v.errors(), (v.said(), v.errors()))
v.tick(25)
check("and it starts again from there", len(v.said()) > 2 and v.save["talk"]["number"] == 2, v.save["talk"].get("number"))
v = Village(two("sit"))
v.until(2)
v.module["stop"]()
check("switching off takes all lines away", not any(w["valid"] for w in v.shown))
check("F8 line", "conversations" in v.module["summary"]()[0] and "model" not in v.module["summary"]()[0], v.module["summary"]())

# ------------------------------------------------ an old save with records of the removed language model
v = Village(two("sit"))
v.save["talk"] = to_lua({"number": 7, "clock": 40, "lines": 12, "rel/NPC_Lech+NPC_Radslawa": 40, "own/3": 6, "topic/the weather": 5, "line/0": "An old line.", "line/11": "Another.",
                         "open/King_08_M": "Careful.", "news/38_1": "tax|The tax went up."})
v.saves.clear()
v.module["worldLoaded"]()
old = v.save["talk"]
check("old records of the model are forgotten, once", not [k for k in old if re.match(r"(topic|line|open)/", k)] and old.get("lines") is None and v.saves == ["talk"], (list(old), v.saves))
check("and what the conversations use is kept", old["number"] == 7 and old["own/3"] == 6 and old["rel/NPC_Lech+NPC_Radslawa"] == 40 and old["news/38_1"], list(old))
v.tick(40)
check("they go on without any error", len(v.said()) >= 3 and not v.errors() and old["own/3"] == 6, (v.said(), v.errors()))
saves = len(v.saves)
v.module["worldLoaded"]()
check("loading again saves nothing more", len(v.saves) == saves, v.saves)
v = Village(two("sit"))
v.save["talk"] = to_lua({"topic/x": "text", "open/": 3, "line/9": 4, "lines": "many", "news/xx_1": "tax", "news/3_1": "nonsense", "own/x": 1, "something": "else"})
v.module["worldLoaded"]()
v.tick(40)
check("odd records in an old save: forgotten or ignored, no error", not v.errors(), v.errors())
# ================================================ talk_game.lua with pretend game objects
def text(value):
    return LuaTable(ToString=lambda s: [value])


def thing(**values):
    return LuaTable(valid=True, **values)


def widget(**values):
    """A widget like the game's: collapsed when new, and it remembers what was set."""
    made = thing(visibility=1, **values)
    made.update(SetVisibility=lambda s, v: s.put("visibility", v) or [], GetVisibility=lambda s: [s["visibility"]], SetRenderOpacity=lambda s, o: s.put("opacity", o) or [],
                SetOpacity=lambda s, o: [], SetText=lambda s, t: s.put("text", t) or [], GetText=lambda s: [text(s["text"])], GetParent=lambda s: [box if s in children else None],
                RemoveFromParent=lambda s: children.remove(s) or [])
    return made


children, hooks, cleared = [], {}, []
box = thing(AddChildToVerticalBox=lambda s, child: children.append(child) or [])
pc = thing(UI_PlayerHUDReference=thing(ChattersVerticalBox=box))
found = {"/Script/UMG.Default__WidgetBlueprintLibrary": thing(Create=lambda s, a, what, b: [widget(txt_Chatter=widget(), txt_Name=widget())] if what == "line class" else [None]),
         "/Game/Blueprints/UI/HUD/UI_ChatterText.UI_ChatterText_C": "line class", "/Game/Blueprints/UI/HUD/UI_HUD.UI_HUD_C:AddChatter": thing(),
         "/Script/Engine.Default__KismetSystemLibrary": thing(K2_ClearTimer=lambda s, w, name: cleared.append(name) or [])}
attempt = LuaTable({"isValid": lambda o: [isinstance(o, LuaTable) and o.get("valid") is True], "log": lambda t: [], "nameOf": lambda o=None: [ask(o, "GetFName")]})


def careful(fn, label=None):
    try:
        return [(fn() or [None])[0]]
    except Exception:
        return [None]


attempt["try"], attempt["enabled"] = careful, lambda key=None: [False]
globals_ = {"type": lambda v: ["table" if isinstance(v, LuaTable) and v.get("isSpeech") else "userdata"], "StaticFindObject": lambda p: [found.get(p)], "FText": lambda t: [t], "FName": lambda t: [t], "RegisterHook": lambda p, fn: hooks.update({p: fn}) or []}
real = load("talk_game", {"core": attempt, "world": LuaTable(player=lambda: ["me", pc], buildingName=lambda b: [b["kind"]], buildingId=lambda b: ["id"]), "actors": LuaTable(canTake=lambda n: [True])}, globals_)


def villager(task=0, state=0, montage=None, work=None, building=None):
    board = thing(GetValueAsEnum=lambda s, key: [{"Task": task, "ResourceState": state}[key]])
    playing = thing(GetFName=lambda s: [text(montage)]) if montage else None
    return thing(ID=text("NPC_1"), Controller=thing(Blackboard=board), Mesh=thing(GetAnimInstance=lambda s: [thing(GetCurrentActiveMontage=lambda s: [playing])]), Building=building,
                 BP_CharacterStatsComponent=thing(Name=text("Lech"), sex=1, Age=20.0, CurrentMood=3.0, NoFood=True, NoWater=False, NoWood=False),
                 BP_RelationsComponent=thing(WorkPlaceReference=work, HouseReference=None, PartnerID=text("NPC_2"), MotherID=text(""), FatherID=text("")))


npc = villager()
line = real["add"](npc, "Lech", "Hello.")[0]
check("a line: in the game's own list, with name, text and villager", children == [line] and line["txt_Name"]["text"] == "Lech" and line["txt_Chatter"]["text"] == "Hello." and line["NPCReference"] is npc, children)
check("the game's own hiding timer is stopped", cleared == ["UpdateTextTranslucency"], cleared)
check("shown: visible, but it never catches the mouse", real["show"](line, 0.5) == [True] and line["visibility"] == 3 and line["txt_Chatter"]["visibility"] == 3 and line["opacity"] == 0.5, line["visibility"])
real["show"](line, 0)
check("too far away: it takes no room in the list", line["visibility"] == 1)
real["remove"](line)
check("removed: gone from the list, and that is noticed", not children and real["show"](line, 1) == [False])
real["listen"](True)
boxed = lambda v: LuaTable(get=lambda s: [v])  # noqa: E731
spoken = widget(txt_Chatter=widget(text="Looks like rain."))
said_now = (boxed(thing(Chatters=LuaTable({1: spoken}))), boxed(npc), boxed(text("NPCChatter_Situational")), boxed(text("Rain_01_M")), boxed(False))
bark_hook = hooks["/Game/Blueprints/UI/HUD/UI_HUD.UI_HUD_C:AddChatter"]
bark_hook(*said_now)
heard = real["heard"]()[0]
check("a bark of the game is noticed with speaker, ID and text", heard.length() == 1 and heard[1]["npc"] is npc and heard[1]["key"] == "Rain_01_M" and heard[1]["text"] == "Looks like rain." and real["heard"]()[0].length() == 0, heard)
for _ in range(50):
    bark_hook(*said_now)
check("the list of barks can't grow without end", real["heard"]()[0].length() == 10)
real["listen"](False)
bark_hook(*said_now)
check("switched off: the hook does nothing", real["heard"]()[0].length() == 0)
looks = [real["look"](villager(22, 4))[0], real["look"](villager(22, 2))[0], real["look"](villager(23, 5, "AM_Sit_Idle_9_NPC"))[0], real["look"](villager(3, 4, "AM_Cooking_FireBox_NPC"))[0]]
check("silent talks and sitting are told apart from walking and work", [(x["isTalking"], x["isSitting"]) for x in looks] == [(True, False), (False, False), (False, True), (False, False)], looks)
shop, home = thing(kind="Sewing"), thing(kind="House_1")
check("the workplace, also in the evening when Building is the house", [real["workplace"](x)[0] for x in (villager(work=shop, building=home), villager(building=shop), villager(building=home), villager())] == ["Sewing", "Sewing", None, None])
somebody = real["person"](villager(work=shop))[0]
check("a person with everything the talk is based on", (somebody["id"], somebody["name"], somebody["female"], somebody["partner"], somebody["job"], somebody["lacks"]["food"]) == ("NPC_1", "Lech", True, "NPC_2", "Sewing", True), somebody)
check("somebody who can't be read is left out", real["person"](thing())[0] is None)


lua_source = "".join(open(os.path.join(SCRIPTS, name + ".lua"), encoding="utf-8").read() for name in ("talk", "talk_plan", "talk_game"))
check("no way to run programs or text as code in the Lua files", not re.search(r"os\.execute|io\.popen|loadstring|\bload\(|dofile", lua_source))
check("nothing left of the language model", not re.search(r"talk_helper|talk_request|talk_answer|language model|Plan\.(about|scene|topic|request)|bondText|Game\.(ask|answer|helper)|io\.open", lua_source), re.findall(r"talk_helper|talk_request|talk_answer|language model|bondText|io\.open", lua_source))



check("finished within a minute", time.time() - start < 60, time.time() - start)
print("all good" if not failures else f"{failures} FAILED")
above = []
speeches = LuaTable(addSpeech=lambda npc, text: [None if npc is None else LuaTable(isSpeech=True, text=text)], showSpeech=lambda s, o: above.append((s["text"], o)) or [True], removeSpeech=lambda s: above.append("gone") or [])
windowed = load("talk_game", {"core": LuaTable(dict(attempt, enabled=lambda key=None: [key == "ui"])), "world": LuaTable(), "actors": LuaTable(), "ui": speeches}, globals_)
line = windowed["add"]("somebody", "Anna", "Cold today.")[0]
windowed["show"](line, .5); windowed["remove"](line)
check("with the window: talks stand above the head, not in the list", above == [("Cold today.", .5), "gone"], above)
sys.exit(failures > 0)
