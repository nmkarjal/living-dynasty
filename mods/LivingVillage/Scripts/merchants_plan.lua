-- Travelling merchants, the rules: who comes next and what there is to say. Ways and places are in travel_plan.lua. No game access here.
local Plan = {}

local CLOSEST = 150 -- metres. Nobody walks in from next door, and you would see them disappear at home

-- candidates = list of { village, metres, word, last = hours since somebody came from there, or nil }. Whoever has not been here for the
-- longest time goes first, then the closer ones. A village with news comes a little more often.
function Plan.choose(candidates, random)
    local best, bestScore
    for _, one in ipairs(candidates) do
        if one.metres >= CLOSEST then
            local score = math.min(one.last or 400, 400) / 100 - one.metres / 800 + (one.word ~= "fine" and 0.5 or 0) + random()
            if not bestScore or score > bestScore then best, bestScore = one, score end
        end
    end
    return best
end

-- village = { name, lackWord, plentyWord }, where = "market" or "fire"
function Plan.greeting(name, village, where)
    local text = string.format("%s from %s has come to your %s.", name, village.name, where)
    if village.lackWord then return text .. string.format(" They are short of %s at home and would be glad to buy some.", village.lackWord) end
    if village.plentyWord then return text .. string.format(" They had a good year and bring plenty of %s.", village.plentyWord) end
    return text .. " They stay for some hours."
end

return Plan
