"""Living Village: recomputes the numbers in docs/design/production-balance.md.

Run:  python -I tools/sim/production_check.py      (under a second, reads only, writes nothing)

Vanilla formula, checked in section 1:
    pieces per day = base per hour x 10 hours x skill level x (1 + 0.2 x mood / 100) x (1 + talent) x intensity
Source of each number: [file] game files 2.7.0.4 read by pindrop.gg, [save] measured in our saves, [items] items.csv,
[players] reported by players, [guess] our assumption, [rule] our own design choice.
"""
import json
import os

HOURS = 10                     # production runs from about 08:00 to 18:00 [save]
NEED = 30.0                    # food, water and, on average over the year, firewood per person and day [save, winter is a guess]

# What one worker makes per hour and skill level. Second number: pieces per craft.
BASE = {
    "Log": (0.904, 1),                           # [file], fits both saves
    "Firewood (uses 1 log per 4)": (0.723, 4),   # [save]
    "Plank (uses 1 log per 2)": (0.559, 2),      # [file]. That the number means crafts, not planks, is a guess from firewood
    "Straw": (5.5, 1),                           # [file]
    "Meat, Hunting Lodge I": (0.296, 1),         # [save], co-op
    "Meat, Hunting Lodge II": (0.671, 1),        # [save], test village
    "Dried meat, Lodge II": (0.789, 1),          # [save]
    "Leather, Lodge II": (0.304, 1),             # [save]
    "Fur, Lodge II": (0.698, 1),                 # [save]
    "Pike, Fishing Hut I": (0.087, 1),           # [save], rough
    "Pike, Fishing Hut II": (0.20, 1),           # [save], rough
    "Berries (summer)": (4.46, 1),               # [save]
    "Bucket of water": (0.107, 1),               # [save]
    "Roasted meat": (0.76, 1),                   # [save]
    "Linen thread": (0.402, 1),                  # [file]
    "Gambeson (3,160 coins)": (0.063, 1),        # [file]
}
FOOD = {"meat": 9, "roasted": 12, "pike": 67}    # [items]
WATER_PER_BUCKET = 200                           # 10 fillings of 20 [items, save]
WOOD_PER_FIREWOOD = 8                            # [items]
HOUSE = dict(log=63, plank=36, stone=12)         # Simple House, wooden version [file]
HOUSE_LOGS = HOUSE["log"] + HOUSE["plank"] / 2
LOG_WEAR, AXES = 2, {"stone": 50, "copper": 150}  # [save]

# How much a skill level above 3 counts [rule]: (Woodshed and Excavation Shed, places that gather food and water)
CURVES = {"vanilla": (1.0, 1.0), "balanced": (0.5, 0.5), "realistic": (0.25, 0.5)}
WOOD_AND_STONE = ("Log", "Firewood", "Plank", "Straw")
UNCHANGED = ("Roasted meat", "Linen thread", "Gambeson")     # workshops, kitchens, stalls and fields stay vanilla
BUILDER = 13                                                 # pieces a builder puts in place per level and day, 5 sticks or straw = 1 [rule]


def eff(level, setting, item="Log"):
    if level <= 3 or item.startswith(UNCHANGED):
        return level
    return 3 + (level - 3) * CURVES[setting][0 if item.startswith(WOOD_AND_STONE) else 1]


def per_day(item, level=1.0, mood=0.0, talent=0.0, power=1.0):
    base, pieces = BASE[item]
    return base * pieces * HOURS * level * (1 + 0.2 * mood / 100) * (1 + talent) * power


def check(what, formula, seen):
    print(f"  {what:74}{formula:8.1f}{seen:>10}")


def section_1():
    print("1. DOES THE FORMULA FIT?" + f"{'formula':>61}{'seen':>10}")
    check("co-op save: level 7 woodcutter, mood 14, no talent, logs yesterday", per_day("Log", 7, 14.0), "65")
    check("test village menu: level 10, mood 70.7, talent 15%, logs per day", per_day("Log", 10, 70.7, 0.15), "118")
    check("test village menu: level 10, mood 73.3, talent 15%, logs per day", per_day("Log", 10, 73.3, 0.15), "119")
    check("co-op save: level 2 hunter, 55% meat (this row sets the Lodge I number)", per_day("Meat, Hunting Lodge I", 2, 4, 0, 0.55), "3.3")
    check("co-op save: level 3 water carrier, mood 10, buckets and unfinished part", per_day("Bucket of water", 3, 10.4), "3.3")
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "dumps", "sav_coop_backup.json")
    if os.path.exists(path):
        with open(path, encoding="utf-8") as f:
            save = json.load(f)["properties"]
        cutter = next(n for n in save["NPCs"] if "Woodshed" in str(n["WorkID"]))
        print(f"  read from the co-op save just now: level {cutter['Skills']['E_L']}, mood {cutter['Mood']:.0f},"
              f" {[p for p in save['YesterdayProduction'] if p.startswith('Log/')]} (item/made/used)")


def section_2():
    print("\n2. ONE WORKER, PIECES PER DAY, mood 0, no talent, 100% on one product")
    print(f"  {'':32}{'level 1':>9}{'3':>8}{'5':>8}{'7':>8}{'10':>8}   |  balanced: 5, 7, 10   |  realistic: 5, 7, 10")
    for item in BASE:
        row = "".join(f"{per_day(item, level):8.1f}" for level in (3, 5, 7, 10))
        low = ["".join(f"{per_day(item, eff(level, s, item)):7.1f}" for level in (5, 7, 10)) for s in ("balanced", "realistic")]
        print(f"  {item:32}{per_day(item):9.1f}{row}   |{low[0]}  |{low[1]}")


def village(people, workers, level, tier, setting):
    """Workers needed per day, at the yearly average. Meat dishes stand for all food, because we measured that chain."""
    raw, gather = eff(level, setting), eff(level, setting, "Meat")
    meat = per_day(f"Meat, Hunting Lodge {tier}", gather)
    food = meat * FOOD["roasted"] / (1 + meat / per_day("Roasted meat", level))            # hunter plus the cook's share
    logs, crafts = per_day("Log", raw), per_day("Firewood (uses 1 log per 4)", raw) / 4
    wood = 4 * WOOD_PER_FIREWOOD / (1 / logs + 1 / crafts)
    need = NEED * people
    return dict(food=need / food, water=need / (per_day("Bucket of water", gather) * WATER_PER_BUCKET), wood=need / wood,
                building=HOUSE_LOGS / 3 / logs, workers=workers, logs=logs)


def section_3():
    print("\n3. WORKERS A VILLAGE NEEDS. Building: one wooden house every 3 days [guess]. Workers: people without children and mothers [guess]")
    print(f"  {'':30}{'':11}{'food':>7}{'water':>7}{'firewood':>10}{'building':>10}{'together':>10}{'of':>5}{'left over':>11}{'logs per woodcutter':>21}")
    for people, workers, level, tier in ((2, 2, 3, "I"), (8, 7, 3, "I"), (24, 20, 5, "II"), (60, 50, 7, "II"), (60, 50, 10, "II")):
        for setting in CURVES:
            v = village(people, workers, level, tier, setting)
            total = v["food"] + v["water"] + v["wood"] + v["building"]
            name = f"{people} people, level {level}, lodge {tier}" if setting == "vanilla" else ""
            if level > 3 or setting == "vanilla":
                print(f"  {name:30}{setting:11}{v['food']:7.1f}{v['water']:7.1f}{v['wood']:10.1f}{v['building']:10.1f}{total:10.1f}{workers:5}"
                      f"{max(0, 1 - total / workers):11.0%}{v['logs']:21.0f}")


def section_4():
    print("\n4. HOW LONG TO LEVEL 10? Full-time woodcutter from level 3, mood 30. One log = 1.2 experience [file, save]")
    steps = {3: 100, 4: 200, 5: 400, 6: 1200, 7: 3000, 8: 7000, 9: 15000}   # 6 to 9 [save], 3 to 5 only their sum, roughly [save]
    for setting in CURVES:
        day, text = 0.0, []
        for level, needed in steps.items():
            day += needed / (per_day("Log", eff(level, setting), 30) * 1.2)
            text.append(f"level {level + 1}: day {day:.0f}")
        print(f"  {setting:10}" + ", ".join(text) + f"  = {day / 12:.0f} years with 3-day seasons")
    print("  Cheat save: experience x100, so level 10 after about 3 days.")


def section_5():
    print("\n5. AXES AND FELLED TREES (8 logs per tree [guess, count it in the game], a tree is back after 21 days [rule], 50 m2 per tree [save])")
    print(f"  {'':34}{'logs/day':>9}{'stone axes':>12}{'copper axes':>13}{'trees/day':>11}{'trees missing':>15}{'forest, if every 2nd tree stays':>34}")
    for name, logs in (("level 3", per_day("Log", 3)), ("level 7", per_day("Log", 7)), ("level 7, balanced", per_day("Log", eff(7, "balanced"))),
                       ("level 10, balanced", per_day("Log", eff(10, "balanced"))), ("level 10, mood and talent ", per_day("Log", 10, 70.7, 0.15))):
        trees = logs / 8
        print(f"  {name:34}{logs:9.0f}{logs * LOG_WEAR / AXES['stone']:12.1f}{logs * LOG_WEAR / AXES['copper']:13.1f}{trees:11.1f}{trees * 21:15.0f}"
              f"{trees * 21 * 2 * 50 / 10000:30.1f} ha")


def section_6():
    print("\n6. STORAGE UPGRADES, price of step n = n x (15 logs + 10 planks + 20 stones) [rule]")
    base, woodcutter = dict(log=15, plank=10, stone=20), per_day("Log", 3)
    for name, built, most, new in (("Food Storage", 2000, 5000, dict(log=41, plank=24, stone=78)), ("Resource Storage", 4000, 8000, dict(log=40, plank=60, stone=110))):
        new_wood = (new["log"] + new["plank"] / 2) / (built / 1000)
        print(f"  {name}. A new one costs {new_wood:.0f} logs and {new['stone'] / (built / 1000):.0f} stones per 1000 kg (planks counted as logs) [file]")
        total_wood = total_stone = 0
        for step in range(1, (most - built) // 1000 + 1):
            wood = step * (base["log"] + base["plank"] / 2)
            total_wood, total_stone = total_wood + wood, total_stone + step * base["stone"]
            print(f"    to {built + step * 1000} kg: {step * base['log']} logs, {step * base['plank']} planks, {step * base['stone']} stones"
                  f"   = {wood / woodcutter:.1f} days of one level 3 woodcutter")
        print(f"    all steps: {total_wood:.0f} logs (planks counted as logs) and {total_stone} stones")


if __name__ == "__main__":
    section_1()
    section_2()
    section_3()
    section_4()
    section_5()
    section_6()
    pieces = sum(HOUSE.values())
    days = pieces / (BUILDER * 3)
    print(f"\n7. BUILDERS: a wooden house has {pieces} pieces. A level 3 builder at {BUILDER} pieces per level and day needs {days:.1f} days"
          f" and {HOUSE_LOGS / days:.0f} logs a day. A level 3 woodcutter makes {per_day('Log', 3):.0f}.")
    straw_house = (80 + 48) / 5 + 32 + 12                     # 80 sticks, 48 straw, 32 logs, 12 stones [file]
    print(f"   The first straw house: {straw_house / (BUILDER * 3):.1f} days.")
    print(f"   The wooden house: {HOUSE['log']} logs, {HOUSE['plank']} planks, {HOUSE['stone']} stones = {HOUSE_LOGS:.0f} logs."
          f" 118 logs a day = {118 / HOUSE_LOGS:.1f} houses, a level 3 worker = 1 house in {HOUSE_LOGS / per_day('Log', 3):.0f} days.")
