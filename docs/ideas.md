# Ideas for later

Nothing here is built. First the current version has to pass its test session and go out stable. "Builds on" = already in the mod. "Open" = has to be found out first.

## A menu for all of it
One village menu with pages instead of more keys and messages: **needs, chronicle, fields, people, market, settings**. It grows out of the window that F3 opens now (`ui.lua`). Later it gets its own button in Tab > Management (`docs/design/hud.md`, decision 2).
First step: pages with a row of buttons at the top. Open: whether the window and its buttons work in the game at all.

## Ten ideas, in the order I would build them

| | What happens | Builds on | Open | Size |
|---|---|---|---|---|
| 1 | **Village chronicle.** Every season a short story: births, deaths, the fire at the smithy, who fell in love | The news (`ui.lua`, `talk.lua`), families, events, hard times, save data | Nothing | Small |
| 2 | **Crop rotation.** You set "food all year", the mod plans every field for every season | The production manager already names the crop that helps most. The game has `Server_SetChunkTargetSeedForField` | Whether that call works from Lua, and rules for seeds and fertilizer | Medium |
| 3 | **Marriages between villages, and refugees.** Somebody from a neighbouring village falls for one of yours at the market and moves in. A struggling neighbour sends a family that asks to join | Visitors, neighbours, families, questions in the window | How a foreign villager becomes one of yours for good, and whether the save keeps it | Medium |
| 4 | **Courtship and gossip.** Two singles ask you if they may move in together. News goes from person to person, and who has not heard yet asks "is it true that ...?" | Conversations, friendships between villagers, families | Nothing big | Medium |
| 5 | **Market day with a band.** Once a week extra stalls, a crowd, music | Visitors, merchants, the feast (people stand and clap). The game has a `Band` dialogue type, band moves (`BandMontage`) and clapping audiences | Whether the band can be started from outside, and stalls that are only there for a day | Large, and the most alive moment of all |
| 6 | **Village ranks** from hamlet to market town, each unlocks something | Number of people and buildings, market, storage upgrades | What should be unlocked, without taking away what people have now | Small to medium |
| 7 | **Sickness that spreads** through talks and shared houses, stopped by the herbalist | The fever card, talk pairs, houses, medicine | Balance: it must always end | Medium |
| 8 | **Game and fish that react to overhunting** | The same idea as our forest: never more than a part missing, and it comes back | How the game counts and places animals | Medium to large |
| 9 | **Funerals, a graveyard, elders with stories, children playing tag** | Borrowing and walking villagers, gatherings from the feast | Graves as objects that stay in the save, and how children move | Large |
| 10 | **Raids** | Roadmap number 9, only when all the rest is stable | Nearly everything | Very large |
