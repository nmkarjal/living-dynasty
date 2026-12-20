-- People from other villages who come to buy, and one of yours who visits them. The rules, no game access here.
local Ways = require("travel_plan")

local Plan = {}

local LEAST, PER_KIND, MOST = 1, 2, 8 -- visitors a day
local OPENS, CLOSES, APART = 8.5, 16, 0.35 -- hours
local LATEST_WALK = 14 -- who can't be here by then goes to another market
local TOGETHER = 0.35 -- how often two come together
local WORDS = { struggling = 0.5, fine = 1, ["doing well"] = 1.6 } -- how much people of a village go shopping
local THIS_MUCH_CLOSER = 250 -- metres

-- kinds = how many kinds of stalls are open, guests = 1 in a normal year (neighbours.guests)
function Plan.howMany(kinds, guests)
    if kinds <= 0 then return 0 end
    return math.max(LEAST, math.min(MOST, math.floor((LEAST + PER_KIND * kinds) * guests + 0.5)))
end

local function pick(list, weightOf, random)
    local sum = 0
    for _, one in ipairs(list) do sum = sum + weightOf(one) end
    local left = random() * sum
    for _, one in ipairs(list) do
        left = left - weightOf(one)
        if left <= 0 then return one end
    end
    return list[#list]
end

-- villages = list of { id, metres, word, people = how many have time }. Returns the groups of one day, early ones first:
-- { hour, village, count }. They are spread over the day, so there is never a crowd.
function Plan.day(villages, number, random)
    local near, groups = {}, {}
    for _, village in ipairs(villages) do
        if village.people > 0 and Ways.arrival(village.metres) <= LATEST_WALK then near[#near + 1] = village end
    end
    if #near == 0 or number <= 0 then return groups end
    local left = number
    while left > 0 do
        local village = pick(near, function(one) return (WORDS[one.word] or 1) * 1000 / (one.metres + THIS_MUCH_CLOSER) end, random)
        local count = left >= 2 and village.people >= 2 and random() < TOGETHER and 2 or 1
        groups[#groups + 1] = { village = village.id, count = count, first = Ways.arrival(village.metres) }
        left = left - count
    end
    local length = (CLOSES - OPENS) / #groups
    for index, group in ipairs(groups) do group.hour = math.max(group.first, OPENS + (index - 1 + random() * (1 - APART)) * length) end
    table.sort(groups, function(a, b) return a.hour < b.hour end)
    return groups
end

-- As text for the save and back: "9.4 7 2;11.2 6 1"
function Plan.write(groups)
    local parts = {}
    for _, group in ipairs(groups) do parts[#parts + 1] = string.format("%.2f %.0f %.0f", group.hour, group.village, group.count) end
    return table.concat(parts, ";")
end

function Plan.read(text)
    local groups = {}
    for part in tostring(text or ""):gmatch("[^;]+") do
        local hour, village, count = part:match("^(%S+) (%S+) (%S+)$")
        if hour then groups[#groups + 1] = { hour = tonumber(hour), village = tonumber(village), count = tonumber(count) } end
    end
    return groups
end

-- A spot so far to the side of the way to the goal. Centimetres.
function Plan.beside(spot, goal, distance)
    return Ways.ahead(spot, Ways.yaw(spot, goal) + 90, distance)
end

-- What somebody carries home: something from the stall, best what is missing at home. sale = list of { item }, missing = item names or nil.
function Plan.purchase(sale, missing, random)
    if #sale == 0 then return nil end
    local wanted = {}
    for _, item in ipairs(missing or {}) do wanted[item] = true end
    for _, ware in ipairs(sale) do
        if wanted[ware.item] then return ware.item end
    end
    return sale[math.min(#sale, math.floor(random() * #sale) + 1)].item
end

-- What one of yours tells after a visit. village = { name, word, lackWord, plentyWord }
function Plan.tale(name, village)
    local text = string.format("%s is back from %s.", name, village.name)
    if village.lackWord then return text .. string.format(" They are short of %s there and would be glad about some.", village.lackWord) end
    if village.plentyWord then return text .. string.format(" They have plenty of %s there this year.", village.plentyWord) end
    return text .. " Nothing new there, but the soup was good."
end

return Plan
