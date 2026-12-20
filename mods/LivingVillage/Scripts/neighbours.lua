-- The neighbours' year: every other village is struggling, fine or doing well. Its merchants' purses and goods follow that, you help by
-- selling what is missing there, and good friends send something when things go wrong in your village.
--
-- neighbours_mode: off and log = nothing in the game is changed, log also writes down what would happen. test = tries the changes on one
-- merchant and puts them back. real = the full thing, but bags only after the test has passed.
-- Switching back to off or log also puts back what real has changed in the bags.
local Core = require("core")
local World = require("world")
local Goods = require("goods")
local Plan = require("neighbours_plan")
local Game = require("neighbours_game")

local Neighbours = { name = "Neighbours" }

local TICKS_PER_STEP = 5
local MORNING = 8
local LONGEST_TURN = 10 -- days
local WAIT_FOR_NEW_GOODS = 6 -- hours after the start of a season
local HOURS_BETWEEN_SCANS = 6
local GIFT_AFTER = 20 -- hours
local GIFT_TRIES = 3
local NEWS_HOURS = 72
local REAL_FOOD_SHORTAGE = 3 -- the worst step in hardtimes.needs

local mode = Core.text("neighbours_mode", "log")
if mode ~= "off" and mode ~= "test" and mode ~= "real" then mode = "log" end

-- Comes back with the save. clock = hours, turn and season of the last card, waited, fresh = the game has filled the bags since then, seenIn = season of the last look,
-- v/<village>/<field> = see FIELDS, name/<village>, seen/<merchant> = mark of the bag at the last look, as/<merchant> = what the bag
-- looks like, did/<merchant>/<item> = pieces we added or took, had/<merchant>/<item> = pieces when the bad time began,
-- thanked/<village>, news, newsKind and newsAt, bad/<kind> = when a gift can come, tries/<kind>, was/<kind> = this trouble is already known
local saved = {}
local results = Core.store("neighbours_tests") -- coins, goods = "passed" or "failed"
local FIELDS = { "state", "word", "deck", "poorFor", "help", "friend", "lack", "plenty" }

local villages, jobs, lastTime, ticks, scannedAt = {}, {}, nil, 0, nil
local changed, looked = 0, 0
local isReady, hasLooked = false, false
local test -- the running test, see below
local nextHour

---------------------------------------------------------------- small helpers
local function mayChangeBags()
    return mode == "real" and results.coins == "passed" and results.goods == "passed"
end

local function ask(file, fn)
    local ok, module = pcall(require, file)
    if not ok or type(module) ~= "table" or not module[fn] then return nil end
    return Core.try(function() return module[fn]() end, "ask " .. file)
end

local function keys(prefix)
    local list = {}
    for key in pairs(saved) do
        if key:sub(1, #prefix) == prefix then list[#list + 1] = key end
    end
    table.sort(list)
    return list
end

local function say(text)
    if mode == "real" then Core.say(text, "News from the valley", "news") else Core.log("NEIGHBOURS would say: " .. text) end
end

local function priceOf(item)
    local info = World.item(item)
    return info and info.price or 0
end

local function store(village)
    for _, field in ipairs(FIELDS) do saved["v/" .. village.id .. "/" .. field] = village[field] end
end

-- Joins what we found in the game with what we know from the save.
local function takeOver()
    local you = World.place((World.player()))
    villages = {}
    for _, found in ipairs(Game.villages) do
        local village = { id = found.id, vendors = found.vendors, kinds = found.kinds, place = found.place, metres = you and World.metres(you, found.place) or 0,
            name = saved["name/" .. found.id] or "the village of " .. found.vendors[1].name }
        for _, field in ipairs(FIELDS) do village[field] = saved["v/" .. found.id .. "/" .. field] end
        villages[#villages + 1] = village
    end
    isReady = #villages > 0
end

local function learnNames()
    for _, village in ipairs(villages) do
        if not saved["name/" .. village.id] then
            local names, count = Game.mapNames()
            if not names then return end
            local parts = {}
            for id, name in pairs(names) do
                saved["name/" .. id], parts[#parts + 1] = name, id .. " = " .. name
            end
            for _, other in ipairs(villages) do other.name = saved["name/" .. other.id] or other.name end
            table.sort(parts)
            Core.log(string.format("NEIGHBOURS names from the map, %.0f of them: %s", count, table.concat(parts, ", ")))
            return
        end
    end
end

---------------------------------------------------------------- what the player has brought
local function piecesOf(vendor, kind, prefix)
    local list = {}
    for _, item in ipairs(Plan.KINDS[kind].items) do
        if prefix then list[item] = saved[prefix .. vendor.id .. "/" .. item] else list[item] = Game.count(vendor.npc, item) end
    end
    return list
end

-- Adds up over all merchants of the village. Called one merchant at a time.
local function countHelp(village, vendor)
    if village.word ~= Plan.POOR or not saved["had/" .. vendor.id] then return 0 end
    return Plan.worth(piecesOf(vendor, village.lack, "had/"), piecesOf(vendor, village.lack), priceOf)
end

local function finishHelp(village, worth)
    local help = Plan.help(worth)
    if help <= (village.help or 0) then return end
    village.friend = math.min(Plan.MOST_FRIENDSHIP, (village.friend or 0) + help - (village.help or 0))
    village.help = help
    store(village)
    Core.log(string.format("NEIGHBOURS you helped %s with %s worth %.0f coins: help %.1f, friendship %.1f", village.name, Plan.word(village.lack), worth, help, village.friend))
    if not saved["thanked/" .. village.id] then
        saved["thanked/" .. village.id] = 1
        say(string.format("Thank you for the %s. %s won't forget it.", Plan.word(village.lack), Plan.capital(village.name)))
    end
end

-- From now on everything more than this counts as help.
local function noteStock(village, vendor)
    for _, key in ipairs(keys("had/" .. vendor.id)) do saved[key] = nil end
    if village.word ~= Plan.POOR then return end
    saved["had/" .. vendor.id] = 1
    for item, count in pairs(piecesOf(vendor, village.lack)) do saved["had/" .. vendor.id .. "/" .. item] = count end
end

---------------------------------------------------------------- the bags
local function undoOne(vendor, key)
    local item, difference = key:match("([^/]+)$"), saved[key]
    if difference > 0 then difference = math.min(difference, Game.count(vendor.npc, item)) end
    local done = difference == 0 and 0 or Game.change(vendor.npc, item, -difference)
    if done ~= -difference then Core.log(string.format("NEIGHBOURS %s: wanted to put back %.0f %s, it was %.0f", vendor.name, -difference, item, done)) end
    saved[key] = nil
end

local function changeOne(village, vendor, item)
    local key = "did/" .. vendor.id .. "/" .. item
    local difference = Plan.difference(village.word, item, Game.count(vendor.npc, item))
    if saved[key] or difference == 0 then return end
    local done = Game.change(vendor.npc, item, difference)
    saved[key] = done ~= 0 and done or nil
    if done ~= difference then Core.log(string.format("NEIGHBOURS %s: wanted %.0f %s, it was %.0f", vendor.name, difference, item, done)) end
end

-- One small step for a merchant whose bag doesn't fit the village yet. Returns true when there is more to do.
-- Every piece is written down at once, so it can stop anywhere.
local function fitBag(village, vendor)
    local wanted = mayChangeBags() and Plan.look(village) or Plan.FINE
    local now = saved["as/" .. vendor.id] or Plan.FINE
    if now == wanted or not Game.mayChange(vendor.npc) then return false end
    if now ~= "working on " .. wanted then
        local key = keys("did/" .. vendor.id .. "/")[1]
        if key then
            undoOne(vendor, key)
            return true
        end
        saved["as/" .. vendor.id] = wanted ~= Plan.FINE and "working on " .. wanted or nil
        if wanted == Plan.FINE then saved["seen/" .. vendor.id] = Game.mark(vendor.npc) end
        return wanted ~= Plan.FINE
    end
    local items = { "Coin" }
    for _, item in ipairs(Plan.KINDS[village.lack or village.plenty].items) do items[#items + 1] = item end
    vendor.next = (vendor.next or 0) + 1
    if items[vendor.next] then
        changeOne(village, vendor, items[vendor.next])
        return true
    end
    vendor.next = nil
    saved["as/" .. vendor.id], saved["seen/" .. vendor.id] = wanted, Game.mark(vendor.npc)
    noteStock(village, vendor)
    Core.log(string.format("NEIGHBOURS %s of %s now has a bag for a village that is %s, %.0f coins", vendor.name, village.name, wanted, Game.count(vendor.npc, "Coin") / 10))
    return false
end

---------------------------------------------------------------- a new turn
local function add(job) jobs[#jobs + 1] = job end

local function daysPerSeason()
    local days = Core.try(function() return Core.first("GS_GameState_C").DaysPerSeason end)
    return days and days > 0 and days or 3
end

local function turnOf(time)
    local days = daysPerSeason()
    local turns = math.max(1, math.floor(days / LONGEST_TURN))
    return string.format("%.0f/%.0f", time.season, math.min(turns, math.floor((math.max(1, time.day) - 1) / (days / turns)) + 1))
end

local function newTurn(time, turn)
    local news, kind = Plan.turn(villages, math.random)
    local words = {}
    for _, village in ipairs(villages) do
        store(village)
        saved["thanked/" .. village.id] = nil
        words[#words + 1] = string.format("%s %s (%.0f%s)", village.name, Plan.look(village), village.state, (village.friend or 0) > 0 and string.format(", friend %.0f", village.friend) or "")
        for _, vendor in ipairs(village.vendors) do add(function() noteStock(village, vendor) end) end
    end
    saved.turn, saved.season, saved.waited, saved.fresh = turn, time.season, nil, nil
    Core.log("NEIGHBOURS turn " .. turn .. ": " .. table.concat(words, ", "))
    if news then
        saved.news, saved.newsKind, saved.newsAt = Plan.capital(news), kind, saved.clock
        say(saved.news)
    end
end

-- The game fills the bags at the start of a season. Our changes have to come after that.
local function isTurnDue(time, turn)
    if saved.turn == turn or time.hour < MORNING then return false end
    if saved.season == nil or saved.season == time.season or saved.fresh then return true end
    saved.waited = (saved.waited or 0) + 1
    if saved.waited <= WAIT_FOR_NEW_GOODS then return false end
    Core.log("NEIGHBOURS the merchants got nothing new with this season, I go on without")
    return true
end

---------------------------------------------------------------- gifts
-- For events.lua and others: kind = "fire" or "hunger". A good friend sends something the next day.
function Neighbours.badEvent(kind)
    if not Plan.GIFTS[kind] or not saved.clock or saved["bad/" .. kind] then return end
    saved["bad/" .. kind] = saved.clock + GIFT_AFTER
end

-- Works without the events telling us: something is burnt, or people have nothing to eat.
local function lookForTrouble()
    local fire = Core.enabled("events") and #(ask("events", "damage") or {}) > 0
    local hunger = false
    for _, need in ipairs(Core.enabled("hard_times") and ask("hardtimes", "needs") or {}) do
        hunger = hunger or need.what == "food" and (need.bad or 0) >= REAL_FOOD_SHORTAGE
    end
    for kind, isBad in pairs({ fire = fire, hunger = hunger }) do
        if isBad and not saved["was/" .. kind] then Neighbours.badEvent(kind) end
        saved["was/" .. kind] = isBad and 1 or nil
    end
end

local function sendGifts()
    for kind, gift in pairs(Plan.GIFTS) do
        local due = saved["bad/" .. kind]
        if due and saved.clock >= due then
            local giver, done = Plan.giver(villages), 0
            if giver and mode == "real" then done = Goods.giveToVillage(gift.item, Goods.new(gift.item, gift.count)) end
            saved["tries/" .. kind] = (saved["tries/" .. kind] or 0) + 1
            if done > 0 or not giver or mode ~= "real" or saved["tries/" .. kind] >= GIFT_TRIES then
                saved["bad/" .. kind], saved["tries/" .. kind] = nil, nil
            end
            Core.log(string.format("NEIGHBOURS after the %s: %s, %.0f %s arrived", kind, giver and giver.name .. " helps" or "no village is a good enough friend", done, gift.item))
            if giver and (done > 0 or mode ~= "real") then
                giver.friend = giver.friend - Plan.GIFT_COSTS
                store(giver)
                say(string.format("%s has heard of your trouble and sends %.0f %s. They haven't forgotten your help.", Plan.capital(giver.name), gift.count, gift.word))
            end
        end
    end
end

---------------------------------------------------------------- once an hour, in small steps
-- Right after loading a bag may weigh a little more or less than before, so then only a new season counts.
local function lookAtVendor(vendor, isSame)
    if not Core.isValid(vendor.npc) then return end
    local mark, before = Game.mark(vendor.npc), not isSame and saved["seen/" .. vendor.id]
    if not mark then return end
    if before then looked = looked + 1 end
    if before and before ~= mark then changed = changed + 1 end
    vendor.mark = mark
end

-- More than half of all bags changed within the hour: that was the game, not a player. What we did to them is gone.
local function afterLooking()
    if looked >= 4 and changed * 2 > looked then
        Core.log(string.format("NEIGHBOURS the game has filled the bags: %.0f of %.0f are new", changed, looked))
        saved.fresh = 1
        for _, prefix in ipairs({ "did/", "as/", "had/" }) do
            for _, key in ipairs(keys(prefix)) do saved[key] = nil end
        end
    end
    for _, village in ipairs(villages) do
        for _, vendor in ipairs(village.vendors) do saved["seen/" .. vendor.id], vendor.mark = vendor.mark or saved["seen/" .. vendor.id], nil end
    end
end

local function planHour(time)
    jobs, changed, looked = {}, 0, 0
    if not Game.villages or not scannedAt or saved.clock - scannedAt >= HOURS_BETWEEN_SCANS then
        add(function()
            if not Game.lookAround() then return true end
            scannedAt = saved.clock
            takeOver()
            learnNames()
            local merchants = 0
            for _, village in ipairs(villages) do merchants = merchants + #village.vendors end
            Core.log(string.format("NEIGHBOURS %.0f villages with %.0f merchants", #villages, merchants))
        end)
    end
    add(function()
        local isSame = not hasLooked and saved.seenIn == time.season
        hasLooked, saved.seenIn = true, time.season
        for _, village in ipairs(villages) do
            local worth = 0
            for _, vendor in ipairs(village.vendors) do
                add(function() worth = worth + countHelp(village, vendor) end)
                add(function() lookAtVendor(vendor, isSame) end)
            end
            add(function() finishHelp(village, worth) end)
        end
        add(afterLooking)
        add(function()
            if not isReady then return end
            local turn = turnOf(time)
            if mode ~= "off" then
                if isTurnDue(time, turn) then newTurn(time, turn) end
                lookForTrouble()
                sendGifts()
            end
            if saved.newsAt and saved.clock - saved.newsAt > NEWS_HOURS then saved.news, saved.newsKind, saved.newsAt = nil, nil, nil end
            for _, village in ipairs(villages) do
                for _, vendor in ipairs(village.vendors) do add(function() return Core.isValid(vendor.npc) and fitBag(village, vendor) end) end
            end
        end)
    end)
end

-- One job per call. A job that returns true goes on next time.
local function work()
    local job = jobs[1]
    if not job then return end
    local ok, result = pcall(job)
    if not ok then
        jobs = {}
        error(result, 0)
    end
    if jobs[1] == job and result ~= true then table.remove(jobs, 1) end
end

---------------------------------------------------------------- the test: a few coins and one item, there and back
local function finishTest(why)
    local result = why and "failed: " .. why or "passed"
    Core.log("NEIGHBOURS TEST " .. result)
    Core.save("neighbours_tests")
    test.result, test.steps = result, {}
end

-- Changes one item and back. Puts back what it can when something is wrong.
local function tryChange(what, item, difference)
    local npc = test.vendor.npc
    local before = Game.count(npc, item)
    local done = Core.try(function() return Game.change(npc, item, difference) end, "test " .. what) or 0
    local between = Game.count(npc, item)
    if between ~= before then Core.try(function() Game.change(npc, item, before - between) end, "test " .. what .. ", back") end
    local after = Game.count(npc, item)
    local isFine = done == difference and between == before + difference and after == before
    results[what] = isFine and "passed" or "failed"
    Core.log(string.format("NEIGHBOURS TEST step %s %s: %s had %.0f %s, then %.0f, now %.0f again", what, results[what], test.vendor.name, before, item, between, after))
    return not isFine and what .. " could not be changed and put back" or nil
end

local testSteps = {
    function()
        if not Game.lookAround() then return true end
        scannedAt = saved.clock
        takeOver()
        for _, village in ipairs(villages) do
            for _, vendor in ipairs(village.vendors) do
                for _, item in ipairs(not test.vendor and Game.mayChange(vendor.npc) and not saved["as/" .. vendor.id] and Plan.KINDS[village.kinds[1]].items or {}) do
                    if not test.vendor and Game.count(vendor.npc, "Coin") >= 100 and Game.count(vendor.npc, item) >= 4 then test.vendor, test.item = vendor, item end
                end
            end
        end
        Core.log(string.format("NEIGHBOURS TEST step find %s: %.0f villages, I try it with %s, %s", test.vendor and "passed" or "failed", #villages,
            test.vendor and test.vendor.name or "nobody", test.vendor and test.vendor.category or "no merchant can be read"))
        return false, not test.vendor and "no merchant found" or nil
    end,
    function() return false, tryChange("coins", "Coin", -50) end,
    function() return false, tryChange("coins", "Coin", 50) end,
    function() return false, tryChange("goods", test.item, -2) end,
    function() return false, tryChange("goods", test.item, 2) end,
    function()
        saved["seen/" .. test.vendor.id] = Game.mark(test.vendor.npc)
        learnNames()
        local names = {}
        for _, village in ipairs(villages) do names[#names + 1] = string.format("%.0f = %s%s", village.id, village.name, saved["name/" .. village.id] and "" or " (no name yet)") end
        Core.log("NEIGHBOURS TEST villages: " .. table.concat(names, ", ") .. " | " .. Game.nameClues())
    end,
}

function Neighbours.startTest()
    if test and not test.result then return end
    Core.log("NEIGHBOURS TEST starts")
    test, jobs = { steps = {} }, {}
    Game.forget()
    for index, step in ipairs(testSteps) do test.steps[index] = step end
end

-- nil = still running or never started
function Neighbours.testResult()
    return test and test.result or nil
end

local function testStep()
    local ok, isRunning, why = pcall(test.steps[1])
    if not ok then finishTest(tostring(isRunning)); return end
    if isRunning == true then return end
    table.remove(test.steps, 1)
    if why or #test.steps == 0 then finishTest(why) end
end

---------------------------------------------------------------- called by main.lua
local function passed(now)
    local last = lastTime
    lastTime = { exact = now.exact, day = now.day, season = now.season }
    if not last then return 0 end
    local days = now.season ~= last.season and 1 or now.day - last.day
    return math.max(0, math.min(now.exact - last.exact + 24 * days, 48))
end

function Neighbours.worldLoaded()
    saved = Core.village("neighbours")
    saved.clock = saved.clock or 0
    villages, jobs, lastTime, ticks, scannedAt, nextHour, isReady, hasLooked = {}, {}, nil, 0, nil, nil, false, false
    test = nil
    Game.forget()
    Core.log(string.format("NEIGHBOURS mode %s, coins=%s goods=%s, turn %s, %.0f changed bags", mode, tostring(results.coins), tostring(results.goods), tostring(saved.turn), #keys("as/")))
    if mode == "real" and not mayChangeBags() then Core.log("NEIGHBOURS the test has not passed, so the merchants' bags stay as they are") end
    if mode == "test" and not (results.coins == "passed" and results.goods == "passed") then Neighbours.startTest() end
    nextHour = World.time()
end

function Neighbours.newHour(time)
    nextHour = time
end

function Neighbours.tick()
    ticks = ticks + 1
    if test and not test.result then
        if ticks % TICKS_PER_STEP == 0 then testStep() end
        return
    end
    if ticks % TICKS_PER_STEP == 0 then
        local time = World.time()
        if time then saved.clock = saved.clock + passed(time) end
    end
    -- Off only has work when there is something to put back.
    if nextHour and #jobs == 0 and (mode ~= "off" or next(saved) and #keys("as/") > 0) then
        local time = nextHour
        nextHour = nil
        planHour(time)
    end
    work()
end

-- The bags stay as they are. They go back with the next season, or with neighbours_mode = off or log.
function Neighbours.stop()
    jobs, nextHour = {}, nil
    if test and not test.result then finishTest("stopped") end
end

function Neighbours.summary()
    if not isReady then return "Nothing is known about the neighbours yet." end
    local poor, rich = {}, {}
    for _, village in ipairs(villages) do
        if village.word == Plan.POOR then poor[#poor + 1] = village.name elseif village.word == Plan.RICH then rich[#rich + 1] = village.name end
    end
    return string.format("%.0f villages. Struggling: %s. Doing well: %s.", #villages, #poor > 0 and table.concat(poor, ", ") or "nobody", #rich > 0 and table.concat(rich, ", ") or "nobody")
end

---------------------------------------------------------------- for other modules. Only in real, so nobody hears about things that didn't happen
-- One line per village with something to tell, for the needs page: { name, text }
function Neighbours.lines()
    return mode == "real" and isReady and Plan.lines(villages) or {}
end

-- For conversations, same form as furnishing.facts: the flag is "valleygood" or "valleybad"
function Neighbours.facts()
    if mode ~= "real" or not saved.news or not saved.newsKind then return {} end
    return { { flag = "valley" .. saved.newsKind, topic = "the news from the other villages", text = saved.news } }
end

-- Guests at the stalls, 1 = normal. For economy.lua
function Neighbours.guests()
    return mode == "real" and isReady and Plan.guests(villages) or 1
end

-- For merchants.lua: { name, word, lack, plenty, friend }, or nil
function Neighbours.village(id)
    for _, village in ipairs(villages) do
        if village.id == id then return village end
    end
    return nil
end

return Neighbours
