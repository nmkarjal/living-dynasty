-- Travelling merchants and the game's trade window. Moving people is in travel.lua, the stall in market.lua.
local Core = require("core")
local World = require("world")
local Map = require("neighbours_game")

local Game = {}

local AT_THE_COUNTER = 10 -- metres. Nobody trades from further away

local function window(npc)
    local _, controller = World.player()
    local page = controller and controller.UI_TradingMenuReference
    if not Core.isValid(page) then return nil end
    local other = Core.try(function() return page.OtherInventoryComponentReference end)
    return Core.isValid(other) and Core.fullName(other) == Core.fullName(Map.bagOf(npc)) and page or nil
end

-- The window was made for this merchant. Can stay true for a while after it was closed.
function Game.hasWindow(npc)
    return window(npc) ~= nil
end

function Game.isTrading(npc)
    local page = World.metersToPlayer(npc) < AT_THE_COUNTER and window(npc) or nil
    return page ~= nil and Core.try(function() return page:IsVisible() end) == true
end

return Game
