-- The hauler, everything that touches the game: chests of workplaces, the way to the storages, and who could carry.
local Core = require("core")
local World = require("world")
local Actors = require("actors")
local Goods = require("goods")

local Game = {}

local GROWN_UP = 18
local NEXT_TO = 20 -- metres between a chest and its building, when the game doesn't say where it belongs

-- The door of a building, or its middle when the door can't be read.
local function doorOf(building)
    local place = World.place(building)
    local door = Core.try(function()
        local doors = {}
        building:GetEntrances(doors)
        return { X = doors[1].X, Y = doors[1].Y, Z = doors[1].Z }
    end)
    if door and door.X and place and World.metres(door, place) < 40 then return door end
    return place
end

-- All workplaces with their places, read once per round: { { building, id, name, place } }
function Game.workplaces()
    local list = {}
    for _, building in ipairs(World.buildings()) do
        local name, place = World.buildingName(building), World.place(building)
        if place and not name:find("^House") and not name:find("Storage") then
            list[#list + 1] = { building = building, id = World.buildingId(building), name = name, place = place }
        end
    end
    return list
end

-- The workplace a chest stands in. A chest is attached to its building (the dump: the chest itself asks that way). If not, the closest one.
function Game.ownerOf(chest, workplaces)
    local parent = Core.try(function() return chest:GetAttachParentActor() end)
    if Core.isValid(parent) then
        local id = World.buildingId(parent)
        for _, work in ipairs(workplaces) do
            if work.id == id then return work end
        end
        if Core.className(parent):find("^BP_Building_") then return nil end -- a house or a storage
    end
    local place, best, bestDistance = World.place(chest), nil, NEXT_TO
    for _, work in ipairs(workplaces) do
        local distance = place and World.metres(place, work.place) or NEXT_TO
        if distance < bestDistance then best, bestDistance = work, distance end
    end
    return best
end

function Game.fullness(chest)
    return Core.try(function()
        local inventory = chest.InventoryComponent
        return inventory.FinalOverloadWeight > 0 and inventory.CurrentTotalWeightOfInventory / inventory.FinalOverloadWeight or 0
    end) or 0
end

-- The way from a workplace to the closest storage of a kind: { from, to, metres }, or nil when there is none.
function Game.way(work, kind)
    local from, best = doorOf(work.building), nil
    for _, storage in ipairs(World.storageBuildings(kind)) do
        local to = doorOf(storage.building)
        if from and to then
            local metres = World.metres(from, to)
            if not best or metres < best.metres then best = { from = from, to = to, metres = metres } end
        end
    end
    return best
end

-- Who carries when you are near: the workplace's own people when they have nothing to make, otherwise grown-ups without a job.
-- The closest one who can be borrowed, or nil.
function Game.findCarrier(work, place, within)
    local idle = true
    for _, product in ipairs(World.products(work.building, 0)) do
        for _, power in ipairs(product.power) do idle = idle and power == 0 end
    end
    local best, bestDistance = nil, within
    for _, npc in ipairs(World.villagers()) do
        Core.try(function()
            local job = World.workplace(npc)
            if job and not (idle and World.buildingId(job) == work.id) then return end
            if npc.BP_CharacterStatsComponent.Age < GROWN_UP or npc.HasInfant == true then return end
            local here = World.place(npc)
            local distance = here and World.metres(here, place) or within
            if distance < bestDistance and Actors.canTake(npc) then best, bestDistance = npc, distance end
        end, "look for a carrier")
    end
    if not best then return nil end
    return { npc = best, id = best.ID:ToString(), name = best.BP_CharacterStatsComponent.Name:ToString() }
end

-- Into the village storage in one checked step. Returns how many arrived, and the parts that are nowhere now.
function Game.move(chest, kind, item, count)
    local storage = Goods.storage(kind)
    if not storage or not Core.isValid(chest) then return 0, {} end
    return Goods.move(chest.InventoryComponent, storage, item, count)
end

return Game
