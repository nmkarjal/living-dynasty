-- The real test for hard times: runs by itself when hard_times_effects = test. It tries the four calls nobody has tried before
-- on villagers of the test village and writes down whether the game did what we expect. Only calls that passed are ever used.
local Core = require("core")
local Influence = require("influence")
local People = require("people")
local Game = require("hardtimes_game")

local Test = {}

local TICKS_PER_SECOND = 5
local GROWN_UP = 18
local TEST_MOOD = 15

local results = Core.store("hardtimes_tests") -- mood, sick, leaves, dies = "passed" or "failed", finished = "1"
local steps, step, ticks, subject, before = {}, 0, 0, nil, {}
local used = {}

function Test.passed(what)
    return results[what] == "passed"
end

function Test.failed(what)
    results[what] = "failed"
    Core.save("hardtimes_tests")
end

local function finish(what, ok, text)
    results[what] = ok and "passed" or "failed"
    Core.save("hardtimes_tests")
    Core.log(string.format("HARDTEST %s %s: %s", what, results[what], text))
end

-- Somebody grown up, not of your family, and nobody who was used before.
local function pick()
    for id, person in pairs(People.all()) do
        local free = not used[id] and person.age >= GROWN_UP and person.house and Core.isValid(person.npc) and Game.canLose(person.npc)
        if free and free.group == 1 and not free.hasChildren then
            used[id] = true
            return person
        end
    end
    return nil
end

local function count()
    local number = 0
    for _ in pairs(People.all()) do number = number + 1 end
    return number
end

local function moodText()
    return string.format("mood %.1f, heading for %.1f", subject.stats.CurrentMood, subject.stats.TargetMood)
end

local function isGone()
    return not Core.isValid(subject.npc) or People.all()[subject.id] == nil
end

-- A new person is read once per round, so a step that changes the mood has to wait for that.
steps[1] = { what = "mood", seconds = 75,
    start = function()
        before = { mood = subject.stats.CurrentMood, target = subject.stats.TargetMood }
        Influence.join("test", { mood = function(person) return person.id == subject.id and TEST_MOOD or 0 end })
    end,
    stop = function()
        local up, jump = subject.stats.TargetMood - before.target, math.abs(subject.stats.CurrentMood - before.mood)
        before.ok = up > TEST_MOOD / 3 and up < TEST_MOOD * 1.7 and jump < TEST_MOOD * 1.7
        before.text = string.format("wanted +%d, goal moved by %.1f, mood by %.1f", TEST_MOOD, up, jump)
        Influence.leave("test")
    end }
steps[2] = { what = "mood", seconds = 45, same = true,
    stop = function()
        local rest = subject.stats.TargetMood - before.target
        finish("mood", before.ok and math.abs(rest) < TEST_MOOD / 3, string.format("%s, %.1f left after taking it back", before.text, rest))
    end }
steps[3] = { what = "sick", seconds = 20,
    start = function() before.ok = Game.setSick(subject.npc, true) end,
    stop = function()
        local stayed = subject.npc.IsSick == true
        finish("sick", before.ok and stayed and Game.setSick(subject.npc, false), "stayed sick for 20 seconds: " .. tostring(stayed))
    end }
steps[4] = { what = "leaves", seconds = 420,
    start = function() Game.leaves(subject.npc) end,
    done = isGone,
    stop = function(seconds)
        local leaving = Core.isValid(subject.npc) and Game.isLeaving(subject.npc)
        finish("leaves", isGone() or leaving, string.format("gone=%s leaving=%s after %d s, %d people now", tostring(isGone()), tostring(leaving), seconds, count()))
    end }
steps[5] = { what = "dies", seconds = 120,
    start = function() Game.dies(subject.npc) end,
    done = isGone,
    stop = function(seconds)
        finish("dies", isGone() or Game.isDead(subject.npc), string.format("gone=%s dead=%s after %d s", tostring(isGone()), tostring(Game.isDead(subject.npc)), seconds))
    end }

local function summary()
    local parts = {}
    for _, what in ipairs({ "mood", "sick", "leaves", "dies" }) do parts[#parts + 1] = what .. " " .. (results[what] or "not tried") end
    return table.concat(parts, ", ")
end

-- nil while it runs, "passed", or what did not work.
function Test.result()
    if not results.finished then return nil end
    local bad = {}
    for _, what in ipairs({ "mood", "sick", "leaves", "dies" }) do
        if results[what] ~= "passed" then bad[#bad + 1] = what .. " " .. (results[what] or "not tried") end
    end
    return #bad == 0 and "passed" or "failed: " .. table.concat(bad, ", ")
end

local function begin()
    step, ticks = step + 1, 0
    local now = steps[step]
    if not now then
        results.finished = "1"
        Core.save("hardtimes_tests")
        Core.say("Hard times test finished: " .. summary() .. ". Don't save this game.")
        return
    end
    if now.same then return end
    subject = pick()
    before = {}
    if not subject then
        Core.log("HARDTEST " .. now.what .. ": nobody suitable")
        ticks = now.seconds * TICKS_PER_SECOND
        return
    end
    Core.log(string.format("HARDTEST %s with %s (%s), %s, %d people", now.what, subject.name, subject.id, moodText(), count()))
    now.start()
end

function Test.worldLoaded()
    step, ticks, subject, used = 0, 0, nil, {}
    Influence.leave("test")
    if results.finished then Core.log("HARDTEST already done: " .. summary()) end
end

function Test.tick()
    if results.finished or People.round == 0 then return end
    if step == 0 then
        Core.say("Hard times test: for about 10 minutes I try things on four villagers. One will leave and one will die, so don't save.")
        begin()
        return
    end
    local now = steps[step]
    if not now then return end
    ticks = ticks + 1
    local seconds = math.floor(ticks / TICKS_PER_SECOND)
    if ticks % (TICKS_PER_SECOND * 15) == 0 and subject and Core.isValid(subject.npc) then
        Core.log(string.format("HARDTEST %s after %d s: %s, leaving=%s dead=%s", now.what, seconds, moodText(), tostring(Game.isLeaving(subject.npc)),
            tostring(Game.isDead(subject.npc))))
    end
    if seconds < now.seconds and not (now.done and subject and now.done()) then return end
    if subject then
        local ok, problem = pcall(now.stop, seconds)
        if not ok then finish(now.what, false, tostring(problem)) end
    end
    begin()
end

return Test
