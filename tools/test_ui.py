"""Tests for ui.lua with pretend widgets. Run: python -I tools/test_ui.py
Touching a widget that the game has cleared away crashes the real game, so here it makes the test fail."""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from mini_lua import LuaError, LuaTable, load, to_lua  # noqa: E402

failures, crashes = 0, []


def check(name, ok, detail=""):
    global failures
    failures += not ok
    print(("ok    " if ok else "FAIL  ") + name + ("" if ok else f"   {detail}"))


class Thing(LuaTable):
    """A game object. Dead ones remember every touch."""
    count = 0

    def __init__(self, kind, **fields):
        super().__init__(fields)
        Thing.count += 1
        self.kind, self.title, self.alive, self.parent, self.children, self.calls = kind, f"{kind}_{Thing.count}", True, None, [], []

    def __hash__(self):
        return id(self)

    def __eq__(self, other):
        return self is other

    def get(self, key, default=None):
        if not self.alive:
            crashes.append(f"{self.title}.{key}")
        if key in self:
            return self[key]
        method = getattr(self, "do_" + str(key), None)
        if method:
            return lambda _self, *a: (lambda r: r if isinstance(r, list) else [] if r is None else [r])(method(*a))
        if isinstance(key, str) and re.match(r"(Set|Add|K2_|Clear|Make)", key):
            return lambda _self, *a: self.calls.append((key, a)) or []
        return None

    def add(self, child):
        if child.parent is not None:
            child.parent.children.remove(child)
        child.parent = self
        self.children.append(child)
        return Thing("Slot")

    do_AddChild = do_AddChildToVerticalBox = do_AddChildToCanvas = do_SetContent = add

    def do_GetParent(self): return [self.parent]
    def do_IsVisible(self): return [True]
    def do_IsInViewport(self): return [bool(dict.get(self, "inViewport"))]
    def do_AddToViewport(self, _layer): self["inViewport"] = True
    def do_GetText(self): return LuaTable(ToString=lambda s: [dict.get(self, "shows", "")])
    def do_SetText(self, text): self["shows"] = text
    def do_SetRenderScale(self, scale): self["scale"] = scale["X"]
    def do_SetVisibility(self, v): self["visibility"] = v
    def do_SetRenderOpacity(self, v): self["opacity"] = v
    def do_IsWidgetVisible(self): return [True]

    def do_ClearChildren(self):
        for c in self.children:
            c.parent = None
        self.children = []

    def do_RemoveFromParent(self):
        self["inViewport"] = False
        if self.parent is not None:
            self.parent.children.remove(self)
            self.parent = None

    def all(self):
        for c in self.children:
            yield c
            yield from c.all()


class Game:
    def __init__(self, broken=()):
        self.broken, self.log, self.old, self.hooks, self.later, self.metres = set(broken), [], [], {}, [], 5
        self.tracker_list = Thing("VerticalBox")
        quests = Thing("VerticalBox"); self.tracker_list.add(quests)
        self.tracker = Thing("UI_QuestTracker_C", QuestVerticalBox=quests, txt_QuestName=Thing("TextBlock", Font="font", ColorAndOpacity="white"))
        self.lines = LuaTable()
        self.hud = Thing("UI_HUD_C", UI_QuestTracker=self.tracker, Chatters=self.lines)
        self.pc = Thing("PC_Player_C", UI_PlayerHUDReference=self.hud, bShowMouseCursor=False, InputMode=0, IsGameMenuActive=False)
        self.roots, self.parts, self.modes, self.here = [], [], [], True
        core = LuaTable({"isValid": lambda o=None: [isinstance(o, Thing) and o.alive], "fullName": lambda o=None: [o.title if isinstance(o, Thing) and o.alive else ""],
                         "log": lambda t: self.log.append(t) or [], "say": self.old_say, "try": self.attempt, "after": lambda ms, label, fn: self.later.append(fn) or []})
        self.old_function = core["say"]
        world = LuaTable(player=lambda: [Thing("pawn"), self.pc] if self.here else [None, None], metersToPlayer=lambda npc: [self.metres])
        kinds = {str: "string", bool: "boolean", int: "number", float: "number", type(None): "nil"}
        extra = {"type": lambda v=None: ["function" if callable(v) and not isinstance(v, Thing) else kinds.get(type(v), "userdata" if isinstance(v, Thing) else "table")], "StaticFindObject": self.find, "LoadAsset": lambda p: [], "FText": lambda t: [t], "FName": lambda t: [t],
                 "StaticConstructObject": self.construct, "RegisterHook": lambda path, fn: self.hooks.setdefault(path, []).append(fn) or []}
        self.core = core
        self.ui = load(os.path.join(ROOT, "mods", "LivingVillage", "Scripts", "ui.lua"), {"core": core, "world": world}, extra)
        self.ui["worldLoaded"]()

    def old_say(self, text, title=None):
        self.old.append(text)
        return []

    def attempt(self, fn, label=None):
        try:
            return [(fn() or [None])[0]]
        except (LuaError, TypeError, AttributeError) as error:
            if label:
                self.log.append(f"ERROR {label}: {error}")
            return [None]

    def find(self, path):
        if any(b in path for b in self.broken):
            return [None]
        if "WidgetBlueprintLibrary" in path:
            return [Thing("Library", Create=self.create, SetInputMode_GameAndUIEx=lambda s, pc, w, lock, hide: self.modes.append("both") or [],
                          SetInputMode_GameOnly=lambda s, pc: self.modes.append("game") or [])]
        return [Thing("class " + path.split(".")[-1], path=path)]

    def construct(self, cls, outer):
        assert isinstance(outer, Thing) and outer.alive, "a part needs a living parent"
        return [Thing(cls["path"].split(".")[-1])]

    def create(self, _self, context, cls, owner):
        kind = cls["path"].split(".")[-1]
        text = lambda: Thing("TextBlock", Font="font", ColorAndOpacity="white")  # noqa: E731
        w = Thing(kind)
        if kind == "UI_Tooltip_C":
            canvas = Thing("CanvasPanel"); canvas.add(Thing("Border"))
            w["WidgetTree"] = LuaTable(RootWidget=canvas); self.roots.append(w)
        elif kind == "UI_ChatterText_C":
            w.update(txt_Name=text(), txt_Chatter=text())
        elif kind == "UI_MenuButton_C":
            w["TextField"] = text()
        elif kind == "UI_QuestTracker_C":
            w.update(txt_QuestName=text(), ChapterVerticalBox=Thing("VerticalBox"), QuestVerticalBox=Thing("VerticalBox"))
        return [w]

    def npc(self):
        n = Thing("BP_NPC_C")

        def add_part(_self, cls, manual, where, deferred):
            part = Thing("WidgetComponent", height=where["Translation"]["Z"])
            part["SetWidget"] = lambda s, w: part.__setitem__("widget", w) or []
            part["K2_DestroyComponent"] = lambda s, owner: self.parts.remove(part) or setattr(part, "alive", False) or []
            self.parts.append(part)
            return [part]
        n["AddComponentByClass"] = add_part
        n["K2_GetRootComponent"] = lambda s: [Thing("Capsule")]
        return n

    def tick(self, count=1):
        for _ in range(count):
            self.ui["tick"]()
        return self

    def news(self):
        return [dict.get(c, "shows").replace("\n", " ") for c in self.tracker_list.children if c.kind == "TextBlock"]

    def entry(self):
        return [dict.get(c["txt_QuestName"], "shows") for c in self.tracker_list.children if c.kind == "UI_QuestTracker_C"]

    def window(self):
        return [r for r in self.roots if dict.get(r, "inViewport")]

    def shown(self):
        root = self.window()[0]["WidgetTree"]["RootWidget"]
        return [dict.get(c, "shows") if c.kind == "TextBlock" else dict.get(c["TextField"], "shows") for c in root.all() if c.kind in ("TextBlock", "UI_MenuButton_C")]

    def click(self, text):
        root = self.window()[0]["WidgetTree"]["RootWidget"]
        button = next(c for c in root.all() if c.kind == "UI_MenuButton_C" and text in dict.get(c["TextField"], "shows"))
        for fn in self.hooks[next(iter(self.hooks))]:
            fn(LuaTable(get=lambda s: [button]))

    def ask(self, name="clearout", **more):
        self.answers = []
        self.ui["ask"](self.question(name, more))
        return self

    def question(self, name, more):
        q = to_lua(dict(dict(id=name, title="Radslawa needs your opinion", speaker="Radslawa", lines=[dict(text="The storage is full.")],
                             choices=[dict(id="yes", text="Make room"), dict(id="no", text="Leave it")]), **more))
        q["answer"] = lambda c: self.answers.append(c) or ["Good."]
        return q

    def controls_fine(self):
        return self.pc["bShowMouseCursor"] is False and (not self.modes or self.modes[-1] == "game") and not self.window()

    def logged(self, text):
        return any(text in line for line in self.log)


# ---------------------------------------------------------------- messages
g = Game()
check("Core.say is taken over", g.core["say"] is not g.old_function)
g.core["say"]("Your House is finished!"); g.tick(2)
check("news stand below the quests, not at the top", g.news() == ["Your House is finished!"] and not g.old, (g.news(), g.old))
g.tick(5 * 20)
check("and they go away by themselves", g.news() == [])
for _ in range(4):
    g.core["say"]("Your Barn is finished!")
g.tick(2); check("the same text four times shows once", len(g.news()) == 1, g.news())
g = Game()
for n in range(9):
    g.core["say"](f"News number {n} of today.")
g.tick(2); check("never more than two at once", len(g.news()) == 2)
g.core["say"]("Smoke at the Barn, it is on fire!", "Radslawa"); g.tick(5 * 8)
check("a fire comes before the other news", any("fire" in t for t in g.news()), g.news())
g = Game(); g.core["say"]("The builders take care of your House. It needs 4 logs."); g.tick(2)
check("routine is only on the page", g.news() == []); g.ui["toggle"]()
check("and the page has it", any("take care" in t for t in g.shown()), g.shown())
g = Game(); g.core["say"]("One."); g.core["say"]("Two."); g.tick(2)
g.ui["answering"](lambda: g.core["say"]("Your answer.")); g.tick(1)
check("the answer to a key comes at once", "Your answer." in g.news(), g.news())
g = Game(); g.core["say"]("Long news."); g.tick(2); g.pc["bShowMouseCursor"] = True; g.tick(5 * 60)
check("in a menu the time of news stands still", g.news() == ["Long news."])
g = Game(); g.core["say"](None or "Words " * 30); g.tick(1)
check("long news are broken into lines", max(len(x) for x in next(dict.get(c, "shows") for c in g.tracker_list.children if c.kind == "TextBlock").split("\n")) <= 42)
g = Game(broken=["UMG.TextBlock"]); g.core["say"]("Your House is finished!"); g.tick(2)
check("if lines can't be made, the old message is used", g.old == ["Your House is finished!"], g.log)

# ---------------------------------------------------------------- a question
g = Game().ask().tick(6)
check("a question shows below the quests", g.entry() == ["Radslawa needs your opinion (F3)"], g.entry())
check("no window opens by itself", not g.window() and g.pc["bShowMouseCursor"] is False)
check("F6 means something else while nothing is open", not g.ui["press"](2)[0])
g.ui["toggle"](); g.tick(2)
check("F3 opens the window, with a pointer", len(g.window()) == 1 and g.pc["bShowMouseCursor"] is True and g.modes == ["both"], g.modes)
check("it has the text and the buttons", g.shown() == ["Radslawa needs your opinion", "The storage is full.", "Make room (F7)", "Leave it (F6)", "Decide later (F3)"], g.shown())
g.click("Make room"); g.tick(1)
check("a click on yes is an answer", g.answers == ["yes"] and g.controls_fine(), (g.answers, g.modes))
g.tick(6); check("the entry is gone, her reply is there", g.entry() == [] and g.news() == ["Radslawa: Good."], (g.entry(), g.news()))
g = Game().ask(); g.ui["press"](1); g.tick(1); g.ui["press"](2)
check("keys: F7 opens, F6 says no", g.answers == ["no"] and g.controls_fine(), g.answers)
g = Game().ask(); g.ui["toggle"](); g.click("Decide later"); g.tick(6)
check("later: no answer, controls back, entry stays", g.answers == [] and g.controls_fine() and len(g.entry()) == 1)
g = Game().ask(); g.ui["toggle"](); g.click("Make room"); g.ui["press"](1); g.tick(3)
check("click and key together answer once", g.answers == ["yes"], g.answers)
g = Game().ask("a").tick(); g.ui["ask"](g.question("b", {"title": "Second"})); g.ui["press"](1); g.ui["press"](1); g.tick(6)
check("two questions come one after the other", g.entry() == ["Second (F3)"], g.entry())
g = Game().ask(choices=[dict(id=str(i), text=f"Choice {i}") for i in range(5)]); g.ui["toggle"]()
check("three choices at most", sum("Choice" in t for t in g.shown()) == 3)

# ---------------------------------------------------------------- never stuck
def opened(**fields):
    g = Game().ask(); g.ui["toggle"](); g.tick(1)
    for key, value in fields.items():
        g.pc[key] = value
    return g


g = opened(InputMode=2, bShowMouseCursor=True); g.tick(1)
check("the book opens meanwhile: our window goes, the game keeps its pointer", not g.window() and g.modes == ["both"] and g.pc["bShowMouseCursor"] is True, g.modes)
g = opened(IsGameMenuActive=True); g.tick(1)
check("the pause menu opens: the same", not g.window() and g.modes == ["both"])
g = opened(); g.tick(5 * 121)
check("nobody answers for two minutes: it closes", g.controls_fine())
g = opened(); g.ui["stop"]()
check("the mod stops: controls back, Core.say back, nothing left", g.controls_fine() and g.core["say"] is g.old_function and len(g.tracker_list.children) == 1, g.tracker_list.children)
g = opened(); g.ui["worldLoaded"]()
check("a save is loaded: controls back", g.controls_fine())
g = opened(); g.window()[0].alive = False; g.tick(1)
check("the game clears the window away: controls back, no crash", g.pc["bShowMouseCursor"] is False and g.modes[-1] == "game" and not crashes, crashes)
g = opened(); g.here = False; g.tick(3); g.here = True; g.ui["close"]("test")
check("no player for a moment: still closes", g.controls_fine())
g = Game().ask(); g.pc["bShowMouseCursor"] = True; g.ui["toggle"](); g.ui["toggle"]()
check("opened in the book: the game's pointer is not touched", g.modes == [] and g.pc["bShowMouseCursor"] is True)
for part in ("UI_Tooltip", "UMG.Border", "UMG.Button", "UMG.VerticalBox", "UI_MenuButton_C"):
    g = Game(broken=[part]).ask(); g.ui["toggle"](); g.tick(2); g.ui["close"]("test")
    check(f"{part} is missing: controls are fine", g.controls_fine(), (g.modes, g.log[-3:]))
g = Game().ask(); g.pc["IsGameMenuActive"] = True
check("not in the pause menu", not g.ui["open"]()[0] and not g.window())
g = Game().ask(); g.pc["UI_Dialogue"] = Thing("UI_Dialogue_C", inViewport=True)
check("not in a dialogue", not g.ui["open"]()[0] and not g.window())

# ---------------------------------------------------------------- the page
g = Game(); g.ui["section"]("needs", "What your village needs", to_lua([dict(name="Axes", text="They last one more day.")])); g.ui["toggle"]()
check("F3 without a question shows the page", g.shown() == ["What your village needs", "Axes: They last one more day.", "Close (F3)"], g.shown())
g.ui["section"]("needs", "What your village needs", to_lua([dict(text="Nothing.")])); g.tick(1)
check("it follows new facts while it is open", "Nothing." in g.shown(), g.shown())
g.ui["section"]("needs", "", None); g.tick(1); check("quiet village", g.shown()[0] == "All is quiet in your village.", g.shown())

# ---------------------------------------------------------------- speech above heads
g = Game(); npc = g.npc(); s = g.ui["addSpeech"](npc, "Good morning! Did you hear about the merchant from the valley?")[0]; g.tick(1)
check("speech hangs above the head, in short lines", len(g.parts) == 1 and g.parts[0]["height"] == 110 and "\n" in dict.get(g.parts[0]["widget"]["txt_Chatter"], "shows"))
check("it can be shown and fades", g.ui["showSpeech"](s, .5)[0] and g.parts[0]["widget"]["opacity"] == .5)
g.ui["removeSpeech"](s); check("and removed", g.parts == [] and not g.ui["showSpeech"](s, 1)[0])
s = g.ui["addSpeech"](npc, "Bye")[0]; npc.alive = False
check("the villager is gone: no crash", not g.ui["showSpeech"](s, 1)[0] and not crashes, crashes); g.ui["removeSpeech"](s)
g = Game(broken=["WidgetComponent"]); check("not possible: nil, so the caller can use the list", g.ui["addSpeech"](g.npc(), "Hm")[0] is None)

g = Game(); box = Thing("VerticalBox"); line = Thing("UI_ChatterText_C", NPCReference=g.npc(), IsQuest=False, txt_Chatter=Thing("TextBlock", shows="Cold today.")); box.add(line)
quest = Thing("UI_ChatterText_C", NPCReference=g.npc(), IsQuest=True, txt_Chatter=Thing("TextBlock", shows="Help me!")); box.add(quest)
g.lines.update({1: line, 2: quest}); g.tick(3); check("the game's own lines stay where they are", not g.parts)
g.ui["liftVillagerLines"](True); g.tick(3)
check("switched on: they move above the head, quest lines stay", len(g.parts) == 1 and line["scale"] == 0 and "scale" not in quest)
line.do_RemoveFromParent(); g.lines.clear(); g.tick(2); check("the game ends the line: ours ends too", g.parts == [])
box.add(line); g.lines[1] = line; g.tick(1); g.ui["liftVillagerLines"](False)
check("switched off: the game's line is back", g.parts == [] and line["scale"] == 1)

# ---------------------------------------------------------------- the test in the game, and real messages
g = Game(); g.ui["selfTest"](g.npc()); g.tick(6)
for fn in g.later:
    fn(); g.tick(5)
g.ui["toggle"](); g.click("looks fine"); g.tick(8)
for step in ("news", "entry", "window", "click", "controls", "speech"):
    check(f"self test, {step}: one clear line", sum(f"UI TEST {step}: OK" in line for line in g.log) == 1, [x for x in g.log if "TEST" in x])
check("nothing is left after the self test", g.controls_fine() and not g.parts and g.entry() == [])

real = os.path.join(ROOT, "mods", "LivingVillage", "data", "log.txt")
if os.path.exists(real):
    texts = [m.group(1) for m in re.finditer(r"^\S+ SAY (.*)$", open(real, encoding="utf-8", errors="replace").read(), re.M)][:75]
    g = Game()
    for text in texts:
        g.core["say"](text)
    kinds = [re.match(r"SAY \((\w+)\)", line).group(1) for line in g.log if line.startswith("SAY (")]
    print(f"info  {len(texts)} real messages: {kinds.count('news')} news, {kinds.count('urgent')} urgent, {kinds.count('list')} only on the page")

check("nothing touched a widget that was gone", not crashes, crashes)
dump = os.path.join(ROOT, "dumps", "run3", "UE4SS_ObjectDump.txt")
if os.path.exists(dump):
    data, code = open(dump, encoding="utf-8", errors="replace").read(), open(os.path.join(ROOT, "mods", "LivingVillage", "Scripts", "ui.lua"), encoding="utf-8").read()
    paths = set(re.findall(r'"(/(?:Game|Script)/[^"]+)"', code)) | {"/Script/UMG." + k for k in re.findall(r'plain\("(\w+)"', code)}
    missing = [p for p in paths if p != "/Script/UMG." and not re.search(re.escape(p) + r"(?![\w.])", data)]
    check(f"all {len(paths)} paths exist in the game's dump", not missing, missing)
print("all good" if not failures else f"{failures} failed")
sys.exit(bool(failures))
