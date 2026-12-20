# How to build a module

For everybody who writes a feature of Living Village. Read this, `CONTINUE.md` and `docs/GAME-NOTES.md` (what is proven about the game) first.

> These rules come from a time when several AI helpers worked at the same time. If you work alone, you may of course change the shared files too. Everything else holds.

## Your files, and only yours

| File | What goes in |
|---|---|
| `mods/LivingVillage/Scripts/<feature>.lua` | The module: the part that decides and reports |
| `mods/LivingVillage/Scripts/<feature>_plan.lua` | Pure thinking without any game access, so it can be tested. Optional |
| `mods/LivingVillage/Scripts/<feature>_game.lua` | Everything that reads or changes the game for this feature. Optional |
| `tools/test_<feature>.py` | Tests with a pretend village |
| `docs/design/<feature>.md` | Short design, what is proven, what is not, known gaps |

**Never edit shared files:** `core.lua`, `world.lua`, `main.lua`, `names.lua`, `demand.lua`, `actors.lua`, other modules, `config.txt`, `tools/mini_lua.py`, `tools/lua_check.py`, `CONTINUE.md`,
`docs/GAME-NOTES.md`. Others work there at the same time. If you need a change there, put the exact code in your final report and whoever merges it adds it. Work around it until then.
The mod folder is loaded by the real game, but a file that `main.lua` doesn't load does nothing.

## What a module looks like

```lua
local Module = { name = "Hard times" }   -- shown to the player when it fails
function Module.worldLoaded() end        -- a village was loaded, maybe an older save: forget everything in memory
function Module.tick() end               -- five times a second, optional. One small job per call
function Module.newHour(time) end        -- optional. time = { hour, exact, day, season }, season 0 (spring) to 3 (winter)
function Module.newDay(time) end         -- optional
function Module.stop() end               -- optional. Give back everything you borrowed or changed
function Module.summary() end            -- optional. One short line for the F8 report
return Module
```

An error in a call is caught and logged. After 5 errors the module is stopped and the others go on. Good examples: `builders.lua` with `buildplan.lua` and `sites.lua`, `production.lua` with
`planner.lua`, and their tests.

**Ready to use:** `Core` (log, try, after, number, text, enabled, store, save, say, isValid, first, all, list, className), `World` (player, place, metres, metersToPlayer, time, item, stock,
buildings and villagers (from the game's own lists, fast), workplace (of a villager, never use `npc.Building`: in the evening that is the house), workers, products, storage, takeFromStorage, builders, population, foods, yesterday), `Demand` (one shared wish list: put items on it and the Production Manager gets them made),
`Actors` (borrow a villager: count, canTake, take, walk, jump, pickUp, putDown, hammer, giveBack. A villager is only ever borrowed by one module).

**Data that belongs to a save:** `Core.village(name)` gives a table (text keys, text or number values) for the village that is loaded now, `Core.saveVillage(name)` keeps it. Loading an older save
also brings back the older data. Only use it from `worldLoaded` on, and get the table again after every `worldLoaded`. Use `Core.store` only for things that don't belong to a save.

## Rules

1. **Game thread only.** Never hook production functions (`BP_EconomyManager_C:AddItem` crashed the game). Read results instead. Hooks on blueprint functions run *after* the function.
2. **Names must be in the dump.** Check every class, function, field and enum against `dumps/run3/` (headers in `CXXHeaderDump`, and the huge `UE4SS_ObjectDump.txt`, only with grep). Blueprint struct
   fields need their long name with the GUID: keep those in a small table in your `_game.lua`. Blueprint enums show up as NewEnumeratorN, so never guess what a number means.
3. **UE4SS calls:** out parameters take a Lua table. Single values come back as `out.Name`, structs and arrays fill the table itself. Array elements in ForEach need `:get()`. `%d` in `string.format`
   refuses 3.5, use `%.0f`.
   **Never call `GetFName`, `GetFullName`, `GetClass` or `GetOuter` yourself.** On a missing object they crash the whole game, and `pcall` can't stop it (2026-12-20). Use `Core.nameOf`,
   `Core.fullName`, `Core.className`.
4. **Cheap in big villages** (the village size will be uncapped, think of 200 people and 150 buildings). No `FindAllOf` in a tick, at most one search every 10 seconds, shared over steps. Spread long
   loops over ticks. Villagers far from the player are only calculated. At most about 8 borrowed villagers at once for all modules together.
5. **Watching costs nothing:** results must not depend on whether the player is near.
6. **Switching off gives everything back.** No permanent change without storing the original first. The save must stay usable without the mod.
7. **Fair to the player:** a warning and a visible reason before anything bad. Messages are short, plain English, and never repeat within 12 in-game hours.
8. **Never present a guess as a fact.** In code comments, docs and reports: proven, likely, or guess. Don't rely on a guess silently: check the result after the call, log it, and fall back safely.
9. **Diagnostics:** log what you decide and why in one line each, so a single play session is enough to see what went wrong.
10. Try things in a copy of your save. An AI helper doesn't start the game, commit, or download anything unless its human asks.

## Style

The author reads the results: plain, short, no jargon. Code: small functions, names that say what they mean, comments only for the why. No speculative options. 4 spaces, `local` everything.

## Before you say it is done

1. `python -I tools/lua_check.py <your files> dumps/run3/UE4SS_ObjectDump.txt` shows no PROBLEM, and every name "not in the dump" is ours.
2. `python -I tools/test_<feature>.py` passes. `tools/mini_lua.py` is a small Lua for tests: `load(path, modules, extra_globals)`. If it lacks something, add it through `extra_globals`. Tests should try
   what goes wrong: nothing in storage, nobody there, loading an older save, switching off halfway, time skipping a night, 200 villagers. Finish within a minute.
3. Break one rule in your code on purpose and see a test fail, then put it back.

## Final report to whoever merges it (under 400 words)

1. What works (tested offline) and what is only assumed about the game.
2. Wiring: lines for `config.txt`, changes in shared files as exact code, a key only if it is really needed.
3. Tests that need the game, as few as possible, each as one action and what to look for. Best is a test that runs by itself and writes to the log.
4. Decisions for the author: at most two, each with the default you built in.
