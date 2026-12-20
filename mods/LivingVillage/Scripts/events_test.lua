-- The real test for events. It tries everything that was never tried in the game, on one wall, one roof, one piece of firewood and one villager,
-- and puts all of it back. Only what passed is ever used with events_mode = real. Results are kept in data/events_tests.txt.
--
-- Events.startTest() runs it at once, in any mode, in about 3 minutes (7 at most). One log line per step, then "EVENTS TEST passed" or
-- "EVENTS TEST failed: ...". With events_mode = test it starts when you stand next to a house, and afterwards shows one fire and one feast.
local Core = require("core")
local Influence = require("influence")
local People = require("people")
local World = require("world")
local N = require("names")
local Game = require("events_game")
local Repairs = require("repairs")

local Test = {}

local NEAR = 60 -- metres between you and the house
local DAMAGED, TORN = 0.45, 0.4
local TEST_MOOD, TEST_SPEED = 15, 0.6
local GROWN_UP = 16
local HOURS_FOR_BUILDERS = 2.5 -- this much of their working day must be left
local SPEED = N.ST_Event_CharacterMultipliers.WorkingSpeed

local results = Core.store("events_tests") -- <what> = "passed" or "failed", how = "call" or "write", finished = "1"
local hooks, isAutomatic, hasAsked = nil, false, false
local run, outcome = nil, nil -- run = { step, seconds, problems, target, show, and what the steps remember }

---------------------------------------------------------------- what the others ask
function Test.passed(what)
    -- Hard times tries the same mood value in its own test.
    return results[what] == "passed" or what == "mood" and Core.store("hardtimes_tests").mood == "passed"
end

function Test.hasFailed(what)
    return results[what] == "failed"
end

function Test.failed(what)
    results[what] = "failed"
    Core.save("events_tests")
end

-- How the condition of a part is changed: with the game's function, or by setting the value.
function Test.how()
    return results.how or "call"
end

function Test.isRunning()
    return run ~= nil
end

function Test.result()
    return outcome
end

local function finish(what, ok, text)
    results[what] = ok and "passed" or "failed"
    Core.save("events_tests")
    Core.log(string.format("EVENTS TEST %s %s: %s", what, results[what], text))
    if run and not ok then run.problems[#run.problems + 1] = what .. " (" .. text .. ")" end
end

---------------------------------------------------------------- breaking and repairing one part
local function textOf(needs)
    local parts = {}
    for _, need in ipairs(needs) do parts[#parts + 1] = string.format("%.0f %s", need.count, need.item) end
    return table.concat(parts, ", ")
end

local function number(value)
    return value and string.format("%.2f", value) or "unreadable"
end

-- Back to how we found it, whatever happened.
local function putBack(part)
    if not part or not part.before then return end
    local now = Repairs.condition(part.actor)
    if now and now < part.before - 0.02 and not Repairs.repair(part.actor) then Repairs.setCondition(part.actor, part.before, "write") end
    Repairs.refresh(part.building)
end

local function breakPart(part, value, how)
    part.before = Repairs.condition(part.actor)
    if not part.before then return false end
    local ok = Repairs.setCondition(part.actor, value, how)
    Repairs.refresh(part.building)
    return ok
end

local function startDamage()
    run.wall = { actor = run.target.parts[1].actor, building = run.target.building }
    local tried = {}
    for _, how in ipairs({ "call", "write" }) do
        if breakPart(run.wall, DAMAGED, how) then results.how = how; break end
        tried[#tried + 1] = how .. " gave " .. number(Repairs.condition(run.wall.actor))
        putBack(run.wall)
    end
    if not results.how then return "the condition did not change as wanted: " .. table.concat(tried, ", ") end
end

local function checkDamage()
    local now = Repairs.condition(run.wall.actor)
    return now ~= nil and math.abs(now - DAMAGED) < 0.05, string.format("a wall of %s from %s to %s with \"%s\", the repair needs %s", run.target.id, number(run.wall.before), number(now), results.how,
        textOf(Repairs.needs(run.wall.actor)))
end

local function startFlames()
    if results.damage ~= "passed" then return "damage did not pass" end
    run.effects = {}
    for _, what in ipairs({ "smoke", "flames" }) do run.effects[#run.effects + 1] = Game.light(what, run.wall.actor) end
    Core.say("Event test: one wall of the " .. run.target.title .. " should look damaged now, with flames and smoke for 20 seconds.")
end

local function putOut()
    local out = true
    for _, effect in ipairs(run.effects or {}) do out = Game.putOut(effect) and out end
    run.effects = {}
    return out
end

local function checkFlames()
    local lit = 0
    for _, effect in ipairs(run.effects) do lit = lit + (Game.isLit(effect) and 1 or 0) end
    local out = putOut()
    return lit == 2 and out, string.format("%.0f of 2 effects burned for 20 seconds, gone afterwards: %s", lit, tostring(out))
end

local function checkRepair()
    if results.damage ~= "passed" then return false, "damage did not pass" end
    local ok = Repairs.repair(run.wall.actor)
    local now = Repairs.condition(run.wall.actor)
    Repairs.refresh(run.wall.building)
    return ok, "the wall is at " .. number(now) .. " after the game's own repair"
end

local function startStorm()
    if results.damage ~= "passed" or results.repair ~= "passed" then return "damage or repair did not pass" end
    local target = Game.roofs(run.target.building)
    for _, building in ipairs(target and {} or World.buildings()) do target = target or Game.roofs(building) end
    if not target then return "no building with roofs" end
    run.roof = { actor = target.parts[1].actor, building = target.building, id = target.id }
    if not breakPart(run.roof, TORN, Test.how()) then return "the roof of " .. target.id .. " could not be damaged" end
end

local function checkStorm()
    local now = Repairs.condition(run.roof.actor)
    local ok = now ~= nil and math.abs(now - TORN) < 0.05
    local repaired = Repairs.repair(run.roof.actor)
    return ok and repaired, string.format("a roof of %s from %s to %s, after the repair %s", run.roof.id, number(run.roof.before), number(now), number(Repairs.condition(run.roof.actor)))
end

---------------------------------------------------------------- storage, people, families
local function checkGive()
    local before = World.stock("Firewood")
    local arrived = Game.give("Firewood", 1)
    return arrived == 1, string.format("1 firewood put in, %.0f arrived, storage %.0f -> %.0f (good year, mild winter)", arrived, before, World.stock("Firewood"))
end

local function checkTake()
    local before = World.stock("Firewood")
    if before < 1 then return false, "no firewood in storage" end
    local taken = World.takeFromStorage("Firewood", 1)
    return taken == 1, string.format("1 firewood taken out, really %.0f, storage %.0f -> %.0f (failed harvest, harsh winter)", taken, before, World.stock("Firewood"))
end

local function wishOf(value, normal)
    return function(person) return person.id == run.subject.id and value or normal end
end

local function readSubject()
    local stats = Core.isValid(run.subject.npc) and run.subject.stats
    return stats and { mood = stats.TargetMood, speed = stats.EventMultipliers[SPEED] }
end

local function startPeople()
    local ids = {}
    for id, person in pairs(People.all()) do
        if person.age >= GROWN_UP then ids[#ids + 1] = id end
    end
    table.sort(ids)
    if #ids == 0 then return "nobody lives here" end
    run.subject = People.all()[ids[1]]
    run.first = readSubject()
    Influence.join("eventstest", { mood = wishOf(TEST_MOOD, 0), speed = wishOf(TEST_SPEED, 1) })
end

local function isSlower(now)
    return now.speed < run.first.speed * 0.85 and now.speed > run.first.speed * 0.3
end

local function isHappier(now)
    return now.mood - run.first.mood > TEST_MOOD / 3
end

local function checkSpeed()
    local now = readSubject()
    Influence.leave("eventstest")
    local after = readSubject()
    if not now then return false, run.subject.name .. " is gone" end
    local up = now.mood - run.first.mood
    finish("mood", isHappier(now) and up < TEST_MOOD * 1.7, string.format("%s, wanted +%.0f, the goal moved by %.1f (feasts, births)", run.subject.name, TEST_MOOD, up))
    return isSlower(now) and math.abs(after.speed - run.first.speed) < 0.02, string.format("%s, wanted %.1f times as fast, %.3f -> %.3f, back at %.3f (fever)", run.subject.name, TEST_SPEED, run.first.speed,
        now.speed, after.speed)
end

local function checkBirth()
    local children, known, unreadable = 0, 0, 0
    for _, person in pairs(People.all()) do
        local parents = Game.parents(person.npc)
        unreadable = unreadable + (parents and 0 or 1)
        if person.age < GROWN_UP then
            children = children + 1
            known = known + (parents and #parents > 0 and 1 or 0)
        end
    end
    return unreadable == 0, string.format("%.0f children, the parents of %.0f are here, %.0f people unreadable", children, known, unreadable)
end

---------------------------------------------------------------- one part, repaired and paid for by a builder
local function isBuilderAtWork()
    local now = World.time().exact
    for _, builder in ipairs(World.builders()) do
        if now >= (builder.start or 8) and now <= (builder.stop or 18) - HOURS_FOR_BUILDERS then return true end
    end
    return false
end

local function startBuilder()
    if not Repairs.isOn() then return "builders don't repair: repair did not pass, or builders or builders_repair is off in config.txt" end
    if not isBuilderAtWork() then return "no builder with enough working hours left today" end
    if not breakPart(run.wall, DAMAGED, Test.how()) then return "the wall could not be damaged again" end
    run.needs = Repairs.needs(run.wall.actor)
    for _, need in ipairs(run.needs) do
        if World.stock(need.item) < need.count then return "not in storage: " .. textOf(run.needs) end
    end
    Repairs.report(run.target.building)
end

local function isRepaired()
    return (Repairs.condition(run.wall.actor) or 0) > 0.9
end

local function checkBuilder(seconds)
    return isRepaired(), string.format("the wall is at %s after %.0f seconds, it costs %s (see the JOB and PART lines)", number(Repairs.condition(run.wall.actor)), seconds, textOf(run.needs))
end

---------------------------------------------------------------- the game's list of events
local function checkList()
    local lines, own = Game.eventTable(), Game.ownEvents()
    for _, line in ipairs(lines) do Core.log("EVENTS TEST event " .. line) end
    return #lines > 0 and own ~= nil, string.format("%.0f events in the game's list, %s", #lines,
        own and string.format("chance %s, last ones %s, %.0f in the history", tostring(own.chance), table.concat(own.names, ", "), own.count) or "what happened can't be read")
end

-- start returns a reason when the step can't be done. check(seconds) returns ok and a text. undo runs when it failed.
local STEPS = {
    { what = "list", seconds = 1, check = checkList },
    { what = "damage", seconds = 2, start = startDamage, check = checkDamage, undo = function() putBack(run.wall) end },
    { what = "flames", seconds = 20, start = startFlames, check = checkFlames, undo = putOut },
    { what = "repair", seconds = 1, check = checkRepair, undo = function() putBack(run.wall) end },
    { what = "storm", seconds = 3, start = startStorm, check = checkStorm, undo = function() putBack(run.roof) end },
    { what = "give", seconds = 1, check = checkGive },
    { what = "take", seconds = 1, check = checkTake },
    { what = "speed", seconds = 75, start = startPeople, check = checkSpeed, undo = function() Influence.leave("eventstest") end,
        isDone = function()
            local now = readSubject()
            return not now or isSlower(now) and isHappier(now)
        end },
    { what = "birth", seconds = 1, check = checkBirth },
    { what = "builder", seconds = 300, start = startBuilder, check = checkBuilder, isDone = isRepaired, undo = function() putBack(run.wall) end },
}
-- Afterwards with events_mode = test, only to look at.
local SHOW = {
    { seconds = 900, start = function() hooks.fire(run.target) end },
    { seconds = 420, start = function() hooks.feast() end },
    { seconds = 1, start = function() Core.say("Event test finished. Please save under a NEW name and load that save once, then I check if the damage is still there.") end },
}

---------------------------------------------------------------- running it
local function nearestTarget(most)
    local best, bestMetres = nil, most
    for _, building in ipairs(Game.possibleTargets()) do
        local metres = World.metersToPlayer(building)
        if metres < bestMetres then best, bestMetres = building, metres end
    end
    return best and Game.target(best)
end

local function undo(step)
    if step.undo then Core.try(step.undo, "put back after " .. step.what) end
end

local function settle(step)
    local ok, good, text = pcall(step.check, run.seconds)
    if not ok then good, text = false, "error: " .. tostring(good) end
    if not good then undo(step) end
    finish(step.what, good, text)
end

local function conclude()
    outcome = #run.problems == 0 and "passed" or "failed: " .. table.concat(run.problems, "; ")
    Core.log("EVENTS TEST " .. outcome)
    Core.say("Event test " .. (#run.problems == 0 and "passed." or string.format("finished, %.0f of %.0f parts failed. Details are in the log.", #run.problems, #STEPS + 1)))
end

local function stopRunning()
    run = nil
    results.finished = "1"
    Core.save("events_tests")
end

-- The next step begins. One that can't begin has failed.
local function nextStep()
    run.step, run.seconds = run.step + 1, 0
    local step = STEPS[run.step]
    if not step then
        if run.step == #STEPS + 1 then conclude() end
        step = run.show and SHOW[run.step - #STEPS]
        if not step then stopRunning(); return end
    end
    if not step.start then return end
    local ok, problem = pcall(step.start)
    if not problem then return end
    run.isRefused = true
    if step.what then undo(step); finish(step.what, false, ok and problem or "error: " .. tostring(problem)) else Core.log("ERROR EVENTS TEST " .. tostring(problem)) end
end

function Test.start()
    if run then return end
    for key in pairs(results) do results[key] = nil end
    run, outcome = { step = 0, seconds = 0, problems = {} }, nil
end

-- Once a second, while the game isn't paused.
function Test.tick()
    if People.round == 0 then return end
    if not run then
        if not isAutomatic or results.finished or not Core.mayTest("events") then return end
        local target = nearestTarget(NEAR)
        if target then
            Test.start()
            run.show, run.target = true, target
        elseif not hasAsked then
            hasAsked = true
            Core.say("Event test: go next to a house, a kitchen or a smithy. It starts by itself and takes about 10 minutes. Only in a village you throw away!")
        end
        return
    end
    if run.step == 0 then
        run.target = run.target or nearestTarget(math.huge)
        if not run.target then
            run.problems[1] = "no finished house, kitchen or smithy"
            conclude()
            stopRunning()
            return
        end
        Core.log("EVENTS TEST starts at " .. run.target.id)
        nextStep()
        return
    end
    run.seconds = run.seconds + 1
    local step = STEPS[run.step]
    if run.isRefused then
        run.isRefused = nil
    elseif step then
        local isDone = run.seconds >= step.seconds or step.isDone and Core.try(step.isDone, "is " .. step.what .. " done")
        if not isDone then return end
        settle(step)
    elseif run.seconds < SHOW[run.step - #STEPS].seconds and hooks.busy() then
        return
    end
    nextStep()
end

-- calls = { fire = function(target), feast = function(), busy = function() }, hurt = { { wanted, is }, ... } from the save
function Test.worldLoaded(calls, hurt, isTestMode)
    if run then outcome = "failed: a village was loaded in the middle of the test" end
    hooks, isAutomatic, hasAsked, run = calls, isTestMode, false, nil
    Influence.leave("eventstest")
    if not isTestMode or not results.finished then return end
    if not results.save and #hurt > 0 then
        local same = 0
        for _, part in ipairs(hurt) do
            if part.is and math.abs(part.is - part.wanted) < 0.1 then same = same + 1 end
        end
        finish("save", same == #hurt, string.format("%.0f of %.0f parts are still damaged after loading", same, #hurt))
    end
    Core.log("EVENTS TEST was done before, delete data/events_tests.txt to run it again")
end

-- Gives everything back when the module stops in the middle.
function Test.stop()
    if not run then return end
    Core.try(putOut, "put out")
    putBack(run.wall)
    putBack(run.roof)
    Influence.leave("eventstest")
    run, outcome = nil, "failed: the module was stopped"
end

return Test
