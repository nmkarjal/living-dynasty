-- Events, everything that touches the game: the game's own season events, buildings that burn or lose their roof, smoke and flames,
-- buckets, the fire people meet at, the food and drink for a feast, crops, firewood and families. Damage itself is in repairs.lua.
--
-- Proven: condition of every part is saved (0 to 1). Taking items out of the Resource Storage works.
-- Likely, only from the dump, tried first by events_test.lua: DecreaseCondition, Repair, the list of material for a repair (the game
-- fills it below half condition), and placing effects. Likely and harmless if it fails: the event list, the bucket, clapping.
local Core = require("core")
local World = require("world")
local Sites = require("sites")
local Goods = require("goods")
local Repairs = require("repairs")
local N = require("names")

local Game = {}

local EVENT = { -- ST_SeasonEvent and ST_EventHistory_Main, dumps/run3
    good = "GoodEvent_42_2E0F323341646C74A8D14EB728A88763", weight = "Weight_48_1F82B6894DEDA1398E1B4282F5AB2040",
    difficulty = "Difficulty_51_F96F8BAE40766BA8503485A112A4F6B5", name = "Name_4_EA7DF8214AC3A4CE90F647BDFEDD58B4",
    handle = "EventRowHandle_11_D1343F384E06EB890C664B863121A032",
}
local EMOTE = { Male = "EmoteMontageMale_18_CB88E6E840D43B8C30788095F31AB207", Female = "EmoteMontageFemale_17_2917970844A0886B108CEF8F13CA8B3B" }
local EVENTS = "/Game/Blueprints/DataTables/DT_Events.DT_Events"
local EMOTES = "/Game/Blueprints/AnimData/DT_Emotes.DT_Emotes"
local ITEMS = "/Game/Blueprints/DataTables/DT_ListOfItems.DT_ListOfItems"
local EFFECTS = { smoke = "/Game/Effects/ChimneySmoke/NS_ChimneySmoke.NS_ChimneySmoke", flames = "/Game/Effects/Campfire/NS_CampFire.NS_CampFire" }
local PLAYER_VILLAGE = 0
local NO_TURN = { X = 0, Y = 0, Z = 0, W = 1 }
local WALLS = 3 -- stage of walls in sites.lua, roofs come after that. Base and frame never burn
local BURNS = { House = true, Kitchen = true, Smithy = true }
local LEAST_PARTS, LEAST_ROOFS = 4, 2
local MAKERS = { Kitchen = true, Tavern = true }

-- From the game's production tables (dumps/run4/tables.json). What doesn't exist in the item table is left out.
local DRINKS = { "OatAle", "OatBeer", "RyeBeer", "WheatBeer", "Mead", "BerryWine", "AppleWine", "CherryWine", "PearWine", "PlumWine" }
local FOODS = { "MeatPie", "FruitPie", "CherryPie", "PoppySeedPie", "FishTart", "FruitTart", "MeatTart", "PearTart", "PlumTart", "RoastedMeat", "RoastedFish",
    "MeatWithGravy", "Stew", "Cheese", "WhiteBread" }
Game.TABLE = { drink = DRINKS, food = FOODS }

local function asset(path)
    local object = StaticFindObject(path)
    if Core.isValid(object) then return object end
    Core.try(function() LoadAsset(path:match("^[^.]+")) end)
    object = StaticFindObject(path)
    return Core.isValid(object) and object or nil
end

function Game.daysPerSeason()
    local days = Core.try(function() return Core.first("GS_GameState_C").DaysPerSeason end)
    return days and days > 0 and days or 3
end

---------------------------------------------------------------- the game's own season events, only read
local complained = false -- it is asked every hour, so a problem is logged once

-- { names = list of the last ones, count = length of the history, newest, chance }, or nil when it can't be read.
function Game.ownEvents()
    local own = Core.try(function()
        local manager = Core.first("BP_EventManager_C")
        local names = Core.list(manager.LastEvents, function(name) return name:ToString() end)
        local history = Core.list(manager.EventsHistory, function(entry) return entry[EVENT.handle].RowName:ToString() end)
        return { names = names, count = #history, newest = history[#history], chance = manager.EventHappenChance }
    end, not complained and "the game's events" or nil)
    complained = complained or not own
    return own
end

-- true, false, or nil when the event is unknown.
function Game.isGoodEvent(name)
    return Core.try(function() return asset(EVENTS):FindRow(name)[EVENT.good] end)
end

-- One text per event, for the test.
function Game.eventTable()
    local lines, rows = {}, asset(EVENTS)
    for _, name in ipairs(rows and rows:GetRowNames() or {}) do
        lines[#lines + 1] = Core.try(function()
            local row = rows:FindRow(name)
            return string.format("%s \"%s\" good=%s weight=%s difficulty=%s", name, row[EVENT.name]:ToString(), tostring(row[EVENT.good]), tostring(row[EVENT.weight]), tostring(row[EVENT.difficulty]))
        end, "event " .. name)
    end
    return lines
end

---------------------------------------------------------------- buildings and their parts
function Game.title(building)
    return (Sites.title(building))
end

function Game.building(id)
    for _, building in ipairs(World.buildings()) do
        if World.buildingId(building) == id then return building end
    end
    return nil
end

-- Walls and roofs that stand: { { index, stage, actor, place } }. index is the same as in sites.lua.
function Game.burnable(building)
    local list = {}
    for _, part in ipairs(Sites.parts(building)) do
        if part.stage >= WALLS and part.done and Core.isValid(part.actor) then
            part.place = World.place(part.actor)
            list[#list + 1] = part
        end
    end
    return list
end

function Game.canBurn(building)
    return BURNS[(World.buildingName(building):gsub("[_%d]+", ""))] == true and Sites.isFinished(building)
end

-- { building, id, title, parts } of a building that can burn, or nil.
function Game.target(building)
    if not Core.isValid(building) then return nil end
    local id = World.buildingId(building)
    if id == "?" or not Game.canBurn(building) then return nil end
    local parts = Game.burnable(building)
    if #parts < LEAST_PARTS then return nil end
    return { building = building, id = id, title = Sites.title(building), parts = parts }
end

function Game.possibleTargets()
    local list = {}
    for _, building in ipairs(World.buildings()) do
        if Game.canBurn(building) then list[#list + 1] = building end
    end
    return list
end

function Game.part(building, index)
    for _, part in ipairs(Sites.parts(building)) do
        if part.index == index and Core.isValid(part.actor) then return part.actor end
    end
    return nil
end

-- The same for events and builders, so there is only one way to break and repair a part.
Game.condition, Game.setCondition, Game.repair, Game.repairNeeds, Game.refresh = Repairs.condition, Repairs.setCondition, Repairs.repair, Repairs.needs, Repairs.refresh

-- The roofs of a finished building, for a storm: { building, id, title, parts }, or nil when there are too few.
function Game.roofs(building)
    if not Core.isValid(building) or not Sites.isFinished(building) then return nil end
    local id, list = World.buildingId(building), {}
    if id == "?" then return nil end
    for _, part in ipairs(Game.burnable(building)) do
        if part.stage > WALLS then list[#list + 1] = part end
    end
    return #list >= LEAST_ROOFS and { building = building, id = id, title = Sites.title(building), parts = list } or nil
end

-- Where to stand with a bucket, and the point to look at.
function Game.spot(target, number, water)
    local place, standing = World.place(target.building), {}
    for _, part in ipairs(target.parts) do
        if Core.isValid(part.actor) then standing[#standing + 1] = part end
    end
    if #standing == 0 then return place, place end
    local ok, spot, look = pcall(Sites.spot, { place = place, storage = water }, standing, standing[(number * 3) % #standing + 1])
    if ok then return spot, look end
    Core.log("EVENTS no good place to stand at the fire: " .. tostring(spot))
    return place, place
end

-- Where the smoke comes out: a part of the roof, if there is one.
function Game.roof(parts)
    for _, part in ipairs(parts) do
        if part.stage > WALLS then return part.actor end
    end
    return parts[1].actor
end

---------------------------------------------------------------- smoke and flames
local function centre(actor)
    local origin, extent = {}, {}
    actor:GetActorBounds(false, origin, extent, false)
    return { X = origin.X, Y = origin.Y, Z = origin.Z }, extent
end

-- Returns the effect, or nil. what = "smoke" (above the middle of an object) or "flames" (in it).
function Game.light(what, actor)
    if not Core.isValid(actor) then return nil end
    return Core.try(function()
        local system = asset(EFFECTS[what])
        if not system then Core.log("EVENTS no effect for " .. what); return nil end
        local place, extent = centre(actor)
        place.Z = place.Z + (what == "smoke" and (extent.Z or 0) * 0.6 or -(extent.Z or 0) * 0.5)
        local size = what == "smoke" and 3 or 2
        local effect = StaticFindObject("/Script/Niagara.Default__NiagaraFunctionLibrary"):SpawnSystemAtLocation(actor, system, place, { Pitch = 0, Yaw = 0, Roll = 0 },
            { X = size, Y = size, Z = size }, false, true, 0, false)
        return Core.isValid(effect) and effect or nil
    end, what)
end

function Game.isLit(effect)
    return Core.isValid(effect) and Core.try(function() return effect:IsActive() end) == true
end

function Game.putOut(effect)
    if not Core.isValid(effect) then return true end
    Core.try(function()
        effect:Deactivate()
        effect:K2_DestroyComponent(effect:GetOwner())
    end, "put out")
    return not Game.isLit(effect)
end

-- After Ctrl+R in the middle of a fire our effects are still there, but nobody remembers them. The game's own ones belong to a
-- campfire or a building, ours to the world itself.
function Game.putOutLeftovers()
    local count = 0
    for _, effect in ipairs(Core.all("NiagaraComponent")) do
        Core.try(function()
            local name = Core.nameOf(effect.Asset)
            if (name == "NS_CampFire" or name == "NS_ChimneySmoke") and Core.className(effect:GetOwner()):find("WorldSettings", 1, true) and Game.putOut(effect) then count = count + 1 end
        end)
    end
    Core.log(string.format("EVENTS put out %.0f effects from before", count))
end

---------------------------------------------------------------- water
local function nearest(name, place)
    local best, bestMetres = nil, math.huge
    for _, building in ipairs(World.buildings()) do
        if World.buildingName(building) == name and Sites.isFinished(building) then
            local here = World.place(building)
            local metres = here and World.metres(here, place) or math.huge
            if metres < bestMetres then best, bestMetres = here, metres end
        end
    end
    return best, bestMetres
end

-- { buckets, metres (to the well, or nil), place (where people fetch water, or nil) }
function Game.water(place)
    local well, metres = nearest("Well", place)
    -- Without a well empty buckets are no help.
    local buckets = World.stock("BucketWithWater") + (well and World.stock("Bucket") or 0)
    return { buckets = buckets, metres = well and metres or nil, place = well or (buckets > 0 and nearest("ResourceStorage", place)) or nil }
end

-- You count as a helper when you stand at the fire with a bucket in your hand (the name of that object is a guess).
function Game.isPlayerHelping(place, metres)
    local player = World.player()
    local here = player and World.place(player)
    if not here or World.metres(here, place) > metres then return false end
    return Core.className(Core.try(function() return player.HeldItem end)):find("Bucket", 1, true) ~= nil
end

local bucket -- the path of the model, or false when there is none. Never the model itself: the game clears it from memory
local function bucketModel()
    if bucket ~= nil then return bucket and asset(bucket) end
    local mesh = Core.try(function()
        local row = StaticFindObject(ITEMS):FindRow("BucketWithWater")
        return StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"):LoadAsset_Blocking(row[N.ST_ItemDetails.Settings][N.ST_ItemSettings.WorldMesh])
    end, "bucket")
    bucket = Core.isValid(mesh) and Core.fullName(mesh):match("^%S+ (.+)$") or false
    Core.log("EVENTS bucket model: " .. (bucket or "none, people carry nothing"))
    return bucket and mesh
end

-- Like Actors.pickUp, which has no bucket. Actors.putDown and Actors.giveBack take it away again.
function Game.giveBucket(body)
    Core.try(function()
        local mesh = bucketModel()
        if not mesh then return end
        local where = { Rotation = NO_TURN, Translation = { X = 22, Y = 30, Z = -10 }, Scale3D = { X = 1, Y = 1, Z = 1 } }
        local part = body.npc:AddComponentByClass(StaticFindObject("/Script/Engine.StaticMeshComponent"), false, where, false)
        body.load[#body.load + 1] = part
        part:SetMobility(2)
        part:SetCollisionEnabled(0)
        part:SetStaticMesh(mesh)
        part:K2_AttachToComponent(body.npc:K2_GetRootComponent(), FName("None"), 0, 0, 0, false)
        part:K2_SetRelativeTransform(where, false, {}, true)
    end, "carry a bucket")
end

---------------------------------------------------------------- feasts
-- The campfire of the village that is closest to its houses, otherwise the Tavern or the Well.
function Game.meetingPlace()
    local homes = {}
    for _, building in ipairs(World.buildings()) do
        if World.buildingName(building):find("^House") then homes[#homes + 1] = World.place(building) end
    end
    if #homes == 0 then return nil end
    local middle = { X = 0, Y = 0, Z = 0 }
    for _, home in ipairs(homes) do middle = { X = middle.X + home.X / #homes, Y = middle.Y + home.Y / #homes, Z = middle.Z + home.Z / #homes } end
    local best, bestMetres = nil, 150
    for _, fire in ipairs(Core.all("BP_FurnitureWorkbench_SimpleCampfire_C")) do
        local place = Core.try(function() return fire.Ownership end) == PLAYER_VILLAGE and World.place(fire)
        local metres = place and World.metres(place, middle)
        if metres and metres < bestMetres then best, bestMetres = place, metres end
    end
    if best then return best end
    for _, name in ipairs({ "Tavern", "Well" }) do
        local place = nearest(name, middle)
        if place then return place end
    end
    return nil
end

function Game.countTable(kind)
    local total = 0
    for _, item in ipairs(Game.TABLE[kind]) do
        if World.item(item) then total = total + World.stock(item) end
    end
    return total
end

-- The item somebody in the village can make for the feast, best the one they already make. nil = nobody can.
function Game.maker(kind)
    local wanted, found = {}, nil
    for _, item in ipairs(Game.TABLE[kind]) do wanted[item] = true end
    local season = World.time().season
    for _, building in ipairs(World.buildings()) do
        if MAKERS[World.buildingName(building)] and World.workers(building) > 0 then
            for _, product in ipairs(World.products(building, season)) do
                if wanted[product.item] and product.inSeason and not World.isLocked(product) then
                    if (product.power[season + 1] or 0) > 0 then return product.item end
                    found = found or product.item
                end
            end
        end
    end
    return found
end

-- Takes portions out of both storages and returns how many were really taken.
function Game.serve(kind, portions)
    local village, taken = Core.first("BP_VillageManager_C"), 0
    for _, item in ipairs(Game.TABLE[kind]) do
        local before = taken < portions and World.item(item) and World.stock(item) or 0
        for _, field in ipairs({ "FoodStorageInventory", "ResourceStorageInventory" }) do
            local left = math.min(before, portions - taken)
            if left > 0 then
                Core.try(function() village[field]:RemoveItemFromInventory_ByName(FName(item), left, {}, {}) end, "serve " .. item)
                local now = World.stock(item)
                taken, before = taken + math.max(0, before - now), now
            end
        end
    end
    return taken
end

local claps = {} -- paths, never the animation itself: the game clears it from memory when nobody uses it
local function clap(sex)
    if claps[sex] ~= nil then return claps[sex] and asset(claps[sex]) end
    local best, seen = nil, {}
    Core.try(function()
        local rows, library = asset(EMOTES), StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
        for _, name in ipairs(rows:GetRowNames()) do
            local montage = library:LoadAsset_Blocking(rows:FindRow(name)[EMOTE[sex]])
            if Core.isValid(montage) then
                local called = Core.nameOf(montage)
                seen[#seen + 1] = name .. "=" .. called
                if not best or called:find("Clap", 1, true) or name:find("Clap", 1, true) then best = montage end
            end
        end
    end, "clapping")
    Core.log("EVENTS emotes for " .. sex .. ": " .. (#seen > 0 and table.concat(seen, ", ") or "none"))
    claps[sex] = best and Core.fullName(best):match("^%S+ (.+)$") or false
    return best
end

function Game.face(body, target)
    if not Core.isValid(body.npc) then return end
    Core.try(function()
        local here = World.place(body.npc)
        body.npc:K2_SetActorRotation({ Pitch = 0, Yaw = math.deg(math.atan(target.Y - here.Y, target.X - here.X)), Roll = 0 }, false)
    end, "face")
end

function Game.cheer(body)
    if not Core.isValid(body.npc) then return end
    Core.try(function()
        if Core.isValid(body.npc:GetCurrentMontage()) then return end
        local montage = clap(body.sex)
        if montage then body.npc:PlayAnimMontage(montage, 1.0, FName("None")) end
    end, "cheer")
end

function Game.stopCheering(body)
    if not Core.isValid(body.npc) then return end
    Core.try(function()
        local montage = body.npc:GetCurrentMontage()
        if Core.isValid(montage) then body.npc:StopAnimMontage(montage) end
    end, "stop cheering")
end

---------------------------------------------------------------- crops, firewood and medicine
Game.CROPS = { "Wheat", "Rye", "Oat", "Flax", "Cabbage", "Carrot", "Beetroot", "Onion", "Poppy", "Hop" } -- what comes from a field, names from a save
Game.MEDICINE = { "Potion_Cure", "Potion_HoT1", "Potion_Heal1" }

-- Is there a finished building of this kind?
function Game.has(name)
    for _, building in ipairs(World.buildings()) do
        if World.buildingName(building) == name and Sites.isFinished(building) then return true end
    end
    return false
end

-- Puts new pieces into the storage and returns how many arrived.
function Game.give(item, amount)
    return (Goods.giveToVillage(item, Goods.new(item, amount)))
end

-- Takes one portion of medicine. Returns its name, or nil when there is none.
function Game.takeMedicine()
    for _, item in ipairs(Game.MEDICINE) do
        if World.item(item) and World.stock(item) > 0 and World.takeFromStorage(item, 1) > 0 then return item end
    end
    return nil
end

-- How much warmth one piece of firewood gives, in the units of hardtimes_plan.lua, or nil.
function Game.firewoodValue()
    local value = Core.try(function() return StaticFindObject(ITEMS):FindRow("Firewood")[N.ST_ItemDetails.Stats][N.ST_ItemStats.Wood] end, "value of firewood")
    return value and value > 0 and value or nil
end

---------------------------------------------------------------- families
-- { id, name, isYou } of the mother and the father, as far as they are there. nil when it can't be read.
function Game.parents(npc)
    if not Core.isValid(npc) then return nil end
    return Core.try(function()
        local relations, list = npc.BP_RelationsComponent, {}
        for _, field in ipairs({ "Mother", "Father" }) do
            local parent, id = relations[field], relations[field .. "ID"]:ToString()
            if Core.isValid(parent) and id ~= "" then
                local isYou = Core.className(parent):find("BP_PlayerCharacter", 1, true) ~= nil
                list[#list + 1] = { id = id, name = isYou and "you" or parent.BP_CharacterStatsComponent.Name:ToString(), isYou = isYou }
            end
        end
        return list
    end)
end

-- Who somebody is married to: { id ("" for nobody), name, isYou }, or nil when it can't be read.
function Game.partner(npc)
    return Core.try(function()
        local relations = npc.BP_RelationsComponent
        local id, partner = relations.PartnerID:ToString(), relations.Partner
        if id == "None" then id = "" end
        if id == "" or not Core.isValid(partner) then return { id = id } end
        local isYou = Core.className(partner):find("BP_PlayerCharacter", 1, true) ~= nil
        return { id = id, name = isYou and "you" or partner.BP_CharacterStatsComponent.Name:ToString(), isYou = isYou }
    end)
end

return Game
