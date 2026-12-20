-- People who walk to a market stall near you, stand there for a moment and go on with their day. Only for the eyes: what they bought was
-- booked long before, so nothing depends on whether anybody arrives. At most two at once, after work or without a job.
local Core = require("core")
local World = require("world")
local Actors = require("actors")

local Walk = {}

local MOST = 2
local SEE = 60 -- metres between you and the stall
local COME_FROM = 70 -- metres
local CLOSE = 4.5 -- metres from the middle of the stall, that is in front of the counter
local STAY = 12 -- seconds
local LONGEST = 90 -- seconds, then they go home whatever happened
local PAUSE = 20 -- seconds between two shoppers
local OPEN, CLOSED, WORK_STARTS, WORK_ENDS = 8, 21, 8, 18.5
local GROWN_UP = 18

-- Belongs to this session: body/<villager> = we are controlling them
local saved = Core.store("economy_walks")
local shoppers, been, pause = {}, {}, 0

local function letGo(index, why)
    local shopper = table.remove(shoppers, index)
    Actors.giveBack(shopper.body)
    saved["body/" .. shopper.body.id] = nil
    Core.save("economy_walks")
    Core.log("ECONOMY shopper " .. shopper.body.name .. ": " .. why)
end

-- Once an in-game day everybody may go again.
function Walk.newDay()
    been = {}
end

function Walk.stop()
    while #shoppers > 0 do letGo(#shoppers, "sent home") end
end

function Walk.worldLoaded()
    shoppers, been, pause = {}, {}, 0
    for _, npc in ipairs(next(saved) and World.villagers() or {}) do
        local key = "body/" .. npc.ID:ToString()
        if saved[key] then Actors.wakeUp(npc) end
        saved[key] = nil
    end
end

local function nearStall(stalls)
    for _, stall in ipairs(stalls) do
        if Core.isValid(stall) and World.metersToPlayer(stall) < SEE then return stall end
    end
    return nil
end

-- Somebody who can pay, is close and has time. customers = { [id] = true }
local function findShopper(stall, customers, afterWork)
    local place = World.place(stall)
    for _, npc in ipairs(World.villagers()) do
        local id = npc.ID:ToString()
        local free = customers[id] and not been[id] and (afterWork or not World.workplace(npc)) and npc.BP_CharacterStatsComponent.Age >= GROWN_UP
        local here = free and World.place(npc)
        if here and World.metres(here, place) < COME_FROM and World.metres(here, place) > 8 and Actors.canTake(npc) then return npc, id end
    end
    return nil
end

local function send(stalls, customers, time)
    local stall = nearStall(stalls)
    if not stall then return end
    local npc, id = findShopper(stall, customers, time.exact < WORK_STARTS or time.exact > WORK_ENDS)
    local body = npc and Actors.take(npc, npc.BP_CharacterStatsComponent.Name:ToString())
    if not body then return end
    been[id] = true
    saved["body/" .. id] = "1"
    Core.save("economy_walks")
    shoppers[#shoppers + 1] = { body = body, stall = stall, seconds = 0, stands = 0 }
end

local function advance(index)
    local shopper = shoppers[index]
    shopper.seconds = shopper.seconds + 1
    if not Actors.isUsable(shopper.body) or not Core.isValid(shopper.stall) then letGo(index, "gone"); return end
    if Actors.isBusy(shopper.body) then return end
    local here, goal = World.place(shopper.body.npc), World.place(shopper.stall)
    if World.metres(here, goal) <= CLOSE then
        if shopper.stands == 0 then shopper.body.ai:StopMovement() end
        shopper.stands = shopper.stands + 1
        if shopper.stands >= STAY then letGo(index, "has been at the stall") end
    elseif shopper.seconds > LONGEST or shopper.body.blocked then
        letGo(index, "did not get there")
    else
        Actors.walk(shopper.body, goal)
    end
end

-- Call it once a second.
function Walk.step(stalls, customers, time)
    for index = #shoppers, 1, -1 do advance(index) end
    pause = pause - 1
    if pause > 0 or #shoppers >= MOST or time.exact < OPEN or time.exact > CLOSED then return end
    pause = PAUSE
    send(stalls, customers, time)
end

return Walk
