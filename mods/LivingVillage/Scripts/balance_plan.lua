-- Production balance, the calculation: skill levels above 3 count less in gathering jobs. No game access here, so it can be tested.
local Plan = {}

local FULL_UNTIL = 3 -- a normal recruit stays exactly as fast as in vanilla

-- What a level above 3 still counts, by setting and kind of job. Anything not listed stays vanilla.
local SHARE = {
    vanilla = {},
    balanced = { material = 0.5, survival = 0.5 },
    realistic = { material = 0.25, survival = 0.5 }, -- with a quarter for food as well, the simulated village went hungry
}

-- Workplaces where things are gathered: wood, stone, clay, straw and ore, or food and water.
local KIND = { Woodshed = "material", ExcavationShed = "material", HuntingLodge = "survival", FishingHut = "survival",
    HerbalistsHut = "survival", Well = "survival" }

function Plan.isSetting(name)
    return SHARE[name] ~= nil
end

function Plan.kind(job)
    -- No mine was loaded when the game's names were read, so its exact name is a guess.
    return KIND[job] or (job:find("Mine") and "material") or nil
end

-- How much of the vanilla output is left, 1 = all of it.
function Plan.factor(setting, job, level)
    local share = job and SHARE[setting][Plan.kind(job)]
    if not share or level <= FULL_UNTIL then return 1 end
    return (FULL_UNTIL + (level - FULL_UNTIL) * share) / level
end

return Plan
