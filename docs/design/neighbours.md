# The world around the village: neighbours, merchants and visitors

The approved design is `events-and-world.md`, chapter "The world around you". Status 2026-12-20, evening:

- **Ran in the game, both tests passed** (log from 16:07): neighbours and the first version of the merchants. Edwin and Falibor came, traded, and went home to the exact spot.
- **New, written and tested without the game only:** a natural place at the stall, visitors who come to buy, one of yours who visits a neighbour. In `staging/visitors/` until it is installed.

| Files | What |
|---|---|
| `neighbours.lua`, `neighbours_plan.lua`, `neighbours_game.lua` | Good and bad years. `_game` also has the list of everybody in the other villages |
| `merchants.lua`, `merchants_plan.lua`, `merchants_game.lua` | One merchant who visits |
| `visitors.lua`, `visitors_plan.lua` | People who come to buy, and one of yours who goes out |
| `travel.lua`, `travel_plan.lua` | Fetching anybody, walking in, and the way home. **All safety is here** |
| `market.lua` | The stall: where to stand, standing like a person, goods on the ground |
| `tools/test_neighbours.py`, `test_merchants.py`, `test_visitors.py`, `pretend_travel.py` | About 6 seconds each |

## The neighbours' year

- Every village is **struggling, fine or doing well**. Once per turn (a season, or about 10 days of a long one) it draws a card, after 8:00 and after the game has filled the bags. Numbers are those of `tools/sim/events_sim.py`.
- **Struggling:** purses 40% lighter, half of one kind of goods is missing. **Doing well:** purses 40% fuller, 40% more of what they are known for.
- **Help:** sell them what is missing. 150 coins at base price is the most that counts per turn. Buying and selling the same sack counts nothing.
- **Friendship** (0 to 60) grows with it. From 10 on the best friend sends 20 planks after a fire or 30 loaves when there is no food left, 20 hours later. That costs 10 friendship.
- **News:** one piece per turn, plus one thank you per village and turn. At most four lines on the needs page.
- **Names** come from the game's map page, so open it once. Until then a village is called "the village of <a merchant who lives there>".

Every change in a bag is written down with the save and counted after the call. `neighbours_mode = off` or `log` puts everything back within an hour in the game.

## Travelling merchants

Every `merchants_days` days somebody sets off between 6:00 and 9:00, stays up to 5 hours and never after 18:00. Only the clock runs while you are more than 120 m from the stall.

**Where they stand:** beside the counter and in line with it, looking the way the stallholder looks, with two things on the ground on the side away from the counter (planks from a wood village, cloth from a cloth village, otherwise baskets).
If something is in the way: the other side, then before the two corners, then the old place.
They look around every 6 to 15 seconds, turn to you within 6 m, and now and then make a rest move. The moves are the ones the game's own stallholder made in our log (`AM_Idle_Rest1_NPC`, `Rest3`).

**Which side is the front?** The stallholder's own direction counts most, then the places behind the counter, then the way in. It is always straight out of one side of the stall's box.

## Visitors

- Grown-ups **without work** from villages close enough to walk here by 14:00. Never merchants, children, waggoners, recruits or quest people. Workers stay at work.
- **How many:** 1 plus 2 per kind of open stall, times the neighbours' year, at most 8 a day. Villages that do well send more. Closed stall: nobody.
- Alone or in twos, spread from 8:30 to 16:00, at most 3 at once. They look at the goods, step to another place, and walk home with something from the stall. A struggling village buys what it lacks, if you sell it.
- **Nothing is sold here.** What they buy is what the economy already counts as visitors, the two numbers are not tied to each other piece by piece.
- **One of yours:** every second day a grown-up without work walks off to the closest village, really stands there for 3 hours, and comes back with a line about how that village is doing.

**Horses: left out.** Every character has functions for mounting, but in the dump only the player has rider animations (`Player_Rider_AnimBP`), and villagers have no step for riding. Not clearly possible.

## Everybody gets home

Before anybody is moved, their place goes into the save and into `data/travel_session.txt`. They go home at the end, when you leave (about 200 m), sleep, skip time, or the mod stops. After loading, everybody on the list goes back, and people of
other villages who stand in yours without being on it too. When the game takes somebody away while they wake up (seen once), they are fetched again, at most three times. Seven or eight borrowed people by all modules together are the limit.

## Modes and tests

Each has `off`, `log` (default), `test`, `real`. What did not pass is not used in `real`. `startTest()` and `testResult()` work in every mode.
- **Merchants**, 2 to 4 minutes: stand within 60 m of a stall, **open the trade window once and close it**.
- **Visitors**, about 1.5 minutes: stand there too, nothing to do.

| Not proven yet | What settles it |
|---|---|
| Which side of the stall is the front, and how big it is | The line `MARKET stall at ...` has all readings. Wrong side: change `Plan.front` in `travel_plan.lua` |
| The place beside the counter is free and can be reached | `MARKET the merchant stands at place 1 of 4`. Further lines: `stands 2.0 m beside the chosen place` |
| Things on the ground stay there | `MERCHANTS TEST stands at ... with 2 things on the ground, 0.0 m off their place` |
| The rest moves look right, for women too | the author's eyes |
| People without work can be fetched like merchants | `VISITORS TEST step bring`, `walk`, `home` |
| One of yours can stand in another village for hours | `VISITORS ... sets off to visit`, then `is back from`. No test of its own |

## Known gaps

- At home nobody is missing until they really stand in your village. Nobody is met on the road. Prices don't change.
- Only the first stall with somebody at work is used. Baskets are carried without a carrying animation.
- On Oxbow people may have another routine than "NPC". Then nobody travels.
- `SECONDS_PER_HOUR` is 155. In the session of 16:07 an hour took about 125 seconds, so walks are counted a little too short.
- Removing the mod: set all modes to `off`, load, wait an hour in the game, save.

## How to go on

1. Run both tests next to a stall and read the `MARKET` line. 2. A day in `real`. 3. Ideas: visitors who stop at the travelling merchant too, two helpers after a fire, meeting merchants on the road.
