# Code map

Every Lua file in one line. Made by the script that builds this repository, from the first comment in each file. `_plan` is thinking without the game, `_game` touches the game.

## Shared by all modules

| File | What it does | Test in `tools/` | Page in `docs/design/` |
|---|---|---|---|
| `main.lua` | Living Village: loads the modules that are switched on in config.txt and keeps them apart | `test_main.py` |  |
| `core.lua` | Shared services for every module: log, messages, timers, settings, stored data | `test_core.py` |  |
| `world.lua` | Everything that reads or changes the village | `test_game_access.py` |  |
| `ui.lua` | Everything the player sees of Living Village, in one place: news short lines below the quests, instead of the big message at the top of the screen entry "Radslawa needs your opinion" below the quests, as long as a ... | `test_ui.py` | `hud.md` |
| `savedata.lua` | Mod data that belongs to one save | `test_savedata.py` |  |
| `demand.lua` | The village's one shared list of wishes |  |  |
| `people.lua` | Everyone who lives in the village, read a few at a time and shared by all modules that care about single villagers | `test_hardtimes.py` |  |
| `influence.lua` | The one place that changes how fast and how happy a single villager is | `test_hardtimes.py` |  |
| `actors.lua` | Borrowing a villager for a while: walk somewhere, carry something, hammer, and give them back to the game | `test_game_access.py` |  |
| `goods.lua` | Moving items and coins in and out of storages and chests, so that nothing ever vanishes or is doubled | `test_hauler.py` |  |
| `sites.lua` | Game access for buildings that are placed but not finished: their parts, where to stand, and finishing a part | `test_game_access.py` |  |
| `names.lua` | Generated from dumps/run3/CXXHeaderDump: short field name -> real name with the game's GUID suffix |  |  |
| `trial.lua` | One session that tries everything nobody has tried in the game yet, in a copy of a village | `test_trial.py` |  |

## Features

| File | What it does | Test in `tools/` | Page in `docs/design/` |
|---|---|---|---|
| `balance.lua` | Production balance: one setting for how much experienced gatherers make | `test_balance.py` | `production-balance.md` |
| `balance_plan.lua` | Production balance, the calculation: skill levels above 3 count less in gathering jobs | `test_balance.py` | `production-balance.md` |
| `bigvillage.lua` | Big villages: watches who freezes and why, helps them, lets far villagers rest, and keeps the building limit away | `test_bigvillage.py` | `big-villages-module.md` |
| `bigvillage_game.lua` | Everything bigvillage.lua reads from or changes in the game | `test_bigvillage.py` | `big-villages-module.md` |
| `bigvillage_plan.lua` | The thinking behind bigvillage.lua: who is frozen and why, who may rest, how long frames take, and how high the building limit has to be | `test_bigvillage.py` | `big-villages-module.md` |
| `builders.lua` | Builders that really build: they fetch material from the storage, walk to the building and hammer until the next part stands | `test_builders.py` |  |
| `buildplan.lua` | The builders' thinking, without any game access, so tools/test_builders.py can run it | `test_builders.py` |  |
| `clearout.lua` | Makes room in a full storage, so the village goes on working | `test_clearout.py` | `clear-out.md` |
| `clearout_game.lua` | What you see of a question: an entry below your quests ("Radslawa needs your opinion"), and a page that says what it is about | `test_clearout.py` | `clear-out.md` |
| `clearout_plan.lua` | What may leave a full storage, without any game access, so tools/test_clearout.py can run it | `test_clearout.py` | `clear-out.md` |
| `economy.lua` | The village economy: outside customers pay, the village purse pays wages, villagers shop at your stalls, and you get the tax and a share | `test_economy.py` | `economy-module.md` |
| `economy_game.lua` | The village economy, everything that touches the game: stalls, what they sold, stock, and giving a family its food | `test_economy.py` | `economy-module.md` |
| `economy_plan.lua` | The village economy, the rules: one day of purse, wages, tax, shopping and mood | `test_economy.py` | `economy-module.md` |
| `economy_walk.lua` | People who walk to a market stall near you, stand there for a moment and go on with their day | `test_economy.py` | `economy-module.md` |
| `events.lua` | Events: one deck of cards for the village | `test_events.py` | `events-module.md` |
| `events_cards.lua` | Events, the cards besides fire and feast: storm, failed harvest, harsh winter, fever, good year and mild winter | `test_events.py` | `events-module.md` |
| `events_game.lua` | Events, everything that touches the game: the game's own season events, buildings that burn or lose their roof, smoke and flames, buckets, the fire people meet at, the food and drink for a feast, crops, firewood and ... | `test_events.py` | `events-module.md` |
| `events_plan.lua` | Events, the rules: the deck of cards, how a fire grows and is put out, and what a feast needs | `test_events.py` | `events-module.md` |
| `events_test.lua` | The real test for events | `test_events.py` | `events-module.md` |
| `families.lua` | More than one child: couples who already have one can get more | `test_families.py` | `families.md` |
| `families_game.lua` | Game access for families: reading a mother and her family, starting a pregnancy, and a birth as the last resort | `test_families.py` | `families.md` |
| `families_plan.lua` | When a couple that already has a child gets another one | `test_families.py` | `families.md` |
| `forestry.lua` | The forest lives: woodcutters walk to real trees and fell them, trees grow back, and young ones are planted in between | `test_forestry.py` | `forestry.md` |
| `forestry_game.lua` | Game access for forestry: finding trees, felling them, bringing them back, planting young ones, and the woodcutter's tool | `test_forestry.py` | `forestry.md` |
| `forestry_plan.lua` | The thinking behind felling and planting, without any game access, so tools/test_forestry.py can run it | `test_forestry.py` | `forestry.md` |
| `furnishing.lua` | People make their homes nicer: a shelf, a candlestick, a better bed, bought with their own money from your storage | `test_furnishing.py` | `furnishing.md` |
| `furnishing_game.lua` | Homes, everything that touches the game: what hangs where, what a piece costs, who lives in a house, and changing a piece | `test_furnishing.py` | `furnishing.md` |
| `furnishing_plan.lua` | The thinking behind homes: what a household likes, what it wishes for next, whether it can pay | `test_furnishing.py` | `furnishing.md` |
| `hardtimes.lua` | Hard times: when food, water or firewood really run out, people get hungry, weak, sick, leave and in the end die | `test_hardtimes.py` | `hardtimes.md` |
| `hardtimes_game.lua` | Hard times, everything that touches the game: what is in storage for each need, families, and the calls that mark somebody as sick or make them leave or die | `test_hardtimes.py` | `hardtimes.md` |
| `hardtimes_plan.lua` | Hard times, the rules: how long somebody goes without, what that does to them, and who leaves | `test_hardtimes.py` | `hardtimes.md` |
| `hardtimes_test.lua` | The real test for hard times: runs by itself when hard_times_effects = test | `test_hardtimes.py` | `hardtimes.md` |
| `hauler.lua` | The hauler: carries what workplaces made from their chests to the right storage | `test_hauler.py` | `hauler.md` |
| `hauler_game.lua` | The hauler, everything that touches the game: chests of workplaces, the way to the storages, and who could carry | `test_hauler.py` | `hauler.md` |
| `hauler_plan.lua` | The hauler's thinking, without any game access, so tools/test_hauler.py can run it | `test_hauler.py` | `hauler.md` |
| `market.lua` | The market stall as a place to be: where a merchant from elsewhere and where customers stand, and standing there like a person: looking around, turning to you when you come close, a rest move now and then, goods on ... | `test_merchants.py` | `neighbours.md` |
| `merchants.lua` | Travelling merchants: a real merchant of another village sets off in the morning, stands beside your market stall (or at the fire) for some hours with goods on the ground, and goes home | `test_merchants.py` | `neighbours.md` |
| `merchants_game.lua` | Travelling merchants and the game's trade window | `test_merchants.py` | `neighbours.md` |
| `merchants_plan.lua` | Travelling merchants, the rules: who comes next and what there is to say | `test_merchants.py` | `neighbours.md` |
| `needs.lua` | The needs page: what the village is missing, why, and the easiest way to fix it | `test_needs.py` | `needs.md` |
| `needs_game.lua` | Everything the needs page reads from the game, and the page itself: a few lines in the game's own chatter list | `test_needs.py` | `needs.md` |
| `needs_plan.lua` | What to tell the player about things the village is missing, and the one easiest way to fix each | `test_needs.py` | `needs.md` |
| `neighbours.lua` | The neighbours' year: every other village is struggling, fine or doing well | `test_neighbours.py` | `neighbours.md` |
| `neighbours_game.lua` | The neighbours, everything that touches the game: the other villages, their merchants and what is in their bags | `test_neighbours.py` | `neighbours.md` |
| `neighbours_plan.lua` | The neighbours, the rules: good and bad years, what a village lacks, what its merchants carry, friendship | `test_neighbours.py` | `neighbours.md` |
| `planner.lua` | The Production Manager's thinking, without any game access, so tools/test_planner.py can run it | `test_planner.py` | `village-demand.md` |
| `production.lua` | Auto Production Manager: works out every morning what the village needs, and gives the work out so that every chain gets what it takes | `test_production.py` | `manager-complete.md` |
| `production_game.lua` | What the Production Manager reads from the game besides world.lua: how much a workplace can do in a day, what lies in its own chest, and how long the season still lasts | `test_production.py` | `manager-complete.md` |
| `repairs.lua` | Damaged building parts: finding them, what a repair costs, and the repair itself | `test_builders.py` |  |
| `roads.lua` | Roads: villagers prefer the roads you built, when that isn't much longer | `test_roads.py` | `roads.md` |
| `roads_game.lua` | Everything roads.lua reads from or changes in the game | `test_roads.py` | `roads.md` |
| `roads_plan.lua` | Where are your roads, and which way along them would be worth it? Pure thinking, no game access | `test_roads.py` | `roads.md` |
| `spouse.lua` | Your spouse runs the workplaces | `test_spouse.py` | `spouse.md` |
| `spouse_game.lua` | The spouse as production manager, everything that touches the game: who they are, what they like, and handing over a gift | `test_spouse.py` | `spouse.md` |
| `spouse_plan.lua` | The spouse as production manager, the thinking: which gift fits, and what they say | `test_spouse.py` | `spouse.md` |
| `storage.lua` | Storage upgrades: a fully built storage can be made bigger in steps, for materials | `test_storage.py` |  |
| `talk.lua` | Villagers talk to each other: a few lines of text in the game's own chatter list, with the speakers' names | `test_talk.py` | `conversations.md` |
| `talk_game.lua` | Everything conversations need from the game: lines in the game's own chatter list, the villagers' own barks, who stands or sits where | `test_talk.py` | `conversations.md` |
| `talk_plan.lua` | The thinking behind conversations: who gets along, which hand-written conversation fits, and whether a line may be shown | `test_talk.py` | `conversations.md` |
| `travel.lua` | Fetching people from another village, letting them walk in, and bringing them home again | `test_merchants.py` | `neighbours.md` |
| `travel_plan.lua` | People on the road, the sums: how long a way takes, where to walk in from, and where to stand at a market stall | `test_merchants.py` | `neighbours.md` |
| `villageadvice.lua` | What the Production Manager says when something can't work: which single thing is missing, and what helps | `test_manager.py` |  |
| `villageplan.lua` | The calculated plan for the whole village, without any game access, so tools/test_villageplan.py can run it | `test_villageplan.py` | `manager-complete.md` |
| `visitors.lua` | People from other villages who walk in, look at your market stall, buy something and walk home | `test_visitors.py` | `neighbours.md` |
| `visitors_plan.lua` | People from other villages who come to buy, and one of yours who visits them | `test_visitors.py` | `neighbours.md` |

## Tools

| File | What it is for |
|---|---|
| `run_all.py`, `run_parts.py` | Run the tests |
| `mini_lua.py` | A tiny Lua in Python that runs our real files against a pretend village |
| `pretend_*.py` | Pretend villagers, goods and travellers for the tests |
| `lua_check.py` | Syntax, and whether every name exists in a dump of the game |
| `gvas.py` | Reads save games (only reads) |
| `sim/` | Simulations of whole seasons. They need your own dump and a save |
