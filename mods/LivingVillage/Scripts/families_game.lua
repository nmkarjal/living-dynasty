-- Game access for families: reading a mother and her family, starting a pregnancy, and a birth as the last resort.
--
-- Proven: a save where the player's wife had just become pregnant has IsPregnant = true, TimeBirth = 3 and nothing else changed.
-- Not proven: whether the game counts down a pregnancy of somebody who already has a child. families.lua watches that.
local Core = require("core")
local World = require("world")

local Game = {}

local FEMALE = 1 -- checked in our saves: 1 for every villager with an F in the ID
local SEASONS = 3 -- every pregnancy in the game starts with this
local PLAYER_VILLAGE = 0
local NO_TURN = { X = 0, Y = 0, Z = 0, W = 1 }

local function idOf(character)
    return Core.try(function() return character.ID:ToString() end)
end

local function ageOf(character)
    return Core.try(function() return character.BP_CharacterStatsComponent.Age end)
end

local function youngestOf(relations)
    local youngest
    for _, child in pairs(Core.list(relations.Children)) do
        local age = Core.isValid(child) and ageOf(child)
        if age and (not youngest or age < youngest) then youngest = age end
    end
    return youngest
end

local function hasRoom(house)
    local out = {}
    house:CheckIsMaxPeople(out)
    return out.IsFull == false
end

local function isInfantAtHome(npc)
    return Core.try(function() return npc.HasInfant end) == true
end

-- The family of a villager, or nil when this is not a woman with a partner.
function Game.family(npc)
    local stats, relations = npc.BP_CharacterStatsComponent, npc.BP_RelationsComponent
    local father = relations.Partner
    if stats.sex ~= FEMALE or stats.Dead or not Core.isValid(father) then return nil end
    local house, theirs = relations.HouseReference, father.BP_RelationsComponent.HouseReference
    local home = Core.isValid(house)
    local isYou = Core.className(father):find("BP_PlayerCharacter", 1, true) ~= nil
    return {
        npc = npc, id = idOf(npc), name = stats.Name:ToString(), motherAge = stats.Age,
        father = father, fatherAge = ageOf(father), isYou = isYou,
        fatherAlive = father.BP_CharacterStatsComponent.Dead ~= true,
        fatherName = isYou and "you" or father.BP_CharacterStatsComponent.Name:ToString(),
        children = #relations.ChildrenID, youngest = youngestOf(relations),
        hasInfant = isInfantAtHome(npc) or isInfantAtHome(father),
        pregnant = relations.IsPregnant, timeToBirth = relations.TimeToBirth,
        together = home and Core.isValid(theirs) and idOf(house) == idOf(theirs),
        hasRoom = home and hasRoom(house),
    }
end

-- The OnRep functions are what the game runs after such a change, among other things for how she looks.
local function setPregnancy(npc, pregnant, seasons)
    local relations = npc.BP_RelationsComponent
    relations.TimeToBirth = seasons
    relations.IsPregnant = pregnant
    Core.try(function()
        relations:OnRep_TimeToBirth()
        relations:OnRep_IsPregnant()
    end, "pregnancy looks")
    return relations.IsPregnant == pregnant and relations.TimeToBirth == seasons
end

function Game.startPregnancy(npc)
    return setPregnancy(npc, true, SEASONS)
end

function Game.endPregnancy(npc)
    return setPregnancy(npc, false, SEASONS)
end

function Game.setTimeToBirth(npc, seasons)
    return setPregnancy(npc, true, seasons)
end

-- The game's own function, with its own naming, sex, looks and family ties. Only used when the game forgets a birth.
-- Returns true when there is a child and the mother knows about it.
function Game.birth(npc)
    local relations, success, born = npc.BP_RelationsComponent, {}, {}
    local before, place = #relations.ChildrenID, World.place(npc)
    Core.first("BP_NPC_Manager_C"):SpawnChild(PLAYER_VILLAGE,
        { Rotation = NO_TURN, Translation = { X = place.X + 60, Y = place.Y, Z = place.Z }, Scale3D = { X = 1, Y = 1, Z = 1 } },
        npc.ID:ToString(), false, true, success, born)
    local child = born.Child
    if not Core.isValid(child) then return false end
    local id = idOf(child)
    if #relations.ChildrenID == before then
        Core.log("the game did not tell the parents about " .. tostring(id) .. ", so I do")
        relations:AddChild(child, id)
        relations.Partner.BP_RelationsComponent:AddChild(child, id)
    end
    if not npc.HasInfant then npc:AI_SetHasInfant(true) end
    setPregnancy(npc, false, SEASONS)
    Core.log(string.format("born: %s, age=%s, house=%s, mother has %d children, infant=%s", tostring(id), tostring(ageOf(child)),
        tostring(Core.try(function() return child.BP_RelationsComponent.HouseID:ToString() end)), #relations.ChildrenID, tostring(npc.HasInfant)))
    return #relations.ChildrenID > before
end

return Game
