-- More than one child: couples who already have one can get more. The game's own limit is one child per villager couple.
--
-- Once a season every couple gets a chance, and then it becomes a normal pregnancy of the game, which it also counts and saves.
-- If the game does not count it down (that can't be seen without trying), this module does, and at the very end it calls the
-- game's own birth function. families_test = yes only writes down who would get a child.
local Core = require("core")
local World = require("world")
local Plan = require("families_plan")
local Game = require("families_game")

local Families = { name = "Families" }

local MOST = math.max(1, Core.number("children_max", Plan.MOST_CHILDREN))
local GAP = math.max(0, Core.number("children_gap", Plan.GAP))
local IS_TEST = Core.text("families_test", "yes") ~= "no" -- a birth can't be undone, so only a clear "no" ends the test mode
local HOURS_AFTER_SEASON = 3 -- the game first does its own work on the first morning
local PER_TICK = 2

local data -- season = the last one we did, preg/<mother> = "<children>,<seasons left>"
local queue, position, isReport = nil, 1, false
local wait, couples, chances, expecting = 0, 0, 0, 0

local function save()
    Core.saveVillage("families")
end

local function remember(family, timeToBirth)
    data["preg/" .. family.id] = string.format("%.0f,%.0f", family.children, timeToBirth)
    save()
end

local function forget(id)
    data["preg/" .. id] = nil
    save()
end

local function parents(family)
    return family.isYou and "You and " .. family.name or family.name .. " and " .. family.fatherName
end

---------------------------------------------------------------- pregnancies this module started
local function takeOver(family, left)
    if left > 0 then
        Core.log(string.format("FAMILY %s: the game does not count this pregnancy, %.0f seasons left now", parents(family), left))
        Game.setTimeToBirth(family.npc, left)
        remember(family, left)
        return
    end
    if not family.hasRoom then
        Core.say(parents(family) .. " need more room at home for their child.")
        Game.setTimeToBirth(family.npc, 1)
        remember(family, 1)
        return
    end
    local worked = Core.try(function() return Game.birth(family.npc) end, "birth")
    if worked then
        Core.say(parents(family) .. " have a new child.")
    else
        -- Better no child than a mother who stays pregnant for ever.
        Core.log("FAMILY " .. parents(family) .. ": the birth did not work, the pregnancy ends")
        Game.endPregnancy(family.npc)
    end
    forget(family.id)
end

local function follow(family, record)
    local children, left = record:match("^(%d+),(%d+)$")
    local before = { children = tonumber(children), timeToBirth = tonumber(left) }
    local what = Plan.follow(before, family)
    Core.log(string.format("FAMILY %s: pregnancy %s, seasons left %s, was %s", parents(family), what, tostring(family.timeToBirth), left))
    if what == "born" or what == "ended" then
        forget(family.id)
    elseif what == "counting" then
        remember(family, family.timeToBirth)
    else
        takeOver(family, what == "count" and family.timeToBirth - 1 or 0)
    end
end

---------------------------------------------------------------- once a season for every couple
local function consider(family)
    couples = couples + 1
    local reason = Plan.reason(family, MOST, GAP)
    local chance = reason and 0 or Plan.chance(family, MOST)
    if chance > 0 then chances = chances + 1 end
    local lucky = not isReport and chance > 0 and math.random() < chance
    Core.log(string.format("FAMILY %s (%.0f and %s years), children: %d, youngest %s: %s%s", parents(family), family.motherAge,
        tostring(family.fatherAge), family.children, tostring(family.youngest),
        reason or string.format("%.0f%% this season", chance * 100), lucky and ", and it happens" or ""))
    if not lucky then return end
    if IS_TEST then
        Core.say("Test: " .. parents(family) .. " would get another child now. Nothing was changed.")
    elseif Core.try(function() return Game.startPregnancy(family.npc) end, "pregnancy") then
        family.timeToBirth = family.npc.BP_RelationsComponent.TimeToBirth
        remember(family, family.timeToBirth)
        Core.say(parents(family) .. " are expecting another child.")
    else
        Core.log("FAMILY " .. parents(family) .. ": the game did not accept the pregnancy")
        Core.try(function() Game.endPregnancy(family.npc) end)
    end
end

local function lookAt(npc)
    if not Core.isValid(npc) then return end
    local family = Core.try(function() return Game.family(npc) end, "family")
    if not family or not family.id then return end
    local record = data["preg/" .. family.id]
    if record then expecting = expecting + 1 end
    if record and not isReport then
        follow(family, tostring(record))
    else
        consider(family)
    end
end

local function start(report)
    queue, position, isReport = World.villagers(), 1, report
    couples, chances, expecting = 0, 0, 0
end

---------------------------------------------------------------- called by main.lua
function Families.worldLoaded()
    data = Core.village("families")
    queue, wait = nil, 0
    start(true)
end

function Families.newDay(time)
    if not data then return end
    local last = data.season
    if last ~= time.season then
        data.season = time.season
        save()
        if last then wait = HOURS_AFTER_SEASON end
    end
end

function Families.newHour()
    if wait == 0 then return end
    wait = wait - 1
    if wait == 0 then start(false) end
end

function Families.tick()
    if not queue then return end
    for _ = 1, PER_TICK do
        local npc = queue[position]
        position = position + 1
        if not npc then
            queue = nil
            Core.log(string.format("FAMILY done: %d couples, %d could get another child, test=%s", couples, chances, tostring(IS_TEST)))
            return
        end
        lookAt(npc)
    end
end

function Families.summary()
    return string.format("%d couples, %d could get another child, %d expecting one%s.", couples, chances, expecting, IS_TEST and " (test mode)" or "")
end

return Families
