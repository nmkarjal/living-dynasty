-- People from other villages who walk in, look at your market stall, buy something and walk home. What they buy is what the economy
-- already counts as visitors: nothing is sold here, they only make it visible. Every few days one of yours visits a village close by.
-- While you are away nobody is moved. travel.lua fetches people and brings them home, market.lua knows where customers stand.
--
-- visitors_mode: off. log = writes down who would come. test = brings one visitor to you and home again. real = once that has passed.
local Core = require("core")
local World = require("world")
local Actors = require("actors")
local Plan = require("visitors_plan")
local Travel = require("travel")
local Market = require("market")
local Map = require("neighbours_game")
local Words = require("neighbours_plan")

local Visitors = { name = "Visitors" }

local TICKS_PER_STEP = 5
local SKIPPED = 0.5 -- more hours than this in one step: you slept or skipped time
local MORNING, LATE = 7, 17.5 -- hours
local COME, GO = 110, 190 -- metres between you and the stall
local FROM, TEST_FROM, BESIDE = 65, 25, 180 -- metres, metres, cm between two who come together
local TEST_STALL, NEXT_TO_YOU = 60, 2.5 -- metres
local MOST_AT_ONCE, MOST_BORROWED = 3, 7 -- the second by all modules together, so one place stays free
local BETWEEN = 5 -- seconds between two who come together
local LOOKS, SECOND_LOOK, TEST_LOOKS = { 14, 30 }, { 8, 18 }, 12 -- seconds at the stall
local LONGEST_LEAVE, TEST_LEAVE = 90, 10 -- seconds
local TOO_LATE = 1 -- hours: a group you were not there for is not made up for later
local OFF_THE_SPOT, NOT_HOME = 3, 30 -- metres
local MOST_PROBLEMS = 3
local DAYS_BETWEEN_OUTINGS = 2
local ASKED_PER_STEP = 20
local OUT_FROM, OUT_TO, STAYS_OUT, NEIGHBOUR = 9, 12, 3, 600 -- hours of the day, hours there, metres

local mode = Core.text("visitors_mode", "log")
if mode ~= "off" and mode ~= "test" and mode ~= "real" then mode = "log" end

-- Comes back with the save: clock, day = which day the plan is for, plan = the groups still to come, nextOuting
local saved = {}
local results = Core.store("visitors_tests") -- bring, walk, home = "passed" or "failed"

local guests = {} -- who is here: { who, trip, places, place, stander, phase, seconds, stay, item, isTest }
local outing -- one of yours: { who, trip, village, goal, from, phase, backAt, search }
local asking -- who of yours could go: { list, at, village, goal }
local group, test -- group = who is being fetched: { village, left, number, pause, stall, goal, search, from, places }
local ticks, lastTime, problems = 0, nil, 0

---------------------------------------------------------------- small helpers
local function hasPassed()
    return results.bring == "passed" and results.home == "passed"
end

local function isReal()
    return mode == "real" and hasPassed() and problems < MOST_PROBLEMS
end

local function between(range)
    return range[1] + math.random() * (range[2] - range[1])
end

local function neighbour(id)
    local ok, module = pcall(require, "neighbours")
    return ok and type(module) == "table" and module.village and module.village(id) or nil
end

local function villageOf(id)
    for _, village in ipairs(Map.villages or {}) do
        if village.id == id then return village end
    end
    return nil
end

local function about(village)
    local known = neighbour(village.id)
    return { name = known and known.name or "the village of " .. village.vendors[1].name, word = known and known.word or Words.FINE, lack = known and known.lack,
        lackWord = known and known.lack and Words.word(known.lack), plentyWord = known and known.plenty and Words.word(known.plenty) }
end

-- What is for sale at a stall: { kinds, sale }, or nil when it is closed. Only reads.
local function offer(stall)
    return stall and Core.try(function()
        return require("economy_game").readStall(stall, World.time().season, require("economy_plan").clothesLevel)
    end, "read what is for sale") or nil
end

local function testLog(what, isFine, text)
    results[what] = isFine and "passed" or "failed"
    Core.log(string.format("VISITORS TEST step %s %s: %s", what, results[what], text))
end

---------------------------------------------------------------- one visitor, one step a second
local function letGo(guest, why)
    for index, one in ipairs(guests) do
        if one == guest then table.remove(guests, index); break end
    end
    Market.stopMove(guest.stander)
    if guest.isTest then test.after = { who = guest.who, home = guest.trip.home, seconds = 0 } end
    if not Travel.goHome(guest.trip, why) then problems = problems + 1 end
end

local function lost(guest, why)
    problems = problems + 1
    Core.log("VISITORS problem: " .. why)
    if guest.isTest then
        testLog("bring", false, why)
        test.why = test.why or "bring, " .. why
    end
    letGo(guest, why)
end

local function enter(guest, phase)
    guest.phase, guest.seconds = phase, 0
end

local phases = {}

function phases.come(guest)
    local trip, before = guest.trip, guest.trip.phase
    local state, why = Travel.come(trip)
    if state == "lost" then lost(guest, why); return end
    if guest.isTest and trip.phase == "walking" and before ~= "walking" then testLog("bring", true, guest.who.name .. " is here, " .. Travel.state(guest.who.npc)) end
    if state ~= "there" then return end
    if guest.isTest then testLog("walk", trip.walked ~= nil, trip.walked and string.format("there after %.0f s", trip.walked) or "could not walk there") end
    guest.stander = Market.stand(trip.body, guest.place.yaw)
    guest.stay = guest.isTest and TEST_LOOKS or between(LOOKS)
    enter(guest, "look")
end

-- A place nobody else uses, or nil.
local function freePlace(places, notThis)
    for _, place in ipairs(places) do
        local isFree = place ~= notThis
        for _, guest in ipairs(guests) do isFree = isFree and guest.place ~= place end
        if isFree then return place end
    end
    return nil
end

-- Looks at the goods, steps to another place once, and then has something in the hands.
function phases.look(guest)
    if guest.seconds < guest.stay then Market.live(guest.stander, false); return end
    local next = not guest.hasMoved and not guest.isTest and freePlace(guest.places, guest.place)
    guest.hasMoved = true
    if next then
        guest.place, guest.trip.stand, guest.stay = next, next, between(SECOND_LOOK)
        guest.stander.yaw, guest.stander.wanted = next.yaw, next.yaw
        guest.trip.body.ai:MoveToLocation(next, 5, true, true, false, false, nil, true)
        enter(guest, "look")
        return
    end
    Actors.pickUp(guest.trip.body, guest.item or "Basket")
    Core.log(string.format("VISITORS %s goes home with %s", guest.who.name, guest.item or "nothing special"))
    enter(guest, "leave")
end

function phases.leave(guest)
    if Travel.walkOff(guest.trip, guest.trip.from, guest.isTest and TEST_LEAVE or LONGEST_LEAVE) then letGo(guest, "the visit is over") end
end

local function advance(guest)
    if not Core.isValid(guest.who.npc) or not Actors.isUsable(guest.trip.body) then lost(guest, guest.who.name .. " is gone"); return end
    if Actors.isBusy(guest.trip.body) then return end -- you are talking to them
    guest.seconds = guest.seconds + 1
    if guest.phase ~= "come" then
        local metres = World.metres(World.place(guest.who.npc), guest.place)
        if metres > GO then lost(guest, "the game took them away"); return end
        if World.metersToPlayer(guest.who.npc) > GO then letGo(guest, "you went away"); return end
    end
    phases[guest.phase](guest)
end

---------------------------------------------------------------- fetching a group
local function startGroup(village, count, goal, stall, isTest)
    local sold = not isTest and offer(stall) or nil
    if not isTest and not sold then Core.log("VISITORS the stall is closed, so nobody comes now"); return end
    group = { village = village, left = count, goal = goal, stall = stall, isTest = isTest, sold = sold, at = math.floor(math.random() * #village.people),
        search = Travel.newSearch(goal, village.place, isTest and TEST_FROM or FROM), number = 0, tries = 0, pause = 0 }
end

local function nobodyHere(id)
    for _, guest in ipairs(guests) do
        if guest.who.id == id then return false end
    end
    return true
end

-- One small job per call: first the way in, then one person after the other.
local function groupStep()
    local now = group
    if not now.from then
        now.from = Travel.search(now.search)
        if now.from then now.places = Market.customerPlaces(now.stall, now.goal, now.from, now.isTest and not now.stall and NEXT_TO_YOU or nil) end
        return
    end
    if now.pause > 0 then now.pause = now.pause - 1; return end
    local people = now.village.people
    if now.left <= 0 or now.tries >= #people or #guests >= MOST_AT_ONCE or Actors.count() >= MOST_BORROWED then
        group = nil
        if now.isTest and now.number == 0 then test.why = "find, nobody has time" end
        return
    end
    now.tries, now.at = now.tries + 1, now.at + 1
    local who, place = people[now.at % #people + 1], freePlace(now.places)
    if not place then group = nil; return end
    if not nobodyHere(who.id) or not Travel.hasTime(who.npc) then return end
    local trip, why = Travel.take(who)
    if not trip then Core.log("VISITORS " .. why); return end
    local known = about(now.village)
    Travel.send(trip, now.number > 0 and Travel.standAt(Plan.beside(now.from, now.goal, BESIDE)) or now.from, place)
    guests[#guests + 1] = { who = who, trip = trip, places = now.places, place = place, phase = "come", seconds = 0, isTest = now.isTest,
        item = now.sold and Plan.purchase(now.sold.sale, known.lack and Words.KINDS[known.lack].items, math.random) }
    now.left, now.number, now.tries, now.pause = now.left - 1, now.number + 1, 0, BETWEEN
    Core.log(string.format("VISITORS %s from %s comes to buy %s", who.name, known.name, guests[#guests].item or "something"))
end

---------------------------------------------------------------- the day
local function dayOf(time)
    return string.format("%.0f/%.0f", time.season, time.day)
end

local function planDay(time)
    local goal, _, stall = Market.meetingPlace()
    local sold = stall and offer(stall)
    local kinds, factor, villages = 0, 1, {}
    for _ in pairs(sold and sold.kinds or {}) do kinds = kinds + 1 end
    local ok, module = pcall(require, "neighbours")
    if ok and type(module) == "table" and module.guests then factor = module.guests() end
    for _, village in ipairs(Map.villages) do
        villages[#villages + 1] = { id = village.id, metres = goal and World.metres(goal, village.place) or 99999, word = about(village).word, people = #village.people }
    end
    local number = Plan.howMany(kinds, factor)
    local groups = Plan.day(villages, number, math.random)
    saved.day, saved.plan = dayOf(time), Plan.write(groups)
    Core.log(string.format("VISITORS plan for the day: %.0f people in %.0f groups, %.0f kinds of goods, guests %.2f%s | %s", number, #groups, kinds, factor,
        isReal() and "" or " (only written down)", saved.plan))
end

-- The next group is due: only when you are close enough to see them.
local function dayStep(time)
    local groups = Plan.read(saved.plan)
    local first = groups[1]
    if not first or time.exact < first.hour then return end
    local isOld = time.exact - first.hour > TOO_LATE or time.exact > LATE
    if not isOld and isReal() then
        if ticks % (TICKS_PER_STEP * 5) ~= 0 or #guests + first.count > MOST_AT_ONCE or Actors.count() >= MOST_BORROWED then return end
        local goal, where, stall = Market.meetingPlace()
        local you, village = World.place((World.player())), villageOf(first.village)
        if not goal or not you or World.metres(goal, you) > COME then return end
        if where == "market" and village and World.metres(you, village.place) > COME then startGroup(village, first.count, goal, stall, false) end
    end
    table.remove(groups, 1)
    saved.plan = Plan.write(groups)
end

---------------------------------------------------------------- one of yours visits a neighbour
local function closest()
    local goal, best, bestMetres = Market.meetingPlace(), nil, NEIGHBOUR
    for _, village in ipairs(goal and Map.villages or {}) do
        local metres = World.metres(goal, village.place)
        if metres < bestMetres and metres > COME then best, bestMetres = village, metres end
    end
    return best, goal
end

-- IDs of villagers start with NPC_. Anybody else in the family is a player.
local function isFamily(npc)
    local out = {}
    npc:AI_CheckIsPlayerPartner(out)
    for _, field in ipairs({ "PartnerID", "MotherID", "FatherID" }) do
        local id = npc.BP_RelationsComponent[field]:ToString()
        if id ~= "" and id ~= "None" and id:sub(1, 4) ~= "NPC_" then return true end
    end
    return out.IsPlayerPartner ~= false
end

local function startOuting()
    saved.nextOuting = saved.clock + DAYS_BETWEEN_OUTINGS * 24 - 2
    local village, goal = closest()
    if village then asking = { list = World.villagers(), at = 0, village = village, goal = goal } end
end

-- A few of your people per call: grown up, without work, close to you, and not of your family.
local function askStep()
    local now = asking
    for _ = 1, ASKED_PER_STEP do
        now.at = now.at + 1
        local npc = now.list[now.at]
        if not npc then
            asking = nil
            Core.log("VISITORS nobody of yours has time for a visit")
            return
        end
        local isFine = Core.isValid(npc) and not World.workplace(npc) and Core.try(function() return npc.BP_CharacterStatsComponent.Age >= 18 and not isFamily(npc) end) == true
        if isFine and World.metersToPlayer(npc) < COME and Actors.canTake(npc) and not Travel.whyNot(npc) then
            local who = Map.describe(npc, 0)
            if who then
                asking = nil
                outing = { who = who, village = now.village, goal = now.goal, phase = "look", search = Travel.newSearch(now.goal, now.village.place, FROM) }
                return
            end
        end
    end
end

local function endOuting(why)
    local gone = outing
    outing = nil
    if gone and gone.trip and not Travel.goHome(gone.trip, why) then problems = problems + 1 end
end

local function outingStep()
    local now, time = outing, World.time()
    if now.trip and (not Core.isValid(now.who.npc) or not Actors.isUsable(now.trip.body)) then endOuting("they are gone"); return end
    if now.phase == "look" then
        now.from = Travel.search(now.search)
        if not now.from then return end
        local trip, why = Travel.take(now.who)
        if not trip then Core.log("VISITORS " .. why); outing = nil; return end
        now.trip, now.phase = trip, "go"
        Core.log(string.format("VISITORS %s sets off to visit %s", now.who.name, about(now.village).name))
    elseif Actors.isBusy(now.trip.body) then return
    elseif now.phase == "go" then
        if not Travel.walkOff(now.trip, now.from, LONGEST_LEAVE * 2) then return end
        local host = now.village.vendors[1]
        local there = Core.isValid(host.npc) and World.place(host.npc) or nil
        if not there then endOuting("there is nobody to visit"); return end
        Travel.place(now.trip, { X = there.X + 150, Y = there.Y, Z = there.Z - 95 }, there)
        now.phase, now.backAt = "there", saved.clock + STAYS_OUT
    elseif now.phase == "there" then
        Travel.hold(now.trip)
        if saved.clock < now.backAt and time.exact < LATE then return end
        if World.metres(World.place((World.player())), now.goal) > COME then
            endOuting("back from the visit, you were not there")
            return
        end
        local home = now.trip.home
        Travel.send(now.trip, now.from, { X = home.X, Y = home.Y, Z = home.Z })
        now.phase = "back"
    else
        local state, why = Travel.come(now.trip)
        if state == "coming" then return end
        if state == "there" then Core.say(Plan.tale(now.who.name, about(now.village)), nil, "news") end
        endOuting(why or "back from the visit")
    end
end

---------------------------------------------------------------- the test: one visitor comes and goes home again
local function finishTest()
    test.result = test.why and "failed: " .. test.why or "passed"
    Core.save("visitors_tests")
    Core.log("VISITORS TEST " .. test.result)
end

local function checkHome(after)
    after.seconds = after.seconds + 1
    local metres = Core.isValid(after.who.npc) and World.metres(World.place(after.who.npc), after.home) or 99999
    after.first = after.first or metres
    if after.seconds < 10 and metres < NOT_HOME then return end
    local isFine = after.first <= OFF_THE_SPOT and metres < NOT_HOME
    testLog("home", isFine, string.format("%s stood %.1f m from the old place, %.1f m after %.0f s", after.who.name, after.first, metres, after.seconds))
    if not isFine then test.why = test.why or "home, they did not stay where they stood before" end
    finishTest()
end

local function testStep()
    if group then groupStep()
    elseif guests[1] then advance(guests[1])
    elseif test.after then checkHome(test.after)
    elseif test.why then finishTest()
    elseif Map.villages or Map.lookAround() then
        local you, best, bestMetres = World.place((World.player())), nil, 99999
        for _, village in ipairs(Map.villages) do
            local metres, hasSome = World.metres(you, village.place), false
            for _, who in ipairs(village.people) do hasSome = hasSome or metres > COME and metres < bestMetres and Travel.hasTime(who.npc) end
            if hasSome then best, bestMetres = village, metres end
        end
        if not best then test.why = "find, nobody has time"; return end
        Core.log(string.format("VISITORS TEST step find passed: %s, %.0f m away, %.0f people without a stall", about(best).name, bestMetres, #best.people))
        local goal, _, stall = Market.meetingPlace()
        local isClose = stall and World.metres(goal, you) <= TEST_STALL
        startGroup(best, 1, isClose and goal or you, isClose and stall or nil, true)
    end
end

local function sendEverybodyHome(why)
    while #guests > 0 do letGo(guests[#guests], why) end
    endOuting(why)
    group, asking = nil, nil
end

-- Stand next to a market stall, or on open ground. Takes about a minute and a half, nothing to do.
function Visitors.startTest()
    if test and not test.result then return end
    Core.log("VISITORS TEST starts")
    sendEverybodyHome("the test needs the place")
    for _, what in ipairs({ "bring", "walk", "home" }) do results[what] = nil end
    test, problems = {}, 0
end

-- nil = still running or never started
function Visitors.testResult()
    return test and test.result or nil
end

---------------------------------------------------------------- called by main.lua
local function passed(now)
    local last = lastTime
    lastTime = { exact = now.exact, day = now.day, season = now.season }
    if not last then return 0 end
    local days = now.season ~= last.season and 1 or now.day - last.day
    return math.max(0, math.min(now.exact - last.exact + 24 * days, 48))
end

function Visitors.worldLoaded()
    saved = Core.village("visitors")
    saved.clock = saved.clock or 0
    guests, outing, asking, group, test, lastTime, ticks, problems = {}, nil, nil, nil, nil, nil, 0, 0
    Map.forget()
    Travel.worldLoaded()
    Core.log(string.format("VISITORS mode %s, bring=%s walk=%s home=%s", mode, tostring(results.bring), tostring(results.walk), tostring(results.home)))
    if mode == "real" and not hasPassed() then Core.log("VISITORS the test has not passed, so nobody is brought here") end
end

local function step()
    local time = World.time()
    if not time then return end
    local hours = passed(time)
    saved.clock = saved.clock + hours
    if not Travel.isReady() then return end
    if mode == "test" and not test and not hasPassed() then Visitors.startTest() end
    if test and not test.result then testStep(); return end
    if mode == "off" then return end
    if hours > SKIPPED or time.exact > LATE + 1 then sendEverybodyHome("it is late or you skipped time") end
    if not Map.villages and not Map.lookAround() then return end
    if outing then outingStep() end
    if saved.day ~= dayOf(time) then
        if time.exact >= MORNING then planDay(time) end
    elseif group then groupStep()
    elseif asking then askStep()
    elseif not outing and isReal() and time.exact >= OUT_FROM and time.exact <= OUT_TO and saved.clock >= (saved.nextOuting or 0) then startOuting()
    else dayStep(time) end
end

-- Everybody moves once a second, but not all in the same tick.
function Visitors.tick()
    ticks = ticks + 1
    if ticks % TICKS_PER_STEP == 0 then step() end
    local isTesting = test and not test.result
    for index = #guests, 1, -1 do
        local guest = guests[index]
        if guest.phase ~= "leave" and Actors.isUsable(guest.trip.body) and not Actors.isBusy(guest.trip.body) then
            Travel.hold(guest.trip)
            if guest.phase == "look" and guest.seconds > 3 then Market.turn(guest.stander) end
        end
        if not isTesting and (ticks + index) % TICKS_PER_STEP == 0 then advance(guest) end
    end
end

function Visitors.stop()
    sendEverybodyHome("the mod was stopped")
    if test and not test.result then
        test.why = test.why or "stopped"
        finishTest()
    end
end

function Visitors.summary()
    local parts = {}
    for _, guest in ipairs(guests) do parts[#parts + 1] = guest.who.name end
    local text = #parts > 0 and table.concat(parts, ", ") .. " from other villages are here." or "No visitors right now."
    return outing and outing.trip and text .. " " .. outing.who.name .. " is visiting a neighbour." or text
end

-- For conversations, same form as furnishing.facts
function Visitors.facts()
    local list = {}
    if #guests > 0 and not guests[1].isTest then list[1] = { flag = "visitors", topic = "the people from other villages at the stall", text = "People from other villages are here to buy." } end
    return list
end

return Visitors
