# Your spouse runs the village

Status: **works in the game** (2026-12-20, the author and the log): asked through the favour menu, gift taken, and 13 seconds later both Woodsheds made planks. Not seen yet: the gift through [Romance], loading the save
afterwards, losing the spouse. Idea by the author. Files: `spouse.lua`, `spouse_plan.lua`, `spouse_game.lua`, `tools/test_spouse.py`.

Why it fits: in real life villages look after themselves, because supply and demand do it. Simulating prices and inflation would be far too much for this game. So one person does that job: your wife or
husband looks at what the village needs and gives the work out. And it is something you earn.

## The three steps

| Step | What you have | What you do |
|---|---|---|
| **1. Alone** | You set every workplace yourself. F3 only shows what is running out (food, water, firewood) | Get married |
| **2. Married** | Your spouse advises you. The needs page speaks with their name: "Dagmara: we need planks, switch them on in the Woodshed." | Ask them to take over |
| **3. They take over** | They run the workplaces by what the village needs | Nothing. F6 still locks a workplace you want to keep |

## Asking

1. Talk to your spouse (**E**), pick **"I have a favour to ask of you"**, and then the new choice **"Would you run our workplaces for me?"** . F7 next to them does the same, for other languages or if
   the window causes trouble.
2. The answer depends on how they feel about you:
   - **Affection below 50:** "Manage your village? You hardly find the time to talk to me."
   - **Otherwise** they ask for one gift they would really like: "I'll do it. But first I would love a fang necklace. Then the work will go twice as fast."
3. You find that gift. The trader of rare goods sells them and moves to another village every season. They cost 500 to 1,000 coins, so it is a real goal in the early game.
4. Give it through **[Romance] > "I got you a little something"**, the game's own way. The game allows one gift per season, so asking the favour again with the gift in your bag works too.
5. "It's beautiful. Leave the workplaces to me." From then on they manage.

**Another gift instead?** If it suits them nearly as well, they accept it. A wrong one gets a friendly "That's kind, but...", and the mod doesn't take it.

**Later** the favour menu says "I would like to run the workplaces myself again." Starting again needs no second gift.

**"How's our little kingdom doing?"** is always answered with what the village needs most and what helps. That is the advice of step 2.

## Which gift

Every villager has one of four personalities. The game has its own table with points for each gift and personality, also one for husbands. The mod reads that table and picks from the two best ones, so nothing is guessed.
The choice is kept in the save.

**Proven:** the table can be read. For Radslawa (Free Spirit): Malmasia 15, dried dates 12, dried figs 12, flute 10, glass beads 10, and 7 for 14 others, such as golden ring, amber necklace, perfume and silk shawl. Husbands have a
table of their own. Everything from 65% of the best one is accepted, and they name two alternatives, so nobody is stuck searching for one item. The trader of rare goods had dried dates and a flute in the test save.

## What if

| | |
|---|---|
| Your spouse dies or leaves | Nobody manages. Your own settings come back, and the advice ends |
| You play on as your heir | The heir's spouse has to be asked |
| You already gave a gift this season | The game allows one per season, so use F7 next to them |
| You play without marrying | `manager = free` in the config: F7 works like today |
| Your spouse has a job | They keep it. Managing is something they do on the side |

## What we know

- **Proven (save):** affection, personality, partner and "gift given" are stored for every villager. Your wife in `LV_Lab` has affection 100 and works at the Fishing Hut, so the whole thing can be tested there.
- **Likely (dump):** the gift tables `DT_Gifts` and `DT_Gifts_Male` (points per personality), affection, personality and partner on the living villager. Reading them is harmless.
- **Proven in the game:** counting what you carry, taking items out of a storage, showing lines with a villager's name.
- **The dialogue window (seen by the author, 2026-12-20):** main choices with a spouse are "Let me take a closer look at you", "I have a favour to ask of you", "How's our little kingdom doing?", "[Romance]", "Where can I
  find...", "What's on your mind?", "Could you move a little?", "Be well, my love". The favours are real errands (taxes, debt, the Herald), so we leave them alone. Our choice
  **shows up in the game (seen by the author, 2026-12-20)**. It is number 4, right above "Actually, never mind...", and gets a copy of that choice's data, so for the game it means "back to the first menu". Mouse, number key and
  controller should work that way (not seen yet). The dialogue itself is not changed. If it can't be drawn, they bring it up themselves when you ask for a favour. Normal villagers have neither a favour menu nor the kingdom question. The voice still says the game's own line.
- The names of the four personalities are not in the files we can read. A guide names Busy Bee, Free Spirit and Romantic. Radslawa in `LV_Lab` is a Free Spirit, which is number 2.

## Build order

1. Who is your spouse, how do they feel, what gift do they want. Read only, one line in the log.
2. Asking, gift, taking over, stopping.
3. The needs page speaks with their name.
4. Step 1 for people who are not married: no manager, and only the warnings on F3.
