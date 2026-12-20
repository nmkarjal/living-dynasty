# Events and repairs: how it is built

Status: **written 2026-12-20, tested without the game only.** Rules and numbers are the author's approved design in `events-and-world.md`. All cards of the design exist except "Guests", which belongs to the
travelling merchants.

| File | What it does |
|---|---|
| `events.lua` | Calendar, fire, harvest feast, weddings, births |
| `events_cards.lua` | Storm, failed harvest, harsh winter, fever, good year, mild winter |
| `events_plan.lua` | Sums and rules without the game |
| `events_game.lua` | Everything that touches the game |
| `events_test.lua` | The test in the game |
| `repairs.lua` | Damaged parts: finding them, price, repair. Shared by events and `builders.lua` |
| `tools/test_events.py` (40 s), `tools/test_builders.py` (30 s) | Tests with a pretend village |

## Switches in `config.txt`

- `events_mode`: **log** = signs and messages marked "Only a trial". Nothing is damaged, taken or given, only the feast gathers people and wishes for ale. **test** = no calendar, the test below plus one fire and one feast to look
  at. **real** = the full thing, but each card only if its part of the test passed. Never tested = still a trial. Failed = the card never comes (a fire then costs logs instead).
- `events_level`: calm, normal, lively. `events_<card> = no` switches off one card: fire, feast, wedding, birth, storm, failed_harvest, harsh_winter, fever, good_year, mild_winter.
- `builders_repair = yes`: builders repair, also in `log` mode, as soon as the test line `repair` has passed.

## The calendar

A turn is a season, in long seasons about 10 days. Once per turn, after 8:00 and while you are awake, a card is drawn. The deck is kept in the save. About one bad card a year at normal.

**No bad card:** in the first two turns, after another bad one, while one is still going on, with fewer than 6 people, while people go hungry, or while something is damaged. It waits in the deck. Every bad card has a sign at
least 24 hours before, starts between 8:00 and 19:00 and never while you sleep. If the season ends first or people go hungry, it is called off. The game's own events count as cards.

## The cards

| Card | Drawn in | What happens | Needs these test lines |
|---|---|---|---|
| Fire | summer, winter | Smoke, flames, people with buckets, up to half of the walls and roofs of one building | damage, repair, flames |
| Storm | spring, autumn | 1 to 4 buildings lose 1 to 3 roof parts each. No wind or rain of our own | damage, repair, storm |
| Failed harvest | summer | In autumn 30% of all crops that arrive in the storage are lost, 15% with a Well and 10 fertilizer in storage | take |
| Harsh winter | autumn | Half again as much firewood for 5 days. One day of reserve always stays | take |
| Fever | winter, spring | 1 in 5 grown-ups work at 60% speed for 3 days. With medicine (one portion an hour from the storage) a day | speed |
| Good year | summer, autumn | A fifth more of all crops that arrive in autumn | give |
| Mild winter | winter | A quarter of the firewood stays in storage | give |
| Harvest feast, wedding | autumn, any time | Food, drink, people at the fire, mood | mood |
| Birth | read from the game | Message, mood +3, parents +15, for 3 days | mood, birth |

**Simpler than the design, on purpose:**
- Fields are never touched. The game's `DamageFields` can't be undone and we don't know what it does, so only what arrives in the storage counts, from the highest number seen. Taking something out and putting it back changes nothing.
- The sick don't cough: that mark belongs to Hard Times. Good cards in spring stay quiet. Only one mood bonus counts, the best one.

## Repairs

- Once a second one building is looked at. Finished parts below half condition are damaged (the game's own limit, likely). Events report theirs at once.
- Order: a new storage while that kind is full, then burnt or storm-damaged buildings, then new ones, then those that are only worn down (at most 3 at a time). Builders are divided by buildings as before.
- Price: the game's own list for that part, never more than it was made of, else half of that, at least one log. First the game's `Repair`, then the check, then the payment. If `Repair` does nothing, nothing is paid and it is never
  used again. If the storage gives nothing, the part goes back to how it was and the builders stop, like when building.
- Nobody repairs while it burns, or where the game's own builders are busy (`UnderRepair`).
- With nothing damaged the builders do exactly the same as before: three pretend villages gave the same log, line by line.

## The test in the game

`Events.startTest()` works in every mode, 3 to 7 minutes. `Events.testResult()` is nil while it runs, then "passed" or "failed: step (why); ...". It needs a finished house, kitchen or smithy, one firewood, a builder with 2.5 hours
of work left that day and the repair material. The log says `EVENTS TEST <step> passed/failed: ...` per step and `EVENTS TEST passed` or `EVENTS TEST failed: ...` at the end. A failed step is put back. Results are in
`data/events_tests.txt`, delete it to run `events_mode = test` again.

| Step | What it settles |
|---|---|
| list | Can the game's own events be read? |
| damage | Does `DecreaseCondition` count from 0 to 1, or must the value be written? The line shows the repair list the game made |
| flames | Can smoke and flames be placed and removed? |
| repair | Does `Repair(false)` put a part back to 1? |
| storm | The same for a roof |
| give, take | Can one firewood be put into the storage and taken out? `give` was never tried from Lua |
| mood, speed | Does one villager's goal rise by 15 and their speed fall to 60%, and go back? |
| birth | Can everybody's parents be read? |
| builder | Does one of our builders repair that wall and pay within 5 minutes? Failing at night or without a builder says nothing about the code |

## How sure is what

| | |
|---|---|
| Proven | Condition from 0 to 1 is saved, all 613 finished parts of the test save are above half. Item names. Walking and giving back people. Taking logs from the storage. Work speed |
| Likely (in the dump, never called) | `DecreaseCondition`, `UpdateCondition` fills the list below half with half the material, `Repair`, `UnderRepair`, effects, `LastEvents`, `Mother` and `Father`, adding items, mood |
| Guess | Size and place of smoke and flames, bucket in the hand, clapping. Newborns are below 2 years old and have their parents within an hour. Winter firewood per person (from `hardtimes_plan.lua`) |

## Known gaps

- With 1-day seasons fire, storm and fever never happen, because the sign needs a day.
- Crops you buy in autumn count as harvest. Crops you keep in your own chest don't.
- The big fire with buckets and the feast were never seen in the game. `events_mode = test` shows them.
- Villagers don't talk about any of this yet: `talk.lua` would need new kinds of news.
- After removing the mod, damaged parts stay until a hammer repairs them. Mood and speed: switch events off, load, wait a minute, save.

## How to continue

A new card is one entry in `CARDS` in `events_cards.lua`: seasons for the sign, test lines it needs, texts, and `step` or `hour` for what it does. Add its name to `ORDER`, `events_<name>` to `config.txt`, a step to `events_test.lua`
if it calls something new, and a check to `tools/test_events.py`. `Events.damage()` lists what is damaged, `Events.needs()` feeds the needs page.
