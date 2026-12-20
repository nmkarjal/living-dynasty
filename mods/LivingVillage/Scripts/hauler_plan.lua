-- The hauler's thinking, without any game access, so tools/test_hauler.py can run it.
--
-- pile: key, item, kind ("food" or "resource", the storage it belongs to), count, each (kg per piece), chest (its ID), full (share of the
-- chest's limit), metres (to the storage), short (the village needs it now)
local Plan = {}

Plan.LOAD = 25 -- kg per trip, the limit villagers have in the game
Plan.SPARE = 0.95 -- haulers fill a storage up to here. The rest stays free, so the workers themselves can still put things in

-- A farm has no list of products in the game. This is what its fields and trees give to eat. Grain, seeds and flax stay:
-- they are sown again.
local HARVEST = { FarmShed = { "Onion", "Cabbage", "Carrot", "Beetroot", "APPLE", "Pear", "Plum", "Cherry" } }

-- What may leave a workplace: what it makes itself, without ingredients it uses there and without tools.
--   products = list of { item, costs = list of { item } }, isTool(item)
function Plan.ownGoods(building, products, isTool)
    local needed, list, seen = {}, {}, {}
    for _, product in ipairs(products) do
        for _, cost in ipairs(product.costs) do needed[cost.item] = true end
    end
    local function add(item)
        if not seen[item] and not needed[item] and not isTool(item) then seen[item], list[#list + 1] = true, item end
    end
    for _, product in ipairs(products) do add(product.item) end
    for _, item in ipairs(HARVEST[building] or {}) do add(item) end
    return list
end

-- How many kg still go into a storage. Things the village is short of may also use the spare room.
function Plan.room(storage, short)
    if not storage then return 0 end
    return storage.limit * (short and 1 or Plan.SPARE) - storage.weight
end

local function fits(pile, room)
    return pile.each <= 0 and pile.count or math.min(pile.count, math.floor(room / pile.each + 0.0001))
end

-- Shortages first, then full chests, then bigger piles, then the shorter way.
local function before(a, b)
    if (a.short == true) ~= (b.short == true) then return a.short == true end
    if (a.full >= 0.9) ~= (b.full >= 0.9) then return a.full >= 0.9 end
    local x, y = math.floor(math.min(a.count * a.each, Plan.LOAD)), math.floor(math.min(b.count * b.each, Plan.LOAD))
    if x ~= y then return x > y end
    if a.metres ~= b.metres then return a.metres < b.metres end
    return a.key < b.key
end

-- The next trip: one chest, one storage, up to 25 kg. Returns { chest, kind, items = list of { item, count } } or nil.
-- taken(chest) = somebody is already on the way there.
function Plan.trip(piles, storages, taken)
    local open = {}
    for _, pile in ipairs(piles) do
        if not taken(pile.chest) and pile.count > 0 and fits(pile, Plan.room(storages[pile.kind], pile.short)) > 0 then open[#open + 1] = pile end
    end
    table.sort(open, before)
    local first = open[1]
    if not first then return nil end
    local trip, kilos = { chest = first.chest, kind = first.kind, items = {} }, 0
    for _, pile in ipairs(open) do
        if pile.chest == first.chest and pile.kind == first.kind then
            local room = math.min(Plan.LOAD, Plan.room(storages[pile.kind], pile.short)) - kilos
            local count = fits(pile, room)
            if #trip.items == 0 and count == 0 then count = 1 end -- one heavy piece is always a trip
            if count > 0 then
                trip.items[#trip.items + 1] = { item = pile.item, count = count, pile = pile }
                kilos = kilos + count * pile.each
            end
        end
    end
    trip.kilos = kilos
    return trip
end

return Plan
