# Village economy

Status: **approved by the author on 2026-12-19**, all six decisions as recommended. Nothing is built. Roadmap number 7, except Hard Times, which comes right after the Production Manager.
Simulation: `tools/sim/economy_sim.py`. Sources, raw data and dead ends: `economy-notes.md`. The list of what the village needs: `village-demand.md`.

Labels: **verified** = seen in the game, a save or the dump. **Likely** = fits the data, not proven. **Players say** = from forums. **Guess** = our own assumption.

## The one-page version

You open your first market stall. Outsiders buy there, as they do in vanilla. New: that money also pays your villagers.

1. **Customers pay.** Your stall earns coins from outside, and you keep them as always. The same amount again goes into the **village purse**.
2. **Payday.** Every evening the village purse pays wages. You take a share as **village tax**.
3. **Shopping.** In their free time villagers walk to your stalls and buy food, a pie or ale, and better clothes.
4. **You earn again.** Part of everything they spend goes to you. The rest goes back into the purse and pays the next wages.
5. **The village looks and feels better.** People dress better, their mood rises, and new people are easier to win over.

You decide three things: which stalls you open, what is on sale, and how high the tax is. Wages, prices and shopping run by themselves.

**No stall, no economy.** With 1 or 2 villagers nothing changes and nothing is asked of you. In the simulation a village growing from 2 people opened its first stall with the
fifth villager, and the first wages came on day 11.

## Where the money comes from and where it goes

Coins only enter from outside. Nothing inside the village creates money. The simulation counts every coin and stops with an error if one appears or vanishes.

| Coins per day, village of 24 with 2 stalls | Amount | Who gets it |
|---|---|---|
| **In:** normal stall sales to outsiders | 512 | you, same as vanilla |
| **In:** the same amount again for the purse | 506 | village purse |
| **In:** extra visitors | 180 | half you, half purse |
| **In:** savings that villagers bring along | 45 | villagers, once per person |
| Inside: wages | 882 | villagers, from the purse |
| Inside: village tax, 20% of wages | 176 | you |
| Inside: food, treats and clothes | 643 | half you, half purse |
| **Out:** the king's tax, vendors, recruiting | your choice | leaves your pocket, as in vanilla |

**Compared with vanilla:** selling to vendors, quests, the king's tax and your normal stall income stay untouched. On top of that you get the village tax and a part of what villagers spend.

| Your stall income compared with vanilla | |
|---|---|
| No stall, or nothing for villagers to buy | the same |
| Only a goods stall | 1.1 times |
| A food stall and a clothing stall | about 1.4 times |

For that you give away more goods. You end up with about 67% of the base price of everything that leaves, where a plain stall pays 50% (players say). It's small next to selling by hand:
the 32 vendors in the Valley held about 47,800 coins together in our save (stored as 477,907 tenths, see "Test in the game first").

**What keeps it stable**
- The purse can only fill as fast as your stalls sell.
- It holds at most 400 coins per worker. What doesn't fit is lost, as in vanilla.
- It offers only a quarter of its coins per day. So it never runs empty, and wages never jump from everything to nothing.

## Wages: how do people earn just enough?

> Every villager saves for one wish, like a new shirt. They get the full wage until they can pay for it. After that the wage fades out until they have spent the money.

This works like a thermostat. Unpaid coins stay in the purse for the others. If the village earns too little for a wish, people wait longer, and the needs page tells you what would help.

| 8 years in the simulation | Wage per day | Coins in a pocket | Clothes (0 to 3) | Same village with a plain limit of 60 a day |
|---|---|---|---|---|
| 2 people, no stall | 0 | 128, their old savings | 0 | the same |
| 6 people, nothing to buy | 0 | 199 | 0 | 1,964 useless coins each |
| 24 people | 44 | 430 | 1.7 | about the same |
| 80 people | 94 | 655 | 2.8 | stuck at 1.8, fine clothes stay out of reach |
| 10 people with 12 stalls | 89 | 1,599 | 3.0 | stuck at 2.0 |

**Why not just a limit, as you suggested?** A fixed limit is too high where there is nothing to buy and too low where fine clothes are for sale. The thermostat *is* a limit, but it
follows the wish. A hard limit remains as a safety net: 100 coins a day.

**Who gets what:** equal shares for everyone with a job, half a share for mothers and old people. Children get nothing, their parents pay.

## Starting numbers

| Rule | Start | Why this number |
|---|---|---|
| Village tax | 20%, adjustable from 0 to 40% | See the tax table below |
| Food for a day | 10 coins, at most a third of the wage | People need about 30 food a day (players say, fits our co-op save). At real prices that is 7 coins of white bread, 10 of rye bread or 15 of roasted meat |
| Treat | about 80 coins, at most a quarter of the wage | Real prices: fruit pie 70, oat ale 100, meat pie 110 |
| Everyday clothes (level 1) | about 220 | Middle price of simple garments: boots 220, shirt 300 |
| Good clothes (level 2) | about 720 | Light dress 720, tunic 550 |
| Fine clothes (level 3) | about 1,310 | Noble dress 1,410 |
| A garment lasts | 30 days | Then they need wages of roughly 20, 60 and 90 a day to keep level 1, 2 or 3 |
| Savings people bring along | 0 to 300, random | So the first new shirts appear on day one and not all at once |
| Extra visitors | 10% more customers per kind of stall, at most 50% | Variety pays off, but it can't explode |

Everything counts per day, so it works with 3-day and 30-day seasons (both tested).

**Prices.** Villagers pay the game's base price. Version 1 has no bargaining and no changing prices. Later a shortage can make things up to 25% dearer, a surplus 20% cheaper.

**Tax is a real choice**

| Tax | Your coins per day | Clothes | Mood |
|---|---|---|---|
| 0% | 962 | 1.7 | +7 |
| 20% | 1,151 | 1.7 | +4.5 |
| 40% | 1,302 | 1.0 | slightly below vanilla |

**Clothes.** A purchase takes one real garment out of your storage. Only things you have put on a clothing stall's list are for sale, so nobody buys your own armour. The villager
then switches to a better-looking outfit, which the game keeps per season and job. Worn-out clothes have to be replaced, or the person goes back one level after about a week. Nobody ever
ends up worse dressed than in vanilla.

**Locals first.** Waiting villagers get new garments before outsiders do. Without this rule outsiders bought nearly everything, and after 8 years almost nobody was better dressed.

**How fast does it feel?** An in-game day takes about 45 minutes. In a village of 24, 17% wear new clothes on day 1, 46% on day 3 and everyone by day 36.

## Taxes, mood and talk: like in real life

The author's rule (2026-12-19): taxes affect mood and conversations, and they do so for the same reasons as in real life. So it's not just "20% tax = minus 3 mood". People ask themselves four questions:

| Question | Feels fine | Feels bad |
|---|---|---|
| **Can I afford it?** | After tax there is enough for food and the next wish | The tax takes what they need. Poor people feel the same tax much more than rich ones |
| **Did it just change?** | The same for weeks, people are used to it | A sudden jump. It hurts right away and fades over some days. A cut gives a short good mood |
| **What do I get for it?** | Full storage, a warm house, a well, a market, builders at work | The village is falling apart and the money is gone |
| **Is this the right time?** | Good harvest, festival | Hunger, a hard winter, after a fire. High taxes then make people angry, a tax cut makes them loyal |

Simple rule for the first version: start from the tax level, then make it better or worse by these four. At the default 20% in a village that runs well, people barely notice it. The needs page shows the
reason in words, for example "High tax during a food shortage: -8".

**People talk about it.** The same reasons go to the conversations, so a complaint always fits what really happens:
- After a raise: "A third now? My grandfather paid a tenth and complained about that."
- When it's worth it: "Say what you want about the tax, the new well is a blessing."
- A poor and a rich villager: "You can laugh, you have two pairs of boots."
- Friends and couples moan together, rivals disagree on purpose.

**Opinions spread a little.** If many in the village are angry, the others catch some of it. That can be one small rule later, not in the first version.

Not simulated yet: the simulation only used the tax level. The four questions have to go in before this part is built, to check that a bad mood can't spiral.

## Food variety and mood

The author's rule (2026-12-19): people appreciate variety, like in real life. The Production Manager already aims for it. The effect on mood belongs to the needs page and Hard Times step:

| Kinds of food the village had lately | Mood | What people say |
|---|---|---|
| 1 | a little worse each day, down to a limit | "Meat again. I dream of bread." |
| 2 to 3 | normal | nothing special |
| 4 or more | a small, lasting bonus | "Fish on Friday, pie on Sunday. We live well here." |

- It counts the last several days, not one meal. One day of plain food annoys nobody.
- **Being full always matters more.** One kind of food and a full stomach beats five kinds and hunger. Nobody gets sick or leaves only because the food is boring.
- The needs page gives the reason and the easiest fix: "Only meat for 6 days. A field with cabbage or a fishing hut would help."

The numbers are not simulated yet. Vanilla has no such rule as far as we know.

## Recruiting and growing

**Vanilla:** recruiting costs no coins. You need someone who likes you enough, and dynasty reputation. The dump shows that the check counts your working villagers and reads a table of
required reputation. So each extra worker likely needs more. Homes and the building limit of your village stage also slow you down.

That stays, and it is always free. So you can never get stuck. The economy adds:

- **Moving money (optional).** You pay someone who is undecided, instead of talking to them for days. Price: (200 + 40 per villager) times a mood factor, from 0.5 in a very happy village to
  1.5 in an unhappy one. With 5 villagers that is about 440 coins, with 20 about 950. The newcomer keeps the money and spends it in your stalls.
- **A good name.** Happy villagers (mood 50 or more) slowly raise your reputation: half a point each per day, at most 20.
- **A bad name.** When somebody leaves or dies of neglect, you lose 10 or 25 points.

**Why it can't snowball:** the price rises with every villager, and each one still needs a bed, food and the vanilla reputation.

| From 2 to 25 villagers | Days | Paid |
|---|---|---|
| Vanilla way only | 69 | 0 |
| With moving money | 32 | 11,600 |
| With moving money, very happy village | 31 | 9,600 |

Nobody went hungry in any of these. The speed of the vanilla way is a guess, so only the comparison counts.

## Hard times

The game should bite a little, but always fairly. If someone gets too little food, water or firewood, this happens step by step:

| Step | Relaxed | Normal | Hard | What you see |
|---|---|---|---|---|
| Warning | storage below 3 days | same | same | Message and a red entry on the needs page, with the reason |
| Hungry | day 1 | day 1 | day 1 | Mood falls as in vanilla, people complain |
| Weak, works 25% slower | day 3 | day 2 | day 1 | Message with names |
| Sick, works 60% slower | never | day 4 | day 3 | Person is marked sick |
| Leaves the village | never | day 6 | day 4 | "Lech left because he was hungry for 6 days" |
| Dies | **never** | day 12, at most 1 per season | day 8, at most 3 per season | Message with the reason |

**Fair by design**
- **Never while there is food.** The counter only rises if the storage was really empty. If someone is hungry next to a full storage, that is our bug: they are fed at once and it goes in the log.
- **Weakness never slows the people who make food, water or firewood.** Otherwise hunger would feed on itself. They also leave last.
- People recover twice as fast as they weaken.
- At most one person a day and a quarter of the village per season can be lost.
- Villages of 5 people or fewer always get the Relaxed rules: nobody falls sick, leaves or dies. Children are never harmed.
- No visitors come and nobody joins while people go hungry.

| Simulated neglect | Relaxed | Normal | Hard |
|---|---|---|---|
| 24 people, food work neglected for 2 years | 24 stay | 7 leave | 6 leave, 4 die |
| 24 people, no harvest for a whole 30-day season | 24 stay, very unhappy | 10 leave, 1 dies | 6 leave, 5 die |
| 24 people, no harvest for a 3-day season | no harm, the storage lasts | same | same |
| 2 people, no food for 3 years | both stay, weak | same | same |

In every case nobody was short of food any more 4 to 10 days after the player reacted or the harvest came back, and the mood returned to normal. The village is smaller, not lost.

Vanilla has its own rule: players say villagers leave when their mood reaches -100. It stays as it is and isn't in the simulation. The warnings help against that too.

## Safety rails

| What goes wrong | What happens |
|---|---|
| No stall, or it burns down | Wages fade out, people keep clothes and savings. Vanilla continues. All good again once a stall is back |
| Stall, but nothing to buy | Wages stop by themselves. Needs page: "Your villagers have 1,200 coins and nothing to spend them on" |
| Poor village | Low wages, simple clothes. Food is never tied to coins |
| You ignore everything | Like vanilla with a few extra coins |
| Too many stalls | Purse and pockets fill up, the rest is lost. No flood of money |
| A shopper gets stuck | The purchase is booked before anyone walks. After 90 seconds the villager goes back to vanilla |
| Module switched off or removed | Purses disappear. Coins you already have, goods and villagers stay |

**Eating is never tied to money.** Vanilla hands out the food as always, the coins only follow. A pie from the stall replaces a normal meal, so shopping never empties the food storage faster.
This was tested with 20 random seeds in 15 different villages, with Hard Times off: the economy never made a village hungrier than vanilla, and the player never had fewer coins. (That holds as
long as a stall pays at most the base price, see "Test in the game first".)

## Needs page

There is **one list** for the whole village, described in `village-demand.md`. The economy doesn't build a second one. It does two things with it:

- **It adds wishes (level 4):** item, number, "wanted by Lech and 4 others", and the coins they have ready. A wish only goes on the list once someone can pay for at least half of it. So the
  Production Manager never makes clothes nobody can buy.
- **It reads shortages:** nothing the list marks as short is sold to villagers or extra visitors. That includes materials for buildings you have placed.

**What the page shows for wishes**, example:

> **Clothing.** 9 villagers want everyday clothes, 4 can pay now.
> *Easiest way:* your Sewing Hut can make boots, you have the leather. Give it one more worker.
> *Later:* linen shirts need flax, so a field and a loom.

**How "easiest first" is worked out.** The game's own tables say which building makes what, from which ingredients, and what must be unlocked (names below). The mod follows the
ingredients backwards and compares the ways to the goal:
1. fewest new buildings,
2. then fewest new workers,
3. then nothing that is still locked,
4. then cheapest ingredients.

Things already in storage count as done. So for food, a hunting lodge wins (one building), while bread needs a field, a mill or barn, and a kitchen. Only texts and icons are written by hand.

## What you see, and what is only calculated

| Near you | Far away |
|---|---|
| Up to 3 shoppers at once walk to the stall in their free time, stand at the counter, say a line and walk home | Only numbers, once a day |
| New clothes appear the next time the person gets dressed, in the morning | The same |
| One message in the evening: "Market day: 512 coins from outside, 176 tax, 3 new outfits" | The same |

Free time is there: villagers already stand together in silent talks and sit on benches for minutes (verified). Walking them somewhere and sending them back to work also works (verified).
Visitors from other villages become visible later. The game sends a herald to your village already, so a way in seems to exist.

Cost: one small calculation per in-game hour and one per day. For co-op, the host calculates and the coins go into the shared storage.

## Connections

- **Production Manager:** makes wished goods when levels 1 to 3 are covered, and decides what goes on sale.
- **Conversations:** speakers know their last purchase, wage, tax and worries. "Did you see Radslawa's new dress?"
- **Events:** a fire closes a stall, a festival doubles the treats, a failed harvest starts Hard Times.
- **Other villages (number 6):** richer neighbours send more visitors. A market ranking can use the real coins of the vendors in each village, so you can see when you overtake them.
- **Forestry, hauler, builders:** nothing special, they work with the same list.

## Borrowed from Bannerlord and RimWorld

| From | Taken | Left out on purpose |
|---|---|---|
| Bannerlord | Villages feed the market, money comes from trade outside, richer places attract more. Growth is slowed by its own needs: a bigger village needs more food and beds. Later: prices move with shortages | Wars and raids that ruin trade, caravans you can lose, workshops you micromanage |
| RimWorld | Mood with a visible list of reasons ("new shirt +3, high tax -2"). Wishes grow with success: poor villages are happy with food. "Do until you have X" | Danger that grows with wealth, mental breakdowns, dozens of small needs |

What these games do is taken from forums and wikis.

## Build order

Each step is fun or useful on its own.

0. **Measure first** (one short game session, see below). The numbers depend on it.
1. **Market life.** Villagers visit your stalls in their free time and say a line. In the evening a message shows what the market earned. Nothing in the game changes. *Smallest fun version.*
2. **Purses, wages, village tax**, and paying for food.
3. **Clothes.** The big visible reward.
4. **Wishes on the needs list**, treats and the mood bonus.
5. **Hard Times** with the three levels. Doesn't depend on 1 to 4, so it can come earlier.
6. **Recruiting:** moving money and reputation.
7. **Visible visitors, other villages, changing prices.** Together with roadmap 5 and 6.

If you only want 80% of the feeling: steps 1 to 3.

## What the game already has

| For | Name in the game | Status |
|---|---|---|
| Stall and its sales list | `BP_Building_MarketStall_C`, `CurrentTrade[]` with `NumberPerHour`, `ShopType` | verified live |
| Every item earns the same per hour | price times rate was 4.47 for all 8 goods at 10% each, so 44.7 base coins per hour at 100% (Diplomacy 2) | verified live |
| **Stall coins go into the Resource Storage**, and the daily statistics count them | `ResourceStorage_Data`: `Coin 141`, `TodayProduction`: `Coin/141/0` (very likely tenths, so 14.1 coins) | verified in the save of 14:32. So we can read stall income without a hook |
| Outfits are saved per villager, job and season | `PresetsIDs` in `BP_BaseCharacter_C` and the save | verified in saves |
| Change an outfit | `SetMeshesFromPreset`, `SetCasualClothes`, `SetProfessionClothes` | in the dump, not tried |
| Dress people by wealth | `BP_NPC_Manager_C:GetPresetByProfessionSeasonWealthCharacterType`, `FilterByWealth`, `BP_NPC_C.Wealth` with 4 levels | in the dump. In our saves every villager in a normal village has level 0 |
| **Unused outfits** | 32 male (`MP_050`, `MP_054` to `084`) and 18 female (`FP_091` to `108`) outfits are worn by nobody in our five saves | verified. That they are the rich outfits is a guess |
| Mood | `IncreaseMood`, `TargetMood`, `Events.Mood` | in the dump, not tried |
| Who eats what | `ConsumeNeedByPeople`, `UpdatePeoplesNeeds`, and the page `PeopleNeedBox` in `UI_Book_Management_C` | in the dump, we leave it alone |
| Recruiting | `DC_ReputationRequirement` (counts `L_WorkingPopulation`), `DC_AffectionLimit`, `DE_Recruit`, `IncreaseAffection`, `IncreaseDynastyReputation` | in the dump, not tried |
| Sick, leaving | `SetIsSick`, `NPCWorkingSpeed`, `AI_GetOut` | in the dump, not tried |
| Recipes for the needs page | `DT_Production_*` (what a building makes and how fast), `DT_CraftingRecipes` (ingredients, unlocks), `DT_ListOfBuildings` | in the dump |

**Missing, so ours:** purses, wages, village tax, shopping trips, wishes, the Hard Times counter, the page itself. Our data is stored per save, outside the save file.

**Rule from the crash:** production and trading run in the background. We never hook them, we only read the results.

## Test in the game first

1. **What does a stall really pay?** Very likely half the base price, as players say. The game seems to store coins in tenths: 141 stored means 14.1 coins, and half of the 29 base coins of
   goods sold is 14.5. Other signs: 29 of 32 vendors hold a stored amount ending in 0, and Longhouse describes the same 1 to 10 rule (for an older version). Found by whoever merges it when
   checking this design. *Still to confirm:* compare the coins the game shows you with the number in the save. **When building: prices are in whole coins, stored coins in tenths.**
2. Is the wealth level of the 50 unused outfits above 0? Put one on a villager. Does it show, and does it survive saving and loading?
3. Do coins we add to the Resource Storage stay there? Does the game count them as stall income? (Then we must subtract them.)
4. Does a mood bonus stay, or does the game overwrite it?
5. Read the reputation table, and how much someone must like you. Does `IncreaseAffection` work on a recruit?
6. Make one villager sick and let one leave. Does that look right, and can it be undone?

**If number 1 turns out differently after all:** the rules still hold. The simulation ran with stalls paying 25%, 50%, 100% and 500% of the base price. Wages in the village of 24 only moved between 32 and 54
coins. At 500% the purse's surplus has to top up your part of local sales. Even then you can trail vanilla for a while (9% at worst), because villagers pay less than outsiders would.

## What the simulation broke

| First idea | What happened | Now |
|---|---|---|
| You pay the wages | Poor village: you lose 144 coins a day. Normal village: you keep 341 instead of 789 | Customers pay, through the purse |
| Wages appear from nowhere | 264 coins a day for you without a single sale | Coins only come from outside |
| No coins, no food | A village without a stall starves completely | Food is never tied to coins |
| Fixed wage until the purse is empty | Wages jump between everything and nothing | A quarter of the purse per day |
| No limits | 63,000 coins in every pocket | Thermostat and a full purse |
| Wages stop at a fixed sum | People had money, but no wage, so they never bought again. Stuck | The wish decides |
| Treats on top of meals | 22 more hungry days than vanilla in a starving village | A treat replaces a meal |
| Outsiders first | Almost nobody got new clothes | Locals first |
| Visitors follow wealth | Storages emptied, 60% more goods gone for the same income | 10% per kind of stall, at most 50% |
| Weakness slows everyone | Starving village on Hard: 166 hungry days and 8 people left | Not for food work: 115 and 13 |

**Limits of the simulation:** it is a simple model. Food, water and building speeds are guesses, people are all alike, and nobody plays cleverly. It shows that the rules don't break. It doesn't
prove that the numbers are fun.

## Decisions for the author

**All six approved on 2026-12-19, as recommended.**

1. **Do customers pay the wages, not you?** Recommendation: yes. You can never go broke from your own villagers.
2. **Village tax: 20% to start, adjustable from 0 to 40%?** Recommendation: yes. At 30% and more people get unhappy.
3. **Which level is the default for Hard Times?** Recommendation: Normal. People leave when neglected, and at most one can die per season after 12 days. Relaxed has no deaths.
4. **Moving money as an optional shortcut for recruiting?** Recommendation: yes, next to the free vanilla way.
5. **Clothes as three levels with ready-made outfits, instead of dressing people piece by piece?** Recommendation: yes. Much less work, no menus, and it shows just as well.
6. **Can Hard Times (step 5) come before the rest of the economy?** Recommendation: yes, after the Production Manager. It is small, and it gives the needs page a purpose. The rest stays at number 7.
