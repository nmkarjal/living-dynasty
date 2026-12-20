# What we know about the game

From UE4SS dumps of Medieval Dynasty 2.7.0.3, our own saves and logs. Newest first.

## The trial session (2026-12-20, from 16:07, version 0.9.0), what works in the real game

- **Works:** endless hammer swing (no T-pose, only the villagers' voices interrupt it for a moment), part damage and repair, flames, storm on a roof, giving and taking goods, mood and speed, changing foreign merchants' bags, fetching a merchant from 200 m
  away, trading with them in your village, sending them home (0.1 m from the old place), shelves and candlesticks on inner walls, swapping beds, chests and fireplaces, the calculated plan with a menu of 8 dishes, the question about a full storage with F7.
- **Villagers walk to their goal in one move** (`38 m long, goal 38 m away`), and normal villagers don't read `npc.Paths`: our points stayed in the list. So roads have to work through the cost of the ground.
- **Empty hands are an item:** `BP_HoldableItem_Hands_Main_C`. "Holds something" is not enough to know that somebody has a tool. Because of that nobody got a hammer.
- **Who sits can't be borrowed:** `npc.Sitting` is true, they stay seated in the air and never walk. Now they are left alone until they get up.
- The controller's focus decides where somebody looks. Turning only the body did not last.
- **One hour in the game is about 125 real seconds**, measured without breaks (16:09 to 16:28). The older number, 155, had pauses in it.
- Other villages' people are switched off beyond about 100 m (`ticks=false, stage=4`) and wake up within a second near the player.

## Water, firewood and planks in the statistics (2026-12-20)

- The game counts every drink. Between two saves 50 uses were exactly 5 buckets, so a bucket counts ten times. The manager and the needs page divide by that now.
- Planks, logs and sticks are in the game's list of fuel: 2000 planks raised its number for firewood by 10,000. People may burn them when firewood runs out (likely).

## MoveFoliageInstance: true takes away, false puts back (2026-12-20)

- Our first try used it the other way round. "Bring back" did nothing, "remove for good" put maple #2069 back at once, inside the new Excavation Shed. The save agrees (`LandscapeData`, strings `index kind component seasons
  UpOrDown ? RemoveForever`): felled = tree 1, stump 0; stump dug out = both 1, for ever, seasons -1. Fixed, not seen in the game yet.

## How villagers walk, and why they ignore player roads (dump and save, 2026-12-20)

- About 20 walking steps in their routine. Each goes to the first point in `npc.Paths`, or else straight towards the goal, a stretch at a time. Only `BP_NPC_C:SetPath` fills that list, from the map's old roads.
- Player roads are straight pieces with two ends and no data for walking. All 55 pieces of the test village can be read (`BP_DataManager_C.ListOfRoads`).
- **UE4SS arrays:** reading a place past the end of a game array adds an element to it. Always check `#array` first.

## Decorations lift the mood (save of 2026-12-20)

- Mood of 22 of 24 villagers fits exactly: house + 2 x skill level at work + 0.5 x decorations in the house, at most +10 (20 pieces). So the game rewards furnished homes by itself.
- Wall pieces: `UpdateDecoration(place, true, name)` on the wall. Beds, fireplaces, chests: `UpdateVariation(true, 0 to 2)`. Neither takes material (dump). Details: `docs/design/furnishing.md`.
- The game's names for metal are `Iron`, `Copper`, `Tin`, `Bronze`, and `OreCopper`, `OreTin`, `OreIron` for ore. Our advice on the needs page used wrong names until 2026-12-20.

## The quest list and the game's yes/no window (dump, 2026-12-20)

- Quest list: `PC_Player_C.UI_PlayerHUDReference.UI_QuestTracker` (`UI_QuestTracker_C`). Inside: `VerticalBox_1` holds `ChapterVerticalBox` and `QuestVerticalBox`, each with an icon, a title (`txt_QuestName`) and a box of goals. The goal
  lines are widgets of their own (`UI_QuestTracker_GoalSlot_*`, text in `txt_GoalText`). We add a second tracker to `VerticalBox_1`. Not seen in the game yet.
- Tab menu: `UI_Book_C` with seven fixed tabs (`UI_Book_MainTabs_C`). A page of our own would need its own buttons, mouse and controller handling.
- Yes/no window: `UI_UniversalBlackPopupWindow_C`. It takes over the controls through the game's panel system, so opening it from a mod could leave the player stuck. Not tried.

## The crash of 05:15 (2026-12-20), proven

- UE4SS symbols: engine tick > our delayed Lua function > `call_ufunction_from_lua`. The game frame `2f6c010` is exactly `Character:PlayAnimMontage` (function address in the object dump minus the module's base).
- At 05:15:34.08 the mod had to load the hammer again ("Asset loaded"), because nobody had hammered since 04:57. So the game had cleared it from memory, and the swing with it. Our old code still kept the swing and played it.
- **Rule: never keep an asset or class of the game in a Lua variable for later.** Keep its path and look it up again. Only `Default__...` objects of `/Script/` and things that are checked with `Core.isValid` right before use may stay.

## Why builders stood with their arms out (2026-12-20)

- **The swing was gone.** The mod looked up the animation once and kept it. From 04:32 on, half an hour later, 22 of 25 checks said "plays nothing": most likely the game had cleared it from memory. Now it is found by its path
  each time.
- **Between two swings** too (the author saw it at 04:47, while all 28 checks said the swing plays). Villagers have no pose for holding a tool. Starting the next swing 350 ms early did not cover it. Now the swing's section follows itself
  (`Montage_SetNextSection`), the swing starts before the hammer is in the hand, and the hammer goes first at the end. Not seen in the game yet. The log says `moves repeat without a gap`, or that they don't.

## Builders and storages (2026-12-20)

- Up to 04:43 the builders had finished 131 parts, all of them of houses: they took the oldest building first, and other buildings were always newer. Now a new storage comes first when that kind is 95% full, and with several
  builders one always works on something that is not a house.
- `World.storageBuildings` also counted storages that were still being built, so builders fetched there (seen by the author). The goods themselves came from the shared village storage, nothing was lost. Now only finished ones count
  (`BuildingConstructed`).
- The author put 2000 planks into the storage at about 04:45. At the next hourly check (04:45:56) both Woodsheds went from 65% planks and 35% logs to 100% logs, because 67 logs were still missing.

## Products have to be switched on per season (2026-12-20)

- A product nobody ever used has no active season. With a percentage but no active season **nothing is made**: both Woodsheds stood at 70% planks for three working hours and made none. In three saves every product that
  works has `Seasons = true` for all seasons it can be made in. `PC_Player_C:Server_UpdateProductionActiveSeasons(building, index, four booleans)` sets it. Built in, not seen in the game yet.
- **Axes:** each Woodshed has one in use (`ToolsBuffer`, 150 points when new) and a spare in its chest.
- **Copper:** an Excavation Shed digs it anywhere (0.105 per hour and level, a Mine 0.378). In the test save two traders about 900 m away sell 22 and 85 ore, one of them also 10 copper axes for 220 coins each.

## The dialogue window (2026-12-20)

- **Our own choice can be added** to the list of choices: a `UI_Reply_C` in `PlayerResponseVerticalBox` of `UI_Dialogue_C` (seen by the author). With a connection to the window (`OwnerWidget`) and a copy of another choice's `ReplyNode`
  it can be picked like the others (proven), and the game then does what the copied choice does.
- Choices have numbers: 336 favour, 350 kingdom, 320 [Romance], 340 "Actually, never mind..." (back to the first menu).
- **Never change a text inside a struct that was copied from the game:** UE4SS changes it in place, and the copy shares it with the original.
- The gift table `DT_Gifts` can be read, with points per personality. Personality 2 is Free Spirit.
- "Gift given" once per season is proven: it was already set in the test save, and she refused another one in the game's own window.
- **Putting items into a bag works:** `AddItemToInventory` (three gifts), and so does taking one out again.

## Big villages (study, 2026-12-20, `docs/design/big-villages.md`)

- **The building cap is one number,** already at 1000 in the test save. No fixed cap on villagers found. The same number probably also moves the goals for Village, Town and City (likely).
- **Your own villagers stay active when you're far** (seen up to 404 m), people of other villages sleep. Villagers who freeze on the way to work are reported by players, the cause is unknown.
- **The game keeps ready lists** of all buildings and villagers per village: `BP_DataManager_C.ListOfBuildings` and `.ListOfNPC`. The mod uses them after comparing them with a real search.
- **The game listens to F5 and F9** (`InpActEvt_F5`, `InpActEvt_F9` in `PC_Player_C`): quick save and quick load according to a developer.

## A villager's workplace (2026-12-20)

`BP_NPC_C.Building` is the workplace during work and **the house after work** (proven in `dumps/lab/lab.log`, 14:17 to 14:29, for example Drogoslawa: Woodshed, then House_2). The workplace itself should be
`BP_RelationsComponent.WorkPlaceReference` (from the dump, not seen live yet). The mod asks `World.workplace`.

## Time, other villages and events (design study, 2026-12-20, `docs/design/events-and-world-notes.md`)

- **One in-game hour lasts about 155 real seconds** (our log: 12:00 at 01:22:55, 13:00 at 01:25:35, 14:00 at 01:28:08).
- **Merchants** keep exactly the same coins and goods within a season. They were new after the one season change we have saves for.
- **Waggoners** never move, other villages have the same buildings and people in both seasons. A trader of rare goods does change villages.
- **The price function `CalculateItemTradePricePerUnit` must never be hooked:** stall trading calls it too, probably on the background thread.

## Verified in the running game (probe, 2026-12-19)

First reading, 02:28, in the Valley test world. Every NPC was more than 100 m from the player. Active workers were read at 13:32, see above.

| What | Live name |
|---|---|
| NPC actor | `BP_NPC_C` (`/Game/Blueprints/Characters/BP_NPC`), parent `BP_BaseCharacter_C`, native parent `CharacterBase` |
| AI controller | `AIC_NPC_C` (`/Game/Blueprints/Characters/AI/AIC_NPC`), also reachable as `BP_NPC_C.AINPCReference` |
| Brain | `BehaviorTreeComponent` named `BTComponent`. Longhouse's BrainComponent approach targets the right thing |
| Blackboard | `/Game/Blueprints/Characters/AI/BB_NPC` |
| Workplace | `BP_NPC_C.Building`: direct reference to the building actor, e.g. `BP_Building_Barn_C`. Set on 47 of 151 NPCs |
| Identity | `ID` ("NPC_R_F050", same format as the save's `NPC_ID`), `BehaviorTreeName` |
| Working state | `IsWorking`, `IsInActivity`, `ProfessionState`, `WorkSlotIndex`, `StartWorkingTime`, `StopWorkingTime`, `AI_Task`, `FieldTask`, `ProfessionData` |
| Work animation | `WorkMontage`, `WorkStateLoops` (2), `CurrentWorkStateLoop`, `WorkPlayRate`, and events `WorkMontageLoaded`, `WorkLoopsFinished`, `WorkMontageComplete` |
| Other animation | `ActivityMontage`, `BreakMontage`, `ToolActivity` |

Blackboard keys: `TargetLocation`, `LookAtTarget`, `LastLookAt`, `Player`, `Animal`, `Item`, `Furniture`, `SelfActor`, `NPCBehavior`,
`CurrentNPCBehavior`, `Task`, `CurrentTask`, `TaskState`, `ResourceState`, `CurrentResourceState`, `DailyCycle`, `Talk`, `Seeds`,
`WorkRadius`, `Follow`, `QuestBlocking`, `RotateToPlayer`, `IsLoadGame`, `Optimization`, `LastTimeOfDayCheck`.

**Vanilla has its own distance system.** `BP_NPC_C` has `NoneOptimization`, `CloseOptimization`, `MediumOptimization`, `FarOptimization`,
`OnOptimizationActive`, `OnOptimizationDeactive` and `AI_GetOptimizationStage`. In the 13:32 and 13:33 readings the same 25 NPCs had a running brain, up to
132 m away, while NPCs of another village were off at 113 m. So the switch is not distance alone. The exact rule is still open.

`AIC_NPC_C.NavInvokerRadius = 3000` (30 m): the navmesh is probably built only around NPCs, so a walk target further away may
have no path. Matters for walking to the shore.

## Verified from the logs

| Fact | Evidence |
|---|---|
| NPC actor class is `BP_NPC_C` | `GetSocketByName(head): No SkeletalMesh for Component(CharacterMesh0) Actor(BP_NPC_C_...)` |
| Buildings are separate classes named `BP_Building_<Type>_C` | `NetPackageMap` warnings list the ones below |
| Co-op Oxbow map is `/Game/Maps/MP_Map/Map_Persistent_Multi` | same warnings |
| NPC montages exist with the suffix `_NPC` | `AM_Idle_AnimalBreeder1_NPC`, `AM_Idle_AnimalBreeder2_NPC`, `AM_Idle_LookAroundLively_NPC`, `AM_BandAudience_Standing1_NPC`, `AM_BandAudience_Standing_Clapping1_NPC`, `AM_BandAudience_Standing_Clapping2_NPC` |
| The game tries to jump these montages to a section called `EndWorkLoop` | `JumpToSectionName EndWorkLoop ... failed for Montage AM_Idle_AnimalBreeder1_NPC` |
| Other montages have the suffix `_TP` | `AM_Digging_TP`, `AM_Scythe_Cut_TP`, `AM_Sickle_Cut_TP`, `AM_AOH_Attack_1_TP` |
| A fishing spear item exists: `BP_HoldableItem_FishingSpear_C` | `ProcessRemoteFunction: ... SetThrowStrength_Multicast` |
| Unreal's EQS is in use: `EQS_Flee`, `EQS_FleeMediumWild_2` | `LogEQS` execution time warnings |

Building classes seen: `House_1`, `House_2`, `Workshop`, `Woodshed`, `Well`, `Smithy`, `Sewing`, `ResourceStorage`,
`Kitchen`, `HuntingLodge`, `HerbalistsHut`, `FoodStorage`, `FarmShed`, `Barn` (each as `BP_Building_<name>_C`).

## Verified from the saves

### NPC record (`NPCs[]` in `SAVE_Game_C`)
| Field | Meaning |
|---|---|
| `NPC_ID` | unique id, e.g. `NPC_C_M014` |
| `WorkID`, `HouseID` | equal to the `ID` of a building, e.g. `Player_Woodshed_00001001112836` |
| `Profession` | `E_Profession` value, see below |
| `BT_Name` | `NPC` for player villagers. Others: `MultiVillageNPC`, `OutsideNPC`, `WaggonerNPC`, `HeraldNPC`, `QuestNPC`, `QuestMultiNPC` |
| `Blackboards` (`ST_SAVE_NPC_Blackboards`) | `NPCBeh`, `C_NPCBeh`, `Task`, `C_Task`, `TaskState`, `ResState`, `C_ResState`, `TargetLoc`, `LA_Targ`, `D_Cycle`, `Seeds`, `Follow`, `Talk`, `QuestBlocking`, `RotPlayer` |
| `Skills`, `Mood`, `Events.WorkingSpeed` | inputs that plausibly affect production (not confirmed) |

### Building record (`Buildings[]`, player buildings only)
- `ID`, `Name` (e.g. `HuntingLodge1`, `Well`), `Pos`, `Rot`: world location is stored directly.
- `SeasonalProduction[]`: one entry per product with `Name`, `Power` (four percentages, one per season), `Seasons` (four
  on/off values), `Progress` (0 to 1), `Cache`.
  Example, Woodshed: Log power 100 progress 0.75, Stick power 0, Firewood power 4.
- Also `Production[]`, `AnimalProduction[]`, `ToolsBuffer[]`.

### `E_Profession` numbers, by the workplace of NPCs that have them
| Value | Workplace | Seen |
|---|---|---|
| 8 | Fishing Hut | 9 of 9 fishing hut workers across all three saves |
| 1, 3, 4, 7, 17, 21 | Woodshed, Kitchen, Hunting Lodge, Barn, Farm Shed, Well | one co-op worker each; all but Barn seen again in `LV_Test1` |
| 9 | Market Stall | 5 of 5 stall workers in an Oxbow NPC village |
| 5, 10, 13, 19 | Herbalist's Hut, Builder's Hut, Sewing Hut, Workshop | `LV_Test1` (4 builders, one each of the others) |

### Fishing hut workers in `ModValley1` (NPC village "Yellow", BT `NPC`, saved at 19:55)
All three have `NPCBeh` 1, `Task` 17, `TaskState` 2. Building id `Village_Yellow_FishingHut_1`, around X=-52450 Y=80493 Z=2108,
about 1.5 km from the player house at X=64328 Y=-14340.

## Storage, production and hauling (from the saves, 2026-12-19)

Needed for the Production Manager and the Hauler. Sources: the co-op save and `LV_Test1` (04:15).

**Verified**
- **Storage contents are two village-wide lists**, `ResourceStorage_Data` and `FoodStorage_Data`, at the top level of the save. The storage
  buildings themselves hold no items in the save.
- **The Resource Storage accepts food.** In `LV_Test1` all 12 item types in it are food or drink, put there by hand. So the item type does
  not limit what a storage can hold. In the co-op save the two lists share no items: meat, grain, flour and drinks are in food, the rest in
  resources.
- **Workplace chests** are `Buildings[].Containers[]` (`Name` is `Chest`, or `Barrel` at the Well), contents in `EQ_Data`.
- **They mostly hold things that must stay.** Co-op chests: tools, seeds, ore, the Kitchen's firewood and salt. Of 28 item types only one was
  the building's own product: 123 sticks in the Woodshed.
- **Houses** have `Food`, `Water` and `Wood` values, and the save has village-wide `FoodOrder`, `WaterOrder` and `WoodOrder` lists, each item
  with an on/off value.
- Product names are not always item names: the Kitchen's `RoastedMeat_RawMeat` makes `RoastedMeat`. The mods need that mapping.
- NPCs have an `InventoryComponent_C` (seen live by the probe).

**Likely**
- `TodayProduction`, `YesterdayProduction` and the season, year and total lists read `Item/produced/used`. Co-op, yesterday: `Log/65/3`,
  `Firewood/12/21`, and 12 roasted meat made while 13 meat was used.
- Output goes straight to storage, as the author says: the co-op Woodshed made 65 logs in a day and its chest held none.
- `Cache` holds ingredients already taken for the item in progress (Well: 1 bucket, Kitchen: 1 meat).

**Open**
- What happens to output when a storage is full. The "stays in the workplace chest" behaviour is not confirmed from our data.
- Whether NPCs use the carry weight their `InventoryComponent` has.

### Functions found in the dump (not called yet)

| Need | Where |
|---|---|
| Set a product's percentage | `PC_Player_C:Server_UpdateProductionPower(Building, ItemIndex, PowerOfProduction[4])`, one value per season |
| Switch seasons on or off | `PC_Player_C:Server_UpdateProductionActiveSeasons(Building, ItemIndex, ActiveSeasons[4])` |
| Read production | `BP_MasterBuilding_C.CurrentWorkersProduction[]`: `PowerOfProduction`, `Progress`, `NumberPerHour`, `Cache` |
| Why a worker is stuck | Flags on the same entry: `Overflow`, `NoResources`, `NoTool`, `HasWorkers` |
| Game's own check of a building | `Production_HasTools`, `Production_HasFood`, `Production_HasWater`, `Production_HasWood`, `Production_HasWorkers`, `Production_HasResouces` |
| Storage contents | `BP_VillageManager_C.ResourceStorageInventory` and `.FoodStorageInventory`, both `InventoryComponent_C` |
| Storage limit | `InventoryComponent_C.FinalOverloadWeight`, `CurrentTotalWeightOfInventory`, `IsFull(Count, Weight)`. Per building: `GetChestLimit`. Recalculated by `UpdateResourceInventoryLimit` and `UpdateFoodInventoryLimit` |
| Which storage an item belongs to | `DT_ListOfItems`, `Settings.Storage` (`E_Production_StoragePlaces`, two values). Also `Category`, `SubCategory`, `ShopType` |
| Item weight, price, nutrition | `DT_ListOfItems`, `Stats.Weight`, `.Price`, `.Food`, `.Water`, `.Wood` |
| Rot | `Settings.UseFreshness`, `FreshnessPerSeason`, `ExpiredItems` (what it turns into) |
| Produced and used | `BP_EconomyManager_C` events `OnItemProduced` and `OnItemUsed`, with `TodayProduction` and so on. Confirms the `Item/produced/used` format |
| Selling | `BP_MasterBuilding_C.CurrentTrade[]`, `Server_SetShopType`, `Server_UpdateTradePower(Building, ItemIndex, Power[4])`: the same pattern as production |
| Assign a worker | `PC_Player_C:Server_Assignment_NPC_Workplace(NPC, Workplace, OtherNPC)` |

Production runs in `BP_VillageManager_C:UpdateBuildingsProduction`, so that is the function that most likely advances `Progress`.
The numeric meaning of the enums is not in the dump: the game ships them without names (`NewEnumerator3`). We match values by observation instead.

### Selling, rot and capacity (2026-12-19)

**Verified in the saves**
- Market stalls exist in an NPC village on the Oxbow map: `Blue_MarketStall_1` to `_5`, one worker each, `Profession` 9, with `VendorCat`
  `StallholderFood1`, `StallholderTools1`, `StallholderResources1`, `StallholderClothing1` and `StallholderHerbs1`.
- Every player building record has `Trading[]`, `SeasonalTrading[]` and `Shop` fields. All are empty in our saves: there is no player stall yet.
- Items exist called `Rot`, `Manure` and `Fertilizer`.
- A stack carries its own freshness (0 to 1): co-op raw meat is at 1.0 and 0.875 as separate stacks of the same item.
- `StopSpoilForDroppedItems` is a save setting.

**Reported by players, not checked by us**
- A player-built market stall has a type (a food stall sells only food) and a sell list set up like production. The worker sells all day. A
  developer says the goods must be in the matching storage, and that the worker's Diplomacy level sets how fast they sell.
- Food loses freshness when the season changes and becomes rot at 0%. Barn workers can turn rot into fertilizer. Reports conflict on which
  storage the rot must be in.
- Capacity adds up across buildings of the same type (Resource Storage I 1000 kg, II 2000 kg). Figures differ between game versions.

**Player stall (2026-12-19, live):** `BP_Building_MarketStall_C`, `SetShopType`, `CurrentTrade[]` with 77 goods for a food stall (`ShopType` 4) and a selling rate per hour for each.
**Open:** where rot goes. "Larger Storages"
did not turn up in one web search, so we have not seen its code. If the author downloads it, it goes through the audit first.

## Trees (from the saves, 2026-12-19)

**Verified**
- **Planted trees are a vanilla feature.** They are saved in `InstanceFurniture[]` with `Pos`, `Rot`, `Name` (`BirchTreeD`, `SpruceTreeC`,
  `MapleTreeD`, `MapleTreeE`), the tag `Tree`, and `InstanceState`: `condition`, `seasonsTillGrowth`, and `GrowthState` (enum
  `EFurnitureInstanceGrowthStage`, only `Seedling` seen so far).
- Seedling items seen: birch, maple and spruce, plus apple, cherry, pear, plum and hop. No pine seedling, although pine logs exist.
- The map's own trees are tracked separately in `LandscapeData`, as `FoliageCollision` and `FoliageNoCollision` lists of number rows.
- Felled logs lying on the ground are saved too, in `SpawnFoliageItemData` (`Pine_B_Log_C` with position and scale).

**Likely**
- `FoliageCollision` is the list of felled trees, and the 4th number is the seasons left until regrowth. It starts at 7 and drops by one per
  season. In the co-op save, in its third season, the values are exactly 5, 6 and 7 (25, 6 and 10 trees), each as a pair of rows, which
  would be the tree and its stump. Players report the same: about two years to regrow, but only if the stump stays.
- `-1` means gone for good (stump dug out or built over): 115 such pairs in the co-op save. Three trees in our test world went from 7 to -1
  while the village was being built.

**Confirmed by the dump and the newest save**
- `seasonsTillGrowth` counts down per season: our planted maple went from 4 to 3 when spring became summer.
- Growth stages are `None`, `Seedling`, `Grown` and `Cut`. A planted tree has separate loot lists for seedling, grown and cut, a stump collision, and
  stump types for every tree. So it is clearly built to be felled once grown. Not tried in-game.
- Types cover spruce, birch and maple (A to E each), evergreens, shrubs and a "majestic tree". No pine: the map's "pine" may be what is called spruce here.
- `BP_DataManager_C:SpawnInstanceFurniture(Position, Rotation, Name, Owner, Tags, instanceState)` creates one, including its growth state.
- `BP_MasterInstancedFurniture_C` has `UpdateInstanceStateSeasonsTillGrowth`, `CheckObstruction`, `CheckBlockingRadius` and `CheckLandscape`: the first
  speeds up growth, the others are ready-made placement checks.
- The map's own trees store `NumberOfSeasonToReset`, which supports reading the 4th number as seasons until regrowth.

**Wild trees are not the planted-tree class** (from the dump)

| | Wild trees | Planted trees |
|---|---|---|
| What they are | Foliage instances: one component per tree type, many trees in it (`BP_ResourceFoliage_Birch_a_C` to `_e`, Maple, Pine) | One actor each (`BP_InstanceFurniture_MapleTree_E_C`) |
| How one tree is named | Component plus instance number | The actor |
| Stages | Tree instance, then a falling trunk, then a stump instance | `Seedling`, `Grown`, `Cut` on the same actor |
| Regrowth | Countdown `NumberOfSeasonToReset` | `seasonsTillGrowth` |

- Felling a wild tree has its own function: `BP_LandscapeManager_C:ReplaceFoliageInstanceToAdditionalStage(Component, InstanceIndex, TargetFoliageID, StageClass,
  Character, NumberOfSeasonToReset)`.
- It spawns an actor and calls `MoveFoliageInstance`. `StageClass` fits `BP_SpawnedFoliage_Birch_a_C` and its siblings, which have falling sounds and their own
  item lists. The stump is a second foliage type, `BP_ResourceEmptyFoliage_Birch_a_C`.
- Likely sequence: the tree instance is moved out of sight, a falling trunk actor appears, a stump instance is moved up. The names and calls fit, but the dump shows
  no code.
- Wild trees do regrow by design: `SeasonalUpdate_Before` subtracts from the countdown, checks for free space with `CheckFoliageForAvailableSpace`, and moves the
  instance back.
- `BP_NPC_C.FoliageTarget` has fields for the component, the instance number and the position of **one specific tree**. Not yet read live while a woodcutter is at a
  tree.
- After the work animation, `BTTask_WaitAnimation` calls `AI_InteractFoliage` and `AI_ToolInteractFoliage`. Still, no trees were used up, so vanilla stops
  short of felling somewhere. Where is open.

**Open**
- Whether calling the felling function from Lua works, and whether the result is saved.
- Whether woodcutters ever pick a planted tree as a target. `AI_FindFoliage` can target an actor, but that does not prove it.
- Whether our own call to `SpawnInstanceFurniture` is saved and loaded like a tree the player planted.

## Villager chatter (from the dump, 2026-12-19)

**Villagers already talk to each other in vanilla.**
- `BTTask_FindNPCToTalk`, then `StartNPCTalking`, then `NPCTalking`: two villagers meet, look at each other and take turns. `O_ChatterTalkingNPCsManager_C` holds `NPC1`,
  `NPC2`, the current line and who is speaking.
- Also `BTService_TalkingAtWork` (timer while working), `BTTask_TavernTalking`, and `BTService_PatrolTalking`.
- Dialogue types: Band, Bandits, Barber, Flirt, Patrol, Tavern, Universal, Work, Special.
- Single lines run on a per-villager `ChatterTimer`. Types: Work, Situational, PlayerReaction, Status, Place, Season, Musical, Family, Bandits, Onomatopoeic, Generic,
  Special, Band.

**Where lines come from:** tables per age, sex and voice (`DT_ChatterDialogue_A_F_V1` and so on). The text is looked up in the game's translation tables by ID and key.
The number of simultaneous chatters is limited per village and overall (`IsNotTooMuchChatters`).

**Where the text appears:** `PC_Player_C:AddChatter_Server(NPC, TableID, Key, IsQuest)` leads to `UI_HUD_C:AddChatter`, which adds a `UI_ChatterText_C` to
`ChattersVerticalBox`. All 5 live widgets in the dump were in that box, with a name field and fading by distance. So it is **a list on the screen, not a
bubble above the head**. Villagers have no other text widget than the name and stats panel (`UI_Inspector`).

**Cerebrum's hook checks out:** `UI_ChatterText_C` and its `txt_Chatter` exist in 2.7. The widget also has `NPCReference`, so we can tell who is speaking.

**Risks**
- **Vanilla lines are voiced:** each has a `ChatterSound` and a face animation. Replaced text will not match the voice unless we mute it.
- The widget checks whether a sound is still playing, so how long a line stays probably depends on the voice.
- Co-op sends a table ID and key to clients, not free text. Our lines would need their own way across.

**Existing relationship data** (`BP_CharacterRelationsComponent_C`): partner, parents, children, siblings, house, workplace, `TalkWithNPC`. No villager-to-villager friendship
score turned up, so that part is ours to store.

**Video memory:** RTX 4080, 16 GB. After 67 minutes in `LV_Test1`, all programs together used 5.5 GB, leaving about 10 GB. Not measured in co-op.

**Open:** how often villagers talk, and at what distance. Needs a live log of `AddChatter_Server` calls.

## Families (from the dump, 2026-12-19)

**No fixed number found.** `MaxNumberOfChildren` exists only for animals.
- **Villagers:** `BP_CharacterRelationsComponent_C:AddChanceForBabyBirth` decides. By the calls in it: chance, the home being full (`CheckIsMaxPeople`), already having an
  infant, the birth countdown, and two checks for an empty list. It ends in `SpawnChild`.
- **Two players as a couple (co-op):** `BP_PlayerManager_C:CheckIfCanMakeLove` can answer only: pregnant, no home, no space in the home, partner offline, or ready. There is no
  "already has a child" answer.
- **Likely:** the one-child limit is one of those empty-list checks, on the children. The dump shows no code, so this is not proven. Other villages do have parents with
  two children (30 NPCs), so the data itself allows more than one.
- **The player and their partner (second dump, `dumps/run3/`):** this goes through dialogue. `DE_MakeLove` is the dialogue event, and there are conditions called `DC_HasChildren`,
  `DC_HasInfant` and `DC_NotPregnant`. `DC_HasChildren` only checks whether the list of children is empty. It is the most likely one-child limit, not proven: other dialogues
  may use it too.
- **Useful functions:** `BP_NPC_Manager_C:SpawnChild(Ownership, Transform, MotherID, MustBeMale, Birth)` and, on the relations component, `AddChild`. `TimeToBirth`, `IsPregnant`
  and `ChanceForBabyBirth` are plain values.
- **Heirs:** `GetMaleHeirs` returns a list, so several candidates are supported. Only sons count, see `CheckHeirsAreMale` and `AI_ChangeHeiressToHeir`.
- **Saves:** children are stored as a list of IDs (`ChildrenID`), so several children fit the save format.
- **Home space:** `MaxPeople` and `CheckIsMaxAddtionalPeople` on the building. A house may be the next limit after the child check.

## How much a worker makes (balance study, checked against our saves, 2026-12-19)

- **Pieces per day = base per hour x 10 hours x skill level x (1 + 0.2 x mood / 100) x (1 + talent) x intensity.** The base for logs is 0.904.
- Checked: co-op save, level 7 woodcutter, mood 14: formula 65.05, made 65. the author's menu, level 10: formula 118.7 and 119.2, shown 118 and 119.
- So level 10 makes ten times as much as level 1. Better tools last longer but are not faster. A log costs 2 wear.
- Base rates for other goods come from pindrop.gg (reads the files of 2.7.0.4), see `docs/design/production-balance-notes.md`. Stone, ore, crops and bread are unknown.
- The test save multiplies experience by 100, but that does not make anyone work faster.

## Vanilla economy (from the dump and saves, 2026-12-19)

- **Prices:** `InventoryComponent_C:CalculateItemTradePricePerUnit(Item, IsPlayerOwner, IsMarketSelling)`. Base price is in the item table, with freshness and capacity taken into
  account. Nothing about supply or demand turned up.
- **Vendors:** every vendor holds coins, villagers of the player hold none (24 checked). Stock and coins of 31 out of 31 vendors changed between spring and summer.
  `BP_NPC_Manager_C:UpdateVendors` and `BP_NPC_C:SetVendorItems` refresh them.
- **Market stall:** `CalculatePriceOfMarketSoldItems` turns sold items into coins, and `BP_VillageManager_C:UpdateBuildingsTrading` runs the selling.
- **Taxes:** `BP_VillageManager_C` has `CurrentTax`, `DebtTax`, `IncreaseTax` and `CheckTaxesOnSeasonChange`. The king has a `TaxModifier` and a `MoodModifier`.

- **Coins are stored in tenths (confirmed 2026-12-20):** 141 stored = 14.1 coins. Signs: 29 of 32 vendors hold amounts ending in 0, and one stall's income then is half the base price of the goods it sold,
  as players report. To confirm: compare the coins shown in-game with the save. Item prices are in whole coins.
- **Stall income** lands in the Resource Storage as `Coin` and shows up in `TodayProduction`, so it can be read without a hook.
- **A stall sells a fixed value per hour:** price times rate was 4.47 base coins for each of eight goods at 10% (one worker), whatever the item.
- **Outfits** are saved per villager, job and season (`PresetsIDs`). 50 outfits are worn by nobody in our five saves, perhaps outfits for wealthier people (guess).

## Other villages (from the saves, 2026-12-19)

- The Valley has 118 village buildings. The set was identical in spring and in summer.
- The number of residents per village also stayed exactly the same, except for ownership group 1: 14 gone, 27 new. That is probably people without a village, such as
  recruits, but the meaning of the number is not confirmed.
- So villages look static over one season. Births, deaths and ageing over a year are not checked.

## Building and builders (second dump, 2026-12-19)

- Every building part stores its missing materials and progress (`BP_MasterBuildModule_C.BuildingRequiredResources`, `BuildingProgress`), also in the save (`BRes`, `BP`, `FIN`).
- The player's hammer ends up in `BP_MasterBuildModule_C:ToolInteraction_Build(Character)`.
- `BP_MasterBuilding_C:AddBuildingToBuildersList(RepairOrBuild)` takes a "repair or build" switch, and the builders' menu slot has pictures for both. **Checked by the author in 2.7:** unfinished
  buildings do not appear in the Builder's Hut list, only repairs do. Our test mod does not touch this, so it is vanilla. The "build" side of the switch is probably unused.
- In our log, builders with nothing to repair only rest and sweep.

## Events, raids and defense (from the dump, 2026-12-19)

- **Season events exist:** `BP_EventManager_C` with the table `DT_Events`. Effects include building damage, field damage, lost resources, tax change, illness, mood and
  skills. `FireEventCheat(EventName)` starts one by name, which is handy for testing.
- **No village raids found:** nothing named raid, guard, watchtower or village attack. Villagers have a `NightPatrol` flag, and the palisade is only a fence.
- **Bandits exist** as their own NPC type (`BP_NPC_Bandit`, with their own AI) at points of interest. `BP_POI_Manager_C:ForceSpawnByPoiId` can spawn such a place.
- **Not in the dump does not mean not in the game:** the dump only holds what was loaded in the Valley world at that moment.

**Settings menu:** `UI_OptionsVerticalMenu_C` (Longhouse's hook) exists in 2.7 (dump `dumps/run3/`, taken with the menu open). It has one panel per page (Gameplay, User
Interface, Graphics, Sound, Controls, Keybinds) built from ready-made checkbox, slider and option buttons (`UI_HorizontalOptionButton_*`) that our own page could reuse.

## Likely

- NPC routines run on a Behavior Tree with a blackboard (`BT_Name` plus a blackboard struct on every NPC). This supports
  Longhouse's PauseRoutineAi approach. Confirmed live: controller `AIC_NPC_C` with a running `BehaviorTreeComponent`.
- Production is a per-building progress bar, not something the NPC's animation triggers. Near-mode could then avoid
  double-counting by holding or driving `Progress`. `UpdateBuildingsProduction` most likely advances it.
- `C_` fields look like the "current" copy of the value without the prefix. Guess from names and values.

- Vanilla already has a "play work montage in a loop, then end it" mechanism for NPCs. Reusing it could be simpler
  than driving montages ourselves.
- `_TP` means third-person player animation. Whether NPCs can play those depends on sharing a skeleton.

