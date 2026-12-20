# Events and the world around the village

Status: **approved by the author on 2026-12-20**, all five decisions as recommended. Written 2026-12-20. Nothing is built and nothing was tried in the game. Roadmap numbers 5 and 6, with an outlook on 9.
Simulation: `tools/sim/events_sim.py`. Sources, raw data and dead ends: `events-and-world-notes.md`.

Labels: **Proven** = seen in the game, a save or our logs. **Likely** = the game has a matching function or value, nobody has tried it. **Players say** = from forums and guides. **Guess** = our own assumption.
All numbers without a label are our starting values and can be changed.

## The one-page version

**One deck of cards, shared by the whole valley.** Every season your village draws a card: quiet, good or bad. The other villages draw from decks of their own. So the same things that happen to you happen to them,
you hear about it, and you can help each other.

1. **A sign.** "It hasn't rained for days. Keep water near the houses."
2. **It happens.** Smoke at the Kitchen. Villagers run with buckets, and you can join in.
3. **The damage.** A few burnt walls. The needs page shows what is missing, the builders repair it.
4. **The memory.** People talk about it for days. The next village sends planks, because you sold them bread in their bad winter.

**Good things count as much as bad ones.** Per year about 1.6 good cards, 1.1 bad ones and the rest quiet. Never two bad ones in a row. Feasts for a harvest, a wedding or a birth are a bigger part of this than fires.

**Events never kill anybody and never destroy a whole building.** They cost wood, food, time and mood. Only Hard Times, which you have already approved, can cost you people.

**The smallest version that is fun:**
- First **one fire and one feast**.
- Then **neighbours who have good and bad years**: their merchants have more or less money and goods, and helping them is remembered.

**What we build on:** the game has its own events, with ready functions to damage buildings and fields and to fill a merchant's bags (likely). But its events come without a warning and only when a season ends. So we
use its functions and run our own calendar.

## How often, and why it stays fair

A **turn** is one season. In seasons longer than 10 days it is 10 days, so a 30-day season has three turns. Each deck has 8 cards: 3 quiet, 3 good, 2 bad. When it's empty, it is shuffled again.

| 8 simulated years, 400 villages | Good per year | Bad per year | Most bad ones in a row | More bad than good |
|---|---|---|---|---|
| Plain dice | 1.5 | 1.0 | 5 | 15 of 100 villages |
| **Deck alone** | 1.5 | 1.0 | 1 | none |
| Deck, the game's own events on top | 1.7 | 1.4 | 5 | 19 of 100 |
| **Deck, the game's events count as a card, and the game waits after a bad one** | 1.6 | 1.1 | 1 | 1 of 100 |

How often the game's own events come, that half of them are bad, and that we can make the game wait by setting back its chance, are assumptions.

**Rules that always hold**
- **No bad card** in your first two turns, with fewer than 6 villagers, while people go hungry, or while the last damage isn't repaired. It goes back into the deck.
- **A sign first,** at least half a day before, with a reason you can see. One message, and an entry on the needs page that says what helps.
- **Bigger village, bigger event, but not more often.** That is our small version of RimWorld, where threats grow with wealth.
- **Nothing starts while you sleep or skip time.** What has already started is settled by the same sums, whether you watch or not.
- **When in doubt, it doesn't happen.** If the mod can't read the building, the storage or the people, the card is put back and the log says why. Every change is checked after it was made.
- **It always ends.** Fires burn out, the sick get well, neighbours recover.

## The events

**Bad ones**

| Event | The sign | What you see | What it costs | What helps | When |
|---|---|---|---|---|---|
| **Fire** | Dry days in summer, or much heating in winter | Smoke for half an hour of game time, then flames. People run to the well | 1 to 10 of about 20 building parts are damaged. Never below 20% condition | A well close by, buckets, you carrying water | Summer, winter |
| **Storm** | Wind the evening before | Damaged roofs in the morning | 1 to 4 buildings, a few parts each | Builders, spare straw and logs | Autumn, spring |
| **Failed harvest** | No rain in summer, a message and talk about it | Thin fields | 30% of the crops | Water and fertilizer lower it to 15%. Hunters and fishers fill the gap | Seen in summer, felt in autumn |
| **Harsh winter** | The birds leave early | More smoke, people stay closer to the fire | Half again as much firewood for 5 days, or until spring. Our extra part stops at one day of reserve | A woodshed at work in autumn | Seen in autumn |
| **Fever** | "They have the fever in the next village" | Some people cough and walk slowly | Up to 1 in 5 people work 40% slower for 3 days | An Herbalist's Hut with medicine in storage, several kinds of food | Winter, spring |

**Good ones**

| Event | What you see | What it brings | What you do |
|---|---|---|---|
| **Harvest feast** | Announced 2 days before. In the evening up to 8 people stand at the fire, clap and talk | Mood +10 for 3 days, less when there is little to eat and drink | Have ale and good food in storage. Nothing there? Then it's a small feast, no punishment |
| **Wedding** | The couple is named, then a small feast | Mood +5, +15 for the couple | The same. It comes whenever two villagers marry (the game has this, likely), not from the deck |
| **Birth** | Message, neighbours talk about it | Mood +3, +15 for the parents | Nothing |
| **Good year** | Full fields, a message in autumn | 20% more crops | Storage space |
| **Mild winter** | No snowstorms, good mood | A quarter less firewood | Nothing |
| **Guests** | A merchant comes to your village for a day | Goods you don't make, coins for yours | Trade with them |

**Which modules are touched**

| Event | Builders | Hard Times | Production Manager | Economy | Forestry | Talk | Needs page |
|---|---|---|---|---|---|---|---|
| Fire, storm | repair it | - | makes the material | a burnt stall is closed | wood is needed | yes | what is missing |
| Failed harvest | - | can follow, if you do nothing | more meat and fish | grain gets dearer | - | yes | how long the food lasts |
| Harsh winter | - | can follow, if you do nothing | more firewood | - | more trees | yes | firewood |
| Fever | fewer hands | uses the same "sick" mark, but never counts as hunger | makes medicine | less to sell | - | yes | who is sick |
| Feasts | - | never while people are hungry | makes ale and pies | treats, guests | - | yes | "Needs 20 ale, you have 6" |

One new thing for the builders: **today ours only build, they don't repair.** That has to come with the first fire.

### Do the numbers work?

**Fire**, in a building with 20 parts (how fast it spreads and what repairs cost are guesses):

| | Damaged parts | Out after | Wood for the repair |
|---|---|---|---|
| Nobody can help, no water | 10 | 2 h 15 | about 8 logs |
| 6 people, one bucket, no well near | 10 | burns out by itself | about 8 logs |
| 6 people, a well, 2 buckets | 2 | 1 h 15 | about 2 logs |
| 24 people, well far away | 3 | 1 h 30 | about 2 logs |
| 24 people, well close by | 1 | 55 min | about 1 log |

So one well and a second bucket are worth more than 18 more villagers. Hours are game hours. One of them takes about two and a half real minutes.

**Failed harvest.** Village of 24, 3 days of food in reserve, crops are 40% of its food (a guess). The longest time with too little to eat:

| Lost crops | 3-day seasons | 10-day seasons | 30-day seasons |
|---|---|---|---|
| 30%, and others hunt and fish more | none | none | none |
| 30%, nobody reacts | none | up to 5 days | up to 29 days |
| 50%, nobody reacts | none | 3 to 13 days | 25 to 53 days |
| Everything, and others do more | none | 8 to 23 days | 58 to 91 days |

So 30% is a real problem that anybody who reacts can solve. The sign comes a whole season earlier, which is enough time. Losing everything would break a village with long seasons, so that never happens.

**Fever.** In a village of 24, usually 4 people are sick at once, and 2 with a herbalist. At worst 5.

## The world around you

**What is there today.** The Valley has 11 villages with 118 buildings, 113 residents, 31 merchants in the villages and 10 waggoners (proven).

| | In vanilla |
|---|---|
| Villages | The same buildings and the same people in spring and summer. Everyone is just older (proven) |
| Merchants | Coins and goods stay exactly the same for more than a day, and are new after the season change (proven for one change) |
| Merchants' money | All 32 together had 47,800 coins in summer, most of them 1,000 to 2,700 each (proven) |
| Waggoners | Stand at the same spot in both seasons. The wagon is a fast travel point, it never moves (first part proven, second likely) |
| People who do travel | A trader of rare goods was in one village in spring and in another in summer. Three musicians turned up in summer (proven) |

### Every village has good and bad years

Each neighbour has one word: **struggling**, **fine** or **doing well**. It comes from its own cards, a little from its neighbours, and from you.

| | Struggling | Doing well |
|---|---|---|
| Merchants' coins | 40% less | 40% more |
| Goods | Half as much of what they lack, for example food | More of what they are known for |
| Prices (later) | What they lack costs up to 20% more. They also pay you more for it | What they have plenty of is up to 15% cheaper |
| Guests at your stalls (with the economy) | Fewer | More |
| News | "Rolnica lost a third of its grain" | "They built a second oven in Hornica" |

This happens once per turn, right after the game has filled the merchants' bags. If the mod is removed, the next season brings back normal merchants (likely). Their buildings don't change. You notice it at the
merchants, in the news and in what people say.

| 10 villages, 8 simulated years | Struggling | Fine | Doing well | Longest bad time |
|---|---|---|---|---|
| Without you | 9% of the time | 75% | 16% | 4 turns |
| You help the worst one every turn | 2% | 71% | 28% | 3 turns |
| Without our recovery rules | 20% | 46% | 34% | 28 turns, that village is lost |

All merchants together have about as much money as in vanilla (3% more).

### The world remembers

- **How you help:** simply sell a struggling village what it lacks. No menu and no quest. A merchant's goods never change by themselves during a season, so the mod can see what you brought.
- **What you get:** that village remembers. After your next fire or bad harvest it sends something: 20 planks, 30 loaves, or two people who help with the repair for a day.
- **If you don't help, nothing bad happens.** No village gets angry with you in the first version.
- Friendship is kept with the save and shows on the needs page as one line per village.

### Traders who really travel

A merchant from another village sets off in the morning, walks, trades with you at your stall or fire for some hours, and goes home.

- **Near you** you see a real person walking in. **Far away** only the clock runs.
- **The distances fit.** On foot, the two nearest villages are 1.3 and 1.7 game hours away from the test village, the farthest one 8.5. So six of the ten can come and go within a long day, the others stay the night.
- **What they carry** comes from their village: cheap things where they have plenty, and they ask for what is missing at home. So a visit tells you how their year is going.
- **First version:** you only see them in and around your village. Meeting them on the road comes later. We don't know where the roads are, and the game only prepares walking paths close to people (likely).
- **A horse and wagon** would be nice. The game's wagon is a fixed object with a horse on it. Not planned.

## The small first version

**Events, version 1: one fire, one feast, one calendar**
1. The calendar draws a card per turn and gives the sign. All cards except two are "quiet" at first.
2. **Fire** at a house, Kitchen or Smithy. Smoke, flames, up to 6 villagers with buckets, damage, then repair by the builders.
3. **Harvest feast** in autumn, and the same feast for a wedding. It goes on the needs page, so the Production Manager prepares for it.
4. One line in the log for every decision, and a test switch that starts each of them at once in the test village.

**World, version 1: the neighbours' year**
1. One word per village, at most one piece of news per turn. The rest is on the needs page.
2. Merchants' coins and goods follow it.
3. You help by selling what they lack. They help you after your next bad card.

No prices, no travelling and no new people yet. It's fun without them: you have a reason to ride to a certain village, and something comes back.

## Order to build in

| Step | What | Why here |
|---|---|---|
| 0 | Read the game's own event list and five short tests (below) | Decides how much we have to build |
| 1 | Calendar, fire, repairs, feast | The biggest "my village is alive" for the least work |
| 2 | Neighbours' year, news, help and memory | Small, needs no walking people |
| 3 | Storm, failed harvest, harsh winter, fever, good year | New cards for a system that works by then. Fever arrives from a neighbour, a dry summer hits everyone |
| 4 | Travelling merchants | The hardest part. Profits from the walking we learn with the builders |
| 5 | Prices and guests at your stalls | Together with the economy, which needs the same thing |
| Later | Traders on the road, bandits | See the outlook |

**If you only want 80% of the feeling:** steps 1 and 2.

## What the game already has

| For | In the game | How sure |
|---|---|---|
| Season events with choices | A list of events, a window with buttons, a history, and conditions for each event | Names proven, never used by us |
| Their rhythm | Our saves show a chance of 0 in spring, 20% in summer and 40% in autumn, with no event so far | Proven values. "It adds 20% per season until something happens" is likely |
| What they do | Storms that damage buildings, vermin in the storage, a fever night, dark clouds that lower the mood | Players say |
| Starting one by name | `FireEventCheat`. It also checks the event's conditions, so it may refuse | Likely. We don't know the event names yet, the first test reads them |
| Damage to buildings and fields | `DamageBuildings` and `DamageFields`, both made for events | Likely |
| Damaged parts | Every part stores its condition (proven, up to 5% lost on average in the first seasons) and the material for its repair (likely) | Mixed |
| Repairs | Vanilla builders and your hammer repair. Only below half condition | Second part: players say |
| Smoke and flames | Campfire, fire bowl and chimney smoke effects are loaded, and a function to place them exists | Likely |
| Feast | Clapping and listening animations are used by the game (proven), also musicians for taverns (proven) | Starting them on your villagers: likely |
| Mood and work speed | Work speed proven, mood likely. Both go through our shared `influence.lua` | |
| A merchant's bags | Functions to add and remove items, and one that fills them | Likely |
| Vanilla rumours | Villagers already have a "rumours" talk that knows about damage and missing food in your village | Likely. Our news could be told there later |

**Why not just add our own cards to the game's list?** Its system draws once, when a season ends, and starts at once. No sign before it, nothing to do during it. A forum post of 2023 also says the events were switched off
on the Oxbow map, where your co-op village is. Our calendar works on both maps and can still use the game's functions.

**A danger we found for the economy:** the game's price function must not be hooked. Market stalls use it too, in the background calculation where a hook of ours crashed the game. Prices can be changed in the item list
instead, only while you stand near a foreign merchant (guess, to be tested). Roadmap number 7 still says "one price function to hook".

## Test in the game first

Best as one test that runs by itself in a village you throw away. About 10 minutes, the results go to the log.

1. **Read the game's event list** (names, texts, effects, chances). Changes nothing.
2. **Damage** one wall to 45%, show flames for 20 seconds, repair it again. Does it look right, and does the damage survive saving and loading?
3. **Change a foreign merchant's** coins and goods. Do you see it when you trade? Is it normal again after the season change?
4. **Bring a foreign merchant** into your village and send them home. Can you trade with them there? *This decides step 4.*
5. **Change one price** while you stand next to a merchant, and put it back. Does the trade window use it?

**If number 2 fails,** a fire costs wood from the storage and closes the building for a day instead. **If number 4 fails,** we use the game's own function for a visiting gift seller.

## What could go wrong

| | What we do |
|---|---|
| You save in the middle of a fire | It goes on after loading from where it was |
| A village is in bad shape and keeps drawing bad cards | Not possible, bad cards wait until it's repaired and nobody is hungry |
| Failed harvest and harsh winter one after the other | Not possible, never two bad ones in a row. The game's own event could still come if we can't make it wait |
| Getting rich by carrying goods around | With 25% dearer and 20% cheaper, a player with all trade talents would earn 4 coins per 100. With 20% and 15% it's a small loss. So we use those. What the talents do to buying prices is a guess |
| Co-op | The host decides and calculates. Later |
| Mod removed | Damage stays until repaired. Merchants are normal again next season. A visiting merchant must be sent home first |
| It gets too much | One switch: calm, normal, lively. And each event can be switched off |

## Borrowed from Bannerlord, RimWorld and real life

| From | Taken | Left out on purpose |
|---|---|---|
| Bannerlord | Villages that grow and struggle, shortages that make things dearer, traders between them | Wars, armies, burnt villages |
| RimWorld | Bigger village, bigger events. Calm times between bad ones. A story you remember | Death spirals, bad luck without a warning |
| Real life | Dry summers, hard winters and fevers hit a whole region. People fight a fire together. A feast after the harvest. Neighbours you helped help you | The real cruelty of it. Historians doubt that villages shared much in a famine. Ours are nicer |

## Outlook: bandits and guards (number 9)

Nothing to decide yet. No village raids were found in the game, but bandits and their camps exist, and the game can place a camp (likely).

- **Simple first step:** a camp near a trade route. Traders come late or not at all until you clear it. That's a threat without anybody attacking your village.
- **Later, if you want it:** a few bandits come at night, with a warning before. They steal from the storage and don't kill. How many depends on what your village is worth. Guards and a watchtower lower the loss.
- **No wars.** At most a village that is cross with you and sells you less.

## Decisions for the author (all five approved as recommended, 2026-12-20)

1. **Start with one fire and one feast, then the neighbours?**
   Recommendation: yes. The other way round you would first get a world that changes quietly in the background, and your own village would stay as it is for longer.
2. **Can an event kill somebody?**
   Recommendation: no, only Hard Times can. Otherwise a fire or a fever could take a villager you have had for years, through bad luck. More dramatic, but it feels unfair quickly.
3. **Do the game's own events stay on?**
   Recommendation: yes, and each counts as a card. They bring stories and choices we don't have to write. Switched off, you would get a warning before everything, but fewer different things would happen.
4. **About one bad and one or two good things a year as the normal setting?**
   Recommendation: yes, with "calm" and "lively" to choose from. At twice as many, something would be broken most of the time, and the builders would hardly build anything new.
5. **Should travelling merchants be the real ones from the other villages?**
   Recommendation: yes, if test 4 works. You meet someone you know, and they're really missing at home. The alternative is a new stranger each time: safer for the save, but nobody you would recognise.
