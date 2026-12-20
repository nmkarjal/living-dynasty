-- Shared services for every module: log, messages, timers, settings, stored data. Knows nothing about villages.
local Core = {}

local names = require("names")

-- .../LivingVillage/, wherever the mod is installed: from the path of this file, else from where Lua looks for files, else the usual places
-- next to the game's exe. The right one has our config.txt in it. Our test mod sets its own folder.
local function findFolder()
    local source = (debug and debug.getinfo(1, "S").source or ""):gsub("^@", ""):gsub("\\", "/")
    local search = (package and package.path or ""):gsub("\\", "/")
    local places = { LIVING_VILLAGE_FOLDER or false, source:match("^(.*/)Scripts/") or false, search:match("([^;]*/LivingVillage/)Scripts/") or false,
        "ue4ss/Mods/LivingVillage/", "Mods/LivingVillage/" }
    for number, folder in ipairs(places) do
        local file = folder and io.open(folder .. "config.txt", "r")
        if file then
            file:close()
            return folder, number
        end
    end
    print("[LivingVillage] config.txt was not found, so the mod can't write its log or use your settings\n")
    return "", 0
end
local foundBy
Core.folder, foundBy = findFolder()

---------------------------------------------------------------- log and errors
local logFile = io.open(Core.folder .. "data/log.txt", "a")

-- Flushed on every line, so the log survives a crash.
function Core.log(text)
    if not logFile then return end
    logFile:write(os.date("%H:%M:%S") .. " " .. text .. "\n")
    logFile:flush()
end

Core.log("folder found by way " .. foundBy)

Core.errors = 0
function Core.try(fn, label)
    local ok, result = pcall(fn)
    if ok then return result end
    if label then
        Core.errors = Core.errors + 1
        Core.log("ERROR " .. label .. ": " .. tostring(result))
    end
    return nil
end

-- Everything we do starts here. Objects found during one run are remembered until the next one, because searching is slow.
-- Not longer: the game could have removed them in the meantime.
local found = {}
local function run(fn, label)
    found = {}
    Core.try(fn, label)
end

function Core.after(ms, label, fn)
    ExecuteInGameThreadWithDelay(ms, function() run(fn, label) end)
end

function Core.every(ms, label, fn)
    LoopInGameThreadWithDelay(ms, function() run(fn, label) end)
end

function Core.key(key, label, fn)
    RegisterKeyBind(key, function()
        ExecuteInGameThread(function() run(fn, label) end)
    end)
end

---------------------------------------------------------------- objects
function Core.isValid(object)
    return type(object) == "userdata" and Core.try(function() return object:IsValid() end) == true
end

function Core.first(class)
    if not Core.isValid(found[class]) then found[class] = FindFirstOf(class) end
    return Core.isValid(found[class]) and found[class] or nil
end

function Core.all(class)
    local list = {}
    for _, object in pairs(FindAllOf(class) or {}) do
        if Core.isValid(object) then list[#list + 1] = object end
    end
    return list
end

-- The only safe ways to ask for a name. GetFName, GetFullName and GetClass crash the whole game when the object does not exist,
-- and pcall can't stop that (2026-12-20: a villager without an animation). tools/lua_check.py forbids them everywhere else.
function Core.nameOf(object)
    return Core.isValid(object) and Core.try(function() return object:GetFName():ToString() end) or nil
end

function Core.fullName(object)
    return Core.isValid(object) and Core.try(function() return object:GetFullName() end) or ""
end

function Core.className(object)
    return Core.isValid(object) and Core.try(function() return object:GetClass():GetFName():ToString() end) or "None"
end

-- Copies a game array into a Lua list, so it can't change underneath us.
function Core.list(array, convert)
    local list = {}
    Core.try(function()
        array:ForEach(function(index, element)
            local value = element:get()
            if convert then value = convert(value) end
            list[index] = value
        end)
    end)
    return list
end

---------------------------------------------------------------- settings and stored data
local settings = {}
local function readLines(path, fn)
    local file = io.open(path, "r")
    if not file then return end
    for line in file:lines() do fn(line) end
    file:close()
end

readLines(Core.folder .. "config.txt", function(line)
    local key, value = line:match("^%s*([%w_%.]+)%s*=%s*(.-)%s*$")
    if key then settings[key] = value end
end)

-- A developer session can change a setting without touching the file, see trial.lua.
function Core.override(key, value)
    settings[key] = value
end

function Core.number(key, default)
    return tonumber(settings[key]) or default
end

function Core.text(key, default)
    return settings[key] or default
end

function Core.enabled(key)
    return settings[key] == "yes"
end

-- All settings that start with a prefix, for example target.Log = 200 -> { Log = 200 }
function Core.numbersWithPrefix(prefix)
    local found = {}
    for key, value in pairs(settings) do
        if key:sub(1, #prefix) == prefix and tonumber(value) then found[key:sub(#prefix + 1)] = tonumber(value) end
    end
    return found
end

-- A small store on disk: Core.store(name) gives a table, Core.save(name) writes it. Keys and values are text.
local stores = {}
function Core.store(name)
    if not stores[name] then
        stores[name] = {}
        readLines(Core.folder .. "data/" .. name .. ".txt", function(line)
            local key, value = line:match("^(.-)\t(.*)$")
            if key then stores[name][key] = value end
        end)
    end
    return stores[name]
end

function Core.save(name)
    local file = io.open(Core.folder .. "data/" .. name .. ".txt", "w")
    if not file then Core.log("ERROR cannot write " .. name); return end
    for key, value in pairs(stores[name] or {}) do file:write(key .. "\t" .. tostring(value) .. "\n") end
    file:close()
end

-- Removes a store from memory and disk.
function Core.forget(name)
    stores[name] = nil
    os.remove(Core.folder .. "data/" .. name .. ".txt")
end

---------------------------------------------------------------- messages on screen
-- The game's own message box needs an icon and a sound, borrowed from things that are always loaded. They are looked up for every message:
-- the game clears things nobody uses from memory, and using something that is gone takes the game down (crash of 2026-12-20, 05:15).
-- title = who says it, or nothing for the mod itself
function Core.say(text, title)
    Core.log("SAY " .. (title and title .. ": " or "") .. text)
    Core.try(function()
        local controller = Core.first("PC_Player_C")
        local hud = controller and controller.UI_PlayerHUDReference
        if not Core.isValid(hud) then return end
        local icon = StaticFindObject("/Game/Blueprints/DataTables/DT_ListOfItems.DT_ListOfItems")
            :FindRow("Log")[names.ST_ItemDetails.Settings][names.ST_ItemSettings.Icon]
        local sound = Core.first("BP_ResourceFoliage_Birch_a_C").InteractionSound
        hud:CreateMiddleNotification(FText(title or "Living Village"), FText(text), icon, false, 10.0, sound)
    end, "message")
end

---------------------------------------------------------------- safety
-- For developers: with only_test_profile = yes the mod only works when the game was started with -lvtest or with a user folder called
-- "testprofile", so a real save can't be changed by accident.
local function commandLine()
    return Core.try(function()
        return StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"):GetCommandLine():ToString()
    end) or ""
end

-- Started with play-trial.cmd: every module tests itself, one after the other. See trial.lua.
function Core.isTrial()
    return commandLine():find("-lvtrial", 1, true) ~= nil
end

-- May this module run its test now? trial.lua replaces this, so the tests don't get into each other's way.
function Core.mayTest(file)
    return true
end

local allowed
function Core.mayRun()
    if allowed == nil then
        allowed = true
        if Core.enabled("only_test_profile") then
            local folder = Core.try(function()
                return StaticFindObject("/Script/Engine.Default__BlueprintPathsLibrary"):ProjectSavedDir():ToString()
            end) or ""
            allowed = folder:find("testprofile", 1, true) ~= nil or commandLine():find("-lvtest", 1, true) ~= nil
            Core.log("test profile: " .. tostring(allowed))
        end
    end
    return allowed
end

return Core
