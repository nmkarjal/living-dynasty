-- People make their homes nicer: a shelf, a candlestick, a better bed, bought with their own money from your storage.
--
-- A household has a taste that is drawn once and stays. Once a day it thinks: the next wish is a weighted draw from that taste. Food,
-- firewood and a first set of clothes come first, and nothing is taken that buildings or tools need. What you put up or choose yourself
-- is never touched, the outside walls and your own house neither. Change or take away something they bought, and that place stays yours.
--
-- furnishing_mode = log (default): everything is worked out and written down, nothing changes.
-- furnishing_mode = test: tries a shelf, a candlestick and other versions of bed, fireplace and chest in one house, then puts it all back.
-- furnishing_mode = real: the full thing. Needs economy_mode = real, because that is where people's money is, and a passed test.
local Core = require("core")
local World = require("world")
local Demand = require("demand")
local Goods = require("goods")
local Stalls = require("economy_game") -- only to know when the game was saved last
local Plan = require("furnishing_plan")
local Game = require("furnishing_game")

local Furnishing = { name = "Homes" }

local MODE = Core.text("furnishing_mode", "log")
local KEEP = math.max(0, Core.number("furnishing_keep", 10)) -- pieces of every material that always stay in the storage
local KEEP_METAL = 2
local MOST_LIGHTS = math.max(0, Core.number("furnishing_lights", 40)) -- candlesticks all households together may buy
local METAL = { Iron = true, Copper = true, Bronze = true, Tin = true }
local BURNS = { Log = true, Plank = true, Stick = true }
local TOOL_DAYS = math.max(1, Core.number("tool_days", 7))
local MORNING, EVENING = 8, 20 -- in between, every household has its own hour for thinking
local FIRST_WAIT = 10 -- the first wish comes true after 1 to this many days, so a village never changes all at once
local CHANGE_OF_MIND = 15 -- days
local PEOPLE_PER_TICK = 8
local ON_THE_LIST = 3 -- wishes whose material is asked for at the same time
local UNSEEN, CLOSE, PATIENCE = 30, 12, 600 -- metres, metres, and seconds after which being closer is fine too
local CALM = 3 -- seconds without a save before anything is booked
local NEWS_DAYS = 3
local MOST_FAILURES = 2

-- Belongs to the save: days (counter), today (bought today), head/<house>, with/<house> (who lived there), taste/<person>, ready/<house> (day),
-- seen/<house> (day), wish/<house> = "<place>|<piece>|<kind>|<day>", last/<house> (kind), got/<house>/<place> = "<piece>|<wall>|<day>" (theirs),
-- no/<house>/<place> (yours), news/<house> = "<day>|<kind>", spent/<person> (trial only), owed/ and fresh/ (see goods.lua)
local saved = {}
local records = {} -- the got/ and no/ lines again, by house, because searching all lines takes long in a big village

local real, broken, failures = false, false, 0
local jobs, ticks = {}, 0 -- one job per tick. A job that returns true is not finished yet
local census, lookedOn = nil, nil -- { households = { [house] = ... }, count, lights, hasMoney, clothesAreSold, toolsAreShort }
local orders, taken, listed, waits, fresh = {}, {}, {}, {}, {}
local lastSave, calmSince = nil, 0

-- What the test found out. Only ways that worked are used: wall and swap = name of the way, passed/<what> = yes or no, finished, pawn, and
-- while something hangs there up/<house>/<place> = "<before>|<piece>".
local tests = Core.store("furnishing_tests")

---------------------------------------------------------------- small helpers
local function ask(file, fn)
    local ok, module = pcall(require, file)
    if not ok or not module or not module[fn] then return nil end
    return Core.try(function() return module[fn]() end, "ask " .. file)
end

-- The economy module, if it is there at all.
local function economy()
    if not Core.enabled("economy") then return nil end
    local ok, module = pcall(require, "economy")
    return ok and module or nil
end

local function canPay()
    local module = economy()
    return module ~= nil and module.pay ~= nil and Core.text("economy_mode", "log") == "real"
end

-- { coins, wage, clothes } of somebody, or nil while there is no economy.
local function purseOf(id, lacks)
    local module = economy()
    return module and module.person and Core.try(function() return module.person(id, lacks == true) end) or nil
end

local function coinsOf(id, purse)
    return math.max(0, (purse and purse.coins or 0) - (real and 0 or saved["spent/" .. id] or 0))
end

local function stamp(time)
    return time.season * 1000 + time.day
end

local function priceOf(item)
    local info = World.item(item)
    return info and info.price
end

local function split(text, count)
    local parts = {}
    for part in (tostring(text) .. "|"):gmatch("([^|]*)|") do parts[#parts + 1] = part end
    return #parts >= count and parts or nil
end

local function recordsOf(house)
    records[house] = records[house] or { got = {}, no = {} }
    return records[house]
end

local function record(what, house, key, value)
    saved[what .. "/" .. house .. "/" .. key] = value
    recordsOf(house)[what][key] = value
end

local function readRecords()
    records = {}
    for key, value in pairs(saved) do
        local what, house, place = key:match("^(%w+)/([^/]+)/([^/]+)$")
        if what == "got" or what == "no" then recordsOf(house)[what][place] = value end
    end
end

local function bought()
    local count, lights = 0, 0
    for _, entry in pairs(records) do
        for _, value in pairs(entry.got) do
            count = count + 1
            if tostring(value):find("^Candlestick") then lights = lights + 1 end
        end
    end
    return count, lights
end

---------------------------------------------------------------- material
-- What we may take of an item: never what others have asked for, never the last pieces, no metal while tools run out, no wood while firewood does.
local function free(item)
    if METAL[item] and census and census.toolsAreShort or BURNS[item] and Demand.firewoodShort then return 0 end
    local others = math.max(0, (Demand.all()[item] or 0) - (listed[item] or 0))
    return World.stock(item) - others - (METAL[item] and KEEP_METAL or KEEP) - (taken[item] or 0)
end

local function missingFor(cost)
    for _, need in ipairs(cost) do
        if free(need.item) < need.count then return need.item end
    end
    return nil
end

-- Material for homes goes on the village's list only when a household can pay for it, and only for the first few.
local function askForMaterial()
    if not real then return end
    local waiting, items, isNew = {}, {}, false
    for house, wait in pairs(waits) do
        if wait.why == "material" then waiting[#waiting + 1] = { house = house, since = wait.since, cost = wait.cost } end
    end
    table.sort(waiting, function(a, b)
        if a.since ~= b.since then return a.since < b.since end
        return a.house < b.house
    end)
    for index = 1, math.min(#waiting, ON_THE_LIST) do
        for _, need in ipairs(waiting[index].cost) do items[need.item] = (items[need.item] or 0) + need.count end
    end
    for item, count in pairs(items) do isNew = isNew or count > (listed[item] or 0) end
    listed = items
    Demand.set("furnishing", items, isNew)
end

---------------------------------------------------------------- who lives where, a few people per tick
-- Forgets houses that are gone and people who left. Not when the lists look incomplete, because nothing of this can be read again.
local function tidyUp()
    local exists, count = {}, 0
    for _, building in ipairs(World.buildings()) do exists[World.buildingId(building)], count = true, count + 1 end
    for id in pairs(census.households) do
        if not exists[id] then return end
    end
    if count == 0 or census.unreadable then return end
    for key in pairs(saved) do
        local what, id = key:match("^(%w+)/([^/]+)")
        if what == "taste" or what == "spent" then
            if not census.people[id] then saved[key] = nil end
        elseif what and what ~= "owed" and what ~= "fresh" and not exists[id] then
            saved[key], records[id] = nil, nil
        end
    end
end

local function finishCensus(yours)
    local homes, count = {}, 0
    for id, house in pairs(census.found) do
        if not yours[id] and not house.isYours and #house.members > 0 then homes[id], count = house, count + 1 end
    end
    census.households, census.count, census.found = homes, count, nil
    for id in pairs(waits) do
        if not homes[id] then waits[id] = nil end
    end
    for _, tool in ipairs(ask("production", "tools") or {}) do census.toolsAreShort = census.toolsAreShort or tool.days < TOOL_DAYS end
    tidyUp()
    local _, lights = bought()
    census.lights = lights
end

local function countPerson(person)
    census.people[person.id] = true
    local purse = purseOf(person.id, person.lacks)
    census.hasMoney = census.hasMoney or purse ~= nil
    if purse and purse.clothes > 0 then census.clothesAreSold = true end
    if not person.house then return end
    local house = census.found[person.houseId] or { id = person.houseId, building = person.house, members = {} }
    census.found[person.houseId] = house
    house.isYours, house.lacks = house.isYours or person.isYours, house.lacks or person.lacks
    if person.age < Plan.GROWN_UP then return end
    house.members[#house.members + 1] = { id = person.id, name = person.name, age = person.age, clothes = purse and purse.clothes or 0, wage = purse and purse.wage or 0,
        coins = coinsOf(person.id, purse) }
end

local function countPeople()
    for _ = 1, PEOPLE_PER_TICK do
        census.position = census.position + 1
        local npc = census.queue[census.position]
        if not npc then return false end
        local person = Core.isValid(npc) and Core.try(function() return Game.person(npc) end, "look at a villager")
        if person then countPerson(person) else census.unreadable = true end
    end
    return true
end

---------------------------------------------------------------- a household and its home
local function nameOf(house)
    for _, member in ipairs(house.members) do
        if member.id == saved["head/" .. house.id] then return member.name end
    end
    return house.members[1].name
end

-- Whose taste counts here. New people bring their own, whatever the last ones hung up stays.
local function settle(house)
    local id, known, names = house.id, {}, {}
    for person in tostring(saved["with/" .. id] or ""):gmatch("[^ ]+") do known[person] = true end
    local before = saved["head/" .. id]
    local head, isNew = Plan.head(house.members, known, before)
    if not isNew and before and not saved["taste/" .. head] then saved["taste/" .. head] = saved["taste/" .. before] end -- somebody stayed, and so does the taste
    if not Plan.taste(tostring(saved["taste/" .. head])) then saved["taste/" .. head] = Plan.newTaste(math.random) end
    if isNew then
        for _, key in ipairs({ "wish", "last", "news" }) do saved[key .. "/" .. id] = nil end
        saved["ready/" .. id] = saved.days + 1 + math.floor(math.random() * FIRST_WAIT)
    end
    for index, member in ipairs(house.members) do names[index] = member.id end
    saved["head/" .. id], saved["with/" .. id] = head, table.concat(names, " ")
    return Plan.taste(saved["taste/" .. head])
end

-- Compares our notes with what really hangs there. Returns all places by key, with theirs and yours set.
local function compare(house, home)
    local all, notes = {}, recordsOf(house.id)
    for _, list in ipairs({ home.walls, home.furniture }) do
        for _, entry in ipairs(list) do all[entry.key] = entry end
    end
    for key, value in pairs(notes.got) do
        local entry, note = all[key], split(value, 3)
        local piece = note and (tonumber(note[1]) or note[1])
        if not note or entry and entry.class ~= note[2] then
            record("got", house.id, key, nil) -- you built another wall there
        elseif entry and entry.now == piece then
            entry.theirs = true
        elseif entry and not real and Plan.isOpen(entry) then
            entry.now, entry.theirs = piece, true -- in the trial it only exists on paper
        elseif entry then
            record("got", house.id, key, nil)
            record("no", house.id, key, 1)
            Core.log(string.format("FURNISH %s: you changed their %s at %s, so that place is yours", house.id, note[1], key))
        end
    end
    for key in pairs(notes.no) do
        if all[key] then all[key].yours = true end
    end
    return all
end

-- What Plan needs to know about a home.
local function describe(home, all)
    local view = { openings = {}, walls = 0, used = 0, lights = home.lights, curtain = nil }
    for _, entry in ipairs(home.walls) do
        if entry.kind == "curtain" then
            if entry.now ~= Plan.EMPTY then view.curtain = entry.now end
        elseif entry.kind ~= "door" then
            view.walls = view.walls + 1
            if entry.now ~= Plan.EMPTY then view.used = view.used + 1 end
        end
        if entry.theirs and entry.now == "Candlestick" and not real then view.lights = view.lights + 1 end
    end
    for _, entry in pairs(all) do
        if not entry.yours and not entry.theirs and Plan.isOpen(entry) then view.openings[#view.openings + 1] = entry end
    end
    table.sort(view.openings, function(a, b) return a.key < b.key end)
    return view
end

-- What a piece costs, or nil when it can't be had. Remembers when something was locked, so you can be told.
local function offerer(house)
    return function(opening, piece)
        local cost
        if type(piece) == "number" then
            local isGuess
            cost, isGuess = Game.variantCost(opening.row, piece)
            if real and (isGuess or tests["passed/swap"] ~= "yes") then return nil end
        else
            if real and (tests["passed/shelf"] ~= "yes" or Plan.kindOf(piece) == "light" and tests["passed/light"] ~= "yes") then return nil end
            if Game.isLocked(piece) then house.locked = true; return nil end
            cost = Game.piece(piece).cost
        end
        local price = cost and Plan.price(cost, priceOf)
        return price and { cost = cost, price = price } or nil
    end
end

-- Everything that belongs to a purchase once it is done.
local function note(house, taste, option)
    local id = house.id
    record("got", id, option.key, string.format("%s|%s|%.0f", tostring(option.piece), option.class, saved.days))
    saved["last/" .. id], saved["wish/" .. id] = option.kind, nil
    saved["news/" .. id] = string.format("%.0f|%s", saved.days, option.kind)
    saved["ready/" .. id] = saved.days + Plan.restDays(taste, math.random)
    saved.today = (saved.today or 0) + 1
    if option.kind == "light" then census.lights = census.lights + 1 end
    waits[id] = nil
    fresh[#fresh + 1] = { name = nameOf(house), kind = option.kind }
end

-- Why a wish can't come true today, or nil.
local function obstacle(house, option)
    if house.lacks then return "they go without food, water or firewood" end
    if not census.hasMoney then return "nobody has money yet" end
    if option.price > option.now then return "money" end
    if missingFor(option.cost) then return "material" end
    if saved.days < (saved["ready/" .. house.id] or 0) then return "resting" end
    if (saved.today or 0) + #orders >= Plan.perDay(census.count) then return "enough for today" end
    return nil
end

local WHY = {
    money = function(_, option) return string.format("saving, %.0f of %.0f coins", option.now, option.price) end,
    material = function(_, option) return "not enough " .. Plan.word(missingFor(option.cost) or "material") end,
    resting = function(house) return string.format("ready on day %.0f, today is day %.0f", saved["ready/" .. house.id], saved.days) end,
}

-- Keeps the wish from before while it makes sense, or finds a new one.
local function findWish(house, options, taste, now, later)
    local id = house.id
    local wish, option = split(saved["wish/" .. id], 4), nil
    if wish then option = Plan.find(options, wish[1], tonumber(wish[2]) or wish[2]) end
    if not census.hasMoney then later = math.huge end -- the trial still shows what they would like
    if option and (saved.days - tonumber(wish[4]) > CHANGE_OF_MIND or option.price > later) then option = nil end
    if option then return option, tonumber(wish[4]) end
    option = Plan.wish(options, taste, saved["last/" .. id], now, later, math.random)
    saved["wish/" .. id] = option and string.format("%s|%s|%s|%.0f", option.key, tostring(option.piece), option.kind, saved.days) or nil
    return option, saved.days
end

-- Once a day for every household: look at the home, find or keep a wish, and see if it can come true.
local function think(house)
    if not Core.isValid(house.building) or not Game.isHouse(house.building) then return end
    local started, id = os.clock(), house.id
    saved["seen/" .. id], house.locked = saved.days, false
    local taste, home = settle(house), Game.home(house.building)
    local all = compare(house, home)
    local view = describe(home, all)
    local now, later = Plan.budget(house.members, taste, census.clothesAreSold)
    local options, refused = Plan.options(view, taste, census.lights < MOST_LIGHTS, offerer(house))
    local option, since = findWish(house, options, taste, now, later)

    local who = string.format("FURNISH %s (%s, %.0f grown-ups) %s, %.0f decorations, %.0f of %.0f inner walls used", nameOf(house), id, #house.members, taste.words, home.pieces,
        view.used, view.walls)
    if home.unsafe > 0 then who = who .. string.format(", %.0f places left alone because they could be outside", home.unsafe) end
    if not option then
        waits[id] = { why = house.locked and "locked" or "nothing", since = saved.days }
        Core.log(string.format("%s: no wish, %.0f pieces can't be had%s", who, refused, house.locked and ", some have to be unlocked" or ""))
        return
    end
    option.now, option.class = now, all[option.key].class
    local why = obstacle(house, option)
    waits[id] = why and { why = why, since = since, cost = option.cost, kind = option.kind, name = nameOf(house), lacks = why == "material" and missingFor(option.cost) or nil } or nil
    Core.log(string.format("%s: wants %s (%s at %s), %s = %.0f coins. %s [%.1f ms]", who, Plan.thing(option.kind), tostring(option.piece), option.key, Plan.costText(option.cost), option.price,
        why and "Waits: " .. (WHY[why] and WHY[why](house, option) or why) or real and "Gets it today" or "Would get it today", (os.clock() - started) * 1000))
    if why then return end
    if real then
        orders[#orders + 1] = { house = house, taste = taste, option = option, waited = 0 }
        return
    end
    -- The trial: only on paper.
    for _, part in ipairs(Plan.bill(house.members, option.price, census.clothesAreSold) or {}) do
        saved["spent/" .. part.id] = (saved["spent/" .. part.id] or 0) + part.amount / 10
    end
    for _, need in ipairs(option.cost) do taken[need.item] = (taken[need.item] or 0) + need.count end
    note(house, taste, option)
end

---------------------------------------------------------------- buying for real: material, piece and money in one go
local function giveBack(parts)
    for item, list in pairs(parts) do
        local _, failed = Goods.giveToVillage(item, list)
        Goods.owe(saved, item, failed)
    end
end

local function fetch(cost)
    local parts = {}
    for _, need in ipairs(cost) do
        local got, list = Goods.takeFromVillage(need.item, need.count)
        parts[need.item] = list
        if got < need.count then return parts, false end
    end
    return parts, true
end

local function problem(text)
    failures = failures + 1
    Core.log("ERROR FURNISH " .. text)
    if failures < MOST_FAILURES then return end
    broken = true
    Furnishing.stop()
    Core.say("People stopped changing their homes, because " .. text .. ". What they have stays.")
end

local function buy(order)
    local house, option, ways = order.house, order.option, { wall = tests.wall, swap = tests.swap }
    -- Look again: hours may have passed.
    for _, member in ipairs(house.members) do member.coins = coinsOf(member.id, purseOf(member.id)) end
    local bill, entry = Plan.bill(house.members, option.price, census.clothesAreSold), compare(house, Game.home(house.building))[option.key]
    if not bill or not entry or entry.yours or entry.theirs or not Plan.isOpen(entry) or missingFor(option.cost) then
        Core.log("FURNISH " .. house.id .. ": not possible any more, they think again tomorrow")
        return
    end
    local before, parts, isThere = entry.now, fetch(option.cost)
    if not isThere then
        giveBack(parts)
        Core.log("FURNISH " .. house.id .. ": somebody was faster with the material")
        return
    end
    if not Game.change(entry, option.piece, ways) then
        Game.change(entry, before, ways)
        giveBack(parts)
        problem(Plan.thing(option.kind) .. " could not be put up")
        return
    end
    if not economy().pay(bill) then
        if not Game.change(entry, before, ways) then Core.log("ERROR FURNISH " .. house.id .. ": " .. option.key .. " could not be taken down again") end
        giveBack(parts)
        problem("the money could not be booked")
        return
    end
    failures = 0
    note(house, order.taste, option)
    Core.log(string.format("FURNISH %s bought %s (%s at %s) for %.0f coins: %s. The game counts %.0f decorations there now", nameOf(house), Plan.thing(option.kind), tostring(option.piece),
        option.key, option.price, Plan.costText(option.cost), Game.count(house.building)))
end

-- Once a second. Nothing happens right after a save, so the save and our notes always belong together.
local function serve()
    local save = Stalls.lastSave()
    if save ~= lastSave then lastSave, calmSince = save, 0 else calmSince = calmSince + 1 end
    if calmSince < CALM or #orders == 0 then return end
    local order = table.remove(orders, 1)
    order.waited = order.waited + 1
    if not Core.isValid(order.house.building) then return end
    local metres = World.metersToPlayer(order.house.building)
    local isPatienceOver = order.waited * (#orders + 1) >= PATIENCE -- everybody gets a turn, one per second
    if metres >= UNSEEN or metres >= CLOSE and isPatienceOver then buy(order) else orders[#orders + 1] = order end
end

---------------------------------------------------------------- the day
local function queueHomes(hour)
    if not census or not census.households then return end
    local list = {}
    for id, house in pairs(census.households) do
        local mine = MORNING + 1 + math.floor(Plan.dice(id) * (EVENING - MORNING - 1))
        if mine <= hour and saved["seen/" .. id] ~= saved.days and not house.isQueued then list[#list + 1], house.isQueued = house, true end
    end
    -- Not in the same order every day, because the first ones get the last iron bar.
    table.sort(list, function(a, b) return Plan.dice(a.id .. saved.days) < Plan.dice(b.id .. saved.days) end)
    for _, house in ipairs(list) do jobs[#jobs + 1] = function() think(house) end end
    if #list > 0 then jobs[#jobs + 1] = askForMaterial end
end

local function afterCounting()
    local yours = Game.yourHouses()
    if not yours or #census.queue == 0 then
        census = nil
        Core.log("FURNISH waits: it is not clear which house is yours, or nobody lives here")
        return
    end
    finishCensus(yours)
    local names = {}
    for id in pairs(yours) do names[#names + 1] = id end
    Core.log(string.format("FURNISH day %.0f: %.0f households. Your house: %s. Money: %s, clothes are sold: %s, tools run out: %s, candlesticks: %.0f", saved.days, census.count,
        #names > 0 and table.concat(names, " ") or "none", census.hasMoney and "yes" or "not yet", census.clothesAreSold and "yes" or "no", census.toolsAreShort and "yes" or "no", census.lights))
    local now = World.time()
    -- In the trial everybody thinks at once, so the log has the whole village after a few seconds.
    if now then queueHomes(real and now.hour or EVENING) end
end

local function startDay(time)
    lookedOn, orders = stamp(time), {}
    census = { queue = World.villagers(), position = 0, found = {}, people = {}, lights = 0 }
    Game.forgetLocks()
    jobs = { countPeople, afterCounting }
end

local function tellNews()
    if #fresh == 0 then return end
    local parts = {}
    for index = 1, math.min(3, #fresh) do parts[index] = string.format("%s has %s", fresh[index].name, Plan.thing(fresh[index].kind)) end
    if #fresh > 3 then parts[#parts + 1] = string.format("and %.0f more homes got something", #fresh - 3) end
    local text = "New at home: " .. table.concat(parts, ", ") .. "."
    fresh = {}
    if real then Core.say(text) else Core.log("FURNISH would say: " .. text) end
end

---------------------------------------------------------------- the test: one house, and everything is put back
local TEST_NEAR, TICKS_PER_SEARCH = 40, 50
local test, testSteps, askedForHouse = nil, nil, false -- test = { building, id, home, step, seconds }

local function passed(what, ok, text)
    tests["passed/" .. what] = ok and "yes" or "no"
    Core.save("furnishing_tests")
    Core.log(string.format("FURNISHTEST %s %s: %s", what, ok and "passed" or "failed", text))
end

-- Notes what the test has changed, or forgets it when nothing is different any more. A save made now has the pieces in it.
local function isUp(entry, before, piece)
    tests["up/" .. test.id .. "/" .. entry.key] = before ~= nil and tostring(before) .. "|" .. tostring(piece) or nil
    tests.pawn = Core.nameOf((World.player()))
    Core.village("furnishing_test").up = 1
    Core.save("furnishing_tests")
end

-- Tries one way after the other until a change works, and remembers the way.
local function tryWays(entry, piece, what, ways)
    for _, way in ipairs(tests[what] and { tests[what] } or ways) do
        local before = entry.now
        local ok = Game.change(entry, piece, { [what] = way })
        Core.log(string.format("FURNISHTEST %s: %s -> %s with \"%s\": %s", entry.key, tostring(before), tostring(piece), way, ok and "yes" or "no"))
        if ok then
            tests[what] = way
            return true
        end
    end
    return false
end

local function testPiece(what, entry)
    if not entry then passed(what, false, "no free place for it in this house"); return end
    local piece
    for _, name in ipairs(entry.allowed) do piece = piece or Plan.kindOf(name) == what and name end
    local info, count, stock = Game.piece(piece), Game.count(test.building), {}
    local cost = info and info.cost or {}
    for index, need in ipairs(cost) do stock[index] = World.stock(need.item) end
    isUp(entry, Plan.EMPTY, piece)
    local ok = tryWays(entry, piece, "wall", Game.WALL_WAYS)
    if not ok then isUp(entry) end
    local there, isIn = Game.hangsInside(test.building, entry, piece)
    local after, usesStock = Game.count(test.building), false
    for index, need in ipairs(cost) do usesStock = usesStock or World.stock(need.item) < stock[index] end
    passed(what, ok and there and isIn ~= false, string.format("%s, changed: %s, piece there: %s, on the inner side: %s, the game counts %.0f -> %.0f, takes material by itself: %s, price %s, locked: %s",
        piece, tostring(ok), tostring(there), tostring(isIn), count, after, tostring(usesStock), Plan.costText(cost), tostring(Game.isLocked(piece))))
end

local function wallFor(kind, notThis)
    for _, entry in ipairs(test.home.walls) do
        if entry ~= notThis and Plan.isOpen(entry) and entry.kind ~= "door" then
            for _, name in ipairs(entry.allowed) do
                if Plan.kindOf(name) == kind then return entry end
            end
        end
    end
    return nil
end

-- Shows every version once, so its price is known afterwards. The last one stays up when isKept is set.
local function swapSteps(row, isKept)
    local item
    local function to(variant)
        return function()
            if not item then return end
            if variant ~= 0 then isUp(item, 0, variant) end
            if not tryWays(item, variant, "swap", Game.SWAP_WAYS) then test.hasSwapFailed = true end
            if item.now == 0 then isUp(item) else isUp(item, 0, item.now) end
        end
    end
    local steps = {
        { wait = 1, run = function()
            for _, entry in ipairs(test.home.furniture) do
                if entry.row == row and entry.now == 0 and #entry.allowed > 0 then item = item or entry end
            end
            if not item then Core.log("FURNISHTEST no " .. row .. " here that is free and still the simple one") end
        end },
        { wait = 3, run = to(2) }, { wait = 3, run = to(1) },
    }
    if not isKept then steps[#steps + 1] = { wait = 3, run = to(0) } end
    return steps
end

-- Puts back what the test changed in a house. Returns how many pieces were still there, and how many could not be put back.
local function putBack(building, id)
    local home, there, stuck = Game.home(building), 0, 0
    for _, list in ipairs({ home.walls, home.furniture }) do
        for _, entry in ipairs(list) do
            local key = "up/" .. id .. "/" .. entry.key
            local up = tests[key] and split(tests[key], 2)
            if up and tostring(entry.now) == up[2] then
                there = there + 1
                local ok = Game.change(entry, tonumber(up[1]) or up[1], { wall = tests.wall, swap = tests.swap })
                if not ok then stuck = stuck + 1 end
                Core.log(string.format("FURNISHTEST back: %s %s -> %s: %s", entry.key, up[2], up[1], ok and "yes" or "NO"))
            end
            tests[key] = nil
        end
    end
    Game.count(building)
    Core.save("furnishing_tests")
    return there, stuck
end

local function leftOver()
    local count, id = 0, nil
    for key in pairs(tests) do
        local house = key:match("^up/([^/]+)/")
        if house then count, id = count + 1, house end
    end
    return count, id
end

local function finishTest(text)
    tests.finished = "1"
    Core.village("furnishing_test").up = nil
    Core.save("furnishing_tests")
    local parts = {}
    for index, what in ipairs({ "shelf", "light", "swap", "save" }) do
        local result = tests["passed/" .. what]
        parts[index] = what .. " " .. (result == "yes" and "passed" or result == "no" and "failed" or "not tried")
    end
    Core.log("FURNISHTEST finished: " .. table.concat(parts, ", "))
    Core.say(text .. " " .. table.concat(parts, ", ") .. ".")
end

-- After loading: are the pieces of the test still there? Runs in every mode, so nothing of the test is ever forgotten. After Ctrl+R it is
-- still the same character, then this says nothing about saving.
local function checkAfterLoading()
    local count, id = leftOver()
    if count == 0 then return end
    local wasLoaded = Core.village("furnishing_test").up ~= nil and Core.nameOf((World.player())) ~= tests.pawn
    for _, building in ipairs(World.buildings(true)) do
        if World.buildingId(building) == id then
            local there, stuck = putBack(building, id)
            if not wasLoaded then return end
            passed("save", there == count, string.format("%.0f of %.0f pieces survived saving and loading, %.0f could not be put back", there, count, stuck))
            finishTest("Homes test: everything is back as it was.")
            return
        end
    end
    for key in pairs(tests) do
        if key:find("^up/") then tests[key] = nil end
    end
    Core.save("furnishing_tests")
end

local function findTestHouse()
    local yours = Game.yourHouses()
    if not yours then return nil end
    local best, bestMetres = nil, TEST_NEAR
    for _, building in ipairs(World.buildings()) do
        local metres = World.metersToPlayer(building)
        if metres < bestMetres and Game.isHouse(building) and not yours[World.buildingId(building)] then best, bestMetres = building, metres end
    end
    return best
end

local function prepareTest()
    testSteps = {
        { wait = 1, run = function()
            test.shelf = wallFor("shelf")
            testPiece("shelf", test.shelf)
        end },
        { wait = 3, run = function() testPiece("light", wallFor("light", test.shelf)) end },
    }
    for _, part in ipairs({ swapSteps("SimpleBed"), swapSteps("DoubleSimpleBed"), swapSteps("SimpleChest"), swapSteps("SimpleFireplace", true) }) do
        for _, step in ipairs(part) do testSteps[#testSteps + 1] = step end
    end
    testSteps[#testSteps + 1] = { wait = 3, run = function()
        passed("swap", tests.swap ~= nil and not test.hasSwapFailed, "beds and chest changed and changed back, the fireplace is still different")
        Core.say("Homes test: look into the house next to you, there should be a new shelf, a candlestick and another fireplace. Then save under a NEW name and load that save. If you don't, I put everything back in 10 minutes.")
    end }
    testSteps[#testSteps + 1] = { wait = 600, run = function()
        local there, stuck = putBack(test.building, test.id)
        Core.log(string.format("FURNISHTEST %.0f pieces put back, %.0f stuck", there - stuck, stuck))
        finishTest("Homes test: everything is back as it was.")
    end }
end

-- Once a second.
local function testStep()
    if tests.finished then return end
    if not test then
        if ticks % TICKS_PER_SEARCH ~= 0 then return end
        local building = findTestHouse()
        if not building then
            if not askedForHouse then Core.say("Homes test: go next to a finished house that is not yours. It starts by itself and takes a minute.") end
            askedForHouse = true
            return
        end
        test = { building = building, id = World.buildingId(building), home = Game.home(building), step = 0, seconds = 0 }
        Core.log("FURNISHTEST starts at " .. test.id)
        prepareTest()
    end
    test.seconds = test.seconds + 1
    local step = testSteps[test.step + 1]
    if not step or test.seconds < step.wait then return end
    test.step, test.seconds = test.step + 1, 0
    if not Core.isValid(test.building) then test, askedForHouse = nil, false; return end
    local ok, err = pcall(step.run)
    if not ok then Core.log("ERROR FURNISHTEST step " .. test.step .. ": " .. tostring(err)) end
end

---------------------------------------------------------------- called by main.lua
function Furnishing.worldLoaded()
    jobs, ticks, census, lookedOn, broken, failures = {}, 0, nil, nil, false, 0
    orders, taken, listed, waits, fresh = {}, {}, {}, {}, {}
    lastSave, calmSince, test, askedForHouse = nil, 0, nil, false
    Core.try(checkAfterLoading, "look for left-overs of the test")
    if MODE == "off" then return end
    Demand.set("furnishing", {}, false)
    if MODE == "test" then
        if tests.finished then Core.log("FURNISHTEST already done. Delete data/furnishing_tests.txt to repeat it") end
        return
    end
    local isTested = tests["passed/shelf"] == "yes" or tests["passed/swap"] == "yes"
    real = MODE == "real" and canPay() and isTested
    saved = Core.village(real and "furnishing" or "furnishing_trial")
    saved.days = saved.days or 1
    readRecords()
    Core.log(string.format("FURNISH mode %s%s, day %.0f, %.0f things bought so far", MODE, real and "" or ", nothing is touched", saved.days, (bought())))
    if MODE == "real" and not real then
        Core.log("FURNISH is only a trial: " .. (canPay() and "furnishing_mode = test has to pass first" or "people have no money to spend before economy_mode = real"))
    end
    local time = World.time()
    if time and time.hour >= MORNING then startDay(time) end
end

-- For trial.lua: nil while the test runs, "passed", or what did not work.
function Furnishing.testResult()
    if not tests.finished then return nil end
    local bad = {}
    for _, what in ipairs({ "shelf", "light", "swap", "save" }) do
        local result = tests["passed/" .. what]
        if result ~= "yes" then bad[#bad + 1] = what .. (result == "no" and " failed" or " not tried") end
    end
    return #bad == 0 and "passed" or "failed: " .. table.concat(bad, ", ")
end

function Furnishing.newHour(time)
    if MODE == "off" or MODE == "test" or broken then return end
    if real then Goods.giveOwed(saved) end
    if time.hour < MORNING or time.hour > EVENING then return end
    if lookedOn ~= stamp(time) then startDay(time) else queueHomes(time.hour) end
    if time.hour == EVENING then tellNews() end
end

function Furnishing.newDay(time)
    if MODE == "off" or MODE == "test" or broken then return end
    saved.days, saved.today, taken = (saved.days or 1) + 1, 0, {}
    if not real then
        -- The economy knows nothing of the money spent in the trial, so a day's wage makes up for it.
        for key, amount in pairs(saved) do
            local id = key:match("^spent/(.+)$")
            if id then
                local purse = purseOf(id)
                local left = amount - (purse and purse.wage or 0)
                saved[key] = left > 0 and left or nil
            end
        end
    end
    if time.hour >= MORNING then startDay(time) end
end

function Furnishing.tick()
    if MODE == "off" or broken then return end
    ticks = ticks + 1
    local job = table.remove(jobs, 1)
    if job and job() == true then
        local rest = { job }
        for _, other in ipairs(jobs) do rest[#rest + 1] = other end
        jobs = rest
    end
    if ticks % 5 ~= 0 then return end
    if MODE == "test" then
        if Core.mayTest("furnishing") then testStep() end
    elseif real then serve() end
end

-- What people bought stays: it is normal game data and theirs.
function Furnishing.stop()
    orders, jobs = {}, {}
    Demand.set("furnishing", {}, false)
    if test and Core.isValid(test.building) then Core.try(function() putBack(test.building, test.id) end, "put the test back") end
    test = nil
end

function Furnishing.summary()
    if MODE == "off" then return "Switched off." end
    if broken then return "People stopped changing their homes, see the log." end
    if MODE == "test" then return tests.finished and "The test is done, see the log." or "The test is running, or waits for a house next to you." end
    local words, names, wishes = {}, {}, 0
    for key in pairs(saved) do
        if key:find("^wish/") then wishes = wishes + 1 end
    end
    for _, wait in pairs(waits) do
        if wait.lacks then words[Plan.word(wait.lacks)] = true end
    end
    for word in pairs(words) do names[#names + 1] = word end
    table.sort(names)
    return string.format("%s%.0f things bought for homes, %.0f households have a wish.%s", real and "" or "(trial) ", (bought()), wishes, #names > 0 and " Not enough " .. table.concat(names, ", ") .. "." or "")
end

---------------------------------------------------------------- for other modules, only when it is real
-- For conversations: up to three of { flag = "home" or "wish", topic, text }.
function Furnishing.facts()
    local list = {}
    if not real or broken or not census or not census.households then return list end
    for id, household in pairs(census.households) do
        local news = split(saved["news/" .. id], 2)
        if news and saved.days - tonumber(news[1]) <= NEWS_DAYS then
            local name, thing = nameOf(household), Plan.thing(news[2])
            list[#list + 1] = { flag = "home", topic = string.format("%s at %s's home", thing, name), text = string.format("%s has %s at home now.", name, thing) }
        end
    end
    table.sort(list, function(a, b) return a.text < b.text end)
    while #list > 2 do table.remove(list) end
    for _, wait in pairs(waits) do
        if wait.lacks and #list < 3 then
            local thing = Plan.thing(wait.kind)
            list[#list + 1] = { flag = "wish", topic = string.format("%s that %s would love to have", thing, wait.name),
                text = string.format("%s would love %s, but there is not enough %s in the village.", wait.name, thing, Plan.word(wait.lacks)) }
        end
    end
    return list
end

-- For the needs page, like HardTimes.needs(): a list of { what, bad, why, helps }.
function Furnishing.needs()
    if not real or broken then return {} end
    local count, word, isLocked = 0, nil, false
    for _, wait in pairs(waits) do
        if wait.lacks then count, word = count + 1, word or Plan.word(wait.lacks) end
        isLocked = isLocked or wait.why == "locked"
    end
    if count > 0 then
        return { { what = "nicer homes", bad = 1, why = string.format("%.0f %s something for their home, but there is not enough %s.", count, count == 1 and "household wants" or "households want", word),
            helps = "Make some or buy some, and put it into the storage. They pay for it." } }
    elseif isLocked and census and census.hasMoney then
        return { { what = "nicer homes", bad = 1, why = "People would like shelves and candlesticks, but they are still locked.", helps = "Unlock decorations under Technology." } }
    end
    return {}
end

return Furnishing
