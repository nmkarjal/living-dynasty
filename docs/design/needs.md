# The needs page

Files: `needs.lua`, `needs_plan.lua` (thinking), `needs_game.lua` (game), `tools/test_needs.py`. Not tried in the game yet.

## What it does

**F3** opens and closes it. It shows a heading and at most three pieces of advice, the most urgent first:

> **Village needs:** 5 things are missing. These 3 are the most urgent.
> **Food:** The storages are empty. Give Lech a job in your Hunting Lodge, nobody works there.
> **Axes:** They last about one more day. Build a Smithy and give somebody a job there.
> **Stones:** 66 more are needed for what you want to build. Build an Excavation Shed and give somebody a job there.

- **Order:** survival (food, water, firewood, a home), then tools, then building material, then wishes (other food, mood).
- **One next step each, the easiest that works:**
  1. It is being made already: wait, or let a free villager help there
  2. A small thing is missing there: a tool or an ingredient, and how to get it
  3. Switch it on in a workplace you have
  4. Give somebody a job in an empty workplace. It names a villager without a job
  5. Nobody makes it: gather it yourself (up to 25 stones, sticks, logs or straw), otherwise build the workplace
  6. The recipe is locked: buy it or unlock it
- It never pops up by itself. Warnings come from the hard times module and the Production Manager.

## Where it comes from

| Source | What for | Without it |
|---|---|---|
| `HardTimes.needs()` | Food, water, firewood, variety, mood | With `hard_times` off in the config, the page counts food, water and firewood itself |
| `Demand.all()` | Material for buildings | Nothing to show |
| `Production.tools()` (**has to be added**, see the report) | Tools that run out and nobody makes | No tool advice |
| The village itself | Who can make what, who has no job or no home | |

It looks through the village once an hour and when you open it, one building or eight villagers per tick. Buildings that can't help are skipped. 200 people and 150 buildings take about 35 seconds.

## How it is shown, and the real page in the menu

**Now:** lines in the game's chatter list, made with the calls that worked on 2026-12-19. The same list also shows what villagers say, so their lines can appear below the page.

**A page of our own in the management menu: not realistic for now.** In the dump the tabs are fixed parts of one blueprint (`UI_Book_Management_Labels_C` with six named buttons, `MainManagementSwitcher` with a fixed
order, `ChangeMainSwitcherIndex`). A seventh tab would need its own click, gamepad and switching logic, which UE4SS Lua can't add cleanly.

**Next step, more realistic:** the game already has a **Needs** tab (`btn_Needs`, `PeopleNeedBox`). Our lines could stand there too, with `PeopleNeedBox:AddChild(line)`, the same kind of call we use now. To find out in the game:
1. Does the line show up there, in readable colours?
2. Does sorting food by priority still work? The game counts positions in that box (`PreAcceptSlotIndexInPeopleNeedBox`), so only add at the end, and only if this is fine.
3. Does the game rebuild the tab each time it opens? Then the lines have to be added again.

## Proven, likely, guess

- **Proven:** making and showing a line, products and percentages, stock, names, age.
- **Proven from the log, and important for other modules:** `BP_NPC_C.Building` is not the job. In the evening it switches to the house (14:17 to 14:29 in `dumps/lab/lab.log`, everybody).
- **Likely:** `BP_RelationsComponent.WorkPlaceReference` is the job at any time. If it is empty, `Building` counts, unless it is a house. `CheckIsMaxPeople` also tells whether a workplace is full (`families_game.lua` uses it for houses).
- **Likely:** stopping the line's own timer with `K2_ClearTimer` keeps the game from hiding the page. If not, it is switched on again five times a second, and added again up to five times when it is gone.
- **Guess:** long texts wrap as nicely as the game's own long lines. The advice has up to about 190 characters, the longest line of the game we saw has about 170.

## Known gaps

- A piece of advice can't be dismissed.
- It doesn't know which buildings are still locked, so it can tell you to build one you have to unlock first.
- Wishes such as clothing come with the economy.
