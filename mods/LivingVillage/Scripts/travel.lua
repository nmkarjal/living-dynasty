-- Fetching people from another village, letting them walk in, and bringing them home again. Shared by merchants.lua and visitors.lua.
--
-- Whoever is fetched is written down first, with the place where they stood: in the save, and at once in a file for Ctrl+R and crashes.
-- After loading, everybody on that list goes home. People of other villages who stand in yours without being on the list go home too.
local Core = require("core")
local World = require("world")
local Actors = require("actors")
local Plan = require("travel_plan")
local Map = require("neighbours_game")

local Travel = {}

local ORDINARY = 2 -- the game's number for people who simply live in another village (seen in the save)
local ABOVE, STEP, SLOPE = 4000, 1500, 60 -- cm: where the ground is looked for, how far from the goal's height, how steep
local AROUND = { { 0, 0 }, { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }
local HALF_A_PERSON = 95 -- cm, the same as in actors.lua
local ARRIVES, WAKES, NUDGE, SETTLES = 4, 20, 8, 7 -- seconds
local LONGEST_WALK = 150 -- seconds
local EXACT = 0.5 -- metres
local TAKEN_AWAY, MOST_FETCHED = 150, 3 -- metres, times. The game sometimes puts people back home while they wake up (seen 2026-12-20)
local NOT_HOME, LOST = 30, 300 -- metres
local PEOPLE_PER_STEP = 12

local saved, session = {}, Core.store("travel_session")
local recovering = nil -- what is left to do after loading, or nil

---------------------------------------------------------------- who may travel
local function isSet(text)
    return text ~= "" and text ~= "None"
end

local function reasonOf(npc)
    local stats, relations, board, talk = npc.BP_CharacterStatsComponent, npc.BP_RelationsComponent, npc.Controller.Blackboard, {}
    npc:GetIsInDialogue_BPI(talk)
    if talk.IsInDialogue then return "is talking" end
    if npc.Sleeping then return "is asleep" end
    if stats.Dead or npc.IsStoryNPC or npc.BehaviorTreeName:ToString() ~= "NPC" then return "has a life of a special kind" end
    if npc.HasInfant or relations.IsPregnant then return "has a small child" end
    if npc.IsTargetOfTalkGoal or isSet(npc.QuestNameID:ToString()) or isSet(npc.QuestToGiveDTHandle.RowName:ToString()) or #npc.TalkQuestReference > 0 then
        return "has to do with a quest"
    end
    if Core.isValid(board) and (board:GetValueAsBool(FName("QuestBlocking")) or board:GetValueAsBool(FName("Follow"))) then return "has to do with a quest" end
    return "free"
end

-- Why somebody has to stay at home, or nil. What can't be read counts as a reason.
function Travel.whyNot(npc)
    if not Core.isValid(npc) or not Core.isValid(npc.Controller) then return "can't be used now" end
    local reason = Core.try(function() return reasonOf(npc) end, "ask a traveller") or "can't be read"
    return reason ~= "free" and reason or nil
end

-- For those who come to buy: grown up, without work, and nobody the game needs in a certain place.
function Travel.hasTime(npc)
    return Core.try(function()
        local job = {}
        npc:GetProfession(job)
        return npc.BP_CharacterStatsComponent.Age >= 18 and job.Profession == 0 and npc.OutsideNPCType == ORDINARY and not Core.isValid(npc.BP_RelationsComponent.WorkPlaceReference)
    end) == true and not Travel.whyNot(npc)
end

---------------------------------------------------------------- the ground
-- Height where a line straight down first meets something, or nil.
local function below(system, pawn, x, y, from, to)
    local hit, none = {}, { R = 0, G = 0, B = 0, A = 0 }
    system:LineTraceSingle(pawn, { X = x, Y = y, Z = from }, { X = x, Y = y, Z = to }, 0, false, { pawn }, 0, hit, true, none, none, 0)
    local z = hit.ImpactPoint and hit.ImpactPoint.Z
    return z and z ~= 0 and z or nil
end

-- The height of the ground at a spot, measured at five points, or nil when nobody can stand there.
-- above and deep: where the measuring starts and ends, so that it can begin below a roof. reach: how far apart the points are.
function Travel.ground(spot, above, deep, reach, step, slope)
    local system, pawn, heights = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"), World.player(), {}
    for _, side in ipairs(AROUND) do
        local z = below(system, pawn, spot.X + side[1] * reach, spot.Y + side[2] * reach, spot.Z + above, spot.Z - deep)
        if z then heights[#heights + 1] = z end
    end
    return Plan.standingHeight(heights, spot.Z, step, slope)
end

-- Looks for a place to walk in from, one per call. search = { goal, spots }. Returns the place once it is found or none is left.
function Travel.newSearch(goal, home, metres)
    return { goal = goal, spots = Plan.startSpots(goal, home, metres) }
end

-- The same spot on the ground, or nil when nobody can stand there.
function Travel.standAt(spot)
    local height = Travel.ground(spot, ABOVE, ABOVE, 100, STEP, SLOPE)
    return height and { X = spot.X, Y = spot.Y, Z = height } or nil
end

function Travel.search(search)
    local spot, goal = table.remove(search.spots, 1), search.goal
    local found = spot and Travel.standAt(spot)
    if found then return found end
    if #search.spots > 0 then return nil end
    Core.log("TRAVEL no good place to walk in from was found")
    return { X = goal.X + 600, Y = goal.Y, Z = goal.Z }
end

---------------------------------------------------------------- moving
local function put(npc, place, yaw)
    Core.try(function()
        npc:K2_TeleportTo(place, { Pitch = 0, Yaw = yaw, Roll = 0 })
        -- It refuses when something stands there.
        if World.metres(World.place(npc), place) > 3 then npc:K2_SetActorLocation(place, false, {}, true) end
    end, "move a traveller")
end

function Travel.state(npc)
    local function text(fn) return tostring(Core.try(fn)) end
    return string.format("ticks=%s hidden=%s stage=%s brain=%s, %.0f m from you", text(function() return npc:IsActorTickEnabled() end), text(function() return npc.bHidden end),
        text(function() return npc.BP_BoostComponent.optimizationStage end), text(function() return npc.Controller.BrainComponent:IsRunning() end), World.metersToPlayer(npc))
end

local function isAwake(npc)
    return Core.try(function() return npc:IsActorTickEnabled() and npc.bHidden ~= true end) == true
end

function Travel.isSeen(npc)
    return Core.try(function() return npc:WasRecentlyRendered(0.5) end) ~= false
end

local function remember(id, home)
    local text = home and string.format("%.1f %.1f %.1f %.1f", home.X, home.Y, home.Z, home.Yaw) or nil
    saved["away/" .. id], session["away/" .. id] = text, text
    Core.save("travel_session")
end

local function readHome(text)
    local x, y, z, yaw = tostring(text):match("^(%S+) (%S+) (%S+) (%S+)$")
    return x and { X = tonumber(x), Y = tonumber(y), Z = tonumber(z), Yaw = tonumber(yaw) } or nil
end

---------------------------------------------------------------- one trip
-- who = { npc, id, name }. Borrows somebody and writes down where they stand. Returns a trip, or nil and the reason.
-- trip = { who, body, home, from, stand, phase, seconds, fetched, walked }
function Travel.take(who)
    local why = Travel.whyNot(who.npc) or not Actors.canTake(who.npc) and "is needed elsewhere"
    if why then return nil, who.name .. " " .. why end
    local home = World.place(who.npc)
    home.Yaw = Core.try(function() return who.npc:K2_GetActorRotation().Yaw end) or 0
    Core.log(string.format("TRAVEL %s at home: %s", who.name, Travel.state(who.npc)))
    local body = Actors.take(who.npc, who.name)
    if not body then return nil, who.name .. " could not be taken" end
    remember(who.id, home)
    return { who = who, body = body, home = home, seconds = 0, fetched = 0 }
end

-- Puts them on the ground at a place, looking at another one.
function Travel.place(trip, spot, lookAt)
    trip.body.hop, trip.body.last = nil, nil
    put(trip.who.npc, { X = spot.X, Y = spot.Y, Z = spot.Z + HALF_A_PERSON }, Plan.yaw(spot, lookAt))
end

local function enter(trip, phase)
    trip.phase, trip.seconds = phase, 0
end

-- They appear at one place and walk to another: call Travel.come once a second after this.
function Travel.send(trip, from, stand)
    trip.from, trip.stand, trip.fetched = from, stand, trip.fetched + 1
    enter(trip, "arriving")
    Travel.place(trip, from, stand)
end

-- The game starts their own routine again when they wake up or after a talk. Cheap, so it can be called on every tick.
function Travel.hold(trip)
    if not Core.isValid(trip.who.npc) or not Actors.isUsable(trip.body) then return end
    if trip.body.brain:IsRunning() then trip.body.brain:StopLogic("LivingVillage") end
end

local phases = {}

function phases.arriving(trip)
    if trip.seconds < ARRIVES then return end
    trip.away = World.metres(World.place(trip.who.npc), trip.from)
    if trip.away > 10 then return "lost", string.format("%s did not stay where I put them, %.0f m away", trip.who.name, trip.away) end
    enter(trip, "waking")
end

-- People of other villages rest while nobody is near. Close to you the game wakes them by itself (seen 2026-12-20).
function phases.waking(trip)
    local npc = trip.who.npc
    local awake = isAwake(npc)
    if not awake and trip.seconds == NUDGE then Core.try(function() npc.BP_BoostComponent:RunOptimizationLogic() end, "wake a traveller") end
    if not awake and trip.seconds < WAKES then return end
    Core.log(string.format("TRAVEL %s %s after %.0f s: %s", trip.who.name, awake and "is awake" or "does not wake up", trip.seconds, Travel.state(npc)))
    enter(trip, "walking")
end

function phases.walking(trip)
    if Actors.walk(trip.body, trip.stand) then
        trip.walked = trip.seconds
        Core.try(function() trip.body.ai:MoveToLocation(trip.stand, 5, true, true, false, false, nil, true) end, "take the last steps")
        enter(trip, "settling")
    elseif trip.body.blocked or trip.seconds >= LONGEST_WALK then
        Core.log(string.format("TRAVEL %s can't get on, %.0f m from you, %s", trip.who.name, World.metersToPlayer(trip.who.npc), Travel.state(trip.who.npc)))
        Actors.jump(trip.body, trip.stand)
        enter(trip, "there")
    end
end

-- Actors.walk stops two metres before the goal. At a counter that is the wrong place.
function phases.settling(trip)
    local here = World.place(trip.who.npc)
    local metres = World.metres(here, { X = trip.stand.X, Y = trip.stand.Y, Z = here.Z })
    if metres > EXACT and trip.seconds < SETTLES then return end
    trip.body.ai:StopMovement()
    trip.off = metres
    enter(trip, "there")
end

function phases.there() end

-- Once a second after Travel.send. Returns "coming", "there", or "lost" and why.
function Travel.come(trip)
    trip.seconds = trip.seconds + 1
    if not Core.isValid(trip.who.npc) or not Actors.isUsable(trip.body) then return "lost", trip.who.name .. " is gone" end
    if World.metres(World.place(trip.who.npc), trip.stand) > TAKEN_AWAY then
        if trip.fetched >= MOST_FETCHED then return "lost", "the game took " .. trip.who.name .. " away again" end
        Core.log(string.format("TRAVEL the game took %s away after %s, fetching them again", trip.who.name, trip.phase))
        Travel.hold(trip)
        Travel.send(trip, trip.from, trip.stand)
        return "coming"
    end
    local state, why = phases[trip.phase](trip)
    return state or trip.phase == "there" and "there" or "coming", why
end

-- Once a second when it is time to leave. Returns true when they are out of sight or it took too long.
function Travel.walkOff(trip, spot, longest)
    if trip.phase ~= "leaving" then enter(trip, "leaving") end
    trip.seconds = trip.seconds + 1
    if not Actors.isUsable(trip.body) or trip.seconds >= longest or trip.body.blocked then return true end
    return Actors.walk(trip.body, spot) or trip.seconds > 3 and not Travel.isSeen(trip.who.npc) and World.metersToPlayer(trip.who.npc) > 40
end

-- In one go, from anywhere, at any time. Returns true when they really stand at the old place.
function Travel.goHome(trip, why)
    local npc, metres = trip.who.npc, 0
    if Core.isValid(npc) then
        Core.try(function() trip.body.ai:StopMovement() end)
        if trip.body.facing then Core.try(function() trip.body.ai:K2_ClearFocus() end); trip.body.facing = nil end
        put(npc, { X = trip.home.X, Y = trip.home.Y, Z = trip.home.Z }, trip.home.Yaw)
        Actors.giveBack(trip.body)
        metres = World.metres(World.place(npc), trip.home)
        Core.log(string.format("TRAVEL %s is home again, %.1f m from where they stood: %s", trip.who.name, metres, why))
        if metres > NOT_HOME then
            Core.log("ERROR TRAVEL the way home failed, now the game tries it: " .. tostring(Travel.sendByGame(npc)))
            return false -- stays written down, so the next load tries again
        end
    end
    remember(trip.who.id, nil)
    return true
end

-- The game's own way to work or to the house, for somebody we know nothing about.
function Travel.sendByGame(npc)
    local out = {}
    Core.try(function() npc:AI_TeleportToHouseOrWorkplace(not Core.isValid(npc.BP_RelationsComponent.WorkPlaceReference), out) end, "send a traveller home")
    return out.Success == true
end

---------------------------------------------------------------- after loading
-- Every module that uses this file calls it in its own worldLoaded. The second call changes nothing.
function Travel.worldLoaded()
    saved = Core.village("travel")
    recovering = { at = 0 }
end

-- Old places from before this file existed.
local function oldData()
    return Core.village("merchants"), Core.store("merchants_session")
end

local function sendBack(person, yours)
    local key, oldSaved, oldSession = "away/" .. person.id, oldData()
    local home, here = readHome(saved[key] or session[key] or oldSaved[key] or oldSession[key]), Core.isValid(person.npc) and World.place(person.npc)
    if here and home then
        local metres = World.metres(here, home)
        -- Your own people may have gone on with their day. Others belong where they were.
        local isWrong = metres > NOT_HOME and (person.isYours and World.metres(here, yours) > LOST or not person.isYours and World.metres(here, yours) < World.metres(home, yours))
        if isWrong then put(person.npc, home, home.Yaw) end
        Actors.wakeUp(person.npc)
        Core.log(string.format("TRAVEL %s was %.0f m from home when the village was loaded, now %.0f m", person.name, metres, World.metres(World.place(person.npc), home)))
    elseif here and not person.isYours and World.metres(here, person.place) > LOST and World.metres(here, yours) < LOST and World.metres(person.place, yours) > LOST then
        Core.log(string.format("TRAVEL %s of another village stands in yours, the game sends them home: %s", person.name, tostring(Travel.sendByGame(person.npc))))
    end
    saved[key], session[key], oldSaved[key], oldSession[key] = nil, nil, nil, nil
end

-- A few people per call. Returns true when everybody is where they belong. Nobody may be fetched before that.
function Travel.isReady()
    if not recovering then return true end
    if not recovering.people then
        if not Map.villages and not Map.lookAround() then return false end
        recovering.people = {}
        for _, person in ipairs(Map.people) do table.insert(recovering.people, person) end
        local hasYours = false
        for _, list in ipairs({ saved, session }) do
            for key in pairs(list) do hasYours = hasYours or key:sub(1, 5) == "away/" and not Map.person(key:sub(6, #key)) end
        end
        for _, npc in ipairs(hasYours and World.villagers() or {}) do
            local person = Core.isValid(npc) and Map.describe(npc, 0)
            if person then person.isYours = true; table.insert(recovering.people, person) end
        end
        local first = World.buildings()[1]
        recovering.yours = first and World.place(first)
        return false
    end
    for _ = 1, PEOPLE_PER_STEP do
        recovering.at = recovering.at + 1
        local person = recovering.people[recovering.at]
        if not person or not recovering.yours then
            recovering = nil
            Core.save("travel_session")
            Core.save("merchants_session")
            return true
        end
        sendBack(person, recovering.yours)
    end
    return false
end

return Travel
