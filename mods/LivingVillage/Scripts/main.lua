-- Living Village: loads the modules that are switched on in config.txt and keeps them apart.
-- A module that fails again and again is stopped, the others go on.
local Core = require("core")
local World = require("world")

local VERSION = "0.9.0" -- tools/make_release.py reads this line
local MAX_FAILURES = 5
local modules = {}
local current, ready = nil, false -- the loaded world, and whether the modules run in it
local ui -- the window, see ui.lua. nil when it is switched off

-- setting = its switch in config.txt, or nil for something that is always there.
local function load(setting, file)
    if setting and not Core.enabled(setting) then Core.log(setting .. " is off in config.txt"); return nil end
    local ok, module = pcall(require, file)
    if not ok then Core.log("ERROR loading " .. file .. ": " .. tostring(module)); return nil end
    modules[#modules + 1] = { module = module, failures = 0 }
    return module
end

local function guarded(entry, fn, argument)
    if entry.stopped then return end
    local start = os.clock()
    local ok, err = pcall(fn, argument)
    local took = (os.clock() - start) * 1000
    entry.time, entry.worst = (entry.time or 0) + took, math.max(entry.worst or 0, took)
    if ok then return end
    entry.failures = entry.failures + 1
    Core.log("ERROR in " .. entry.module.name .. ": " .. tostring(err))
    if entry.failures >= MAX_FAILURES then
        entry.stopped = true
        if entry.module.stop then pcall(entry.module.stop) end
        Core.say(entry.module.name .. " had problems and was stopped. The game goes on as normal.")
    end
end

-- Only works inside a loaded village.
local function bind(key, label, fn)
    Core.key(key, label, function()
        if not ready or not World.player() then return end
        if ui then ui.answering(fn) else fn() end -- what a key says is shown at once
    end)
end

-- Always on and always first, so the other modules find their data.
modules[1] = { module = require("savedata"), failures = 0 }

-- Only for developers. Has to come before all others, because it changes their settings.
if Core.isTrial() then
    local trial = load(nil, "trial")
    if trial then trial.prepare() end
end

-- What you see: short news below the quests, questions and the page of F3 in a window, speech above heads.
ui = load("ui", "ui")

local production = load("production", "production")

-- Who runs the workplaces: your spouse, once you asked them, or the mod itself at the press of a key.
local spouse = production and Core.text("manager", "spouse") ~= "free" and load(nil, "spouse") or nil
local clearOut = production and load("clear_out", "clearout") or nil
if production then
    bind(Key.F7, "manager", function()
        if ui and ui.press(1) then return end -- "yes" in the window, or it opens the question
        if clearOut and clearOut.key() then return end -- a question of theirs comes first
        if spouse then spouse.talk() else production.toggle() end
    end)
    bind(Key.F6, "lock", function()
        if ui and ui.press(2) then return end
        if not (clearOut and clearOut.refuse()) then production.toggleLock() end -- "no" while the page is open
    end)
end

local storage = load("storage_upgrades", "storage")
if storage then bind(Key.F10, "upgrade storage", storage.upgrade) end

local builders = load("builders", "builders")
if builders then bind(Key.F4, "pause building", builders.togglePause) end

load("families", "families")
load("forestry", "forestry")
load("bigvillage", "bigvillage")
load(nil, "balance")
load("hard_times", "hardtimes")
load("events", "events")
load("neighbours", "neighbours")
load("merchants", "merchants")
load("visitors", "visitors")

local needs = load("needs", "needs")
if ui or needs then bind(Key.F3, "village window", ui and ui.toggle or needs.toggle) end
load("talk", "talk")
load("hauler", "hauler")
load("roads", "roads")
load("economy", "economy")
load("furnishing", "furnishing")
if Core.text("test_items", "") ~= "" then load(nil, "test_items") end

bind(Key.F8, "report", function()
    for _, entry in ipairs(modules) do
        if entry.module.summary then Core.log("REPORT " .. entry.module.name .. ": " .. tostring(Core.try(entry.module.summary, "summary"))) end
    end
    local building = builders and builders.summary() or nil
    if production then production.report(building) elseif building then Core.say(building) end
end)

-- Modules that only care about the clock get newHour(time) and newDay(time) instead of watching it themselves.
-- Once an hour: how much time each module takes, so a slow one shows up in the log.
local function logTimes()
    local parts = {}
    for _, entry in ipairs(modules) do
        parts[#parts + 1] = string.format("%s %.0f (longest %.0f)", entry.module.name, entry.time or 0, entry.worst or 0)
        entry.time, entry.worst = 0, 0
    end
    Core.log("TIME in ms this hour: " .. table.concat(parts, ", "))
end

local lastTime
local function watchClock()
    local time = World.time()
    if not time then return end
    local last = lastTime
    lastTime = time
    if not last or time.hour == last.hour and time.day == last.day then return end
    logTimes()
    for _, entry in ipairs(modules) do
        if entry.module.newHour then guarded(entry, entry.module.newHour, time) end
        if entry.module.newDay and (time.day ~= last.day or time.season ~= last.season) then guarded(entry, entry.module.newDay, time) end
    end
end

local function watchWorld()
    local pawn = World.player()
    if not pawn then return end
    local name = Core.nameOf(pawn)
    if name == current then return end
    current, ready, lastTime = name, false, nil
    Core.log("world loaded: " .. name)
    Core.after(12000, "world ready", function()
        if current ~= name or not Core.mayRun() then return end
        -- In co-op the village lives on the host's computer. A guest must not change anything.
        if World.isHost() == false then
            Core.log("a guest in somebody else's village, so the mod does nothing")
            Core.say("Living Village only works for the host. It stays off here.")
            return
        end
        if World.playerCount() > 1 then Core.say("Living Village was never tested with several players. Better make a copy of your save.") end
        for _, entry in ipairs(modules) do
            if entry.module.worldLoaded then guarded(entry, entry.module.worldLoaded) end
        end
        ready = true
        Core.say("Living Village is loaded. " .. (spouse and spouse.hint() or "F7 turns the Production Manager on or off."))
    end)
end

Core.every(2000, "watchWorld", watchWorld)
Core.every(1000, "clock", function()
    if ready and World.player() then watchClock() end
end)
Core.every(200, "tick", function()
    if not ready or not World.player() then return end
    for _, entry in ipairs(modules) do
        if entry.module.tick then guarded(entry, entry.module.tick) end
    end
end)
Core.log("==== Living Village started, version " .. VERSION)
