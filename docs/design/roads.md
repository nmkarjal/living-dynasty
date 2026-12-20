# Roads: villagers use the roads you build

Status 2026-12-20, evening: the first way failed in the game. The second way is built and tested offline, **not tried in the game yet**. Written. Labels: proven, likely, guess.

## In short

- **Why they ignore your roads:** the game's walking map doesn't know that there is a road. For the map it is ground like any other.
- **The fix:** the mod tells the map where your roads are, and gives your villagers prices: a metre of grass costs as much as two metres of road. The engine finds the way, like before.
- **Nobody else is touched:** animals, guests, other villages and you walk like always. Nothing goes into the save.
- **What to expect**, worked out on a copy of your village: 41% of all ways on a road instead of 19%, and 5% longer ways. Houses without a road nearby are still reached over the grass.
- **If a step fails,** everything is taken back and they walk like before.

## What the first test showed (2026-12-20, 16:08)

| Found | Means |
|---|---|
| Most villagers walk to their goal in one go, up to 61 m, not in stretches of 25 m | The engine searches the whole way at once. So the walking map decides, and marking roads works for the whole way |
| Three villagers got our points and arrived with all points left | Their walking steps don't read `npc.Paths`. The first way (points along the road) is out. Writing the points itself worked |
| Villagers have no search filter of their own | We can give them one |
| Prices: ground 1, caves 1, animals 1, wild animals 1, water 1.25 to 64 | Three areas cost the same as ground and can mean "road" |
| A box of a road piece is 205 x 100 x 15 cm | Too narrow and too flat to use |
| Before: 33% of 187 m on a road | The number to beat |

## How it works now

1. **Area:** the first of `NavArea_Caves`, `WildAnimals`, `Animals` that costs 1 and that none of the 13 animal filters shuts out or makes dear. If all are taken, the test ends.
2. **Boxes:** every piece of road gets one box of ours, 1.4 m wide and a bit longer than the piece. It collides with nothing, it only says "this ground is a road". Two per tick, so 300 pieces take half a minute.
   It is finished only when everything is set, so the map sees it once. New roads get one within a minute, torn down roads take theirs along.
3. **Prices:** written into the engine's plain filter (`NavigationQueryFilter`), used once, and wiped again in the same moment. The map remembers the filter until the next loading. So no other filter can ever take over our prices.
   Everything except the road doubles, water too. Otherwise people would start to wade.
4. **Villagers:** their controller gets this filter (`DefaultNavigationFilterClass`). One entry per villager, once. After that the mod has no work per walk.

Why not the road's own boxes: the game has no function that makes the map look at them again (`SetCanEverAffectNavigation` can't be called from a mod here), and they are too small.

## The test (`roads_mode = test`, or `Roads.startTest()`)

| Step | What happens | Goes on when |
|---|---|---|
| watch | Only watches | 8 walks where a road would help |
| prices | Same ways searched with and without prices. Nobody uses them yet | They cost at least 1.5 times as much, and none got lost |
| mark | Boxes on all roads | All placed and read back |
| map | Same ways again, every 5 s | At least 10 points more on a road, none lost, within 90 s |
| one | One villager, changing every 20 s. First it is checked that the prices can be taken back | Their way was really searched with our prices, and they arrive |
| few | 8 villagers | 5 more arrive |
| all | Everybody, also new villagers | After 15 walks: at least 5 points more on a road than before = passed |
| failed | Boxes and filters are gone, the reason is in the log | |

The result is kept in `data/roads.txt`. With `real` and a passed test, only prices and map are checked after loading. Without one, `real` runs the whole test first.
Log: `ROADS STEP`, `ROADS map`, `ROADS RESULT`, `ROADS PROBLEM`. There are no messages on the screen.

## How sure

| What | How sure |
|---|---|
| All names, switches and functions used | Proven from the dump |
| UE4SS can write the prices, and ignores `nil` for a class, so "none" is copied from an untouched controller | Its source for our version says so. Both are read back |
| The map learns the boxes while playing | Likely: it is built while playing, and the game puts such marks on planted trees itself |
| The engine keeps a filter from its first use | From memory of the engine. Step "prices" shows it |
| Walking steps use the controller's filter | Likely. Step "one" compares the cost of a real walk with both searches |
| Long ways are still found. Dearer grass makes the search look at more ground | Guess. Steps "prices" and "map" count lost ways |
| The map isn't built again and again | Likely, the boxes never move. `ROADS RESULT` compares how often it is being built |
| Gates, fences, houses on a road | Guess: what is blocked stays blocked |

## Numbers tried on the author's village (64 walks, houses as boxes, whole ways, compared with the shortest)

| Grass counts | On a road | Way | 9 of 10 walks below | Longest |
|---|---|---|---|---|
| today | 19% | | | |
| x 1.5 | 37% | +3% | +7% | +14% |
| **x 2** | **41%** | **+5%** | **+14%** | **+25%** |
| x 3 | 47% | +11% | +25% | +94% |

## Known gaps

- Builders, foresters and the hauler use the same filter (likely: `Actors.walk` gives none of its own), but they walk in pieces of 25 m straight to the goal, so they use roads less.
- People share the road without lanes. They come from different places, so they shouldn't walk in single file. the author has to look.
- A cave or an animal area of the chosen kind near the village would count as a road too.
- After Ctrl+R with the mode switched to off, boxes and filter stay until the next loading. They do no harm.
