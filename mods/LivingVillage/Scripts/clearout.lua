-- Makes room in a full storage, so the village goes on working. Whoever runs the workplaces does it, usually your spouse.
--
-- Only when a storage is full and something that is needed has no room. Water goes over into the Resource Storage first. Then cheap goods
-- from clear_list that the village made itself are set aside: gone from the storage, but for two days you can have them back.
-- About things you brought she asks: "Radslawa needs your opinion" stands below your quests, F7 opens a page, F7 again is yes, F6 is no.
-- Everything else stays. Design: docs/design/clear-out.md
local Core = require("core")
local World = require("world")
local Goods = require("goods")
local Demand = require("demand")
local Production = require("production")
local Plan = require("clearout_plan")
local Game = require("clearout_game")
local Ui = Core.enabled("ui") and require("ui") or nil -- without it the question is made of lines in the chatter list, see clearout_game.lua

local ClearOut = { name = "Clearing out" }

local MODE = Core.text("clear_out_mode", "auto") -- auto, ask (she always asks) or log (nothing is moved)
local KEEP_DAYS, UNDO_DAYS = math.max(1, Core.number("clear_keep_days", 7)), math.max(1, Core.number("clear_undo_days", 2))
local LIST = {}
for item in Core.text("clear_list", "Rot, Firewood, Rock, Clay, Stick, Straw, Berry, Manure"):gmatch("%w+") do LIST[#LIST + 1] = item end
local COUNTED = { Plan.WATER } -- water is never thrown away, but she has to know whose it is
for _, item in ipairs(LIST) do COUNTED[#COUNTED + 1] = item end
local TARGETS = Core.numbersWithPrefix("target.")

local HOURS_AFTER_LOADING = 2 -- before that the game's own numbers are 0 and the builders have not said what they need
local DAYS_BETWEEN_QUESTIONS = 3
local LEDGER_HOUR = 2 -- yesterday's list is complete by then
local SERVINGS = { BucketWithWater = 10, WaterskinWithWater = 4 } -- the statistics count sips, not buckets
local STILL_MADE = 5 -- percent. Less is only somebody who should not stand around
local RUNS_LOW = 3 -- days
local NEAR, SECONDS = 15, 20 -- for F7
local PAGE_STAYS = 450 -- ticks, one and a half minutes
local TITLE = { food = "Food Storage", resource = "Resource Storage" }
local WORDS = { Rock = "stones", Log = "logs", Plank = "planks", Stick = "sticks", Berry = "berries", BucketWithWater = "buckets of water" }

-- Belongs to the save. clock = days since the mod came, made/<item> = how many of them the village made itself, use/<item> = a day,
-- aside/<item> and fresh/<item> = set aside until day asideUntil, open/<item> and why/<item> = the question, openWater = buckets to carry
-- over, openFor = what has no room, asked/<kind>, done/<kind> = days,
-- kept/<item> = you took it back, carried = water in the Resource Storage, tested = "ok" when putting things back works
local saved = {}
local jobs, hours, pending, lastNote, ticks, pageUntil = {}, 0, nil, {}, 0, nil
local isAsked = false -- the question is in the window

local function say(text) Core.say(text, Production.speaker) end
local function number(key) return tonumber(saved[key]) or 0 end
local function keep() Core.saveVillage("clearout") end

local function word(item)
    return WORDS[item] or item:gsub("(%l)(%u)", "%1 %2"):lower()
end

-- { { item, count } } -> "383 firewood and 40 sticks"
local function listText(list)
    local parts = {}
    for index, entry in ipairs(list) do parts[index] = string.format("%.0f %s", entry.count, word(entry.item)) end
    return table.concat(parts, " and ")
end

-- All "aside/..." or "open/..." entries as a list.
local function stored(prefix)
    local list = {}
    for key, value in pairs(saved) do
        local item = key:match("^" .. prefix .. "/(.+)$")
        if item and (tonumber(value) or 0) > 0 then list[#list + 1] = { item = item, count = tonumber(value) } end
    end
    table.sort(list, function(a, b) return a.item < b.item end)
    return list
end

local function forget(prefix)
    for _, entry in ipairs(stored(prefix)) do saved[prefix .. "/" .. entry.item] = nil end
end

---------------------------------------------------------------- what the village made itself
-- Once a day, from yesterday's complete list. Used goods count as the village's own first, so it never believes too much is its own.
local function writeLedger()
    local used, made = World.yesterday()
    for _, item in ipairs(COUNTED) do
        local gone, came = (used[item] or 0) / (SERVINGS[item] or 1), made[item] or 0
        saved["made/" .. item] = math.max(0, number("made/" .. item) + came - gone)
        saved["use/" .. item] = math.max(gone, number("use/" .. item) * 0.8)
    end
end

---------------------------------------------------------------- moving things
-- Before anything is set aside: can things be put back at all? Two pieces go out and in again. Returns nil when there is nothing to try it with.
local function canPutBack(kind)
    if saved.tested then return saved.tested == "ok" end
    local inventory = Goods.storage(kind)
    for _, item in ipairs(COUNTED) do
        if Goods.count(inventory, item) >= 10 then
            local taken, parts = Goods.take(inventory, item, 2)
            if taken <= 0 then return false end
            local arrived, failed = Goods.put(inventory, item, parts)
            Goods.owe(saved, item, failed)
            saved.tested = arrived == taken and "ok" or "failed"
            Core.log(string.format("%sCLEAR test with %.0f %s: %.0f came back", saved.tested == "ok" and "" or "ERROR ", taken, item, arrived))
            keep()
            return saved.tested == "ok"
        end
    end
    return nil
end

local function setAside(kind, list)
    local inventory, gone = Goods.storage(kind), {}
    for _, entry in ipairs(list) do
        local taken, parts = Goods.take(inventory, entry.item, entry.count)
        if taken > 0 then
            local fresh = 1
            for _, part in ipairs(parts) do fresh = math.min(fresh, part.freshness or 1) end
            saved["aside/" .. entry.item] = number("aside/" .. entry.item) + taken
            saved["fresh/" .. entry.item] = math.min(tonumber(saved["fresh/" .. entry.item]) or 1, fresh)
            saved["made/" .. entry.item] = math.max(0, number("made/" .. entry.item) - taken)
            gone[#gone + 1] = { item = entry.item, count = taken }
        end
    end
    if #gone > 0 then
        saved.asideUntil = number("clock") + UNDO_DAYS
        Core.log("CLEAR set aside from the " .. TITLE[kind] .. ": " .. listText(gone))
    end
    saved["done/" .. kind] = number("clock")
    keep()
    return gone
end

-- As much as there is room for. Returns what came back.
local function bringBack()
    local back, isLeft = {}, false
    for _, entry in ipairs(stored("aside")) do
        local info = World.item(entry.item)
        local storage = info and World.storage(info.storage)
        local room = storage and math.floor(math.max(0, storage.limit - storage.weight) / math.max(info.weight, 0.001)) or 0
        local count = math.min(entry.count, room)
        local parts = Goods.new(entry.item, count)
        parts[1].freshness = tonumber(saved["fresh/" .. entry.item]) or 1
        local arrived = count > 0 and Goods.giveToVillage(entry.item, parts) or 0
        if arrived > 0 then back[#back + 1] = { item = entry.item, count = arrived } end
        isLeft = isLeft or arrived < entry.count
        saved["aside/" .. entry.item] = arrived < entry.count and entry.count - arrived or nil
        saved["kept/" .. entry.item] = "1"
    end
    if #back > 0 then Core.log("CLEAR brought back: " .. listText(back)) end
    keep()
    return back, isLeft
end

-- Water in the Resource Storage comes back when the Food Storage runs low, in case people only drink from there.
local function returnWater(village)
    if number("carried") <= 0 then return end
    local food, resource = Goods.storage("food"), Goods.storage("resource")
    if not food or not resource then return end
    local low = Plan.keep(Plan.WATER, village) / 2
    local here, storage = Goods.count(food, Plan.WATER), World.storage("food")
    if here >= low or not storage then return end
    local count = math.min(number("carried"), Goods.count(resource, Plan.WATER), math.ceil(low),
        math.floor(math.max(0, storage.limit - storage.weight) / World.item(Plan.WATER).weight))
    if count <= 0 then return end
    local arrived, lost = Goods.move(resource, food, Plan.WATER, count)
    Goods.owe(saved, Plan.WATER, lost)
    saved.carried = number("carried") - arrived
    Core.log(string.format("CLEAR %.0f buckets of water went back to the Food Storage", arrived))
    keep()
end

---------------------------------------------------------------- deciding
local function readVillage(time)
    local days = Core.try(function() return Core.first("GS_GameState_C").DaysPerSeason end) or 30
    local use = {}
    for _, item in ipairs(LIST) do use[item] = number("use/" .. item) end
    return { people = World.population(), season = time.season, daysLeft = days - time.day + 1, demand = Demand.all(), useADay = use,
        targets = TARGETS, keepDays = KEEP_DAYS }
end

-- What has no room right now, in words, or nil when nothing waits.
local function whatWaits(kind, demand)
    local best, most = nil, 0
    for item, count in pairs(demand) do
        local info = World.item(item)
        local short = info and info.storage == kind and count - World.stock(item) or 0
        if short * (info and info.weight or 0) > most then best, most = word(item), short * info.weight end
    end
    if best then return best end
    for item, count in pairs((World.yesterday())) do
        local info = World.item(item)
        if info and info.storage == kind and count > 0 and World.stock(item) < count / (SERVINGS[item] or 1) * RUNS_LOW then return word(item) end
    end
    return kind == "food" and "fresh meals" or nil -- the kitchen can't put anything away
end

local function readItem(item, inventory, scan)
    local info = World.item(item)
    if not info then return nil end
    return { stock = World.stock(item), here = Goods.count(inventory, item), weight = info.weight, price = info.price, food = info.food,
        fromVillage = number("made/" .. item), madeBy = scan.making[item], canMake = scan.canMake[item] == true, isKept = saved["kept/" .. item] ~= nil }
end

local function isOpen()
    return saved.openKind ~= nil and (#stored("open") > 0 or number("openWater") > 0)
end

local function mayAsk(kind)
    return not saved["asked/" .. kind] or number("clock") - number("asked/" .. kind) >= DAYS_BETWEEN_QUESTIONS
end

local function carryWater(count)
    local arrived, lost = Goods.move(Goods.storage("food"), Goods.storage("resource"), Plan.WATER, count)
    Goods.owe(saved, Plan.WATER, lost)
    saved.carried = number("carried") + arrived
    Core.log(string.format("CLEAR carried %.0f of %.0f buckets of water into the Resource Storage", arrived, count))
    keep()
    return arrived
end

-- Nothing is lost when water goes over into the Resource Storage. But when you brought it, she asks. Returns the kilos that makes, and how
-- many buckets the question is about.
local function waterFirst(village, kilos, scan)
    local info = readItem(Plan.WATER, Goods.storage("food"), scan)
    local count = info and Plan.water(info, village, kilos, World.storage("resource")) or 0
    if count <= 0 then return 0, 0 end
    if MODE == "log" then Core.log(string.format("CLEAR would carry %.0f buckets of water over", count)); return count * info.weight, 0 end
    if MODE == "ask" or info.fromVillage < count then return count * info.weight, count end
    local arrived = carryWater(count)
    if arrived > 0 then say(string.format("The Food Storage was full, so I had %.0f buckets of water carried over to the Resource Storage.", arrived)) end
    return arrived * info.weight, 0
end

local function askYou(kind, waits, list, buckets)
    for _, entry in ipairs(list) do saved["open/" .. entry.item], saved["why/" .. entry.item] = entry.count, entry.why end
    saved.openKind, saved.openFor, saved.openWater, saved["asked/" .. kind] = kind, waits, buckets > 0 and buckets or nil, number("clock")
    keep()
    -- With the window the entry below the quests is enough, it comes by itself (see tick).
    if not Ui then say(string.format("The %s is full and there is no room for %s. I need your opinion. Press F7 to see it.", TITLE[kind], waits)) end
end

local function decide(kind, scan, time)
    local storage, inventory = World.storage(kind), Goods.storage(kind)
    if not storage or not inventory or storage.weight < storage.limit * Plan.FULL then return end
    local village = readVillage(time)
    local waits = whatWaits(kind, village.demand)
    if not waits then return end
    if MODE ~= "log" and canPutBack(kind) == false then return end

    local kilos = Plan.ROOM * storage.limit - (storage.limit - storage.weight)
    local buckets = 0
    if kind == "food" then
        local less
        less, buckets = waterFirst(village, kilos, scan)
        kilos = kilos - less
        if buckets > 0 and kilos <= 0 then
            if mayAsk(kind) then askYou(kind, waits, {}, buckets) end
            return
        end
    end
    if kilos <= 0 then saved["done/" .. kind] = number("clock"); keep(); return end

    local items = {}
    for _, item in ipairs(LIST) do
        local info = item ~= Plan.WATER and readItem(item, inventory, scan)
        if info and info.here > 0 then items[#items + 1] = { item = item, info = info } end
    end
    local clear, ask, notes = Plan.choose(items, village, kilos, storage.limit)
    local note = table.concat(notes, ", ")
    if note ~= lastNote[kind] then lastNote[kind] = note; Core.log(string.format("CLEAR %s full, %.0f kg wanted for %s. %s", TITLE[kind], kilos, waits, note)) end
    if MODE == "log" then
        Core.log("CLEAR would set aside: " .. listText(clear) .. "; would ask about: " .. listText(ask))
        saved["done/" .. kind] = number("clock")
        return
    end
    if MODE == "ask" then
        for _, entry in ipairs(ask) do clear[#clear + 1] = entry end
        clear, ask = {}, clear
    end

    if buckets > 0 then
        if mayAsk(kind) then askYou(kind, waits, ask, buckets) end
        buckets, ask = 0, {}
        if #clear == 0 then return end
    end
    if #clear > 0 then
        local gone = setAside(kind, clear)
        if #gone > 0 then
            say(string.format("The %s is full and there is no room for %s. I put %s aside. Press F7 at the storage within %.0f days if you want that back.",
                TITLE[kind], waits, listText(gone), UNDO_DAYS))
        end
    elseif #ask > 0 and mayAsk(kind) then
        askYou(kind, waits, ask, 0)
    elseif #ask == 0 and mayAsk(kind) then
        saved["asked/" .. kind] = number("clock")
        keep()
        say(string.format("The %s is full, there is no room for %s, and I won't throw away good things. We need another storage, or F10 next to this one.",
            TITLE[kind], waits))
    end
end

-- Looks at one workplace per tick: who still makes what, and what could be made again.
local function start(kind, time)
    local scan = { making = {}, canMake = {} }
    for _, building in ipairs(World.buildings()) do
        jobs[#jobs + 1] = function()
            if not Core.isValid(building) or World.workers(building) == 0 then return end
            for _, product in ipairs(World.products(building, time.season)) do
                if product.inSeason then
                    scan.canMake[product.item] = true
                    if (product.power[time.season + 1] or 0) > STILL_MADE then scan.making[product.item] = World.buildingName(building) end
                end
            end
        end
    end
    jobs[#jobs + 1] = function() decide(kind, scan, time) end
end

---------------------------------------------------------------- your answer
local function closeQuestion()
    for _, entry in ipairs(stored("open")) do saved["why/" .. entry.item] = nil end
    forget("open")
    saved.openKind, saved.openFor, saved.openWater, pageUntil = nil, nil, nil, nil
    Game.closePage()
    Game.hideEntry()
    isAsked = false
    if Ui then Ui.withdraw("clearout") end
    keep()
end

-- You said yes. Returns what she answers.
function ClearOut.agree()
    if not isOpen() then return "There is nothing to decide right now." end
    local parts, kind, list = {}, saved.openKind, stored("open")
    local carried = number("openWater") > 0 and carryWater(number("openWater")) or 0
    if carried > 0 then parts[1] = string.format("%.0f buckets of water stand in the Resource Storage now.", carried) end
    local gone = #list > 0 and setAside(kind, list) or {}
    if #gone > 0 then parts[#parts + 1] = string.format("%s went out. If you miss it, press F7 at the storage within %.0f days.", listText(gone), UNDO_DAYS) end
    saved["done/" .. kind] = number("clock")
    closeQuestion()
    return #parts > 0 and "Good. " .. table.concat(parts, " ") or "It is gone already."
end

-- What it is about: list of { name, text }.
local function pageLines()
    local who = Production.speaker or "The village"
    local page = { { name = who, text = string.format("The %s is full, there is no room for %s.", TITLE[saved.openKind], saved.openFor or "new things") } }
    if number("openWater") > 0 then
        page[#page + 1] = { name = "Carry over", text = string.format("%.0f buckets of water into the Resource Storage. Nothing is lost.", number("openWater")) }
    end
    for _, entry in ipairs(stored("open")) do
        local info = World.item(entry.item)
        page[#page + 1] = { name = "Throw out", text = string.format("%.0f %s, %.0f kg (%s)", entry.count, word(entry.item), entry.count * (info and info.weight or 0),
            tostring(saved["why/" .. entry.item] or "there is plenty")) }
    end
    if #stored("open") > 0 then page[#page + 1] = { name = "Changed your mind?", text = string.format("You can have it back for %.0f days.", UNDO_DAYS) } end
    return page
end

local function openPage()
    local page = pageLines()
    page[#page + 1] = { name = "Your choice", text = "F7 = yes, F6 = no" }
    pageUntil = ticks + PAGE_STAYS
    Game.openPage(page)
end

-- Hands the question to the window. It stands below the quests until it is answered.
local function askInWindow()
    isAsked = true
    local who = Production.speaker or "The village"
    Ui.ask({ id = "clearout", title = who .. " needs your opinion", speaker = Production.speaker, lines = pageLines(),
        choices = { { id = "yes", text = "Yes, do it" }, { id = "no", text = "No, leave it" } },
        answer = function(choice)
            if choice == "yes" then return ClearOut.agree() end
            Core.log("CLEAR you said no")
            closeQuestion()
            return "Then everything stays where it is."
        end })
end

-- F6 while the page is open: no. Returns false when there is no page, so F6 does what it always does.
function ClearOut.refuse()
    if not pageUntil or not isOpen() then return false end
    Core.log("CLEAR you said no")
    closeQuestion()
    say("Then everything stays where it is.")
    return true
end

-- For the favour menu: our choice while a question is open, or nil.
function ClearOut.choice()
    return isOpen() and Production.isOn() and "Make room in the storage, then." or nil
end

local function isAtStorage()
    for _, kind in ipairs({ "food", "resource" }) do
        for _, storage in ipairs(World.storageBuildings(kind)) do
            if World.metersToPlayer(storage.building) < NEAR then return true end
        end
    end
    return false
end

-- F7. Returns true when it was meant for us: a question is open, or something is set aside and you stand next to a storage.
function ClearOut.key()
    if not Ui and isOpen() and Production.isOn() then
        if pageUntil then say(ClearOut.agree()) else openPage() end
        return true
    end
    if #stored("aside") == 0 or not isAtStorage() then return false end
    if not pending or os.time() - pending > SECONDS then
        pending = os.time()
        say("Press F7 again and I bring back " .. listText(stored("aside")) .. ".")
        return true
    end
    pending = nil
    local back, isLeft = bringBack()
    say(#back == 0 and "There is no room to bring it back yet." or
        listText(back) .. " are back." .. (isLeft and " There is no room for the rest yet." or " I won't touch them again."))
    return true
end

---------------------------------------------------------------- called by main.lua
function ClearOut.worldLoaded()
    saved, jobs, hours, pending, lastNote, pageUntil = Core.village("clearout"), {}, 0, nil, {}, nil
    isAsked = false
    Game.forget()
end

function ClearOut.newDay()
    saved.clock, saved.ledger = number("clock") + 1, nil
    if saved.asideUntil and number("clock") > number("asideUntil") then
        local list = stored("aside")
        if #list > 0 then Core.log("CLEAR gone for good: " .. listText(list)) end
        forget("aside")
        saved.asideUntil = nil
    end
    keep()
end

function ClearOut.newHour(time)
    hours = hours + 1
    Goods.giveOwed(saved)
    if not saved.ledger and time.hour >= LEDGER_HOUR then
        saved.ledger = "1"
        writeLedger()
        keep()
    end
    if not Production.isOn() or hours <= HOURS_AFTER_LOADING or #jobs > 0 then return end
    if MODE ~= "log" then returnWater(readVillage(time)) end
    for _, kind in ipairs({ "food", "resource" }) do
        local storage = World.storage(kind)
        local isDone = saved["done/" .. kind] and number("done/" .. kind) == number("clock")
        if storage and storage.weight >= storage.limit * Plan.FULL and not isDone and not (isOpen() and saved.openKind == kind) then start(kind, time) end
    end
end

function ClearOut.tick()
    ticks = ticks + 1
    if ticks % 5 == 0 and Ui then
        if isOpen() and Production.isOn() then
            if not isAsked then askInWindow() end
        elseif isAsked then
            isAsked = false
            Ui.withdraw("clearout")
        end
    elseif ticks % 5 == 0 then
        if isOpen() and Production.isOn() then
            Game.showEntry((Production.speaker or "The village") .. " needs your opinion", "Press F7 to decide")
        else Game.hideEntry() end
        if pageUntil and (ticks > pageUntil or not isOpen()) then
            pageUntil = nil
            Game.closePage()
        elseif pageUntil then Game.keepPage() end
    end
    local job = table.remove(jobs, 1)
    if job then job() end
end

function ClearOut.stop()
    jobs, pageUntil, isAsked = {}, nil, false
    if Ui then Ui.withdraw("clearout") end
    Game.closePage()
    Game.hideEntry()
end

function ClearOut.summary()
    local aside, open = stored("aside"), stored("open")
    return string.format("%s, set aside: %s, question: %s, test: %s, water carried over: %.0f", MODE, #aside > 0 and listText(aside) or "nothing",
        isOpen() and listText(open) .. string.format(" and %.0f buckets", number("openWater")) or "none", tostring(saved.tested or "not yet"), number("carried"))
end

return ClearOut
