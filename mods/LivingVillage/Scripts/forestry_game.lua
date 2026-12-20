-- Game access for forestry: finding trees, felling them, bringing them back, planting young ones, and the woodcutter's tool.
--
-- Proven in the game (LivingVillageLab, 2026-12-19): the tree search, felling with ReplaceFoliageInstanceToAdditionalStage, planting with
-- SpawnInstanceFurniture, and changing its stage. Everything marked "guess" below is checked after the call and has a way out.
--
-- The map's trees are instances: one component per kind, and a number per tree. A felled tree is only moved far down, its stump is
-- the instance with the same number in a second component.
local Core = require("core")
local World = require("world")
local Actors = require("actors")
local Plan = require("forestry_plan")
local Sites = require("sites")
local N = require("names")

local Game = {}

local DOWN = -500000 -- felled trees are moved to about -999000
local PLAYER_VILLAGE = 0
local SEEDLING, GROWN = 1, 2
local EYE, REACH = 150, 95 -- cm above the feet for measuring the ground, cm between a tree and whoever works on it
local HAMMER = "/Game/Blueprints/HoldableItems/Melee/BP_HoldableItem_WoodenBuildingHammer.BP_HoldableItem_WoodenBuildingHammer_C"
local TOOLS = { axe = { "CopperAxe", "StoneAxe", "IronAxe" }, shovel = { "Shovel", "CopperShovel" } }
local NO_TURN = { X = 0, Y = 0, Z = 0, W = 1 }
-- Metres to keep for felling and planting, and for a felled tree that wants to come back. Houses and neighbours get more room.
local KEEP = { building = { 10, 14 }, home = { 20, 18 }, yours = { 35, 20 }, neighbour = { 60, 60 }, field = { nil, 5, 1 }, road = { nil, 4, 3 } }
local NO_ROOM = 250 -- cm around the walls of a building where no tree comes back


local components = {} -- [kind] = { tree = component, stump = component }

local function copy(v)
    return { X = v.X, Y = v.Y, Z = v.Z }
end

---------------------------------------------------------------- trees
-- One search for all kinds. The component that belongs to the far background is left out.
function Game.findForest()
    components = {}
    local wanted, found = {}, 0
    for kind, names in ipairs(Plan.KINDS) do
        components[kind] = {}
        wanted[names.tree], wanted[names.stump] = { kind, "tree" }, { kind, "stump" }
    end
    for _, component in ipairs(Core.all("BP_MasterFoliage_C")) do
        local match = wanted[Core.className(component)]
        local path = match and Core.fullName(component) or ""
        if path:find("PersistentLevel", 1, true) and not path:find("Background", 1, true) then
            components[match[1]][match[2]] = component
            found = found + 1
        end
    end
    Core.log(string.format("forest: %d of %d kinds of trees and stumps found", found, 2 * #Plan.KINDS))
    return found > 0
end

local function part(kind, what)
    local component = components[kind] and components[kind][what]
    return Core.isValid(component) and component or nil
end

-- Where an instance stands now, or nil when it is moved away.
local function standing(component, index)
    if not component then return nil end
    local out = {}
    component:GetInstanceTransform(index, out, true)
    local v = out.Translation
    return v and v.Z > DOWN and copy(v) or nil
end

function Game.treeAt(kind, index)
    return standing(part(kind, "tree"), index)
end

function Game.stumpAt(kind, index)
    return standing(part(kind, "stump"), index)
end

-- The numbers of all trees of one kind around a place.
function Game.indexes(kind, place, radius)
    local component, list = part(kind, "tree"), {}
    if not component then return list end
    for _, wrapped in pairs(component:GetInstancesOverlappingSphere(place, radius * 100, true)) do
        list[#list + 1] = type(wrapped) == "number" and wrapped or wrapped:get()
    end
    return list
end

-- Quest places and other villages are protected by the game itself.
function Game.isRestricted(kind, place)
    local out = {}
    part(kind, "tree"):IsInRestrictedArea(place, out)
    return out.bLocked == true
end

---------------------------------------------------------------- felling and growing back
-- The same call as the player's axe: the tree falls away from the cutter, a stump stays, and the game counts the seasons.
function Game.fell(tree, npc, seasons)
    local component = part(tree.kind, "tree")
    Core.first("BP_LandscapeManager_C"):ReplaceFoliageInstanceToAdditionalStage(component, tree.index, component.ID_Replace,
        component.StageClass, npc, seasons)
    return Game.treeAt(tree.kind, tree.index) == nil
end

-- Nobody sees it, so no falling trunk is needed: tree away, stump there. Likely, not proven. If it fails, the proven way is used.
function Game.fellQuietly(tree, npc, seasons)
    local component = part(tree.kind, "tree")
    Core.try(function()
        Core.first("BP_LandscapeManager_C"):ReplaceFoliageInstanceToEmptyInstance(component, tree.index, component.ID_Replace, seasons, {})
    end, "fell quietly")
    if Game.treeAt(tree.kind, tree.index) == nil then return true end
    if not Game.fell(tree, npc, seasons) then return false end
    Game.removeTrunk(Game.findTrunk(tree, 5))
    return true
end

-- The trunk lies there as an extra object. The game would keep it for ever, also in the save.
function Game.findTrunk(tree, radius)
    local best, bestDistance = nil, radius
    for _, trunk in ipairs(Core.all("BP_MasterSpawnedFoliage_C")) do
        local place = World.place(trunk)
        local distance = place and Plan.distance(place, tree.place) or radius
        if distance < bestDistance and Core.className(trunk):find(Plan.KINDS[tree.kind].species, 1, true) then best, bestDistance = trunk, distance end
    end
    return best
end

-- Guess: switching off the crown's collider keeps the falling tree from hurting anybody, and Save = false keeps it out of the save.
function Game.calm(trunk)
    Core.try(function()
        trunk.Save = false
        trunk.CrownCollider:SetCollisionEnabled(0)
    end, "trunk")
end

function Game.removeTrunk(trunk)
    if Core.isValid(trunk) then trunk:K2_DestroyActor() end
end

-- Stumps only lie around, so they are moved out of sight. It only changes the picture: the game still knows about the tree, and
-- without the mod the stump is there again after loading. Returns true when no stump is to be seen.
function Game.hideStump(kind, index)
    local component = part(kind, "stump")
    if not component then return true end
    local out = {}
    component:GetInstanceTransform(index, out, true)
    local v = out.Translation
    if not v or v.Z <= DOWN then return true end
    Core.try(function()
        component:UpdateInstanceTransform(index, { Rotation = NO_TURN, Translation = { X = v.X, Y = v.Y, Z = DOWN * 2 }, Scale3D = { X = 1, Y = 1, Z = 1 } },
            true, true, true)
    end, "hide stump")
    return Game.stumpAt(kind, index) == nil
end

---------------------------------------------------------------- is there still room for a tree?
local footprints = {} -- by building: the corners of its walls, read once as long as it stays where it is

local function footprint(building, place)
    local id = World.buildingId(building)
    local known = footprints[id]
    if known and Plan.distance(known.place, place) < 0.5 then return known end
    local low, high = { X = place.X - 300, Y = place.Y - 300 }, { X = place.X + 300, Y = place.Y + 300 }
    Core.try(function()
        for _, piece in ipairs(Sites.parts(building)) do
            local at = Sites.middle(piece.actor)
            -- A part without a position would make the house as big as the map.
            if Plan.distance(at, place) < 40 then
                low.X, low.Y = math.min(low.X, at.X), math.min(low.Y, at.Y)
                high.X, high.Y = math.max(high.X, at.X), math.max(high.Y, at.Y)
            end
        end
    end, "walls of a building")
    footprints[id] = { place = place, low = low, high = high }
    return footprints[id]
end

-- The building that stands where a tree was, or nil.
function Game.buildingAt(spot)
    for _, building in ipairs(World.buildings()) do
        local place = World.place(building)
        if place and Plan.distance(place, spot) < 40 then
            local walls = footprint(building, place)
            if spot.X > walls.low.X - NO_ROOM and spot.X < walls.high.X + NO_ROOM and spot.Y > walls.low.Y - NO_ROOM and spot.Y < walls.high.Y + NO_ROOM then
                return World.buildingName(building)
            end
        end
    end
    return nil
end

-- The game's own question before something grows: is anything in the way, furniture and fences too? nil = it could not be asked.
-- Which of the game's channels it wants is a guess, so forestry.lua compares the answer with the one right after felling.
function Game.isBlocked(kind, spot)
    return Core.try(function()
        local out = {}
        Core.first("BP_LandscapeManager_C"):CheckFoliageForAvailableSpace(part(kind, "tree").ID, { Rotation = NO_TURN, Translation = spot, Scale3D = { X = 1, Y = 1, Z = 1 } },
            0, true, {}, out)
        return out.ObstacleDetected
    end, "ask for room")
end

-- MoveFoliageInstance: true takes something away, false puts it back. Seen in the game on 2026-12-20, and saves agree: a felled tree
-- has tree = 1 and stump = 0, a dug out one has 1 for both, for ever, with -1 seasons.
local AWAY, BACK = true, false

-- Somebody built here: the tree never comes back. forestry.lua looks again every day.
function Game.removeForever(kind, index)
    local tree = part(kind, "tree")
    Core.try(function() Core.first("BP_LandscapeManager_C"):MoveFoliageInstance(tree, index, AWAY, -1, true, false, {}) end, "remove a tree")
    local stump = part(kind, "stump")
    if stump then
        Core.try(function() Core.first("BP_LandscapeManager_C"):MoveFoliageInstance(stump, index, AWAY, -1, true, false, {}) end, "remove a stump")
    end
    return Game.treeAt(kind, index) == nil
end

-- Brings a tree back before the game's own countdown ends.
-- Returns whether the tree stands again. If not, the countdown of the game still brings it back.
function Game.growBack(kind, index)
    local manager, tree, stump = Core.first("BP_LandscapeManager_C"), part(kind, "tree"), part(kind, "stump")
    manager:MoveFoliageInstance(tree, index, BACK, tree.NumberOfSeasonsToReset, false, false, {})
    if not Game.treeAt(kind, index) then return false end
    -- Also when we have hidden the stump: the game has to know that it is gone.
    Core.try(function() manager:MoveFoliageInstance(stump, index, AWAY, stump.NumberOfSeasonsToReset, false, false, {}) end, "stump")
    Core.log(string.format("GROWN BACK %s #%.0f, stump gone=%s", Plan.KINDS[kind].tree, index, tostring(Game.hideStump(kind, index))))
    return true
end

---------------------------------------------------------------- what is around: buildings, fields, roads. One search each.
local function circle(place, keep)
    return { place = place, fell = keep[1], plant = keep[2] }
end

function Game.buildingZones()
    local zones, yours = {}, Core.try(function() return World.player().BP_RelationsComponent.HouseReference.ID:ToString() end)
    for _, building in ipairs(Core.all("BP_MasterBuilding_C")) do
        local place = World.place(building)
        if place then
            local isOurs = Core.try(function() return building.Ownership end) == PLAYER_VILLAGE
            local keep = not isOurs and KEEP.neighbour or yours and World.buildingId(building) == yours and KEEP.yours
                or World.buildingName(building):find("^House") and KEEP.home or KEEP.building
            zones[#zones + 1] = circle(place, keep)
        end
    end
    return zones
end

function Game.fieldZones()
    local zones = {}
    for _, field in ipairs(Core.all("BP_MasterField_C")) do
        Core.try(function()
            local middle, size = {}, {}
            field:GetActorBounds(false, middle, size, false)
            zones[#zones + 1] = { low = { X = middle.X - size.X, Y = middle.Y - size.Y }, high = { X = middle.X + size.X, Y = middle.Y + size.Y },
                fell = KEEP.field[1], plant = KEEP.field[2], back = KEEP.field[3] }
        end, "field")
    end
    return zones
end

-- The roads you built. Their two ends should be places on the map (that is how they are saved); if not, they are meant from the road itself.
function Game.roadZones()
    local zones = {}
    for _, road in ipairs(Core.all("BP_MasterRoadSpline_C")) do
        Core.try(function()
            local from, to, here = copy(road.StartPoint), copy(road.EndPoint), World.place(road)
            if Plan.distance(from, here) > 500 then
                from, to = { X = from.X + here.X, Y = from.Y + here.Y }, { X = to.X + here.X, Y = to.Y + here.Y }
            end
            zones[#zones + 1] = { from = from, to = to, fell = KEEP.road[1], plant = KEEP.road[2], back = KEEP.road[3] }
        end, "road")
    end
    return zones
end

-- The old roads of the map are curves, so the game measures the distance. Only asked for a place that passed everything else.
local oldRoads
function Game.isOnOldRoad(place)
    if not oldRoads then oldRoads = Core.try(function() return Core.list(Core.first("BP_RoadManager_C").Roads) end) or {} end
    for _, road in ipairs(oldRoads) do
        local closest = Core.isValid(road) and Core.try(function()
            return copy(road.RoadSplineComponent:FindLocationClosestToWorldLocation(place, 1))
        end)
        if closest and Plan.distance(closest, place) < 5 then return true end
    end
    return false
end

---------------------------------------------------------------- planted trees
-- Everything anybody planted: { actor, place }. Only used to keep distance and to find our own again.
function Game.plantedTrees()
    local list = {}
    for _, actor in ipairs(Core.all("BP_MasterInstancedFurniture_C")) do
        local place = World.place(actor)
        if place then list[#list + 1] = { actor = actor, place = place } end
    end
    return list
end

-- The ground under a place next to somebody. Measured, and only believed when it is close to their feet.
function Game.ground(npc, place)
    local here = World.place(npc)
    local feet = here.Z - npc.CapsuleComponent:GetScaledCapsuleHalfHeight()
    local hit = {}
    Core.try(function()
        StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"):LineTraceSingle(npc, { X = place.X, Y = place.Y, Z = feet + EYE },
            { X = place.X, Y = place.Y, Z = feet - EYE }, 0, false, { npc }, 0, hit, true, { R = 0, G = 0, B = 0, A = 0 }, { R = 0, G = 0, B = 0, A = 0 }, 0)
    end, "measure ground")
    local z = hit.ImpactPoint and hit.ImpactPoint.Z
    local isGood = z and z ~= 0 and math.abs(z - feet) < 100
    Core.log(string.format("ground: feet %.0f, measured %s", feet, tostring(z)))
    return isGood and z or feet
end

-- Plants a seedling. The four calls after it are the ones that made it visible in our test.
function Game.plant(spot, seasons)
    local out = {}
    Core.first("BP_DataManager_C"):SpawnInstanceFurniture(spot.place, { Pitch = 0, Yaw = spot.turn, Roll = 0 }, FName(spot.seedling), PLAYER_VILLAGE, {},
        { condition = 100, seasonsTillGrowth = seasons, GrowthState = SEEDLING }, out)
    local tree = out.Furniture
    if not Core.isValid(tree) then return false end
    for _, name in ipairs({ "UpdateInstanceMeshOnGrownChange", "OnRep_InstanceState", "DisableGhost", "OnConstructed" }) do
        Core.try(function() tree[name](tree) end, "show seedling")
    end
    return true
end

-- Makes a seedling a full tree. Returns false when somebody changed it in the meantime.
function Game.grow(actor)
    if not Core.isValid(actor) or actor.instanceState.GrowthState ~= SEEDLING then return false end
    actor:UpdateInstanceState(100, 0, GROWN)
    actor:UpdateInstanceMeshOnGrownChange()
    return true
end

---------------------------------------------------------------- woodsheds and their people
-- stuck = the game itself says that no logs can be made: no axe, no room in the storage.
local function readLogs(building, season)
    local logs = { power = 0, progress = 0, stuck = false }
    local P = N.ST_Production_Progress
    Core.list(building.CurrentWorkersProduction, function(entry)
        local name = entry[P.RecipeSettings][N.ST_Production_Recipe.RecipeHandler].RowName:ToString()
        if name == "Log" then
            logs.power = Core.list(entry[P.PowerOfProduction])[season + 1] or 0
            logs.progress, logs.stuck = entry[P.Progress], entry[P.NoTool] == true or entry[P.Overflow] == true
        end
        return name
    end)
    return logs
end

-- How far the next log is, or nil when none can be made anyway. When this stands still while somebody is at a tree,
-- watching would cost you logs.
function Game.logProgress(building, season)
    local logs = Core.try(function() return readLogs(building, season) end)
    return logs and not logs.stuck and logs.progress or nil
end

local function readPerson(npc)
    return { npc = npc, id = npc.ID:ToString(), name = npc.BP_CharacterStatsComponent.Name:ToString(),
        start = npc.StartWorkingTime[N.ST_Hour.Hour], stop = npc.StopWorkingTime[N.ST_Hour.Hour] }
end

-- Woodsheds that make logs right now: building, id, place, people.
function Game.sheds(season)
    local list = {}
    for _, building in ipairs(World.buildings()) do
        if World.buildingName(building) == "Woodshed" then
            local logs = readLogs(building, season)
            if logs.power > 0 and not logs.stuck then
                local shed = { building = building, id = World.buildingId(building), place = World.place(building), people = {} }
                for _, npc in pairs(Core.list(building.People)) do
                    local person = Core.isValid(npc) and Core.try(function() return readPerson(npc) end, "woodcutter")
                    if person then shed.people[#shed.people + 1] = person end
                end
                if #shed.people > 0 then list[#list + 1] = shed end
            end
        end
    end
    return list
end

function Game.daysPerSeason()
    local days = Core.try(function() return Core.first("GS_GameState_C").DaysPerSeason end)
    return days and days > 0 and days or 3
end

-- The tree a woodcutter is chopping by the game's own plan, or nil: kind, index.
function Game.vanillaTree(npc)
    return Core.try(function()
        local target = npc.FoliageTarget
        local component, index = target[N.ST_FoliageTarget.FoliageType], target[N.ST_FoliageTarget.ID]
        if not Core.isValid(component) or not Core.isValid(npc:GetCurrentMontage()) then return nil end
        local class = Core.className(component)
        for kind, names in ipairs(Plan.KINDS) do
            if names.tree == class then return { kind = kind, index = index } end
        end
    end)
end

---------------------------------------------------------------- a borrowed woodcutter at work
local classes, moves = {}, {} -- paths, never the things themselves

-- The item table knows which object belongs into the hand. Without one, the hammer has to do.
local function toolClass(tool)
    local known = classes[tool] and Actors.asset(classes[tool])
    if known then return known end
    for _, item in ipairs(TOOLS[tool]) do
        local class = Core.try(function()
            local row = StaticFindObject("/Game/Blueprints/DataTables/DT_ListOfItems.DT_ListOfItems"):FindRow(item)
            return StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
                :LoadClassAsset_Blocking(row[N.ST_ItemDetails.ToolSettings][N.ST_ItemTool.HoldableClass])
        end, "tool " .. item)
        if Core.isValid(class) then
            Core.log(tool .. " is " .. Core.fullName(class))
            classes[tool] = Actors.pathOf(class)
            return class
        end
    end
    Core.log("no " .. tool .. " found, the hammer is used")
    classes[tool] = HAMMER
    return Actors.asset(HAMMER)
end

-- Every tool brings its own moves, for men and women: name -> kind -> list. All are logged. The best one sounds like the work
-- itself (the game has AM_Scythe_Cut_TP and AM_Digging_TP, the axe's names are not known), and is as long as possible.
local function rate(montage)
    local name, points = Core.nameOf(montage), montage.SequenceLength or 0
    for _, good in ipairs({ "Cut", "Chop", "Dig", "Tree", "Hammer" }) do
        if name:find(good, 1, true) then points = points + 100 end
    end
    return name:find("TakeOut", 1, true) and -1 or points, name
end

-- moves keeps paths, because the game clears animations from memory when nobody uses them.
local function findMove(body, tool)
    local key = tool .. body.sex
    local known = moves[key] and Actors.asset(moves[key])
    if known then return known end
    local held = body.npc.HeldItem
    if not Core.isValid(held) or Core.className(held):find("Hands", 1, true) then return nil end -- empty hands are an item too, with other moves
    local best, most, seen = nil, 0, {}
    Core.try(function()
        local byName = body.sex == "Female" and held.MontagesSettings_ByName_Female_TP or held.MontagesSettings_ByName_TP
        byName:ForEach(function(name, kinds)
            kinds:get()[N.ST_MontagesSettingsEnum.MontageSettings]:ForEach(function(_, list)
                list:get()[N.ST_MontagesSettingsArray.MontageSettings]:ForEach(function(_, entry)
                    local montage = entry:get()[N.ST_MontagesSettings.Montage]
                    if Core.isValid(montage) then
                        local points, called = rate(montage)
                        seen[#seen + 1] = string.format("%s=%s (%.1f)", name:get():ToString(), called, points)
                        if points > most then best, most = montage, points end
                    end
                end)
            end)
        end)
    end, "tool moves")
    Core.log("moves of " .. key .. ": " .. (#seen > 0 and table.concat(seen, ", ") or "none listed"))
    moves[key] = best and Actors.pathOf(best)
    return best
end

-- Actors.walk stops two metres before the goal. These are the last steps, right up to the tree.
function Game.stepUp(body, target)
    local here = World.place(body.npc)
    local distance = math.max(1, Plan.distance(here, target) * 100)
    if distance <= REACH + 25 then return true end
    local share = REACH / distance
    Core.try(function()
        body.ai:MoveToLocation({ X = target.X + (here.X - target.X) * share, Y = target.Y + (here.Y - target.Y) * share, Z = here.Z }, 10, true, true, false, false, nil, true)
    end, "last steps")
    return false
end

-- Keeps working with a tool on something. Call it about once a second. Actors.giveBack and Actors.stopHammering put the tool away.
function Game.work(body, tool, target)
    if body.brain:IsRunning() then body.brain:StopLogic("LivingVillage") end
    Core.try(function()
        if not body.hammering then
            body.hammering = true
            body.ai:StopMovement()
            Actors.face(body, target)
            -- The move first, when we know it already: with a tool in the hand and nothing playing they would stretch their arms out.
            local known = findMove(body, tool)
            if known then Actors.repeatMove(body, known) end
            local class = toolClass(tool)
            if class then
                body.npc:SpawnHeldItem_Server(class, { Rotation = NO_TURN, Translation = World.place(body.npc), Scale3D = { X = 1, Y = 1, Z = 1 } },
                    0, 100, 0, false, true)
            end
            return -- the tool needs a moment before it can be used
        end
        Actors.face(body, target)
        local move = Core.isValid(body.npc.HeldItem) and findMove(body, tool)
        if move then Actors.repeatMove(body, move) end
    end, "work with " .. tool)
end

function Game.forget()
    oldRoads, footprints = nil, {}
end

return Game
