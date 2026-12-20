-- The village economy, everything that touches the game: stalls, what they sold, stock, and giving a family its food.
local Core = require("core")
local World = require("world")
local N = require("names")

local Game = {}

local TRADE = { -- long names of the game's fields for one line of a stall's list
    item = "Item_76_81F832E3403405B7B4B76DB5CFBAB39A", power = "PowerOfProduction_88_68B9577C417A9A794ADA18B161ADE903",
    perHour = "NumberPerHour_93_6BF1231F4CA10AD5757A7CAA2EC29DCF", seasons = "ActiveSeasons_87_D50CF9C7449FC1010DC83EBD208450F0",
}
local PRESET = { wealth = "Wealth_29_3E08FA8A48CDF19E77E5A291610CF1D5", id = "PresetID_28_6ED4DA98478F332F9ABE178ECD9206A7" }
-- The game's numbers for the kind of shop. 4 = food was seen on a real stall. 2 = clothing: every garment in the item table has it.
local CLOTHING, FOOD = 2, 4
local NO_CLOTHES = { "Pouch", "Backpack", "Saddle" }
local COIN = 10 -- the game stores tenths
local TREAT_FROM, TREAT_TO = 40 * COIN, 130 * COIN

---------------------------------------------------------------- items
local cache = {}

-- What an item is for a stall: { item, price (tenths), shop, kind = "clothes", "treat", "everyday" or "goods", food, water }, or nil.
function Game.ware(name, levelOf)
    if cache[name] == nil then
        cache[name] = Core.try(function()
            local row = StaticFindObject("/Game/Blueprints/DataTables/DT_ListOfItems.DT_ListOfItems"):FindRow(name)
            local settings, stats = row[N.ST_ItemDetails.Settings], row[N.ST_ItemDetails.Stats]
            local shop, price = settings[N.ST_ItemSettings.ShopType], math.floor(stats[N.ST_ItemStats.Price] * COIN + 0.5)
            local ware = { item = name, price = price, shop = shop, kind = "goods", food = stats[N.ST_ItemStats.Food], water = stats[N.ST_ItemStats.Water] }
            if shop == FOOD then
                local isTreat = price >= TREAT_FROM and price <= TREAT_TO and not settings[N.ST_ItemSettings.UseCapacity] and ware.food + ware.water > 0
                ware.kind = isTreat and "treat" or "everyday"
            elseif shop == CLOTHING then
                ware.level = levelOf(price)
                for _, word in ipairs(NO_CLOTHES) do
                    if name:find(word, 1, true) then ware.level = nil end
                end
                ware.kind = ware.level and "clothes" or "goods"
            end
            return price > 0 and ware or nil
        end, "item " .. name) or false
    end
    return cache[name] or nil
end

---------------------------------------------------------------- stalls
function Game.stalls()
    local list = {}
    for _, building in ipairs(World.buildings()) do
        if World.buildingName(building) == "MarketStall" then list[#list + 1] = building end
    end
    return list
end

-- What one stall offers now: { kinds, sale = list of wares, perHour = tenths of a coin base price sold per hour }.
-- nil when nobody works there or nothing is switched on.
function Game.readStall(stall, season, levelOf)
    if World.workers(stall) == 0 then return nil end
    local result = { kinds = {}, sale = {}, perHour = 0 }
    Core.list(stall.CurrentTrade, function(entry)
        local power, active = Core.list(entry[TRADE.power])[season + 1] or 0, Core.list(entry[TRADE.seasons])[season + 1]
        if power <= 0 or active == false then return true end
        local ware = Game.ware(entry[TRADE.item].RowName:ToString(), levelOf)
        if ware then
            result.sale[#result.sale + 1] = ware
            result.kinds[ware.shop == FOOD and "food" or ware.shop == CLOTHING and "clothing" or "shop" .. tostring(ware.shop)] = true
            result.perHour = result.perHour + (Core.list(entry[TRADE.perHour])[season + 1] or 0) * ware.price
        end
        return true
    end)
    return #result.sale > 0 and result or nil
end

-- What the statistics say about yesterday: coins made (tenths), and a number that changes when the list is a new one.
-- Today's list is never read: the game's background thread is still writing it.
function Game.yesterday()
    local used, made = World.yesterday()
    local mark = 0
    for name, count in pairs(made) do mark = mark + (count * 3 + (used[name] or 0) * 7) * #name end
    return made.Coin or 0, mark
end

---------------------------------------------------------------- people
-- The pie replaces a meal: what it feeds goes into the family's own supply, so the village doesn't eat more because of it.
-- FoodBuffer and WaterBuffer are the house's supply in points, 100 for 1.0 of the item table (likely, from saves). Never written before.
function Game.feed(npc, item)
    return Core.try(function()
        local house, ware = npc.BP_RelationsComponent.HouseReference, cache[item]
        local food, water = house.FoodBuffer + ware.food * 100, house.WaterBuffer + ware.water * 100
        house.FoodBuffer, house.WaterBuffer = food, water
        return math.abs(house.FoodBuffer - food) < 1 and math.abs(house.WaterBuffer - water) < 1
    end, "fill a house") == true
end

---------------------------------------------------------------- the rest
-- The in-game moment of the last save, as text. Right after a save nothing is booked, so the save and our data always fit together.
function Game.lastSave()
    return Core.try(function()
        local time, T = Core.first("GM_MedievalDynasty_C").SaveGameReference.Time, N.ST_Time
        return string.format("%d-%d-%d-%d-%d-%d", time[T.Year], time[T.Season], time[T.Day], time[T.Hour], time[T.Minute], time[T.Second])
    end) or "?"
end

-- What the Sewing Huts are able to make and have been told to. The Production Manager leaves everything else alone.
function Game.tailored()
    local managed, list = Core.store("production"), {}
    for _, building in ipairs(World.buildings()) do
        if World.buildingName(building) == "Sewing" and World.workers(building) > 0 then
            local id = World.buildingId(building)
            for _, product in ipairs(World.products(building, 0)) do
                local on = managed["orig/" .. id .. "/" .. product.key] ~= nil
                for _, power in ipairs(product.power) do on = on or power > 0 end
                if on then list[product.item] = true end
            end
        end
    end
    return list
end

-- Read only, once per session, for the next step: are there ready-made outfits for richer people? Writes one line to the log.
function Game.lookAtOutfits()
    for _, field in ipairs({ "AvailableMalePresets", "AvailableFemalePresets" }) do
        local counts, examples = {}, {}
        Core.list(Core.first("BP_NPC_Manager_C")[field], function(preset)
            for _, wealth in ipairs(Core.list(preset[PRESET.wealth])) do
                counts[wealth] = (counts[wealth] or 0) + 1
                if counts[wealth] <= 3 then examples[wealth] = (examples[wealth] or "") .. " " .. preset[PRESET.id]:ToString() end
            end
            return true
        end)
        local parts = {}
        for wealth, count in pairs(counts) do parts[#parts + 1] = string.format("level %s: %.0f (%s )", tostring(wealth), count, examples[wealth]) end
        table.sort(parts)
        Core.log("ECONOMY outfits by wealth, " .. field .. ": " .. (#parts > 0 and table.concat(parts, ", ") or "none found"))
    end
end

return Game
