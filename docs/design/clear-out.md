# Clearing out a full storage

Status: **approved by the author and built** (2026-12-20): `clearout.lua`, `clearout_plan.lua`, `clearout_game.lua`, `tools/test_clearout.py`. Not seen in the game yet.

**How it was built, where it differs from the text below:**
- **You see a question below your quests** : "Radslawa needs your opinion", with the name of whoever you are married to, or "The village needs your opinion". F7 opens a page: what goes, how much, and why. F7 again =
  yes, F6 = no. The favour menu has the answer too. The entry is a second copy of the game's own quest list (`UI_QuestTracker_C`), so the quests are not touched.
- **Water you brought:** she asks before it goes over into the Resource Storage. Water is never poured out. It comes back when the Food Storage runs low, because it is not proven that people drink from the other storage.
- **Whose it is** comes from our own daily list (made minus used since the mod came), not from the game's all-time statistics. So at first nearly everything counts as yours, and she asks more often.
- **Before the first time** she takes two pieces out and puts them back. If that fails, nothing is ever cleared (log: `CLEAR test`).
- **Not built:** selling spare goods at a stall, a page inside the Tab menu, cheap goods that are not on the list.

The proposal: Try it: `python -I tools/sim/clearout.py` scores every item of your newest test save and plays four made-up hard cases.

## Summary

When a storage is full **and something the village needs has no room**, Radslawa makes a little room: 5% of the storage, at most once a day. Before anything goes she stops making it, uses the other storage, builds, or sells.
Only cheap goods from a list you approve go without asking. They are **set aside for two days**, so you can have them back. Everything else cheap: she asks. Anything dear is never thrown away, only sold if you agree.

**Your village** (save of summer day 3, 10:00, 39 people). **Today nothing has to be thrown away.**

| Storage | What fills it | What she would do |
|---|---|---|
| **Food, 1,983 of 2,000 kg. Full** | 234 buckets of water (936 kg), 775 pies (775 kg), 214 wine (214 kg). You put all of these in by hand | Move 21 buckets to the Resource Storage. That frees the 5%, and nothing is lost |
| **Resources, 2,485 of 4,000 kg** | 354 empty buckets, 568 kg animal feed, 502 stones, 685 firewood | Nothing, there is room |

The real fix is already placed: your new Food Storage only lacks 24 planks, but it stands last in the builders' queue. It should go first. F10 also helps (+1,000 kg, only 10 planks missing).

**If the Resource Storage were full and your 468 planks had no room:**

| Item | She would | Why |
|---|---|---|
| **691 firewood** (685 by now) | **Keep 308, clear up to 383** | 308 is a week for 39 people in summer, and two Woodsheds made 264 in a day. **From autumn to spring none goes:** 691 would last 2 or 3 winter days (a guess) |
| 502 stones | Keep 348, ask about 154 | Your buildings need 328, the next F10 step 20. You brought them, so she asks |
| 101 logs | Keep all | Buildings and planks need far more |
| 244 sticks, 516 straw | Leave them | Throwing away all that is spare would free 13 and 19 kg |
| 354 buckets, 2,842 feed, 369 waterskins | Never throw away. Offer for sale if you agree | Worth 8, 16 and 32 coins each |
| Seeds, coins, tools, gifts | Never touch | |

## The rules
1. **Keep first, then judge.** She keeps a week of use (firewood by season, water and food per person), everything your placed buildings still need, ingredients for what is being made,
   the next F10 step, and at least 40 pieces. `target.<item>` in the config counts too.
2. **Stop before clearing.** Only goods nobody has made for a day. If you run that workplace yourself, she clears nothing and tells you, because it would never end.
3. **The smallest amount.** 5% of the storage, once a day. An item that frees less than a tenth of that is left alone.
4. **No back and forth.** She keeps 308 firewood, the manager only starts again below 117. Played for 30 days: 400 firewood go once. Without rule 2: 7,200 on 18 days.
5. **Not in the first two hours after loading.** The game's own numbers are still 0 then, and the builders have not reported what they need (seen in the log, 04:38).

## The score: who goes first

**Loss per kg of room = worth of a piece / weight.** The lowest goes first. It decides the order and the amount, never *which* items may go. That is your list.

| Weight | Rule | Reason |
|---|---|---|
| Price or work | Whichever is higher. One working hour at level 1 counts as 1 coin | Gathered goods cost about 1 coin per hour of work, so the price is fair there. Stones are cheaper than their work, so the work counts |
| What stays | Water counts without its bucket | The bucket goes back to the storage, as in the game |
| Season | Double if nobody can make it this season | Berries only grow in summer |
| Freshness | Less worth when half rotten, at least a fifth | It would be gone anyway. In a storage food rots at a quarter of the normal speed, so pies last about 8 seasons |
| Number | Not in the score. It decides what is spare | 691 is a lot in summer and too little in winter |

Your village: stones 1.0, firewood 1.8, water 2.3, sticks 3.0, straw and berries 4.5, empty buckets 12, pies from 61, feed 80, waterskins 128.

## Never touched, whatever the score says

| What | How the mod knows | Sure? |
|---|---|---|
| Quest, gift and named items, coins | The item table: no stall sells them (shop type 0, 181 items, all 20 gifts). There is also a `Quest` flag | Yes |
| Tools, weapons, clothes | Item category 1 and 2. Only empty buckets and waterskins may be offered for sale | Yes |
| Seeds and grain for sowing | Names ending in Seed, Grain, Seedling | Yes |
| Food and fuel from autumn to spring | The calendar, also when winter is a week away | Yes |
| Anything over 1 coin a piece | Price. Not even after a yes | Yes |
| **What you put in yourself** | Made minus used minus what is there, from the game's own statistics. It fits to the piece for 12 goods in four saves, and shows exactly the 400 cherry pies from your bag. She asks | Yes, per item |
| A plan you only have in mind, or what is dear to you | Can't be known. So she sets things aside first, and never offers again what you took back | No |

## The order of solutions

1. **Stop making it.** The manager does that already.
2. **Move water to the Resource Storage**, only what is above a week. Not the other way round: builders only look for material in the Resource Storage.
3. **More room:** the builders finish a placed storage first. She names what F10 costs and puts missing planks on the wish list.
4. **Sell** in the free part of a stall. A stall sells the same value per hour whatever it is, so cheap heavy goods leave fastest. Your food stall has 20% free: 10 to 42 buckets of water a day.
   For firewood and stones you need a second stall that sells resources.
5. **Set aside** goods from your list. Rot goes to the barn as fertilizer first (10 rot make 1).
6. **Ask** about the other cheap goods. 7. **Say so** when nothing may go: "I won't throw away good iron."

## Who decides

| | Fully automatic | **On her own from your list, else she asks (my choice)** | Always ask |
|---|---|---|---|
| Nagging | None | Rare | Every full day |
| Can you lose something dear? | Yes, the score doesn't know your plans | No: cheap, on the list, made by the village, two days to undo | No |
| Does work go on while you are away? | Yes | Yes | No |

- **Asking:** one message and a line on the needs page. Answer in her favour menu ("Make room in the storage, then.") or press **F7 twice next to the full storage**. No answer means no. She asks again after three days at the earliest.
- **No pop-up that opens by itself.** The game has a ready yes/no window (`UI_UniversalBlackPopupWindow_C`), but it would interrupt you. It was never tried. It could replace the second F7.
- **Undo:** the goods leave the storage and are written into the save data with freshness and wear, like `Goods.owe` does. "Bring back what you set aside" works for two days, as far as there is room.
  `clear_out_mode = log` brings everything back too. With `clear_out = no` nobody is there to do it, so take it back first.
- **What she says:** "There's firewood up to the rafters and no room for a single plank. I put 400 aside. If you miss them, tell me by the day after tomorrow."
  "All that water, and no room for a sausage. You carried it in, so I ask: may I pour out 21 buckets?"

## Your older rule and your new message

| Older rule | Here |
|---|---|
| Prevent, then capacity, then use or sell, delete last | The same order |
| Only from a list you approved, never guessed | The same. Weights never add an item to the list |
| Because it can't be undone | Now it can, for two days |
| New: weights, price, number, maybe ask | The score, the week that stays, and asking for everything else |

**What you would approve:** these 16 names: rot, firewood, stones, clay, water (the bucket stays), sticks, straw, berries, manure, 7 kinds of mushrooms. And the limits: a week stays, 5% a day, only what the village made itself.

## How it plugs in
- **New:** `clearout.lua` (every hour, messages, F7, `needs()`), `clearout_plan.lua` (keep, score, steps, no game access), `clearout_game.lua` (item facts, stall, statistics), `tools/test_clearout.py`.
- **Used as they are:** `World.storage`, `yesterday`, `countIn`, `Goods.take`, `put`, `Demand.all`, `Planner.target`, `needed`, `Core.village`. Items are counted by name, a few per tick, because
  the game's background thread changes the storage at the same time.
- **Small changes:** `production.lua` hands out its last `state` and what was refused only because of "storage full" with a weight of 10 or more. `spouse_game.lua` allows more than one own choice. `sites.lua` puts storages first while one is full.
  `main.lua` loads it and asks it before the spouse on F7. `needs.lua` shows its line.
- **Config:** `clear_out = yes`, `clear_out_mode = log` (then `ask`, then `auto`), `clear_list = Rot, Firewood, Rock, ...`, `clear_keep_days = 7`, `clear_undo_days = 2`.

## Proven, and what a test has to show
**Proven:** weights, prices and recipes. Taking goods out of the Resource Storage. Our own choice in the dialogue, keys, messages. The statistics above. A food stall lists exactly the 77 goods with its shop type.

| Not proven | Test |
|---|---|
| Putting goods **into** a storage from the mod. Undo and moving water depend on it | Take 2 firewood out, put them back, count. The mod can do that itself the first time |
| Taking from the Food Storage | The same with one bucket of water |
| Setting a stall's percentage from the mod (`Server_UpdateTradePower`) | Set water from 0 to 20%, look in the stall's menu, look at the coins the next day |
| Reading the all-time statistics while the game runs. The background thread writes them | Read once at night, compare with the save. Otherwise the mod adds up every "yesterday" itself |
| Winter needs twice the firewood of autumn, 273 a day for 39 people (guess) | Yesterday's use on the second winter day |
| A stall worker of level 8 sells four times as much as level 2 (guess) | Same stall test |

## Decisions for the author
1. **May she clear out things from the list without asking?** I recommend yes, after the first days in `log` mode.
2. **Is the list right?** I left out logs, because everything is made from them.
3. **Is a week enough to keep, and 5% a day?** I recommend yes. From autumn to spring she keeps all food and fuel anyway.
4. **Things you carried in yourself: always ask?** I recommend yes.
5. **May she put cheap spare goods on a free part of your stall by herself?** I recommend yes, and to ask first for anything over 1 coin or brought by you.
