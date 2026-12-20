"""Checks the numbers of docs/design/events-and-world.md. Run: python -I tools/sim/events_sim.py
A simple model, not the game. Everything marked GUESS is our own assumption. Takes a few seconds."""
import math
import random
from statistics import mean

YEARS, SEEDS = 8, 400
FOOD = 30            # food per person and day (players say, fits the saves)
SECONDS_PER_HOUR = 155   # two full hours in dumps/run4/mod_log.txt took 160 and 153 s (the builders module uses 90)
WALK, DETOUR = 1.5, 1.25 # same as the builders module

# Where the waggoners stand, in metres (saves, Valley). The player's village in LV_Test1.
HOME = (648, -142)
PLACES = {"Blue": (-449, -814), "Green": (-102, -863), "SkyBlue": (203, -762), "Red": (484, -418), "Pink": (403, -191),
          "Orange": (-423, -146), "Yellow": (-449, 773), "Purple": (471, 688), "NavyBlue": (-725, -725), "Burgundy": (-921, 55)}


# ---------------------------------------------------------------- 1. the deck of cards
def new_deck(rng):
    """Eight cards: 3 quiet, 3 good, 2 bad."""
    cards = ["quiet"] * 3 + ["good"] * 3 + ["bad"] * 2
    rng.shuffle(cards)
    return cards


def vanilla_bad_chance():
    return 0.5       # GUESS: half of the game's own events are bad


def draw_years(rng, rule="deck", vanilla=True, turns=YEARS * 4, count_vanilla=True, hold=False):
    """One card per turn (a season, or 10 days of a long season)."""
    cards, story, chance = new_deck(rng), [], 0.0
    for turn in range(turns):
        if hold and story and story[-1] == "bad":
            chance = -0.2                           # GUESS: we set the game's own chance back, so it waits too
        chance = min(1.0, chance + 0.2)             # likely: the game adds 0.2 per season until something happens
        if vanilla and rng.random() < chance:
            theirs = "bad" if rng.random() < vanilla_bad_chance() else "good"
            story.append(theirs)
            chance = 0.0
            if rule == "deck" and count_vanilla and theirs in cards:
                cards.remove(theirs)                # the game's event replaces one of our cards of the same kind
            continue
        if rule == "dice":
            story.append(rng.choices(["quiet", "good", "bad"], [3, 3, 2])[0])
            continue
        if not cards:
            cards = new_deck(rng)
        pick = 0
        if turn < 2 or (story and story[-1] == "bad"):   # nothing bad at the start, never right after another bad one
            pick = next((i for i, card in enumerate(cards) if card != "bad"), None)
        if pick is None:
            story.append("quiet")                   # only bad ones left: wait
            continue
        story.append(cards.pop(pick))
    return story


def longest(story, card):
    best = run = 0
    for item in story:
        run = run + 1 if item == card else 0
        best = max(best, run)
    return best


def check_deck():
    print("1. HOW OFTEN (8 years, 32 turns, %d runs)" % SEEDS)
    for name, rule, vanilla, counted, hold in (("plain dice", "dice", False, False, False), ("deck alone", "deck", False, False, False),
                                         ("deck, the game's events on top", "deck", True, False, False), ("deck, the game's events counted", "deck", True, True, False),
                                               ("the same, and the game waits too", "deck", True, True, True)):
        runs = [draw_years(random.Random(seed), rule, vanilla, count_vanilla=counted, hold=hold) for seed in range(SEEDS)]
        quiet = mean(run.count("quiet") for run in runs) / YEARS
        worst = max(longest(run, "bad") for run in runs)
        unlucky = sum(run.count("bad") > run.count("good") for run in runs) / len(runs)
        print("   %-32s per year: good %.1f  bad %.1f  quiet %.1f  | most bad in a row %d | villages with more bad than good %3.0f%%"
              % (name, mean(r.count("good") for r in runs) / YEARS, mean(r.count("bad") for r in runs) / YEARS, quiet, worst, unlucky * 100))


# ---------------------------------------------------------------- 2. a fire, in steps of 5 game minutes
def fire(helpers, buckets, arrive, smoke=30, grows=50, limit=0.5, parts=20):
    """Returns damaged parts and minutes until it is out. GUESS: all numbers. Burns out by itself at the limit."""
    heat, damage, minute, water = 1.0, 0.0, 0, buckets * 10   # one bucket holds 10 fillings (saves)
    while heat > 0.05 and damage < limit and minute < 24 * 60:
        minute += 5
        burning = minute > smoke
        if burning:
            heat *= 2 ** (5 / grows)
        if minute > arrive and water > 0:
            used = min(water, helpers * 0.5)                  # a filling every 10 minutes per helper
            water -= used
            heat -= used * 0.11
        if burning and heat > 0:
            damage += heat * 0.011
    return min(parts, math.ceil(min(damage, limit) * parts)), minute


def check_fire():
    print("\n2. FIRE in a building with 20 parts (damaged parts, minutes until it is out)")
    for name, args in (("nobody can help, no water", (0, 0, 0)),
                       ("6 people, 1 bucket, no well near", (4, 1, 60)),
                       ("6 people, well, 2 buckets", (4, 2, 40)),
                       ("24 people, well, 4 buckets, far from it", (6, 4, 60)),
                       ("24 people, well, 4 buckets, close", (6, 4, 35)),
                       ("the same, and you help (counts as 3)", (9, 4, 35)),
                       ("80 people, 10 buckets", (8, 10, 35)),
                       ("you alone, quick, 2 buckets", (3, 2, 20))):
        hurt, minutes = fire(*args)
        logs = hurt * 1.5 * 0.5                               # GUESS: repair costs half, a part has about 1.5 logs
        print("   %-42s %2d parts  %4d min  about %2.0f logs to repair" % (name, hurt, minutes, logs))


# ---------------------------------------------------------------- 3. failed harvest and harsh winter: does the food last?
def food_year(days, people, harvest_loss, reserve, reacts, harvest_share=0.4, margin=1.1, one=True):
    """One value per day. Harvest comes on the first autumn day. Returns the longest time without food."""
    need = people * FOOD
    daily = need * margin * (1 - harvest_share)
    store, empty, longest_empty = reserve * need + harvest_share * need * days * margin, 0, 0   # last year's crops reach exactly to autumn
    for day in range(days, days * 11):                        # starts in the first summer, autumns at 2, 6 and 10 seasons
        season, first = (day // days) % 4, day % days == 0
        bad_year = day < days * (3 if one else 7)
        if season == 2 and first:
            store += harvest_share * need * days * 4 * margin * ((1 - harvest_loss) if bad_year else 1)
        extra = 1.0
        if reacts and day < days * (6 if one else 10):
            extra = 1.25                                      # GUESS: from the sign in summer on, +25% hunting, fishing and so on
        store += daily * extra - need
        store = max(store, -need)
        empty = empty + 1 if store <= 0 else 0
        longest_empty = max(longest_empty, empty)
    return longest_empty


def check_harvest():
    print("\n3. FAILED HARVEST, village of 24 with 3 days of reserve, crops are 40% of its food, longest time without food in days")
    print("   %-56s %8s %8s %8s" % ("", "3 days", "10 days", "30 days per season"))
    for margin, kind in ((1.1, "makes 10% more than it eats"), (1.0, "makes just enough")):
        for loss in (0.15, 0.3, 0.5, 1.0):
            for reacts in (False, True):
                row = [food_year(days, 24, loss, 3, reacts, margin=margin) for days in (3, 10, 30)]
                print("   %-28s lost %3.0f%%  %-16s %8d %8d %8d" % (kind, loss * 100, "others do more" if reacts else "nobody reacts", *row))


# ---------------------------------------------------------------- 3b. illness
def illness(rng, people, herbalist, warned, work=0.6, lasts=3, most=0.2):
    """Returns the most sick at once and the lost work in person-days. GUESS: all numbers."""
    sick, healthy, lost, peak = [lasts] * max(1, people // 12), people - max(1, people // 12), 0.0, 0
    chance = 0.45 * (0.5 if herbalist else 1) * (0.7 if warned else 1)     # new cases per sick person and day
    while sick:
        peak = max(peak, len(sick))
        lost += len(sick) * (1 - work)
        new = sum(rng.random() < chance * healthy / people for _ in sick)
        new = min(new, healthy, max(0, math.ceil(people * most) - len(sick)))
        healthy -= new
        sick = [d - (1.5 if herbalist else 1) for d in sick if d - (1.5 if herbalist else 1) > 0] + [lasts] * new
    return peak, lost


def check_illness():
    print("\n3b. FEVER (sick people work 40%% slower, %d runs)" % SEEDS)
    for people in (12, 24, 80):
        for herbalist in (False, True):
            runs = [illness(random.Random(seed), people, herbalist, herbalist) for seed in range(SEEDS)]
            print("   %2d people, %-31s sick at once: usually %2.0f, at worst %2d | lost work %4.1f days of one person"
                  % (people, "herbalist with medicine, warned" if herbalist else "nothing done", mean(r[0] for r in runs), max(r[0] for r in runs), mean(r[1] for r in runs)))


# ---------------------------------------------------------------- 4. the neighbours
def neighbours(rng, turns=YEARS * 4, help_weakest=False, pull=0.2, share=True, rescue=True):
    """Each village has one number from 0 to 100. Below 35 struggling, above 65 doing well (5 points to get back)."""
    state = {name: 50.0 for name in PLACES}
    word = {name: "fine" for name in PLACES}
    count = {"poor": 0, "fine": 0, "rich": 0}
    changes, news, longest_poor, poor_for, together = 0, [], 0, {name: 0 for name in PLACES}, 0
    decks = {name: new_deck(rng) for name in PLACES}
    for _ in range(turns):
        told = 0
        valley = rng.random() < 0.06                          # a dry summer hits everybody
        for name in PLACES:
            if not decks[name]:
                decks[name] = new_deck(rng)
            card = decks[name].pop()
            if card == "bad" and sum(w == "poor" for w in word.values()) >= 4:
                card = "quiet"                                # never half the valley at once
            state[name] += {"good": 14, "bad": -20, "quiet": 0}[card] * rng.uniform(0.7, 1.3) - (8 if valley else 0)
            state[name] += pull * (50 - state[name])
            if rescue and poor_for[name] >= 2:                # after two turns relatives and the church step in
                state[name] += 12
        if share:                                             # the best-off village sells to the worst-off
            low, high = min(state, key=state.get), max(state, key=state.get)
            state[low] += 4
            state[high] -= 2
        if help_weakest:
            state[min(state, key=state.get)] += 15            # you bring what they lack
        for name in PLACES:
            state[name] = max(0, min(100, state[name]))
            old = word[name]
            if state[name] < (40 if old == "poor" else 35):
                word[name] = "poor"
            elif state[name] > (60 if old == "rich" else 65):
                word[name] = "rich"
            else:
                word[name] = "fine"
            count[word[name]] += 1
            told += word[name] != old
            poor_for[name] = poor_for[name] + 1 if word[name] == "poor" else 0
            longest_poor = max(longest_poor, poor_for[name])
        changes += told
        news.append(told)
        together = max(together, sum(w == "poor" for w in word.values()))
    total = sum(count.values())
    return {k: v / total for k, v in count.items()}, changes / turns, longest_poor, together


def check_neighbours():
    print("\n4. NEIGHBOURS (10 villages, 8 years, %d runs)" % SEEDS)
    for name, options in (("no help from you", {}), ("you help the worst one every turn", {"help_weakest": True}),
                          ("no pull back to the middle", {"pull": 0, "share": False, "rescue": False})):
        runs = [neighbours(random.Random(seed), **options) for seed in range(SEEDS)]
        coins = mean(r[0]["poor"] * 0.6 + r[0]["fine"] + r[0]["rich"] * 1.4 for r in runs)
        print("   %-34s struggling %2.0f%%  fine %2.0f%%  well %2.0f%% | news per turn %.1f | longest bad time %d turns | most at once %d | vendor coins %.2f x vanilla"
              % (name, *[mean(r[0][k] for r in runs) * 100 for k in ("poor", "fine", "rich")], mean(r[1] for r in runs), max(r[2] for r in runs), max(r[3] for r in runs), coins))


# ---------------------------------------------------------------- 5. prices: can you get rich by carrying goods around?
def check_prices():
    print("\n5. BUY IN A VILLAGE WITH PLENTY, SELL WHERE IT IS SHORT (profit per 100 coins of goods)")
    for dear, cheap in ((1.25, 0.80), (1.20, 0.85), (1.15, 0.90)):
        row = []
        for buy, sell in ((1.5, 0.5), (1.2, 0.8)):            # players say; the second one with all talents, buy price is a GUESS
            row.append(100 * (dear * sell - cheap * buy))
        print("   dear +%2.0f%%, cheap -%2.0f%%:  without talents %+4.0f   with all talents %+4.0f" % ((dear - 1) * 100, (1 - cheap) * 100, *row))


# ---------------------------------------------------------------- 6. how long a trader walks
def check_roads():
    print("\n6. TRADERS ON FOOT TO THE TEST VILLAGE (straight line x %.2f, %.1f m/s)" % (DETOUR, WALK))
    for name, spot in sorted(PLACES.items(), key=lambda item: math.dist(item[1], HOME)):
        metres = math.dist(spot, HOME)
        print("   %-9s %5.0f m  %4.1f game hours" % (name, metres, metres * DETOUR / WALK / SECONDS_PER_HOUR))


if __name__ == "__main__":
    for check in (check_deck, check_fire, check_harvest, check_illness, check_neighbours, check_prices, check_roads):
        check()
