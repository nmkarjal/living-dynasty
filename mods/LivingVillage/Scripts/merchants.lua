-- Travelling merchants: a real merchant of another village sets off in the morning, stands beside your market stall (or at the fire) for some
-- hours with goods on the ground, and goes home. While you are away only the clock runs. They are only taken from home while you are in your
-- village to see them. travel.lua fetches them and brings them home, market.lua knows how to stand there.
--
-- merchants_mode: off. log = writes down who would come. test = brings one merchant, asks you to trade, and takes them home again.
-- real = the full thing, once the test has passed.
local Core = require("core")
local World = require("world")
local Actors = require("actors")
local Plan = require("merchants_plan")
local Ways = require("travel_plan")
local Game = require("merchants_game")
local Travel = require("travel")
local Market = require("market")
local Map = require("neighbours_game")
local Words = require("neighbours_plan")

local Merchants = { name = "Travelling merchants" }

local TICKS_PER_STEP = 5
local SKIPPED = 0.5 -- more hours than this in one step: you slept or skipped time
local DAYS_BETWEEN = math.max(1, Core.number("merchants_days", 2))
local FIRST_HOUR, LAST_HOUR = 6, 9 -- when somebody can set off
local TRY_AGAIN = 12 -- hours, when nobody had time
local COME, GO = 120, 200 -- metres between you and the stall: they appear below the first and go home above the second
local FROM, TEST_FROM = 70, 25 -- metres they walk in
local TEST_STALL = 60 -- metres: a stall this close is used in the test
local MOST_BORROWED = 8 -- by all modules together
local MOST_TIMES = 2 -- one merchant is fetched at most this often per visit
local LAST_CHANCE = 0.5 -- hours before they leave nobody is fetched any more
local NEXT_TO_YOU = 2.5 -- metres, in the test without a stall
local LONGEST_LEAVE, TEST_LEAVE = 60, 8 -- seconds
local LONGEST_STAY = 45 * 60 -- seconds, whatever the clock says
local TRADE_WAIT = 120 -- seconds for you to open the trade window in the test
local OFF_THE_SPOT, NOT_HOME = 3, 30 -- metres
local MOST_PROBLEMS = 2
local LONG_WAY = 1.5 -- metres: further off the chosen place than this is worth a line in the log

local mode = Core.text("merchants_mode", "log")
if mode ~= "off" and mode ~= "test" and mode ~= "real" then mode = "log" end

-- Comes back with the save: clock, next = when the next one may set off, last/<village>, trip/id, trip/village, trip/name, trip/arrive,
-- trip/leave, trip/times
local saved = {}
local results = Core.store("merchants_tests") -- bring, walk, trade, home = "passed" or "failed"

local visit -- somebody who is really here: { vendor, trip, goal, where, stall, search, place, stander, phase, seconds, isTest }
local picking, test = nil, nil
local ticks, lastTime, problems = 0, nil, 0

---------------------------------------------------------------- small helpers
local function hasPassed()
    return results.bring == "passed" and results.trade == "passed" and results.home == "passed"
end

local function mayBring()
    return mode == "real" and hasPassed() and problems < MOST_PROBLEMS
end

-- The neighbours module may be switched off. Then everybody comes from a village that is fine.
local function about(vendor)
    local ok, module = pcall(require, "neighbours")
    local village = ok and type(module) == "table" and module.village and module.village(vendor.owner) or nil
    if not village then return { name = "the village of " .. vendor.name, word = Words.FINE } end
    return { name = village.name, word = village.word or Words.FINE, lackWord = village.lack and Words.word(village.lack), plentyWord = village.plenty and Words.word(village.plenty) }
end

local function endTrip(why)
    Core.log(string.format("MERCHANTS %s is on the way home: %s", saved["trip/name"], why))
    for _, field in ipairs({ "id", "village", "name", "arrive", "leave", "times" }) do saved["trip/" .. field] = nil end
end

local function goHome(why)
    local gone = visit
    visit = nil
    if not gone then return end
    Market.stopMove(gone.stander)
    Market.pack(gone.stander)
    if gone.trip and not Travel.goHome(gone.trip, why) then problems = problems + 1 end
end

local function fail(what, why)
    problems = problems + 1
    Core.log(string.format("MERCHANTS problem with %s: %s", what, why))
    if visit and visit.isTest then
        results[what] = "failed"
        test.why = test.why or what .. ", " .. why
    end
    goHome(why)
end

---------------------------------------------------------------- a visit, one step a second
local phases = {}

local function enter(phase)
    visit.phase, visit.seconds = phase, 0
end

local function testLog(what, isFine, text)
    if not visit.isTest then return end
    results[what] = isFine and "passed" or "failed"
    Core.log(string.format("MERCHANTS TEST step %s %s: %s", what, results[what], text))
end

local function isBusy()
    return Actors.isBusy(visit.trip.body) or Game.isTrading(visit.vendor.npc)
end

local function welcome()
    if visit.isTest then
        Core.say("A merchant is coming. Talk to them and open the trade window, then close it again.", visit.vendor.name, "urgent")
    else
        Core.say(Plan.greeting(visit.vendor.name, about(visit.vendor), visit.where)) -- ui.lua decides how loud
    end
end

-- Where do they walk in from, and where will they stand?
function phases.look()
    local from = Travel.search(visit.search)
    if not from then return end
    visit.place = Market.merchantPlace(visit.stall, visit.goal, from, visit.inFront)
    local trip, why = Travel.take(visit.vendor)
    if not trip then fail("bring", why); return end
    visit.trip, visit.from = trip, from
    Travel.send(trip, from, visit.place)
    enter("come")
end

function phases.come()
    local trip = visit.trip
    if trip.phase ~= "arriving" and isBusy() then return end
    local before = trip.phase
    local state, why = Travel.come(trip)
    if state == "lost" then fail("bring", why); return end
    if trip.phase == "walking" and before ~= "walking" and not visit.isWelcome then
        visit.isWelcome = true
        testLog("bring", true, string.format("%s from %s is here, %s", visit.vendor.name, about(visit.vendor).name, Travel.state(visit.vendor.npc)))
        Actors.pickUp(trip.body, "Basket")
        welcome()
    end
    if state ~= "there" then return end
    testLog("walk", trip.walked ~= nil, trip.walked and string.format("%s was there after %.0f s", visit.vendor.name, trip.walked) or visit.vendor.name .. " could not walk there")
    if trip.off and trip.off > LONG_WAY then Core.log(string.format("MERCHANTS %s stands %.1f m beside the chosen place", visit.vendor.name, trip.off)) end
    Actors.putDown(trip.body)
    visit.stander = Market.stand(trip.body, visit.place.yaw)
    local count = Market.unpack(visit.stander, Words.kindOf(visit.vendor.category), visit.place.outside)
    if visit.isTest then
        Core.log(string.format("MERCHANTS TEST stands at %.0f degrees with %.0f things on the ground, %.1f m off their place", visit.place.yaw, count, visit.stander.off or 0))
    end
    enter("stand")
end

-- In the test. You may already talk to them while they are still walking.
local function watchYou()
    if results.trade ~= "passed" and Game.hasWindow(visit.vendor.npc) then testLog("trade", true, "the trade window opened with " .. visit.vendor.name) end
    visit.hasTalked = visit.hasTalked or Actors.isBusy(visit.trip.body)
end

local function waitForTrade()
    if isBusy() then visit.seconds = math.min(visit.seconds, TRADE_WAIT - 5); return end
    if results.trade ~= "passed" and visit.seconds < TRADE_WAIT then return end
    if results.trade ~= "passed" then
        test.why = test.why or (visit.hasTalked and "trade, you talked to them but no trade window opened" or "trade, nobody opened the trade window")
        testLog("trade", false, test.why)
    end
    enter("leave")
end

function phases.stand()
    if visit.isTest then waitForTrade()
    elseif not isBusy() then
        if World.metersToPlayer(visit.vendor.npc) > GO then goHome("you went away"); return end
        if saved.clock >= (saved["trip/leave"] or 0) or visit.seconds > LONGEST_STAY then enter("leave") end
    end
    if visit.phase == "stand" and not isBusy() then Market.live(visit.stander, true) end
end

-- They take their things and walk off, and are home as soon as you don't see them any more.
function phases.leave()
    if isBusy() then return end
    if visit.seconds == 1 then
        Market.stopMove(visit.stander)
        Market.pack(visit.stander)
        Actors.pickUp(visit.trip.body, "Basket")
    end
    if not Travel.walkOff(visit.trip, visit.from, visit.isTest and TEST_LEAVE or LONGEST_LEAVE) then return end
    if visit.isTest then test.after = { vendor = visit.vendor, home = visit.trip.home, seconds = 0 } end
    goHome("the visit is over")
end

local function advance()
    visit.seconds = visit.seconds + 1
    if not Core.isValid(visit.vendor.npc) or visit.trip and not Actors.isUsable(visit.trip.body) then fail("bring", "the merchant is gone"); return end
    if visit.stander and World.metres(World.place(visit.vendor.npc), visit.place) > GO then fail("bring", "the game took them away while they stood there"); return end
    if visit.isTest and visit.trip then watchYou() end
    phases[visit.phase]()
end

-- goal = the stall, the fire, or you in a test without a stall
local function startVisit(vendor, goal, where, stall, isTest)
    visit = { vendor = vendor, goal = goal, where = where, stall = stall, isTest = isTest, phase = "look", seconds = 0, inFront = isTest and not stall and NEXT_TO_YOU or nil,
        search = Travel.newSearch(goal, vendor.place, isTest and TEST_FROM or FROM) }
end

---------------------------------------------------------------- who comes next
-- One village per step, best first. Calls done(vendor, metres) with somebody who has time, or done(nil).
local function pickStep()
    local now = picking
    local best = now.choose(now.candidates)
    if not best then
        picking = nil
        now.done(nil)
        return
    end
    for index, one in ipairs(now.candidates) do
        if one == best then table.remove(now.candidates, index); break end
    end
    local vendors = best.village.vendors
    local from = math.floor(math.random() * #vendors)
    for number = 1, #vendors do
        local vendor = vendors[(from + number - 1) % #vendors + 1]
        if not Travel.whyNot(vendor.npc) and Map.bagOf(vendor.npc) then
            picking = nil
            now.done(vendor, best.metres)
            return
        end
    end
end

local function startPicking(goal, choose, done)
    local candidates = {}
    for _, village in ipairs(Map.villages) do
        local last = saved["last/" .. village.id]
        candidates[#candidates + 1] = { village = village, metres = World.metres(goal, village.place), word = about(village.vendors[1]).word, last = last and saved.clock - last or nil }
    end
    picking = { candidates = candidates, choose = choose, done = done }
end

local function setOff(vendor, metres, where)
    local time = World.time()
    if not vendor then
        saved.next = saved.clock + TRY_AGAIN
        Core.log("MERCHANTS nobody has time to travel today")
        return
    end
    local arrival = Ways.arrival(metres)
    saved["trip/id"], saved["trip/village"], saved["trip/name"], saved["trip/times"] = vendor.id, vendor.owner, vendor.name, 0
    saved["trip/arrive"], saved["trip/leave"] = saved.clock + arrival - time.exact, saved.clock + Ways.leaves(arrival) - time.exact
    saved["last/" .. vendor.owner], saved.next = saved.clock, saved.clock + DAYS_BETWEEN * 24 - 3
    Core.log(string.format("MERCHANTS %s from %s sets off, %.0f m or %.1f hours to your %s. Arrives in %.1f hours and stays for %.1f%s", vendor.name, about(vendor).name, metres,
        Ways.hours(metres), where, arrival - time.exact, Ways.leaves(arrival) - arrival, mayBring() and "" or " (only written down)"))
end

local function planTrip()
    local goal, where = Market.meetingPlace()
    if not goal then
        saved.next = saved.clock + TRY_AGAIN
        Core.log("MERCHANTS there is no market stall and no campfire to come to")
        return
    end
    startPicking(goal, function(list) return Plan.choose(list, math.random) end, function(vendor, metres) setOff(vendor, metres, where) end)
end

-- Fetches the merchant when they should be here and you are close enough to see them.
local function tripStep()
    if saved.clock >= saved["trip/leave"] then endTrip("it is late"); return end
    if not mayBring() or saved.clock < saved["trip/arrive"] or saved["trip/leave"] - saved.clock < LAST_CHANCE or saved["trip/times"] >= MOST_TIMES then return end
    local vendor = Map.person(saved["trip/id"])
    if not vendor or not Core.isValid(vendor.npc) then
        if Map.lookAround() and not Map.person(saved["trip/id"]) then endTrip("they can't be found any more") end
        return
    end
    if ticks % (TICKS_PER_STEP * 10) ~= 0 or Actors.count() >= MOST_BORROWED then return end
    local goal, where, stall = Market.meetingPlace()
    local you = World.place((World.player()))
    local metres = goal and you and World.metres(goal, you) or 99999
    if metres > COME or World.metersToPlayer(vendor.npc) < COME or Travel.whyNot(vendor.npc) then return end
    saved["trip/times"] = saved["trip/times"] + 1
    startVisit(vendor, goal, where, stall, false)
end

---------------------------------------------------------------- the test: one merchant comes and goes home again
local function finishTest()
    test.result = test.why and "failed: " .. test.why or "passed"
    Core.save("merchants_tests")
    Core.log("MERCHANTS TEST " .. test.result)
end

-- Their own life goes on. Are they still at home after ten seconds?
local function checkHome(after)
    after.seconds = after.seconds + 1
    local metres = Core.isValid(after.vendor.npc) and World.metres(World.place(after.vendor.npc), after.home) or 99999
    after.first = after.first or metres
    if after.seconds < 10 and metres < NOT_HOME then return end
    local isFine = after.first <= OFF_THE_SPOT and metres < NOT_HOME
    results.home = isFine and "passed" or "failed"
    Core.log(string.format("MERCHANTS TEST step home %s: %s stood %.1f m from the old place, %.1f m after %.0f s, %s", results.home, after.vendor.name, after.first, metres,
        after.seconds, Travel.state(after.vendor.npc)))
    if not isFine then test.why = test.why or "home, they did not stay where they stood before" end
    finishTest()
end

local function nearestFirst(list)
    local best
    for _, one in ipairs(list) do
        if one.metres > COME and (not best or one.metres < best.metres) then best = one end
    end
    return best
end

local function testStep()
    if visit then advance()
    elseif test.after then checkHome(test.after)
    elseif test.why then finishTest()
    elseif picking then pickStep()
    elseif Map.villages or Map.lookAround() then
        local you = World.place((World.player()))
        startPicking(you, nearestFirst, function(vendor, metres)
            if not vendor then test.why = "find, no merchant has time"; return end
            Core.log(string.format("MERCHANTS TEST step find passed: %s from %s, %.0f m away", vendor.name, about(vendor).name, metres))
            local goal, where, stall = Market.meetingPlace()
            if stall and World.metres(goal, you) <= TEST_STALL then startVisit(vendor, goal, where, stall, true) else startVisit(vendor, World.place((World.player())), "market", nil, true) end
        end)
    end
end

-- Stand next to a market stall, or on open ground. Takes about two minutes, and you have to open the trade window once.
function Merchants.startTest()
    if test and not test.result then return end
    Core.log("MERCHANTS TEST starts")
    goHome("the test needs somebody")
    for _, what in ipairs({ "bring", "walk", "trade", "home" }) do results[what] = nil end
    test, picking, problems = {}, nil, 0
end

-- nil = still running or never started
function Merchants.testResult()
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

function Merchants.summary()
    if visit and visit.trip then return visit.vendor.name .. " is visiting." end
    return saved["trip/id"] and saved["trip/name"] .. " is on the road." or "No merchant is on the road."
end

function Merchants.worldLoaded()
    saved = Core.village("merchants")
    saved.clock = saved.clock or 0
    visit, picking, test, lastTime, ticks, problems = nil, nil, nil, nil, 0, 0
    Map.forget()
    Travel.worldLoaded()
    Core.log(string.format("MERCHANTS mode %s, bring=%s walk=%s trade=%s home=%s. %s", mode, tostring(results.bring), tostring(results.walk), tostring(results.trade),
        tostring(results.home), Merchants.summary()))
    if mode == "real" and not mayBring() then Core.log("MERCHANTS the test has not passed, so nobody is brought here") end
end

local function step()
    local time = World.time()
    if not time then return end
    local hours = passed(time)
    saved.clock = saved.clock + hours
    if not Travel.isReady() then return end
    if mode == "test" and not test and not hasPassed() then Merchants.startTest() end
    if test and not test.result then testStep(); return end
    if visit and hours > SKIPPED then goHome("you slept or skipped time") end
    if visit then advance(); return end
    if mode == "off" then return end
    if picking then pickStep()
    elseif saved["trip/id"] then tripStep()
    elseif time.hour >= FIRST_HOUR and time.hour <= LAST_HOUR and saved.clock >= (saved.next or 0) and (Map.villages or Map.lookAround()) then planTrip() end
end

function Merchants.tick()
    ticks = ticks + 1
    if visit and visit.trip and (visit.phase == "come" or visit.phase == "stand") and not isBusy() then
        Travel.hold(visit.trip)
        if visit.stander then Market.turn(visit.stander) end
    end
    if ticks % TICKS_PER_STEP == 0 then step() end
end

function Merchants.stop()
    goHome("the mod was stopped")
    picking = nil
    if test and not test.result then
        test.why = test.why or "stopped"
        finishTest()
    end
end

-- For conversations, same form as furnishing.facts
function Merchants.facts()
    if not visit or not visit.trip or visit.isTest then return {} end
    return { { flag = "merchant", topic = "the merchant who is visiting", text = string.format("%s from %s is here today to trade.", visit.vendor.name, about(visit.vendor).name) } }
end

return Merchants
