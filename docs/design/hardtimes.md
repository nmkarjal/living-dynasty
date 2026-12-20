# Hard times: how it is built

Status: **written 2026-12-20, tested without the game only.** Rules and numbers are the author's approved design in `economy.md`. Leaving, dying and sickness marks are switched off until the test in the game
has passed.

## What happens

| Step | Normal | What the mod does |
|---|---|---|
| Below 3 days of reserve | | One message: what is low, and what helps |
| Nothing left | | Message with the number of people |
| Hungry | from the first hour | Nothing. The game lowers the mood by itself |
| Weak | after 2 days | 25% slower work, message with names |
| Sick | after 4 days | 60% slower, message. Marked as sick in the game (after the test) |
| Last call | a day before | "People are giving up ..." Nobody leaves without it |
| Leaves | after 6 days | One a day at most, with partner and young children (after the test) |
| Dies | after 12 days | One per season at most, never a parent of young children (after the test) |

- Recovery is twice as fast. It never takes more than about 6 days, however long the hunger was.
- People who make food, water or firewood are never slowed down and leave last. People without a job go first.
- No firewood is only dangerous in winter. The rest of the year people get weak at most. *Our choice: in real life nobody freezes to death in summer.*
- Never lost: your family and everyone close to it, anyone whose relatives we can't find, children, story people, anyone who is talking or borrowed by the builders.
- At most a quarter of the village per season. Five people or fewer always get the relaxed rules.

## When an hour counts as "without"

All of this has to be true, at the beginning and at the end of that time:
1. **Both storages are empty,** counted by us. Empty = less than the village needs in one hour, of anything that can cover the need. That includes milk, juice, logs and sticks, also when you have forbidden
   them in the game's list. A list or storage that can't be read is never empty.
2. **The person's house is empty too,** or the game says this person has none.

For leaving and dying the game itself must also say that this person lacks it (`NoFood`, `NoWater`, `NoWood`). While you sleep or skip a season, at most 12 hours count.

Hungry next to a full storage never counts. It goes in the log, and if you have forbidden the food, a message says so.

## Food variety

Kinds of food there are enough of for a fifth of a day's meals, averaged over about 5 days. Only one kind: mood -2 more each day, down to -10, and a message on day 3. About four kinds or more: +5. Hunger
switches this off. The mood part waits for the test.

## What the game already does (from the dump and saves)

| | How sure |
|---|---|
| `BP_VillageManager_C:UpdatePeoplesNeeds` feeds people house by house from the storages. Houses keep a small reserve: `FoodBuffer`, `WaterBuffer`, `WoodBuffer` (30 points per person and day) | Saves: proven. Live names: likely |
| It counts people without food, water, wood, home or with low mood, and moves each `CurrentMood` towards a `TargetMood` | Likely |
| What people may use: `FoodItemsInOrder`, `WaterItemsInOrder`, `WoodItemsInOrder`. They also drink milk, juice and soup, and burn sticks, logs and planks | Proven (saves) |
| Moods were -26 to -43 with all houses empty. At -100 people leave on their own | First part proven, second: players say |
| Leaving: `AIC_NPC_C:AI_GetOut(CheckChildrenAffection)`. It takes the family along (`FamilyGetOut`) and shows the game's own message. The village manager calls it for everybody in `NPCsToGetOut` | Likely |
| Dying: `AI_EnableDeadMethods`. The game calls it for old age (`NPCsDeath`) and in season events | Likely |
| Sick: `BP_BaseCharacter_C:SetIsSick`. The animations use it. It is not in the save, so the mod sets it again after loading | Likely |
| **No hunger sickness or hunger death in vanilla** turned up | The dump shows no code, so not proven |
| `TotalNumberOfFood` can show 0 with a full storage (our log of 2026-12-20, 01:21) | Proven. So we never use it |

**Vanilla may be faster than we are:** with an empty storage the mood can reach -100 before our sixth day. Then the game lets people go by its own rule, also on Relaxed. We warn when somebody is below -70.

## Work speed and mood: one shared place

`influence.lua` is the only file that writes `EventMultipliers.WorkingSpeed` and `.Mood`. Modules tell it what they want, it multiplies the speeds and adds the moods. `people.lua` reads 5 villagers per tick for everybody.

- **The value is saved with the villager** (`NPCs[].Events`). The note in FINDINGS that it "was back to 1 after reload" proves nothing: the test had set it back to 1 five minutes before loading.
- So every value of ours ends in 37 at the fifth decimal, like 0.65037. After loading we know it is ours, even if our data got lost.
- Anything else there belongs to the game. We work on top of it and put it back at the end.
- `ResetLifeStatsMultipliers` probably sets everything back to normal at a season change (likely).
- **Before removing the mod:** set `production_balance = vanilla` and `hard_times = no`, load, wait a minute, save. Otherwise slower workers may stay slow until the next season.

Normal values in 450 villagers of three saves: speed 1, mood 0. So the mood value is added, not multiplied (likely). What it does exactly is the first part of the test.

## The test in the game

`hard_times_effects = test` runs it alone, about 10 minutes, with four villagers: mood +15 and back, sick for 20 seconds, one leaves, one dies. It reads what really happened and writes `HARDTEST ...` lines to
the log and the results to `data/hardtimes_tests.txt`. Then `hard_times_effects = real` uses only what passed. If a call later does nothing, it is never used again. To run the test again, delete that file.
**The save must not be kept afterwards.**

## Known gaps

- The reputation loss from `economy.md` (-10 and -25) is not built: `DecreaseDynastyReputation` also checks `ShouldBeBanished`, so it could throw the player out.
- "Nobody joins while people go hungry" belongs to recruiting in the economy module. It can ask `HardTimes.needs()`.
- The builders module has its own clock, so weak builders still build at full speed.
- How long firewood lasts in spring and winter is a guess. It only affects the warning.
- The mine's class name is a guess (`Mine` in the name).

## For the needs page

`HardTimes.needs()` gives a list, worst first: `{ what = "food", bad = 1 to 4, why = "...", helps = "..." }`. 1 = keep an eye on it, 2 = low, 3 = empty, 4 = people are sick or leaving. `what` can also be `variety` or `mood`.

Tests: `python -I tools/test_hardtimes.py` (about 50 seconds) and `python -I tools/test_balance.py`. Both use the pretend village in `tools/pretend_people.py`.
