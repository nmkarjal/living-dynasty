-- Everyone who lives in the village, read a few at a time and shared by all modules that care about single villagers.
-- A village of 200 takes 8 seconds to get through, so no tick ever has much to do.
local Core = require("core")
local World = require("world")
local N = require("names")

local People = { round = 0 } -- round counts how often everybody was read since the village was loaded

local PER_TICK = 5
local TICKS_BETWEEN_ROUNDS = 150 -- 30 seconds

local known, queue, position, rest, seen = {}, nil, 1, 0, {}
local complained = false

local function readHouse(relations)
    local house = relations.HouseReference
    if not Core.isValid(house) then return nil end
    return { food = house.FoodBuffer, water = house.WaterBuffer, firewood = house.WoodBuffer }
end

-- job is the kind of workplace ("Woodshed"), or nil. lacks is what the game itself says this person has nothing of.
local function read(npc)
    local stats, relations = npc.BP_CharacterStatsComponent, npc.BP_RelationsComponent
    local id = npc.ID:ToString()
    local person = { npc = npc, stats = stats, id = id, name = known[id] and known[id].name or stats.Name:ToString(),
        mood = stats.CurrentMood, age = stats.Age, house = readHouse(relations),
        lacks = { food = stats.NoFood, water = stats.NoWater, firewood = stats.NoWood } }
    local workplace = World.workplace(npc)
    if workplace then
        local level = {}
        stats:GetSkillLevel(npc.ProfessionData[N.ST_Profession.Skill], level)
        person.job, person.level = World.buildingName(workplace), level.Level or 1
    end
    return person
end

-- A village was loaded, so every villager is a new object.
function People.forget()
    known, queue, position, rest, seen = {}, nil, 1, 0, {}
    People.round, complained = 0, false
end

-- Reads the next few people and hands each of them to fn(person).
function People.step(fn)
    if not queue then
        rest = rest - 1
        if rest > 0 then return end
        queue, position, seen = World.villagers(), 1, {}
    end
    for _ = 1, PER_TICK do
        local npc = queue[position]
        if not npc then break end
        position = position + 1
        if Core.isValid(npc) then
            local ok, person = pcall(read, npc)
            if ok then
                known[person.id], seen[person.id] = person, true
                fn(person)
            elseif not complained then
                complained = true
                Core.log("ERROR reading a villager: " .. tostring(person))
            end
        end
    end
    if position <= #queue then return end

    for id in pairs(known) do
        if not seen[id] then known[id] = nil end
    end
    queue, rest = nil, TICKS_BETWEEN_ROUNDS
    People.round = People.round + 1
end

-- Everybody as they were at their last reading: { [id] = person }
function People.all()
    return known
end

return People
