-- What the Production Manager reads from the game besides world.lua: how much a workplace can do in a day, what lies in its own chest,
-- and how long the season still lasts. Only reads, changes nothing.
local Core = require("core")
local World = require("world")
local N = require("names")

local Game = {}

local RECRUIT = 3 -- the skill of a normal recruit, when somebody can't be read

-- The skill of everyone who works there, added up, with mood and speed. Proven in the game: output = base x level x (speed + 0.2 x mood / 100).
-- Your own talent can add up to 15% and is not read, so people may be a little faster than planned, never slower.
function Game.strength(building)
    local sum = 0
    for _, npc in ipairs(Core.list(building.People)) do
        if Core.isValid(npc) then
            sum = sum + (Core.try(function()
                local stats, level = npc.BP_CharacterStatsComponent, {}
                stats:GetSkillLevel(npc.ProfessionData[N.ST_Profession.Skill], level)
                local speed = stats.EventMultipliers[N.ST_Event_CharacterMultipliers.WorkingSpeed]
                return math.max(1, level.Level or RECRUIT) * math.max(0, speed + 0.2 * stats.CurrentMood / 100)
            end) or RECRUIT)
        end
    end
    return sum
end

-- Days until the next season, today included, or nil when that can't be read.
function Game.daysLeft(time)
    local length = Core.try(function() return Core.first("GM_MedievalDynasty_C").DaysPerSeason end)
    return length and length > 0 and math.max(1, length - time.day + 1) or nil
end

-- The chests of every workplace that hold something: { [building id] = { chest, ... } }. The hauler already knows which chest belongs where.
function Game.chests()
    local found, Hauler = {}, Core.try(function() return require("hauler_game") end)
    if not Hauler then return found end
    local workplaces = Hauler.workplaces()
    for _, chest in ipairs(World.chests()) do
        local owner = Core.try(function() return Hauler.ownerOf(chest, workplaces) end)
        if owner then
            found[owner.id] = found[owner.id] or {}
            table.insert(found[owner.id], { chest = chest, place = owner.name })
        end
    end
    return found
end

function Game.countIn(chests, item)
    local sum = 0
    for _, entry in ipairs(chests or {}) do
        if Core.isValid(entry.chest) then sum = sum + (Core.try(function() return World.countIn(entry.chest, item) end) or 0) end
    end
    return sum
end

-- Is there anything in this village that grows things? Then some grain has to stay for sowing.
function Game.hasFarm()
    for _, building in ipairs(World.buildings()) do
        if World.buildingName(building) == "FarmShed" then return true end
    end
    return false
end

return Game
