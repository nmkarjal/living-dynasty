-- The market stall as a place to be: where a merchant from elsewhere and where customers stand, and standing there like a person: looking
-- around, turning to you when you come close, a rest move now and then, goods on the ground next to them.
local Core = require("core")
local World = require("world")
local Actors = require("actors")
local Plan = require("travel_plan")
local Travel = require("travel")

local Market = {}

local PLAYER_VILLAGE = 0
local AT_WORK = 4 -- metres from the middle: then the stallholder is behind the counter
local UNDER_THE_ROOF, DEEP, REACH, STEP, SLOPE = 150, 300, 35, 120, 35 -- cm, for measuring the ground next to a stall
local CHEST, ELBOW = 110, 45 -- cm: is there room to stand?
local OLD_DISTANCE = 4.5 -- metres from the middle, when nothing better is known
local PER_TICK = 11 -- degrees. Turns without a jerk
local CLOSE = 6 -- metres: they look at you
local LOOKS, REST_FIRST, REST = { 6, 15 }, { 12, 25 }, { 30, 60 } -- seconds between two of them
-- Moves the game's own stallholders make when they stand there (seen in our log of 2026-12-19). The female one is likely.
local MOVES = {
    Male = { "/Game/GFX/Characters/Male/Mature/Animations/Idles/NPC/Actions/AM_Idle_Rest1_NPC.AM_Idle_Rest1_NPC",
        "/Game/GFX/Characters/Male/Mature/Animations/Idles/NPC/Actions/AM_Idle_Rest3_NPC.AM_Idle_Rest3_NPC" },
    Female = { "/Game/GFX/Characters/Female/Mature/Animations/Idles/NPC/Actions/AM_Idle_Rest2_NPC.AM_Idle_Rest2_NPC" },
}
-- Only models that actors.lua knows too: it takes them away after Ctrl+R.
local BASKET = "/Game/GFX/Assets/Other/WickerBasket/S_WickerBasket_A.S_WickerBasket_A"
local GOODS = { wood = "/Game/GFX/Assets/Other/Planks/S_Planks_3pcs.S_Planks_3pcs", cloth = "/Game/GFX/Assets/Resources/LinenFabric/S_LinenFabric.S_LinenFabric" }
local HEAP = { { 75, 10, 55, 20 }, { 85, -50, 45, 70 } } -- cm to the outside, cm to the front, size in cm, turned by degrees

---------------------------------------------------------------- the stall
local function yawOf(rotation) -- of a quaternion
    return math.deg(math.atan(2 * (rotation.W * rotation.Z + rotation.X * rotation.Y), 1 - 2 * (rotation.Y * rotation.Y + rotation.Z * rotation.Z)))
end

local function readSlots(stall)
    local yaws, words = {}, {}
    for index = 0, math.min(#stall.WorkSlots, 8) - 1 do
        Core.try(function()
            local found, slot, first = {}, {}, {}
            stall:GetWorkSlotWorldTransforms(index, found, slot, first)
            if not slot.Rotation then return end
            local yaw = yawOf(slot.Rotation)
            yaws[#yaws + 1] = yaw
            words[#words + 1] = string.format("%.0f (%.0f %.0f %.0f) %.0f degrees", index, slot.Translation.X, slot.Translation.Y, slot.Translation.Z, yaw)
        end, "read a place of the stall")
    end
    return yaws, words
end

local function readHolder(stall, middle)
    for _, npc in ipairs(Core.list(stall.People)) do
        local here = Core.isValid(npc) and World.place(npc)
        if here and World.metres({ X = here.X, Y = here.Y, Z = middle.Z }, middle) < AT_WORK then return npc:K2_GetActorRotation().Yaw end
    end
    return nil
end

local shown = {}

-- { middle, front, depth, width } or nil. The whole reading goes to the log once per stall, so a wrong side can be put right.
function Market.read(stall)
    return Core.try(function()
        local base, box = World.place(stall), stall.InteriorVolume
        local size, spot, yaw = box:GetScaledBoxExtent(), box:K2_GetComponentLocation(), box:K2_GetComponentRotation().Yaw
        local middle, door = { X = spot.X, Y = spot.Y, Z = base.Z }, {}
        stall:GetTeleportPointLocation(door)
        local slots, words = readSlots(stall)
        local holder = readHolder(stall, middle)
        local front, clue, side = Plan.front({ middle = middle, yaw = yaw, holder = holder, slots = slots, door = door.X and door or nil })
        local id = World.buildingId(stall)
        if not shown[id .. clue] then
            shown[id .. clue] = true
            Core.log(string.format("MARKET stall at (%.0f %.0f %.0f): box %.0f x %.0f, %.0f degrees | places %s | stallholder looks %s | door (%s %s) | customers stand at %s degrees, because of %s",
                base.X, base.Y, base.Z, size.X * 2, size.Y * 2, yaw, #words > 0 and table.concat(words, ", ") or "none", holder and string.format("%.0f", holder) or "?",
                tostring(door.X), tostring(door.Y), front and string.format("%.0f", front) or "?", clue))
        end
        if not front then return nil end
        local isTurned = side % 2 == 1
        return { middle = middle, front = front, depth = isTurned and size.Y or size.X, width = isTurned and size.X or size.Y }
    end, "read the stall")
end

-- Nothing at the height of the chest, so nobody stands in a post or a counter.
local function hasRoom(spot)
    local system, pawn, none = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"), World.player(), { R = 0, G = 0, B = 0, A = 0 }
    for _, side in ipairs({ { ELBOW, 0 }, { 0, ELBOW } }) do
        local hit, z = {}, spot.Z + CHEST
        local isHit = system:LineTraceSingle(pawn, { X = spot.X - side[1], Y = spot.Y - side[2], Z = z }, { X = spot.X + side[1], Y = spot.Y + side[2], Z = z }, 0, false, { pawn }, 0, hit, true,
            none, none, 0)
        if isHit then return false end
    end
    return true
end

local function stands(spot)
    local height = Travel.ground(spot, UNDER_THE_ROOF, DEEP, REACH, STEP, SLOPE)
    if not height then return nil end
    spot.Z = height
    return hasRoom(spot) and spot or nil
end

-- A place for a merchant: { X, Y, Z, yaw, outside }. goal = the stall or fire, from = where they come from.
function Market.merchantPlace(building, goal, from, metres)
    local stall = building and Market.read(building)
    for number, spot in ipairs(stall and Plan.merchantSpots(stall) or {}) do
        if stands(spot) then
            Core.log(string.format("MARKET the merchant stands at place %.0f of 4, %.1f m from the middle of the stall", number, World.metres(spot, stall.middle)))
            return spot
        end
    end
    if building then Core.log("MARKET no free place next to the stall was found, so they stand in front of it") end
    local yaw = Plan.yaw(goal, from)
    local spot = Plan.ahead(goal, yaw, (metres or OLD_DISTANCE) * 100)
    spot.yaw, spot.outside = yaw, yaw + 90
    return spot
end

-- Places for customers, best first: at least one.
function Market.customerPlaces(building, goal, from, metres)
    local stall, list = building and Market.read(building), {}
    for _, spot in ipairs(stall and Plan.customerSpots(stall) or {}) do
        if stands(spot) then list[#list + 1] = spot end
    end
    if #list == 0 then
        local yaw = Plan.yaw(goal, from)
        list[1] = Plan.ahead(goal, yaw, (metres or OLD_DISTANCE) * 100)
        list[1].yaw = Plan.turn(0, yaw + 180)
    end
    return list
end

-- Where the village meets strangers: place, "market" or "fire", and the stall. nil = nowhere. A stall where somebody works comes first.
function Market.meetingPlace()
    local first, stall
    for _, building in ipairs(World.buildings()) do
        if Core.isValid(building) then
            first = first or World.place(building)
            if World.buildingName(building) == "MarketStall" and building.BuildingConstructed ~= false and (not stall or World.workers(stall) == 0 and World.workers(building) > 0) then
                stall = building
            end
        end
    end
    if stall then return World.place(stall), "market", stall end
    if not first then return nil end
    local best, bestMetres = nil, 150
    for _, fire in ipairs(Core.all("BP_FurnitureWorkbench_SimpleCampfire_C")) do
        local place = fire.Ownership == PLAYER_VILLAGE and World.place(fire)
        if place and World.metres(place, first) < bestMetres then best, bestMetres = place, World.metres(place, first) end
    end
    return best, "fire"
end

---------------------------------------------------------------- standing like a person
local function between(range)
    return range[1] + math.random() * (range[2] - range[1])
end

-- body = from actors.lua, yaw = the way they normally look. Returns what live and turn need.
function Market.stand(body, yaw)
    return { body = body, yaw = yaw, wanted = yaw, look = between(LOOKS), rest = between(REST_FIRST), parts = {} }
end

local function isMoving(body)
    return Core.isValid(body.npc:GetCurrentMontage())
end

-- Some degrees per call, so call it on every tick. The controller has to look there too, or the game turns them back.
function Market.turn(stander)
    local body = stander.body
    if not Actors.isUsable(body) or isMoving(body) then return end
    local here, now = World.place(body.npc), body.npc:K2_GetActorRotation().Yaw
    if stander.focus ~= stander.wanted then
        stander.focus = stander.wanted
        local point = Plan.ahead(here, stander.wanted, 400)
        body.facing = point -- Actors.walk takes the focus away again when it sees this
        Core.try(function() body.ai:K2_SetFocalPoint(point) end, "look at something")
    end
    local difference = Plan.turn(now, stander.wanted)
    if math.abs(difference) < 2 then return end
    body.npc:K2_SetActorRotation({ Pitch = 0, Yaw = now + math.max(-PER_TICK, math.min(PER_TICK, difference)), Roll = 0 }, false)
end

-- Once a second. mayRest = false while a rest move would look wrong.
function Market.live(stander, mayRest)
    local body = stander.body
    if isMoving(body) then return end
    local here, you = World.place(body.npc), World.place((World.player()))
    stander.look, stander.rest = stander.look - 1, stander.rest - 1
    if you and World.metres(here, you) < CLOSE then
        local yaw = Plan.yaw(here, you)
        if math.abs(Plan.turn(stander.wanted, yaw)) > 12 then stander.wanted = yaw end
        stander.look = math.min(stander.look, 3)
        return
    end
    if stander.look <= 0 then
        stander.look = between(LOOKS)
        stander.wanted = Plan.turn(0, stander.yaw + (math.random() < 0.4 and 0 or math.random() * 80 - 40))
    end
    if mayRest and stander.rest <= 0 then
        stander.rest = between(REST)
        local moves = MOVES[body.sex]
        local move = Actors.asset(moves[math.floor(math.random() * #moves) + 1])
        if move then
            stander.move = Core.nameOf(move)
            body.npc:PlayAnimMontage(move, 1.0, FName("None"))
        end
    end
end

-- Before they walk or talk: no move may go on.
function Market.stopMove(stander)
    if not stander or not Actors.isUsable(stander.body) then return end
    local move = stander.body.npc:GetCurrentMontage()
    if Core.isValid(move) and Core.nameOf(move) == stander.move then stander.body.npc:StopAnimMontage(move) end
end

---------------------------------------------------------------- goods on the ground
-- They belong to the merchant but hang on nothing, so they stay where they are when he turns.
local function putDown(stander, path, spot, size, yaw)
    local npc, mesh = stander.body.npc, Actors.asset(path)
    if not mesh then return end
    local height = Travel.ground(spot, 60, 150, 12, 60, 25)
    if not height then return end
    local box = mesh:GetBoundingBox()
    local scale = math.min(1, size / math.max(box.Max.X - box.Min.X, box.Max.Y - box.Min.Y, box.Max.Z - box.Min.Z))
    local half = yaw * 0.0087266462599716
    local where = { Rotation = { X = 0, Y = 0, Z = math.sin(half), W = math.cos(half) }, Translation = { X = spot.X, Y = spot.Y, Z = height - box.Min.Z * scale }, Scale3D = { X = scale, Y = scale, Z = scale } }
    local part = npc:AddComponentByClass(StaticFindObject("/Script/Engine.StaticMeshComponent"), true, where, false)
    stander.parts[#stander.parts + 1] = part
    part:SetMobility(2)
    part:SetCollisionEnabled(0)
    part:SetStaticMesh(mesh)
    part:K2_SetWorldTransform(where, false, {}, true)
    local there = part:K2_GetComponentLocation()
    stander.off = math.max(stander.off or 0, World.metres({ X = there.X, Y = there.Y, Z = there.Z }, where.Translation))
end

-- kind = what their village is known for. outside = the side away from the counter. Returns how many things lie there.
function Market.unpack(stander, kind, outside)
    Core.try(function()
        local here = World.place(stander.body.npc)
        here.Z = here.Z - 95
        for number, heap in ipairs(HEAP) do
            local spot = Plan.ahead(Plan.ahead(here, outside, heap[1]), stander.yaw, heap[2])
            putDown(stander, number == 1 and GOODS[kind] or BASKET, spot, GOODS[kind] and number == 1 and 110 or heap[3], stander.yaw + heap[4])
        end
    end, "put goods on the ground")
    return #stander.parts
end

function Market.pack(stander)
    for _, part in ipairs(stander and stander.parts or {}) do
        Core.try(function()
            if Core.isValid(part) then part:K2_DestroyComponent(stander.body.npc) end
        end, "take goods from the ground")
    end
    if stander then stander.parts = {} end
end

return Market
