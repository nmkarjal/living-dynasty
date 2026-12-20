# Living Village

A mod for **Medieval Dynasty** (single player, game version 2.7.0.3) that lets your village live on its own. People do what a village needs, builders really build, woodcutters really cut trees, and things happen that you didn't plan.

**Status: beta, not released yet.** Played in one village so far. Make a copy of your save before you try it.

> **Made with AI.** The ideas, the decisions and the playing come from one person, nmkarjal. The code, the tests and these texts were written by AI tools. If you want to continue it, with or without AI, start with [AGENTS.md](AGENTS.md) and [CONTINUE.md](CONTINUE.md).

## What it does

**Your village runs itself**
- **Your wife or husband runs the workplaces.** Ask them for a favour, bring a gift they like, and every morning they plan the whole day: food, water, firewood, tools, then what you are building, then a menu of different dishes. Every dish pulls its whole chain, so the fisher, the mine and the herbalist work for the kitchen. Workplaces you change yourself stay yours.
- **Builders build.** Place a building, and people from the Builder's Hut fetch the material, walk over and hammer until it stands. Everybody takes their own building.
- **Woodcutters cut real trees** and plant new ones. The forest is never emptied, stumps don't lie around, and trees grow back.
- **A full storage** is no dead end: your spouse makes room with cheap things and asks you about the rest, next to your quests.
- **Storages can be made bigger** for materials.

**People have a life**
- They use the roads you build, talk to each other, find partners and start families.
- They earn money, buy clothes and food at your market stalls, and furnish their own homes. No two homes look the same.
- If food, water or firewood really run out, it has consequences.

**The world around you**
- Fires, storms, good and bad harvests, feasts and weddings, always with a sign first.
- Neighbouring villages have good and bad years. Their merchants visit you.

## What works today

Version 0.9.0. Everything has its own tests without the game (about 1500 checks). This is what we know from playing:

| | |
|---|---|
| **Seen working in the game** | Builders, the production manager with its menu, the hauler, woodcutters and trees that grow back, the question about a full storage, fire and storm damage and its repair, merchants who come to trade, good and bad years of the neighbours, new furniture in homes, hard times |
| **Built, not seen in the game yet** | The window, short news and speech above heads. Villagers on your roads. Visitors who come to buy. Builders who repair. A full day of wages and market. Most events from the first sign to the end |
| **Not there** | Planning the fields, selling spare goods, a page in the Tab menu, horses for visitors. Ideas are in [docs/ideas.md](docs/ideas.md) |

Some parts only write to the log until you switch them on in `config.txt` (`..._mode = log`). `real` is the full thing. A few of them want their own short test to pass first (`test`), best in a copy of your village.

## Install

1. You need **UE4SS** (experimental version 4) from its [official page](https://github.com/UE4SS-RE/RE-UE4SS/releases). Follow its own guide for Unreal Engine 4.27 games.
2. There is no download yet. Take the folder `mods/LivingVillage` from this repository and put it into `Medieval_Dynasty/Binaries/Win64/ue4ss/Mods/`.
3. Start the game and load your village. After about ten seconds you read "Living Village is loaded".

To remove the mod, first switch it off in the game (give the workplaces back: ask your spouse, or F7), save, then delete the folder. Everything it built is normal game data and stays.

## Keys

| Key | What it does |
|---|---|
| F3 | What the village needs most, and the easiest way to fix it |
| F4 | Pause the building next to you |
| F6 | This workplace is mine, leave it alone. Also "no" to a question |
| F7 | Your spouse's question, or ask them to run the workplaces (stand next to them) |
| F8 | Report |
| F10 | Make the storage next to you bigger |

Everything can be changed or switched off in `config.txt`.

## Good to know

- **Co-op:** it only runs for the host and was never tested with several players.
- The mod writes a log to `LivingVillage/data/log.txt`. It stays on your computer. Please add it when you report a problem.
- The mod contains no files of the game.
- It doesn't connect to anything on the internet.

## Support

If you like your living village, you can [buy me a coffee on Ko-fi](https://ko-fi.com/neook).

## Use it, change it, share it

You are welcome to play it, change it, share it, and build your own mod on it. Three things are asked for, the [LICENSE](LICENSE) has the exact words:

1. **Give credit** where people can see it: *"Based on Living Village by nmkarjal, https://github.com/nmkarjal/living-dynasty"*
2. **Keep the license** with it.
3. **Commercial use, or an official game?** Tell me first: [open an issue](https://github.com/nmkarjal/living-dynasty/issues). That includes the developers of Medieval Dynasty. If something in here helps you, I would love to hear about it.

For free mods and forks a message is not required, but I'm happy about every one.

This is a fan project. It is not made or supported by the developers or the publisher of Medieval Dynasty.
