# The Production Manager, complete

Status 2026-12-20: **written and played in a simulation, never run in the game. New tests are missing.** Stopped early to save usage, so this is also the hand-over.
Code: `staging/manager/`. Simulation: `tools/sim/manager_year.py`. Live files in `mods/` are unchanged.

## Summary for the author

**Why your kitchen did nothing.** Two reasons:
1. The manager only used products you had switched on yourself, and kept that list on the PC instead of in the save. On 2026-12-20 the Food Storage was full, so she set nearly everything to 0%. After a
   reload she took those zeros for *your* settings. Since then Kitchen, fishers, Well, Sewing Hut, Barn and Windmill were "never switched on" (seen in the log, 01:21, 03:58 and 04:01).
2. A full Food Storage stopped every dish, even those that make it lighter.

**What she does now.** Every morning she works out the whole village: how many hours each workplace has, what is needed, and the full chain behind it. The day is handed out in small portions, and each portion
pays for its whole chain (stew: carrots, meat, bowl, log, axe). So nothing is promised twice, and she knows the one thing that is missing.

**One simulated year of your real village** (39 people, newest save, same start):

| | Old | Old, with your settings from before the bug | New |
|---|---|---|---|
| Different foods made in the year | 11 | 15 | **25** |
| Different foods made on a day | 1.7 | 4.3 | **5.1** |
| Different foods eaten on a day, whole year | 1.1 | 1.0 | **2.5** (5 to 6 once your pies are gone) |
| Days of food, lowest | 1.3 | 20.9 | 6.9 |
| Days of firewood, lowest | 1.5 | 0.8 | 4.4 |
| Days of water, lowest | 16.3 | 28.2 | 2.7 |
| Changes a day, 18 workplaces together | 3.4 | 6.0 | 5.8 |
| Times you had to step in | 12 | 23 | **3** |

Read it with care: firewood in winter, harvest times and how often you build are guesses. "Step in" is our own measure. With a round every hour, like in the game, 20 days showed no back and forth.

**Good to know:** people eat from the top of the game's food list. 775 pies are up there, so for about 75 days they eat pies, whatever the kitchen cooks.

## What she takes into account

| | State |
|---|---|
| Food, water, firewood for 3 days and one spare | Done. Water counted right (see below), firewood by season |
| Whole chains, shared ingredients, reserve before spending | Done |
| Hours per workplace: people, skill, mood, speed | Done. Your talent (up to 15%) isn't read, so people are a bit faster than planned |
| Season, unlocked recipes, tools and their wear, per workplace | Done. Tools in another workplace's chest don't count |
| Menu of 8 dishes, one changes every 3 days, what people haven't had for long comes first | Done |
| Full storage: only what fits until tomorrow, or uses things up | Done |
| Buildings, things used up (average of several days, not only yesterday), things you switched on | Done |
| Spare time: material for one more house, fertilizer, winter firewood in autumn. Leaves 20% of a storage free | Done |
| 60 of each grain stay as seeds | Done, the number is a guess |
| One Woodshed saws, the other fells | Done, whoever does it already keeps it |
| Goods in chests: own ingredients count. Crops stuck in the Farm Shed are named, not counted | Done |
| Missing thing, or too few people in one place: a message at most every 10 or 3 days | Done |
| After loading she waits up to 25 seconds for the builders' list | Done |
| By-products (flax stalks for thread, straw from grain) | **To do.** `World.recipe` only reads the first result, so thread and fishing spears count as impossible |
| Number of animals, soured milk, trade goods for the stall | To do |
| What fields grow | To do, see below |
| What people eat first (the game's food list) | To do, needs a decision |

## The rules
- Order: survival, daily needs and tools, buildings plus menu plus used-up goods, your own wishes, spare time.
- Made per day = what is used + a third of the gap. In trouble and for buildings: the whole gap.
- One plan a day at 5:00. Earlier only for a new building, food, water or firewood getting short, or work that is clearly pointless (then at most every 3 hours). Adding 2000 planks falls under the last rule.
- If the calculation fails, the old rules (`planner.lua`) take over for that round, with `ERROR` in the log.

## The coordinator's six points
1. **Water in tenths: proven.** Between two saves 50 uses were exactly 5 buckets, and 5 empty ones came back. Fixed. The same mistake is in `needs.lua` (lines below).
2. **Firewood by season:** fixed. Per person and day 3.5, 1.1, 3.5, 7 (spring to winter). Spring and winter are guesses.
3. **First round too early:** fixed.
4. **Chests:** see the table. 264 onions and 207 cabbages lie in the Farm Shed.
5. **2000 planks:** the rule is there, not tested on its own.
6. **Planks as fuel:** planks, logs and sticks are all switched on in the game's fuel list (save), and 2000 planks raised its number by 10,000. So people may burn them when firewood runs out (likely). She keeps
   firewood in reserve, doesn't count planks as fuel, and builders get no logs while it is short.

## Fields, second step
- **In the save:** every square has a crop for each season, for example onion, cabbage, rye, rye. Sowing takes 1 seed and 1 fertilizer per square. Your Farm Shed holds seeds for 8 crops.
- **In the dump:** `PC_Player_C:Server_SetChunkTargetSeedForField(field, seeds, squares, season)`, seeds by name (`ESeeds`), and the table `/Game/Blueprints/Fields/DT_ListOfSeeds` with sowing and harvest seasons.
- **Not proven:** that the call works from Lua. Test: change one square for next season, look in the field menu, save and load.
- Until then she says which crop would help most. In your village that is grain.

## Not proven in the game
- `production_game.lua` has never run: reading skill and mood for a whole workplace, season length, which chest belongs where.
- How long one step takes. `Plan.start` and `Plan.prepare` do the most. Look at `TIME in ms` in the log, the limit is 5 ms.
- Whether the numbers are right. Each morning the log has `CHECK yesterday, planned/made`. Winter firewood: `TotalWoodToConsume` x 24 in the `ROUND` line (likely points per person and day).

## To continue
1. **Tests for the new rules:** none yet. The existing ones have no production rates, so they only test the old rules. `food you never switched on stays off` contradicts the author's new wish and only holds there.
   Give the pretend village in `tools/test_production.py` `base` rates and a `production_game`, and write `tools/test_villageplan.py`.
2. By-products: let `World.recipe` return all results, and add them to `findMakers` in `villageplan.lua`.
3. First game session: `PLAN`, `MISSING`, `CHECK`, `SET` and `ERROR` lines.
4. The simulation uses `staging/manager/before/` as the old version. Keep it, or the comparison is lost.

Lines for `needs.lua`, `countReserve` (not tested, `THIRST` is then unused):

```lua
local water = World.stock("BucketWithWater") * 2 + World.stock("WaterskinWithWater") -- points, everybody needs 0.3 a day
days.water = water / (people * 0.3)
local perPerson = ({ 3.5, 1.1, 3.5, 7 })[(World.time() or { season = 0 }).season + 1]
days.firewood = World.stock("Firewood") / math.max(used.Firewood or 0, people * perPerson)
```

## Decisions for the author
1. **May she change the order in which people eat,** so the pies last longer and meals vary at once? Recommended, after a test.
2. **May she plan the fields later?** Recommended, with fields you can lock.
3. **Hauler to `real`?** Recommended once its own test has passed. Otherwise the onions and cabbages stay in the Farm Shed.
