-- One session that tries everything nobody has tried in the game yet, in a copy of a village. Only for developers: it runs when the game is
-- started with -lvtrial (play-trial.cmd), never otherwise.
--
-- Every module brings its own test: startTest() and testResult() (nil while it runs, "passed" or "failed: why"). They run one after the
-- other, because they borrow the same people. Meanwhile the hauler and the economy do real work, and every ERROR in the log is counted.
-- Results: TRIAL lines in the log and data/trial.txt.
local Core = require("core")
local World = require("world")

local Trial = { name = "Trial" }

local TESTS = {
    { file = "events", title = "fire, storms and repairs", from = 8, to = 14 }, -- a builder has to be at work, with some hours left
    { file = "neighbours", title = "the neighbouring villages" },
    { file = "merchants", title = "a travelling merchant" },
    { file = "visitors", title = "visitors who come to buy" },
    { file = "roads", title = "villagers on your roads" },
    { file = "furnishing", title = "furnishing a home" },
    { file = "hardtimes", title = "hard times. One villager will leave and one will die" }, -- last, because it costs people
}
-- Most modules test themselves in every mode, and in "real" they go on with whatever has passed. Homes and hard times have a mode for the
-- test, so they only become real in the session after it.
local MODES = { events_mode = "real", neighbours_mode = "real", merchants_mode = "real", visitors_mode = "real", furnishing_mode = "test", hard_times_effects = "test", hauler_mode = "real", economy_mode = "real", roads_mode = "test" }
local LONGEST = 25 * 60 -- seconds for one test, then the next one starts
local FULL_DAY = 24 -- hours with hauler and economy at work
local MOST_ERRORS = 12

local results = Core.store("trial") -- <file> = "passed", "failed: why" or "no result", hours, errors, done
local current, seconds, ticks = nil, 0, 0
local errors = {}

local function keep(key, value)
    results[key] = value
    Core.save("trial")
end

-- Called before the other modules are loaded, so they read these modes.
function Trial.prepare()
    for key, value in pairs(MODES) do Core.override(key, value) end
    if results.furnishing then Core.override("furnishing_mode", "real") end
    if results.hardtimes then Core.override("hard_times_effects", "real") end
    Core.mayTest = function(file) return current ~= nil and current.file == file end
    local log = Core.log
    Core.log = function(text)
        log(text)
        if not text:find("ERROR", 1, true) then return end
        local kind = text:match("ERROR%s+(%u+)") or text:match("^(%u+)") or "other"
        errors[kind] = (errors[kind] or 0) + 1
        results.errors = (tonumber(results.errors) or 0) + 1
        if results.errors <= MOST_ERRORS then results["error" .. results.errors] = text:sub(1, 200) end
    end
end

local function module(file)
    local ok, found = pcall(require, file)
    return ok and found and found ~= true and found.testResult and found or nil
end

local function finish(text)
    Core.log("TRIAL " .. current.file .. ": " .. text)
    keep(current.file, text)
    current = nil
end

-- The first test that isn't done and fits the time of day.
local function nextTest()
    local time = World.time()
    local hour = time and time.hour or 0
    for number, test in ipairs(TESTS) do
        if not results[test.file] and hour >= (test.from or 0) and hour <= (test.to or 24) then
            current, seconds = test, 0
            local found = module(test.file)
            if not found then finish("no result, the module has no test"); return end
            Core.log("TRIAL starts " .. test.file)
            Core.say(string.format("Trial %d of %d: %s.", number, #TESTS, test.title), nil, "urgent")
            if found.startTest then Core.try(found.startTest, "start the test of " .. test.file) end
            return
        end
    end
end

local function summary()
    local parts = {}
    for _, test in ipairs(TESTS) do parts[#parts + 1] = test.file .. " " .. (results[test.file] or "not yet") end
    return table.concat(parts, ", ") .. string.format(", %.0f hours with hauler and economy, %.0f errors", tonumber(results.hours) or 0, tonumber(results.errors) or 0)
end

-- Once a second.
local function look()
    if results.done then return end
    if not current then nextTest() end
    if current then
        seconds = seconds + 1
        local result = Core.try(function() return module(current.file).testResult() end, "result of " .. current.file)
        if result then finish(result) elseif seconds > LONGEST then finish("no result after " .. LONGEST / 60 .. " minutes") end
        return
    end
    for _, test in ipairs(TESTS) do
        if not results[test.file] then return end -- it waits for its time of day
    end
    if (tonumber(results.hours) or 0) < FULL_DAY then
        if not results.told then
            keep("told", "1")
            Core.say("All tests are done. Now just play until the same time tomorrow, so I can watch the hauler and the market.", nil, "urgent")
        end
        return
    end
    keep("done", "1")
    Core.log("TRIAL finished: " .. summary())
    Core.say("The trial is finished, thank you! Press F8 and close the game. This village was only a copy.", nil, "urgent")
end

function Trial.worldLoaded()
    current, ticks = nil, 0
    -- That was only the wrong time of day, so it gets another try.
    if (results.events or ""):find("working hours", 1, true) then keep("events", nil) end
    Core.log("TRIAL " .. summary())
    if not results.told and not results.hello then
        keep("hello", "1")
        Core.say("This is a copy of your village, so nothing here can hurt the real one. The tests start by themselves, I tell you what to do.", nil, "urgent")
    end
end

function Trial.newHour()
    results.hours = (tonumber(results.hours) or 0) + 1
    Core.save("trial")
end

function Trial.tick()
    ticks = ticks + 1
    if ticks % 5 == 0 and ticks > 50 then look() end
end

function Trial.summary()
    return summary()
end

return Trial
