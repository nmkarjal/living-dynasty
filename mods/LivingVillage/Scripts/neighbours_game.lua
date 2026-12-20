-- The neighbours, everything that touches the game: the other villages, their merchants and what is in their bags. Also used by merchants.lua.
local Core = require("core")
local World = require("world")
local Goods = require("goods")
local N = require("names")
local Plan = require("neighbours_plan")

local Game = {}

local NOBODY = 1 -- the game's number for people without a village. 0 is the player's, 2 and up are the neighbours
local PEOPLE_PER_STEP = 12
local KEEP_AWAY = 15 -- metres: no bag changes while you stand next to somebody
local FOR_EVERYBODY = 0 -- coins belong to nobody, goods to the village of the merchant (seen in the save)
local RANGES = "/Game/Blueprints/DataTables/DT_VillagesOriginAndRange.DT_VillagesOriginAndRange"
local RANGE_VILLAGE = "Village_6_E36CDDCA4601595C84224B9CA7CE20F0"

---------------------------------------------------------------- who lives in the other villages
-- list of { id, place, kinds, vendors, people }, sorted. vendors and people (all others) = lists of { npc, id, owner, name, category, place }.
-- Ask Core.isValid(person.npc) before use. Game.people = everybody in one list.
Game.villages, Game.people = nil, {}
local scan

-- place = where they work, otherwise where they live. category only for merchants.
function Game.describe(npc, owner)
    return Core.try(function()
        local relations = npc.BP_RelationsComponent
        local base = Core.isValid(relations.WorkPlaceReference) and relations.WorkPlaceReference or Core.isValid(relations.HouseReference) and relations.HouseReference or npc
        return { npc = npc, id = npc.ID:ToString(), owner = owner, name = npc.BP_CharacterStatsComponent.Name:ToString(), place = World.place(base),
            category = npc.Vendor == true and npc.VendorCat.RowName:ToString() or nil }
    end, "read a neighbour")
end

local function finishScan()
    local list = {}
    for owner, vendors in pairs(scan.found) do
        table.sort(vendors, function(a, b) return a.id < b.id end)
        local kinds, has, place = {}, {}, { X = 0, Y = 0, Z = 0 }
        for _, vendor in ipairs(vendors) do
            local kind = Plan.kindOf(vendor.category)
            if kind and not has[kind] then has[kind], kinds[#kinds + 1] = true, kind end
            for axis, value in pairs(place) do place[axis] = value + vendor.place[axis] / #vendors end
        end
        if #kinds > 0 then list[#list + 1] = { id = owner, place = place, kinds = kinds, vendors = vendors, people = scan.others[owner] or {} } end
    end
    table.sort(list, function(a, b) return a.id < b.id end)
    Game.villages, Game.people, scan = list, scan.everybody, nil
end

function Game.forget()
    Game.villages, Game.people, scan = nil, {}, nil
end

-- Looks at a few people per call. Returns true when the list is new.
function Game.lookAround()
    if not scan then
        scan = { people = {}, at = 0, found = {}, others = {}, everybody = {} }
        Core.list(Core.first("BP_DataManager_C").ListOfNPC, function(village)
            local owner = village[N.ST_CharacterList.Ownership]
            if owner <= NOBODY then return true end
            for _, npc in ipairs(Core.list(village[N.ST_CharacterList.ListOfNPC])) do scan.people[#scan.people + 1] = { npc = npc, owner = owner } end
            return true
        end)
        return false
    end
    for _ = 1, PEOPLE_PER_STEP do
        scan.at = scan.at + 1
        local person = scan.people[scan.at]
        if not person then finishScan(); return true end
        local known = Core.isValid(person.npc) and Game.describe(person.npc, person.owner)
        if known and known.place then
            local lists = known.category and scan.found or scan.others
            lists[person.owner] = lists[person.owner] or {}
            table.insert(lists[person.owner], known)
            table.insert(scan.everybody, known)
        end
    end
    return false
end

function Game.person(id)
    for _, person in ipairs(Game.people) do
        if person.id == id then return person end
    end
    return nil
end

---------------------------------------------------------------- bags
local function bagOf(npc)
    local bag = Core.isValid(npc) and npc.InventoryComponent
    return Core.isValid(bag) and bag or nil
end
Game.bagOf = bagOf

function Game.count(npc, item)
    local bag = bagOf(npc)
    return bag and Goods.count(bag, item) or 0
end

-- Changes when anything in the bag changes.
function Game.mark(npc)
    local bag = bagOf(npc)
    return bag and string.format("%.0f %.0f", Goods.count(bag, "Coin"), bag.CurrentTotalWeightOfInventory or 0) or nil
end

-- Nobody changes a bag somebody may be looking into.
function Game.mayChange(npc)
    if not bagOf(npc) or World.metersToPlayer(npc) < KEEP_AWAY then return false end
    local out = {}
    npc:GetIsInDialogue_BPI(out)
    return out.IsInDialogue ~= true
end

-- Adds or takes pieces. Returns what really changed, counted.
function Game.change(npc, item, difference)
    local bag = bagOf(npc)
    difference = math.floor(difference)
    if not bag or difference == 0 then return 0 end
    if difference < 0 then return -(Goods.take(bag, item, -difference)) end
    local before, part = Goods.count(bag, item), Goods.new(item, difference)[1]
    bag:AddItemToInventory(FName(item), difference, true, part.hp, part.hp, part.capacity, part.freshness, item == "Coin" and FOR_EVERYBODY or npc.Ownership,
        false, true, false, 0, {})
    return Goods.count(bag, item) - before
end

---------------------------------------------------------------- names on the map
local function readMarkers()
    local markers, names = {}, {}
    for _, marker in ipairs(Core.all("UI_VillageMarker_C")) do
        Core.try(function()
            local name, spot = marker.txt_VillageName:GetText():ToString(), marker.Location
            if name ~= "" then
                markers[#markers + 1], names[#names + 1] = { X = spot.X, Y = spot.Y }, name
            end
        end, "village on the map")
    end
    return markers, names
end

-- Finds out what the villages are called: { [id] = name }, or nil. The names are only there after the map page was made once (likely).
function Game.mapNames()
    local places, markers, names = {}, readMarkers()
    for index, village in ipairs(Game.villages or {}) do places[index] = village.place end
    local match = Plan.matchMap(places, markers)
    if not match then return nil, #markers end
    local found = {}
    for index, village in ipairs(Game.villages) do found[village.id] = names[match[index]] end
    return found, #markers
end

-- For the log of the test, in case the names don't fit: where the map has them, where the villages are, and the game's own list.
function Game.nameClues()
    local markers, names = readMarkers()
    local onMap, places = {}, {}
    for index, name in ipairs(names) do onMap[index] = string.format("%s (%.0f %.0f)", name, markers[index].X, markers[index].Y) end
    for index, village in ipairs(Game.villages or {}) do places[index] = string.format("%.0f (%.0f %.0f)", village.id, village.place.X / 100, village.place.Y / 100) end
    local own = Core.try(function()
        local ranges, parts = StaticFindObject(RANGES), {}
        for _, row in ipairs(ranges:GetRowNames()) do parts[#parts + 1] = string.format("%s = %s", row, tostring(ranges:FindRow(row)[RANGE_VILLAGE])) end
        return table.concat(parts, ", ")
    end) or "not readable"
    return string.format("map: %s | places in metres: %s | table: %s", #onMap > 0 and table.concat(onMap, ", ") or "no names", table.concat(places, ", "), own)
end

return Game
