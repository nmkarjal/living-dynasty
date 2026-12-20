# Forestry

Files: `forestry.lua`, `forestry_plan.lua` (thinking), `forestry_game.lua` (game access), `tools/test_forestry.py`. Not tried in the game yet.

## Felling

- **The logs still come from the game.** The logs made yesterday are today's debt to the forest, spread over 8:00 to 18:00. A tree pays 2 (birch), 3 (pine) or 4 (maple) logs, or more if 8 trees per woodcutter would not be enough.
- **Near you** (80 m): at most 2 woodcutters at once walk to a tree, chop for 15 s, and it falls away from them. They cut it up, and carry logs back to the woodshed. The trunk is removed then: the game would keep it for ever, and it would be free logs.
- **If the game's own woodcutter chops a tree,** that tree falls after 12 s. We only finish it.
- **Far away** trees go one at a time, at least 90 m from you, without a falling trunk. This also catches up when the visible ones can't manage all.
- **Protected:** 10 m around buildings, 20 m around houses, 35 m around your own house, 60 m around buildings of other villages, and everything the game calls a restricted area. A tree needs 3 others standing within 15 m. Trees somebody planted are never felled.
- **The forest is never emptied :** within 15 m of any tree at most a quarter may be missing (`forestry_most_missing`). The woodcutters use trees up to 120 m away. Calculated over two months with two
  woodcutters and 330 trees: at least 74% keep standing, and half of them in the barest spot. Without the limit it was 46%, and some spots were completely bare. It costs no logs, because those come from the game.
- **No stumps :** a stump is hidden once the trunk is cleared. Only the picture changes, the game still knows about the tree, so without the mod the stump is back after loading.
- Nobody fells while you stand where the tree would land.
- **Watching never costs output:** if the next log makes no progress for 1.5 hours while somebody is on the way, the trips stop and you are told.

## Growing back

- A felled tree stays in the game's own list of felled trees, with a countdown in seasons. It is set so that it ends on the first season change after 21 days. So trees come back without the mod too.
- With seasons of 3 days that is almost exact (the game's own value of 7 seasons is the same 21 days). With long seasons it would be late, so the module brings the tree back on day 21, when you are more than 50 m away.
- **Built over :** before a tree comes back, and all the time before that, the mod checks the spot. Within 2.5 m of a building's walls, on a field or on a road you built: the tree is gone for good, also when the
  building is torn down later. Should the game bring it back anyway, it is removed again the next day.
- Something else in the way, like a cart, a fence or a person: next try the next day. For that the mod asks the game's own `CheckFoliageForAvailableSpace`, and only believes it when it said "free" right after felling.

## Planting

- For every third felled tree a forester plants a young one, when no logs are owed.
- Place: 3.5 to 12 m from a random older tree, and never closer than 3.5 m to any tree or stump (Poisson-disk). So groups stay groups. Same species as the older tree.
- Not within 14 m of buildings (houses 18, yours 20, other villages 60), 5 m of fields, 4 m of your roads, 5 m of the old roads.
- Full grown after 21 days. The game's own growth countdown is set as well, as a fallback.
- At most 60 (`forestry_planted_max`), because each one is an extra object for the game. The trees that grow back by themselves have no limit.

## Performance

One search every 10 seconds at most. The forest around one woodshed is read once a day, 40 trees per tick. 20 woodcutters with 500 logs a day ran fine in the test.

## What is proven, what is not

| | |
|---|---|
| **Proven in the game** | Tree search, `ReplaceFoliageInstanceToAdditionalStage` with the player as cutter, planting, the calls that make a planted tree visible, both surviving a save. Seedling names `BirchTreeD`, `SpruceTreeC`, `MapleTreeD`, `MapleTreeE` (real saves) |
| **Likely** | The same felling call with a villager as cutter. `ReplaceFoliageInstanceToEmptyInstance` for quiet felling (if it fails, the proven call is used) |
| **Guess, checked after the call** | Hiding a stump with `UpdateInstanceTransform`. `MoveFoliageInstance(tree, index, true, -1, true, ...)` for a tree that was built over. Proven by the save and the game on 2026-12-20: `true` takes away, `false` puts back. The old note was the other way round: `MoveFoliageInstance(..., true, ...)` means "up" (if it fails, the game's countdown does it). The axe in the hand comes from the item table (otherwise a hammer). The chopping animation is picked from the axe's own list by name and length, the whole list is in the log |
| **Guess, not checked** | Switching off the trunk's crown collider protects people. Quest trees are covered by the game's restricted areas |

**About the vanilla woodcutters:** `dumps/run4/test_log.txt` has no WORKER line, so in that session nobody near the recorder held an axe or had a tree as target. In all earlier logs they only planed wood. From the names in the dump: the game picks a random
tree from a list at the building (`FoliageTargets`), checks tool and work intensity, and goes to a workbench if it finds nothing. So their visits are rare, and own trips are needed.

## Known gaps

- Planting only happens while you are near, because the height of the ground is measured next to the forester. Felling and growing back don't depend on you.
- Planted trees are never felled. When 60 stand, planting stops.
- A trunk that you cut up before the woodcutter does gives you its logs, 2 to 4 per tree.
- After sleeping, the debt is at most one day of logs.
