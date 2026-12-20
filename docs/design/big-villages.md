# Big villages: what breaks, and what the mod can do

Status: **proposal**, waiting for the author. Written 2026-12-20. Nothing has been tried in the game yet. Sources and details: `big-villages-notes.md`.

## In one minute

1. **Removing the cap is the easy part.** It is one number. The test village already has it at 1000, which allows about 70,000 buildings. No fixed cap on villagers was found.
2. **The real problem is villagers who freeze.** They stop between home and work and stand there for the rest of the day. Six players describe this in large villages, five of them clearly. It hurts most on the fields.
3. **The second problem is cost.** Our own logs prove that the game lets your villagers go on when you're far. Even 400 m away they walk, work and bump into each other. People of other villages do sleep when you're far.
4. **The mod can help with both:** free stuck villagers, and let far villagers rest the way the game already does for other villages.
5. **First step:** let the next test session only watch and count. That shows why they freeze, before we build the cure.

How sure each statement is: **Proven** = our own logs or the game's data. **Reported** = players say so. **Likely** = follows from proven facts. **Guess** = nobody has checked.

## The caps in 2.7

| What | Limit |
|---|---|
| Buildings, normal | 70. In the Valley you get there step by step with the chapters |
| Buildings, setting at 200% | 140, the most the game's menu allows |
| Villagers | No fixed cap found. Only beds (up to 4 per house) and reputation hold you back |
| With the mod | As many as you like |

- The developers say the cap is there for speed, and that above 200% you are on your own.
- **A trap (Likely):** the same number also moves the goals for "Village", "Town" and "City". With a huge number your village may never become a City. The test village fits this: 41 buildings and still at a low stage.
- If you remove the mod later, all buildings stay. You just can't build or upgrade more while you are above the cap.

## What goes wrong, most important first

| # | Problem | How sure | Why it happens | What would settle it |
|---|---|---|---|---|
| 1 | **Villagers freeze** on the way to work, for hours or the whole day. Reloading helps | **Reported** by 6 players (2022 to May 2026), clearly by 5. With 800 people, 500 buildings, but also with 80 buildings spread far apart | **Guess**, see below | A record of frozen villagers, test step 6 |
| 2 | **Your villagers don't rest when you're far,** so every new one keeps costing, wherever you are | **Proven** up to 404 m: 12 of them were still active, from 216 m on. All 141 people of other villages were asleep, the nearest 113 m away | The game makes an exception for your own people (**Likely**) | What one villager costs: steps 1 to 4 |
| 3 | **Frozen farmers mean lost harvest.** Other jobs go on | **Proven** for woodcutters: logs are made whatever they do. **Reported** for the rest: only fields and orchards need the person there | Fields are the only work that is really done by hand | Compare production at 25 and 150 people, step 7 |
| 4 | **Stutter when work starts or ends,** or when you ride into the village | **Reported** by 3 players | Everybody looks for a way at the same time. **Likely** | Watch the slowest frames around 8:00 |
| 5 | **Many farm animals** cost a lot of FPS | **Reported** by 2 players (about 80 animals, "hundreds") | Each animal has the same kind of brain and walking system as a villager. **Proven** | Not in the first test. The test village has 77 |
| 6 | **The village's accounts get slow or crash.** One background task works through all buildings | Crashes there are **official:** fixed in 2022 and again in 2.7.0.2. Too slow in huge villages: **Guess** | One worker does all the maths | Step 7: is less made than the formula says? |
| 7 | **The buildings themselves** are more to draw and to load | **Reported**, mild: slightly lower FPS near 100 buildings, longer loading near 200 | More things on screen | Can't be fixed by us anyway |
| 8 | **Our own mod** could become slow | **Likely** | It sometimes searches the whole game, about 305,000 things | Measure our own time, always |

**Speed alone is not the wall.** One player ran over 500 buildings and 300 people and called it fine, apart from the freezing. With 25 villagers we measured no FPS loss at all, but the game was limited to 240
FPS, so a small loss would not show. Our data can't tell villagers and buildings apart.

**Not found:** villagers who stop eating, broken saves or long season changes because of village size. Comments on Nexus and Reddit could not be read, so this list may miss something. No report is about version 2.7, and the
game fixed some stuck villagers in 2.2 and 2.6. Maybe freezing is rarer now.

### Why do they freeze? Four suspects

The game builds an invisible **walking map** only around people and animals, 30 m around each of them. No map means no way to walk.

| Suspect | For it | Against it | Chance |
|---|---|---|---|
| **A. The walking map isn't ready,** or there is no room for more of it | Players saw animals stop walking too, while their animations went on. Animals and villagers share this system. Spread-out villages need more map. When a walk fails, the game makes the circle even **bigger** | Never seen in our small village | Best guess |
| **B. They wait for an answer** ("you have arrived") that never comes | They stay that way until the next part of the day, or until you reload | | Possible |
| **C. They were switched off** and not switched on again | Animals have this switch too | The animals' animations went on, they just didn't walk | Less likely |
| **D. Traffic jam** | "They line up on the road", and closing the mines helped | Doesn't explain animals | Plays a part |

The game has its own rescue: it moves a stuck villager along. But it seems to wait until you look away, and it seems to need a path. Without a path nobody comes.

**Ruled out:** Unreal's limit of 50 in a crowd (this game doesn't use that system), a limit of 255 somewhere, and too many objects in memory.

## What the mod can do

| Problem | What we do | Works from Lua? |
|---|---|---|
| Frozen villagers | **Village doctor.** Looks at a few villagers per second. Somebody who should walk but hasn't moved for 45 seconds gets help in steps: (1) restart the routine, (2) put them on good ground nearby, (3) bring them to work or home. Steps 2 and 3 only when you're not looking | Step 1 can be done (**tested** on a healthy villager, not on a frozen one). Step 2 is written for the builders, not tested. Step 3 is a function of the game, not tried |
| Villagers don't rest | **Far villagers rest.** More than 200 m away: stop the routine and stop building the walking map around them. Their work goes on as numbers, as you already decided for the builders. When you come closer than 160 m they wake up, at home or at work, whichever fits the hour. The game does exactly this for other villages | Stopping and restarting **worked** on one villager. The walking map has ready functions, not tried |
| Too much walking map | No map around people who sit, sleep or stand at a bench, even when they're near | Same functions |
| Everybody starts at once | Wake far villagers a few at a time | Easy |
| Farm animals | The same rest for animals | Later. Not looked into |
| The cap | Set the number | Yes |

**Never put to rest:** farmers, barn and orchard workers, your family, anyone you talk to, anyone on a quest, anyone leaving the village, and anyone the builders module is using.

**To check before we trust it:** does a resting villager still learn their job? If learning happens while walking and hammering, resting people would stop getting better.

**What Lua can't reach:** the background accounts, the drawing of buildings, how the walking map is built, and saving and loading. For those we can only create less work.

**What you can do without the mod:** lower the *view distance* in the graphics menu. The game uses it to decide who gets full attention (**Likely**, the gain is unknown). Save and reload when many stand still. Build homes near the work.

## The cheapest first version

**Watch only.** One small module, no changes to the game:
- Counts every 30 seconds: villagers, how many are walking, how many are frozen, FPS, and the time our own mod needs.
- Writes one long line for each frozen villager: is there a walking map under their feet, are they switched on, what are they waiting for, who stands next to them.

| The record says | Then it is | And we |
|---|---|---|
| No walking map under or in front of them | A | Let far villagers rest first. That makes room |
| Map is there, nothing is moving them | B | Village doctor, step 1 |
| They are switched off although you're close | C | Switch them on again |
| Somebody is 1 m away, also standing | D | Move one of them |

After that: the village doctor, then far villagers rest, then the cap.

## Test plan: one session, about an hour

Only in the test profile, saved under new names (`LV_Big50`, `LV_Big100`, `LV_Big150`). **Keys:** F10 = next step, F4 = skip, F3 = "I see somebody frozen right now". Before: graphics on low and the FPS limit off, so the
processor is what limits. The mod puts you on the same spot each time and says when you can move.

| Step | What happens | You do |
|---|---|---|
| 0 | Reads the unknown numbers: distances, tick times, size of the walking map | Nothing, 5 seconds |
| 1 | Measures at **25** villagers: 2 minutes in the day, then the start of work | Sleep until morning, stand still |
| 2 | Makes people, to **50**. Two ways are tried, and the log says which one worked. Then measures | Stand still |
| 3 | **100**, measures | Stand still |
| 4 | **150**, measures | Stand still |
| 5 | Switches at 150, one minute on and one minute off, twice each: far villagers rest, smaller walking map | Stand still |
| 6 | Freeze hunt. Watch only, then with the doctor on | Walk through the village for 5 minutes each. F3 when you see one |
| 7 | Compares what was made in a day with the formula, at 25 and 150 | Sleep one night |
| 8 | Save and load. Then changes the cap number and reads whether the village's stage changes with it | Say how many stand still, before and after |

**What to write down at each size:** average FPS, the slowest frames, how many walk, how many are frozen, milliseconds of our own mod.

**Good enough:** 60 FPS at 150 villagers, at most 2 out of 100 frozen, production within 5% of the formula, our mod below 1 millisecond on average.

**Risks:** making people is untried. If both ways fail, the test stops after step 1 and we look at decision 2. New people have no beds, so they get unhappy and may leave. That is fine for an hour.

Steps 0, 1 and the watching part need no new people, so they can ride along in the next builders test.

## Rules for all our modules

1. **Don't search the whole game again and again.** The makers of UE4SS call a full search "very slow". Find something once and keep it. Today we search for the player five times a second.
2. **Use the game's own lists:** it keeps one of all villagers and one of all buildings, sorted by village, and ready numbers for population and buildings.
3. **Work in slices.** Never all villagers or buildings in one go. A fixed number per tick, for example 5. A bigger village then takes longer to get through, but never stutters.
4. **Time budget:** all modules together stay below 1 millisecond per tick on average. The log shows the real number.
5. **One villager, one boss.** A shared list says which module is using whom. Builders, doctor and resting must ask there first. Otherwise the builders wake somebody the other module just put to rest.
6. **Limit what is visible.** The builders show at most 8 people. All modules together should stay below about 12.
7. **Always give back.** Switching off, an error or loading a save returns everybody to the game.
8. **Only move people when nobody looks.**
9. **Never hook the background accounts** (known rule), and no hooks on things that happen for every villager all the time.
10. **Sums instead of people.** If something can be worked out per building or per village, don't do it per villager.

## Decisions for the author

1. **How should the cap go away?**
   Recommendation: the mod raises it in steps while you build, so there is always room. Not one huge number, because that probably stops your village from becoming a City. We check this in the test.
2. **If the mod can't make people for the test, may we use a ready-made big save from Nexus?**
   Recommendation: only then, after the usual security check. The saves I found there are old and may not load in 2.7.
3. **What comes first after watching?**
   Recommendation: the village doctor, because freezing is what players complain about most. Resting comes right after, unless the record shows suspect A. Then resting is the cure and goes first.
