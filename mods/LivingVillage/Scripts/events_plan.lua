-- Events, the rules: the deck of cards, how a fire grows and is put out, and what a feast needs. No game access here, so
-- tools/test_events.py can run it. The numbers come from docs/design/events-and-world.md and tools/sim/events_sim.py.
local Plan = {}

Plan.QUIET, Plan.GOOD, Plan.BAD = "q", "g", "b"
Plan.SPRING, Plan.SUMMER, Plan.AUTUMN, Plan.WINTER = 0, 1, 2, 3
local DECKS = { calm = "qqqqqggb", normal = "qqqgggbb", lively = "qggggbbb" }
local LONGEST_TURN = 10 -- days
local QUIET_TURNS = 2 -- nothing bad at the very beginning
local SMALL = 6 -- villages with fewer people never get a bad card

local MOST_HANDS, LEAST_HANDS, PEOPLE_PER_HAND = 8, 3, 8
local WELL_CLOSE, WELL_FAR = 40, 165 -- metres
local QUICK, SLOW = 35, 60 -- minutes until the first bucket arrives
local FILLINGS = 10 -- in one bucket, from the saves
Plan.STEP = 5 -- minutes
Plan.SMOKE = 30 -- minutes before the first flames
local GROWS, LIMIT, LONGEST = 50, 0.5, 24 * 60
local WORST, MILDEST, PER_PART = 0.25, 0.45, 0.04 -- condition of burnt parts. The game repairs what is below half (players say)
Plan.LOGS_PER_PART = 0.75 -- when the building itself can't be damaged

local FEAST_LEAST, FEAST_MOST = 4, 40
local MOOD = { harvest = 10, wedding = 5 }
Plan.COUPLE_MOOD = 15
Plan.BIRTH_MOOD = 3

local MOST_STORM, HOUSES_PER_STORM, MOST_ROOFS = 4, 10, 3 -- buildings at once, one more for every ten in the village, and parts of each roof
Plan.LESS_CROPS, Plan.CARED_FOR, Plan.MORE_CROPS = 0.3, 0.15, 0.2 -- a failed harvest, the same with a well and fertilizer, and a good year
Plan.MORE_WOOD, Plan.LESS_WOOD = 0.5, 0.25 -- of what a village burns in winter: a harsh one and a mild one
Plan.FEVER_SPEED = 0.6
local ONE_IN = 5

---------------------------------------------------------------- the deck
function Plan.isLevel(level)
    return DECKS[level] ~= nil
end

function Plan.newDeck(level, random)
    local cards, deck = {}, ""
    for card in DECKS[level]:gmatch("%w") do cards[#cards + 1] = card end
    while #cards > 0 do deck = deck .. table.remove(cards, random(1, #cards)) end
    return deck
end

-- Takes the first card of a kind out of the deck.
function Plan.remove(deck, card)
    local at = deck:find(card, 1, true)
    if not at then return deck end
    return deck:sub(1, at - 1) .. deck:sub(at + 1, #deck)
end

local function firstOf(deck, isFine)
    for index = 1, #deck do
        local card = deck:sub(index, index)
        if isFine(card) then return card end
    end
    return nil
end

-- may.bad = a bad card can happen now, may.feast = it is time for the harvest feast, then a good card goes first.
-- Returns the card and the rest of the deck. Bad cards that can't happen stay in the deck. When only those are left the cards are
-- shuffled again, without adding them on top, so bad luck never piles up.
function Plan.draw(deck, level, may, random)
    if not deck or deck == "" then deck = Plan.newDeck(level, random) end
    if may.feast and deck:find(Plan.GOOD, 1, true) then return Plan.GOOD, Plan.remove(deck, Plan.GOOD) end
    local function isFine(card) return card ~= Plan.BAD or may.bad end
    local card = firstOf(deck, isFine)
    if not card then
        deck = Plan.newDeck(level, random)
        card = firstOf(deck, isFine)
    end
    return card, Plan.remove(deck, card)
end

-- A season, or about 10 days of a long season. Changes whenever a new turn begins.
function Plan.turn(day, season, daysPerSeason)
    local turns = math.max(1, math.floor(daysPerSeason / LONGEST_TURN))
    local length = daysPerSeason / turns
    return string.format("%.0f/%.0f", season, math.min(turns, math.floor((math.max(1, day) - 1) / length) + 1))
end

-- Why nothing bad may happen now, or nil. state = { turns, last, people, hungry, damaged }
function Plan.mercy(state)
    if state.turns < QUIET_TURNS then return "the village is new to this" end
    if state.last == Plan.BAD then return "the last card was a bad one" end
    if state.people < SMALL then return "the village is too small" end
    if state.hungry then return "people go hungry" end
    if state.damaged then return "the last damage is not repaired" end
    return nil
end

---------------------------------------------------------------- fire
function Plan.hands(adults)
    return math.min(adults, MOST_HANDS, LEAST_HANDS + math.ceil(adults / PEOPLE_PER_HAND))
end

-- Minutes until the first water arrives. metres = the way to the well, or nil without one.
function Plan.arrival(metres)
    if not metres then return SLOW end
    local share = (math.max(WELL_CLOSE, math.min(WELL_FAR, metres)) - WELL_CLOSE) / (WELL_FAR - WELL_CLOSE)
    return QUICK + share * (SLOW - QUICK)
end

function Plan.newFire(hands, buckets, metres)
    return { heat = 1, damage = 0, minute = 0, water = buckets * FILLINGS, hands = hands, arrive = Plan.arrival(metres) }
end

function Plan.isOut(fire)
    return fire.heat <= 0.05 or fire.damage >= LIMIT or fire.minute >= LONGEST
end

-- Five minutes of a fire, the same sums as in the simulation. help = more hands right now, when you carry water yourself.
function Plan.burn(fire, help)
    fire.minute = fire.minute + Plan.STEP
    local burning = fire.minute > Plan.SMOKE
    if burning then fire.heat = fire.heat * 2 ^ (Plan.STEP / GROWS) end
    if fire.minute > fire.arrive and fire.water > 0 then
        local used = math.min(fire.water, (fire.hands + (help or 0)) * 0.5)
        fire.water = fire.water - used
        fire.heat = fire.heat - used * 0.11
    end
    if burning and fire.heat > 0 then fire.damage = fire.damage + fire.heat * 0.011 end
end

-- How many parts are burnt so far. Never more than half of the building.
function Plan.burnt(fire, parts)
    return math.min(math.ceil(math.min(fire.damage, LIMIT) * parts), math.floor(parts / 2))
end

-- The parts where it started look worst, but never below a quarter.
function Plan.condition(position)
    return math.min(MILDEST, WORST + PER_PART * (position - 1))
end

---------------------------------------------------------------- feasts
function Plan.portions(people)
    return math.max(FEAST_LEAST, math.min(FEAST_MOST, math.ceil(people / 2)))
end

-- A small feast is still a feast, so it is never less than a fifth.
function Plan.feastMood(kind, drinks, foods, portions)
    local share = (math.min(1, drinks / portions) + math.min(1, foods / portions)) / 2
    return MOOD[kind] * (0.2 + 0.8 * share)
end

---------------------------------------------------------------- storms, fields, winters and fevers
-- Bigger village, bigger storm: how many buildings it hits.
function Plan.storm(buildings, random)
    return random(1, math.min(MOST_STORM, 1 + math.floor(buildings / HOUSES_PER_STORM)))
end

function Plan.tornRoofs(roofs, random)
    return random(1, math.min(MOST_ROOFS, math.floor(roofs / 2)))
end

-- Splits an amount into whole pieces and what is left for the next time.
function Plan.whole(amount)
    local pieces = math.floor(amount + 0.0001)
    return pieces, math.max(0, amount - pieces)
end

-- Pieces of firewood the whole village burns in a day. daily = what one person burns, value = what one piece gives.
function Plan.firewood(people, daily, value)
    return people * daily / value
end

function Plan.sick(people)
    return math.max(1, math.floor(people / ONE_IN))
end

---------------------------------------------------------------- small helpers
-- Adds needs ({ { item, count }, ... }) to a sum ({ Log = 3 }).
function Plan.add(sum, needs)
    for _, need in ipairs(needs) do sum[need.item] = (sum[need.item] or 0) + need.count end
    return sum
end

function Plan.join(words)
    local text = words[1] or ""
    for index = 2, #words do text = text .. (index == #words and " and " or ", ") .. words[index] end
    return text
end

-- When: hours until it begins.
function Plan.when(hours)
    if hours <= 1 then return "now" end
    if hours < 14 then return "this evening" end
    if hours < 38 then return "tomorrow evening" end
    return string.format("in %.0f days, in the evening", math.floor((hours + 10) / 24))
end

return Plan
