"""Asking the spouse, the gift, taking over, loading, losing them. Run: python -I tools/test_spouse.py"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from mini_lua import LuaError, LuaTable, load, to_lua  # noqa: E402

SCRIPTS = os.path.join(ROOT, "mods", "LivingVillage", "Scripts")
failures = 0
FAVOURS = ["Could you take this money to the Castellan to pay our taxes?", "We have a debt to pay. Would you take this money to the Castellan?", "Could you inform the Herald?", "Actually, never mind..."]
MAIN = ["Let me take a closer look at you.", "I have a favour to ask of you.", "How's our little kingdom doing?", "[Romance]", "Be well, my love."]
ASK, BACK = "Would you run our workplaces for me?", "I would like to run the workplaces myself again."
LIKES = dict(FangNecklace=30, LeatherBracelet=28, GoldenRing=24, Flute=5, Perfume=-10)


def check(name, ok, detail=""):
    global failures
    failures += not ok
    print(("ok    " if ok else "FAIL  ") + name + ("" if ok else f"   {detail}"))


class Life:
    def __init__(self, married=True, affection=100, on=False, bag=None, likes=LIKES, who="NPC_1", saved=None):
        self.wife = dict(npc="wife", id=who, name="Radslawa", affection=affection, personality=2, isWoman=True, hasGift=False) if married else None
        self.bag, self.likes, self.metres, self.on, self.speaker = dict(bag or {}), likes, 2, on, None
        self.says, self.log, self.starts, self.stops, self.takes, self.talking, self.choices = [], [], 0, 0, True, False, []
        self.saved = saved if saved is not None else LuaTable()
        self.room, self.agreed = None, 0
        self.pick, self.window, self.need, self.screen, self.click, self.drawable = None, None, None, [], False, True
        self.production = LuaTable(isOn=lambda: [self.on], start=self.start, stop=self.stop)
        core = {"say": lambda t, who=None: self.says.append((who, t)) or [], "log": lambda t: self.log.append(t) or [], "village": lambda n: [self.saved], "saveVillage": lambda n: [],
                "isValid": lambda o: [o is not None]}
        game = {"spouse": lambda: [to_lua(self.wife) if self.wife else None], "gifts": lambda s: [to_lua([dict(item=i, points=p) for i, p in self.likes.items()])],
                "carried": lambda i: [self.bag.get(i, 0)], "handOver": self.hand_over, "listen": lambda: [], "picked": self.take_pick, "answer": self.answer, "onScreen": lambda: [to_lua(self.screen)], "addChoice": self.add_choice, "clicked": self.take_click, "isTalking": lambda n: [self.talking], "choices": lambda: [to_lua(self.choices)]}
        plan = load(os.path.join(SCRIPTS, "spouse_plan.lua"))
        self.m = load(os.path.join(SCRIPTS, "spouse.lua"), {"core": LuaTable(core), "world": LuaTable(metersToPlayer=lambda n: [self.metres]), "production": self.production,
                                                            "spouse_plan": plan, "spouse_game": LuaTable(game), "clearout": LuaTable(choice=lambda: [self.room], agree=self.agree), "needs": LuaTable(first=lambda: [to_lua(self.need) if self.need else None])})
        self.m["worldLoaded"]()

    def agree(self):
        self.room, self.agreed = None, self.agreed + 1
        return ["Good. 154 stones went out."]

    def start(self, who=None):
        self.on, self.speaker, self.starts = True, who, self.starts + 1
        return []

    def stop(self):
        self.on, self.speaker, self.stops = False, None, self.stops + 1
        return [3]

    def hand_over(self, item):
        if not self.takes:
            return [False]
        self.bag[item] -= 1
        return [True]

    def take_pick(self):
        choice, self.pick = self.pick, None
        return [to_lua(choice) if choice else None]

    def answer(self, text):
        if self.window is None:
            return [False]
        self.window = text
        return [True]

    def add_choice(self, text):
        if self.drawable:
            self.screen.insert(len(self.screen) - 1, text)
        return [self.drawable]

    def take_click(self):
        was, self.click = self.click, False
        return [was]

    def favour(self):
        """I have a favour to ask of you: the game's menu opens, ours gets added."""
        self.ask_with_e("I have a favour to ask of you.")
        self.screen, self.window = list(FAVOURS), "What is it?"
        self.seconds(1)
        return self.screen

    def click_ours(self):
        """For the game our choice is a copy of "never mind": it goes back to the first menu."""
        self.click, self.pick = True, dict(id=340, text="Actually, never mind...")
        self.m["tick"]()
        self.screen, self.window = list(MAIN), "Very well."
        self.seconds(1)
        return self.window

    def ask_with_e(self, text="How's our little kingdom doing?"):
        """Opens the dialogue, picks a choice, and returns what stands there as her answer."""
        self.talking, self.window, self.pick = True, "Hey, mister husband man!", dict(id=3, text=text)
        self.m["tick"]()
        self.window = "the game's own answer"  # the game writes its own a moment later
        self.m["tick"]()
        return self.window

    def talk(self):
        self.m["talk"]()
        return self.says[-1]

    def seconds(self, count):
        for _ in range(count * 5):
            self.m["tick"]()


v = Life(married=False, on=True)
check("not married: nobody manages, and your own settings are back", not v.on and v.stops == 1)
check("and F7 tells you so", "Once you are married" in v.talk()[1], v.says)
check("no advice either", v.m["adviser"]()[0] is None)

v = Life(on=True)
check("married, but never asked: nobody manages yet", not v.on)
check("but she gives advice", v.m["adviser"]()[0] == "Radslawa" and "Ask Radslawa for a favour" in v.m["hint"]()[0])
v.metres = 30
check("too far away: you are told to go to her", v.talk() == (None, "Stand next to Radslawa to talk about the workplaces."), v.says)
v.metres = 2
who, text = v.talk()
check("she asks for one of the two best gifts", who == "Radslawa" and ("a fang necklace" in text or "a leather bracelet" in text) and not v.on, text)
print("      she says:", text)
first = v.saved["wish"]
check("with empty hands she reminds you of the same gift", v.talk()[0] == "Radslawa" and v.saved["wish"] == first and not v.on, v.says[-1])
v.bag["Perfume"] = 1
check("a wrong gift is not taken", first.lower()[:4] in v.talk()[1].lower() and v.bag["Perfume"] == 1 and not v.on, v.says[-1])
print("      she says:", v.says[-1][1])
v.bag[first] = 1
text = v.talk()[1]
check("the right one: she takes it and takes over", v.on and v.bag[first] == 0 and v.speaker == "Radslawa" and v.saved["state"] == "manages", (v.on, v.bag, text))
print("      she says:", text)
v.talk()
check("F7 later: she stops, your settings are back", not v.on and v.saved["state"] == "paused")
v.talk()
check("and starts again without a second gift", v.on and v.saved["state"] == "manages", v.says[-1])

v = Life(bag=dict(LeatherBracelet=1, GoldenRing=1)); v.talk(); wish = v.saved["wish"]; v.bag.pop(wish, None); v.talk()
check("a gift she likes nearly as much is fine too", v.on and sum(v.bag.values()) < 2, v.bag)
v = Life(affection=20)
v.talk()
check("she doesn't feel loved: no deal yet", "state" not in v.saved and not v.on, v.says)
print("      she says:", v.says[-1][1])

v = Life(); v.talk(); wish = v.saved["wish"]; v.bag[wish] = 1
v.seconds(2); v.bag[wish] = 0; v.wife["hasGift"] = True; v.seconds(2)
check("given in the game's own window: that counts as well", v.on and v.saved["state"] == "manages", (v.says, v.log))
v = Life(bag=dict(Flute=1)); v.talk(); v.seconds(2); v.bag["Flute"] = 0; v.wife["hasGift"] = True; v.seconds(2)
check("a wrong one given there: she is kind, but that's not it", not v.on and len(v.says) == 2, v.says)
v = Life(); v.talk(); v.wife["hasGift"] = True; v.seconds(3)
check("a gift from before she was asked doesn't count", not v.on)

done = Life(); done.talk(); done.bag[done.saved["wish"]] = 1; done.talk()
v = Life(saved=done.saved)
check("loading the save: she still manages", v.on and v.speaker == "Radslawa")
v = Life(saved=done.saved, on=True)
check("already running: not started twice, but in her name", v.starts == 0 and v.production["speaker"] == "Radslawa")
v.wife, wife = None, v.wife; v.m["newHour"]()
check("one failed reading: nobody is dismissed", v.on)
v.m["newHour"]()
check("she is gone: nobody manages, you are told", not v.on and "Nobody runs the workplaces" in v.says[-1][1] and "state" not in v.saved, v.says)
done = Life(); done.talk(); done.bag[done.saved["wish"]] = 1; done.talk()
v = Life(saved=done.saved, who="NPC_2", on=True)
check("you play on with somebody else: they have to be asked", not v.on and "state" not in v.saved)

v = Life()
WITH, BACKWARDS = FAVOURS[:-1] + [ASK, FAVOURS[-1]], FAVOURS[:-1] + [BACK, FAVOURS[-1]]
check("the favour menu gets one more choice, right above never mind", v.favour() == WITH, v.screen)
v.seconds(5)
check("only once", v.screen == WITH, v.screen)
check("she still says the game's line until you pick it", v.window == "What is it?")
text = v.click_ours()
check("you pick it: she says what she would like, in the window", "necklace" in text or "bracelet" in text, text)
check("and names something else that is fine too", "would make me happy too." in text, text)
check("the real never mind is not our choice", v.favour() and v.ask_with_e("Actually, never mind...") == "the game's own answer")
check("no extra message on the screen", not v.says and v.saved["state"] == "asked", v.says)
print("      she says:", text)
v.screen = list(MAIN); v.seconds(2)
check("back in the first menu nothing is added", v.screen == MAIN, v.screen)
wish = v.saved["wish"]; v.bag[wish] = 1; v.ask_with_e("[Romance]"); v.seconds(2)
v.ask_with_e("I got you a little something."); v.bag[wish] = 0; v.wife["hasGift"] = True; v.seconds(2)
check("the gift through [Romance]: she takes over and says so", v.on and v.saved["state"] == "manages" and ("workplaces to me" in v.window or "care of the rest" in v.window), v.window)
check("now the favour is to get them back", v.favour() == BACKWARDS, v.screen)
v.click_ours()
check("you pick that: your own settings are back", not v.on and v.saved["state"] == "paused")
check("and later she can be asked again", v.favour()[-2] == ASK and v.click_ours() and v.on)

v = Life(); v.wife["hasGift"] = True; v.favour(); v.click_ours(); v.bag["LeatherBracelet"] = 1; v.bag["FangNecklace"] = 1; v.seconds(2)
check("already a gift this season: the game says no, but she takes the one she asked for", v.ask_with_e("I got you a little something.") and v.on and sum(v.bag.values()) == 1, (v.window, v.bag, v.log[-4:]))
v = Life(); v.favour(); v.click_ours(); v.bag["FangNecklace"] = 1; v.seconds(2); v.ask_with_e("I got you a little something.")
check("no gift yet this season: the game's own window is left to do it", not v.on and v.bag["FangNecklace"] == 1)
v = Life(); v.drawable = False; v.favour()
check("the choice can't be drawn: she brings it up herself", "necklace" in v.window or "bracelet" in v.window, v.window)
v.ask_with_e("Actually, never mind..."); says = v.window; v.favour()
check("but not again and again", v.window == "What is it?", v.window)

v = Life(); v.need = dict(what="Planks", why="228 more are needed for what you want to build.", helps="Switch them on in a Woodshed.")
text = v.ask_with_e()
check("the kingdom question: what the village needs, nothing about a deal", text == "Planks: 228 more are needed for what you want to build. Switch them on in a Woodshed." and "state" not in v.saved, text)
check("another choice is left alone", v.ask_with_e("Be well, my love.") == "the game's own answer")
v.need = None
check("nothing missing: she says so", "all we need" in v.ask_with_e())
v.talking = False; v.seconds(1); v.window = "somebody else is talking"; v.seconds(2)
check("the window closes: her text does not follow you around", v.window == "somebody else is talking")

v = Life(likes={})
v.talk()
check("the gift table can't be read: no job that nobody can ever give", v.on and any("no gift found" in x for x in v.log))
v = Life(); v.talk(); v.bag[v.saved["wish"]] = 1; v.takes = False; v.talk()
check("the gift can't be taken: she takes over anyway, with a note in the log", v.on and any("could not be taken" in x for x in v.log))
v = Life(); v.talking, v.choices = True, ["3: How are you?", "7: Goodbye"]; v.seconds(5)
check("her dialogue choices are written down once", sum("SPOUSE choices: 3: How are you? | 7: Goodbye" in x for x in v.log) == 1, v.log)
wishes = {Life(who=f"NPC_{i}").m["talk"]() and 0 or i for i in range(3)}
different = set()
for i in range(30):
    v = Life(who=f"NPC_G_F{i}"); v.talk(); different.add(v.saved["wish"])
check("different people want different things", different == {"FangNecklace", "LeatherBracelet"}, different)

# ------------------------------------------------ a full storage
v = Life(on=True, saved=LuaTable(who="NPC_1", state="manages")); v.room = "Make room in the storage, then."
check("she has a question about the storage: the favour menu has the answer", v.favour()[-2] == v.room, v.screen)
check("picking it makes room, and she goes on managing", "154 stones" in v.click_ours() and v.agreed == 1 and v.on and v.stops == 0, (v.window, v.agreed, v.stops))
check("the next time it is the usual choice again", v.favour() == BACKWARDS, v.screen)
check("and that one still gives the workplaces back to you", v.click_ours() and not v.on and v.agreed == 1)
v = Life(); v.room = "Make room in the storage, then."
check("somebody who doesn't manage is asked the usual thing", v.favour() == WITH, v.screen)

# ------------------------------------------------ spouse_game.lua with pretend widgets
class Widget(LuaTable):
    __hash__ = object.__hash__

    def __eq__(self, other):
        return self is other


def text_block(value):
    block = Widget(value=value)
    block.update(GetText=lambda s: [LuaTable(ToString=lambda t: [s["value"]])], SetText=lambda s, t: s.update(value=t) or [])
    return block


def reply(name, number, words, node):
    return Widget(cls="UI_Reply_C", GetFName=lambda s: [LuaTable(ToString=lambda t: [name])], TextBlock=text_block(words), Number=text_block(number), ReplyNode=node, NumberOfDialogueOption=int(number or 0))


node = LuaTable(ID=340, Text="shared with the game")
children = [reply("R1", "1", FAVOURS[0], LuaTable(ID=332)), reply("R2", "2", FAVOURS[1], LuaTable(ID=338)), reply("R3", "3", FAVOURS[2], LuaTable(ID=347)), reply("R4", "4", FAVOURS[3], node)]
box = Widget(GetChildrenCount=lambda s: [len(children)], GetChildAt=lambda s, i: [children[i]], RemoveChild=lambda s, w: children.remove(w) or [], AddChildToVerticalBox=lambda s, w: children.append(w) or [])
window = Widget(PlayerResponseVerticalBox=box, HighlightSelectedReply=lambda s: [], NPCText=text_block(""), CurrentPlayerNode=LuaTable(ID=340, Text=LuaTable(ToString=lambda s: ["Actually, never mind..."])))
hooks, logs = {}, []


def attempt(fn, label=None):
    try:
        return [(fn() or [None])[0]]
    except LuaError as error:
        logs.append(f"{label}: {error}")
        return [None]


core = LuaTable({"try": attempt, "isValid": lambda o: [o is not None], "className": lambda o: [o["cls"]], "log": lambda t: logs.append(t) or []})
found = LuaTable(Create=lambda s, a, b, c: [reply("OURS", "", "", None)])
G = load(os.path.join(SCRIPTS, "spouse_game.lua"), {"core": core, "world": LuaTable(player=lambda: ["you", "controller"]), "goods": LuaTable()},
         {"StaticFindObject": lambda path: [found], "FText": lambda t: [t], "RegisterHook": lambda path, fn: hooks.update({path.split(":")[-1].split("__")[0]: fn}) or []})
G["listen"](); G["listen"]()
check("three hooks: the pick, the mouse, the keys", set(hooks) == {"PlayPlayerReply", "BndEvt", "SimulateClick"}, hooks.keys())
param = lambda o: LuaTable(get=lambda s: [o])  # noqa: E731
hooks["PlayPlayerReply"](param(window))
check("the pick is read", G["picked"]()[0]["id"] == 340 and G["picked"]()[0] is None)
check("the choice can be added", G["addChoice"](ASK)[0] is True, logs)
check("it is number 4, and never mind moved to 5", [(c["Number"]["value"], c["TextBlock"]["value"]) for c in children][3:] == [("4", ASK), ("5", FAVOURS[3])], [(c["Number"]["value"], c["TextBlock"]["value"]) for c in children])
check("it belongs to the window and does what never mind does", children[3]["OwnerWidget"] is window and children[3]["ReplyNode"]["ID"] == 340)
check("the shared text is untouched", node["Text"] == "shared with the game")
hooks["BndEvt"](param(children[4]))
check("a click on never mind is not ours", G["clicked"]()[0] is False)
hooks["SimulateClick"](param(children[3]))
check("key 4 on ours is, once", G["clicked"]()[0] is True and G["clicked"]()[0] is False)
check("the texts on the screen can be read", list(G["onScreen"]()[0].values())[3:] == [ASK, FAVOURS[3]])
sys.exit(failures > 0)
