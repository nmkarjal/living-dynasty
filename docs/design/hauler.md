# Hauler

Status: **written and tested without the game** (2026-12-20). Never ran in the game. It starts in trial mode: it only writes to the log.

Files: `hauler.lua` (decides and reports), `hauler_plan.lua` (thinking without the game), `hauler_game.lua` (chests, ways, carriers), `goods.lua` (moving items and coins safely, shared with the economy), `tools/test_hauler.py`,
`tools/pretend_goods.py`.

## Is there anything to carry?

**Only while a storage is or was full.** Then it adds up quickly.

- Proven with two saves of the test village, whose Food Storage was full (1,995 and 1,992 of 2,000 kg). Between them the herbalist made 214 berries: 108 went into the storage, 106 stayed in the hut's chest.
- Dried meat, salted meat, roasted meat, fish and filled waterskins piled up the same way. Logs, firewood, fur and leather did not: the Resource Storage had room.
- The Farm Shed held the largest pile: 264 onions and 207 cabbages.
- The co-op village, with nearly empty storages, had one pile (123 sticks).
- Likely: the game never moves these goods later. Their number only went up.

So the hauler is small: it empties the chests once there is room again, for example after a storage upgrade with F10.

## How it works

- **Once an in-game hour** it looks into the chests and barrels of workplaces, one per tick.
- **Takes:** what the workplace itself makes. **Never:** tools, ingredients used there (raw meat in a Hunting Lodge), anything not on its own list.
- **Farms** have no such list in the game, so there it takes onions, cabbage, carrots, beetroot and fruit by name. Seeds, grain and flax stay.
- **Order:** what the village is short of, then nearly full chests, then bigger piles, then the shorter way. Short means: on the shared wish list, less than 3 days of yesterday's use, or food when all food is low.
- **Trips:** up to 25 kg from one chest to one storage, 8:00 to 18:00, two at once. Walking time as for builders.
- **Full storages** are skipped. It fills them to 95%, so workers can still put their own goods in. Short goods may use the rest.
- **Near you** (80 m) a villager shows the trip: the workplace's own people if they have nothing to make, otherwise a grown-up without a job. If nobody has time, it is only calculated.

## Nothing vanishes

- Goods stay in the chest until the trip is over. Then they are taken and put in one step, with a count before and after. A save in the middle never loses anything.
- What doesn't arrive goes back into the chest. If that fails too, it is written down in the save data and given back later.
- The first time only 2 pieces are moved. After two problems it stops with one message.
- Freshness is kept. If it can't be read, the pieces count as the worst of the pile, never better.

## Not proven

- Taking from and putting into a storage from Lua was never tried. The names are in the dump, and the market stalls use the same two calls.
- That a chest knows its building. If not, the closest building within 20 m counts.

## Known gaps

- Sacks of hen houses, goose houses and pigsties are not looked into.
- Only goods with a known model are seen on the back (logs, planks, sticks and so on). Berries and meat are carried invisibly until `actors.lua` gets a basket.
- If the game's production adds a piece in the very same moment as a call that failed, our count could be wrong by a piece. That is not tested for every case.
