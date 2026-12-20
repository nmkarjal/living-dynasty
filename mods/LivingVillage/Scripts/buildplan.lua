-- The builders' thinking, without any game access, so tools/test_builders.py can run it.
--
-- part: index, stage (1 base, 2 frame, 3 walls, 4 roofs), done, needs (list of { item, count }), isRepair = it stands but is damaged
local Plan = {}

Plan.LOAD = 25 -- kg per trip, the limit villagers have in the game
local WALK = 1.5 -- metres per second
local DETOUR = 1.2 -- nobody walks in a perfectly straight line
local SECONDS_PER_HOUR = 125 -- real seconds in one hour of the village, measured without breaks on 2026-12-20 (16:09 to 16:28)
local PIECES_PER_HOUR, PER_LEVEL = 15, 4 -- how fast somebody hammers, walking not included
local SMALL = { Stick = 0.2, Straw = 0.2 } -- five sticks are as much work as one log
local SHORTEST_PART = 0.05 -- hours of hammering per part, so you always see some

local function pieces(needs)
    local sum = 0
    for _, need in ipairs(needs) do sum = sum + need.count * (SMALL[need.item] or 1) end
    return sum
end

function Plan.weight(needs, weightOf)
    local sum = 0
    for _, need in ipairs(needs) do sum = sum + need.count * weightOf(need.item) end
    return sum
end

function Plan.walkHours(metres)
    return metres * DETOUR / WALK / SECONDS_PER_HOUR
end

-- Hours of hammering for each part of a load. Whoever was late on the way, because you watched them walk, catches up here.
function Plan.hammerHours(load, level, late)
    local hours, pace = {}, PIECES_PER_HOUR + PER_LEVEL * level
    for index, part in ipairs(load) do
        hours[index] = math.max(pieces(part.needs) / pace - late / #load, SHORTEST_PART)
    end
    return hours
end

-- Working hours between two moments. Moments are hours, 24 a day, counted from any midnight.
function Plan.workHours(from, to, start, stop)
    local sum, midnight = 0, math.floor(from / 24) * 24
    while midnight < to do
        sum = sum + math.max(0, math.min(to, midnight + stop) - math.max(from, midnight + start))
        midnight = midnight + 24
    end
    return sum
end

-- A part can only be hammered when everything below it stands. Damaged parts still stand, so they can be repaired in any order.
function Plan.canHammer(parts, part)
    if part.isRepair then return true end
    for _, other in ipairs(parts) do
        if not other.done and other.stage < part.stage then return false end
    end
    return true
end

-- What one builder takes along: the next parts in order, as much as they can carry and the storage has.
--   claimed(part) = somebody is already on it, free(item) = how many may be taken
--   brought = kg that already lie at the building for a part, by its index
-- Returns the load, what is missing when that is empty ({ item, count }), and what else fits on the back: some of the
-- material for the part after that ({ index, kilos }), so nobody walks with half a load.
function Plan.load(parts, claimed, free, weightOf, brought)
    local open = {}
    for _, part in ipairs(parts) do
        if not part.done and not claimed(part) then open[#open + 1] = part end
    end
    table.sort(open, function(a, b)
        if a.stage ~= b.stage then return a.stage < b.stage end
        return a.index < b.index
    end)

    local load, kilos, taken, missing, stuckAt, extra = {}, 0, {}, nil, nil, nil
    for _, part in ipairs(open) do
        if stuckAt and part.stage > stuckAt and not part.isRepair then break end
        local lacks
        for _, need in ipairs(part.needs) do
            local left = free(need.item) - (taken[need.item] or 0)
            if left < need.count then lacks = { item = need.item, count = need.count - math.max(0, left) } end
        end
        if lacks then
            missing, stuckAt = missing or lacks, part.stage
        else
            local weight = math.max(0, Plan.weight(part.needs, weightOf) - (brought[part.index] or 0))
            -- One part always fits, even if a later game version has heavier ones.
            if #load > 0 and kilos + weight > Plan.LOAD then
                if kilos < Plan.LOAD then extra = { index = part.index, kilos = Plan.LOAD - kilos } end
                break
            end
            kilos = kilos + weight
            load[#load + 1] = part
            for _, need in ipairs(part.needs) do taken[need.item] = (taken[need.item] or 0) + need.count end
        end
    end
    return load, #load == 0 and missing or nil, extra
end

-- In which order a builder looks at the buildings. sites come oldest first.
--   isUrgent(site) = the village needs it now, like another storage when that kind is full. Those come first.
--   site.isBurnt = an event damaged it. That comes next. Buildings that are only worn down (isRepair) wait behind the new ones.
--   othersOnly = take something that is not a house first, so workplaces and storages don't wait behind a long row of houses
--   countAt(site) = how many other builders are at it, builders = how many there are together, last = id of the building they were at
-- Builders divided by buildings : 2 builders and 3 buildings = one each and one waits, 5 builders and 3 buildings = 2, 2 and 1.
-- Everybody stays with their building. One that has its share already comes last, for when there is nothing to do anywhere else.
function Plan.order(sites, isUrgent, othersOnly, countAt, builders, last)
    local ranked, list = {}, {}
    local most = math.ceil(builders / math.max(1, #sites))
    for index, site in ipairs(sites) do
        local group = site.isRepair and 4 or site.id == last and 3 or 4
        if othersOnly and not site.isRepair and not site.title:find("^House") then group = 2 end
        if site.isBurnt then group = 1 end
        if isUrgent(site) then group = 0 end
        if countAt(site) >= most then group = group + 10 end
        ranked[index] = { site = site, rank = group * 100000 + index }
    end
    table.sort(ranked, function(a, b) return a.rank < b.rank end)
    for index, entry in ipairs(ranked) do list[index] = entry.site end
    return list
end

-- Everything the open parts still need: { Log = 33, Stick = 66 }
function Plan.open(parts)
    local sum, count = {}, 0
    for _, part in ipairs(parts) do
        if not part.done then
            count = count + 1
            for _, need in ipairs(part.needs) do sum[need.item] = (sum[need.item] or 0) + need.count end
        end
    end
    return sum, count
end

return Plan
