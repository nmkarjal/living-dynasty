# Village demand: one list that everyone reads

Status: the shared list and the builders are **built** (2026-12-20, first version, not tried in the game yet). Advice page and wishes are still a proposal. Written 2026-12-19 by whoever merges it from the author's ideas. Wages, prices and recruiting are in `economy.md`.

## The idea in one minute

The village keeps **one list of what it needs**. Everything else reads that same list:

| Who | What they do with the list |
|---|---|
| Production Manager | Sets the work percentages so the missing things get made |
| Needs page | Shows you what is missing, why, and the easiest way to fix it |
| Builders | Take materials and build what you have placed |
| Market stalls | Know what to put up for sale |
| Hauler, conversations | Know what to carry, and what to complain about |

Why one list: if each system worked out the needs on its own, they would fight each other. One would burn the logs that another had saved for a house.

**Example.** You place a house. Its materials go on the list. The Woodshed shifts from firewood to logs, but only as far as winter firewood stays safe. You have no mine, so the
needs page says: "Stone is missing for the house. Build an Excavation Shed and give it a worker." When the materials are there, the builders walk over and build.

## What goes on the list, most important first

1. **Survival:** food, water and firewood for all villagers, with a reserve for some days ahead.
2. **Keep working:** tools, seeds, fertilizer, animal feed, ingredients.
3. **Building:** materials for buildings you have placed, in the order you choose.
4. **Wishes:** things villagers want and can pay for, such as clothing. Comes from the economy.
5. **Selling:** whatever is left over.

**Hard rule:** a lower level never takes from a higher one. Builders can't use the winter firewood, and nobody sells the last bread.

Each entry holds: the item, how many, for what (so the page can say why), and its level.

## How the Production Manager uses it

1. Needed, minus what is in storage, minus what is already being made, is what is missing.
2. Missing products are broken down to their ingredients with the game's own recipes. Planks need logs, so logs are missing too.
3. Workers get their percentages by how urgent the level is and how long the work takes.
4. Changes are small and not too frequent, for example at most once an in-game hour. Otherwise the percentages would jump up and down all day.
5. Once there is enough, production of that item stops and the worker moves on to the next thing.

The player can lock a building to manual at any time. Locked buildings are never touched.

**Borrowed from RimWorld:** "do until you have X" is exactly our target stock, and its work priorities are our levels. The difference is that here the list fills itself, so you don't
have to set up every item by hand.

## When nobody can make it: advice

The needs page gives **one clear next step**, the easiest one that works:

1. Raise production in a building you already have (the manager does this by itself).
2. Give a free villager a job there.
3. Unlock or build the workplace that makes it.
4. Buy it from a vendor for now, or gather it yourself.

Rules so it helps and never nags: at most three pieces of advice at a time, the most urgent first. No advice for things you haven't unlocked unless nothing else works. Each piece can be
dismissed. Nothing is ever placed for you, you choose the spot.

## Builders that build

How it should feel :

1. You place a building as you do now. It joins the builders' queue. You can pause it, change the order, or build it yourself with the hammer like always.
2. **A builder fetches material from the storage,** as much as they can carry, and walks to the site.
3. **They stand next to the house and hammer,** with the real hammer animation, until the next part appears. Then the next part, then back to the storage.
4. They only wait for the next part, not for the whole house. If something is missing, the building says what it waits for.
5. **More builders make it faster.** Each takes a different part.
6. **Near you** all of this is visible. **Far away** the same work just progresses with time.

**Speed :** a simple house takes one builder about half a day. Rule: the walk at normal walking speed, plus hammering at 15 pieces an hour and 4 more per skill level (sticks and straw count as a fifth
of a piece). This replaces the 13 pieces per level and day from the balance study. Calculated for a storage 60 m away, with a working day of 10 hours:

| Working hours | 1 builder | 2 builders | 3 builders |
|---|---|---|---|
| Small house (wattle, straw roof) | 3.9 | 2.5 | 2.1 |
| Small house in stone | 10.6 | not calculated | 4.4 |

A level 10 builder needs 2.9 instead of 3.9 hours. Walking takes a large part of the time, so **a storage close to the building helps as much as a better builder.** (Corrected 2026-12-20: an hour lasts about
155 real seconds, not 90.)
 It means **wood is the brake, not the builder:** a small house needs 33 logs, more than a level 3 woodcutter makes in a day (27).

**How much they carry:** 25 kg per trip, that is 12 logs. the author suggested about 5 logs (10 kg). With real walking speed and 100 m to the storage that would be 8 to 11 trips for a small house and take longer than
the half day. 25 kg is also the limit the game itself gives villagers.

| Building | Material | Weight | Trips at 25 kg |
|---|---|---|---|
| Small house (wattle, straw roof) | 33 logs, 66 sticks, 32 straw | 74 kg | 3 |
| Medium house | 42 logs, 80 sticks, 48 straw | 94 kg | 4 |
| Large house | 46 logs, 106 sticks, 60 straw | 105 kg | 5 |
| Small house in stone, as the author placed it | 35 logs, 66 stones, 48 planks | 184 kg | 8 |

**How it works inside:**
- **One clock for everything.** The work takes the same time whether you watch or not. Near you (80 m) a real villager shows it, at most 8 at once. Further away only the clock runs.
- **Material leaves the storage when a part is finished,** not when it is picked up. So saving or loading halfway never loses any.
- **Firewood first:** while the village has less than about two days of firewood, builders take no logs.
- Order: base, frame, walls, roof. First placed, first built. Builders start on their own, **F4** pauses a building.
- Somebody who gets stuck for 12 seconds is moved to the right place.

Not in the first version: hammers wearing out, builders getting better by building, upgrading finished walls, a place in the menu.

**What the game already has for this** (names are in the dump, nothing has been tried yet)
- Every building part stores its own missing materials and progress: `BP_MasterBuildModule_C.BuildingRequiredResources`, `BuildingProgress`. So the exact material need of a
  placed building can be read directly.
- Parts are built by `ToolInteraction_Build(Character)`, the function behind the player's hammer.
- **The builders' list has a "repair or build" switch:** `BP_MasterBuilding_C:AddBuildingToBuildersList(RepairOrBuild)`, next to `UnderConstruction` and `UnderRepair`. Even the
  menu slot has an "under construction" picture (`UI_BuildingForRepair_BuildingSlot_C.Img_UnderConstruction`).
- **Tested (2026-12-20):** the switch on the builders' list does nothing useful, so our mod does the building itself. `ConstructedModule(false, false)` finishes a part, and it survives saving and loading.
  It takes no material, so the mod takes it out of the storage.
- A hammer animation exists (`AM_Building_Hammer_2_TP`), and so do models of small plank stacks that a builder could carry.

## Growing from 2 to 20 villagers

The list also gives a natural path: food, water, wood, a house, then a new villager. Early on it is mostly survival entries, so the page works as a guide for new players. With one or two
villagers nothing is required: if you bring the food yourself, the entry is simply covered. Recruiting cost, happiness and reputation are in `economy.md`.

## Build order

1. **In the Production Manager v1:** the list with levels 1 and 2, plus target stocks.
2. **Materials for placed buildings** (level 3). Useful at once, even while you still build by hand.
3. **Needs page** with advice. First as messages on screen, later as a real page.
4. **Builders that build.**
5. **Wishes** (level 4), together with the economy.

Steps 1 to 3 are small, because production, storage and messages already worked in our tests.

## To test in-game first

1. ~~Does the Builder's Hut show unfinished buildings?~~ No, not even when the mod adds them.
2. ~~Can we read the missing materials?~~ Yes, for every part.
3. ~~Can the mod build a part, and does it survive loading?~~ Yes. Taking items out of the storage is still untested in the game, the builders will show it with the first part.
4. Where can a new page be added to the management menu?

## Decisions for the author

1. ~~Where do builders go on the roadmap?~~ the author on 2026-12-20: now.
2. **Should builders start on their own** when you place something? Built as recommended: on their own, with F4 as the pause button. Easy to change.
