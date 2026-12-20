# Production balance: is 118 logs a day too much?

Status: **approved by the author on 2026-12-19**, all four decisions as recommended. Written 2026-12-19. Nothing is built.
Sources, raw numbers and dead ends: `production-balance-notes.md`. Recalculate everything: `python -I tools/sim/production_check.py`.

Labels: **measured** = in our saves. **Game files** = read from the files of 2.7.0.4 by the site pindrop.gg. **Players say** = forums. **Guess** = our assumption.

## The short answer

1. **118 is a real vanilla number, but only for a maxed-out worker.** The cheat save doesn't make anyone work faster. It gets them to level 10 in 3 days instead of many years.
2. **A normal recruit (level 3) makes 27 logs a day.** That's one wooden house every 3 days, which feels right.
3. **The cause is the skill curve, not wood.** Every level adds the same amount, so level 10 makes 10 times as much as level 1 (measured for wood and water).
   Only field work ignores skill, players say.
4. **The second cause: nothing uses the wood.** A village of 60 needs about 10 of its 50 workers. Slower work helps a little. Builders, clothes and the economy help more.
5. **Proposal: one switch with three settings.** In *Balanced*, skill levels above 3 count half in gathering jobs. The start of the game stays exactly as fast as vanilla.

## Where the 118 comes from

One woodcutter makes **9 logs a day per skill level**. This formula hits our normal co-op save exactly (65 logs) and your two menu numbers too (118 and 119).

| | Logs per day |
|---|---|
| Level 3, a normal recruit | 27 |
| Level 7, the specialist in the co-op save | 65 |
| Level 10 | 90 |
| plus mood at 71 (+14%) | 103 |
| plus your talent Inspiring Speech, level 3 (+15%) | **118** |

- **Better axes don't make anyone faster, they only last longer.** Each log costs 2 wear: a stone axe is gone after 25 logs, a copper axe after 75.
- A simple wooden house needs **63 logs** on top of the 36 planks and 12 stones, so 81 logs in total (game files). 118 logs are 1.5 houses a day, not 3.
- In normal play, level 7 takes about 3 years of woodcutting and level 10 more than 20 (3-day seasons, calculated). Two workers in one woodshed learn about twice as fast.

## What is fine and what is off

| | Vanilla | Verdict |
|---|---|---|
| Levels 1 to 3, all jobs | 2 people are just busy, 8 people use 5 of 7 workers | **Fine.** Don't touch it |
| Food from hunting, Hunting Lodge I | A level 3 hunter with a cook's help feeds 3 to 4 people | **Tight**, but fair. Lodge II makes 2.3 times as much per worker (measured) |
| Firewood | A level 3 woodcutter keeps 13 people warm, half as many in winter (winter is a guess) | Fine |
| Water | A level 3 worker supplies 21 people | Fine |
| Logs at level 7 and up | 63 to 118 a day, and one house every 3 days needs 27 | **Off** |
| All gathering at level 10 | 60 people need 7 of 50 workers | **Off** |
| Straw | 165 a day at level 3, enough for 3 straw houses | A lot, but harmless |
| Fine clothing | One worker makes goods worth about 2,000 coins per level and day, a woodcutter 9 | Far off on paper. The stall can only sell about 200 coins' worth per level and day, so it doesn't matter. **Leave it** |
| Stone, ore, crops, bread | No reliable numbers for 2.7 | **Unknown**, see the tests |

**Compared with real life:** by weight, 118 game logs are only 236 kg. A 19th-century woodchopper cut about two cords a day, which is far more. So the wood isn't absurd. Building a house from 162 kg of wood in
an afternoon is. What felt wrong is the speed of building and a beginner being ten times slower than a master.

## The proposal: one lever

> **Skill levels above 3 count less in gathering jobs.**

| Setting | Wood, stone, straw | Hunting, fishing, herbs, water | Everything else |
|---|---|---|---|
| **Vanilla** | unchanged | unchanged | unchanged |
| **Balanced** (recommended) | half | half | unchanged |
| **Realistic** | a quarter | half | unchanged |

| Logs per day, neutral mood | Level 3 | Level 5 | Level 7 | Level 10 | Your level 10 worker |
|---|---|---|---|---|---|
| Vanilla | 27 | 45 | 63 | 90 | 118 |
| Balanced | 27 | 36 | 45 | 59 | 77 |
| Realistic | 27 | 32 | 36 | 43 | 56 |

**Why this one**
- The start is untouched, so the game never feels slower than vanilla when every log counts.
- Workshops, kitchens, stalls and fields stay vanilla. They need ingredients anyway, so less raw material slows them down by itself.
- It is one rule you can explain in a sentence, not hundreds of changed values.
- Food never goes below half: with a quarter for every job, the simulated village of 24 went hungry and lost people.

**How it plays**

| | Vanilla | Balanced |
|---|---|---|
| 2 or 8 people, level 3 | 2 of 2 and 5 of 7 workers busy | the same |
| 24 people, level 5 | 6 of 20 busy with food, water, wood and one house every 3 days | 7 of 20 |
| 60 people, level 7 | 10 of 50 | 12 of 50 |
| Village of 24 in the economy simulation | you earn 1,099 coins a day, wages 42 | 1,049, wages 39, practically nobody hungry |
| Village of 80 in the economy simulation | 8,218 coins, clothes level 2.8 | 7,134, level 2.2, nobody hungry |

Side effect: workers learn from what they make, so high levels take longer too. Level 8 comes after about 8 years instead of 6.

**With the Production Manager on, the number matters less.** It stops at the target stock, so a fast woodcutter simply finishes earlier.

## What it means for the other plans

**Builders that build.** They become the main customer for wood. A builder puts **13 pieces of material per skill level and day** in place (sticks and straw count as a fifth). Level 3 then needs 2.8 days for
the wooden house and 28 logs a day: just what one level 3 woodcutter makes. The first straw house takes 1.8 days. Building by hand stays faster. Builders follow the same setting as woodcutters, so
one always keeps the other busy.

**Felled trees.**
- **2 to 5 logs per tree, depending on its size** (counted by the author, 2026-12-19; the 8 used in the calculations below was a guess). At 3.5 on average, 8 trees give 28 logs.
- **At most 8 trees per woodcutter and day.** If someone makes more logs than that, each tree gives more. Otherwise your level 10 worker would fell 15 trees a day.
- **Count regrowth in days, not seasons: 21 days.** That is vanilla with 3-day seasons. In the test save with 30-day seasons it would be 210 days, and the forest would really vanish.
- Leave every second tree standing. Then a level 7 woodcutter needs about 1.2 hectares of forest (110 by 110 m) that never runs out.

**The vanilla-floor rule** says that near you, output must never fall clearly below vanilla. With Balanced on, that would be broken on purpose. Suggested wording:

> Watching a worker must never cost you anything: near a player, output must not fall clearly below what the same worker makes far away **with the chosen setting**.

**Economy.** Stalls stay vanilla, so the approved design holds. Your income drops by 5% in a village of 24 and 13% in one of 80, see above.

## Storage upgrades

Same price for both storages: **15 logs, 10 planks, 20 stones, times the number of the step.** It fits the code that is already written, only the config changes:

```
food_storage_cost = Log 15, Plank 10, Rock 20
resource_storage_cost = Log 15, Plank 10, Rock 20
```

| Food Storage | Resource Storage | Logs | Planks | Stones | Work of one level 3 woodcutter |
|---|---|---|---|---|---|
| to 3000 kg | to 5000 kg | 15 | 10 | 20 | 0.7 days |
| to 4000 kg | to 6000 kg | 30 | 20 | 40 | 1.5 days |
| to 5000 kg | to 7000 kg | 45 | 30 | 60 | 2.2 days |
| | to 8000 kg | 60 | 40 | 80 | 2.9 days |

The first step costs about the same per kg as building a new storage, the last one two to four times as much. In return you need no extra building slot, tax or technology. No special resource.

Why your Food Storage was full: in the 14:55 save, 234 water buckets at 4 kg each took up 936 of the 2000 kg. A lower target for water helps more than a bigger storage.

## Test in the game first

1. **Tested on 2026-12-20: yes, it works** (exact formula in `docs/GAME-NOTES.md`). *Original text:* **The riskiest part: can we slow down a single worker?** Every villager has a value `WorkingSpeed` (normally 1), and the production code has a matching variable. Set it to 0.71 for one level 7 worker:
   the menu should show 29% less. It is saved with the villager, so also check what is left of it after saving, after a season change and with the mod off.
2. If that fails: change the base rate in the building's own product list. Not tested either.
3. Fallback that already worked: lower the percentages, so a level 7 woodshed runs at 71%. Not pretty, because you see it in the menu.
4. Print the base rates of all products once, read-only. That fills the gaps for stone, ore, bread and clothes.
5. Fell one spruce, one maple and one birch by hand and count the logs.

Judge the feel in a save with normal settings. With XP times 100 everyone is level 10 and every setting looks wrong.

## Decisions for the author

**All four approved on 2026-12-19, as recommended.**

1. **Which setting is the default?** Recommendation: Balanced, with Vanilla and Realistic one click away.
2. **New wording for the vanilla-floor rule?** Recommendation: yes, as above.
3. **Trees: at most 8 per woodcutter and day, regrowth after 21 days whatever the season length?** Recommendation: yes. Otherwise the forest disappears with long seasons.
4. **Changed by the author on 2026-12-20:** builders are much faster, a simple house in a third to half a day, see `village-demand.md`. Wood is the brake then, which keeps woodcutters just as busy. *Original:*
   **Builders: 13 pieces per level and day, so one builder keeps one woodcutter busy?** Recommendation: yes. This does more against useless piles of wood than any cut in production.

## As built (2026-12-20)

Written and tested without the game: `balance.lua` and `balance_plan.lua`. The speed itself is set in `influence.lua`, shared with hard times (see `hardtimes.md`, "Work speed and mood").

- `production_balance = vanilla`, `balanced` (default) or `realistic` in `config.txt`.
- Material: Woodshed, Excavation Shed, mine. Food and water: Hunting Lodge, Fishing Hut, Herbalist's Hut, Well. Everything else is never touched.
- It slows the person, not the product. So planks and firewood from a Woodshed, or dried meat from a Hunting Lodge, are slowed as well.
- The speed is worked out again about every 40 seconds, because the mood changes.
- The log has one line per slowed worker after loading: `BALANCE Lech, Woodshed level 10, mood 71: makes 65% of vanilla`.
- Experience comes from what is made, so high levels take longer.
