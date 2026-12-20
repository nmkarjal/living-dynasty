-- Everything the player sees of Living Village, in one place:
--   news      short lines below the quests, instead of the big message at the top of the screen
--   entry     "Radslawa needs your opinion" below the quests, as long as a question is open
--   window    a question with buttons, or the page of F3. Opens only when the player asks for it
--   speech    what villagers say, above their heads
-- Other modules only hand over what there is to tell, never how it looks.
--
-- Proven in the game: an entry added below the quests, WidgetBlueprintLibrary:Create, hearing the click on a button made from Lua (spouse_game.lua),
-- adding a part to a villager (actors.lua). Everything else is from the dump, the UE4SS source or public mods, see docs/design/hud.md.
-- Every part writes one line "UI TEST ..." the first time it works or fails, so one session shows what is true.
local Core = require("core")
local World = require("world")

local Ui = { name = "Window and messages" }

local TRACKER = "/Game/Blueprints/UI/HUD/UI_QuestTracker.UI_QuestTracker_C"
local SPEECH = "/Game/Blueprints/UI/HUD/UI_ChatterText.UI_ChatterText_C"
local CARRIER = "/Game/Blueprints/UI/UI_Tooltip.UI_Tooltip_C" -- the only widget of the game without any code in it, so an empty sheet for our window
local BUTTON = "/Game/Blueprints/UI/MainMenu/UI_MenuButton.UI_MenuButton_C"
local CLICK = "/Game/Blueprints/UI/MainMenu/UI_MenuButton.UI_MenuButton_C:BndEvt__UI_MenuButton_Button_K2Node_ComponentBoundEvent_2_OnButtonClickedEvent__DelegateSignature"
local LIBRARY = "/Script/UMG.Default__WidgetBlueprintLibrary"
local SYSTEM = "/Script/Engine.Default__KismetSystemLibrary"

local VISIBLE, COLLAPSED, NO_MOUSE, CHILDREN_ONLY = 0, 1, 3, 4 -- ESlateVisibility
local SECOND = 5 -- ticks
local MOST_NEWS, MOST_WAITING, MOST_KEPT, MOST_LATELY = 2, 4, 12, 5
local REPEAT = 600 * SECOND -- the same text again only after ten minutes
local NEWS_WIDTH, SPEECH_WIDTH = 42, 34 -- letters per line
local MOST_TRIES = 5
local WINDOW_WIDTH, WINDOW_LAYER, WINDOW_TIME = 760, 60, 120 * SECOND
local ABOVE_HEAD, FULL, GONE = 110, 8, 14 -- centimetres above the middle of the body, metres
local NO_TURN, FULL_SIZE = { X = 0, Y = 0, Z = 0, W = 1 }, { X = 1, Y = 1, Z = 1 }

-- What a message is worth, until the modules say it themselves (third value of Core.say). The first hit counts.
-- urgent = before all others and longer, list = only on the page of F3, everything else is news.
local KINDS = {
    { "urgent", { "^Event test", "^Homes test", "^Hard times test", "walks up to you", "on fire", "^Smoke ", "leaves the village", " died", "^There is no ", "giving up", "^Less than a day" } },
    { "list", { "^The builders take care", "^The builders repair", "Storage is ", "would like to cook", "nobody makes them", "nobody can make", "come to your market", "^Your woodcutters stay" } },
}

local clock, reported = 0, {}
local oldSay, isAnswering = nil, false
local news, waiting, kept = {}, {}, {} -- on the screen, next, and everything lately, newest first
local questions, sections = {}, {}
local entry, entryTries = nil, 0
local window, isHooked, clicked = nil, false, nil
local speeches, lifted, isLifting = {}, {}, false

---------------------------------------------------------------- small helpers
local function report(step, ok, detail)
    if reported[step] then return end
    reported[step] = ok and "works" or "failed"
    Core.log(string.format("UI TEST %s: %s, %s", step, ok and "OK" or "FAILED", detail))
end

local function player()
    local _, controller = World.player()
    return Core.isValid(controller) and controller or nil
end

-- Looked up every time. The game clears what nobody uses, and using something that is gone takes the game down.
local function find(path)
    local object = StaticFindObject(path)
    if not Core.isValid(object) and path:find("^/Game/") then
        LoadAsset(path:match("^[^.]+"))
        object = StaticFindObject(path)
    end
    if not Core.isValid(object) then Core.log("UI not found: " .. path); return nil end
    return object
end

-- A widget of the game.
local function create(path)
    local controller, class = player(), find(path)
    if not controller or not class then return nil end
    local widget = find(LIBRARY):Create(controller, class, controller)
    return Core.isValid(widget) and widget or nil
end

-- A plain part of Unreal. It has to go into its parent at once, or the game may clear it away.
local function plain(kind, parent)
    local part = StaticConstructObject(find("/Script/UMG." .. kind), parent)
    return Core.isValid(part) and part or nil
end

local function isShown(widget)
    return Core.isValid(widget) and Core.try(function() return Core.isValid(widget:GetParent()) end) == true
end

local function remove(widget)
    if Core.isValid(widget) then Core.try(function() widget:RemoveFromParent() end, "remove a widget") end
end

local function setText(block, text)
    if Core.isValid(block) and block:GetText():ToString() ~= text then block:SetText(FText(text)) end
end

local function wrap(text, width)
    local lines, line = {}, ""
    for word in text:gmatch("%S+") do
        if line ~= "" and #line + 1 + #word > width then
            lines[#lines + 1] = line
            line = word
        else
            line = line == "" and word or line .. " " .. word
        end
    end
    lines[#lines + 1] = line
    return table.concat(lines, "\n")
end

-- The letters of the game, copied from one of its own texts. Has to happen before the block is drawn for the first time.
local function newText(parent, text, model)
    local block = plain("TextBlock", parent)
    if not block then return nil end
    Core.try(function()
        block.Font = model.Font
        block.ColorAndOpacity = model.ColorAndOpacity
    end, "letters of the game")
    block:SetText(FText(text))
    return block
end

---------------------------------------------------------------- news below the quests
local function questList()
    local controller = player()
    local tracker = controller and controller.UI_PlayerHUDReference.UI_QuestTracker
    if not Core.isValid(tracker) then return nil end
    local list = tracker.QuestVerticalBox:GetParent()
    return Core.isValid(list) and list or nil, tracker
end

local function kindOf(text)
    if isAnswering then return "answer" end
    for _, kind in ipairs(KINDS) do
        for _, pattern in ipairs(kind[2]) do
            if text:find(pattern) then return kind[1] end
        end
    end
    return "news"
end

local function stays(message)
    if message.kind == "urgent" then return 15 * SECOND end
    return math.max(6, math.min(15, math.floor(3 + #message.text / 14))) * SECOND
end

local function showNews(message)
    local block = Core.try(function()
        local list, tracker = questList()
        local text = newText(list, wrap(message.line, NEWS_WIDTH), tracker.txt_QuestName)
        list:AddChildToVerticalBox(text)
        return text
    end, "news below the quests")
    if not isShown(block) then
        report("news", false, "the line could not be added, so the old message is used")
        if oldSay then oldSay(message.text, message.title) end
        return
    end
    news[#news + 1] = { widget = block, left = stays(message) }
end

local function dropNews(position)
    remove(news[position].widget)
    table.remove(news, position)
end

-- In a menu nobody sees the news, so their time stands still.
local function tickNews(isInMenu)
    if isInMenu then return end
    for position = #news, 1, -1 do
        local line = news[position]
        line.left = line.left - 1
        if not line.isChecked then
            line.isChecked = true
            local _, tracker = questList()
            report("news", isShown(line.widget), string.format("a line below the quests, visible: %s, quest list visible: %s", tostring(line.widget:IsVisible()),
                tostring(Core.isValid(tracker) and tracker:IsVisible())))
        end
        if line.left <= 0 or not isShown(line.widget) then dropNews(position)
        elseif line.left <= SECOND then line.widget:SetRenderOpacity(line.left / SECOND) end
    end
    while #news < MOST_NEWS and waiting[1] do showNews(table.remove(waiting, 1)) end
end

local function wait(message)
    local list, isPlaced = {}, false
    for _, other in ipairs(waiting) do
        if message.kind ~= "news" and other.kind == "news" and not isPlaced then
            list[#list + 1] = message
            isPlaced = true
        end
        list[#list + 1] = other
    end
    if not isPlaced then list[#list + 1] = message end
    if #list > MOST_WAITING then -- the oldest news has to go. It is still on the page
        local oldest = #list
        for position = #list, 1, -1 do
            if list[position].kind == "news" then oldest = position end
        end
        table.remove(list, oldest)
    end
    waiting = list
end

-- Takes the place of Core.say. kind: "answer" (to a key you pressed), "urgent", "news" or "list". Left out, the text decides.
function Ui.say(text, title, kind)
    kind = kind or kindOf(text)
    local message = { text = text, title = title, kind = kind, line = title and title .. ": " .. text or text, at = clock }
    Core.log(string.format("SAY (%s) %s", kind, message.line))
    for _, other in ipairs(kept) do
        if kind ~= "answer" and other.line == message.line and clock - other.at < REPEAT then return end
    end
    local list = { message }
    for position = 1, math.min(#kept, MOST_KEPT - 1) do list[#list + 1] = kept[position] end
    kept = list
    if kind == "list" then return end
    wait(message)
    if kind == "answer" and #news >= MOST_NEWS then dropNews(1) end
end

-- Runs what belongs to a key. What it says is an answer to the player and comes at once.
function Ui.answering(fn)
    isAnswering = true
    Core.try(fn, "key")
    isAnswering = false
end

---------------------------------------------------------------- the entry of a question
local function showEntry()
    local question = questions[1]
    if not question then
        remove(entry)
        entry, entryTries = nil, 0
        return
    end
    if not isShown(entry) then
        if entryTries >= MOST_TRIES then return end
        entryTries = entryTries + 1
        entry = Core.try(function()
            local list = questList()
            local widget = create(TRACKER)
            widget.ChapterVerticalBox:SetVisibility(COLLAPSED)
            widget.QuestVerticalBox:SetVisibility(CHILDREN_ONLY)
            list:AddChildToVerticalBox(widget)
            widget:SetVisibility(CHILDREN_ONLY)
            return widget
        end, "entry below the quests")
        report("entry", isShown(entry), "try " .. entryTries)
    end
    if isShown(entry) then setText(entry.txt_QuestName, question.title .. " (F3)") end
end

---------------------------------------------------------------- mouse and controls
-- Only the pointer is borrowed. The keys keep working for the game all the time, so even if giving back failed, opening and closing the book would repair it.
local function inputMode(controller)
    return tonumber(tostring(controller.InputMode))
end

local function borrow(controller)
    window.mode = inputMode(controller)
    if controller.bShowMouseCursor == true then return end -- a menu is open and has a pointer already
    find(LIBRARY):SetInputMode_GameAndUIEx(controller, window.root, 0, false)
    controller.bShowMouseCursor = true
    window.isBorrowed = true
end

-- Did the game open something of its own meanwhile? Then the pointer is the game's business.
local function isTaken(controller)
    return inputMode(controller) ~= window.mode or controller.IsGameMenuActive == true
end

local function giveBack(controller)
    if not window.isBorrowed then return "nothing was borrowed" end
    if isTaken(controller) then return "the game has the controls itself" end
    find(LIBRARY):SetInputMode_GameOnly(controller)
    controller.bShowMouseCursor = false
    return "given back"
end

---------------------------------------------------------------- the window
-- The hook runs after the game's own click, on the game thread, and only takes a note.
local function listen()
    if isHooked or not Core.isValid(StaticFindObject(CLICK)) then return end
    isHooked = true -- also when it fails: listening twice would count every click twice
    Core.try(function()
        RegisterHook(CLICK, function(button)
            local ok, name = pcall(function() return Core.fullName(button:get()) end)
            if ok then clicked = name end
        end)
    end, "listen to the buttons")
end

local function addText(text, isHeading)
    local model = create(SPEECH) -- only to copy its letters: yellow for names, white for text. Never kept
    if not model then return end
    local block = newText(window.box, text, isHeading and model.txt_Name or model.txt_Chatter)
    if not block then return end
    local slot = window.box:AddChildToVerticalBox(block)
    block:SetAutoWrapText(true)
    Core.try(function() slot:SetPadding({ Left = 0, Top = isHeading and 14 or 2, Right = 0, Bottom = isHeading and 6 or 2 }) end)
end

local function addButton(text, action)
    local button = create(BUTTON)
    if not button then return end
    window.box:AddChildToVerticalBox(button)
    window.buttons[#window.buttons + 1] = { widget = button, name = Core.fullName(button), text = text, action = action }
    setText(button.TextField, text)
end

local KEYS = { " (F7)", " (F6)" }
local function fill()
    window.box:ClearChildren()
    window.buttons = {}
    local question = window.question
    if question then
        addText(question.title, true)
        for _, line in ipairs(question.lines) do addText(line.name and line.name .. ": " .. line.text or line.text) end
        for number, choice in ipairs(question.choices) do
            addButton(choice.text .. (KEYS[number] or ""), function(how) Ui.choose(choice.id, how) end)
        end
        addButton("Decide later (F3)", function() Ui.close("decide later") end)
        return
    end
    local isEmpty = true
    for _, section in ipairs(sections) do
        isEmpty = false
        addText(section.title, true)
        for _, line in ipairs(section.lines) do addText(line.name and line.name .. ": " .. line.text or line.text) end
    end
    if kept[1] then addText("Lately", true) end
    for position = 1, math.min(#kept, MOST_LATELY) do addText(kept[position].line) end
    if isEmpty and not kept[1] then addText("All is quiet in your village.") end
    addButton("Close (F3)", function() Ui.close("closed") end)
end

-- carrier (a widget of the game without code) > canvas > shield and frame > size > box with texts and buttons
local function build()
    local root = create(CARRIER)
    if not root then return false end
    window = { root = root, question = questions[1], left = WINDOW_TIME, buttons = {} }
    local canvas = root.WidgetTree.RootWidget
    canvas:ClearChildren()
    -- The shield lies over the whole screen. A click next to the window would swing the axe otherwise.
    local shield = plain("Button", canvas)
    shield.IsFocusable = false
    shield:SetBackgroundColor({ R = 0, G = 0, B = 0, A = 0.35 })
    local all = canvas:AddChildToCanvas(shield)
    all:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 1, Y = 1 } })
    all:SetPosition({ X = 0, Y = 0 })
    all:SetSize({ X = 0, Y = 0 })
    local frame = plain("Border", canvas)
    frame:SetBrushColor({ R = 0.012, G = 0.01, B = 0.008, A = 0.94 })
    frame:SetPadding({ Left = 40, Top = 28, Right = 40, Bottom = 28 })
    local middle = canvas:AddChildToCanvas(frame)
    middle:SetAnchors({ Minimum = { X = 0.5, Y = 0.5 }, Maximum = { X = 0.5, Y = 0.5 } })
    middle:SetAlignment({ X = 0.5, Y = 0.5 })
    middle:SetPosition({ X = 0, Y = 0 })
    middle:SetAutoSize(true)
    local size = plain("SizeBox", frame)
    frame:SetContent(size)
    size:SetWidthOverride(WINDOW_WIDTH)
    window.box = plain("VerticalBox", size)
    size:SetContent(window.box)
    root:AddToViewport(WINDOW_LAYER)
    root:SetVisibility(CHILDREN_ONLY)
    return true
end

function Ui.isOpen()
    return window ~= nil
end

-- Opens what is waiting: a question, or else the page about the village. Returns false when this is no good moment.
function Ui.open()
    if window then return true end
    local controller = player()
    if not controller or controller.IsGameMenuActive == true then return false end
    local dialogue = controller.UI_Dialogue
    if isShown(dialogue) or Core.isValid(dialogue) and dialogue:IsInViewport() == true then return false end
    local ok = Core.try(function()
        if not build() then return false end
        fill()
        listen()
        borrow(controller)
        return true
    end, "open the window") == true
    report("window", ok, string.format("%.0f buttons, clicks can be heard: %s, the game's input mode: %s, pointer borrowed: %s", window and #window.buttons or 0, tostring(isHooked),
        tostring(window and window.mode), tostring(window and window.isBorrowed == true)))
    if not ok then Ui.close("it could not be built") end
    return ok
end

-- Always possible, as often as you like. First the controls, then the window.
function Ui.close(why)
    if not window then return end
    local controller = player()
    local controls = controller and Core.try(function() return giveBack(controller) end, "give back the controls") or "no player"
    local old = window
    window, clicked = nil, nil
    if Core.isValid(old.root) then Core.try(function() old.root:RemoveFromParent() end, "remove the window") end
    Core.log(string.format("UI window closed (%s), controls: %s", why, controls))
    report("controls", not controller or not old.isBorrowed or controls ~= "given back" or controller.bShowMouseCursor == false, controls)
end

local function tickWindow(controller)
    if not window then return end
    window.left = window.left - 1
    if not Core.isValid(window.root) or window.root:IsInViewport() == false then Ui.close("the game removed it"); return end
    if isTaken(controller) then Ui.close("the game opened something else"); return end
    if window.left <= 0 then Ui.close("nobody answered"); return end
    if window.isDirty and not window.question then
        window.isDirty = false
        fill()
    end
    for _, button in ipairs(window.buttons) do
        if Core.isValid(button.widget) then setText(button.widget.TextField, button.text) end -- the game writes its own empty text once
        if clicked and clicked == button.name then
            clicked = nil
            report("click", true, "the button '" .. button.text .. "' was heard")
            button.action("mouse")
            return
        end
    end
end

---------------------------------------------------------------- what other modules use
-- question: { id, title, lines = { { name, text } }, choices = { { id, text } }, answer = function(choice id) that may return a sentence to say }.
-- At most three choices. The first is "yes" (F7), the second "no" (F6). The same id again replaces the question.
function Ui.ask(question)
    while question.choices[4] do table.remove(question.choices, 4) end
    for position, other in ipairs(questions) do
        if other.id == question.id then questions[position] = question; return end
    end
    questions[#questions + 1] = question
end

function Ui.withdraw(id)
    local left = {}
    for _, question in ipairs(questions) do
        if question.id ~= id then left[#left + 1] = question end
    end
    questions = left
    if window and window.question and window.question.id == id then Ui.close("the question is gone") end
end

function Ui.choose(choice, how)
    local question = window and window.question
    if not question then return end
    Core.log(string.format("UI you chose %s for %s (%s)", choice, question.id, how))
    Ui.withdraw(question.id)
    local reply = Core.try(function() return question.answer(choice) end, "answer to " .. question.id)
    if type(reply) == "string" then Ui.say(reply, question.speaker, "answer") end
end

-- A part of the page of F3, for example what the village needs. lines = nil takes it off the page.
function Ui.section(id, title, lines)
    local left, isPlaced = {}, false
    for _, section in ipairs(sections) do
        if section.id ~= id then left[#left + 1] = section
        elseif lines then
            left[#left + 1] = { id = id, title = title, lines = lines }
            isPlaced = true
        end
    end
    if lines and not isPlaced then left[#left + 1] = { id = id, title = title, lines = lines } end
    sections = left
    if window then window.isDirty = true end
end

-- F3
function Ui.toggle()
    if window then Ui.close("F3") else Ui.open() end
end

-- F7 = 1, F6 = 2. Returns true when the key meant the window, so it must not do anything else.
function Ui.press(number)
    if not window then
        if number ~= 1 or not questions[1] then return false end
        Ui.open()
        return true
    end
    local choice = window.question and window.question.choices[number]
    if choice then Ui.choose(choice.id, "key") end
    return true
end

---------------------------------------------------------------- speech above the heads
local function opacity(metres)
    return math.max(0, math.min(1, (GONE - metres) / (GONE - FULL)))
end

-- The text belongs to the villager like the name that the game shows above them. Unreal keeps it in place, so it costs us nothing per frame.
-- Returns something for showSpeech and removeSpeech, or nil.
function Ui.addSpeech(npc, text)
    if not Core.isValid(npc) then return nil end
    local speech = { npc = npc, text = wrap(text, SPEECH_WIDTH) }
    local ok = Core.try(function()
        local kind, widget = find("/Script/UMG.WidgetComponent"), create(SPEECH)
        if not kind or not widget then return false end
        widget.txt_Name:SetVisibility(COLLAPSED)
        widget.txt_Chatter:SetText(FText(speech.text))
        widget.txt_Chatter:SetJustification(1)
        local where = { Rotation = NO_TURN, Translation = { X = 0, Y = 0, Z = ABOVE_HEAD }, Scale3D = FULL_SIZE }
        local part = npc:AddComponentByClass(kind, false, where, false)
        if not Core.isValid(part) then return false end
        speech.part, speech.widget = part, widget
        part:SetWidgetSpace(1) -- on the screen, not in the world: always readable and the same size
        part:SetCollisionEnabled(0)
        part:SetDrawAtDesiredSize(true)
        part:SetPivot({ X = 0.5, Y = 1 })
        part:K2_AttachToComponent(npc:K2_GetRootComponent(), FName("None"), 0, 0, 0, false)
        part:K2_SetRelativeTransform(where, false, {}, true)
        part:SetWidget(widget)
        find(SYSTEM):K2_ClearTimer(widget, "UpdateTextTranslucency") -- the game's line looks at the distance by itself, we do that part
        return true
    end, "speech above a head")
    if not ok then
        report("speech", false, "could not be added")
        Ui.removeSpeech(speech)
        return nil
    end
    speeches[#speeches + 1] = speech
    return speech
end

-- Call it a few times a second. Returns false when the speech is gone.
function Ui.showSpeech(speech, strength)
    if not Core.isValid(speech.npc) or not Core.isValid(speech.part) or not Core.isValid(speech.widget) then return false end
    local ok = Core.try(function()
        speech.widget:SetVisibility(strength > 0 and NO_MOUSE or COLLAPSED)
        speech.widget:SetRenderOpacity(strength)
        speech.widget.txt_Chatter:SetVisibility(NO_MOUSE)
        speech.widget.txt_Chatter:SetOpacity(1.0)
        speech.widget.txt_Name:SetVisibility(COLLAPSED)
        setText(speech.widget.txt_Chatter, speech.text)
        return true
    end) == true
    if strength > 0 and not reported.speech and clock > (speech.seen or clock) then
        report("speech", ok, "above a villager's head, drawn: " .. tostring(Core.try(function() return speech.part:IsWidgetVisible() end)))
    end
    speech.seen = speech.seen or clock
    return ok
end

function Ui.removeSpeech(speech)
    local left = {}
    for _, other in ipairs(speeches) do
        if other ~= speech then left[#left + 1] = other end
    end
    speeches = left
    if Core.isValid(speech.part) and Core.isValid(speech.npc) then Core.try(function() speech.part:K2_DestroyComponent(speech.npc) end, "remove speech") end
end

-- The game's own lines at the bottom: each gets a copy above the head of who says it, and is made too small to see. The game still decides when it ends.
local function liftLines(controller)
    local list = controller.UI_PlayerHUDReference.Chatters
    for index = 1, #list do
        local line = list[index]
        local name = Core.fullName(line)
        if name ~= "" and not lifted[name] and line.IsQuest ~= true and Core.isValid(line.NPCReference) then
            local speech = Ui.addSpeech(line.NPCReference, line.txt_Chatter:GetText():ToString())
            lifted[name] = { line = line, speech = speech }
            if speech then line:SetRenderScale({ X = 0, Y = 0 }) end
        end
    end
    for name, pair in pairs(lifted) do
        local metres = isShown(pair.line) and pair.speech and Core.isValid(pair.speech.npc) and World.metersToPlayer(pair.speech.npc)
        if not metres or not Ui.showSpeech(pair.speech, opacity(metres)) then
            if pair.speech then Ui.removeSpeech(pair.speech) end
            pair.speech = nil
            if not isShown(pair.line) then lifted[name] = nil end
        end
    end
end

-- on: the villagers' own lines move from the bottom of the screen to above their heads.
function Ui.liftVillagerLines(on)
    isLifting = on
    if on then return end
    for _, pair in pairs(lifted) do
        if pair.speech then Ui.removeSpeech(pair.speech) end
        if Core.isValid(pair.line) then Core.try(function() pair.line:SetRenderScale({ X = 1, Y = 1 }) end) end
    end
    lifted = {}
end

---------------------------------------------------------------- called by main.lua
-- A village was loaded, so everything on the screen is new and nothing of ours is left.
function Ui.worldLoaded()
    Ui.close("a village was loaded")
    news, waiting, kept, questions, sections, speeches, lifted = {}, {}, {}, {}, {}, {}, {}
    entry, entryTries, isAnswering = nil, 0, false
    if not oldSay then
        oldSay = Core.say
        Core.say = Ui.say
    end
    Ui.liftVillagerLines(Core.enabled("ui_villager_lines"))
end

function Ui.tick()
    clock = clock + 1
    local controller = player()
    if not controller then return end
    tickWindow(controller)
    tickNews(controller.bShowMouseCursor == true)
    if clock % SECOND == 0 then showEntry() end
    if isLifting then liftLines(controller) end
    clicked = nil
end

function Ui.stop()
    Ui.close("the mod stops")
    for position = #news, 1, -1 do dropNews(position) end
    remove(entry)
    entry = nil
    Ui.liftVillagerLines(false)
    while speeches[1] do Ui.removeSpeech(speeches[1]) end
    questions, waiting = {}, {}
    if oldSay then Core.say, oldSay = oldSay, nil end
end

function Ui.summary()
    local parts = {}
    for _, step in ipairs({ "news", "entry", "window", "click", "controls", "speech" }) do parts[#parts + 1] = step .. " " .. (reported[step] or "not seen yet") end
    return table.concat(parts, ", ") .. "."
end

-- Shows every part once, with a harmless question. The "UI TEST" lines in the log say what worked. npc: somebody near the player, or nil.
function Ui.selfTest(npc)
    Ui.say("This is how news look from now on.", nil, "news")
    local speech = npc and Ui.addSpeech(npc, "Can you read this above my head?")
    if speech then
        for second = 1, 8 do
            Core.after(second * 1000, "speech test", function()
                if second == 8 then Ui.removeSpeech(speech) else Ui.showSpeech(speech, 1) end
            end)
        end
    end
    Ui.ask({ id = "ui test", title = "The village would like to know", lines = { { text = "Can you read this, and do the buttons work with the mouse? Nothing happens, whatever you choose." } },
        choices = { { id = "yes", text = "Yes, it looks fine" }, { id = "no", text = "No, something is wrong" } },
        answer = function(choice) return choice == "yes" and "Good!" or "Thank you. A screenshot helps." end })
end

return Ui
