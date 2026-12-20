-- Your spouse runs the workplaces. Alone you manage everything yourself. Married, your wife or husband gives advice. Once they got a
-- gift that suits them, they take over and manage by what the village needs.
--
-- You ask in the game's own dialogue (E): "I have a favour to ask of you" gets one more choice. The gift goes through [Romance].
-- "How's our little kingdom doing?" is answered with what the village needs. F7 next to them does the same as the favour.
local Core = require("core")
local World = require("world")
local Production = require("production")
local Plan = require("spouse_plan")
local Game = require("spouse_game")

local Spouse = { name = "Your spouse" }

local TALK = 6 -- metres
local TICKS_PER_LOOK = 5
local HOURS_UNTIL_GONE = 2 -- nobody is dismissed because of one failed reading
local QUESTION, FAVOUR, GIFT = "kingdom", "favour", "little something" -- words in the game's own choices
local ASK, ASK_BACK = "Would you run our workplaces for me?", "I would like to run the workplaces myself again."
local ANSWER_STAYS = 60 -- ticks
local LONGEST_NEED = 110 -- characters

-- Belongs to the save: who = ID, state = "asked", "manages" or "paused", wish = the gift they asked for
local saved = {}
local spouse, gifts, good = nil, nil, {}
local ticks, missing, before, hadGift, seenChoices = 0, 0, {}, nil, nil
local speech, isFavour, noChoice = nil, false, false -- what stands in the window: { text, untilTick }; is the favour menu open

-- In the dialogue window while you talk to each other, otherwise as a message.
local function tell(text)
    if Game.isTalking(spouse.npc) and Game.answer(text) then
        speech = { text = text, untilTick = ticks + ANSWER_STAYS }
        Core.log("SPOUSE answers: " .. text)
    else
        Core.say(text, spouse.name)
    end
end

-- What the village needs most, in one sentence, or nil.
local function mostUrgent()
    local ok, needs = pcall(require, "needs")
    local first = ok and needs and needs.first and needs.first() or nil
    if not first or #first.why > LONGEST_NEED then return nil end
    return first.what .. ": " .. first.why, first.helps
end

local function say(what, gift, more)
    tell(Plan.says(what, Plan.number(spouse.id) + ticks, gift) .. (more and " " .. more or ""))
end

-- "Dried dates or a flute would make me happy too."
local function alternatives()
    local others = Plan.others(gifts, saved.wish)
    return others and others:sub(1, 1):upper() .. others:sub(2) .. " would make me happy too." or nil
end

local function keep(state)
    saved.who, saved.state = spouse.id, state
    Core.saveVillage("spouse")
    Core.log("SPOUSE " .. spouse.name .. ": " .. state)
end

local function learn()
    if gifts then return end
    gifts = Game.gifts(spouse)
    good = Plan.accepted(gifts, saved.wish)
end

local function wishText()
    return Plan.gift(saved.wish)
end

---------------------------------------------------------------- the three things that can happen
local function takeOver(gift)
    say("thanks", Plan.gift(gift))
    keep("manages")
    Production.start(spouse.name)
end

local function ask()
    learn()
    saved.wish = saved.wish or Plan.wish(gifts, Plan.number(spouse.id))
    if not saved.wish then
        -- The game's table could not be read. Better no gift than a job nobody can ever give.
        Core.log("ERROR SPOUSE no gift found, takes over without one")
        keep("manages")
        say("again")
        Production.start(spouse.name)
        return
    end
    good = Plan.accepted(gifts, saved.wish)
    say(saved.state == "asked" and "remind" or "wish", wishText(), alternatives())
    keep("asked")
end

-- The gift in your bag that suits best: the wished one first. Returns the item, and whether there is one they don't want.
local function bestInBag()
    if Game.carried(saved.wish) > 0 then return saved.wish, false end
    local hasOther = false
    for _, gift in ipairs(gifts) do
        if Game.carried(gift.item) > 0 then
            if good[gift.item] then return gift.item, false end
            hasOther = true
        end
    end
    return nil, hasOther
end

local function bring()
    learn()
    local item, hasOther = bestInBag()
    if item and Game.handOver(item) then takeOver(item)
    elseif item then
        Core.log("ERROR SPOUSE " .. item .. " could not be taken out of your bag, takes over anyway")
        takeOver(item)
    elseif hasOther then say("wrong", wishText())
    else ask() end
end

local function dealOrGift()
    if spouse.affection < Plan.LOVED then say("cold")
    elseif saved.state == "asked" then bring()
    else ask() end
end

-- "How's our little kingdom doing?"
local function report()
    local need, helps = mostUrgent()
    if saved.state == "manages" then tell(need and need .. " " .. helps or "We want for nothing, and I keep it that way.")
    else tell(need and need .. " " .. helps or "We have all we need right now. You are doing well.") end
end

local function askOrStop()
    if saved.state == "manages" then
        Production.stop()
        say("stop")
        keep("paused")
    elseif saved.state == "paused" then
        say("again")
        keep("manages")
        Production.start(spouse.name)
    else dealOrGift() end
end

-- Our choice in the favour menu. While there is a question about a full storage, it is the answer to that.
local offered
local function ourChoice()
    local ok, clearOut = pcall(require, "clearout")
    local makeRoom = ok and saved.state == "manages" and clearOut.choice() or nil
    offered = makeRoom and clearOut or nil
    return makeRoom or saved.state == "manages" and ASK_BACK or ASK
end

local function choose()
    if offered and offered.choice() then
        tell(offered.agree())
        offered = nil
    else askOrStop() end
end

-- While the favour menu is open, our choice stands below the others. If it can't be drawn, they bring it up themselves.
local function keepChoice()
    local choices = Game.onScreen()
    if #choices == 0 then return end
    local ask = ourChoice()
    for _, text in ipairs(choices) do
        if text == ask or text:lower():find(QUESTION, 1, true) then return end -- it is there, or this is the first menu again
    end
    if noChoice or Game.addChoice(ask) then return end
    noChoice = true
    Core.log("SPOUSE the choice could not be added, they bring it up themselves")
    if saved.state ~= "manages" then dealOrGift() end
end

-- F7
function Spouse.talk()
    spouse = Game.spouse()
    if not spouse then
        Core.say("You run the workplaces yourself. Once you are married, your wife or husband can help you.")
        return
    end
    if World.metersToPlayer(spouse.npc) > TALK then
        Core.say(string.format("Stand next to %s to talk about the workplaces.", spouse.name))
        return
    end
    askOrStop()
end

---------------------------------------------------------------- watching
-- A gift can also be given in the game's own window. Then "gift given" switches on and one of them is missing in your bag.
local function watchGift()
    local now = {}
    for _, gift in ipairs(gifts) do now[gift.item] = Game.carried(gift.item) end
    if spouse.hasGift and hadGift == false then
        for item, count in pairs(now) do
            if (before[item] or 0) > count then
                Core.log("SPOUSE got " .. item .. " in the game's own window")
                if good[item] then takeOver(item) else say("wrong", wishText()) end
                break
            end
        end
    end
    before, hadGift = now, spouse.hasGift
end

-- Writes the choices of the open dialogue to the log, so a real question can be built into it later.
local function watchDialogue()
    if not Game.isTalking(spouse.npc) then seenChoices, speech, isFavour = nil, nil, false; return end
    Game.listen()
    local text = table.concat(Game.choices(), " | ")
    if text ~= "" and text ~= seenChoices then
        seenChoices = text
        Core.log("SPOUSE choices: " .. text)
    end
end

local function dismiss(why)
    Core.log("SPOUSE no manager any more: " .. why)
    local managed = saved.state == "manages"
    saved.who, saved.state, saved.wish, gifts = nil, nil, nil, nil
    Core.saveVillage("spouse")
    if not managed then return end
    Production.stop()
    Core.say("Nobody runs the workplaces any more. Your own settings are back.")
end

---------------------------------------------------------------- called by main.lua
function Spouse.worldLoaded()
    saved, gifts, good, before, hadGift, missing, seenChoices, speech = Core.village("spouse"), nil, {}, {}, nil, 0, nil, nil
    isFavour, noChoice = false, false
    Game.listen()
    spouse = Game.spouse()
    if spouse and saved.who and saved.who ~= spouse.id then dismiss("you are married to somebody else") end
    if spouse then learn() end
    local manages = spouse ~= nil and saved.state == "manages"
    if manages and not Production.isOn() then Production.start(spouse.name)
    elseif not manages and Production.isOn() then Production.stop() end
    Production.speaker = manages and spouse.name or nil
    Core.log(string.format("SPOUSE %s, state %s, wish %s", spouse and spouse.name or "none", tostring(saved.state), tostring(saved.wish)))
end

function Spouse.newHour()
    spouse = Game.spouse()
    if not saved.who then return end
    if spouse and spouse.id == saved.who then missing = 0; return end
    missing = missing + 1
    if missing >= HOURS_UNTIL_GONE then dismiss(spouse and "you are married to somebody else" or "your spouse is gone") end
end

function Spouse.tick()
    ticks = ticks + 1
    local choice = Game.picked()
    if choice and spouse and Core.isValid(spouse.npc) and Game.isTalking(spouse.npc) then
        speech = nil
        Core.log(string.format("SPOUSE you picked %s: %s", tostring(choice.id), choice.text))
        local text = choice.text:lower()
        -- Our own choice is a copy of "never mind", so the game goes back to the first menu while they answer.
        local isOurs = Game.clicked()
        isFavour = text:find(FAVOUR, 1, true) ~= nil or text:find("favor", 1, true) ~= nil
        spouse = Game.spouse() or spouse
        if isOurs then
            Core.log("SPOUSE that was our choice")
            choose()
        elseif text:find(QUESTION, 1, true) then report()
        elseif text:find(GIFT, 1, true) and saved.state == "asked" and spouse.hasGift and hadGift ~= false then
            -- The game allows one gift per season and would send you away. This one was asked for, so they take it from your bag.
            Core.log("SPOUSE already got a gift this season, takes this one from your bag")
            bring()
        end
    end
    if isFavour and spouse and Core.isValid(spouse.npc) then
        keepChoice()
        if Game.clicked() then
            Core.log("SPOUSE you picked our choice")
            spouse = Game.spouse() or spouse
            choose()
        end
    end
    if speech and (ticks > speech.untilTick or not Game.answer(speech.text)) then speech = nil end
    if ticks % TICKS_PER_LOOK ~= 0 or not spouse or not Core.isValid(spouse.npc) or World.metersToPlayer(spouse.npc) > TALK then return end
    spouse = Game.spouse()
    if not spouse then return end
    if saved.state == "asked" and gifts then watchGift() end
    watchDialogue()
end

-- For the needs page: who gives the advice, or nil when you are not married.
function Spouse.adviser()
    return spouse and spouse.name or nil
end

-- What F7 does right now, for the message after loading.
function Spouse.hint()
    if not spouse then return "You run the workplaces yourself until you are married." end
    if saved.state == "manages" then return spouse.name .. " runs the workplaces." end
    return string.format("Ask %s for a favour if you want help with the workplaces.", spouse.name)
end

function Spouse.summary()
    return string.format("%s, %s%s", spouse and spouse.name or "not married", saved.state or "never asked", saved.wish and ", wish: " .. saved.wish or "")
end

return Spouse
