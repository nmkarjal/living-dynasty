-- The spouse as production manager, everything that touches the game: who they are, what they like, and handing over a gift.
--
-- Proven (saves): partner, affection, personality and "gift given" are kept for every villager. Proven in the game: counting what you
-- carry, and taking items out of a storage. Likely: the gift tables, and taking something out of your own bag.
local Core = require("core")
local World = require("world")
local Goods = require("goods")

local Game = {}

local TABLES = { [false] = "/Game/Blueprints/Dialogues/DT_Gifts_Male.DT_Gifts_Male", [true] = "/Game/Blueprints/Dialogues/DT_Gifts.DT_Gifts" }
local RESPONSES, POINTS = "Responses_13_086D631444BF6C59DE545691EDD531C3", "AffectionPoints_5_49EB2D8545DE22EC0C5182A57D572B9D"
local FEMALE = 1

-- { npc, id, name, affection, personality, isWoman }, or nil without a living spouse in the village.
function Game.spouse()
    local pawn = World.player()
    local partner = pawn and Core.try(function() return pawn.BP_RelationsComponent.Partner end)
    if not Core.isValid(partner) or not Core.className(partner):find("BP_NPC", 1, true) then return nil end
    return Core.try(function()
        local stats, relations = partner.BP_CharacterStatsComponent, partner.BP_RelationsComponent
        if stats.Dead == true then return nil end
        return { npc = partner, id = partner.ID:ToString(), name = stats.Name:ToString(), affection = relations.Affection, personality = stats.Personality,
            isWoman = stats.sex == FEMALE, hasGift = relations.GiftGiven == true }
    end, "read your spouse")
end

-- Every gift with the points it gives for this personality: { { item, points } }. Straight from the game's own table.
function Game.gifts(spouse)
    local list, path = {}, TABLES[spouse.isWoman]
    Core.try(function()
        local rows = StaticFindObject(path)
        if not Core.isValid(rows) then
            LoadAsset(path:match("^[^.]+"))
            rows = StaticFindObject(path)
        end
        rows:ForEachRow(function(name, row)
            row[RESPONSES]:ForEach(function(personality, answer)
                if personality:get() == spouse.personality and World.item(name) then list[#list + 1] = { item = name, points = answer:get()[POINTS] } end
            end)
        end)
    end, "gift table")
    local parts = {}
    for _, gift in ipairs(list) do parts[#parts + 1] = string.format("%s %.0f", gift.item, gift.points) end
    Core.log(string.format("SPOUSE %s, personality %s, affection %.0f, likes: %s", spouse.name, tostring(spouse.personality), spouse.affection,
        #parts > 0 and table.concat(parts, ", ") or "nothing could be read"))
    return list
end

function Game.carried(item)
    return Core.try(function() return Goods.count(World.player().InventoryComponent, item) end, "count " .. item) or 0
end

-- Takes one out of your bag. Returns true when it is really gone.
function Game.handOver(item)
    return Core.try(function() return Goods.take(World.player().InventoryComponent, item, 1) end, "hand over " .. item) == 1
end

function Game.isTalking(npc)
    return Core.try(function()
        local out = {}
        npc:GetIsInDialogue_BPI(out)
        return out.IsInDialogue
    end) == true
end

---------------------------------------------------------------- the dialogue window (E)
local PICK = "/Game/Blueprints/UI/Dialogue/UI_Dialogue.UI_Dialogue_C:PlayPlayerReply"
local REPLY = "/Game/Blueprints/UI/Dialogue/UI_Reply.UI_Reply_C"
-- The mouse uses the first one, keys and controller the second.
local CLICKS = { REPLY .. ":BndEvt__Button_52_K2Node_ComponentBoundEvent_39_OnButtonClickedEvent__DelegateSignature", REPLY .. ":SimulateClick" }
local isHooked, window, isPicked = false, nil, false
local oursName, isClicked = nil, false -- the choice we added

-- The game's window calls this function when you pick a choice. The hook runs after it, on the game thread, and only takes a note.
function Game.listen()
    if isHooked or not Core.isValid(StaticFindObject(PICK)) or not Core.isValid(StaticFindObject(CLICKS[1])) then return end
    isHooked = true -- also when it fails: listening twice would count every click twice
    Core.try(function()
        RegisterHook(PICK, function(dialogue)
            local ok, object = pcall(function() return dialogue:get() end)
            if ok then window, isPicked = object, true end
        end)
        for _, path in ipairs(CLICKS) do
            RegisterHook(path, function(reply)
                local ok, name = pcall(function() return Core.nameOf(reply:get()) end)
                if ok and name and name == oursName then isClicked = true end
            end)
        end
        Core.log("SPOUSE listening to the dialogue window")
    end, "listen to the dialogue")
end

-- The choice you made since the last call: { id, text }, or nil.
function Game.picked()
    if not isPicked then return nil end
    isPicked = false
    if not Core.isValid(window) then return nil end
    return Core.try(function()
        local node = window.CurrentPlayerNode
        return { id = node.ID, text = node.Text:ToString() }
    end, "read your choice")
end

-- The texts of the choices on the screen, or an empty list while there are none.
function Game.onScreen()
    local list = {}
    if not Core.isValid(window) then return list end
    Core.try(function()
        local box = window.PlayerResponseVerticalBox
        for index = 0, box:GetChildrenCount() - 1 do
            local reply = box:GetChildAt(index)
            if Core.isValid(reply) then list[#list + 1] = reply.TextBlock:GetText():ToString() end
        end
    end, "choices on the screen")
    return list
end

-- Adds one more choice right above the last one ("Actually, never mind..."). Returns true when it stands there.
-- It gets a copy of that last choice's data, so for the game it means the same: go back to the first menu. That way mouse, number keys
-- and controller work like for every other choice. The text inside the copy must never be changed: both share it (UE4SS source).
function Game.addChoice(text)
    return Core.try(function()
        local _, controller = World.player()
        local box = window.PlayerResponseVerticalBox
        local last = box:GetChildAt(box:GetChildrenCount() - 1)
        if not Core.isValid(last) or Core.className(last) ~= "UI_Reply_C" then return false end
        local reply = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary"):Create(controller, StaticFindObject(REPLY), controller)
        if not Core.isValid(reply) then return false end

        reply.ReplyNode = last.ReplyNode
        reply.OwnerWidget = window
        reply.NumberOfDialogueOption = last.NumberOfDialogueOption
        local number, nextOption = last.Number:GetText():ToString(), last.NumberOfDialogueOption + 1
        box:RemoveChild(last)
        box:AddChildToVerticalBox(reply)
        box:AddChildToVerticalBox(last)
        reply.TextBlock:SetText(FText(text))
        reply.Number:SetText(FText(number))
        last.NumberOfDialogueOption = nextOption
        local nextNumber = string.format("%.0f", (tonumber(number:match("%d+")) or 0) + 1)
        last.Number:SetText(FText((number:gsub("%d+", nextNumber))))
        oursName, isClicked = Core.nameOf(reply), false
        Core.try(function() window:HighlightSelectedReply() end)
        Core.log(string.format("SPOUSE added the choice: %s, number %s (%s), node %s, the last one is %s now", reply.TextBlock:GetText():ToString(), number,
            tostring(reply.NumberOfDialogueOption), tostring(reply.ReplyNode.ID), last.Number:GetText():ToString()))
        return true
    end, "add a choice") == true
end

-- Was our choice clicked since the last call?
function Game.clicked()
    local was = isClicked
    isClicked = false
    return was
end

-- Puts a text where the villager's answer stands. Call it again and again, because the game writes its own answer a moment later.
-- Returns false when the window is gone.
function Game.answer(text)
    if not Core.isValid(window) then return false end
    return Core.try(function()
        if window.NPCText:GetText():ToString() ~= text then window.NPCText:SetText(FText(text)) end
        return true
    end, "answer in the dialogue") == true
end

-- What you can choose in the open dialogue window, with the game's numbers: "12: How are you?"
function Game.choices()
    local list = {}
    for _, reply in ipairs(Core.all("UI_Reply_C")) do
        local text = Core.try(function() return string.format("%s: %s", tostring(reply.ReplyNode.ID), reply.TextBlock:GetText():ToString()) end)
        if text then list[#list + 1] = text end
    end
    table.sort(list)
    return list
end

return Game
