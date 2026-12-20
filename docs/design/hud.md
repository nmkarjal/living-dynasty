# What you see of the mod: window, news, speech

Status: **proposal with a prototype** (2026-12-20): `staging/hud/ui.lua`, `staging/hud/tools/test_ui.py`. Nothing of it was seen in the game yet. It follows what the author said while playing on 2026-12-20:
no messages at the top centre, questions as a real window with yes and no, villagers' talks above their heads, nothing more in the list at the bottom.

## Summary for the author

**Recommendation: build it in Lua from the game's own parts, all in one file.** It looks like the game, needs no Unreal editor, and anybody with a text editor can continue it. Other public mods do it the same way.

```
 while you play                                         after F3 (or F7)
 +--------------------------------------------+         +--------------------------------------------+
 |                        Your quests         |         |  +--------------------------------------+  |
 |   "Cold today."        ...                 |         |  | Radslawa needs your opinion          |  |
 |      (Lech)            Radslawa needs      |         |  | The Food Storage is full. Carry over |  |
 |                        your opinion (F3)   |         |  | 17 buckets of water. Nothing is lost.|  |
 |                        Your House is       |         |  |   [ Yes, carry them over (F7) ]      |  |
 |                        finished!           |         |  |   [ No, leave it (F6) ]              |  |
 |                                            |         |  |   [ Decide later (F3) ]              |  |
 +--------------------------------------------+         +--------------------------------------------+
```

- **News:** small lines below the quests, two at most, 6 to 15 seconds, then they fade. The same text comes once in ten minutes. Routine is only on the page of F3. Of the first 75 messages in your log, 27 would be news
  and 48 only on the page.
- **Question:** one line below the quests as long as it is open. The window never opens by itself. Mouse or keys. It closes after your answer, after two minutes, or when you open the book or the pause menu.
- **F3 without a question:** the same window with what the village needs and the last five messages.
- **Speech:** above the head of whoever talks, without a name, fading with the distance as now.

**Steps, the most annoying thing first**
1. News instead of the top message. Three small changes in `main.lua`, no other module changes.
2. The question of the full storage and the F3 page go into the window.
3. Our talks go above the heads, then the villagers' own lines too (decision 1).
4. Later: a "Village" button in Tab > Management that opens the same window (decision 2). F4, F6 and F10 can become buttons in it.

## Step 1 to 3, the exact lines
- **`main.lua`**, after `modules[1] = ...`: `local ui = load("ui", "ui")`. In `bind`: `if ready and World.player() then if ui then ui.answering(fn) else fn() end end`.
  First line of F7: `if ui and ui.press(1) then return end`. F6: `if ui and ui.press(2) then return end`. F3: `bind(Key.F3, "village window", ui and ui.toggle or needs.toggle)`.
- **`config.txt`**: `ui = yes`. **`tools/lua_check.py`**: add `StaticConstructObject` to `GLOBALS`. `ui.lua` goes to `Scripts/`. It takes over `Core.say` by itself when a village is loaded, and gives it back when it stops.
- **`needs.lua`**, `draw()`: no `if not isOpen`, and `Ui.section("needs", "What your village needs", page)` instead of `Game.open(page)`. `keepOpen`, `toggle` and the lines in `needs_game.lua` can go.
- **`clearout.lua`**: once when a question opens: `Ui.ask({ id = "clearout", title = who .. " needs your opinion", speaker = who, lines = page, choices = { { id = "yes", text = "Yes, do it" }, { id = "no", text = "No, leave it" } },
  answer = function(choice) if choice == "yes" then return ClearOut.agree() end closeQuestion() return "Then everything stays where it is." end })`. When it is over: `Ui.withdraw("clearout")`.
  Then the first block of `ClearOut.key()`, `refuse()`, `openPage` and all of `clearout_game.lua` can go.
- **`talk_game.lua`**, only after the two above (they borrow its lines): first line of `add`: `local speech = Ui.addSpeech(npc, text); if speech then return speech end`. First line of `show`:
  `if type(widget) == "table" then return Ui.showSpeech(widget, opacity) end`. First line of `remove`: `if type(widget) == "table" then return Ui.removeSpeech(widget) end`.
- **Better than guessing from the text:** modules can give the worth as third value, `Core.say(text, title, "urgent" | "news" | "list")`. Until then a short list of patterns in `ui.lua` decides.
- **Found on the way, wrong in the live code:** `clearout_game.lua` looks for the second line of the entry in the wrong folder (log 16:15:08, `CLEAR not found`). Right:
  `/Game/Blueprints/UI/HUD/QuestTrackerDetails/UI_QuestTracker_GoalSlot_GetActorToLocation.UI_QuestTracker_GoalSlot_GetActorToLocation_C`. Not needed any more with `ui.lua`.

## How mods usually do it

| Way | Needs | Looks, mouse, controller | Breaks with an update | Without the Unreal editor? |
|---|---|---|---|---|
| **Lua, the game's own widgets** | UE4SS | The game's look. Clicks by listening to the game's button. Best example: [Palworld Native Mod Options](https://github.com/tlechien/Palworld-Undepresso-NativeModOptions), also Longhouse for this game (`reference/longhouse`) | When a widget gets a new name. Easy to find, the log names it | **Yes** |
| **Lua, plain Unreal parts** | UE4SS | Own look, must be styled. [ModMenu](https://github.com/mattdavida/ue4ss-ModMenu) does windows, buttons and pointer this way, also in UE 4.27 | Hardly ever | **Yes** |
| Blueprint mod in a pak, often with Lua | Unreal editor of the same version. The player needs a second folder ([Half Sword Trainer](https://github.com/massclown/HalfSwordTrainerMod)) | Best: anything is possible, full controller support | Has to be built again | No |
| ... in this game | The [mod loader on Nexus](https://www.nexusmods.com/medievaldynasty/mods/30) says paks are not supported, because the game's are signed (from a search result, the page itself could not be opened) | | | |
| Window of UE4SS itself | A C++ mod for own pages ([changelog](https://github.com/UE4SS-RE/RE-UE4SS/blob/main/assets/Changelog.md)) | A tool for developers. It leaked video memory here (`CONTINUE.md`) | Rarely | No |
| Drawing on the canvas | A hook that runs every frame | No buttons. Against our rules | Rarely | Yes |
| A settings menu shared by mods | A second mod to install | Settings only. Exists for Palworld and Manor Lords, none found for this game | Depends on others | Yes |

**Our choice is the first two together:** the game's letters, button and quest entry, and plain Unreal parts for the frame. Localisation: all texts stay in Lua, the game's letters also draw other alphabets (likely).

## How the game's own interface works (dump)
- `UI_HUD_C` holds everything, also the book (`UI_Book`, seven fixed tabs, the open one sits in `TabSlot`). `PC_Player_C` has the state: `InputMode` (0 to 2), `bShowMouseCursor`, `IsGameMenuActive`.
- **Its yes/no window** (`UI_UniversalBlackPopupWindow_C`) takes part in a chain of panels that pass the controls on. Opened from outside, nobody passes them back. We don't use it.
- **A button made from Lua can be clicked.** The choice in the dialogue proves it: each button of the game has its own click event, and we listen to it. `UI_MenuButton_C` (pause menu) works the same, Longhouse uses it.
- **Safe to reuse**, only with `SetText`, `SetVisibility` and adding to a box: `UI_QuestTracker_C`, `UI_ChatterText_C`, `UI_MenuButton_C`, `UI_Tooltip_C` (has no code at all, so it carries our window).
- **Text above heads:** every villager already has such a part (`UI_Inspector`, a `WidgetComponent`). We add a second one, as the mod already did for the hammer. Unreal places it every frame, we only fade it five times a second.
  Three people talking are about 20 small calls per second. Placing the text ourselves would cost more and jump.
- UE4SS copies a letter style with Unreal's own copy function ([source](https://github.com/UE4SS-RE/RE-UE4SS/blob/main/UE4SS/src/LuaType/LuaUObject.cpp)), so that is safe.

## Never stuck
- The keys always go to the game too, only the pointer is borrowed. If giving back ever failed, opening and closing the book should repair it (likely).
- If the game opens something itself, we take our window away and don't touch the pointer.
- Every way out gives back first and cleans up second: answer, F3, time over, another save, the mod stopping after errors.

## Proven, likely, guess

| | What | The test that settles it: play once with `Ui.selfTest(npc)`, then look for `UI TEST` in the log |
|---|---|---|
| **Proven in the game** | An entry below the quests. Lua widgets. Hearing a click | |
| **Proven offline** | Everything in `test_ui.py`: 60 checks with pretend widgets, no widget touched after it was gone, all paths exist in the dump | |
| **Likely** | Window and pointer (ModMenu does the same), news lines, the letters | `news`, `window`, `controls` |
| **Likely** | Text above heads. It is added with the same call as the builders' hammer. That worked in the first session, but the author saw **no hammers** on 2026-12-20. If that call is the reason, speech fails the same way | `speech`, and one screenshot |
| **Guess** | `UI_MenuButton_C` looks fine in our window, 760 wide is a good size | Screenshot |
| **Guess** | 110 cm is the right height, also for children and people who sit | Look at both |
| **Guess** | The quest list is on the screen when no quest is followed. If not, news are only on the page | `news` names both |
| **Guess** | The game changes `InputMode` when it opens the book | Open Tab while the window is open: the log must say `the game opened something else` |

## Risks
- **Controller:** UE4SS only hears the keyboard. With a controller, questions are answered in the dialogue with your spouse (`ClearOut.choice()`, exists).
- **Through walls:** the text above a head can be seen through a wall, up to 14 m. `LineOfSightTo` once a second would fix it.
- **Voices:** the villagers' own lines keep their voice and length, only the place changes. Lines that belong to a quest stay at the bottom.
- **Ctrl+R in the game** leaves old news and an open window behind until the village is loaded again. Close the window first.
- **Co-op:** only on the host's screen, like everything.

## Decisions for the author
1. **Should the villagers' own lines also move above their heads?** I recommend yes, once ours look right. One switch, `Ui.liftVillagerLines(true)`, and it can be undone at any time.
2. **Is F3 enough, or do you also want a "Village" button in Tab > Management?** I recommend F3 now and the button later. It needs a way of hearing clicks that nobody has tried in this game, and the window comes first.
