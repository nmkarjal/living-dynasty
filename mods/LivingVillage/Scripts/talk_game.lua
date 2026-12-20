-- Everything conversations need from the game: lines in the game's own chatter list, the villagers' own barks, who
-- stands or sits where. Nothing here touches mouths, voices or movement.
--
-- Proven in the test sessions of 2026-12-19: creating a line, switching it on again every 0.4 s, the bark hook, Task and ResourceState,
-- sitting animations. Only known from the dump: rain, tax, family IDs on the living villager, the workplace reference, stopping the timer.
local Core = require("core")
local World = require("world")
local Actors = require("actors")
local Ui = Core.enabled("ui") and require("ui") or nil -- then talks stand above the heads, otherwise in the chatter list

local Game = {}

local LINE = "/Game/Blueprints/UI/HUD/UI_ChatterText.UI_ChatterText_C"
local BARK = "/Game/Blueprints/UI/HUD/UI_HUD.UI_HUD_C:AddChatter"
local SHOWN, COLLAPSED = 3, 1 -- 3 is what the game's own visible lines have, they never catch the mouse
local MOST_HEARD = 10
local TALKING_TASK, TALKING_STATE = 22, 4
local FEMALE = 1

---------------------------------------------------------------- lines in the chatter list
-- The game's line checks the distance on its own timer and hides itself. We do that part, so its timer is stopped.
local function stopTimer(widget)
    Core.try(function() StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"):K2_ClearTimer(widget, "UpdateTextTranslucency") end)
end

function Game.add(npc, name, text)
    local speech = Ui and Ui.addSpeech(npc, text)
    if speech then return speech end
    local pawn, controller = World.player()
    local library = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
    local widget = library:Create(controller, StaticFindObject(LINE), controller)
    if Core.isValid(npc) then widget.NPCReference = npc end
    controller.UI_PlayerHUDReference.ChattersVerticalBox:AddChildToVerticalBox(widget)
    widget.txt_Chatter:SetText(FText(text))
    widget.txt_Name:SetText(FText(name))
    widget.PlayerReference = pawn
    stopTimer(widget)
    return widget
end

-- Has to be called again and again. Returns false when the line is gone.
local fights = 0
function Game.show(widget, opacity)
    if type(widget) == "table" then return Ui.showSpeech(widget, opacity) end
    if not Core.isValid(widget) then return false end
    return Core.try(function()
        if not Core.isValid(widget:GetParent()) then return false end
        if opacity <= 0 then
            widget:SetVisibility(COLLAPSED)
            return true
        end
        if widget:GetVisibility() == COLLAPSED then
            fights = fights + 1
            -- Normal for a new line. Many of them mean that the game keeps hiding ours.
            if fights % 200 == 0 then Core.log("TALK a hidden line was switched on " .. fights .. " times so far") end
        end
        for _, part in ipairs({ widget, widget.txt_Chatter, widget.txt_Name }) do part:SetVisibility(SHOWN) end
        widget:SetRenderOpacity(opacity)
        widget.txt_Chatter:SetOpacity(1.0)
        widget.txt_Name:SetOpacity(1.0)
        return true
    end) == true
end

function Game.remove(widget)
    if type(widget) == "table" then Ui.removeSpeech(widget); return end
    if Core.isValid(widget) then Core.try(function() widget:RemoveFromParent() end, "remove line") end
end

---------------------------------------------------------------- what villagers say on their own
local heard, isListening, isHooked = {}, false, false

-- Runs after the game added a line, on the game thread. It only takes a note, everything else happens in the next tick.
local function onBark(hud, npc, tableId, key, isQuest)
    if not isListening or #heard >= MOST_HEARD then return end
    local widgets = hud:get().Chatters
    heard[#heard + 1] = { npc = npc:get(), source = tableId:get():ToString(), key = key:get():ToString(), isQuest = isQuest:get() == true,
        text = widgets[#widgets].txt_Chatter:GetText():ToString() }
end

function Game.listen(on)
    isListening, heard = on, {}
    if not on or isHooked or not Core.isValid(StaticFindObject(BARK)) then return end
    isHooked = Core.try(function()
        RegisterHook(BARK, function(hud, npc, tableId, key, isQuest)
            local ok, problem = pcall(onBark, hud, npc, tableId, key, isQuest)
            if not ok and isListening then
                isListening = false
                Core.log("ERROR reading a bark: " .. tostring(problem) .. ". Barks are not answered any more.")
            end
        end)
        return true
    end, "listen to barks") == true
end

-- Everything that was said since the last call: { npc, source, key, isQuest, text }
function Game.heard()
    if #heard == 0 then return heard end
    local list = heard
    heard = {}
    return list
end

---------------------------------------------------------------- villagers
local taskKey, stateKey
local function isInSilentTalk(npc)
    taskKey, stateKey = taskKey or FName("Task"), stateKey or FName("ResourceState")
    local board = npc.Controller.Blackboard
    return board:GetValueAsEnum(taskKey) == TALKING_TASK and board:GetValueAsEnum(stateKey) == TALKING_STATE
end

local function isSitting(npc)
    local montage = npc.Mesh:GetAnimInstance():GetCurrentActiveMontage()
    return (Core.nameOf(montage) or ""):find("^AM_Sit") ~= nil
end

function Game.id(npc)
    return Core.isValid(npc) and Core.try(function() return npc.ID:ToString() end) or nil
end

-- What somebody near you is doing. isFree = awake, not talking to the player and not borrowed by another module.
function Game.look(npc)
    return { isTalking = Core.try(function() return isInSilentTalk(npc) end) == true, isSitting = Core.try(function() return isSitting(npc) end) == true,
        isFree = Actors.canTake(npc) }
end

-- The kind of workplace, or nil. npc.Building is the house in the evening, so that one is only the second choice.
function Game.workplace(npc)
    return Core.try(function()
        local place = npc.BP_RelationsComponent.WorkPlaceReference
        if not Core.isValid(place) then place = npc.Building end
        local kind = Core.isValid(place) and World.buildingName(place)
        return kind and not kind:find("^House") and kind or nil
    end)
end

local function idText(value)
    return Core.try(function() return value:ToString() end) or ""
end

-- Everything conversations are based on, see talk_plan.lua.
function Game.person(npc)
    return Core.try(function()
        local stats, relations = npc.BP_CharacterStatsComponent, npc.BP_RelationsComponent
        local house = relations.HouseReference
        return { npc = npc, id = npc.ID:ToString(), name = stats.Name:ToString(), female = stats.sex == FEMALE, age = stats.Age, mood = stats.CurrentMood,
            job = Game.workplace(npc), house = Core.isValid(house) and World.buildingId(house) or nil,
            partner = idText(relations.PartnerID), mother = idText(relations.MotherID), father = idText(relations.FatherID),
            lacks = { food = stats.NoFood == true, water = stats.NoWater == true, firewood = stats.NoWood == true } }
    end, "read a villager")
end

function Game.nameAndAge(npc)
    return Core.try(function() return { name = npc.BP_CharacterStatsComponent.Name:ToString(), age = npc.BP_CharacterStatsComponent.Age } end)
end

---------------------------------------------------------------- the world around them
function Game.isWet()
    return Core.try(function() return Core.first("BP_WeatherManager_C").Precipitation end) == true
end

-- What the village owes the king (likely, from the name and our saves), or nil.
function Game.tax()
    return Core.try(function() return Core.first("BP_VillageManager_C").CurrentTax end)
end

function Game.isFinished(building)
    return Core.try(function() return building.BuildingConstructed end) == true
end

return Game
