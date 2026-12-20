# Big villages: the module

Status: **written and tested without the game** (2026-12-20). Never ran in the game yet. The study behind it: `big-villages.md`, sources in `big-villages-notes.md`.

Files: `bigvillage.lua` (decides and reports), `bigvillage_plan.lua` (thinking without the game), `bigvillage_game.lua` (reads and changes the game), `tools/test_bigvillage.py`.

## What it does

| Part | Setting | Default | What it changes in the game |
|---|---|---|---|
| Recorder | `bigvillage` | on | Nothing |
| Building limit | `bigvillage_cap`, `bigvillage_room` | on, 5 | One number, only upwards |
| Village doctor | `bigvillage_doctor` | off | Frozen villagers only |
| Far villagers rest | `bigvillage_rest` | off | Stops the routine of villagers more than 200 m away |

All log lines start with `BIG`, so one search in `data/log.txt` finds everything.

### Recorder
- **Every 30 seconds one line:** villagers, how many should walk, frozen, standing and waiting, switched off, resting, far away, FPS, longest frame, slow frames, and our own time.
- **Frozen** = should walk, but moved less than 1.5 m in 45 seconds of play. Pauses don't count. "Should walk" comes from two values the game keeps per villager. In our own logs 205 of 211 such villagers were moving.
- **One long line per frozen villager,** with the suspect: A no walking map, B nothing moves them, C switched off, D somebody in the way. E is new: the game says they walk, map and path are fine, and still they don't move.
- **Standing and waiting:** somebody without anything to do for 3 minutes gets one line too. In the old logs two farmers stood like that for minutes. That may be normal (no field work), but a player would also call it frozen.
- **Once per loaded village:** the unknown numbers of the study (`BIG NUMBERS`).
- **Every hour:** FPS, most walking and frozen, and how far away somebody still moved. That shows the start of work by itself.
- **Every day:** what was made compared with what the game's own rates promise (`BIG WORK`). This is the check that resting costs no production. Loaded or skipped days say nothing.
- **After loading a save:** frozen before and after.

### Building limit
- Looks every 5 seconds. If fewer than 5 more buildings fit, it makes room for 10. Only upwards. The original is stored with the save and comes back when you switch it off.
- With 1000, as in the test save, it only writes one line.
- When you open the village page of the book, the log compares the limit shown there with our sum. If they differ, the module believes the book.

### Doctor
Takes one frozen villager at a time, waits a minute after each step: (1) start the routine again, (2) put them on good ground 4 m away, (3) the game's own function that brings them to work or home. Steps 2 and 3 only when they are not on your screen or more than 150 m away.
After three failed steps it waits 10 minutes.

### Resting
- Beyond 200 m: routine stopped, no walking map around them. Below 160 m: the map comes back, 3 seconds later the routine. The closest first, at most 5 per second. If the time of day changed, they wake up at work or at home.
- **Stay awake:** farmers, barn workers, anyone with a field task (orchards are run from the Farm Shed, likely), builders, your family, people in quests, followers, people who talk, are leaving or are borrowed by another module. Whatever can't be read counts as "stay awake".
- `bigvillage_rest = test` switches resting on and off every 4 minutes and writes the FPS of both. Stand more than 200 m away from the village for it.
- Everybody wakes up when the module stops, and also after Ctrl+R. Loading a save makes new villagers, who are awake.

## What we know

**Proven**
- **Resting people keep learning.** The study asked this. Experience is paid per piece made, to the whole crew: three hunters always had exactly the same points in three saves, and the herbalist got 1,920 points for 64 berries, exactly 30 each.
- Stopping and restarting a routine works (tested on one healthy villager).

**Likely, from the dump**
- Production, selling, animals, needs and mood are calculated in the village manager without looking at the villager's place or routine. Only field work and leaving the village need the routine.
- The limit is `(buildings of the highest stage you unlocked) x multiplier`, cut to a whole number. The building itself makes that sum. Which of the two copies of the multiplier it reads is unknown, so both are set.

**Corrections to the study**
- `CheckBuildingLimit` is very likely not the building limit. Its parts are the same as in `CheckTrapLimit` (traps and talents), and nothing in the dump uses its answer. The module doesn't call it.
- The stage in the save file is the highest *unlocked* stage, not the current one: the creative save has one building, the multiplier 1000, and the highest stage. So the saves don't prove that a big multiplier blocks Village, Town and City. The dump and
  two players still say so. It also means the test village probably has room for fewer than 70,000 buildings, still far more than needed.

**Guess**
- That stopping the walking map works from Lua. Checked once an hour while resting: `BIG rest check`.
- That step 3 of the doctor helps own villagers. The log says what the game answered and how far they moved.

## Known gaps
- **The top rank.** If the game compares your buildings with `rank x multiplier`, then the highest rank (70 x multiplier) always stays a few buildings ahead of you, because there is always room. All lower ranks stay reachable. With one huge number, none would be.
- While you follow the Valley chapters the limit is raised too, so you are never blocked. The ranks then come a little later.
- The raised number is saved by the game. To remove the mod: set `bigvillage_cap = no`, load, save, then remove it. Otherwise the last number stays, which harms nothing.
- A long frame is worked out from frames per fifth of a second, not measured. Two long ones close together count once.
- Our own time is only exact to a millisecond per tick, the average is fine.
- Fetching the list of villagers takes one tick every minute, and stopping the module wakes everybody in one go. Both are short hitches in a very big village.
- Farm animals don't rest. Making extra villagers for the test is not built: the first session only watches.

## Test session
Nothing to press. Play the normal test village for 20 minutes with the recorder on, through the start of work at 8:00 if possible, open the village page of the book once, walk more than 200 m away once, then save and load.
Later, when a frozen villager was seen: switch the doctor on. After that: `bigvillage_rest = test` from more than 200 m away, then `yes` for a whole day and read `BIG WORK`.
