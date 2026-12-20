-- Damaged building parts: finding them, what a repair costs, and the repair itself. Shared by builders.lua and the events.
--
-- Proven (save of 2026-12-20, 691 parts): finished parts have a condition of 0.5 to 1, unfinished ones mostly 0. So only finished parts count.
-- Likely (dump): below half condition the game fills a list of material, half of what the part was made of, and Repair puts it back to 1.
-- events_test.lua tries that. Until it has passed, nobody repairs anything.
local Core = require("core")
local World = require("world")
local Sites = require("sites")
local N = require("names")

local Repairs = {}

local WORN, WHOLE = 0.5, 0.9 -- condition: below the first it can be repaired, above the second it is
local MOST_WORN = 3 -- buildings that are only old, at the same time. Burnt ones always count
local CLOSE = 0.03 -- of the condition we wanted
local TESTS = "events_tests"

local damaged, burnt, queue = {}, {}, {} -- damaged[id] = the building, burnt[id] = true: an event did it

Repairs.onFire = nil -- id of the building that burns right now. Nobody repairs it before the fire is out

---------------------------------------------------------------- one part
-- 0 to 1, or nil. Anything else would mean that the game counts differently, then nothing may be changed.
function Repairs.condition(actor)
    if not Core.isValid(actor) then return nil end
    local value = Core.try(function() return actor.condition end)
    return type(value) == "number" and value >= 0 and value <= 1.001 and value or nil
end

local function material(array)
    return Core.list(array, function(entry)
        return { item = entry[N.ST_ItemResource.Item].RowName:ToString(), count = entry[N.ST_ItemResource.Count] }
    end)
end

-- how = "call" uses the game's own function, "write" sets the value itself. Returns true when the condition is really what we wanted.
function Repairs.setCondition(actor, value, how)
    local before = Repairs.condition(actor)
    if not before then return false end
    local ok = Core.try(function()
        if how == "write" then
            actor.condition = value
            actor:OnRep_Condition()
        elseif value < before then
            actor:DecreaseCondition(before - value)
        else
            actor:IncreaseCondition(value - before)
        end
        -- This fills the list of material. Not twice, it only adds to the list.
        if #material(actor.RepairRequiredResources) == 0 then actor:UpdateCondition() end
        return true
    end, "condition")
    local now = Repairs.condition(actor)
    return ok == true and now ~= nil and math.abs(now - value) < CLOSE
end

-- The game adds up the parts for the whole building.
function Repairs.refresh(building)
    if not Core.isValid(building) then return end
    Core.try(function() building:UpdateBuildingCondition() end, "condition of the building")
end

function Repairs.repair(actor)
    if not Core.isValid(actor) then return false end
    Core.try(function() actor:Repair(false) end, "repair")
    return (Repairs.condition(actor) or 0) > WHOLE
end

-- What the game wants for a repair, but never more than the part was made of. If it has no list: half of that, like the game does.
-- Nothing is repaired for free, so without any list it costs one log.
function Repairs.needs(actor)
    if not Core.isValid(actor) then return {} end
    local wanted = Core.try(function() return material(actor.RepairRequiredResources) end) or {}
    local made = Core.try(function() return material(actor.ModuleData[N.ST_Module.BaseResources]) end) or {}
    local most, position, needs = {}, {}, {}
    for _, need in ipairs(made) do most[need.item] = (most[need.item] or 0) + need.count end
    for _, need in ipairs(#wanted > 0 and wanted or made) do
        local count = #wanted > 0 and need.count or math.max(1, math.floor(need.count / 2))
        local at = position[need.item]
        if not at and count > 0 then at = #needs + 1; needs[at], position[need.item] = { item = need.item, count = 0 }, at end
        if at then needs[at].count = math.min(needs[at].count + count, most[need.item] or math.huge) end
    end
    return #needs > 0 and needs or { { item = "Log", count = 1 } }
end

---------------------------------------------------------------- which buildings
-- Do our builders repair? Only with their module, with the switch, and after the test.
function Repairs.isOn()
    return Core.enabled("builders") and Core.text("builders_repair", "yes") ~= "no" and Core.store(TESTS).repair == "passed"
end

function Repairs.forget()
    damaged, burnt, queue, Repairs.onFire = {}, {}, {}, nil
end

-- An event damaged this building. It comes before new buildings.
function Repairs.report(building)
    local id = World.buildingId(building)
    damaged[id], burnt[id] = building, true
end

-- All parts, with the same index and stage as in sites.lua. Only the damaged ones are not done.
function Repairs.parts(building)
    local list, open = Sites.parts(building), 0
    for _, part in ipairs(list) do
        local condition = part.done and Repairs.condition(part.actor)
        part.done, part.needs = true, {}
        if condition and condition < WORN then
            part.done, part.isRepair, part.needs, open = false, true, Repairs.needs(part.actor), open + 1
        end
    end
    return list, open
end

-- Looks at the next building. One per call, so a big village costs next to nothing.
function Repairs.look()
    if #queue == 0 then queue = World.buildings() end
    local building = table.remove(queue)
    if not Core.isValid(building) or not Sites.isFinished(building) then return end
    local id, _, open = World.buildingId(building), Repairs.parts(building)
    if open > 0 and id:find("^Player_") then damaged[id] = building end
end

-- It still burns, or the game's own builders are at it: then it's left to them, so nobody pays twice.
local function isTaken(building, id)
    return id == Repairs.onFire or Core.try(function() return building.UnderRepair end) == true
end

-- The damaged buildings in the form builders.lua knows from sites.lua. Burnt ones first, then a few that are only worn down.
function Repairs.sites()
    if not Repairs.isOn() then return {} end
    local list, worn, ids = {}, 0, {}
    for id in pairs(damaged) do ids[#ids + 1] = id end
    table.sort(ids, function(a, b)
        if burnt[a] ~= burnt[b] then return burnt[a] == true end
        return a < b
    end)
    for _, id in ipairs(ids) do
        local building, open = damaged[id], 0
        if burnt[id] or worn < MOST_WORN then
            if Core.isValid(building) then _, open = Repairs.parts(building) end
            if open == 0 then
                damaged[id], burnt[id] = nil, nil
            elseif not isTaken(building, id) then
                if not burnt[id] then worn = worn + 1 end
                list[#list + 1] = { building = building, id = id, title = Sites.title(building), place = World.place(building), isRepair = true, isBurnt = burnt[id] == true }
            end
        end
    end
    return list
end

---------------------------------------------------------------- the repair
-- Repairs a part and pays for it. Material only leaves the storage here, like in Sites.finishPart.
-- Returns "repaired", "already whole", "missing", "no repair" (the game didn't do it, so nothing is paid) or "failed" (not paid).
function Repairs.finishPart(part, building)
    local before = Repairs.condition(part.actor)
    if not before or before >= WORN then return "already whole" end
    local needs = Repairs.needs(part.actor)
    for _, need in ipairs(needs) do
        if World.stock(need.item) < need.count then return "missing" end
    end
    local tests = Core.store(TESTS)
    if not Repairs.repair(part.actor) then
        Core.log(string.format("ERROR the repair did nothing: %.2f -> %s, so builders don't repair any more", before, tostring(Repairs.condition(part.actor))))
        tests.repair = "failed"
        Core.save(TESTS)
        return "no repair"
    end
    for _, need in ipairs(needs) do
        local taken = World.takeFromStorage(need.item, need.count)
        if taken < need.count then
            Core.log(string.format("ERROR took only %.0f of %.0f %s", taken, need.count, need.item))
            Repairs.setCondition(part.actor, before, tests.how or "call")
            return "failed"
        end
    end
    Repairs.refresh(building)
    return "repaired"
end

return Repairs
