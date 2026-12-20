# More than one child

Files: `families.lua`, `families_plan.lua`, `families_game.lua`, `tools/test_families.py`. Not tried in the game yet.

## What it does

- The first child stays the game's business. This module only looks at couples who already have one.
- Once a season, three hours after the season change, every couple gets a chance: 30% for the second child, 20% for the third, 10% for the fourth, less for mothers over 35, nothing from 45 on.
- **No child if:** one of them is under 18, the father is dead, they don't live in the same house, the house is full, there is an infant, the youngest is under 2, or there are 4 children already.
- Your own partner counts too. If the player character is the mother, nothing happens.
- If it happens, the mother gets a normal pregnancy of the game: 3 seasons.
- **Test mode is the default** (`families_test = yes`): it only says and logs who would get a child. Only `no` switches it on for real, because a birth can't be undone.
- On loading, every couple is written to the log with the reason why not, or with their chance.

## What we know

**Proven (saves)**
- A fresh pregnancy is exactly `IsPregnant = true` with `TimeBirth = 3`. In `dumps/run4/lv_lab.json` the player's wife has just that, and kept her job. Women who are not pregnant have 3 as well.
- Villagers age 0.25 years per season. Sex 1 is female. `ChildrenID` is a list, and other villages have mothers with two children.
- Houses hold 3 (House 1) or 4 (House 2 and 3) people. **So in practice the room at home is the limit:** a couple with two children fills the largest house until a child moves out.

**Likely (names in the dump)**
- The game has its own event that makes villagers pregnant, `CE_SetNPCsPregnancy`. It only looks up the villager and calls nothing with a result, which fits setting those values directly.
- `AddChanceForBabyBirth` does both: the chance, and the birth when `IsTimeToBirth` says so. It asks for an empty list twice, probably the children.

**Not known**
- Whether the game counts down a pregnancy of a mother who has children already. The check for an empty list could come first. Therefore the module looks again every season: if the game counts, it only watches. If not, it counts down by itself and at the end
  calls `BP_NPC_Manager_C:SpawnChild`, the same function the game uses. After that it checks that both parents know the child and adds what is missing. If no child appears, the pregnancy ends, so nobody stays pregnant for ever.

## Without the mod

The save only holds ordinary values. In the worst case a mother stays pregnant, if the game really does not count for her.

## Known gaps

- The game's journal entry "parents expecting a child" is not written.
- The dialogue with your own partner keeps its limit. `DC_HasChildren` is the likely reason.
- With long seasons everything takes long: 30 days per season means 90 days of pregnancy, as in the game itself.

## For later: choosing an heir

- `GetMaleHeirs` returns a list and asks the children for their heirs too, so grandsons count. Only living men are in it.
- `BP_PlayerCharacter_C:GetAvailableHeir` returns one heir, so the game itself picks one. How it picks is not visible.
- `BP_PlayerManager_C:SwitchToHeir(Heir, Player)` and `BP_PlayerCharacter_C:Server_SwitchToHeir(Heir)` take the heir as a parameter, and a dialogue event `DE_SwitchToHeir` exists. So a choice looks possible without replacing anything.
- `CheckHeirsAreMale(SaveGameVersion, ...)` and `AI_ChangeHeiressToHeir` look like a repair for old saves: a daughter who was the only child became a son. With several children this must be checked first.
