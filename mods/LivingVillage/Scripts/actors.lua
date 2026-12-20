-- Borrowing a villager for a while: walk somewhere, carry something, hammer, and give them back to the game.
-- Every call is cheap and safe to repeat. If a villager can't do something, the work itself goes on anyway.
local Core = require("core")
local World = require("world")
local N = require("names")

local Actors = {}

local HAMMER = "/Game/Blueprints/HoldableItems/Melee/BP_HoldableItem_WoodenBuildingHammer.BP_HoldableItem_WoodenBuildingHammer_C"
local HAMMER_SWING = "/Game/GFX/Characters/%s/Mature/Animations/BuildingHammer/TP/AM_Building_Hammer_2_TP.AM_Building_Hammer_2_TP"
-- What people carry. Anything else is in a basket.
local BASKET = "/Game/GFX/Assets/Other/WickerBasket/S_WickerBasket_A.S_WickerBasket_A"
local MODELS = {
    Log = "/Game/GFX/Assets/Resources/Log/S_Log.S_Log", Rock = "/Game/GFX/Assets/Resources/Rock/S_Rock.S_Rock",
    Stick = "/Game/GFX/Assets/Resources/Stick/S_Stick.S_Stick", Straw = "/Game/GFX/Assets/Resources/Straw/S_Straw.S_Straw",
    Plank = "/Game/GFX/Assets/Other/Planks/S_Planks_3pcs.S_Planks_3pcs",
    LinenFabric = "/Game/GFX/Assets/Resources/LinenFabric/S_LinenFabric.S_LinenFabric",
}
local ARRIVED = 2 -- metres
local STUCK = 12 -- seconds without moving
local HOP = 2500 -- cm. The game only knows the ground about 30 m around a villager, so long walks go in pieces
local NO_TURN = { X = 0, Y = 0, Z = 0, W = 1 }

local TAKE_HAMMER = 300 -- milliseconds after the first swing has started

local swings = {} -- path of the hammer animation per sex, when it is not the usual one

-- Finds something from the game's files and loads it when needed. Gives up after one failed try.
local missing = {}
local function asset(path)
    local object = StaticFindObject(path)
    if Core.isValid(object) then return object end
    if missing[path] then return nil end
    -- Some versions want the full name, some only the part before the point.
    for _, name in ipairs({ path, path:match("^[^.]+") }) do
        Core.try(function() LoadAsset(name) end)
        object = StaticFindObject(path)
        if Core.isValid(object) then return object end
    end
    missing[path] = true
    Core.log("not found: " .. path)
    return nil
end

local function flag(object, call, name)
    return Core.try(function()
        local out = {}
        object[call](object, out)
        return out[name]
    end) == true
end

---------------------------------------------------------------- take and give back
-- Who is borrowed right now, by villager ID. Two modules never move the same person.
local borrowed = {}

local function idOf(npc)
    return Core.try(function() return npc.ID:ToString() end) or "?"
end

-- Somebody who sits stays where they are until they get up by themselves. We can't make them stand, so they would hammer sitting in the air
-- and never walk (seen by the author, 2026-12-20).
function Actors.isSitting(npc)
    return Core.try(function() return npc.Sitting end) == true
end

function Actors.canTake(npc)
    local holder = borrowed[idOf(npc)]
    if holder and not Actors.isUsable(holder) then borrowed[holder.id], holder = nil, nil end
    return not holder and Core.isValid(npc) and Core.try(function() return npc.Sleeping end) ~= true and not Actors.isSitting(npc)
        and not flag(npc, "GetIsInDialogue_BPI", "IsInDialogue")
end

-- How many people near you are borrowed, by all modules together. Those who rest far away don't count.
function Actors.count()
    local total = 0
    for _, body in pairs(borrowed) do
        if Actors.isUsable(body) and World.metersToPlayer(body.npc) < 150 then total = total + 1 end
    end
    return total
end

-- Stops the villager's own routine. Returns a body to pass to the other functions, or nil.
function Actors.take(npc, name)
    if borrowed[idOf(npc)] then return nil end
    return Core.try(function()
        local ai = npc.Controller
        local brain = ai.BrainComponent
        Core.log(string.format("take %s, held=%s, %.0f m from you", name, Core.className(npc.HeldItem), World.metersToPlayer(npc)))
        brain:StopLogic("LivingVillage")
        npc:AI_SetAnimationState(false, false, false, false, false)
        if Core.isValid(npc:GetCurrentMontage()) then npc:StopAnimMontage(npc:GetCurrentMontage()) end
        if Core.isValid(npc.HeldItem) then npc:DestroyHeldItem_Server() end
        local female = npc.MeshesRowName:ToString():find("Female") ~= nil
        local body = { npc = npc, id = idOf(npc), ai = ai, brain = brain, name = name, sex = female and "Female" or "Male", still = 0, load = {} }
        borrowed[body.id] = body
        return body
    end, "take villager")
end

function Actors.giveBack(body)
    if borrowed[body.id] == body then borrowed[body.id] = nil end
    if not Core.isValid(body.npc) then return end
    Actors.stopHammering(body)
    Actors.putDown(body)
    Core.try(function()
        body.ai:StopMovement()
        body.brain:RestartLogic()
    end, "give villager back")
    Core.log("gave back " .. body.name)
end

-- What we hung on somebody before a reload is still there, but nobody remembers it. Only our own models are removed.
local function takeLeftOvers(npc)
    local ours = {}
    for _, path in pairs(MODELS) do ours[path:match("[^.]+$")] = true end
    ours[BASKET:match("[^.]+$")] = true
    for _, part in ipairs(npc:K2_GetComponentsByClass(StaticFindObject("/Script/Engine.StaticMeshComponent")) or {}) do
        local object = Core.isValid(part) and part or part:get()
        local mesh = Core.isValid(object) and object.StaticMesh
        if Core.isValid(mesh) and ours[Core.nameOf(mesh)] then object:K2_DestroyComponent(npc) end
    end
end

-- After reloading the mod with Ctrl+R somebody may still be standing around without a routine.
function Actors.wakeUp(npc)
    Core.try(function() takeLeftOvers(npc) end, "take away what they carried")
    Core.try(function()
        local brain = npc.Controller.BrainComponent
        if not brain:IsRunning() then
            brain:RestartLogic()
            Core.log("woke up " .. npc.ID:ToString())
        end
    end, "wake up")
end

-- False when the body can't be used any more, for example because the save was loaded again.
function Actors.isUsable(body)
    return Core.isValid(body.npc) and Core.isValid(body.ai) and Core.isValid(body.brain)
end

-- The player is talking to them. Everything waits then.
function Actors.isBusy(body)
    return flag(body.npc, "GetIsInDialogue_BPI", "IsInDialogue")
end

---------------------------------------------------------------- walking
-- The closest point on walkable ground, or nil.
local function onGround(npc, point)
    local found = {}
    local ok = Core.try(function()
        return StaticFindObject("/Script/NavigationSystem.Default__NavigationSystemV1")
            :K2_ProjectPointToNavigation(npc, point, found, nil, nil, { X = 300, Y = 300, Z = 1500 })
    end, "ground")
    return ok and { X = found.X, Y = found.Y, Z = found.Z } or nil
end

local function nextHop(body, here, goal)
    local x, y = goal.X - here.X, goal.Y - here.Y
    local distance = math.max(1, math.sqrt(x * x + y * y))
    -- Not moving? Then try to get around whatever is in the way, first on one side, then on the other.
    local turn = body.still >= 3 and (body.still % 4 < 2 and 1.0 or -1.0) or 0
    local cos, sin = math.cos(turn), math.sin(turn)
    for _, share in ipairs({ 1, 0.6, 0.3 }) do
        local step = math.min(distance, turn == 0 and HOP or 800) * share / distance
        local point = onGround(body.npc, { X = here.X + (x * cos - y * sin) * step, Y = here.Y + (x * sin + y * cos) * step,
            Z = here.Z + (goal.Z - here.Z) * step })
        if point then return point end
    end
    return nil
end

-- Keeps walking towards a place. Call it about once a second. Returns true once there. body.blocked = they can't get on.
function Actors.walk(body, goal)
    local here = World.place(body.npc)
    if not here then return true end
    if body.brain:IsRunning() then body.brain:StopLogic("LivingVillage") end
    local flat = { X = goal.X, Y = goal.Y, Z = here.Z }
    if World.metres(here, flat) <= ARRIVED then
        body.ai:StopMovement()
        body.hop, body.last, body.still, body.blocked = nil, nil, 0, false
        return true
    end
    local moved = body.last and World.metres(here, body.last) or 1
    body.last = here
    body.still = moved < 0.4 and body.still + 1 or 0
    body.blocked = body.still >= STUCK
    if not body.hop or body.still >= 2 or World.metres(here, body.hop) < 4 then
        local hop = nextHop(body, here, goal)
        if hop then
            body.ai:MoveToLocation(hop, 60, true, true, false, false, nil, true)
            body.hop = hop
        end
    end
    return false
end

-- For when the way is blocked: puts the villager at the goal.
function Actors.jump(body, goal)
    local point = onGround(body.npc, goal) or goal
    Core.log(string.format("%s got stuck %.0f m away and was moved", body.name, World.metres(World.place(body.npc), goal)))
    Core.try(function()
        body.npc:K2_TeleportTo({ X = point.X, Y = point.Y, Z = point.Z + 95 }, { Pitch = 0, Yaw = 0, Roll = 0 })
    end, "jump")
    body.hop, body.last, body.still, body.blocked = nil, nil, 0, false
end

---------------------------------------------------------------- carrying
-- Long things lie on the shoulder, small things are held in front. Both are attached to the body, not to a hand,
-- because no carrying animation is known.
function Actors.pickUp(body, item)
    Actors.putDown(body)
    Core.try(function()
        local mesh = asset(MODELS[item] or BASKET)
        if not mesh then Core.log("no model to carry for " .. item); return end
        local box = mesh:GetBoundingBox()
        local low, high = box.Min, box.Max
        local size = { X = high.X - low.X, Y = high.Y - low.Y, Z = high.Z - low.Z }
        local longest = math.max(size.X, size.Y, size.Z)
        local long = longest > 70
        local scale = math.min(1, (long and 170 or 45) / longest)
        -- Turn the long side to the front.
        local turn = NO_TURN
        if long and longest == size.Y then turn = { X = 0, Y = 0, Z = 0.7071, W = 0.7071 } end
        if long and longest == size.Z then turn = { X = 0, Y = 0.7071, Z = 0, W = 0.7071 } end
        local place = long and { X = 10, Y = 22, Z = 62 } or { X = 38, Y = 0, Z = 12 }
        local thick = (size.X + size.Y + size.Z - longest) / 2 * scale
        for copy = 1, (long and item == "Log") and 3 or 1 do
            local at = { X = place.X, Y = place.Y + (copy == 2 and thick or 0), Z = place.Z + (copy == 3 and thick * 0.9 or 0) }
            local where = { Rotation = turn, Translation = at, Scale3D = { X = scale, Y = scale, Z = scale } }
            local part = body.npc:AddComponentByClass(StaticFindObject("/Script/Engine.StaticMeshComponent"), false, where, false)
            body.load[#body.load + 1] = part
            part:SetMobility(2)
            part:SetCollisionEnabled(0)
            part:SetStaticMesh(mesh)
            part:K2_AttachToComponent(body.npc:K2_GetRootComponent(), FName("None"), 0, 0, 0, false)
            part:K2_SetRelativeTransform(where, false, {}, true)
        end
        Core.log(string.format("%s carries %s, model %.0f x %.0f x %.0f cm", body.name, item, size.X, size.Y, size.Z))
    end, "carry")
end

function Actors.putDown(body)
    for _, part in ipairs(body.load) do
        Core.try(function()
            if Core.isValid(part) then part:K2_DestroyComponent(body.npc) end
        end, "put down")
    end
    body.load = {}
end

---------------------------------------------------------------- hammering
-- Empty hands are an item too (BP_HoldableItem_Hands_Main_C, with moves of its own), so "holds something" is not enough.
local function holdsHammer(body)
    return Core.className(body.npc.HeldItem):find("Hammer", 1, true) ~= nil
end

-- Finds the swing by its path every time. The game clears animations nobody uses from memory, so one that was found earlier in the
-- session may be gone (2026-12-20: after half an hour nothing played any more).
local function findSwing(body)
    local known = swings[body.sex] or HAMMER_SWING:format(body.sex)
    local swing = asset(known)
    if swing or not holdsHammer(body) then return swing end

    -- The hammer knows its own animations, for men and women. They are nested: name -> kind -> list.
    local best, seen = nil, {}
    Core.try(function()
        local held = body.npc.HeldItem
        local byName = body.sex == "Female" and held.MontagesSettings_ByName_Female_TP or held.MontagesSettings_ByName_TP
        byName:ForEach(function(name, kinds)
            kinds:get()[N.ST_MontagesSettingsEnum.MontageSettings]:ForEach(function(_, list)
                list:get()[N.ST_MontagesSettingsArray.MontageSettings]:ForEach(function(_, entry)
                    local montage = entry:get()[N.ST_MontagesSettings.Montage]
                    if Core.isValid(montage) then
                        seen[#seen + 1] = name:get():ToString() .. "=" .. Core.nameOf(montage)
                        if not best or Core.nameOf(montage):find("Building_Hammer", 1, true) then best = montage end
                    end
                end)
            end)
        end)
    end, "hammer animations")
    Core.log("hammer animations for " .. body.sex .. ": " .. (#seen > 0 and table.concat(seen, ", ") or "none listed"))
    swings[body.sex] = Actors.pathOf(best)
    return best
end

-- "AnimMontage /Game/..." -> "/Game/...", to find the same thing again later with Actors.asset.
function Actors.pathOf(object)
    return Core.fullName(object):match("^%S+ (.+)$")
end
Actors.asset = asset

-- Keeps a move going until stopHammering. Call it about once a second.
-- Villagers have no pose of their own for holding a tool: whenever no move plays, they stand there with their arms out. So the move
-- doesn't end and start again, its section is followed by itself. If the game doesn't do that, the next one starts a little early.
local OVERLAP = 350 -- milliseconds
local canLoop, interruptions = nil, 0 -- canLoop: nil = not known yet
function Actors.repeatMove(body, move)
    local playing = body.npc:GetCurrentMontage()
    if body.move and Core.isValid(playing) and Core.nameOf(playing) == body.move then return end
    if body.move then
        interruptions = interruptions + 1
        if interruptions <= 10 then
            Core.log(string.format("%s stopped %s because of %s, starting again", body.name, body.move, Core.nameOf(playing) or "nothing"))
        end
    end
    local name = Core.nameOf(move)
    body.move, body.round = name, (body.round or 0) + 1
    local round = body.round

    local function isMine() return body.round == round and body.move == name and body.hammering and Actors.isUsable(body) end
    local function play()
        if not isMine() then return end
        local seconds = body.npc:PlayAnimMontage(move, 1.0, FName("None")) or 0
        if canLoop ~= false then
            Core.try(function()
                local animation = body.npc.Mesh:GetAnimInstance()
                local section = animation:Montage_GetCurrentSection(move)
                animation:Montage_SetNextSection(section, section, move)
                if canLoop == nil then Core.log(string.format("%s takes %.1f s, section %s", name, seconds, section:ToString())) end
            end, "repeat a move")
        end
        if canLoop == nil and seconds > 0 then
            Core.after(math.floor(seconds * 1000) + 300, "does it repeat", function()
                if canLoop ~= nil or not isMine() then return end
                local now = body.npc:GetCurrentMontage()
                if Core.isValid(now) and Core.nameOf(now) ~= name then return end -- something else plays, ask the next one
                canLoop = Core.isValid(now)
                Core.log(canLoop and "moves repeat without a gap" or "ERROR moves don't repeat by themselves, the next one starts early instead")
            end)
        end
        if canLoop == false then
            move = Actors.asset(Actors.pathOf(move) or "") or move
            Core.after(math.floor(math.max(300, (seconds > 0 and seconds or 1) * 1000 - OVERLAP)), "next swing", play)
        end
    end
    play()
end

-- Turns somebody to a point and keeps them that way: the game turns villagers back to where their controller looks, so that has to look there too.
-- Call it again and again.
local TOO_FAR_AWAY = 20 -- degrees
local turns = 0
function Actors.face(body, target)
    local here, now = World.place(body.npc), body.npc:K2_GetActorRotation().Yaw
    local yaw = math.deg(math.atan(target.Y - here.Y, target.X - here.X))
    local difference = (yaw - now + 180) % 360 - 180
    if body.facing ~= target then
        body.facing = target
        Core.try(function() body.ai:K2_SetFocalPoint({ X = target.X, Y = target.Y, Z = here.Z }) end, "look at something")
    elseif math.abs(difference) > TOO_FAR_AWAY and turns < 10 then
        turns = turns + 1
        Core.log(string.format("%s turned away by %.0f degrees, turning back", body.name, difference))
    end
    if math.abs(difference) > TOO_FAR_AWAY then body.npc:K2_SetActorRotation({ Pitch = 0, Yaw = yaw, Roll = 0 }, false) end
end

-- Otherwise they would walk sideways, with their eyes on the wall.
local function lookAhead(body)
    if not body.facing then return end
    body.facing = nil
    Core.try(function() body.ai:K2_ClearFocus() end, "look ahead again")
end

local function holdHammer(body)
    if not body.hammering or not Actors.isUsable(body) or holdsHammer(body) then return end
    local class = asset(HAMMER)
    if not class then return end
    -- The first false: the game is not told that they hold a tool, so they keep their normal way of standing.
    body.npc:SpawnHeldItem_Server(class, { Rotation = NO_TURN, Translation = World.place(body.npc), Scale3D = { X = 1, Y = 1, Z = 1 } },
        0, 100, 0, false, true)
end

-- Keeps hammering at a point. Call it about once a second.
function Actors.hammer(body, target)
    if body.brain:IsRunning() then body.brain:StopLogic("LivingVillage") end
    Core.try(function()
        local isNew = not body.hammering
        body.hammering = true
        Actors.face(body, target)
        -- First the swing, then the hammer: with a hammer in the hand and nothing playing they would stretch their arms out.
        local swing = findSwing(body)
        if swing then Actors.repeatMove(body, swing) end
        if isNew and swing then Core.after(TAKE_HAMMER, "take the hammer", function() holdHammer(body) end) elseif not swing then holdHammer(body) end
        if isNew then
            Core.after(1500, "hammer check", function()
                if body.hammering and Actors.isUsable(body) then
                    Core.log(string.format("%s holds %s, plays %s", body.name, Core.className(body.npc.HeldItem),
                        Core.nameOf(body.npc:GetCurrentMontage()) or "nothing"))
                end
            end)
        end
    end, "hammer")
end

function Actors.stopHammering(body)
    lookAhead(body)
    if not body.hammering then return end
    body.hammering, body.move = false, nil
    Core.try(function()
        -- The other way round: first the tool is gone, so they fall back into their normal way of standing.
        local montage = body.npc:GetCurrentMontage()
        if Core.isValid(body.npc.HeldItem) then body.npc:DestroyHeldItem_Server() end
        if Core.isValid(montage) then body.npc:StopAnimMontage(montage) end
    end, "stop hammering")
end

return Actors
