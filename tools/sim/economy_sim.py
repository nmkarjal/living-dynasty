"""Living Village: small simulation of the village economy rules in docs/design/economy.md.

Run:  python -I tools/sim/economy_sim.py            all tables (a few seconds)
      python -I tools/sim/economy_sim.py normal     one village, printed season by season (tiny, poor, normal, rich, growing)

One step is one in-game day. Every village is run twice with the same luck: once as plain vanilla and once with the module,
so the difference can be measured directly. All coins are counted: the run stops with an error if a coin appears or
disappears anywhere except at the village border.

Source of each number: [live] read from the running game, [save] from a save, [items] from items.csv,
[players] reported by players, [guess] our assumption, [rule] our own design choice.
"""
import random
import sys
import time

# ---- vanilla model -------------------------------------------------------------------------------------------------
NEED = 30.0                  # food, water and wood per villager per day [players], fits the co-op save [save]
STALL_VALUE_PER_HOUR = 22.5  # base value sold per hour per Diplomacy level [live at level 2, scaling is a guess]
STALL_HOURS = 10.4           # working hours per day [save: production runs from about 08:00 to 18:30]
STALL_PAYS = 0.5             # share of the base price a vanilla stall pays [players]. One live sample says about 5, see the table at the end
MOOD_SPEED = 0.2             # +-20% work speed at +-100 mood [players]
FOOD_PER_SKILL = 45.0        # food made per worker, day and skill level [guess: a level 5 worker feeds about 7]
WOOD_PER_SKILL = 100.0       # wood value [save: 2 woodcutters of level 10 made about 2100 a day]
WATER_PER_SKILL = 180.0      # [guess]
GOODS_PER_SKILL = 33.0       # base coins of trade goods [save: 3 hunters of level 8, about 800 a day after ingredients]
TAILOR_PER_SKILL = 100.0     # base coins of garments [save: waterskins at 20% intensity, level 7 worker]
BREWER_PER_SKILL = 60.0      # base coins of treats [guess]
MATERIAL_SHARE = 0.4         # part of a garment's or treat's price that is used up as trade goods [guess]
FOOD_VALUE = 0.4             # coins per point of food [items: middle of bread, meat and soup]
SEASON_FOOD = (0.9, 1.2, 1.3, 0.6)  # [guess]
REPUTATION_PER_DAY = 80      # from quests and so on [save: 650 after about 8 days in the co-op save]
REPUTATION_PER_WORKER = 100  # the game has a table for this, its numbers are not read yet [guess]
TALK_DAYS = 3                # days of talking and gifts to convince one person [guess]
BEDS_PER_DAY = 1.0           # how fast an active player builds homes [guess]

# ---- module rules --------------------------------------------------------------------------------------------------
NEVER = 10 ** 9
HARD_TIMES = {              # days in a row without enough food, water or firewood before each step [rule]
    "off": dict(weak=NEVER, sick=NEVER, leave=NEVER, die=NEVER, deaths=0),    # only for tests: no consequences at all
    "relaxed": dict(weak=3, sick=NEVER, leave=NEVER, die=NEVER, deaths=0),
    "normal": dict(weak=2, sick=4, leave=6, die=12, deaths=1),                # deaths: the most people who can die per season
    "hard": dict(weak=1, sick=3, leave=4, die=8, deaths=3),
}
RULES = dict(
    mode="module",
    tax=0.20,               # village tax on wages [rule]
    stall_pays=STALL_PAYS,  # also used by the vanilla runs
    other_half=1.0,         # coins into the village purse for every coin a vanilla stall earns [rule]
    purse_per_head=400.0,   # the village purse never holds more than this per full share [rule]
    payout=0.25,            # part of the village purse offered as wages per day, so at most 100 coins per share [rule]
    thermostat=True,        # full wage until the wish can be paid, then the wage fades out [rule]
    wish_margin=1.5, pocket=100.0,  # no wage at all from 1.5 times the wish plus 100 coins [rule]
    wage_cap=None,          # only used by the plain-cap variant
    board=10.0, board_share=1 / 3,  # a villager pays 10 coins for a day of food, at most a third of the wage [items, rule]
    garment=(0.0, 220.0, 720.0, 1310.0),  # middle price of the sewing hut's garments per outfit level [items]
    garment_days=30,        # a garment lasts this many days [rule]
    start_savings=300.0,    # villagers bring 0 to this many coins from their old life [rule]
    treat=80.0, treat_every=3, treat_part=0.25,  # treats cost at most a quarter of the wage, one per 3 days at most [items, rule]
    treat_food=50.0,        # food value of a treat [items]. It replaces a normal meal [rule]
    reserve_days=5.0,       # no treats while the food storage holds less than this many days [rule]
    draw_per_stall=0.10, draw_max=0.5,    # extra visitors per different stall type with goods [rule]
    comfort=(0, 3, 5, 8), treat_comfort=2, comfort_max=10,
    tax_comfort={0.0: 2, 0.1: 1, 0.2: 0, 0.3: -2, 0.4: -4},
    move_base=200.0, move_per_head=40.0,  # moving money for a recruit, times 1.5 (unhappy) to 0.5 (very happy) [rule]
    good_name=0.5, good_name_max=20,      # reputation per happy villager per day, and the limit [rule]
    recruit_checks=True,
    hard_times="normal",
    weak_speed=0.75, sick_speed=0.4,      # work speed of weak and sick people, but never for food, water and firewood [rule]
    loss_every=1, loss_per_season=0.25, loss_min_people=5,  # limits on people leaving or dying [rule]
    name_leave=-10, name_die=-25,         # reputation when somebody leaves or dies of neglect [rule]
)
PLAIN_CAP = dict(thermostat=False, wage_cap=60.0, purse_per_head=1e9)
VARIANTS = [                # name, changed rules, the villages that show the fault
    ("the player pays the wages", dict(mode="player_pays"), ("poor", "normal")),
    ("wages come from nowhere", dict(mode="minted"), ("normal, no stall", "normal")),
    ("no coins, no food", dict(strict_food=True, hard_times="off"), ("normal, no stall",)),
    ("fixed wage until the purse is empty", dict(fixed_wage=60.0, thermostat=False), ("poor", "normal")),
    ("no limits at all", dict(thermostat=False, purse_per_head=1e9), ("12 stalls for 10 people",)),
    ("no wage above 1000 coins, wage decides", dict(thermostat=False, savings_max=1000.0, wage_check=True), ("clothing stall comes late",)),
    ("visitors follow village wealth", dict(compounding=True), ("rich",)),
    ("treats on top of normal meals", dict(treats_on_top=True, hard_times="off"), ("starving",)),
    ("outside customers are served first", dict(locals_last=True), ("normal", "rich")),
]

# ---- villages ------------------------------------------------------------------------------------------------------
# jobs: name -> (number of workers, skill). stalls: (type, Diplomacy level). Types: food, clothing, goods.
VILLAGES = {
    "tiny": dict(people=2, dependants=0, jobs=dict(food=(1, 3), water=(0.3, 2), wood=(0.7, 2)), stalls=[], food_days=3),
    "poor": dict(people=6, dependants=0, jobs=dict(food=(1, 5), water=(1, 1), wood=(1, 3), goods=(2, 4)),
                 stalls=[("goods", 2)], food_days=4),
    "normal": dict(people=24, dependants=4, jobs=dict(food=(5, 5), water=(1, 4), wood=(2, 5), goods=(7, 5), tailor=(2, 5),
                   brewer=(1, 5)), stalls=[("food", 4), ("clothing", 4)], food_days=8),
    "rich": dict(people=80, dependants=16, jobs=dict(food=(13, 7), water=(3, 6), wood=(5, 8), goods=(22, 8), tailor=(9, 8),
                 brewer=(4, 8)), stalls=[("food", 8), ("food", 7), ("clothing", 9), ("clothing", 8), ("goods", 8), ("goods", 7)],
                 food_days=15),
    "growing": dict(people=2, dependants=0, jobs={}, stalls=[], food_days=4, grow_to=25),
}


def jobs_for(people):
    """What a sensible player assigns at this size. The first stall comes with the fifth villager."""
    stalls = [("goods", 3)] if people >= 5 else []
    stalls += [("food", 4)] if people >= 12 else []
    stalls += [("clothing", 4)] if people >= 18 else []
    food, wood, water = max(1.0, people / 5.5), people / 12, people / 18
    tailor, brewer = (2 if people >= 18 else 1 if people >= 10 else 0), (1 if people >= 12 else 0)
    goods = max(0.0, people - food - wood - water - tailor - brewer - len(stalls))
    return dict(food=(food, 5), water=(water, 4), wood=(wood, 5), goods=(goods, 5), tailor=(tailor, 5), brewer=(brewer, 5)), stalls


class Villager:
    def __init__(self, share=1.0):
        self.share, self.coins, self.level, self.wear = share, 0.0, 0, 0
        self.next_treat = self.happy_left = self.hungry = self.drops = self.neglect = 0
        self.mood, self.wage, self.larder, self.unpaid = 20.0, 0.0, 0.0, False


class Village:
    def __init__(self, setup, rules, days_per_season=3, seed=1, events=None):
        self.r = {**RULES, **rules}
        if self.r["mode"] != "module":
            self.r["hard_times"] = "off"
        self.steps = HARD_TIMES[self.r["hard_times"]]
        self.events, self.dps = events or {}, days_per_season
        self.luck, self.arrivals = random.Random(seed), random.Random(seed + 1000)
        workers = setup["people"] - setup["dependants"]
        self.people = [Villager(1.0 if i < workers else 0.5) for i in range(setup["people"])]
        self.food = setup["food_days"] * NEED * setup["people"]
        self.water = self.wood = 5 * NEED * setup["people"]
        self.goods, self.garments, self.treats, self.harvest = 300.0, [0, 0.0, 0.0, 0.0], 0.0, 1.0
        self.jobs, self.stalls = dict(setup["jobs"]), list(setup["stalls"])
        self.grow_to, self.beds, self.talked, self.reputation = setup.get("grow_to", 0), 3.0, 0.0, 100.0
        if self.grow_to:
            self.jobs, self.stalls = jobs_for(len(self.people))
        self.player = self.purse = self.outside = self.minted = self.spent_on_people = 0.0
        self.coins_yesterday = self.vanilla_income = self.goods_given = self.surplus = 0.0
        self.left = self.died = self.hungry_days = self.last_loss = self.lost_this_season = self.deaths_this_season = 0
        self.season_people = len(self.people)
        self.flow, self.log, self.sizes = {}, [], {}
        if self.r["mode"] == "module":
            self.welcome(self.people)

    # -- small helpers --
    def has(self, kind):
        return any(t == kind for t, _ in self.stalls)

    def worker(self, job, per_skill, speed):
        n, skill = self.jobs.get(job, (0, 0))
        return n * skill * per_skill * speed * self.luck.uniform(0.8, 1.2)

    def mean_mood(self):
        return sum(v.mood for v in self.people) / len(self.people)

    def shares(self):
        return sum(v.share for v in self.people)

    def reserve(self):
        return self.r["reserve_days"] * NEED * len(self.people)

    def room_in_purse(self):
        return max(0.0, self.r["purse_per_head"] * self.shares() - self.purse)

    def short_people(self):
        return sum(v.neglect > 0 for v in self.people)

    def fitness(self):
        """Average work speed of weak and sick people."""
        small = len(self.people) <= self.r["loss_min_people"] and self.r["hard_times"] != "off"
        steps = HARD_TIMES["relaxed"] if small else self.steps          # small villages are always treated gently
        speed = [self.r["sick_speed"] if v.neglect >= steps["sick"] else self.r["weak_speed"] if v.neglect >= steps["weak"]
                 else 1.0 for v in self.people]
        return sum(speed) / len(speed)

    def count(self, what, amount):
        self.flow[what] = self.flow.get(what, 0.0) + amount

    def pay_till(self, amount, what):
        """A villager pays the base price. The player gets what a vanilla stall would pay, at most all of it. The purse gets the rest."""
        self.count(what, amount)
        part = min(1.0, self.r["stall_pays"])
        self.player += amount * part
        self.purse += amount * (1 - part)
        if self.r["stall_pays"] > 1 and what != "food":     # outsiders would have paid more: the surplus of a full purse makes up for it
            extra = min(self.surplus, amount * (self.r["stall_pays"] - 1))
            self.surplus -= extra
            self.player += extra
            self.outside += extra

    def welcome(self, people):
        """People bring some savings along. Money from outside, once per person."""
        for v in people:
            v.coins = self.arrivals.uniform(0, self.r["start_savings"])
            self.outside += v.coins
            self.count("savings brought by new people", v.coins)

    # -- one day --
    def day(self, number):
        for event in self.events.get(number, ()):
            event(self)
        if number % self.dps == 0:
            self.season_people, self.lost_this_season, self.deaths_this_season = len(self.people), 0, 0
        r, speed = self.r, 1 + MOOD_SPEED * self.mean_mood() / 100
        fit = speed * self.fitness()                        # weakness slows workshops and stalls, never food, water and firewood
        basic = fit if r.get("weak_everywhere") else speed
        self.food += self.worker("food", FOOD_PER_SKILL, basic) * SEASON_FOOD[(number // self.dps) % 4] * self.harvest
        self.water += self.worker("water", WATER_PER_SKILL, basic)
        self.wood += self.worker("wood", WOOD_PER_SKILL, basic)
        self.goods += self.worker("goods", GOODS_PER_SKILL, fit)
        self.craft(fit)
        full = 60 * NEED * len(self.people)                 # full storages simply stop filling
        self.food, self.water, self.wood = min(self.food, full), min(self.water, full), min(self.wood, full)
        self.goods = min(self.goods, 20000.0)
        # Locals are served first, paid from what the stalls earned yesterday. Then the stalls sell the rest.
        if r["mode"] == "module" and not r.get("locals_last"):
            self.module_day(self.coins_yesterday)
        elif r["mode"] in ("player_pays", "minted"):
            self.simple_wages()
        coins = self.vanilla_stalls(fit)
        if r["mode"] == "module" and r.get("locals_last"):
            self.module_day(coins)
        self.coins_yesterday = coins
        self.eat()
        self.losses(number)
        if self.grow_to:
            self.grow(number)
        self.check_coins()
        n = len(self.people)
        self.log.append(dict(player=self.player + self.spent_on_people, purse=self.purse, people=n, goods=self.goods_given,
                             savings=sum(v.coins for v in self.people) / n, outfit=sum(v.level for v in self.people) / n,
                             hungry=self.hungry_days, wage=sum(v.wage for v in self.people) / self.shares(),
                             mood=self.mean_mood(), fit=self.fitness(), short=self.short_people(), left=self.left, died=self.died,
                             food=self.food / NEED / n))

    def craft(self, speed):
        # The Production Manager makes what the village asks for: what people wear now or can pay for next, minus the stock.
        price, wishes = self.r["garment"], [0, 0, 0, 0]
        value = self.worker("tailor", TAILOR_PER_SKILL, speed)
        for v in self.people:
            wishes[v.level + 1 if v.level < 3 and (not v.level or v.coins >= price[v.level + 1]) else v.level] += 1
        level = max((1, 2, 3), key=lambda l: wishes[l] - 3 * self.garments[l])
        value = min(value, self.goods / MATERIAL_SHARE)
        if sum(self.garments) < 40:
            self.garments[level] += value / price[level]
            self.goods -= value * MATERIAL_SHARE
        value = min(self.worker("brewer", BREWER_PER_SKILL, speed), self.goods / MATERIAL_SHARE)
        if self.treats < 60:
            self.treats += value / self.r["treat"]
            self.goods -= value * MATERIAL_SHARE

    def vanilla_stalls(self, speed):
        """The plain game: every stall worker sells a fixed value of goods per hour, the stall pays half the base price."""
        sold = sum(self.sell(kind, STALL_VALUE_PER_HOUR * STALL_HOURS * level * speed) for kind, level in self.stalls)
        coins = sold * self.r["stall_pays"]
        self.player += coins
        self.outside += coins
        self.vanilla_income += coins
        self.count("plain stall sales, to the player", coins)
        return coins

    def sell(self, kind, value, staples=True):
        """Take goods worth up to `value` for outside customers. Everyday food only above twice the reserve."""
        sold = 0.0
        if kind == "goods":
            sold = min(value, self.goods)
            self.goods -= sold
        elif kind == "food":
            surplus = max(0.0, self.food - 2 * self.reserve()) * FOOD_VALUE if staples else 0.0
            sold = min(value, surplus)
            self.food -= sold / FOOD_VALUE
            more = min(value - sold, max(0.0, self.treats - 10) * self.r["treat"])
            self.treats -= more / self.r["treat"]
            sold += more
        elif kind == "clothing":
            for level in (3, 2, 1):
                price = self.r["garment"][level]
                part = min(value - sold, self.garments[level] * price)
                self.garments[level] -= part / price
                sold += part
        return sold

    # -- the module --
    def module_day(self, stall_coins):
        r = self.r
        # 1. The other half of what outside customers pay. Vanilla throws it away, we put it in the village purse.
        half = min(stall_coins * r["other_half"], self.room_in_purse())
        self.purse += half
        self.outside += half
        self.surplus = stall_coins * r["other_half"] - half     # what does not fit into the purse
        self.count("the other half, to the purse", half)
        # 2. Extra visitors: 10% per different stall type. They stay away from a village where people go short.
        if stall_coins > 0 and self.short_people() <= 0.1 * len(self.people):
            self.extra_visitors(stall_coins)
        # 3. Payday: a quarter of the purse is offered in equal shares. Who can already pay for the wish takes less or nothing.
        offer = self.purse * r["payout"] / self.shares()
        if r["wage_cap"]:
            offer = min(offer, r["wage_cap"])
        if "fixed_wage" in r:
            offer = r["fixed_wage"] if self.purse >= r["fixed_wage"] * self.shares() else 0.0
        for v in self.people:
            wish = self.wish(v)
            full = wish * r["wish_margin"] + r["pocket"]
            part = min(1.0, max(0.0, (full - v.coins) / (full - wish))) if r["thermostat"] else 1.0
            if v.coins >= r.get("savings_max", 1e12):
                part = 0.0
            v.wage = offer * v.share * part
            self.purse -= v.wage
            tax = v.wage * r["tax"]
            self.player += tax
            v.coins += v.wage - tax
            self.count("wages", v.wage)
            self.count("village tax, to the player", tax)
            self.shop(v)

    def wish(self, v):
        """The price of the next better garment, or of a new one of the best kind. Without a clothing stall there is no wish."""
        return self.r["garment"][min(3, v.level + 1)] if self.has("clothing") else 0.0

    def extra_visitors(self, stall_coins):
        r = self.r
        draw = min(r["draw_max"], r["draw_per_stall"] * len({t for t, _ in self.stalls}))
        if r.get("compounding"):            # broken variant: the richer the village, the more visitors, without an end
            draw = (self.purse + sum(v.coins for v in self.people)) / (200 * len(self.people))
        for kind, _ in self.stalls:
            sold = self.sell(kind, draw * stall_coins / r["stall_pays"] / len(self.stalls), staples=False)  # never everyday food
            coins = rest = sold * r["stall_pays"]       # they pay like the vanilla customers: one part to the player, one to the purse
            if not r.get("compounding"):
                rest = min(rest, self.room_in_purse())
            self.goods_given += sold
            self.player += coins
            self.purse += rest
            self.outside += coins + rest
            self.count("extra visitors, to the player", coins)
            self.count("extra visitors, to the purse", rest)

    def shop(self, v):
        r, net = self.r, v.wage * (1 - self.r["tax"])
        # food: coins only, the food itself is handed out by the game as always
        if r.get("strict_food") or self.has("food"):
            price = min(v.coins, r["board"], 1e9 if r.get("strict_food") else net * r["board_share"])
            v.unpaid = price < r["board"] - 0.01
            v.coins -= price
            self.pay_till(price, "food")
        # clothes: a better garment as soon as it can be paid, or a new one when the old one is worn out
        v.wear -= 1 if v.level else 0
        if self.has("clothing"):
            for level in ([v.level + 1] if v.level < 3 else []) + ([v.level] if v.level and v.wear <= 0 else []):
                price = r["garment"][level]
                if r.get("wage_check") and level > v.level and net * r["garment_days"] * 0.6 < price:
                    continue                # broken variant: full pockets mean no wage, so no upgrade ever
                if v.coins >= price and self.garments[level] >= 1:
                    v.coins -= price
                    self.pay_till(price, "clothes")
                    self.garments[level] -= 1
                    self.goods_given += price
                    v.level, v.wear = level, r["garment_days"]
                    break
        if v.level and v.wear <= -r["garment_days"] // 4:   # worn out and not replaced for a while: one level down
            v.level, v.wear, v.drops = v.level - 1, r["garment_days"], v.drops + 1
        # treats: the food in them replaces a normal meal, so the village never eats more because of them
        v.next_treat, v.happy_left = max(0, v.next_treat - 1), max(0, v.happy_left - 1)
        if (self.has("food") and not v.next_treat and self.food > self.reserve() and self.treats >= 1
                and v.coins >= r["treat"] and net > 0):
            v.coins -= r["treat"]
            self.pay_till(r["treat"], "treats")
            self.treats -= 1
            self.food -= r["treat_food"]
            v.larder += 0.0 if r.get("treats_on_top") else r["treat_food"]
            self.goods_given += r["treat"]
            v.next_treat = max(r["treat_every"], round(r["treat"] / (net * r["treat_part"])))
            v.happy_left = r["treat_every"]

    def simple_wages(self):
        """Two first ideas that do not work: the player pays everybody, or the coins come from nowhere."""
        for v in self.people:
            v.wage = 60.0 * v.share
            if self.r["mode"] == "player_pays":
                self.player -= v.wage
            else:
                self.minted += v.wage
            tax = v.wage * self.r["tax"]
            self.player += tax
            v.coins += v.wage - tax
            self.shop(v)
            self.player, self.purse = self.player + self.purse, 0.0     # no village purse: the player gets the full price

    def eat(self):
        """Vanilla eating. The module never changes the amounts."""
        r = self.r
        for v in self.people:
            larder = min(NEED, v.larder)
            v.larder -= larder
            portion = 0.0 if r.get("strict_food") and v.unpaid else NEED - larder
            got = min(portion, self.food)
            self.food -= got
            short = got + larder < NEED * 0.99
            for name in ("water", "wood"):
                stock = getattr(self, name)
                used = min(NEED, stock)
                setattr(self, name, stock - used)
                short = short or used < NEED * 0.99
            if short:
                v.hungry += 1
                self.hungry_days += 1
                v.mood -= 8
                v.neglect += 1                              # only reached when a storage was really empty
            else:
                v.neglect = max(0, v.neglect - 2)           # people recover twice as fast as they weaken
                v.mood += (50 - v.mood) * 0.1
            if r["mode"] == "module" and not short:
                comfort = r["comfort"][v.level] + (r["treat_comfort"] if v.happy_left else 0) + r["tax_comfort"].get(r["tax"], 0)
                floor = 0 if r["hard_times"] == "relaxed" else -5
                v.mood += 0.1 * min(r["comfort_max"], max(floor, comfort))
            v.mood = min(100.0, max(-100.0, v.mood))

    def losses(self, number):
        """Hard times, last steps: one person a day, at most a quarter of the village per season, never a tiny village."""
        r = self.r
        if (len(self.people) <= r["loss_min_people"] or number - self.last_loss < r["loss_every"]
                or self.lost_this_season >= r["loss_per_season"] * self.season_people):
            return
        worst = max(self.people, key=lambda v: v.neglect)
        dies = worst.neglect >= self.steps["die"] and self.deaths_this_season < self.steps["deaths"]
        if not dies and worst.neglect < self.steps["leave"]:
            return
        self.people.remove(worst)
        self.outside -= worst.coins                         # a person takes the own savings along
        self.count("savings taken along by people who left", -worst.coins)
        self.last_loss, self.lost_this_season = number, self.lost_this_season + 1
        self.died, self.left, self.deaths_this_season = self.died + dies, self.left + (not dies), self.deaths_this_season + dies
        self.reputation += r["name_die"] if dies else r["name_leave"]
        jobs = sum(n for n, _ in self.jobs.values()) + len(self.stalls)
        if not self.grow_to and jobs > len(self.people):    # people without a job go first, food, water and wood workers last
            for group in (("goods", "brewer", "tailor"), ("wood", "water", "food")):
                job = max(group, key=lambda j: self.jobs.get(j, (0, 0))[0])
                n, skill = self.jobs.get(job, (0, 0))
                if n >= 1:
                    self.jobs[job] = (n - 1, skill)
                    break

    # -- recruiting --
    def grow(self, number):
        """Vanilla: reputation for each worker, a free bed, days of talking. The module adds moving money and a good name."""
        r, n, module = self.r, len(self.people), self.r["mode"] == "module"
        happy = min(1.0, max(0.0, self.mean_mood() / 100))
        self.reputation += REPUTATION_PER_DAY
        if module:
            self.reputation += min(r["good_name_max"], r["good_name"] * sum(v.mood >= 50 for v in self.people))
        self.beds += BEDS_PER_DAY
        self.talked += 1 / TALK_DAYS
        ready = n < min(self.grow_to, int(self.beds)) and self.reputation >= REPUTATION_PER_WORKER * (n + 1)
        ready = ready and self.food >= 3 * NEED * (n + 1)
        if not r["recruit_checks"]:
            ready = n < self.grow_to
        price = (r["move_base"] + r["move_per_head"] * n) * (1.5 - happy)
        if ready and self.talked >= 1:                      # the vanilla way, always possible and free
            self.talked = 0.0
            self.join(0.0)
        elif ready and module and self.player >= 2 * price:  # pay instead of talking. This player keeps the same amount in hand
            self.join(price)
        self.sizes.setdefault(len(self.people), number + 1)

    def join(self, moving_money):
        v = Villager()
        self.people.append(v)
        if moving_money:                                    # the coins are not lost: they are the newcomer's first savings
            self.player -= moving_money
            self.spent_on_people += moving_money
            v.coins = moving_money
            self.count("moving money, from the player", moving_money)
        elif self.r["mode"] == "module":
            self.welcome([v])
        self.jobs, self.stalls = jobs_for(len(self.people))

    def check_coins(self):
        held = self.player + self.purse + sum(v.coins for v in self.people)
        if abs(held - self.outside - self.minted) > 0.01 + abs(self.outside) * 1e-9:
            raise AssertionError(f"coins do not add up: {held} held, {self.outside} from outside, {self.minted} minted")
        if self.r["mode"] == "module" and min(self.purse, min(v.coins for v in self.people)) < -1e-6:
            raise AssertionError("a purse went below zero")


# ---- events and villages for the failure cases ---------------------------------------------------------------------
def set_job(name, value):
    return lambda v: v.jobs.__setitem__(name, value)


def set_attr(name, value):
    return lambda v: setattr(v, name, value)


def newcomers(n):
    def arrive(v):
        people = [Villager() for _ in range(n)]
        v.people.extend(people)
        if v.r["mode"] == "module":
            v.welcome(people)
    return arrive


def module_off(v):
    v.r["mode"], v.steps = "vanilla", HARD_TIMES["off"]
    v.outside -= v.purse + sum(p.coins for p in v.people)   # the purses are only numbers of ours, they vanish with the mod
    v.purse = 0.0
    for p in v.people:
        p.coins, p.level, p.wage, p.happy_left = 0.0, 0, 0.0, 0


def village(name, jobs=None, **changes):
    return {**VILLAGES[name], "jobs": {**VILLAGES[name]["jobs"], **(jobs or {})}, **changes}


def place(name):
    """(setup, events) of a village made to show one particular fault, or of a standard village."""
    late = [("food", 4), ("goods", 6)]
    return {
        "normal, no stall": (village("normal", stalls=[]), {}),
        "starving": (village("normal", jobs=dict(food=(2, 4))), {}),
        "12 stalls for 10 people": (village("normal", people=10, dependants=0, stalls=[("food", 8), ("clothing", 8), ("goods", 8)] * 4,
                                            jobs=dict(food=(2, 6), goods=(60, 8), tailor=(10, 8))), {}),
        "food is tight": (village("normal", jobs=dict(food=(4, 4), brewer=(3, 6)), stalls=[("food", 2), ("clothing", 4)]), {}),
        "clothing stall comes late": (village("normal", stalls=late, jobs=dict(goods=(12, 6))),
                                      {60: [set_attr("stalls", late + [("clothing", 4)])]}),
    }.get(name) or (VILLAGES[name], {})


def cases():
    y, n, none = 12, VILLAGES["normal"], (0, 0)                # y: days per year with 3-day seasons
    late, stalls = place("clothing stall comes late"), n["stalls"]
    return [
        ("tiny: 2 people, no stall", VILLAGES["tiny"], {}, 3, {}),
        ("poor: 6 people, 1 weak stall", VILLAGES["poor"], {}, 3, {}),
        ("normal: 24 people, 2 stalls", n, {}, 3, {}),
        ("rich: 80 people, 6 stalls", VILLAGES["rich"], {}, 3, {}),
        ("normal, 30-day seasons", n, {}, 30, {}),
        ("no stall at all", place("normal, no stall")[0], {}, 3, {}),
        ("stalls, but no workshop goods", village("normal", jobs=dict(goods=none, tailor=none, brewer=none)), {}, 3, {}),
        ("starving: a third of the food", place("starving")[0], {}, 3, {}),
        ("player ignores it: goods stall only", village("normal", stalls=[("goods", 2)], jobs=dict(tailor=none, brewer=none)), {}, 3, {}),
        ("village tax 0%", n, dict(tax=0.0), 3, {}),
        ("village tax 40%", n, dict(tax=0.4), 3, {}),
        ("12 stalls for 10 people", place("12 stalls for 10 people")[0], {}, 3, {}),
        ("food is tight", place("food is tight")[0], {}, 3, {}),
        ("clothing stall comes late", late[0], {}, 3, late[1]),
        ("stalls burn down, back 2 years later", n, {}, 3, {3 * y: [set_attr("stalls", [])], 5 * y: [set_attr("stalls", stalls)]}),
        ("24 newcomers at once, no new wells", n, {}, 3, {3 * y: [newcomers(24), set_job("food", (9, 5))]}),
        ("module removed in year 5", n, {}, 3, {4 * y: [module_off]}),
    ]


# ---- output --------------------------------------------------------------------------------------------------------
def run(setup, rules, dps=3, events=None, years=8, seed=1):
    v = Village(setup, rules, dps, seed, events)
    for d in range(years * 4 * dps):
        v.day(d)
    return v


def vanilla(setup, dps=3, events=None, years=8, seed=1):
    events = {d: [e for e in ev if e is not module_off] for d, ev in (events or {}).items()}
    return run(setup, dict(mode="vanilla"), dps, events, years, seed)


HEAD = (f"{'':62}{'vanilla':>9}{'module':>9}{'goods':>7}{'wage':>7}{'swing':>7}{'outfit':>7}{'pocket':>8}{'purse':>8}"
        f"{'hungry':>8}{'(plain)':>8}{'mood':>6}{'people':>8}\n"
        f"{'':62}{'coins/d':>9}{'coins/d':>9}{'/day':>7}{'/day':>7}{'':>7}{'0 to 3':>7}{'each':>8}{'':>8}{'days':>8}{'days':>8}{'':>6}{'':>8}")


def line(name, v, plain):
    year = 4 * v.dps                                        # averages over the last year
    end, plain_end = v.log[-1], plain.log[-1]

    def per_day(which, key):
        return (which.log[-1][key] - which.log[-1 - year][key]) / year
    wages = [row["wage"] for row in v.log[-year:]]
    mean = sum(wages) / year
    swing = (max(wages) - min(wages)) / mean if mean > 0.01 else 0.0
    return (f"{name[:61]:62}{per_day(plain, 'player'):9.0f}{per_day(v, 'player'):9.0f}{per_day(v, 'goods'):7.0f}{mean:7.1f}{swing:7.0%}"
            f"{end['outfit']:7.2f}{end['savings']:8.0f}{end['purse']:8.0f}{end['hungry']:8}{plain_end['hungry']:8}"
            f"{end['mood'] - plain_end['mood']:+6.1f}{end['people']:8}")


def hard_times_table():
    """A neglected village: the food workers are taken away in year 4, the player reacts after a while."""
    def neglect(start, end, dps):
        return {start * dps: [set_job("food", (1, 5))], end * dps: [set_job("food", (7, 5))]}

    def no_food(start, dps):
        return {start * dps: [set_attr("harvest", 0.0)], (start + 1) * dps: [set_attr("harvest", 1.0)]}
    normal, rich, tiny = VILLAGES["normal"], VILLAGES["rich"], VILLAGES["tiny"]
    tests = [("24 people, food work neglected for 2 years", normal, neglect(12, 20, 3), 3, 12),
             ("24 people, no harvest for one 3-day season", normal, no_food(12, 3), 3, 12),
             ("24 people, no harvest for one 30-day season", normal, no_food(4, 30), 30, 4),
             ("80 people, no harvest for one 30-day season", rich, no_food(4, 30), 30, 4),
             ("2 people, no food work for 3 years", tiny, {12: [set_job("food", (0, 3))], 48: [set_job("food", (1, 3))]}, 3, 4)]
    print("\nHARD TIMES: what neglect does and whether the village recovers. 'weakest' is the lowest work speed outside food work.")
    print(f"{'':48}{'level':>9}{'people':>8}{'lowest':>8}{'at end':>8}{'left':>6}{'died':>6}{'weakest':>9}{'mood low':>10}{'mood end':>10}"
          f"{'days until nobody is short again':>34}")
    for name, setup, events, dps, start in tests:
        for level in ("relaxed", "normal", "hard"):
            v = run(setup, dict(hard_times=level), dps, events, 8 if dps == 3 else 3)
            begin = min(events)
            rows = v.log[begin:]
            last_short = max((i for i, row in enumerate(rows) if row["short"]), default=-1)
            reaction = max(events) - begin
            again = f"{max(0, last_short + 1 - reaction)} after the player reacts" if last_short >= 0 else "never short"
            print(f"{name if level == 'relaxed' else '':48}{level:>9}{setup['people']:8}{min(r['people'] for r in rows):8}{rows[-1]['people']:8}"
                  f"{v.left:6}{v.died:6}{min(r['fit'] for r in rows):9.0%}{min(r['mood'] for r in rows):10.0f}{rows[-1]['mood']:10.0f}{again:>34}")
    spiral = run(place("starving")[0], dict(hard_times="hard", weak_everywhere=True))
    final = run(place("starving")[0], dict(hard_times="hard"))
    print(f"  broken: weakness also slows food work. Starving village, hard: {spiral.hungry_days} hungry days and {len(spiral.people)} people left,"
          f" final rule: {final.hungry_days} and {len(final.people)}")


def table():
    print("FINAL RULES, 8 years each. Coins per day are for the player, average of the last year.\n" + HEAD)
    for name, setup, rules, dps, events in cases():
        print(line(name, run(setup, rules, dps, events), vanilla(setup, dps, events)))

    print("\nJUST ENOUGH: is the pocket right for the wish? 8 years. 'days' = pocket divided by a day's wage after tax.")
    print(f"{'':30}{'thermostat':>42}{'plain cap of 60 coins a day':>47}")
    print(f"{'':30}" + f"{'wage':>8}{'pocket':>9}{'richest':>9}{'days':>7}{'outfit':>8}{'':6}" * 2)
    for name in ("poor", "normal", "rich", "player ignores it", "12 stalls for 10 people"):
        setup = {c[0].split(":")[0]: c[1] for c in cases()}[name]
        text = f"{name:30}"
        for rules in ({}, PLAIN_CAP):
            v = run(setup, rules)
            wage = sum(row["wage"] for row in v.log[-12:]) / 12
            days = v.log[-1]["savings"] / (wage * 0.8) if wage > 0.1 else 0
            text += f"{wage:8.0f}{v.log[-1]['savings']:9.0f}{max(p.coins for p in v.people):9.0f}{days:7.0f}{v.log[-1]['outfit']:8.2f}{'':6}"
        print(text)

    print("\nGROWING from 2 to 25 people. Day on which the village reaches each size.")
    sizes = (5, 10, 15, 20, 25)
    print(f"{'':50}" + "".join(f"{s:>6}" for s in sizes) + f"{'hungry days':>13}{'paid for moving':>17}{'first wage':>12}{'player coins':>14}")
    for name, rules in (("vanilla", dict(mode="vanilla")), ("module", {}),
                        ("module, player never pays moving money", dict(move_base=1e9)),
                        ("module, very happy from the start", dict(comfort=(30, 33, 35, 38), comfort_max=40)),
                        ("broken: recruits are free and need nothing", dict(recruit_checks=False, move_base=0.0, move_per_head=0.0))):
        v = run(VILLAGES["growing"], rules)
        first = next((i + 1 for i, row in enumerate(v.log) if row["wage"] > 0.5), 0)
        print(f"{name:50}" + "".join(f"{next((v.sizes[k] for k in sorted(v.sizes) if k >= s), 0):>6}" for s in sizes)
              + f"{v.hungry_days:13}{v.spent_on_people:17.0f}{'day ' + str(first) if first else 'never':>12}{v.player:14.0f}")

    hard_times_table()

    print("\nRULES THAT FAILED, in the villages that show the fault, 8 years. 'final' is the same village with the final rules.\n" + HEAD)
    for name, rules, places in VARIANTS:
        for where in places:
            setup, events = place(where)
            plain = vanilla(setup, 3, events)
            print(line(f"{name}: {where}", run(setup, rules, 3, events), plain))
            print(line(f"   final: {where}", run(setup, dict(hard_times=rules.get("hard_times", "normal")), 3, events), plain))

    print("\nLONG RUN, 40 years\n" + HEAD)
    for base in ("poor", "normal", "rich"):
        print(line(base, run(VILLAGES[base], {}, years=40), vanilla(VILLAGES[base], years=40)))

    print("\nWHERE THE COINS GO, normal village, coins per day over 8 years")
    v = run(VILLAGES["normal"], {})
    for what, amount in v.flow.items():
        print(f"  {what:40}{amount / len(v.log):8.0f}")
    print(f"  {'left in purses at the end, in total':40}{v.purse + sum(p.coins for p in v.people):8.0f}")
    print(f"  the player gets {v.player / (v.vanilla_income / STALL_PAYS + v.goods_given):.0%} of the base price of everything that leaves,"
          f" a plain stall gives {STALL_PAYS:.0%}")

    print("\nHOW FAST DOES IT FEEL? normal village: share of people in at least everyday clothes after n days")
    v, shown = Village(VILLAGES["normal"], {}), []
    for d in range(36):
        v.day(d)
        if d + 1 in (1, 3, 6, 9, 12, 18, 24, 36):
            shown.append(f"day {d + 1}: {sum(p.level > 0 for p in v.people) / len(v.people):.0%}")
    print("  " + ", ".join(shown))

    print("\nLUCK: every village above with 20 different seeds against vanilla, 6 years. Hard times are off here,")
    print("to test whether the economy by itself ever takes food or coins away.")
    print(f"{'':62}{'player income':>16}{'most coins ever':>18}{'runs hungrier':>15}{'most extra':>13}")
    print(f"{'':62}{'times vanilla':>16}{'behind vanilla':>18}{'than vanilla':>15}{'hungry days':>13}")
    for name, setup, rules, dps, events in cases():
        if dps != 3 or any(e is module_off for ev in events.values() for e in ev):
            continue
        ratio, behind, hungrier = [], 0.0, []
        for seed in range(20):
            a, b = run(setup, {**rules, "hard_times": "off"}, 3, events, 6, seed), vanilla(setup, 3, events, 6, seed)
            ratio.append(a.player / b.player if b.player else 1.0)
            behind = max(behind, max(y["player"] - x["player"] for x, y in zip(a.log, b.log)))
            hungrier.append(a.hungry_days - b.hungry_days)
        print(f"{name:62}{min(ratio):8.2f} to {max(ratio):.2f}{behind:18.0f}{sum(h > 0 for h in hungrier):12}/20{max(hungrier):13}")

    print("\nHOW SENSITIVE IS IT? normal village, one number changed at a time\n" + HEAD)
    plain = vanilla(VILLAGES["normal"])
    for name, rules in [("as designed", {}), ("offer 10% of the purse a day", dict(payout=0.10)), ("offer 50% of the purse a day", dict(payout=0.50)),
                        ("garments last 15 days", dict(garment_days=15)), ("garments last 60 days", dict(garment_days=60)),
                        ("no extra visitors", dict(draw_per_stall=0.0)), ("no food payments", dict(board=0.0)),
                        ("purse gets half as much", dict(other_half=0.5)), ("pocket full at 1.1 times the wish", dict(wish_margin=1.1)),
                        ("comfort counts double", dict(comfort=(0, 6, 10, 16), comfort_max=20))]:
        print(line(name, run(VILLAGES["normal"], rules), plain))
    pay_table()


def pay_table():
    print("\nIF A STALL PAYS DIFFERENTLY than half the base price: the same rules, 8 years, worst of 10 seeds for 'behind'")
    print(f"{'':30}{'stall pays':>12}{'vanilla':>10}{'module':>10}{'wage':>8}{'pocket':>9}{'outfit':>8}{'most coins ever behind vanilla':>33}{'% of income':>13}")
    for name in ("poor", "normal", "rich"):
        for pays in (0.25, 0.5, 1.0, 5.0):
            behind, total = 0.0, 1.0
            for seed in range(10):
                rules = dict(stall_pays=pays, hard_times="off")
                v, plain = run(VILLAGES[name], rules, seed=seed), run(VILLAGES[name], dict(rules, mode="vanilla"), seed=seed)
                gap = max(y["player"] - x["player"] for x, y in zip(v.log, plain.log))
                behind, total = max(behind, gap), plain.player
            wage = sum(row["wage"] for row in v.log[-12:]) / 12
            print(f"{name:30}{pays:>11.0%}{(plain.log[-1]['player'] - plain.log[-13]['player']) / 12:11.0f}"
                  f"{(v.log[-1]['player'] - v.log[-13]['player']) / 12:10.0f}{wage:8.0f}{v.log[-1]['savings']:9.0f}{v.log[-1]['outfit']:8.2f}"
                  f"{behind:33.0f}{behind / total:13.1%}")


def story(name):
    v = Village(VILLAGES[name], {})
    print("season  people   player    purse   pocket   outfit   hungry    wage    mood  food days")
    for d in range(8 * 12):
        v.day(d)
        if d % 3 == 2:
            row = v.log[-1]
            print(f"{d // 3 + 1:6}{row['people']:8}{v.player:9.0f}{row['purse']:9.0f}{row['savings']:9.0f}{row['outfit']:9.2f}{row['hungry']:9}"
                  f"{row['wage']:8.0f}{row['mood']:8.1f}{row['food']:11.1f}")


if __name__ == "__main__":
    start = time.time()
    story(sys.argv[1]) if len(sys.argv) > 1 else table()
    print(f"\n{time.time() - start:.1f} s")
