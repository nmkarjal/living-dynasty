-- Moving items and coins in and out of storages and chests, so that nothing ever vanishes or is doubled.
-- Shared by hauler.lua and economy.lua. Every call counts before and after and returns what really happened.
--
-- Taking (RemoveItemFromInventory_ByName) and putting (AddItemToInventory) are the calls the game's own market stalls use (dump).
-- From Lua neither was tried in the game yet, so nothing here trusts them: only the counts matter.
local Core = require("core")
local World = require("world")

local Goods = {}

-- Long names of the game's fields for one stack of items.
local STACKS = "Items_3_D270B57A4C1BFF2E48F4959E383134C8"
local STACK = { count = "Count_5_C53A69004BB01EEBBA02CD86D4CBA6C6", freshness = "Freshness_32_16EF0F6B4BDB49968937E7818101A742",
    capacity = "Capacity_23_50AE22D04A3D7347E4065A89669A08B5", hp = "HP_26_6D4396FD41F514AABBF6B1AAFB9F4FF8" }
local TAKEN = { count = "Count_5_C53A69004BB01EEBBA02CD86D4CBA6C6", freshness = "Freshness_32_16EF0F6B4BDB49968937E7818101A742",
    capacity = "Capacity_23_50AE22D04A3D7347E4065A89669A08B5", hp = "HP_26_6D4396FD41F514AABBF6B1AAFB9F4FF8" }
local PLAYER_VILLAGE = 0

function Goods.storage(kind)
    local village = Core.first("BP_VillageManager_C")
    local inventory = village and (kind == "food" and village.FoodStorageInventory or village.ResourceStorageInventory)
    return Core.isValid(inventory) and inventory or nil
end

function Goods.count(inventory, item)
    local found, count = {}, {}
    inventory:FindAllItemsOfID_InInventory(FName(item), false, false, false, found, count)
    return found.found and count.Count or 0
end

---------------------------------------------------------------- what a piece is like: freshness, wear, what is left in the bucket
local function readPart(entry, fields)
    if type(entry) == "userdata" and entry.get then entry = entry:get() end
    local part = {}
    for name, field in pairs(fields) do part[name] = entry[field] end
    return part.count and part.count > 0 and part or nil
end

-- What the game says it took: the parts and their sum, or nil when that can't be read.
local function readTaken(list)
    local parts, sum = {}, 0
    Core.try(function()
        for _, entry in ipairs(list) do
            local part = readPart(entry, TAKEN)
            if part then parts[#parts + 1], sum = part, sum + part.count end
        end
    end)
    return sum > 0 and parts or nil, sum
end

-- The worst of every kind in there. Used when we don't know which pieces were taken, so goods never get better by moving them.
local function worst(inventory, item)
    local low
    Core.try(function()
        inventory.Inventory_New:Find(FName(item)):get()[STACKS]:ForEach(function(_, entry)
            local part = readPart(entry, STACK)
            if not part then return end
            low = low or part
            for _, name in ipairs({ "freshness", "capacity", "hp" }) do low[name] = math.min(low[name], part[name]) end
        end)
    end)
    return low
end

local function fullHp(item)
    local info = World.item(item)
    return info and info.hp and info.hp > 0 and info.hp or 100
end

---------------------------------------------------------------- take and put
-- The game's production runs beside us on its own and may add or use a piece in the very same moment. So small differences are no
-- mistake of ours: a part counts as failed when nothing happened at all, and as doubled when at least twice as much came.

-- Returns how many were really taken, and what they are like: a list of { count, freshness, capacity, hp }.
function Goods.take(inventory, item, amount)
    local before = Goods.count(inventory, item)
    amount = math.min(math.floor(amount), before)
    if amount <= 0 then return 0, {} end
    local like, left, removed = worst(inventory, item), {}, {}
    inventory:RemoveItemFromInventory_ByName(FName(item), amount, left, removed)
    local taken = math.min(amount, before - Goods.count(inventory, item))
    if taken <= 0 then return 0, {} end
    -- Three sources: our count, the list of pieces, and what the game says is left to take. The list is right when one of the others agrees.
    local parts, sum = readTaken(removed)
    if parts and sum <= amount and (sum == taken or left.CountLeft == amount - sum) then return sum, parts end
    like = like or { freshness = 1, capacity = 0, hp = fullHp(item) }
    return taken, { { count = taken, freshness = like.freshness, capacity = like.capacity, hp = like.hp } }
end

-- Returns how many really arrived, and the parts that did not.
function Goods.put(inventory, item, parts)
    local arrived, failed = 0, {}
    for _, part in ipairs(parts) do
        local before = Goods.count(inventory, item)
        Core.try(function()
            inventory:AddItemToInventory(FName(item), part.count, true, part.hp, math.max(part.hp, fullHp(item)), part.capacity, part.freshness,
                PLAYER_VILLAGE, false, true, false, 0, {})
        end, "put " .. item)
        local came = Goods.count(inventory, item) - before
        if came <= 0 then
            failed[#failed + 1] = part
        else
            arrived = arrived + part.count
            if part.count > 1 and came >= 2 * part.count then
                Core.log(string.format("GOODS %.0f %s arrived doubled, %.0f go again", part.count, item, came - part.count))
                Goods.take(inventory, item, came - part.count)
            end
        end
    end
    return arrived, failed
end

-- New pieces, as good as freshly made.
function Goods.new(item, amount)
    return { { count = amount, freshness = 1, capacity = 0, hp = fullHp(item) } }
end

-- From one place to another in one go. What doesn't arrive goes back.
-- Returns how many arrived, and the parts that could be put nowhere: whoever calls has to keep them and try again later.
function Goods.move(from, to, item, amount)
    local taken, parts = Goods.take(from, item, amount)
    if taken <= 0 then return 0, {} end
    local arrived, failed = Goods.put(to, item, parts)
    if #failed == 0 then return arrived, {} end
    local _, lost = Goods.put(from, item, failed)
    return arrived, lost
end

-- What is left of a list of parts after the first so many pieces were used.
function Goods.rest(parts, used)
    local list = {}
    for _, part in ipairs(parts) do
        local gone = math.min(part.count, used)
        used = used - gone
        if part.count > gone then
            list[#list + 1] = { count = part.count - gone, freshness = part.freshness, capacity = part.capacity, hp = part.hp }
        end
    end
    return list
end

---------------------------------------------------------------- the village storages together
function Goods.home(item)
    local info = World.item(item)
    return info and info.storage or "resource"
end

-- Takes from where the item belongs first, then from the other storage. Returns the number and the parts.
function Goods.takeFromVillage(item, amount)
    local total, all, first = 0, {}, Goods.home(item)
    for _, kind in ipairs({ first, first == "food" and "resource" or "food" }) do
        local inventory = Goods.storage(kind)
        if inventory and total < amount then
            local taken, parts = Goods.take(inventory, item, amount - total)
            total = total + taken
            for _, part in ipairs(parts) do all[#all + 1] = part end
        end
    end
    return total, all
end

-- Returns how many arrived, and the parts that did not.
function Goods.giveToVillage(item, parts)
    local inventory = Goods.storage(Goods.home(item))
    if not inventory then return 0, parts end
    return Goods.put(inventory, item, parts)
end

---------------------------------------------------------------- pieces that could be put nowhere
-- They stay on a list in the save data of the module until they can be given back. saved = its table from Core.village.
function Goods.owe(saved, item, parts)
    for _, part in ipairs(parts) do
        saved["owed/" .. item] = (saved["owed/" .. item] or 0) + part.count
        saved["fresh/" .. item] = math.min(saved["fresh/" .. item] or 1, part.freshness)
        Core.log(string.format("ERROR GOODS %.0f %s could be put nowhere, I keep them and try again", part.count, item))
    end
end

-- Tries to give back one kind. Call it now and then.
function Goods.giveOwed(saved)
    for key, count in pairs(saved) do
        local item = key:match("^owed/(.+)$")
        if item then
            local parts = Goods.new(item, count)
            parts[1].freshness = saved["fresh/" .. item] or 1
            if Goods.giveToVillage(item, parts) > 0 then
                saved[key], saved["fresh/" .. item] = nil, nil
                Core.log(string.format("GOODS gave back %.0f %s", count, item))
            end
            return
        end
    end
end

return Goods
