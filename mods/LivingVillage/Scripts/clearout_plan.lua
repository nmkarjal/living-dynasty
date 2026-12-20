-- What may leave a full storage, without any game access, so tools/test_clearout.py can run it. Design: docs/design/clear-out.md
--
-- village: people, season (0 spring to 3 winter), daysLeft (of this season, with today), demand (item -> count for buildings and others),
--          useADay (item -> pieces), targets (item -> fixed amount), keepDays
-- info:    stock (in both storages), here (in the full one), weight, price, food, fromVillage (how many of them the village made itself),
--          madeBy (the workplace that still makes it, or nil), canMake (somebody can make more of it this season), isKept (you took it back once)
local Plan = {}

Plan.FULL, Plan.ROOM = 0.98, 0.05 -- full from here on, and how much room to make, as a share of the storage
Plan.OTHER = 0.85 -- the other storage may be filled up to here
Plan.WATER = "BucketWithWater"

local KEEP_PIECES = 40 -- twice default_stock, so nothing is made again right after it was cleared
local WORTHLESS = 1 -- coins. Anything that costs more is never thrown away
local TOO_LITTLE = 0.1 -- an item that frees less than this share of the room she needs is left alone
local FIREWOOD, FUEL = "Firewood", { Firewood = true, Stick = true, Log = true, Plank = true }
-- Heating per person and day. Summer and autumn are from saves, spring and winter are guesses. One firewood is worth 8.
local HEAT, HEAT_PER_PIECE = { 28, 9, 28, 56 }, 8
local DRINKS, DRINKS_PER_BUCKET = 0.3, 2
local WORK = { Rock = 1 } -- stones are cheaper to buy than to dig: worth in coins by the hours it takes
local UPGRADE = { Log = 15, Plank = 10, Rock = 20 } -- the next F10 step

-- How many of an item stay, whatever happens.
function Plan.keep(item, village)
    local use = (village.useADay[item] or 0) * village.keepDays
    if item == FIREWOOD then
        local heating = 0
        for day = 1, village.keepDays do
            local season = day <= village.daysLeft and village.season or (village.season + 1) % 4
            heating = heating + village.people * HEAT[season + 1] / HEAT_PER_PIECE
        end
        use = math.max(use, heating)
    elseif item == Plan.WATER then
        use = math.max(use, village.people * DRINKS * village.keepDays / DRINKS_PER_BUCKET)
    end
    return math.max(KEEP_PIECES, math.ceil(use + (village.demand[item] or 0) + (UPGRADE[item] or 0)), village.targets[item] or 0)
end

-- What she does with one item: "clear" on her own, "ask", "stop" (it is still being made), or "keep". Returns that, how many, and why.
function Plan.judge(item, info, village, smallest)
    if item:find("Seed$") or item:find("Grain$") or item:find("Seedling$") then return "keep", 0, "seeds" end
    if info.price > WORTHLESS then return "keep", 0, "worth too much" end
    if village.season >= 2 and (FUEL[item] or info.food > 0) then return "keep", 0, "food and fuel stay until spring" end
    if info.isKept then return "keep", 0, "you wanted it back" end
    local spare = math.min(info.here, info.stock - Plan.keep(item, village))
    if spare * info.weight < smallest then return "keep", 0, "too little to spare" end
    if info.madeBy then return "stop", 0, info.madeBy .. " still makes it" end
    if item == "Rot" then return "clear", spare, "worth nothing" end
    if not info.canMake then return "ask", spare, "nobody can make more of it now" end
    local own = math.min(spare, info.fromVillage)
    if own * info.weight >= smallest then return "clear", own, "the village made it and can make more" end
    return "ask", spare, "you brought it"
end

-- Coins lost per kg. The lowest goes first.
local function loss(entry)
    return math.max(entry.info.price, WORK[entry.item] or 0) / math.max(entry.info.weight, 0.001)
end

-- The smallest amount that makes enough room. items: list of { item, info }. Returns what goes at once, what to ask about
-- (both lists of { item, count, kilos }), and why the others stay, for the log.
function Plan.choose(items, village, kilos, limit)
    local smallest = Plan.ROOM * limit * TOO_LITTLE
    local clear, ask, notes = {}, {}, {}
    table.sort(items, function(a, b) return loss(a) < loss(b) end)
    local verdicts = {}
    for index, entry in ipairs(items) do
        local what, count, why = Plan.judge(entry.item, entry.info, village, smallest)
        verdicts[index] = { what = what, count = count, why = why }
        notes[#notes + 1] = string.format("%s: %s %.0f (%s)", entry.item, what, count, why)
    end
    local function take(wanted, list)
        for index, entry in ipairs(items) do
            if verdicts[index].what == wanted and kilos > 0 then
                local count = math.min(verdicts[index].count, math.ceil(kilos / entry.info.weight))
                list[#list + 1] = { item = entry.item, count = count, kilos = count * entry.info.weight, why = verdicts[index].why }
                kilos = kilos - count * entry.info.weight
            end
        end
    end
    take("clear", clear)
    take("ask", ask)
    return clear, ask, notes
end

-- How many buckets of water to carry over into the Resource Storage.
function Plan.water(info, village, kilos, other)
    local spare = math.min(info.here, info.stock - Plan.keep(Plan.WATER, village))
    local room = other and other.limit * Plan.OTHER - other.weight or 0
    return math.max(0, math.min(spare, math.ceil(kilos / info.weight), math.floor(room / info.weight)))
end

return Plan
