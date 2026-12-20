-- Mod data that belongs to one save. Core.village("economy") is a table that comes back with the save it was made in.
--
-- The game remembers the in-game moment of its last save or load. Every time that changes, everything is written to disk under
-- that moment, so loading a save finds exactly its own data. A copy every hour helps when no exact match exists.
local Core = require("core")
local World = require("world")
local N = require("names")

local SaveData = { name = "Save data" }

local TICKS_PER_LOOK = 10
local HOURLY_COPIES = 5
local CLOSE_ENOUGH = 2 -- hours. Anything further away could belong to another village

local index = Core.store("villages") -- <moment> = "save" or "hour"
local tables, loaded, savedMoment, ticks = {}, false, nil, 0

---------------------------------------------------------------- moments: "1-1-02-14-08-33" = year, season, day, hour, minute, second
local function moment(time)
    return Core.try(function()
        local T = N.ST_Time
        return string.format("%d-%d-%03d-%02d-%02d-%02d", time[T.Year], time[T.Season], time[T.Day], time[T.Hour], time[T.Minute], time[T.Second])
    end)
end

local function lastSaved()
    return Core.try(function() return moment(Core.first("GM_MedievalDynasty_C").SaveGameReference.Time) end)
end

local function now()
    return Core.try(function() return moment(Core.first("BP_TimeManager_C").Time) end)
end

-- Hours between two moments of the same day, or nil when they are on different days.
local function hoursBetween(a, b)
    if a:sub(1, 7) ~= b:sub(1, 7) then return nil end
    local function hours(text) return tonumber(text:sub(9, 10)) + tonumber(text:sub(12, 13)) / 60 end
    return hours(b) - hours(a)
end

---------------------------------------------------------------- files
local function write(stamp, kind)
    if not stamp then return end
    -- Never forget that a copy belongs to a real save.
    if index[stamp] ~= "save" then index[stamp] = kind end
    local all = Core.store("village_" .. stamp)
    for key in pairs(all) do all[key] = nil end
    for name, data in pairs(tables) do
        for key, value in pairs(data) do all[name .. "|" .. key] = tostring(value) end
    end
    Core.save("village_" .. stamp)

    local hourly = {}
    for other, what in pairs(index) do
        if what == "hour" then hourly[#hourly + 1] = other end
    end
    table.sort(hourly)
    for position = 1, #hourly - HOURLY_COPIES do
        index[hourly[position]] = nil
        Core.forget("village_" .. hourly[position])
    end
    Core.save("villages")
end

local function read(stamp)
    tables = {}
    for key, value in pairs(Core.store("village_" .. stamp)) do
        local name, rest = key:match("^([^|]*)|(.*)$")
        if name then
            tables[name] = tables[name] or {}
            tables[name][rest] = tonumber(value) or value
        end
    end
end

local function bestMatch(stamp)
    if not stamp then return nil end
    if index[stamp] then return stamp end
    local best, bestHours = nil, CLOSE_ENOUGH
    for other in pairs(index) do
        local hours = hoursBetween(other, stamp)
        if hours and hours >= 0 and hours < bestHours then best, bestHours = other, hours end
    end
    return best
end

---------------------------------------------------------------- called by main.lua and by modules
function Core.village(name)
    if not loaded then Core.log("ERROR save data of " .. name .. " used before the village was loaded") end
    tables[name] = tables[name] or {}
    return tables[name]
end

-- Everything is written together when the game saves, so there is nothing to do here. Modules call it to say what they mean.
function Core.saveVillage() end

function SaveData.worldLoaded()
    savedMoment = lastSaved()
    local stamp = savedMoment or now()
    local match = bestMatch(stamp)
    tables, loaded = {}, true
    if match then read(match) end
    Core.log(string.format("save data: the save is from %s, found %s", tostring(stamp), match or "nothing, starting fresh"))
end

-- Notices within two seconds that the game was saved.
function SaveData.tick()
    ticks = ticks + 1
    if ticks < TICKS_PER_LOOK or not loaded then return end
    ticks = 0
    local stamp = lastSaved()
    if stamp and stamp ~= savedMoment then
        savedMoment = stamp
        write(stamp, "save")
        Core.log("save data: stored for " .. stamp)
    end
end

function SaveData.newHour()
    if loaded then write(now(), "hour") end
end

return SaveData
