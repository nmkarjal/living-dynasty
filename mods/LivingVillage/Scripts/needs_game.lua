-- Everything the needs page reads from the game, and the page itself: a few lines in the game's own chatter list.
-- The lines are made by talk_game.lua with the calls that worked in the test session of 2026-12-19.
local Core = require("core")
local World = require("world")
local Lines = require("talk_game")

local Game = {}

local GROWN_UP = 18
local SAME_AS = { RockNoTool = "Rock" } -- the Excavation Shed has its own name for stones
local MOST_REPAIRS = 5

local lines, texts, repairs = {}, {}, 0

---------------------------------------------------------------- reading
-- isFree = grown up, no job, no infant to look after.
function Game.person(npc)
    if not Core.isValid(npc) then return nil end
    return Core.try(function()
        local stats = npc.BP_CharacterStatsComponent
        return { name = stats.Name:ToString(), isHomeless = not Core.isValid(npc.BP_RelationsComponent.HouseReference),
            isFree = stats.Age >= GROWN_UP and stats.Dead ~= true and npc.HasInfant ~= true and not Lines.workplace(npc) }
    end)
end

-- When this can't be read, it counts as finished.
function Game.isFinished(building)
    return Core.try(function() return building.BuildingConstructed end) ~= false
end

-- No free place for one more worker. The same call is used for houses in families_game.lua. Unknown counts as full, so nobody is sent there.
function Game.isFull(building)
    return Core.try(function()
        local out = {}
        building:CheckIsMaxPeople(out)
        return out.IsFull
    end) ~= false
end

function Game.itemOf(product)
    return SAME_AS[product.item] or product.item
end

---------------------------------------------------------------- the page
local function remove()
    for _, line in ipairs(lines) do Lines.remove(line) end
    lines = {}
end

local function draw()
    remove()
    -- The game's line wants a villager to belong to. Any will do, the page is not about them.
    local npc = World.villagers()[1]
    for _, text in ipairs(texts) do
        local line = Core.try(function() return Lines.add(npc, text.name, text.text) end, "needs page")
        if line then
            lines[#lines + 1] = line
            Lines.show(line, 1)
        end
    end
end

function Game.open(page)
    texts, repairs = page, 0
    draw()
    Core.log(string.format("NEEDS page open, %d of %d lines", #lines, #texts))
end

function Game.close()
    remove()
    texts = {}
end

-- The game hides or removes lines it doesn't know, so they are switched on again and again, and added again when they are gone.
function Game.keepOpen()
    local isGone = false
    for _, line in ipairs(lines) do isGone = not Lines.show(line, 1) or isGone end
    if not isGone or repairs >= MOST_REPAIRS then return end
    repairs = repairs + 1
    Core.log("NEEDS the game removed a line of the page, adding them again, try " .. repairs)
    draw()
end

-- A village was loaded, so the old lines are gone.
function Game.forget()
    lines, texts, repairs = {}, {}, 0
end

return Game
