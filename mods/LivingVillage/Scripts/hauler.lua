-- The hauler: carries what workplaces made from their chests to the right storage. Nothing to set up.
--
-- Goods only pile up in those chests while a storage is full (proven with our saves). So there is nothing to do most of the time,
-- and a lot once there is room again. The trips run on the village clock. Near you a free villager shows them, up to two at once.
-- Nothing has left the chest until a trip is over, so a save in the middle of one never loses anything.
local Core = require("core")
local World = require("world")
local Demand = require("demand")
local Actors = require("actors")
local Goods = require("goods")
local Walk = require("buildplan")
local Plan = require("hauler_plan")
local Game = require("hauler_game")

local Hauler = { name = "Hauler" }

local TICKS_PER_STEP = 5 -- one step a second
local MOST_TRIPS = 2
local START, STOP = 8, 18 -- working hours
local NEAR, FAR = 80, 100 -- metres: a villager shows the trip below the first and is given back above the second
local CALL = 150 -- metres from which somebody comes
local PATIENCE = 0.2 -- hours a walk may take longer than planned
local SKIPPED = 0.5 -- more hours than this in one step means you slept
local DAYS_SHORT, FOOD_A_DAY = 3, 0.3
local PROBLEMS = 2
local FIRST_TRY = 2 -- pieces. Moving goods was never tried in the game, so the first time it is only these

-- log = only write down what would be carried. real = do it.
local real = Core.text("hauler_mode", "log") == "real"

-- Belongs to the save: owed/<item> and fresh/<item> = pieces that could be put nowhere, kilos = carried so far
local village = {}
-- Belongs to this session: body/<villager> = we are controlling them
local saved = Core.store("hauler")

local piles, trips, survey = {}, {}, nil
local clock, lastTime, ticks = 0, nil, 0
local problems, broken, tried, reported = 0, false, false, nil

---------------------------------------------------------------- what lies where, one chest per tick
local function isTool(item)
    local info = World.item(item)
    return info ~= nil and (info.tool or 0) > 0
end

-- Is the village short of food as a whole? Then every kind of food is welcome.
local function isHungry()
    local points = 0
    for item, value in pairs(World.foods()) do points = points + World.stock(item) * value end
    return points < World.population() * FOOD_A_DAY * DAYS_SHORT
end

local function isShort(item, info)
    if survey.short[item] == nil then
        local stock = World.stock(item)
        local short = stock < math.max(survey.demand[item] or 0, (survey.used[item] or 0) * DAYS_SHORT)
        if not short and info.food > 0 then
            if survey.hungry == nil then survey.hungry = isHungry() end
            short = survey.hungry
        end
        survey.short[item] = short
    end
    return survey.short[item]
end

local function startSurvey()
    survey = { chests = World.chests(), workplaces = Game.workplaces(), piles = {}, ways = {}, short = {}, demand = Demand.all(),
        used = World.yesterday(), products = {} }
end

local function wayOf(work, kind)
    local key = work.id .. "/" .. kind
    if survey.ways[key] == nil then survey.ways[key] = Game.way(work, kind) or false end
    return survey.ways[key]
end

local function lookInto(chest)
    local work = Core.isValid(chest) and Game.ownerOf(chest, survey.workplaces)
    if not work then return end
    local key = Core.nameOf(chest) or "?"
    for _, item in ipairs(Plan.ownGoods(work.name, World.products(work.building, 0), isTool)) do
        local info, count = World.item(item), World.countIn(chest, item)
        local way = info and count > 0 and wayOf(work, info.storage)
        if way then
            survey.piles[#survey.piles + 1] = { key = key .. "/" .. item, chest = key, actor = chest, work = work, item = item, kind = info.storage,
                count = count, each = info.weight, full = Game.fullness(chest), metres = way.metres, way = way, short = isShort(item, info) }
        end
    end
end

local function storages()
    return { food = World.storage("food"), resource = World.storage("resource") }
end

local function describe(items)
    local parts = {}
    for _, entry in ipairs(items) do parts[#parts + 1] = string.format("%.0f %s", entry.count, entry.item) end
    return table.concat(parts, ", ")
end

local function finishSurvey()
    piles = survey.piles
    local parts = {}
    for _, pile in ipairs(piles) do parts[#parts + 1] = string.format("%s %.0f %s%s", pile.work.name, pile.count, pile.item, pile.short and " (short)" or "") end
    local now, text = storages(), table.concat(parts, ", ")
    if text ~= reported then
        reported = text
        Core.log(string.format("HAUL %.0f chests with something in them, goods to carry: %s | room: food %.0f kg, resources %.0f kg", #survey.chests,
            text ~= "" and text or "none", Plan.room(now.food), Plan.room(now.resource)))
        if not real then
            local trip = Plan.trip(piles, now, function() return false end)
            if trip then Core.log(string.format("HAUL only a trial, the first trip would be: %s, %.1f kg", describe(trip.items), trip.kilos)) end
        end
    end
    survey = nil
end

local function surveyStep()
    local chest = table.remove(survey.chests)
    if chest then Core.try(function() lookInto(chest) end, "look into a chest") else finishSurvey() end
end

---------------------------------------------------------------- trips
local function letGo(trip)
    if not trip.body then return end
    Actors.giveBack(trip.body)
    saved["body/" .. trip.body.id] = nil
    Core.save("hauler")
    trip.body = nil
end

local function isTaken(chest)
    for _, trip in ipairs(trips) do
        if trip.chest == chest then return true end
    end
    return false
end

local function startWalk(trip, phase, goal)
    trip.phase, trip.goal = phase, goal
    trip.planned = Walk.walkHours(trip.way.metres)
    trip.left = trip.planned
end

local function startTrip()
    if #piles == 0 then return nil end
    local trip = Plan.trip(piles, storages(), isTaken)
    if not trip then return nil end
    local first = trip.items[1].pile
    trip.actor, trip.work, trip.way = first.actor, first.work, first.way
    startWalk(trip, "fetch", trip.way.from)
    trips[#trips + 1] = trip
    Core.log(string.format("HAUL trip from the %s, %.0f m: %s, %.1f kg", trip.work.name, trip.way.metres, describe(trip.items), trip.kilos))
    return trip
end

local function drop(trip, why)
    letGo(trip)
    for index = #trips, 1, -1 do
        if trips[index] == trip then table.remove(trips, index) end
    end
    if why then Core.log("HAUL trip from the " .. trip.work.name .. " ended: " .. why) end
end

local function problem(text)
    problems = problems + 1
    Core.log("ERROR HAUL " .. text)
    if problems < PROBLEMS then return end
    broken = true
    Core.say("The hauler could not move goods and stops. Nothing is lost. The log says why (data/log.txt).")
end

-- Moves one kind of item. Returns how many arrived.
local function carry(trip, entry)
    local pile = entry.pile
    local room = Plan.room(World.storage(trip.kind), pile.short)
    local there = World.countIn(trip.actor, entry.item)
    local count = math.min(entry.count, there, pile.each > 0 and math.floor(room / pile.each) or there)
    if count <= 0 then pile.count = 0; return 0 end
    local arrived = 0
    if not tried then
        local lost
        arrived, lost = Game.move(trip.actor, trip.kind, entry.item, math.min(FIRST_TRY, count))
        Goods.owe(village, entry.item, lost)
        tried = arrived > 0 and #lost == 0
        Core.log(string.format("HAUL first try with %s: %s", entry.item, tried and "works" or "FAILED"))
        count = tried and count - arrived or 0
    end
    if count > 0 then
        local more, lost = Game.move(trip.actor, trip.kind, entry.item, count)
        Goods.owe(village, entry.item, lost)
        tried = #lost == 0
        arrived = arrived + more
    end
    if arrived == 0 or not tried then problem(string.format("%s could not be moved, %.0f in the chest", entry.item, there)) end
    pile.count = math.max(0, there - arrived)
    return arrived
end

local function unload(trip)
    if not Core.isValid(trip.actor) then drop(trip, "the chest is gone"); piles = {}; return end
    local kilos, done = 0, {}
    for _, entry in ipairs(trip.items) do
        local count = 0
        if not broken then count = carry(trip, entry) end
        if count > 0 then
            kilos = kilos + count * entry.pile.each
            done[#done + 1] = { item = entry.item, count = count }
        end
    end
    village.kilos = (village.kilos or 0) + kilos
    Core.saveVillage("hauler")
    drop(trip, #done > 0 and string.format("%s are in the %s Storage now", describe(done), trip.kind == "food" and "Food" or "Resource") or "nothing was moved")
end

-- Walking: without a body only the planned time counts. Whoever gets stuck goes home, and the trip goes on without them.
local function hasArrived(trip, hours)
    trip.left = trip.left - hours
    if trip.body then
        if Actors.isBusy(trip.body) then return false end
        if Actors.walk(trip.body, trip.goal) then return true end
        if not trip.body.blocked and trip.left > -(trip.planned + PATIENCE) then return false end
        letGo(trip)
        trip.alone = true
    end
    return trip.left <= 0
end

-- Spends hours on a trip and returns what is left over.
local function work(trip, hours)
    local before = math.max(0, trip.left)
    if not hasArrived(trip, hours) then return 0 end
    local rest = trip.body and 0 or math.max(0, hours - before)
    if trip.phase == "carry" then unload(trip); return rest end
    startWalk(trip, "carry", trip.way.to)
    if trip.body then Actors.pickUp(trip.body, trip.items[1].item) end
    return rest
end

local function showOrHide(trip)
    local distance = World.metersToPlayer(trip.work.building)
    if trip.body then
        distance = math.min(distance, World.metersToPlayer(trip.body.npc))
        if distance > FAR or not Actors.isUsable(trip.body) then letGo(trip) end
    elseif not trip.alone and trip.phase == "fetch" and distance < NEAR then
        trip.alone = true -- asked once, also when nobody has time
        local person = Game.findCarrier(trip.work, trip.way.from, CALL)
        trip.body = person and Actors.take(person.npc, person.name)
        if not trip.body then return end
        saved["body/" .. trip.body.id] = "1"
        Core.save("hauler")
        local here = World.place(person.npc)
        trip.planned = math.max(trip.planned, here and Walk.walkHours(World.metres(here, trip.goal)) or 0)
        trip.left = math.max(trip.left, trip.planned)
    end
end

---------------------------------------------------------------- called by main.lua
local function passed()
    local now = World.time()
    if not now then return 0 end
    local last = lastTime
    lastTime = now
    if not last then
        clock = math.floor(clock / 24) * 24 + 24 + now.exact
        return 0
    end
    local days = now.season ~= last.season and 1 or now.day - last.day
    return math.max(0, math.min(now.exact - last.exact + 24 * days, 48))
end

local function step()
    local hours, from = passed(), clock
    clock = clock + hours
    if broken then Hauler.stop() end
    if not real or broken or hours == 0 then return end
    local slept = hours > SKIPPED
    for slot = 1, MOST_TRIPS do
        local left, rounds = Walk.workHours(from, clock, START, STOP), 0
        local trip = trips[slot]
        if left == 0 and trip then letGo(trip) end
        while left > 0 and not broken and rounds < 100 do
            trip = trips[slot] or startTrip()
            if not trip then break end
            if slept then letGo(trip) else showOrHide(trip) end
            left = work(trip, left)
            rounds = rounds + 1
        end
    end
end

function Hauler.worldLoaded()
    village = Core.village("hauler")
    piles, trips, survey, lastTime, problems, broken, tried, reported = {}, {}, nil, nil, 0, false, false, nil
    for _, npc in ipairs(next(saved) and World.villagers() or {}) do
        local key = "body/" .. npc.ID:ToString()
        if saved[key] then Actors.wakeUp(npc) end
        saved[key] = nil
    end
    startSurvey()
    Core.log("HAUL mode: " .. (real and "real" or "log, nothing is moved"))
end

function Hauler.newHour()
    if broken then return end
    if real then Goods.giveOwed(village) end
    if not survey then startSurvey() end
end

function Hauler.tick()
    if survey then surveyStep() end
    ticks = ticks + 1
    if ticks < TICKS_PER_STEP then return end
    ticks = 0
    step()
end

-- Trips that are under way simply end: their goods are still in the chest.
function Hauler.stop()
    for _, trip in ipairs(trips) do letGo(trip) end
    trips = {}
end

function Hauler.summary()
    local kilos, waiting = 0, {}
    local now = storages()
    for _, pile in ipairs(piles) do
        kilos = kilos + pile.count * pile.each
        if Plan.room(now[pile.kind], pile.short) < pile.each then waiting[pile.kind] = true end
    end
    if kilos < 1 then return "Nothing lies around in the workplaces." end
    local text = string.format("%.0f kg of goods lie in workplace chests%s.", kilos, real and "" or " (only watching, hauler_mode = log)")
    if waiting.food then text = text .. " The Food Storage has no room for them." end
    if waiting.resource then text = text .. " The Resource Storage has no room for them." end
    return text
end

return Hauler
