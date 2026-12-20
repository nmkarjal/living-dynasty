-- Everything that reads or changes the village. Modules only use this file, sites.lua and actors.lua, so a game update is
-- fixed in one place.
-- Rule: never hook production functions, they run on a background thread. Read the results instead.
local Core = require("core")
local N = require("names")

local World = {}

local PROGRESS, RECIPE, ROW = N.ST_Production_Progress, N.ST_Production_Recipe, N.ST_Item_Crafting_ItemRecipes
local CRAFTING, RESOURCE = N.ST_ItemCrafting, N.ST_ItemResource
local DETAILS, SETTINGS, STATS = N.ST_ItemDetails, N.ST_ItemSettings, N.ST_ItemStats
local PLAYER_VILLAGE = 0

---------------------------------------------------------------- player and time
local lastName -- every loaded save makes a new character with a new name
function World.player()
    local controller = Core.first("PC_Player_C")
    local pawn = controller and Core.try(function() return controller.Pawn end)
    if not Core.isValid(pawn) then return nil, nil end
    if Core.className(pawn):find("BP_PlayerCharacter", 1, true) then
        lastName = Core.nameOf(pawn)
        return pawn, controller
    end
    -- On a horse you control the horse. The character is still there, and it is the same one as before.
    local rider = lastName and Core.first("BP_PlayerCharacter_C")
    if rider and Core.nameOf(rider) == lastName then return rider, controller end
    return nil, nil
end

function World.place(actor)
    return Core.try(function()
        local v = actor:K2_GetActorLocation()
        return { X = v.X, Y = v.Y, Z = v.Z }
    end)
end

function World.metres(a, b)
    local x, y, z = a.X - b.X, a.Y - b.Y, a.Z - b.Z
    return math.sqrt(x * x + y * y + z * z) / 100
end

function World.metersToPlayer(actor)
    local a, b = World.place(actor), World.place((World.player()))
    return a and b and World.metres(a, b) or 99999
end

-- Is this the computer the village lives on? In co-op that is only the host. Returns nil when it can't be read.
function World.isHost()
    return Core.try(function()
        return StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"):IsServer((World.player()))
    end)
end

function World.playerCount()
    return #Core.all("BP_PlayerCharacter_C")
end

-- Season is 0 (spring) to 3 (winter). hour is whole, exact has the minutes behind the point.
function World.time()
    return Core.try(function()
        local time = Core.first("BP_TimeManager_C").Time
        local hour = time[N.ST_Time.Hour]
        return { hour = hour, exact = hour + time[N.ST_Time.Minute] / 60 + time[N.ST_Time.Second] / 3600,
            day = time[N.ST_Time.Day], season = time[N.ST_Time.Season] }
    end)
end

---------------------------------------------------------------- items and recipes, read once
local itemCache, recipeCache = {}, {}
local SAME_AS = { RockNoTool = "Rock" } -- the Excavation Shed has its own name for stones

function World.item(name)
    if itemCache[name] == nil then
        itemCache[name] = Core.try(function()
            local row = StaticFindObject("/Game/Blueprints/DataTables/DT_ListOfItems.DT_ListOfItems"):FindRow(name)
            local settings, stats = row[DETAILS.Settings], row[DETAILS.Stats]
            return { storage = settings[SETTINGS.Storage] == 0 and "food" or "resource", food = stats[STATS.Food], hp = stats[STATS.HP],
                price = stats[STATS.Price], weight = stats[STATS.Weight], tool = row[DETAILS.ToolSettings][N.ST_ItemTool.ToolType_Activity] }
        end) or false
    end
    return itemCache[name] or nil
end

-- All tools, grouped by the job they are for, best first: { [job number] = { "IronAxe", "BronzeAxe", ... } }
local families
function World.toolFamilies()
    if families then return families end
    families = {}
    local names = Core.try(function()
        return StaticFindObject("/Game/Blueprints/DataTables/DT_ListOfItems.DT_ListOfItems"):GetRowNames()
    end, "item names") or {}
    for _, name in ipairs(names) do
        local item = World.item(name)
        if item and item.tool and item.tool > 0 and (item.hp or 0) > 0 then
            families[item.tool] = families[item.tool] or {}
            table.insert(families[item.tool], name)
        end
    end
    for job, list in pairs(families) do
        table.sort(list, function(a, b)
            local x, y = World.item(a).price, World.item(b).price
            if x ~= y then return x > y end
            return a < b
        end)
        Core.log("tools for job " .. job .. ": " .. table.concat(list, ", "))
    end
    return families
end

-- True while a recipe still has to be learned. The game's list has every recipe that can be learned, so what is not on it (planks, for
-- example) was never locked. Only a list that can't be read counts as locked, so we never make what you can't make yet.
function World.isLocked(product)
    if not product.needsUnlock then return false end
    local locked = Core.try(function()
        local list = Core.first("BP_VillageManager_C").Technology_CraftingRecipes_Locked
        for _, name in ipairs({ product.unlockId, product.key }) do
            if list:Contains(FName(name)) then return list:Find(FName(name)):get() == true end
        end
        return false
    end, "unlock list")
    return locked ~= false
end

local function resources(array)
    return Core.list(array, function(entry)
        return { item = entry[RESOURCE.Item].RowName:ToString(), count = entry[RESOURCE.Count] }
    end)
end

-- What a recipe makes and needs. Things that are simply collected have no recipe, then the name is the item.
local function recipe(handler)
    local name = handler.RowName:ToString()
    if not recipeCache[name] then
        local found = Core.try(function()
            local table = handler.DataTable
            if Core.nameOf(table:GetRowStruct()) ~= "ST_Item_Crafting_ItemRecipes" then return nil end
            local row = table:FindRow(name)
            local result = resources(row[ROW.Items])[1]
            return { item = result.item, makes = math.max(1, result.count),
                costs = resources(row[ROW.CraftingRecipe][CRAFTING.CraftingResources]),
                needsUnlock = row[ROW.CraftingRecipe][CRAFTING.IsLockedByTechnology], unlockId = row[ROW.RecipeID]:ToString(),
                tool = row[ROW.CraftingRecipe][CRAFTING.ToolNeededForCrafting], wear = row[ROW.CraftingRecipe][CRAFTING.ToolCost] }
        end)
        recipeCache[name] = found or { item = SAME_AS[name] or name, makes = 1, costs = {} }
        local parts = {}
        for _, cost in ipairs(recipeCache[name].costs) do parts[#parts + 1] = cost.count .. " " .. cost.item end
        Core.log(string.format("recipe %s = %s %s from [%s] tool=%s wear=%s%s", name, recipeCache[name].makes, recipeCache[name].item,
            table.concat(parts, ", "), tostring(recipeCache[name].tool), tostring(recipeCache[name].wear), found and "" or " (no recipe row)"))
    end
    return recipeCache[name]
end

---------------------------------------------------------------- workplaces
-- The game keeps lists of all buildings and villagers, sorted by village. Reading those is much faster than searching the
-- whole game. A list is only trusted after it had as many entries as a real search, and not any more once it differs.
local trusted = {}

local function search(class)
    local list = {}
    for _, object in ipairs(Core.all(class)) do
        if Core.try(function() return object.Ownership end) == PLAYER_VILLAGE then list[#list + 1] = object end
    end
    return list
end

local function readOrSearch(class, read, thorough)
    if trusted[class] == false then return search(class) end
    local list = {}
    Core.try(function() read(Core.first("BP_DataManager_C"), list) end)
    if trusted[class] and not thorough then return list end
    local real = search(class)
    if #real > 0 then
        local same = #real == #list
        if trusted[class] ~= same then
            Core.log(string.format("%s: the game's list has %d, a search finds %d%s", class, #list, #real, same and "" or ", so I search from now on"))
        end
        trusted[class] = same
    end
    return real
end

local function addValid(list, array)
    for _, object in ipairs(Core.list(array)) do
        if Core.isValid(object) then list[#list + 1] = object end
    end
end

-- All buildings of your village. thorough = really search, for things the game may not have on its list yet.
function World.buildings(thorough)
    return readOrSearch("BP_MasterBuilding_C", function(data, list)
        Core.list(data.ListOfBuildings, function(village)
            if village[N.ST_BuildingList.Ownership] ~= PLAYER_VILLAGE then return true end
            Core.list(village[N.ST_BuildingList.Categories], function(category)
                addValid(list, category[N.ST_BuildingCategory.ListOfBuildings])
                return true
            end)
            return true
        end)
    end, thorough)
end

-- Everyone who lives in your village.
function World.villagers()
    return readOrSearch("BP_NPC_C", function(data, list)
        Core.list(data.ListOfNPC, function(village)
            if village[N.ST_CharacterList.Ownership] == PLAYER_VILLAGE then addValid(list, village[N.ST_CharacterList.ListOfNPC]) end
            return true
        end)
    end)
end

function World.buildingId(building)
    return Core.try(function() return building.ID:ToString() end) or "?"
end

function World.buildingName(building)
    return (Core.className(building):gsub("^BP_Building_", ""):gsub("_C$", ""))
end

-- Where somebody works, or nil without a job. npc.Building is not enough: after work the game puts the house there.
function World.workplace(npc)
    local place = Core.try(function() return npc.BP_RelationsComponent.WorkPlaceReference end)
    if not Core.isValid(place) then place = Core.try(function() return npc.Building end) end
    if not Core.isValid(place) or World.buildingName(place):find("^House") then return nil end
    return place
end

function World.workers(building)
    return Core.try(function() return #building.People end) or 0
end

-- Everyone who works as a builder, with their level and working hours.
function World.builders()
    local list = {}
    for _, hut in ipairs(World.buildings()) do
        if World.buildingName(hut) == "BuildersHut" then
            for _, npc in ipairs(Core.list(hut.People)) do
                if Core.isValid(npc) then
                    list[#list + 1] = Core.try(function()
                        local stats, level = npc.BP_CharacterStatsComponent, {}
                        stats:GetSkillLevel(npc.ProfessionData[N.ST_Profession.Skill], level)
                        return { npc = npc, id = npc.ID:ToString(), name = stats.Name:ToString(), level = level.Level or 1,
                            start = npc.StartWorkingTime[N.ST_Hour.Hour], stop = npc.StopWorkingTime[N.ST_Hour.Hour] }
                    end, "builder")
                end
            end
        end
    end
    return list
end

-- Which seasons a product can be made in. All four switched off means that nobody ever set it, not that it is impossible.
local function isActive(active, season)
    local any = false
    for _, value in pairs(active) do any = any or value == true end
    return not any or active[season + 1] ~= false
end

-- The products of a workplace with everything the planner needs. power has one value per season.
function World.products(building, season)
    return Core.list(building.CurrentWorkersProduction, function(entry)
        local settings = entry[PROGRESS.RecipeSettings]
        local made = recipe(settings[RECIPE.RecipeHandler])
        local active, base = Core.list(entry[PROGRESS.ActiveSeasons]), Core.list(settings[RECIPE.BaseProductionPerHour])
        return {
            key = settings[RECIPE.RecipeHandler].RowName:ToString(),
            item = made.item, makes = made.makes, costs = made.costs, tool = made.tool or 0, wear = made.wear or 0,
            needsUnlock = made.needsUnlock == true, unlockId = made.unlockId or "",
            power = Core.list(entry[PROGRESS.PowerOfProduction]),
            inSeason = isActive(active, season) and not (#base == 4 and base[season + 1] == 0),
            noTool = entry[PROGRESS.NoTool], active = active, base = base,
        }
    end)
end

function World.isSeasonal(building)
    return Core.try(function() return building.SeasonalManagement end) == true
end

-- A product nobody ever used is switched off in all seasons. Then the menu shows a percentage, but nothing is made (2026-12-20).
-- So before it gets work, it is switched on in every season it can be made in.
local function switchOn(building, controller, product, index, power)
    local seasons, isNeeded = {}, false
    for season = 1, 4 do
        local canBeMade = not (#product.base == 4 and product.base[season] == 0)
        seasons[season] = product.active[season] == true or canBeMade
        if canBeMade and (power[season] or 0) > 0 and product.active[season] ~= true then isNeeded = true end
    end
    if not isNeeded then return end
    controller:Server_UpdateProductionActiveSeasons(building, index - 1, seasons)
    Core.log("switched on " .. product.key .. " in " .. World.buildingName(building))
    product.active = seasons
end

-- Sets percentages like the player does in the menu. wanted maps a product's position to four values, one per season.
-- The game keeps the sum ("Total Work Intensity") separately, so that has to follow.
function World.setPower(building, products, wanted)
    local _, controller = World.player()
    local before = Core.list(building.SeasonalProductionPower)
    local order = {}
    for index in pairs(wanted) do order[#order + 1] = index end
    -- Lower first, so the sum never goes above 100 on the way.
    table.sort(order, function(a, b)
        return wanted[a][1] - products[a].power[1] < wanted[b][1] - products[b].power[1]
    end)
    for _, index in ipairs(order) do
        Core.try(function() switchOn(building, controller, products[index], index, wanted[index]) end, "switch on a product")
        controller:Server_UpdateProductionPower(building, index - 1, wanted[index])
        products[index].power = wanted[index]
    end
    for season = 1, 4 do
        local sum = 0
        for _, product in ipairs(products) do sum = sum + (product.power[season] or 0) end
        local difference = sum - (before[season] or 0)
        if difference > 0 then
            controller:Server_IncreaseSeasonalProductionPowerInBuilding(building, difference, season - 1)
        elseif difference < 0 then
            controller:Server_DecreaseSeasonalProductionPowerInBuilding(building, -difference, season - 1)
        end
    end
end

---------------------------------------------------------------- storages and needs
local function inventory(kind)
    local village = Core.first("BP_VillageManager_C")
    if not village then return nil end
    local component = kind == "food" and village.FoodStorageInventory or village.ResourceStorageInventory
    return Core.isValid(component) and component or nil
end

local function countIn(storage, item)
    local found, count = {}, {}
    storage:FindAllItemsOfID_InInventory(FName(item), false, false, false, found, count)
    return found.found and count.Count or 0
end

-- How many of an item are in both storages together.
function World.stock(item)
    local total = 0
    for _, kind in ipairs({ "food", "resource" }) do
        local storage = inventory(kind)
        if storage then total = total + countIn(storage, item) end
    end
    return total
end

-- Weight in and limit of a storage, or nil when there is none.
function World.storage(kind)
    local storage = inventory(kind)
    if not storage then return nil end
    local limit = storage.FinalOverloadWeight
    if not limit or limit <= 0 then return nil end
    return { weight = storage.CurrentTotalWeightOfInventory, limit = limit }
end

-- What was used and made yesterday. Today's list is still being written by the game's background thread.
function World.yesterday()
    local used, made = {}, {}
    Core.list(Core.first("BP_EconomyManager_C").YesterdayProduction, function(entry)
        local name = entry.ItemId:ToString()
        used[name], made[name] = entry.UsedCount, entry.ProducedCount
    end)
    return used, made
end

-- Chests in your workplaces that hold something. Workers take tools from there first.
function World.chests()
    local list = {}
    for _, class in ipairs({ "BP_FurnitureContainer_Chest_C", "BP_FurnitureContainer_Barrel_C" }) do
        for _, chest in ipairs(Core.all(class)) do
            local inside = Core.try(function()
                return chest.Ownership == PLAYER_VILLAGE and chest.InventoryComponent.CurrentTotalWeightOfInventory or 0
            end) or 0
            if inside > 0 then list[#list + 1] = chest end
        end
    end
    return list
end

function World.countIn(chest, item)
    local found, count = {}, {}
    chest.InventoryComponent:FindAllItemsOfID_InInventory(FName(item), false, false, false, found, count)
    return found.found and count.Count or 0
end

---------------------------------------------------------------- storage buildings
-- The game's limit is the sum of GetChestLimit of all storage buildings of a kind. One that is still being built doesn't count.
function World.storageBuildings(kind)
    local list = {}
    for _, building in ipairs(World.buildings()) do
        if World.buildingName(building) == (kind == "food" and "FoodStorage" or "ResourceStorage") and building.BuildingConstructed ~= false then
            local limit = {}
            building:GetChestLimit(limit)
            list[#list + 1] = { building = building, id = World.buildingId(building), limit = limit.Limit or 0 }
        end
    end
    return list
end

function World.setStorageLimit(kind, limit)
    inventory(kind):SetFinalOverloadWeight_BPI(limit)
end

-- Takes items out of the Resource Storage first, then out of the Food Storage, because World.stock counts both.
-- Returns how many were really taken.
function World.takeFromStorage(item, amount)
    local before = World.stock(item)
    for _, kind in ipairs({ "resource", "food" }) do
        local storage, left = inventory(kind), amount - (before - World.stock(item))
        local there = storage and left > 0 and countIn(storage, item) or 0
        if there > 0 then storage:RemoveItemFromInventory_ByName(FName(item), math.min(left, there), {}, {}) end
    end
    return before - World.stock(item)
end

-- Food the villagers are allowed to eat, as set in the game's own list.
function World.foods()
    local foods = {}
    Core.try(function()
        Core.first("BP_VillageManager_C").FoodItemsInOrder:ForEach(function(key, value)
            local name = key:get():ToString()
            local item = value:get() and World.item(name)
            if item and item.food > 0 then foods[name] = item.food end
        end)
    end, "food list")
    return foods
end

function World.population()
    return #World.villagers()
end

-- The game's own totals, only logged for now to learn what their units are.
function World.ownTotals()
    local village, parts = Core.first("BP_VillageManager_C"), {}
    for _, field in ipairs({ "TotalNumberOfFood", "TotalFoodToConsume", "TotalNumberOfWater", "TotalWaterToConsume",
        "TotalNumberOfWood", "TotalWoodToConsume" }) do
        parts[#parts + 1] = field .. "=" .. tostring(Core.try(function() return village[field] end))
    end
    return table.concat(parts, " ")
end

return World
