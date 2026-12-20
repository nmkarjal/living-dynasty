# Villagers talk to each other

Files: `talk.lua` (decides and shows), `talk_plan.lua` (thinking, no game access), `talk_game.lua` (everything that touches the game), `tools/test_talk.py`. Design by the author, see `CONTINUE.md`. Not tried in the game yet. The words are hand-written, there is no language model.

## What you see

- **It starts** after a vanilla bark (somebody within 6 m answers), between two people in a silent talk, or between two who sit next to each other. 3 or 4 lines, 2 to 4 seconds apart.
- The vanilla line stays as it is, voiced. Ours are text in the same list, with names. Mouths, voices, movement, mood and work are never touched.
- **Somebody leaves:** a short goodbye, then it ends. You walk away (20 m), or talk to one of them: it simply ends.
- **Distance as in the game:** fully visible within 8 m, gone at 14 m. A talk only starts within 9 m.
- **How often:** one talk at a time, at least 30 seconds of silence after each (`talk_pause`). The same two rest for about an hour in the game.
- Who answers a bark: the nearest person who stands or sits. Nobody who walks, sleeps, talks to you or is borrowed by another module. Lines meant for you, quests and songs are not answered. Children under 14 don't take part.

## Which conversation

There are 54 hand-written ones, in `talk_plan.lua`. After a bark, only one written for that kind of bark can answer (king, rain, mood and so on), and the other person speaks first. Otherwise the
module picks one that fits the moment: the bond of the two (couple, family, friends, rivals), the season, rain, sitting, evening, hunger, cold, and what is going on in the village. What fits the
moment goes before what fits always. A conversation is not heard again within 25 talks. If none fits, people stay silent.

What is going on in the village:
- Food, water or firewood running out (from Hard Times), and the same food every day.
- News from the last three days: a newcomer, a baby, a finished building, a higher tax.

## Relationships

A score per pair from -60 to 100, kept in the save. It starts a little different for everybody, higher for people who share a house or a workplace, and moves with each talk. Friends from 35, rivals
from -25. Now and then there is a quarrel (they are sore for a day, and talk as rivals) or rivals make up. Couples and families come from the game and never quarrel. It only changes which
conversation is picked, never anything else.

## The save

`number` (talks so far), `clock` (hours), `rel/` and `sore/` per pair, `own/` (when each written conversation was last heard), `news/`, `tax`. Pairs with somebody who left the village are forgotten.
Old saves may still hold records from the time words were written by a model (`topic/`, `line/`, `open/`, `lines`). They are deleted when the village is loaded, once, and the save is written.

## Proven, likely, guess

- **Proven in the game (test sessions of 2026-12-19):** making a line and keeping it visible, hearing barks with speaker, ID and text, silent talks (`Task` 22, `ResourceState` 4), sitting (`AM_Sit...`), the distance rule.
- **Proven offline:** everything in `tools/test_talk.py`, with a pretend village.
- **Likely, only from the dump or saves:** `Precipitation` (rain), `CurrentTax`, family IDs and `WorkPlaceReference` on the living villager. If one can't be read, it is left out.
- **Different from the test session:** lines get visibility 3, like the game's own, so they can't catch the mouse. The game's own timer for hiding a line is stopped (`K2_ClearTimer`). If that doesn't work, the line is switched on again every 0.4 s and the log counts it ("a hidden line was switched on").
- **Not known:** how it feels together with the many vanilla barks. `talk_pause` is the knob.

## Known gaps

- Deaths and departures are not mentioned: the module can't see the reason.
- Co-op: the lines are only on the host's screen.
- Conversations about furnishing and missing building material were dropped: no written conversation used them.
- The village tax from the economy can join the news later.
