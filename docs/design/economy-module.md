# Economy: the module

Status: **written and tested without the game** (2026-12-20). Never ran in the game. It starts in trial mode. The approved design is `economy.md`.

Files: `economy.lua` (the day, messages), `economy_plan.lua` (all rules, no game access), `economy_game.lua` (stalls, statistics, houses), `economy_walk.lua` (people who walk to a stall), `goods.lua` (shared with the hauler),
`tools/test_economy.py`.

## Built, and left out

| Step in the design | State |
|---|---|
| 1 Market life | Built, small: after work, or without a job, up to two people walk to a stall near you, stand there for 12 seconds and go home. They say nothing |
| 2 Purses, wages, tax, paying for food | Built |
| 3 Clothes | Built as a level with an effect on mood. **You don't see it yet:** nobody knows which outfits are for richer people. The module writes that to the log once |
| 4 Wishes, treats, mood | Built |
| 6, 7 Recruiting, visible visitors, changing prices | Not built |

## Two modes

- `economy_mode = log` (default): everything is worked out from the real stalls and written to the log. No coin, no goods, no mood, no wishes. Its books are kept apart.
- `economy_mode = real`: the full thing, starting with empty books.

## One day

Yesterday is booked in the morning, in one go, about 20 seconds after the day changed:

1. **What did the stalls earn?** Read from the game's statistics of *yesterday*. Today's list is never read, because the game's background thread is still writing it.
2. The same amount goes into the village purse, as far as there is room.
3. **Payday:** a quarter of the purse, at most 100 coins each, less for whoever can already pay for their wish.
4. Everybody pays tax and food, and buys clothes or a treat. Simplest dressed first. Extra visitors buy after them.
5. What was sold leaves the storage, counted. If something is missing, the day is worked out again with what is there.
6. Your coins go into the Resource Storage, counted, like the stalls' own coins.

**Never sold:** everyday food, anything on the shared wish list, anything not switched on at a stall.
**Nothing is booked** within 3 seconds after a save, so the save and our data always fit.

## Every coin

- All amounts are whole tenths of a coin, so the books balance exactly: `purse + pockets + yours + taken along = everything that came in`.
- Checked after loading, and every day before anything real happens. If it doesn't balance, the module stops with a message.
- If your coins don't arrive, they are kept and paid the next day. Two bad days in a row stop the module.

## How the stall income is checked

| What happens | What the module does |
|---|---|
| Normal | Statistics count. The log also shows what the storage gained and what the stalls' own rates promise |
| The statistics didn't change over the night (maybe at a season change) | Takes what the storage gained, at most 1.2 times the stalls' rates |
| The statistics also counted the coins we paid you | Takes them out again |
| More than twice what the stalls can sell | Capped |

## Tax and mood

Tax 0, 10, 20, 30, 40% = mood +2, +1, 0, -2, -4. On top:
- **Can I afford it?** Up to -4 for somebody with almost nothing.
- **Did it just change?** A raise by 20 points costs 8, and a quarter of that fades per day. A cut gives up to +3.
- **What do I get for it?** +1 when nobody goes without, food lasts 3 days and two kinds of stalls are open.
- **Is this the right time?** While more than a tenth of the village goes without: -8 at 40% tax.

Clothes give 3, 5 or 8, a treat 2. The sum stays between -10 and +10 and is never carried over, so it can't spiral. Mood goes through `influence.lua`. If the Hard Times test found that the mood value doesn't work, it stays at 0.

## For other modules

- `Economy.person(id, lacks)`: coins, wage, clothes (0 to 3), last purchase, mood and the reasons in words. For conversations.
- `Economy.needs()`: the same kind of list as `HardTimes.needs()`.

## Proven, likely, guess

**Proven**
- Stall coins land in the Resource Storage and in the statistics, in tenths. Save of 2026-12-20: both say 1,144.
- Goods put into a storage by hand don't appear in the statistics: 184 stones, 516 straw and 244 sticks came in, and no list knows them. So our coins very likely don't either.
- Shop kind 4 is food.

**Likely:** 2 is clothing (every garment in the item table has it). The statistics change over at midnight. `FoodBuffer` of a house is its food in points.

**Never tried:** taking goods and giving coins from Lua, filling a house's supply, what the statistics do at a season change.

## Known gaps

- The mood numbers of the four tax questions are our own and only tested for "can't spiral", not for fun.
- A pie feeds the whole house, 100 points. If the game caps the supply of a house, part of the pie is wasted.
- If several days are skipped at once, only the last one is booked.
- The tax is a config value. A change needs Ctrl+R.
- Villagers pay the base price of the garment, so people prefer what there is most of.
