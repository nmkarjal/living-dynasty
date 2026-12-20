# For AI coding tools, and for people who use one

This mod was made with AI, and it is built so that the next person can go on the same way. Read this file first. It works for any AI tool that can read files and run commands.

## What this is

A UE4SS Lua mod for Medieval Dynasty (Unreal Engine 4.27, game 2.7.0.3) that lets a village live on its own. Lua 5.4, no build step. The tests are Python and need no game.

## Read in this order

1. `README.md`: what players get, and what has been seen working
2. `CONTINUE.md`: how it is made, open points, the rules that cost a crash each
3. `docs/modules.md`: how a module is built, and what "done" means
4. `docs/CODE-MAP.md`: every file in one line, with its test and its design page
5. `docs/GAME-NOTES.md`: what is known about the game. Search it before you assume anything
6. `docs/design/<feature>.md` of the feature you work on

Don't read everything. The code map tells you which three or four files matter.

## Commands

```
python -I tools/run_all.py first          all tests, first half (about 90 s)
python -I tools/run_all.py second         the other half
python -I tools/test_builders.py          one test
python -I tools/run_parts.py forestry 6   a long test in parts at the same time
python -I tools/lua_check.py mods/LivingVillage/Scripts/*.lua [UE4SS_ObjectDump.txt]     syntax, and whether every name exists in the game
```

## Rules that must never be broken

1. Never hook production, economy or price functions. They run on a background thread and crash the game.
2. Never call `GetFName`, `GetFullName`, `GetClass` or `GetOuter` yourself. On a missing object they crash the game, and `pcall` can't stop it. Use `Core.nameOf`, `Core.fullName`, `Core.className`.
3. Never keep an asset or a class in a variable for later. Keep its path and look it up again.
4. Check everything you remember with `Core.isValid` right before you use it.
5. Reading past the end of a game array adds an element to it. Check `#array` first.
6. Never change a text inside a copied struct.
7. Switching a module off gives everything back. The save stays usable without the mod.
8. No files or data of the game in this repository, and nothing that connects to the internet.

## How to work here

- **Never present a guess as a fact.** You can't see the game. Call things proven (seen in a log or save), likely (the game has a matching function) or a guess, in code comments, docs and in what you tell your human.
- **"The tests pass" is not "it works in the game".** Say which of the two you mean.
- Thinking goes into `<feature>_plan.lua` (no game access), everything that touches the game into `<feature>_game.lua`. Then the thinking can be tested.
- Every change of a rule gets a test. Break the rule on purpose once, to see that the test notices.
- After a call that nobody has tried in the game, read back whether it worked, write one line to the log, and have a safe way out.
- Keep it cheap: a little work per tick, think of 200 villagers.
- Update the design page when you learn something, and `docs/GAME-NOTES.md` when it is about the game.

## When your human has played

The mod writes `mods/LivingVillage/data/log.txt`. Ask for it, and read the last session (after the last `==== Living Village started`). Useful words to search for: `ERROR`, `UI TEST`, `ROADS STEP`, `EVENTS TEST`, `MARKET`, `VISITORS`, `PLAN`, `MISSING`,
`SET`, `JOB`, `PART`, `HAUL`, `CLEAR`, `TIME in ms`. If the game crashed, look at the last lines and at rule 1 to 5 first.

Names of functions, classes and fields come from a dump of the game. Your human can make one with UE4SS (the "Dump CXX Headers" and "Dump Objects" buttons, see the UE4SS guide) and put it into `dumps/`, which git ignores. Without a dump, use only names that
are already in the code.

## Good first tasks

- The village chronicle: a short story every season (`docs/ideas.md`, number 1). Needs nothing new from the game
- The village menu: pages in the window of `ui.lua`
- By-products in the production manager (`docs/design/manager-complete.md`, "To continue")
- Translations: all texts are in the Lua files, English only so far

## Prompts you can copy

> Read AGENTS.md. Then explain to me in plain words how the builders work and which files are involved. Don't change anything yet.

> Read AGENTS.md. I played for an hour, the log is in mods/LivingVillage/data/log.txt. Tell me what worked, what failed, and what you would fix first. Say what is proven and what is a guess.

> Read AGENTS.md. Build the village chronicle from docs/ideas.md as a small first version. Write the design page first, show it to me, then the code and the tests.

## Credit

If you publish something built on this, the license asks for a visible credit and a link. See `LICENSE`. Please keep it, also when an AI rewrites parts of the code.
