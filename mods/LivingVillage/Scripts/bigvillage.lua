-- Big villages: watches who freezes and why, helps them, lets far villagers rest, and keeps the building limit away.
-- Watching is always on and changes nothing. Helping, resting and the limit each have their own switch in config.txt.
--
-- Every tick does one small job: a look at three villagers, or one waiting job from the list. So a bigger village takes longer
-- to get through, but never longer per tick.
local Core = require("core")
local World = require("world")
local Actors = require("actors")
local Plan = require("bigvillage_plan")
local Game = require("bigvillage_game")

local BigVillage = { name = "Big village" }

local PEOPLE_PER_TICK = 3
local SHORTEST_ROUND = 5 -- seconds. Small villages don't need more
local OUT_OF_TOUCH = 60 -- seconds without a look at somebody, on top of two rounds. Then counting starts again
local LIST_AGE = 60 -- seconds before the list of villagers is fetched again
local REPORT = 30 -- seconds between two lines in the log
local FROZEN, WAITING = 45, 180 -- seconds without moving
local REPEAT = 300 -- seconds until somebody who is still frozen is written down again
local PATIENCE = 60 -- seconds to see whether help worked
local GAVE_UP = 600 -- seconds until the doctor tries somebody again
local UNSEEN = 150 -- metres. Closer than that somebody is only moved when they are not on the screen
local REST_AT, WAKE_AT = 200, 160 -- metres
local MAP_TIME = 3 -- seconds to build the walking map again before somebody wakes up
local RESTARTS = 3 -- a villager whose routine starts again by itself this often is left alone
local TEST_PHASE, TEST_SETTLE = 240, 100 -- seconds
local WORK_FROM, WORK_HOURS = 8, 10

local doctorOn, capOn = Core.enabled("bigvillage_doctor"), Core.enabled("bigvillage_cap")
local restMode = Core.text("bigvillage_rest", "no") -- yes, no, or test: on and off in turns, with measurements
local ROOM = Core.number("bigvillage_room", 5)

local mark = Core.store("bigvillage") -- resting = "1" while somebody's routine is stopped by us. Survives Ctrl+R

local loaded, numbersRead, now, ticks = false, false, 0, 0
local people, queue, position, listAt, roundAt, round = {}, {}, 1, nil, 0, 0
local roundTime = 0
local urgent, todo, resting, patient = {}, {}, {}, nil
local wakeList, restTick = {}, 0
local frames, lastFrames, lastClock = Plan.newFrames(), nil, nil
local hour, reportAt, ours = {}, 0, { spent = 0, ticks = 0, longest = 0 }
local village, capLooks, capText, bookText, bookBase = nil, nil, nil, nil, nil
local rates, rateLooks, checkWork = {}, 0, false
local compareAt, complained = nil, {}
local helped, restTest = { 0, 0, 0, failed = 0 }, nil
local lastCounts

local function later(fn)
    todo[#todo + 1] = fn
end

-- One villager who can't be read must not stop the module.
local function careful(label, fn)
    local ok, problem = pcall(fn)
    if not ok and not complained[label] then
        complained[label] = true
        Core.log("BIG ERROR " .. label .. ": " .. tostring(problem))
    end
    return ok
end

local function who(person)
    person.name = person.name or Game.name(person.npc)
    return string.format("%s %s [%s]", person.name, person.id, Game.job(person.npc) or "no job")
end

local function at(place)
    return string.format("(%.0f %.0f %.0f)", place.X, place.Y, place.Z)
end

---------------------------------------------------------------- the recorder
local function nearest(person)
    local best, distance
    for _, other in pairs(people) do
        if other ~= person and other.place then
            local d = World.metres(other.place, person.place)
            if not distance or d < distance then best, distance = other, d end
        end
    end
    return best, distance
end

local function describe(person, title, seconds, you)
    if not Core.isValid(person.npc) or not person.place then return end
    local facts = Game.details(person)
    local other, distance = nearest(person)
    facts.nextTo, facts.nextToStands = distance, other ~= nil and (other.frozen ~= nil or other.still > 10)
    local suspect, reason = Plan.suspect(facts)
    person.suspect = suspect
    Core.log(string.format("BIG %s %s: %.0f s without moving, at %s, %.0f m from you | %s%s | next to them %s, %s m, %s",
        title, who(person), seconds, at(person.place), World.metres(person.place, you),
        title == "FROZEN" and "suspect " .. suspect .. ", " .. reason .. " | " or "", facts.text,
        other and (other.name or other.id) or "nobody", distance and string.format("%.1f", distance) or "?",
        facts.nextToStands and "also standing" or "busy"))
end

local function thaw(person, why)
    local frozen, help = person.frozen, person.help
    person.frozen = nil
    Core.log(string.format("BIG %s is fine again after %.0f s: %s", who(person), now - frozen.since, why))
    if help and help.step > 0 then
        helped[help.step] = helped[help.step] + 1
        Core.log(string.format("BIG DOCTOR step %.0f helped %s", help.step, person.name))
    end
    person.help = nil
end

-- Borrowed by a module, asleep or talking to you: standing still is fine then.
local function isExcused(person)
    return resting[person.id] ~= nil or not Actors.canTake(person.npc)
end

local function watch(person, mode, still, moved, you)
    local brain = true
    if still > 10 or person.frozen then brain = Game.brainRuns(person.npc) end
    person.off = not brain and not isExcused(person)
    local isFrozen = mode == "walk" and still >= FROZEN or person.off
    if person.frozen and (moved or not isFrozen and person.mode ~= "walk") then
        thaw(person, moved and "walking" or "doing something else")
    elseif isFrozen and not person.frozen and not isExcused(person) then
        person.frozen = { since = now - still, loggedAt = nil }
    end
    if person.frozen and (not person.frozen.loggedAt or now - person.frozen.loggedAt >= REPEAT) then
        person.frozen.loggedAt = now
        urgent[#urgent + 1] = function()
            if person.frozen then describe(person, "FROZEN", now - person.frozen.since, you) end
        end
    end
    if mode == "wait" and still >= WAITING and not person.waiting and not isExcused(person) then
        person.waiting = true
        later(function() describe(person, "WAITING", still, you) end)
    end
    if moved or mode ~= "wait" then person.waiting = false end
end

local considerRest, checkRester

local function lookAt(npc, you)
    if not Core.isValid(npc) then return end
    local id = npc.ID:ToString()
    local person = people[id]
    -- The same villager can arrive as a new Lua object every time, so only the ID says who it is.
    if not person or not Core.isValid(person.npc) then
        person = { id = id, npc = npc, still = 0 }
        people[id] = person
    end
    person.round = round
    if patient and patient.person == person then return end
    local place, state, task = Game.look(person)
    if not place then return end
    local still, moved = Plan.follow(person, place, now, Plan.mode(state, task), OUT_OF_TOUCH + 2 * roundTime)
    person.place, person.still, person.distance = place, still, World.metres(place, you)
    if resting[id] then checkRester(resting[id]); return end
    if moved and person.distance > REST_AT then
        hour.farMoving = math.max(hour.farMoving or 0, person.distance)
    end
    watch(person, person.mode, still, moved, you)
    considerRest(person)
end

local function startRound()
    if listAt and now - roundAt < SHORTEST_ROUND then return false end
    for id, person in pairs(people) do
        if person.round ~= round then people[id] = nil end
    end
    if round > 0 then roundTime = now - roundAt end
    roundAt, round, position = now, round + 1, 1
    if not listAt or now - listAt >= LIST_AGE then
        queue, listAt = World.villagers(), now
        return false -- enough for one tick
    end
    return true
end

local function lookAround()
    if not queue[position] and not startRound() then return end
    local you = Game.you()
    for _ = 1, PEOPLE_PER_TICK do
        local npc = queue[position]
        if not npc then return end
        position = position + 1
        careful("looking at a villager", function() lookAt(npc, you) end)
    end
end

local function count()
    local c = { all = 0, walking = 0, frozen = 0, waiting = 0, off = 0, resting = 0, far = 0 }
    for id, person in pairs(people) do
        c.all = c.all + 1
        if resting[id] then c.resting = c.resting + 1
        elseif person.mode == "walk" then c.walking = c.walking + 1 end
        if person.frozen then c.frozen = c.frozen + 1 end
        if person.waiting then c.waiting = c.waiting + 1 end
        if person.off then c.off = c.off + 1 end
        if person.distance and person.distance > REST_AT then c.far = c.far + 1 end
    end
    return c
end

local function countFrames()
    local all, clock = Game.frames(), os.clock()
    if lastFrames then
        Plan.addFrames(frames, all - lastFrames, clock - lastClock)
        Plan.addFrames(hour.frames, all - lastFrames, clock - lastClock)
        if restTest and now - restTest.since >= TEST_SETTLE then Plan.addFrames(restTest.frames, all - lastFrames, clock - lastClock) end
    end
    lastFrames, lastClock = all, clock
end

local function report()
    local c, time = count(), World.time()
    lastCounts = c
    hour.walking, hour.frozen = math.max(hour.walking or 0, c.walking), math.max(hour.frozen or 0, c.frozen)
    Core.log(string.format("BIG %s: %.0f villagers, %.0f should walk, %.0f frozen, %.0f stand and wait, %.0f switched off, %.0f resting, %.0f far away | %s | we take %.2f ms per tick, longest %.0f",
        time and string.format("%02.0f:%02.0f", time.hour, math.floor((time.exact - time.hour) * 60)) or "?", c.all, c.walking, c.frozen, c.waiting, c.off, c.resting, c.far,
        Plan.frameText(frames), ours.spent / math.max(1, ours.ticks), ours.longest))
    local usual = frames.usual
    frames, ours = Plan.newFrames(), { spent = 0, ticks = 0, longest = 0 }
    frames.usual = usual
end

---------------------------------------------------------------- the village doctor
local function finishTreatment()
    local person, body = patient.person, patient.body
    patient = nil
    Actors.giveBack(body)
    if person.help then person.help.at = now end
    local place = Core.isValid(person.npc) and World.place(person.npc)
    if place then person.spot, person.stillSince, person.place = place, now, place end
end

-- Step 1 starts the routine again, step 2 puts them on good ground, step 3 brings them to work or home.
local function treat(person)
    local help = person.help or { step = 0 }
    person.help = help
    if help.at and now - help.at < (help.step == 0 and GAVE_UP or PATIENCE) then return false end
    if help.step >= 3 then
        Core.log("BIG DOCTOR can't help " .. who(person) .. ", next try in " .. GAVE_UP .. " s")
        helped.failed = helped.failed + 1
        help.step, help.at = 0, now
        return false
    end
    if help.step >= 1 and person.distance < UNSEEN and (person.distance < 10 or Game.isSeen(person.npc)) then return false end
    if isExcused(person) then return false end
    local body = Actors.take(person.npc, person.name or person.id)
    if not body then return false end
    help.step = help.step + 1
    local what = "routine started again"
    if help.step == 2 then
        local spot = Game.groundNearby(person)
        if spot then
            Actors.jump(body, spot)
            what = "put on good ground at " .. at(spot)
        else
            help.step = 3
        end
    end
    if help.step == 3 then
        local _, text = Game.sendHomeOrToWork(person.npc)
        what = "brought " .. text
    end
    Core.log(string.format("BIG DOCTOR step %.0f for %s, suspect %s: %s", help.step, who(person), tostring(person.suspect), what))
    patient = { person = person, body = body, backAt = now + 1 }
    return true
end

local function doctor()
    if patient then
        if now >= patient.backAt then finishTreatment() end
        return
    end
    for _, person in pairs(people) do
        -- Written down first, so the log shows how they were before the help.
        if person.frozen and person.suspect and treat(person) then return end
    end
end

---------------------------------------------------------------- far villagers rest
local function restAllowed()
    return restMode == "yes" or (restMode == "test" and restTest ~= nil and restTest.on)
end

local function setMark(value)
    if mark.resting == value then return end
    mark.resting = value
    Core.save("bigvillage")
end

considerRest = function(person)
    if not restAllowed() or person.distance < REST_AT or person.frozen or (person.restarts or 0) >= RESTARTS then return end
    if restTick == ticks or now < (person.askAgain or 0) then return end
    restTick = ticks
    local facts = Game.restFacts(person)
    facts.distance = person.distance
    local reason = Plan.staysAwake(facts, REST_AT)
    if reason then
        person.askAgain = now + PATIENCE
        if person.awakeFor ~= reason then
            person.awakeFor = reason
            Core.log("BIG " .. who(person) .. " stays awake: " .. reason)
        end
        return
    end
    if isExcused(person) then return end
    local wasWorkTime = Game.isWorkTime(person.npc)
    setMark("1")
    local body = Actors.take(person.npc, Game.name(person.npc))
    if not body then return end
    local rester = { id = person.id, person = person, npc = person.npc, body = body, place = person.place, since = now, wasWorkTime = wasWorkTime,
        wasWalking = person.mode == "walk" }
    rester.noMap = Game.dropMap(person.npc)
    resting[person.id] = rester
    hour.rested = (hour.rested or 0) + 1
end

-- Part of every round: does anything need this person, or did the game start their routine again?
checkRester = function(rester)
    if rester.ready then return end
    if Game.isLeaving(rester.npc) ~= false then rester.reason = "leaving the village"
    elseif Game.isOnQuest(rester.person) ~= false then rester.reason = "quest"
    elseif Actors.isBusy(rester.body) then rester.reason = "talking to you"
    elseif Game.brainRuns(rester.npc) then
        rester.person.restarts = (rester.person.restarts or 0) + 1
        rester.reason = "the game started their routine again"
    end
    if not rester.checked and now - rester.since > 30 then
        rester.checked = true
        if not hour.mapChecked then
            hour.mapChecked = true
            Core.log(string.format("BIG rest check %s: walking map switched off=%s, still there after %.0f s=%s", who(rester.person), tostring(rester.noMap),
                now - rester.since, tostring(Game.hasMap(rester.npc))))
        end
    end
end

local function startWaking(rester)
    rester.ready = now + MAP_TIME
    if not Core.isValid(rester.npc) then return end
    Game.bringMapBack(rester.npc)
    -- Only when their time of day changed, or when they were stopped halfway. And never in front of you.
    local workTime = Game.isWorkTime(rester.npc)
    if (workTime ~= rester.wasWorkTime or rester.wasWalking) and (rester.distance > UNSEEN or not Game.isSeen(rester.npc)) then
        local _, text = Game.sendHomeOrToWork(rester.npc)
        Core.log("BIG " .. Game.name(rester.npc) .. " wakes up " .. text)
    end
end

local function finishWaking(rester)
    resting[rester.id] = nil
    Actors.giveBack(rester.body)
    if rester.reason then Core.log("BIG " .. rester.body.name .. " woke up early: " .. rester.reason) end
    if not next(resting) then setMark(nil) end
end

-- At most one person per tick gets up, and one more is called.
local function wakeSome()
    if not next(resting) then return end
    for _, rester in pairs(resting) do
        if rester.ready and now >= rester.ready then finishWaking(rester); break end
    end
    if ticks % 5 == 0 then wakeList = Plan.toWake(resting, Game.you(), WAKE_AT, not restAllowed()) end
    local first = table.remove(wakeList, 1)
    if first and resting[first.id] == first and not first.ready then startWaking(first) end
end

-- Stopping must not leave anybody behind, so here everything happens at once.
local function wakeEverybody()
    for id, rester in pairs(resting) do
        resting[id] = nil
        Core.try(function()
            if Core.isValid(rester.npc) then Game.bringMapBack(rester.npc) end
            Actors.giveBack(rester.body)
        end, "wake up")
    end
    setMark(nil)
end

-- After Ctrl+R the old script is gone, and with it the list of who was resting.
local function wakeLeftOvers()
    if not mark.resting then return end
    local list = World.villagers()
    Core.log("BIG somebody was still resting when the mod started, checking " .. #list .. " villagers")
    for index, npc in ipairs(list) do
        later(function()
            if not Core.isValid(npc) or Game.brainRuns(npc) or not Actors.canTake(npc) then return end
            Game.bringMapBack(npc)
            Actors.wakeUp(npc)
        end)
        if index == #list then later(function() if not next(resting) then setMark(nil) end end) end
    end
end

-- Resting on and off in turns, so one session shows what it gains. The first part of each turn is not measured.
local function runRestTest()
    if restMode ~= "test" then return end
    if restTest and now - restTest.since < TEST_PHASE then return end
    if restTest then
        Core.log(string.format("BIG TEST resting %s: %.0f of %.0f rested | %s", restTest.on and "ON" or "OFF", count().resting, count().all, Plan.frameText(restTest.frames)))
    end
    restTest = { on = restTest == nil or not restTest.on, since = now, frames = Plan.newFrames() }
end

---------------------------------------------------------------- the building limit
local function putCapBack(why)
    if not village or not village["cap.ours"] then return end
    local cap = Game.cap()
    if cap and math.abs(cap.mode - village["cap.ours"]) < 0.01 then
        local after = Game.setCap(village["cap.mode"], village["cap.state"] or village["cap.mode"])
        Core.log(string.format("BIG LIMIT put back, %s: %.3f, now %s", why, village["cap.mode"], tostring(after and after.mode)))
    end
    for _, key in ipairs({ "cap.ours", "cap.mode", "cap.state" }) do village[key] = nil end
    Core.saveVillage("bigvillage")
end

-- The book shows the real limit. If it doesn't fit our sum, the book is right.
local function readBook(cap)
    local text = Game.book()
    if not text or text == bookText then return end
    bookText = text
    local _, limit = Plan.readBook(text)
    local mine = cap.base and Plan.limit(cap.base, cap.mode)
    Core.log(string.format("BIG LIMIT the book says \"%s\", my sum says %s of %s", text, tostring(cap.count), tostring(mine)))
    if limit and limit > 0 and mine and math.abs(limit - mine) > 1 then bookBase = { stage = cap.stage, base = limit / cap.mode } end
end

local function lookAtLimit()
    local cap = Game.cap()
    if not cap or not cap.count or not cap.mode then return end
    readBook(cap)
    local base = bookBase and bookBase.stage == cap.stage and bookBase.base or cap.base
    local text = string.format("%s buildings, limit %s x %.3f = %s, %s", tostring(cap.count), tostring(base), cap.mode,
        base and tostring(Plan.limit(base, cap.mode)) or "?", cap.text)
    if text ~= capText then
        capText = text
        Core.log("BIG LIMIT " .. text)
    end
    if not capOn then putCapBack("switched off in config.txt"); return end
    if village["cap.ours"] and math.abs(cap.mode - village["cap.ours"]) >= 0.01 then
        Core.log(string.format("BIG LIMIT was changed from %.3f to %.3f, not by me. That is the new original", village["cap.ours"], cap.mode))
        village["cap.ours"] = nil
    end
    -- Only believe a number that stays the same for two looks, because it is zero for a moment while a village loads.
    local steady = cap.count == capLooks
    capLooks = cap.count
    local wanted = steady and cap.count > 0 and Plan.raise(cap.count, base, cap.mode, ROOM)
    if not wanted then return end
    if not village["cap.ours"] then village["cap.mode"], village["cap.state"] = cap.mode, cap.state end
    local after = Game.setCap(wanted, math.max(wanted, cap.state or 0))
    if not after or math.abs(after.mode - wanted) > 0.01 then
        capOn = false
        Core.log("BIG LIMIT could not be changed, I leave it alone")
        return
    end
    village["cap.ours"] = after.mode
    Core.saveVillage("bigvillage")
    Core.log(string.format("BIG LIMIT raised for %.0f buildings: %.3f -> %.3f, so from %.0f to %.0f", cap.count, cap.mode, after.mode,
        Plan.limit(base, cap.mode), Plan.limit(base, after.mode)))
    if not village["cap.told"] then
        village["cap.told"] = 1
        Core.say("The building limit now grows with your village.")
    end
end

---------------------------------------------------------------- what the village makes, compared with what it should make
local function readRates(season)
    rateLooks = rateLooks + 1
    for _, building in ipairs(World.buildings()) do
        local from = 1
        local function part()
            if not Core.isValid(building) then return end
            from = Game.addRates(building, from, season, rates)
            if from then later(part) end
        end
        later(part)
    end
end

local function compareWork()
    if rateLooks >= WORK_HOURS / 2 then
        local _, made = World.yesterday()
        local text = Plan.compareWork(rates, rateLooks, WORK_HOURS, made)
        if text then Core.log(string.format("BIG WORK yesterday, with %.0f villagers: %s", count().all, text)) end
    end
    rates, rateLooks = {}, 0
end

---------------------------------------------------------------- called by main.lua
local function newHourBook()
    hour = { frames = Plan.newFrames() }
end

function BigVillage.worldLoaded()
    people, queue, position, listAt, roundAt, round = {}, {}, 1, nil, 0, 0
    urgent, todo, resting, patient, wakeList = {}, {}, {}, nil, {}
    now, ticks, roundTime, restTick, complained = 0, 0, 0, 0, {}
    frames, lastFrames, lastClock, reportAt = Plan.newFrames(), nil, nil, 0
    capLooks, capText, bookText, bookBase, restTest = nil, nil, nil, nil, nil
    rates, rateLooks, checkWork, numbersRead = {}, 0, false, false
    newHourBook()
    village = Core.village("bigvillage")
    loaded = Game.worldLoaded()
    if not loaded then Core.log("BIG ERROR no village found, doing nothing"); return end
    now = Game.seconds()
    reportAt = now + REPORT
    Core.log(string.format("BIG started: doctor=%s rest=%s limit=%s room=%.0f", tostring(doctorOn), restMode, tostring(capOn), ROOM))
    if lastCounts then
        Core.log(string.format("BIG before loading: %.0f villagers, %.0f should walk, %.0f frozen", lastCounts.all, lastCounts.walking, lastCounts.frozen))
        compareAt = now + 90
    end
    wakeLeftOvers()
end

-- Everything the study wants to know once, one line per tick.
local function readNumbers()
    numbersRead = true
    if not Core.isValid(queue[1]) then return end
    for index, read in ipairs(Game.numbers(queue[1])) do
        later(function()
            careful("reading number " .. index, function() Core.log("BIG NUMBERS " .. tostring(read())) end)
        end)
    end
end

local function work()
    now = Game.seconds()
    countFrames()
    if restMode ~= "no" then runRestTest(); wakeSome() end
    if now >= reportAt then
        reportAt = now + REPORT
        report()
        return
    end
    if compareAt and now >= compareAt then
        compareAt = nil
        local c = count()
        Core.log(string.format("BIG after loading: %.0f villagers, %.0f should walk, %.0f frozen", c.all, c.walking, c.frozen))
        return
    end
    if ticks % 25 == 0 then careful("building limit", lookAtLimit); return end
    if doctorOn and ticks % 10 == 5 then careful("doctor", doctor); return end
    if #urgent > 0 then careful("describing a villager", table.remove(urgent, 1)); return end
    if #todo > 0 and ticks % 2 == 0 then careful("a small job", table.remove(todo, 1)); return end
    lookAround()
    if not numbersRead and round >= 2 then readNumbers() end
end

function BigVillage.tick()
    if not loaded then return end
    ticks = ticks + 1
    if not Game.sameWorld() then
        -- Another village is being loaded. Its villagers are new, so the old ones are only forgotten.
        loaded, people, queue, resting, patient, urgent, todo = false, {}, {}, {}, nil, {}, {}
        return
    end
    local start = os.clock()
    work()
    local took = (os.clock() - start) * 1000
    ours.spent, ours.ticks, ours.longest = ours.spent + took, ours.ticks + 1, math.max(ours.longest, took)
end

function BigVillage.newHour(time)
    if not loaded then return end
    Core.log(string.format("BIG HOUR before %02.0f:00: %s | at most %.0f walking and %.0f frozen, farthest villager on the move %s, %.0f went to rest", time.hour,
        Plan.frameText(hour.frames), hour.walking or 0, hour.frozen or 0, hour.farMoving and string.format("%.0f m", hour.farMoving) or "none", hour.rested or 0))
    newHourBook()
    -- A new day comes first with newHour, and the game needs a moment to close its books.
    if checkWork then
        checkWork = false
        compareWork()
    end
    if time.hour >= WORK_FROM and time.hour < WORK_FROM + WORK_HOURS then readRates(time.season) end
end

function BigVillage.newDay()
    checkWork = true
end

function BigVillage.stop()
    if patient then
        Core.try(function() Actors.giveBack(patient.body) end, "give patient back")
        patient = nil
    end
    wakeEverybody()
    Core.try(function() putCapBack("module stopped") end, "put limit back")
    loaded = false
end

-- For the F8 report.
function BigVillage.summary()
    if not loaded then return nil end
    local c = count()
    local parts = { string.format("%.0f villagers, %.0f walking, %.0f frozen.", c.all, c.walking, c.frozen) }
    if c.resting > 0 then parts[#parts + 1] = string.format("%.0f rest far away.", c.resting) end
    if doctorOn then parts[#parts + 1] = string.format("The doctor helped %.0f, %.0f not.", helped[1] + helped[2] + helped[3], helped.failed) end
    return table.concat(parts, " ")
end

return BigVillage
