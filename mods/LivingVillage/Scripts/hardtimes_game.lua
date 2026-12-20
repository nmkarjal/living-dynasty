-- Hard times, everything that touches the game: what is in storage for each need, families, and the calls that mark somebody
-- as sick or make them leave or die. None of those three was ever tried, so hardtimes_test.lua checks them first.
local Core = require("core")
local World = require("world")
local Actors = require("actors")
local N = require("names")

local Game = {}

local PLAYER_VILLAGE = 0
local GROWN_UP = 18
local MOST_SERVINGS = 50
local ROUTINE = "NPC" -- what normal villagers of yours run on. Vendors, heralds and quest people have other ones
local LISTS = { food = "FoodItemsInOrder", water = "WaterItemsInOrder", firewood = "WoodItemsInOrder" }
local STAT = { food = N.ST_ItemStats.Food, water = N.ST_ItemStats.Water, firewood = N.ST_ItemStats.Wood }

local village, values = nil, {}

function Game.forget()
    village = nil
end

local function manager()
    if not Core.isValid(village) then village = Core.first("BP_VillageManager_C") end
    return village
end

---------------------------------------------------------------- storage
-- What one piece is worth for all three needs. A bucket is drunk in ten servings, so it counts ten times (likely, from saves).
local function valueOf(name)
    if not values[name] then
        values[name] = Core.try(function()
            local row = StaticFindObject("/Game/Blueprints/DataTables/DT_ListOfItems.DT_ListOfItems"):FindRow(name)
            local settings, stats = row[N.ST_ItemDetails.Settings], row[N.ST_ItemDetails.Stats]
            local servings = settings[N.ST_ItemSettings.UseCapacity] and settings[N.ST_ItemSettings.Capacity] or 1
            servings = math.max(1, math.min(MOST_SERVINGS, servings))
            return { food = stats[STAT.food] * servings, water = stats[STAT.water] * servings, firewood = stats[STAT.firewood] * servings }
        end, "value of " .. name)
    end
    return values[name]
end

-- Everything that can cover a need, straight from the game's own lists: { { name, need, value, allowed } }. Villagers also drink
-- milk and juice and burn logs and sticks. allowed is what you have set in the game's menu.
-- Also returns for which needs the list is complete. An unreadable list must never look like an empty storage.
function Game.usable()
    local list, complete = {}, {}
    for need, field in pairs(LISTS) do
        local entries, problems = 0, 0
        Core.try(function()
            manager()[field]:ForEach(function(key, value)
                local name = key:get():ToString()
                local worth = valueOf(name)
                if not worth then problems = problems + 1; return end
                if worth[need] > 0 then
                    entries = entries + 1
                    list[#list + 1] = { name = name, need = need, value = worth[need], allowed = value:get() == true }
                end
            end)
        end, "list for " .. need)
        complete[need] = entries > 0 and problems == 0
    end
    return list, complete
end

-- How many are in both storages together, or nil when that can't be read.
function Game.amount(name)
    return Core.try(function()
        local total = 0
        for _, storage in ipairs({ manager().FoodStorageInventory, manager().ResourceStorageInventory }) do
            local found, count = {}, {}
            storage:FindAllItemsOfID_InInventory(FName(name), false, false, false, found, count)
            if found.found then total = total + count.Count end
        end
        return total
    end, "amount of " .. name)
end

---------------------------------------------------------------- families
local function isPlayer(actor)
    return Core.className(actor):find("BP_PlayerCharacter", 1, true) ~= nil
end

local function relatives(npc)
    local relations, list = npc.BP_RelationsComponent, {}
    for _, field in ipairs({ "Partner", "Mother", "Father" }) do
        if Core.isValid(relations[field]) then list[#list + 1] = relations[field] end
    end
    local close = #list
    for _, field in ipairs({ "Children", "Siblings" }) do
        for _, person in ipairs(Core.list(relations[field])) do
            if Core.isValid(person) then list[#list + 1] = person end
        end
    end
    return list, close
end

-- The save names a partner or parent, but nobody is there. It could be you, so this person is left alone.
local function hasUnknownRelative(npc)
    local relations = npc.BP_RelationsComponent
    for _, field in ipairs({ "Partner", "Mother", "Father" }) do
        if relations[field .. "ID"]:ToString() ~= "" and not Core.isValid(relations[field]) then return true end
    end
    return false
end

-- Your partner, children, their partners and children, your siblings and parents.
local function belongsToPlayer(npc)
    local list, close = relatives(npc)
    for index, person in ipairs(list) do
        if isPlayer(person) then return true end
        if index <= close then
            for _, other in ipairs((relatives(person))) do
                if isPlayer(other) then return true end
            end
        end
    end
    return false
end

-- Who would go along, and whether there are children to look after. The game takes families along on its own.
local function family(npc)
    local relations, size, hasChildren = npc.BP_RelationsComponent, 1, npc.HasInfant == true or npc.BP_RelationsComponent.IsPregnant == true
    if Core.isValid(relations.Partner) then size = size + 1 end
    for _, child in ipairs(Core.list(relations.Children)) do
        if Core.isValid(child) and child.Ownership == PLAYER_VILLAGE and child.BP_CharacterStatsComponent.Age < GROWN_UP then
            size, hasChildren = size + 1, true
        end
    end
    return size, hasChildren
end

function Game.isLeaving(npc)
    return Core.try(function() return npc.AINPCReference.GetOut end) == true
end

-- Can the village lose this person? Returns nil and the reason, or { group, hasChildren }. Anything unclear means no.
function Game.canLose(npc)
    local result, reason
    Core.try(function()
        if npc.Ownership ~= PLAYER_VILLAGE or npc.BehaviorTreeName:ToString() ~= ROUTINE or npc.IsStoryNPC then
            reason = "not a normal villager"
        elseif Game.isLeaving(npc) then
            reason = "already leaving"
        elseif belongsToPlayer(npc) then
            reason = "your family"
        elseif hasUnknownRelative(npc) then
            reason = "their family is unclear"
        elseif not Actors.canTake(npc) then
            reason = "busy right now"
        else
            local size, hasChildren = family(npc)
            result = { group = size, hasChildren = hasChildren }
        end
    end, "check before a loss")
    return result, reason or "could not be checked"
end

---------------------------------------------------------------- sick, leaving, dying
function Game.setSick(npc, sick)
    npc:SetIsSick(sick)
    return npc.IsSick == sick
end

-- The call the game makes itself for people who have had enough. They pack up and walk away, with their family.
-- true = the game then looks at what the children think of you. What exactly that changes is not known.
function Game.leaves(npc)
    npc.AINPCReference:AI_GetOut(true)
end

-- The call the game makes itself when somebody dies of old age or in an event.
function Game.dies(npc)
    npc:AI_EnableDeadMethods()
end

function Game.isDead(npc)
    return not Core.isValid(npc) or Core.try(function() return npc.BP_CharacterStatsComponent.Dead end) == true
end

return Game
