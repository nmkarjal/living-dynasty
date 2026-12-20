-- Game access for buildings that are placed but not finished: their parts, where to stand, and finishing a part.
local Core = require("core")
local World = require("world")
local N = require("names")

local Sites = {}

local RESOURCE = N.ST_ItemResource
local BESIDE = 130 -- cm between a wall and the person working on it

---------------------------------------------------------------- parts
local function isDone(actor)
    return Core.try(function() return actor.Constructed end) == true
end

local function needsOf(actor)
    return Core.list(actor.BuildingRequiredResources, function(entry)
        return { item = entry[RESOURCE.Item].RowName:ToString(), count = entry[RESOURCE.Count] }
    end)
end

-- Walls can have "Roof" in their name too (the pieces under the gable), so walls are checked first.
local function stageOf(actor)
    local class = Core.className(actor)
    if class:find("Wall", 1, true) then return 3 end
    return (class:find("Roof", 1, true) or class:find("Attic", 1, true)) and 4 or 3
end

local function newPart(index, stage, actor)
    local done = isDone(actor)
    return { index = index, stage = stage, actor = actor, done = done, needs = done and {} or needsOf(actor) }
end

function Sites.parts(building)
    local list = {}
    for index, actor in ipairs({ building.BuildingBaseModule, building.BuildingFrameModule }) do
        if Core.isValid(actor) then list[#list + 1] = newPart(index, index, actor) end
    end
    for index, actor in pairs(Core.list(building.BuildingModules)) do
        if Core.isValid(actor) then list[#list + 1] = newPart(index + 2, stageOf(actor), actor) end
    end
    table.sort(list, function(a, b) return a.index < b.index end)
    return list
end

function Sites.isFinished(building)
    return Core.try(function() return building.BuildingConstructed end) == true
end

-- "BP_Building_ResourceStorage_C" -> "Resource Storage"
function Sites.title(building)
    local name = World.buildingName(building):gsub("[_%d]+", ""):gsub("(%l)(%u)", "%1 %2")
    return name
end

function Sites.unfinished()
    local list = {}
    for _, building in ipairs(World.buildings(true)) do
        local id = World.buildingId(building)
        if id:find("^Player_") and not Sites.isFinished(building) then
            list[#list + 1] = { building = building, id = id, title = Sites.title(building), place = World.place(building),
                isPreview = Core.try(function() return building.Ghost end) == true }
        end
    end
    -- The ID ends with the moment it was placed. First placed, first built.
    table.sort(list, function(a, b) return a.id:match("%d*$") < b.id:match("%d*$") end)
    return list
end

-- All parts stand, but the game has not noticed yet.
function Sites.checkFinished(building)
    Core.try(function() building:CheckIfBuildingIsConstructed(false) end, "check finished")
end

-- Pays for a part and finishes it. Material only leaves the storage here, so saving on the way never loses any.
-- Returns "built", "already built", "missing" or "failed".
function Sites.finishPart(part)
    if not Core.isValid(part.actor) then return "failed" end
    if isDone(part.actor) then return "already built" end
    local needs = needsOf(part.actor)
    for _, need in ipairs(needs) do
        if World.stock(need.item) < need.count then return "missing" end
    end
    for _, need in ipairs(needs) do
        local taken = World.takeFromStorage(need.item, need.count)
        if taken < need.count then
            Core.log(string.format("ERROR took only %.0f of %.0f %s", taken, need.count, need.item))
            return "failed"
        end
    end
    part.actor:ConstructedModule(false, false)
    return isDone(part.actor) and "built" or "failed"
end

---------------------------------------------------------------- where to stand
local function centre(actor)
    local origin, extent = {}, {}
    actor:GetActorBounds(false, origin, extent, false)
    return { X = origin.X, Y = origin.Y, Z = origin.Z }, extent
end

-- The middle of a part.
function Sites.middle(actor)
    return (centre(actor))
end

-- A spot just outside the building next to this part, and the point to look at.
-- For the base, frame and roof people stand at one of the walls.
function Sites.spot(site, parts, part)
    if not Core.isValid(part.actor) then return site.place, site.place end -- replaced or torn down in the last seconds
    local walls, middle = {}, { X = 0, Y = 0 }
    for _, other in ipairs(parts) do
        if other.stage == 3 and Core.isValid(other.actor) then walls[#walls + 1] = centre(other.actor) end
    end
    local target, extent = centre(part.actor)
    if #walls < 3 then
        -- Very small buildings: stand in front of the part, on the side of the storage.
        local away = { X = site.storage.X - target.X, Y = site.storage.Y - target.Y }
        local length = math.max(1, math.sqrt(away.X ^ 2 + away.Y ^ 2))
        local distance = math.min(math.max(extent.X, extent.Y), 600) + BESIDE
        return { X = target.X + away.X / length * distance, Y = target.Y + away.Y / length * distance, Z = site.place.Z }, target
    end
    for _, wall in ipairs(walls) do middle.X, middle.Y = middle.X + wall.X / #walls, middle.Y + wall.Y / #walls end
    if part.stage ~= 3 then target = walls[part.index % #walls + 1] end
    local x, y = target.X - middle.X, target.Y - middle.Y
    local length = math.max(1, math.sqrt(x * x + y * y))
    return { X = target.X + x / length * BESIDE, Y = target.Y + y / length * BESIDE, Z = site.place.Z }, target
end

-- Where people pick up material: the entrances of all Resource Storages.
function Sites.storages()
    local list = {}
    for _, storage in ipairs(World.storageBuildings("resource")) do
        local entrance = Core.try(function()
            local doors = {}
            storage.building:GetEntrances(doors)
            local door = doors[1]
            return { X = door.X, Y = door.Y, Z = door.Z }
        end)
        -- Entrances could be given relative to the building, so only believe one that is really next to it.
        local place = World.place(storage.building)
        if entrance and entrance.X and place and World.metres(entrance, place) < 40 then place = entrance end
        list[#list + 1] = place
    end
    return list
end

function Sites.closest(places, to)
    local best, bestDistance = nil, math.huge
    for _, place in ipairs(places) do
        local distance = World.metres(place, to)
        if distance < bestDistance then best, bestDistance = place, distance end
    end
    return best
end

return Sites
