-- Storage upgrades: a fully built storage can be made bigger in steps, for materials. Every building is upgraded on its own.
--
-- The game sums up the limits of all storage buildings again now and then, so the larger limit is simply kept in place.
-- Without this mod the limit falls back to normal. Nothing in the storage gets lost, it is just over the limit then.
local Core = require("core")
local World = require("world")

local Storage = { name = "Storage upgrades" }

local KINDS = {
    food = { title = "Food Storage", built = 2000, most = Core.number("food_storage_size", 5000),
        cost = Core.text("food_storage_cost", "Log 15, Plank 10, Rock 20") },
    resource = { title = "Resource Storage", built = 4000, most = Core.number("resource_storage_size", 8000),
        cost = Core.text("resource_storage_cost", "Log 15, Plank 10, Rock 20") },
}
local STEP = math.max(100, Core.number("storage_step", 1000))
local TICKS_BETWEEN_CHECKS = 10
local SECONDS_TO_CONFIRM = 20

-- <building> = how many steps it was upgraded. Belongs to the save, so an older save has the older size.
local saved = {}
local pending, ticks = nil, 0

-- Every further step costs more: the second twice the base price, the third three times.
local function readCost(text, step)
    local cost = {}
    for item, amount in text:gmatch("([%w_]+)%s+(%d+)") do
        cost[#cost + 1] = { item = item, count = tonumber(amount) * step }
    end
    return cost
end

local function steps(id)
    return tonumber(saved[id]) or 0
end

local function sizeAfter(kind, count)
    return math.min(KINDS[kind].built + count * STEP, KINDS[kind].most)
end

-- Normal limit and limit with upgrades for all storages of one kind.
local function limits(kind)
    local normal, upgraded = 0, 0
    for _, storage in ipairs(World.storageBuildings(kind)) do
        normal = normal + storage.limit
        upgraded = upgraded + (storage.limit == KINDS[kind].built and sizeAfter(kind, steps(storage.id)) or storage.limit)
    end
    return normal, upgraded
end

local function keepLimit(kind)
    local now = World.storage(kind)
    if not now then return end
    local normal, upgraded = limits(kind)
    if upgraded > normal and now.limit ~= upgraded then
        World.setStorageLimit(kind, upgraded)
        Core.log(string.format("%s limit %.0f -> %.0f", KINDS[kind].title, now.limit, upgraded))
    end
end

function Storage.tick()
    ticks = ticks + 1
    if ticks < TICKS_BETWEEN_CHECKS then return end
    ticks = 0
    for kind in pairs(KINDS) do keepLimit(kind) end
end

function Storage.worldLoaded()
    pending, saved = nil, Core.village("storage")
end

local function nearestStorage()
    local best, bestDistance, bestKind = nil, 30, nil
    for kind in pairs(KINDS) do
        for _, storage in ipairs(World.storageBuildings(kind)) do
            local distance = World.metersToPlayer(storage.building)
            if distance < bestDistance then best, bestDistance, bestKind = storage, distance, kind end
        end
    end
    return best, bestKind
end

local function pay(cost)
    for _, part in ipairs(cost) do
        local taken = World.takeFromStorage(part.item, part.count)
        Core.log(string.format("paid %.0f of %.0f %s", taken, part.count, part.item))
        if taken < part.count then return false, part.item end
    end
    return true
end

-- First press shows the price of the next step, a second press within 20 seconds builds it.
function Storage.upgrade()
    local storage, kind = nearestStorage()
    if not storage then Core.say("Stand next to a storage to upgrade it."); return end
    local info = KINDS[kind]
    local step = steps(storage.id) + 1
    local from, to = sizeAfter(kind, step - 1), sizeAfter(kind, step)
    if storage.limit ~= info.built then
        Core.say(string.format("Build this %s up to %d kg first, then it can be upgraded.", info.title, info.built))
        return
    end

    if to <= from then
        Core.say(string.format("This %s is as big as it gets: %.0f kg. Build a second one for more.", info.title, from))
        return
    end

    local cost, parts, enough = readCost(info.cost, step), {}, true
    for _, part in ipairs(cost) do
        local have = World.stock(part.item)
        if have < part.count then enough = false end
        parts[#parts + 1] = string.format("%.0f/%.0f %s", math.min(have, part.count), part.count, part.item)
    end
    local price = table.concat(parts, ", ")
    if not enough then
        pending = nil
        Core.say(string.format("%s to %.0f kg needs more in the Resource Storage: %s.", info.title, to, price))
        return
    end
    if not pending or pending.id ~= storage.id or os.time() - pending.at > SECONDS_TO_CONFIRM then
        pending = { id = storage.id, at = os.time() }
        Core.say(string.format("Upgrade this %s from %.0f to %.0f kg for %s? Press F10 again.", info.title, from, to, price))
        return
    end

    pending = nil
    local paid, problem = pay(cost)
    if not paid then Core.say("I could not take the " .. problem .. " from the storage. Nothing was upgraded."); return end
    saved[storage.id] = step
    Core.saveVillage("storage")
    keepLimit(kind)
    Core.say(string.format("Done! This %s now holds %.0f kg.", info.title, to))
end

return Storage
