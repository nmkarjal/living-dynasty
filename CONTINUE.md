# Continue this mod

Everything you need to go on. Read this first, then `docs/modules.md` (how a module is built), `docs/CODE-MAP.md` (every file in one line) and `docs/GAME-NOTES.md` (what we found out about the game). Working with an AI tool? Let it read `AGENTS.md` first.
If you publish your version, please keep the credit, see `LICENSE`.

## How it is made

- UE4SS Lua mod, about 60 small files in `mods/LivingVillage/Scripts`. `main.lua` loads the modules and keeps them apart: one that fails five times is stopped, the others go on.
- Most modules come in three files: `x.lua` (decides and reports), `x_plan.lua` (pure thinking, no game access, easy to test), `x_game.lua` (everything that touches the game).
- `core.lua` (log, settings, messages), `world.lua` (reading the village), `goods.lua` (moving things without losing any), `actors.lua` (borrowing a villager, walking, hammering), `savedata.lua` (what the mod remembers for each save), `demand.lua` (the one list of what is wanted).
- `docs/design/` has one page per feature: what it does, what is proven, what is a guess, what is missing.

## Tests

No game needed. Python 3.11 or newer:

```
python -I tools/run_all.py first
python -I tools/run_all.py second
python -I tools/test_builders.py
```

`tools/mini_lua.py` is a tiny Lua that runs our real files against a pretend village. `tools/run_parts.py` splits a long test. `tools/lua_check.py` checks syntax, and whether every name really exists in the game. For that and for `tools/sim/` you need your own UE4SS dump of the game (headers and object dump) in `dumps/`. We can't share ours, it is the game's data.

Set `only_test_profile = yes` in `config.txt` and start the game with `-lvtest` while you work, so your real save is safe.

## Rules that cost us a crash each

1. **Never hook production, economy or price functions.** They run on a background thread.
2. **Never ask a missing object for its name.** `GetFName`, `GetFullName`, `GetClass` and `GetOuter` take the whole game down, `pcall` can't stop it. Use `Core.nameOf`, `Core.fullName`, `Core.className`.
3. **Never keep an asset or class in a variable for later.** The game clears what nobody uses. Keep the path and look it up again.
4. Check everything you remember with `Core.isValid` right before you use it.
5. Reading past the end of a game array adds an element. Check `#array` first.
6. Never change a text inside a copied struct, both share it.

## Open points

**To see in the game** (everything here passes its tests without it)
- The window: are the buttons clicked, does the pointer go back? The log has `UI TEST` lines. `docs/design/hud.md`
- Roads: does the walking map learn the boxes, do villagers use the prices? `ROADS STEP` lines. `docs/design/roads.md`
- Visitors, and the merchants' place beside the counter. `MARKET` and `VISITORS` lines. `docs/design/neighbours.md`
- A builder who repairs a damaged wall. `EVENTS TEST` lines
- Furniture after saving and loading. A full week of wages and buying. A winter

**Known gaps**
- By-products (flax stalks, straw from grain) are unknown to the production manager, so it thinks nobody can make thread.
- The days of water and firewood differ between the manager and hard times, because hard times also counts logs, sticks and milk. One shared function would be better.
- Co-op was never tested. Only English texts.

**Next ideas:** `docs/ideas.md`. The village menu and the chronicle are good first ones.

## Trying everything at once

Start the game with `-lvtrial -lvtest`. Then `trial.lua` switches the modules on and runs their tests one after the other. Do that in a copy of your saves, it also tests that people leave and die.
