-- Homes, everything that touches the game: what hangs where, what a piece costs, who lives in a house, and changing a piece.
--
-- The player's hammer ends in three calls, all found in the dump: UpdateDecoration on a wall (place number, yes, name of the piece),
-- UpdateVariation on a bed, fireplace or chest (yes, number), and UpdateNumberOfDecorations on the building, which the game counts for
-- the mood. None of them takes material or returns any. From Lua none was tried yet, so every change is read back.
local Core = require("core")
local World = require("world")
local Sites = require("sites")
local Plan = require("furnishing_plan")
local N = require("names")

local Game = {}

-- Long names of the game's fields.
local ROW = { scheme = "TechnologySchemeID_82_9CB1E476446F5B565B4693A22BEF06D3", name = "Name_2_9176F3044DCF96898285B1B969D47957",
    resources = "Resources_19_88356C944C31F9983BCB97B3918A68C5", locked = "IsLockedByTechnology_69_B1B027B14A6D918DD767078D8D37CBC4" }
local SLOT = { pieces = "Furniture_44_68CCAC5A4845EEDC3734F78BEE91B19D", side = "Type_30_47109DC542A70D909EFEC4AA4F12CA67" }
local LIST = "ListOfFurniture_6_AF22061943970304796A188B8DCBC497"
local TABLE = "/Game/Blueprints/DataTables/DT_ListOfFurniture.DT_ListOfFurniture"
local KINDS = { BP_FurnitureBed_SingleBed_C = "bed", BP_FurnitureBed_DoubleBed_C = "bed", BP_FurnitureWorkbench_Fireplace_C = "fireplace", BP_FurnitureContainer_SimpleChest_C = "chest" }
local LIGHTS = { Candlestick = true, HangingLantern = true }
local VARIANTS = 2 -- nicer versions of every bed, fireplace and chest, besides the simple one

Game.SWAPS = VARIANTS

---------------------------------------------------------------- pieces and what they cost
local rows, locks = {}, {}

-- Some rows have an empty line with a count of 0, so only real material counts.
local function costOf(array)
    local cost = {}
    Core.list(array, function(entry)
        local item, count = entry[N.ST_ItemResource.Item].RowName:ToString(), entry[N.ST_ItemResource.Count]
        if item ~= "None" and count > 0 then cost[#cost + 1] = { item = item, count = count } end
        return true
    end)
    return cost
end

-- { cost, scheme, needsUnlock, title }, or nil when the game has no such piece.
function Game.piece(name)
    if rows[name] == nil then
        rows[name] = Core.try(function()
            local row = StaticFindObject(TABLE):FindRow(name)
            return { cost = costOf(row[ROW.resources]), scheme = row[ROW.scheme]:ToString(), needsUnlock = row[ROW.locked] == true, title = row[ROW.name]:ToString() }
        end) or false
    end
    return rows[name] or nil
end

-- The same rule as for recipes: what is not on the game's list was never locked, and a list that can't be read counts as locked.
function Game.isLocked(name)
    local piece = Game.piece(name)
    if not piece then return true end
    if not piece.needsUnlock then return false end
    if locks[name] == nil then
        locks[name] = Core.try(function()
            local list = Core.first("BP_VillageManager_C").Technology_Furnitures_Locked
            if list:Contains(FName(piece.scheme)) then return list:Find(FName(piece.scheme)):get() == true end
            return false
        end, "list of furniture to learn") ~= false
    end
    return locks[name]
end

-- You may have learned something new since yesterday.
function Game.forgetLocks()
    locks = {}
end

-- What the second and third version of a bed, fireplace or chest cost. The game only shows the price on the piece itself, so every one
-- we see is remembered: "SimpleBed/2" = "4 Log, 4 Leather, ...".
local learned = Core.store("furnishing_costs")

function Game.learn(item)
    local key = item.row .. "/" .. item.now
    if learned[key] then return end
    local cost = Core.try(function() return costOf(item.actor.FurnitureData[ROW.resources]) end) or {}
    if #cost == 0 then return end
    learned[key] = Plan.costText(cost)
    Core.save("furnishing_costs")
    Core.log("FURNISH learned: " .. key .. " costs " .. learned[key])
end

-- Guess: the names of these rows, and that they come in the order of a website that reads the game files. Only used for the trial.
local GUESSED = { SimpleBed = { "SturdyBed", "ComfortableBed" }, DoubleSimpleBed = { "DoubleSturdyBed", "DoubleComfortableBed" }, SimpleFireplace = { "RobustFireplace", "BoxedFireplace" },
    SimpleChest = { "HeavyChest", "ReinforcedChest" } }

-- Returns the cost or nil, and true when it is only a guess.
function Game.variantCost(row, variant)
    local text = learned[row .. "/" .. variant]
    if text then return Plan.readCost(text), false end
    local piece = GUESSED[row] and Game.piece(GUESSED[row][variant] or "")
    return piece and #piece.cost > 0 and piece.cost or nil, true
end

---------------------------------------------------------------- walls
local places, outsideMarks, shown = {}, {}, {} -- places: by kind of wall

-- Which places a kind of wall has for us. The same for all walls of a kind, so it is read once.
local function placesOf(wall, class)
    if places[class] then return places[class] end
    local list = {}
    Core.list(wall.DecorationSlots, function(slot)
        local names = Core.list(slot[SLOT.pieces], function(handle) return handle.RowName:ToString() end)
        local side, pieces = Plan.side(names)
        local place = { index = #list, side = side, pieces = pieces, mark = slot[SLOT.side] }
        list[#list + 1] = place
        if side == "outside" and place.mark then outsideMarks[place.mark] = true end
        local line = string.format("%s (mark %s): %s", side or "unclear", tostring(place.mark), #names > 0 and table.concat(names, ", ") or "no list")
        if not shown[line] then
            shown[line] = true
            Core.log(string.format("FURNISH place %d of %s is %s", place.index, class, line))
        end
        return true
    end)
    if #list == 0 then Core.log("FURNISH " .. class .. " has no places for decorations") end
    places[class] = list
    return list
end

-- Our own check says inside, and the game must not mark it the same way as a place for ivy.
local function isInside(place)
    return place.side == "inside" and place.mark ~= nil and not outsideMarks[place.mark]
end

local function shortClass(actor)
    return (Core.className(actor):gsub("^BP_BuildModule_", ""):gsub("_C$", ""))
end

local function namesOn(wall)
    return Core.list(wall.DecorationData, function(name) return name:ToString() end)
end

local function readWall(home, wall, number)
    if not Core.isValid(wall) or wall.Constructed ~= true then return end
    local class, now = shortClass(wall), namesOn(wall)
    for _, place in ipairs(placesOf(wall, class)) do
        local piece = now[place.index + 1]
        if piece then
            if piece ~= Plan.EMPTY and piece ~= "None" then home.pieces = home.pieces + 1 end
            if LIGHTS[piece] then home.lights = home.lights + 1 end
            if place.side == "inside" or place.side == "door" then
                local kind = place.side == "door" and "door" or Plan.kindOf(place.pieces[1])
                home.walls[#home.walls + 1] = { key = string.format("m%ds%d", number, place.index), kind = kind, now = piece, allowed = place.pieces, actor = wall, class = class,
                    index = place.index, place = place }
            end
        end
    end
end

---------------------------------------------------------------- beds, fireplaces, chests
local function isFree(actor, kind)
    if actor.BlockCustomisation == true then return false end
    if kind ~= "bed" then return true end
    -- A cradle, or somebody sleeps in it.
    if actor.ChangedForInfant == true or actor.IsInfant == true then return false end
    for _, taken in pairs(Core.list(actor.InteractSlots_Occupied)) do
        if taken == true then return false end
    end
    return true
end

local function readFurniture(home, building)
    Core.list(building.ListOfFurniture, function(category)
        Core.list(category[LIST], function(actor)
            local kind = Core.isValid(actor) and KINDS[Core.className(actor)]
            local at = kind and World.place(actor)
            if at then
                local item = { key = string.format("%s%.0f_%.0f", kind, at.X / 10, at.Y / 10), kind = kind, now = actor.Variant, allowed = {}, actor = actor, class = kind,
                    row = actor.Furniture.RowName:ToString() }
                if isFree(actor, kind) then
                    for variant = 1, VARIANTS do item.allowed[variant] = variant end
                end
                Game.learn(item)
                home.furniture[#home.furniture + 1] = item
            end
            return true
        end)
        return true
    end)
end

-- Everything in a house that matters to us: { walls, furniture, pieces (everything on walls, floor and roof), lights }
function Game.home(building)
    local home = { walls = {}, furniture = {}, pieces = 0, lights = 0 }
    readWall(home, building.BuildingBaseModule, 0)
    for number, wall in pairs(Core.list(building.BuildingModules)) do readWall(home, wall, number) end
    local safe = {}
    for _, entry in ipairs(home.walls) do
        if entry.kind == "door" or isInside(entry.place) then safe[#safe + 1] = entry end
    end
    home.unsafe, home.walls = #home.walls - #safe, safe
    readFurniture(home, building)
    return home
end

---------------------------------------------------------------- changing something
Game.WALL_WAYS, Game.SWAP_WAYS = { "wall", "event", "player" }, { "piece", "player" }

local function same(a, b, except)
    for index = 1, math.max(#a, #b) do
        if index ~= except and a[index] ~= b[index] then return false end
    end
    return true
end

-- Puts a piece on a wall, "Empty" takes it down. Returns true when exactly this place changed.
function Game.hang(entry, piece, way)
    if not Core.isValid(entry.actor) then return false end
    local before, name = namesOn(entry.actor), FName(piece)
    Core.try(function()
        if way == "wall" then entry.actor:UpdateDecoration(entry.index, true, name)
        elseif way == "event" then entry.actor:BPI_UpdateModuleDecoration(entry.index, true, name)
        else World.player():UpdateDecorationServer(entry.actor, entry.index, true, name) end
    end, "hang " .. piece)
    local after = namesOn(entry.actor)
    local ok = after[entry.index + 1] == piece and same(before, after, entry.index + 1)
    if ok then entry.now = piece end
    return ok
end

-- Changes a bed, fireplace or chest to another version. Returns true when it did.
function Game.swap(item, variant, way)
    if not Core.isValid(item.actor) then return false end
    Core.try(function()
        if way == "piece" then item.actor:UpdateVariation(true, variant)
        else World.player():UpdateFurnitureDecorationVariationServer(item.actor, true, variant) end
    end, "swap " .. item.row)
    if item.actor.Variant ~= variant then return false end
    item.now = variant
    Game.learn(item)
    return true
end

function Game.change(entry, piece, ways)
    if type(piece) == "number" then return Game.swap(entry, piece, ways.swap) end
    return Game.hang(entry, piece, ways.wall)
end

-- Lets the game count again what hangs in a house. It raises the mood of the people there by itself. Returns the number.
function Game.count(building)
    Core.try(function() building:UpdateNumberOfDecorations() end, "count pieces")
    return Core.try(function() return building.CurrentNumberOfDecorations end) or -1
end

-- For the test: is the piece really there, and is it on the inner side of the wall? Returns two answers, the second can be nil.
function Game.hangsInside(building, entry, piece)
    local there
    for _, child in pairs(Core.list(entry.actor.ChildComponents)) do
        if Core.isValid(child) and Core.className(child):find(piece, 1, true) then there = World.place(child) end
    end
    if not there then return false, nil end
    local middle, count = { X = 0, Y = 0 }, 0
    for _, wall in pairs(Core.list(building.BuildingModules)) do
        local at = Core.isValid(wall) and Sites.middle(wall)
        if at then middle.X, middle.Y, count = middle.X + at.X, middle.Y + at.Y, count + 1 end
    end
    middle.X, middle.Y = middle.X / math.max(1, count), middle.Y / math.max(1, count)
    local wall = Sites.middle(entry.actor)
    local function away(point) return (point.X - middle.X) ^ 2 + (point.Y - middle.Y) ^ 2 end
    return true, away(there) < away(wall)
end

---------------------------------------------------------------- people and houses
local function isPlayer(actor)
    return Core.isValid(actor) and Core.className(actor):find("BP_PlayerCharacter", 1, true) ~= nil
end

-- { id, name, age, lacks, house (the building, or nil), houseId, isYours }
function Game.person(npc)
    local stats, relations = npc.BP_CharacterStatsComponent, npc.BP_RelationsComponent
    local house = relations.HouseReference
    if not Core.isValid(house) then house = nil end
    return { id = npc.ID:ToString(), name = stats.Name:ToString(), age = stats.Age, lacks = stats.NoFood == true or stats.NoWater == true or stats.NoWood == true,
        house = house, houseId = house and World.buildingId(house),
        isYours = isPlayer(relations.Partner) or isPlayer(relations.Mother) or isPlayer(relations.Father) or relations.PartnerID:ToString():find("^Player") ~= nil }
end

-- The houses of players, by ID. nil when nobody can say, then no house is touched.
function Game.yourHouses()
    return Core.try(function()
        local houses, count = {}, 0
        for _, player in ipairs(Core.all("BP_PlayerCharacter_C")) do
            local relations = player.BP_RelationsComponent
            local id = relations.HouseID:ToString()
            if id ~= "" then houses[id] = true end
            if Core.isValid(relations.HouseReference) then houses[World.buildingId(relations.HouseReference)] = true end
            count = count + 1
        end
        return count > 0 and houses or nil
    end, "your house")
end

function Game.isHouse(building)
    return World.buildingName(building):find("^House") ~= nil and Sites.isFinished(building)
end

return Game
