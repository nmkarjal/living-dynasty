-- What you see of a question: an entry below your quests ("Radslawa needs your opinion"), and a page that says what it is about.
-- The entry is a second copy of the game's own quest list, so it looks like a real quest. The quests themselves are not touched.
local Core = require("core")
local World = require("world")
local Lines = require("talk_game")

local Game = {}

local TRACKER = "/Game/Blueprints/UI/HUD/UI_QuestTracker.UI_QuestTracker_C"
local GOAL = "/Game/Blueprints/UI/HUD/UI_QuestTracker_GoalSlot_GetActorToLocation.UI_QuestTracker_GoalSlot_GetActorToLocation_C"
local LIBRARY = "/Script/UMG.Default__WidgetBlueprintLibrary"
local SHOWN, HIDDEN = 4, 1 -- visible but not clickable, takes no room
local MOST_TRIES = 5

local entry, goal, tries = nil, nil, 0
local lines = {}

---------------------------------------------------------------- the entry below the quests
local function create(path)
    local _, controller = World.player()
    local class = StaticFindObject(path)
    if not Core.isValid(class) then Core.log("CLEAR not found: " .. path); return nil end
    local widget = StaticFindObject(LIBRARY):Create(controller, class, controller)
    return Core.isValid(widget) and widget or nil
end

local function setText(block, text)
    if Core.isValid(block) and block:GetText():ToString() ~= text then block:SetText(FText(text)) end
end

local function write(title, hint)
    setText(entry.txt_QuestName, Core.isValid(goal) and title or title .. " (F7)")
    if Core.isValid(goal) then setText(goal.txt_GoalText, hint) end
end

local function add()
    tries = tries + 1
    Core.try(function()
        local tracker = Core.first("PC_Player_C").UI_PlayerHUDReference.UI_QuestTracker
        local list = tracker.QuestVerticalBox:GetParent()
        entry = create(TRACKER)
        if not entry then return end
        entry.ChapterVerticalBox:SetVisibility(HIDDEN)
        entry.QuestVerticalBox:SetVisibility(SHOWN)
        Core.try(function()
            goal = create(GOAL)
            if goal then entry.ActiveGoalsBox:AddChild(goal) end
        end, "second line of the entry")
        list:AddChild(entry)
        entry:SetVisibility(SHOWN)
        Core.log(string.format("CLEAR added the entry below the quests, second line: %s, list: %s", tostring(Core.isValid(goal)), tostring(Core.className(list))))
    end, "entry below the quests")
end

-- Call it about once a second as long as the question is open. The game may build its list again, then the entry is added again.
function Game.showEntry(title, hint)
    local isThere = Core.isValid(entry) and Core.try(function() return Core.isValid(entry:GetParent()) end) == true
    if not isThere then
        if tries >= MOST_TRIES then return end
        entry, goal = nil, nil
        add()
    end
    if Core.isValid(entry) then Core.try(function() write(title, hint) end, "text of the entry") end
end

function Game.hideEntry()
    if Core.isValid(entry) then Core.try(function() entry:RemoveFromParent() end, "remove the entry") end
    entry, goal, tries = nil, nil, 0
end

---------------------------------------------------------------- the page, made of lines like the needs page
function Game.closePage()
    for _, line in ipairs(lines) do Lines.remove(line) end
    lines = {}
end

-- page: list of { name, text }
function Game.openPage(page)
    Game.closePage()
    local npc = World.villagers()[1] -- the game's line wants a villager to belong to, any will do
    for _, text in ipairs(page) do
        local line = Core.try(function() return Lines.add(npc, text.name, text.text) end, "page")
        if line then
            lines[#lines + 1] = line
            Lines.show(line, 1)
        end
    end
    Core.log(string.format("CLEAR page open, %d of %d lines", #lines, #page))
    return #lines > 0
end

function Game.keepPage()
    for _, line in ipairs(lines) do Lines.show(line, 1) end
end

-- A village was loaded, so the old ones are gone.
function Game.forget()
    entry, goal, tries, lines = nil, nil, 0, {}
end

return Game
