# People furnish their own homes

Files: `furnishing.lua`, `furnishing_plan.lua` (thinking), `furnishing_game.lua` (game), `tools/test_furnishing.py`. Idea by the author. **Written and tested without the game (2026-12-20), starts in trial mode.**

## The short version

- Every household gets a taste, drawn once: loves shelves, likes light, comfort first, everything in its place, likes to show off, or saves money. A number on top makes two homes with the same taste different.
- Every 4 to 10 days a home may get one new thing: a shelf, a hanging rack, a candlestick, curtains, a door, or a better bed, fireplace or chest. What it is, is a weighted draw, so no two homes end up alike.
- They pay the material from their own pocket, and it leaves your storage. You get half, the village purse the other half, as with clothes.
- **Good news from the save: the game already rewards this.** Every decoration lifts the mood of everybody in the house by 0.5, up to +10 at 20 pieces. So the mod adds no bonus of its own.
- The outside, your own house, and everything you put up yourself are never touched. If you change or remove something they bought, that place stays yours for good.
- In a pretend village of 13 homes with normal wages, 84 things were bought in 60 days, never more than 2 a day. Each home had 4 to 8 new things after that.

## What the pieces cost

From pindrop.gg, which reads the files of 2.7.0.4. Its robust fireplace matches what the author saw in the game. **The mod reads the real prices from the game, this table is only for you.** Coins = base price of the material.

| Piece | Material | Coins | To unlock (Building) |
|---|---|---|---|
| Wooden shelf / long / braced | 1 plank 1 log / 2 planks 1 log / 2 planks 2 logs | 3 / 5 / 6 | 250 / 500 / 1000 |
| Double shelf / braced double shelf | 2 planks 4 linen thread / 3 planks 2 logs | 164 / 8 | 1500 / 2500 |
| Hanging rack / double | 2 logs / 4 logs | 2 / 4 | 250 / 1000 |
| Candlestick | 2 iron bars | 180 | 2500 |
| Open / closed curtain | 1 linen fabric, 2 thread / 1 fabric, 3 thread, 3 leather | 160 / 224 | 250 / 500 |
| Door: batten / braced / decorated | 6 planks 2 logs / 8 planks 4 logs / 10 planks 4 logs 1 iron bar | 14 / 20 / 114 | 500 / 1000 / 1500 |
| Bed: sturdy / comfortable | 4 logs 10 straw 2 linen fabric 30 feathers / 4 logs 2 wool fabric 2 leather 20 feathers | 192 / 318 | no |
| Double bed: sturdy / comfortable | 4 logs 20 straw 4 linen fabric 60 feathers / 4 logs 4 wool fabric 4 leather 40 feathers | 380 / 632 | no |
| Fireplace: robust / boxed | 20 clay 1 iron bar 10 stones / 6 planks 6 clay | 102 / 14 | no |
| Chest: heavy / reinforced | 8 planks 3 copper bars / 8 planks 6 iron bars | 100 / 556 | no |

**At the start of a game all wall pieces and nicer doors are locked** (three saves). Until you unlock them, people only buy beds, fireplaces and chests. In the test village they are unlocked.

## How a household decides

1. **Needs first.** Nobody buys while somebody at home lacks food, water or firewood, or before the first set of clothes when clothes are for sale. 30 coins each always stay for food.
2. **The draw:** first the kind of thing, by taste. The same kind twice in a row is less likely. Then the piece, with one favourite per home, then the place. Price only decides what is out of reach: more than 10 days of saving.
3. **How much they spend:** 25% (savers) to 70% (comfort) of their free money on one piece. So poor homes stay simple, rich ones get nicer.
4. **Waiting:** a wish waits for money or material, and after 15 days they change their mind. The material goes on the village's shared list, for three wishes at a time, only when they can pay.
5. **What stays in your storage:** everything buildings asked for, 10 of each material, 2 of each metal bar, all metal while tools run out, all wood while firewood is short.
6. **Never all at once:** the first wish comes true after 1 to 10 days, then 4 to 10 days of rest, and at most one home in eight per day. A home keeps a part of its walls empty.
7. **Light:** 1 to 3 candlesticks per home, 40 bought ones in the village (`furnishing_lights`), because every one is a light of its own.
8. **Same curtains** in all windows of a home.
9. **Moving:** what hangs there stays. Somebody who stays behind keeps the taste of the home, a new family brings its own.

You see it as a new thing in a house, plus one message in the evening. It happens while you are 30 m away, after ten minutes 12 m are enough. Nobody hammers visibly in version 1.

**Whose piece is it?** The mod notes every piece it put up in its data for this save. A piece without a note is yours. Free for them are only empty places, the simple door, and beds, fireplaces and chests that are still the simple version.

## How the game does it

- Hammer on a wall: `UpdateDecoration(place, true, "Shelf_A")` on that wall. It writes the name into a list and puts a real object there. Every wall piece is an object of its own, a candlestick with its own light.
- Beds, fireplaces and chests are not replaced, they have three versions: `UpdateVariation(true, 0, 1 or 2)`. The chest stays the same chest, so nothing inside is lost.
- **Neither of them takes material.** The menu must do that, and it was not open during our dump. So the mod takes the material itself, counted.
- `UpdateNumberOfDecorations` on the building counts the pieces. The villagers' line "Some decorations sure would be nice..." fits that number.
- Each place knows what may hang there and has a mark for its side. The mod uses a place only when the list has shelves or candlesticks and nothing for outdoors, and when the mark differs from the one for ivy.

## Proven, likely, guess

**Proven**
- Places, from 38 houses in 4 saves. Window wall: curtain, shutters, inner wall, planter, ivy. Door wall: inner wall, door, outdoor lantern, ivy. Plain wall: inner wall, a place nobody ever used, ivy. That unknown place is left alone.
- New houses have only the simple door, and simple beds, fireplace and chest. Names and versions are normal data in the save.
- **The mood rule:** 22 of 24 villagers in the save of 2026-12-20 fit exactly: house + 2 x skill level at work + 0.5 x decorations, at most 10. One misses it by 0.06, the other is a newcomer (likely still rising).
- The three calls exist and contain nothing about inventories (dump).

**Likely:** nicer beds and fireplaces don't change the mood (one house). Your house is the one noted in your character. The game's side marks tell inside and outside apart.

**Guess, and what settles it**

| Guess | Settled by |
|---|---|
| The calls work from Lua and the pieces survive saving | `furnishing_mode = test` |
| Version 1 is sturdy, robust, heavy, version 2 comfortable, boxed, reinforced | The test writes down the price of every version |
| Many candlesticks cost speed | FPS at night, standing between homes with light. Until then the limit of 40 |

## Modes and settings

- `log` (default): everything on paper, with the real houses and the economy's trial money. Every household gets one line per day.
- `test`: one shelf, one candlestick, all versions of beds and chest, and another fireplace in the nearest house that isn't yours. Then you save under a new name and load, it checks again and puts everything back.
- `real`: needs `economy_mode = real` and a passed test. Anything that didn't pass is not used. If a piece can't be put up or paid, material and money go back, and after two failures the module stops.
- `off`. Also `furnishing_keep = 10` (pieces that stay in the storage) and `furnishing_lights = 40`.
- For other modules: `Furnishing.needs()`, `Furnishing.facts()`.

**Without the mod** everything stays as normal game data. Only our notes are gone, so later the mod takes those pieces for yours.

## Known gaps

- Without a clothing stall wages stop at about 100 coins per pocket, so expensive wishes wait there. The economy could save for wishes at home too.
- A bought piece is never replaced by a nicer one, and rugs, straw hangings, trophies and banners are not bought.
- If you want the simple door or bed on purpose, set it back once after they changed it.
- Co-op: houses of players who are offline are not known. The trial works with paper money, so its pace is only roughly right.

## Decisions for the author

1. **May they change the front door?** You can see it from the street. Recommendation: yes, you named the doors, and it makes the houses look different. Built in.
2. **Only material prices, so a shelf costs 3 coins?** Recommendation: yes. Iron, cloth and leather make the nice things expensive by themselves, and the rest days keep it slow. Built in.
