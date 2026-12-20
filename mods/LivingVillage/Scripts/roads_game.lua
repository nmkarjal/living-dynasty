-- Everything roads.lua reads from or changes in the game. Names are checked against dumps/run3.
--
-- Three things are changed, and all three can be taken back:
-- 1. A box on every piece of your roads. It collides with nothing, it only tells the walking map that this ground is a road.
-- 2. The engine's plain search filter gets prices: grass is dear, roads are cheap. The walking map remembers a filter from its first use
--    until the next loading, so the prices are written, used once and wiped again in the same moment. Nothing else ever sees them.
-- 3. Your villagers search their way with that filter. Nobody else uses it.
local Core = require("core")
local World = require("world")

local Game = {}

-- Struct fields that names.lua doesn't have
local ROADS = { Ownership = "Ownership_14_99DA961248E04F8682B44AB5E8C05CA5", List = "ListOfRoads_16_9F52855D41B0A66F620750B76CF003EE" }
local PLAYER_VILLAGE = 0
local GOING = 2 -- ResourceState while somebody is on the way (seen in our logs)
local WIDE, LONGER, HIGH = 70, 50, 150 -- cm: half the width of a box (the map adds the width of a person), extra length and height
local DEAREST = 1000 -- areas dearer than this are walls, not ground

local FILTER, FILTER_VALUES = "/Script/NavigationSystem.NavigationQueryFilter", "/Script/NavigationSystem.Default__NavigationQueryFilter"
local AREAS = "/Game/Blueprints/Characters/AI/Navigation/Areas/"
-- Areas that cost the same as plain ground. Caves are the farthest from a village. The first one that no animal avoids becomes "road".
local CANDIDATES = { "NavArea_Caves", "NavArea_WildAnimals", "NavArea_Animals" }
local ANIMAL_FILTERS = { "", "Small", "SmallWild", "SmallWildExcluded", "SmallExcluded", "Medium", "MediumWild", "MediumWildExcluded", "MediumExcluded",
    "Large", "LargeWild", "LargeWildExcluded", "LargeExcluded" }

local tools, trusted, keys = nil, nil, {}

local function copy(v)
    return { X = v.X, Y = v.Y, Z = v.Z }
end

function Game.worldLoaded()
    trusted = nil
    tools = { system = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"), ai = StaticFindObject("/Script/AIModule.Default__AIBlueprintHelperLibrary"),
        ground = StaticFindObject("/Script/NavigationSystem.Default__NavigationSystemV1"), box = StaticFindObject("/Script/Engine.BoxComponent"),
        filter = StaticFindObject(FILTER), blank = StaticFindObject("/Script/AIModule.Default__AIController") }
end

-- Seconds of play. Stands still while the game is paused.
function Game.seconds()
    return tools.system:GetGameTimeInSeconds((World.player()))
end

---------------------------------------------------------------- the roads you built
-- From the game's own list. It is compared with a real search once, like the other lists in world.lua.
function Game.roads()
    local list = {}
    Core.try(function()
        Core.list(Core.first("BP_DataManager_C").ListOfRoads, function(village)
            if village[ROADS.Ownership] == PLAYER_VILLAGE then
                for _, road in ipairs(Core.list(village[ROADS.List])) do
                    if Core.isValid(road) then list[#list + 1] = road end
                end
            end
            return true
        end)
    end)
    if trusted then return list end
    local real = {}
    for _, road in ipairs(Core.all("BP_MasterRoadSpline_C")) do
        if Core.try(function() return road.Ownership end) == PLAYER_VILLAGE then real[#real + 1] = road end
    end
    if #real > 0 then
        if trusted == nil then Core.log(string.format("ROADS the game's list has %.0f roads, a search finds %.0f", #list, #real)) end
        trusted = #real == #list
    end
    return real
end

-- Two ends of a piece, or nil while it is only being placed.
function Game.piece(road)
    return Core.try(function()
        if not Core.isValid(road) or not road.Constructed then return nil end
        return { from = copy(road.StartPoint), to = copy(road.EndPoint), road = road, name = Core.nameOf(road) }
    end)
end

-- Your buildings as rough circles, to know what stands in the way.
local SMALL = { Well = 150, Apiary = 150, MarketStall = 250 }
local LARGE = { Barn = 600, Cowshed = 550 }
function Game.buildings()
    local list = {}
    for _, building in ipairs(World.buildings()) do
        local place, name = World.place(building), World.buildingName(building)
        if place then list[#list + 1] = { X = place.X, Y = place.Y, radius = SMALL[name] or LARGE[name] or 450 } end
    end
    return list
end

---------------------------------------------------------------- areas and prices
local function pathOf(class)
    return Core.fullName(class):match("[^ ]+$") or ""
end

local function short(path)
    return (path:match("[^.]+$") or path):gsub("_C$", ""):gsub("^NavArea_", "")
end

-- Every kind of ground the walking map knows, with its normal price.
function Game.areas(npc)
    local list = {}
    Core.list(tools.ground:GetNavigationSystem(npc).MainNavData.SupportedAreas, function(area)
        local path = pathOf(area.AreaClass)
        local default = path ~= "" and StaticFindObject((path:gsub("%.([^.]+)$", ".Default__%1"))) or nil
        if Core.isValid(default) then list[#list + 1] = { path = path, cost = default.DefaultCost } end
        return true
    end)
    return list
end

-- Which area may mean "road"? One that costs as much as plain ground, and that no filter of the animals shuts out or makes dear.
-- Returns its path or nil, and a line for the log.
function Game.pickArea(areas)
    local avoided, parts = {}, {}
    for _, kind in ipairs(ANIMAL_FILTERS) do
        local name = "NavFilter_Animal" .. kind
        local filter = StaticFindObject("/Game/Blueprints/Animals/AI/Navigation/" .. name .. ".Default__" .. name .. "_C")
        if Core.isValid(filter) then
            Core.list(filter.Areas, function(entry)
                local path = pathOf(entry.AreaClass)
                local isShut, price = entry.bIsExcluded, entry.bOverrideTravelCost and entry.TravelCostOverride or 1
                if isShut or price > 2 then avoided[path] = true end
                parts[#parts + 1] = string.format("%s:%s=%s", kind, short(path), isShut and "shut" or string.format("%.1f", price))
                return true
            end)
        end
    end
    local text = #parts > 0 and table.concat(parts, " ") or "nothing"
    for _, name in ipairs(CANDIDATES) do
        local path = AREAS .. name .. "." .. name .. "_C"
        for _, area in ipairs(areas) do
            if area.path == path and area.cost == 1 and not avoided[path] then return path, short(path) .. " means road. Animals avoid: " .. text end
        end
    end
    return nil, "no free area. Animals avoid: " .. text
end

-- The way the engine finds from one place to another, with or without our prices. nil = none.
-- Makes a new object in the game every time, so only for a few checks.
function Game.path(npc, from, to, priced)
    local path = tools.ground:FindPathToLocationSynchronously(npc, from, to, npc, priced and tools.filter or nil)
    if not Core.isValid(path) or #path.PathPoints < 2 then return nil end
    return { points = Core.list(path.PathPoints, copy), length = path:GetPathLength(), cost = path:GetPathCost(), partial = path:IsPartial() }
end

-- Writes the prices into the engine's filter, has it used once, and wipes them again. Grass and everything else gets "dearer" times its
-- normal price, so only the road changes its rank. Returns nil when it worked, or what went wrong.
function Game.setPrices(areas, road, dearer, npc, from, to)
    local filter = StaticFindObject(FILTER_VALUES)
    if not Core.isValid(filter) or not Core.isValid(tools.filter) then return "the engine's filter was not found" end
    if #filter.Areas > 0 then return "somebody else uses the engine's filter" end
    local ran, problem = pcall(function()
        local wanted = {}
        for _, area in ipairs(areas) do
            if area.cost < DEAREST then wanted[#wanted + 1] = { path = area.path, cost = area.path == road and 1 or area.cost * dearer } end
        end
        local list = filter.Areas
        for i, area in ipairs(wanted) do
            list[i] = { AreaClass = StaticFindObject(area.path), TravelCostOverride = area.cost, EnteringCostOverride = 0, bIsExcluded = false, bOverrideTravelCost = true,
                bOverrideEnteringCost = false }
        end
        if #filter.Areas ~= #wanted then return string.format("wrote %.0f prices, the filter has %.0f", #wanted, #filter.Areas) end
        for i, area in ipairs(wanted) do
            local entry = filter.Areas[i]
            if pathOf(entry.AreaClass) ~= area.path or math.abs(entry.TravelCostOverride - area.cost) > 0.01 or not entry.bOverrideTravelCost or entry.bIsExcluded then
                return "the price of " .. short(area.path) .. " came back different"
            end
        end
        Game.path(npc, from, to, true)
        return nil
    end)
    filter.Areas:Empty()
    if #filter.Areas > 0 then return "the prices could not be wiped" end
    return problem -- an error text, what went wrong, or nil
end

---------------------------------------------------------------- boxes on the roads
-- Boxes of ours that are still there from before Ctrl+R. The road's own boxes are no obstacles for the walking map.
function Game.removeOldBoxes(road)
    local found = false
    for _, part in ipairs(road:K2_GetComponentsByClass(tools.box) or {}) do
        local box = Core.isValid(part) and part or part:get()
        if Core.isValid(box) and box.bDynamicObstacle and pathOf(box.AreaClass):find(AREAS, 1, true) then
            box:K2_DestroyComponent(road)
            found = true
        end
    end
    return found
end

-- Puts a box on a piece of road. It is only finished when everything is set, so the walking map sees it once and complete.
function Game.mark(piece, area)
    local road, from, to = piece.road, piece.from, piece.to
    local x, y, z = to.X - from.X, to.Y - from.Y, to.Z - from.Z
    local turn = math.atan(y, x) / 2
    local middle = { X = from.X + x / 2, Y = from.Y + y / 2, Z = from.Z + z / 2 }
    local where = { Rotation = { X = 0, Y = 0, Z = math.sin(turn), W = math.cos(turn) }, Translation = middle, Scale3D = { X = 1, Y = 1, Z = 1 } }
    -- true, true = it stays where it is put, and it is not finished yet
    local box = road:AddComponentByClass(tools.box, true, where, true)
    if not Core.isValid(box) then return nil, "no box was made" end
    box:SetCollisionEnabled(0)
    box:SetBoxExtent({ X = math.sqrt(x * x + y * y) / 2 + LONGER, Y = WIDE, Z = math.abs(z) / 2 + HIGH }, false)
    box.AreaClass = StaticFindObject(area)
    box.bDynamicObstacle = true
    box.bCanEverAffectNavigation = true
    if pathOf(box.AreaClass) ~= area or not box.bDynamicObstacle then
        box:K2_DestroyComponent(road)
        return nil, "the box did not become a road"
    end
    road:FinishAddComponent(box, true, where)
    if World.metres(copy(box:K2_GetComponentLocation()), middle) > 0.5 then
        box:K2_DestroyComponent(road)
        return nil, "the box is in the wrong place"
    end
    return box
end

function Game.unmark(road, box)
    if Core.isValid(road) and Core.isValid(box) then box:K2_DestroyComponent(road) end
end

-- Is the walking map being built somewhere right now?
function Game.isBuilding()
    return tools.ground:IsNavigationBeingBuilt((World.player())) == true
end

---------------------------------------------------------------- villagers
local function board(person, name, call)
    keys[name] = keys[name] or FName(name)
    return person.board[call](person.board, keys[name])
end

-- The cheap look, done for everybody again and again. Somebody the game has put away has no routine, or gets a new one later, so what we
-- remember is checked every time: asking an object that is gone can crash the game.
function Game.isGoing(person)
    if not Core.isValid(person.board) then
        local controller = person.npc.Controller
        local found = Core.isValid(controller) and controller.Blackboard
        person.board = Core.isValid(found) and found or nil
        if not person.board then return false end
    end
    return board(person, "ResourceState", "GetValueAsEnum") == GOING
end

-- Where they want to go, or nil. An empty place is a huge number.
function Game.goal(person)
    local v = board(person, "TargetLocation", "GetValueAsVector")
    return v and math.abs(v.X) < 10000000 and copy(v) or nil
end

-- Guests and quest people have another routine, they keep their own way.
function Game.isNormal(npc)
    return Core.try(function() return npc.BehaviorTreeName:ToString() == "NPC" end) == true
end

function Game.name(npc)
    return Core.try(function() return npc.BP_CharacterStatsComponent.Name:ToString() end) or "?"
end

function Game.hasFilter(npc)
    return Core.isValid(npc.Controller) and pathOf(npc.Controller.DefaultNavigationFilterClass) == FILTER
end

-- Returns true when it worked. Somebody who already has another filter keeps it.
function Game.giveFilter(npc)
    if Game.hasFilter(npc) then return true end
    if not Core.isValid(npc.Controller) or Core.isValid(npc.Controller.DefaultNavigationFilterClass) then return false end
    npc.Controller.DefaultNavigationFilterClass = tools.filter
    return Game.hasFilter(npc)
end

-- UE4SS ignores nil for a class, so "none" is copied from the engine's untouched controller.
function Game.takeFilter(npc)
    if not Game.hasFilter(npc) then return true end
    npc.Controller.DefaultNavigationFilterClass = tools.blank.DefaultNavigationFilterClass
    return not Core.isValid(npc.Controller.DefaultNavigationFilterClass)
end

-- Did the game search the way somebody is walking right now with our prices? true, false, or nil when it can't be told.
function Game.usesPrices(npc)
    local path = Core.isValid(npc.Controller) and tools.ai:GetCurrentPath(npc.Controller)
    if not Core.isValid(path) or #path.PathPoints < 2 then return nil end
    local points, cost = Core.list(path.PathPoints, copy), path:GetPathCost()
    local plain, priced = Game.path(npc, points[1], points[#points], false), Game.path(npc, points[1], points[#points], true)
    if not plain or not priced or cost <= 0 or math.abs(priced.cost - plain.cost) < 0.1 * plain.cost then return nil end
    return math.abs(cost - priced.cost) < math.abs(cost - plain.cost)
end

return Game
