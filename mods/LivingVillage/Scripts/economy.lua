-- The village economy: outside customers pay, the village purse pays wages, villagers shop at your stalls, and you get the tax and a share.
--
-- Once a day, in the morning, yesterday is booked: in one go, so the books, the goods and the coins always belong together. The rules are
-- in economy_plan.lua. No stall, no economy. Every coin is accounted for, and if the books don't balance the module stops itself.
--
-- economy_mode = log (default): everything is worked out and written to the log, but no coin, no goods and no mood are touched.
-- economy_mode = real: the village storage gets your coins, and what villagers and visitors buy leaves it.
local Core = require("core")
local World = require("world")
local Demand = require("demand")
local People = require("people")
local Influence = require("influence")
local Goods = require("goods")
local Plan = require("economy_plan")
local Game = require("economy_game")
local Walk = require("economy_walk")

local Economy = { name = "Economy" }

local COIN = Plan.COIN
local TICKS_AFTER_MORNING = 25 -- the game needs a moment to turn its statistics over
local TICKS_AFTER_SAVE = 15
local TICKS_FOR_STATISTICS = 100 -- how long to wait for a new list
local PROBLEMS = 2
local FOOD_A_DAY = 0.3 -- what one person eats, in units of the item table
local DAYS_BETWEEN_HINTS = 4
local real = Core.text("economy_mode", "log") == "real"
local walks = Core.text("economy_walks", "yes") == "yes"
local TAX = math.max(0, math.min(40, Core.number("village_tax", 20))) / 100
local CLOTHES = { "everyday clothes", "good clothes", "fine clothes" }

-- Comes back with the save. See economy_plan.lua for the money, and here: lastDay (booked), mark (of the last statistics), seen and gain
-- (coins in the storage, hour by hour), expected (a day of sales, worked out from the stalls), deposit (what we put in), sold/<item> (trial only)
local saved = {}

local ticks, jobs = 0, {}
local market, looking = nil, nil -- the last full look at all stalls, and the one that is going on
local morning = nil -- the booking that waits: { ticks, save, saveTicks, stock, food }
local problems, broken, customers, looked = 0, false, {}, false
local last = nil -- what happened on the last booked day
local wishList = {} -- what we have put on the village's shared list, by item

---------------------------------------------------------------- small helpers
local function coins(tenths)
    return string.format("%.0f", tenths / COIN)
end

local function stamp(time)
    return time.season * 1000 + time.day
end

local function halt(reason)
    broken, morning, jobs = true, nil, {}
    Core.log("ERROR ECONOMY stops: " .. reason)
    Core.say("The village economy stopped itself, because " .. reason .. ". Your coins and goods are untouched from here on.")
    Economy.stop()
end

local function problem(text)
    problems = problems + 1
    Core.log("ERROR ECONOMY " .. text)
    if problems >= PROBLEMS then halt(text) end
end

-- Changes the table itself, because Core.village keeps hold of it.
local function keep(new)
    for key in pairs(saved) do
        if new[key] == nil then saved[key] = nil end
    end
    for key, value in pairs(new) do saved[key] = value end
    Core.saveVillage("economy")
end

---------------------------------------------------------------- looking at the stalls, one per tick
local function finishLook()
    local total = { kinds = {}, sale = {}, perHour = 0, stalls = looking.stalls, open = 0 }
    local known = {}
    for _, stall in ipairs(looking.results) do
        total.open, total.perHour = total.open + 1, total.perHour + stall.perHour
        for kind in pairs(stall.kinds) do total.kinds[kind] = true end
        for _, ware in ipairs(stall.sale) do
            if not known[ware.item] and ware.kind ~= "everyday" then known[ware.item], total.sale[#total.sale + 1] = true, ware end
        end
    end
    table.sort(total.sale, function(a, b) return a.item < b.item end)
    market, looking = total, nil
    local time = World.time()
    if total.open > 0 and not saved.lastDay and time then
        saved.lastDay = stamp(time)
        Core.log("ECONOMY the first stall is open, the first booking comes tomorrow morning")
    end
    saved.expected = math.max(saved.expected or 0, Plan.daySales(total.perHour))

    -- What came into the storage since the last look. Only a second opinion, the statistics count.
    local now = World.stock("Coin")
    if saved.seen and now > saved.seen then saved.gain = (saved.gain or 0) + now - saved.seen end
    saved.seen = now
end

local function startLook(time)
    if looking then return end
    looking = { stalls = Game.stalls(), results = {} }
    for _, stall in ipairs(looking.stalls) do
        jobs[#jobs + 1] = function()
            local result = Core.isValid(stall) and Core.try(function() return Game.readStall(stall, time.season, Plan.clothesLevel) end, "read stall")
            if result and looking then looking.results[#looking.results + 1] = result end
        end
    end
    jobs[#jobs + 1] = finishLook
end

---------------------------------------------------------------- the morning: wait, count, book
-- Pieces somebody else needs, for example for a building. Those are never sold.
local function promised(item)
    return math.max(0, (Demand.all()[item] or 0) - (real and wishList[item] or 0))
end

local function startCounting()
    morning.stock, morning.food = {}, 0
    for _, ware in ipairs(market.sale) do
        jobs[#jobs + 1] = function()
            if morning then morning.stock[ware.item] = math.max(0, World.stock(ware.item) - promised(ware.item) - (saved["sold/" .. ware.item] or 0)) end
        end
    end
    for item, value in pairs(World.foods()) do
        jobs[#jobs + 1] = function()
            if morning then morning.food = morning.food + World.stock(item) * value end
        end
    end
    jobs[#jobs + 1] = function() if morning then morning.counted = true end end
end

-- Everybody who lives here, or nil when the reading can't be trusted right now.
local function readPeople()
    local list, short = {}, 0
    for id, person in pairs(People.all()) do
        local lacks = person.lacks.food == true or person.lacks.water == true
        if lacks then short = short + 1 end
        list[#list + 1] = { id = id, age = person.age, job = person.job, lacks = lacks, hasHouse = person.house ~= nil, npc = person.npc, name = person.name }
    end
    table.sort(list, function(a, b) return a.id < b.id end)
    if #list == 0 or #list < (saved.people or 0) / 2 then return nil end
    return list, short / #list
end

-- What the stalls earned yesterday, from the game's statistics, checked against the storage and the stalls' own rates.
local function readIncome()
    local made, mark = Game.yesterday()
    if mark ~= 0 and mark == saved.mark and morning.ticks < TICKS_FOR_STATISTICS then return nil end
    local facts = { made = made, isNew = mark ~= saved.mark, expected = saved.expected or 0, gain = saved.gain or 0, deposit = saved.deposit or 0 }
    local income, how = Plan.income(facts)
    Core.log(string.format("ECONOMY income: %s coins (%s). Statistics %s, storage gained %s, stalls promise %s, we put in %s", coins(income), how, coins(made),
        coins(facts.gain), coins(facts.expected), coins(facts.deposit)))
    return income, mark
end

-- Takes what the plan wants out of the storage. Returns what was really there, by item.
local function fetch(wanted)
    local got, parts = {}, {}
    for item, count in pairs(wanted) do
        got[item], parts[item] = 0, {}
        Core.try(function() got[item], parts[item] = Goods.takeFromVillage(item, count) end, "take " .. item)
        if got[item] == 0 then problem(string.format("%.0f %s could not be taken from the storage", count, item)) end
    end
    return got, parts
end

local function bringBack(parts, used)
    for item, list in pairs(parts) do
        local rest = Goods.rest(list or {}, used[item] or 0)
        if #rest > 0 then
            local _, failed = Goods.giveToVillage(item, rest)
            Goods.owe(saved, item, failed)
        end
    end
end

-- Your coins go where the stalls put theirs: into the Resource Storage.
local function payPlayer()
    local amount = saved.due or 0
    saved.deposit = 0
    if amount <= 0 then return 0 end
    if real then
        local before = World.stock("Coin")
        if Goods.giveToVillage("Coin", Goods.new("Coin", amount)) ~= amount then
            problem("your " .. coins(amount) .. " coins did not arrive in the Resource Storage, I keep them for you")
            return 0
        end
        saved.seen, saved.deposit = World.stock("Coin"), amount
        Core.log(string.format("ECONOMY paid %s coins to you, storage %s -> %s", coins(amount), coins(before), coins(saved.seen)))
    end
    saved.due, saved.given = 0, (saved.given or 0) + amount
    return amount
end

local function feed(day, people)
    local npcs = {}
    for _, person in ipairs(people) do npcs[person.id] = person.npc end
    for _, treat in ipairs(day.treats) do
        local works = not Core.isValid(npcs[treat.id])
        if not works then works = Game.feed(npcs[treat.id], treat.item) end
        if not works and not saved.noTreats then
            saved.noTreats = 1
            Core.log("ERROR ECONOMY a treat could not replace a meal, so there are no more treats")
        end
    end
end

local function report(day, income, paid, people)
    local pockets = Plan.books(saved)
    Core.log(string.format("ECONOMY DAY %.0f%s: stalls %s, purse +%s, wages %s to %.0f people, tax %s, spent %s, visitors %s, outfits %.0f, treats %.0f | purse %s, pockets %s of %.0f people, you got %s, books %.0f",
        saved.days, real and "" or " (trial)", coins(income), coins(day.half), coins(day.wages), day.workers, coins(day.tax), coins(day.spent), coins(day.visitors * 2), day.outfits,
        #day.treats, coins(pockets.purse), coins(pockets.pockets), #people, coins(paid), pockets.difference))
    for item, count in pairs(day.goods) do Core.log(string.format("ECONOMY %s %.0f %s", real and "sold" or "would sell", count, item)) end
    if not real or paid < COIN then return end
    local parts = { string.format("Market day: %s coins from outside, %s coins of village tax", coins(income + 2 * day.visitors), coins(day.tax)) }
    if day.sales >= COIN then parts[#parts + 1] = coins(day.sales) .. " from your own people" end
    if day.outfits > 0 then parts[#parts + 1] = string.format("%.0f new %s", day.outfits, day.outfits == 1 and "outfit" or "outfits") end
    Core.say(table.concat(parts, ", ") .. string.format(". %s coins are in the Resource Storage for you.", coins(paid)))
end

-- Wishes go on the village's one list, so the Production Manager makes them. Only what a Sewing Hut can make, anything else is a hint.
local function makeWishes(facts, stock)
    local wanted, money = Plan.wishes(saved, facts, stock)
    local items, tailored, isNew, missing = {}, real and Game.tailored() or {}, false, nil
    for level, count in pairs(wanted) do
        local best
        for _, ware in ipairs(market.sale) do
            if ware.kind == "clothes" and ware.level == level and tailored[ware.item] then best = best or ware.item end
        end
        if best then items[best] = count else missing = math.min(missing or 9, level) end
    end
    for item, count in pairs(items) do isNew = isNew or count > (wishList[item] or 0) end
    Economy.wishes = { wanted = wanted, money = money, missing = missing }
    return items, isNew
end

local function hint(facts)
    if (saved.days or 0) - (saved.hinted or -99) < DAYS_BETWEEN_HINTS then return end
    local books, text = Plan.books(saved), nil
    local each = books.people > 0 and books.pockets / books.people or 0
    if not facts.kinds.clothing and each > 100 * COIN then
        text = string.format("Your villagers have %s coins and nothing to spend them on. A stall that sells clothing would help.", coins(books.pockets))
    elseif Economy.wishes.missing then
        text = string.format("%.0f villagers would like %s and have %s coins. Make some in a Sewing Hut and sell them at a stall.",
            Economy.wishes.wanted[Economy.wishes.missing], CLOTHES[Economy.wishes.missing], coins(Economy.wishes.money))
    end
    if not text then return end
    saved.hinted = saved.days
    if real then Core.say(text) else Core.log("ECONOMY hint: " .. text) end
end

local function book(income, mark, people, hungry)
    local started, sale, before = os.clock(), {}, problems
    for _, ware in ipairs(market.sale) do
        if ware.kind ~= "treat" or not saved.noTreats then sale[#sale + 1] = ware end
    end
    local facts = { income = income, people = people, kinds = market.kinds, sale = sale, tax = TAX, hungry = hungry,
        foodDays = morning.food / math.max(#people * FOOD_A_DAY, 0.1),
        guests = Core.enabled("neighbours") and Core.try(function() return require("neighbours").guests() end) or 1 }
    local new, stock = Plan.copy(saved), Plan.copy(morning.stock)
    local day = Plan.day(new, facts, stock)
    local wrong = Plan.problem(new)
    if wrong then halt("the books don't balance (" .. wrong .. ")"); return end

    if real and next(day.goods) then
        local got, parts = fetch(day.goods)
        if broken then bringBack(parts, {}); return end
        local short = false
        for item, count in pairs(day.goods) do short = short or got[item] < count end
        if short then
            -- Somebody was faster. The day is worked out again with exactly the goods we have.
            new, stock = Plan.copy(saved), Plan.copy(got)
            day = Plan.day(new, facts, stock)
            wrong = Plan.problem(new)
            bringBack(parts, wrong and {} or day.goods)
            if wrong then halt("the books don't balance (" .. wrong .. ")"); return end
        end
    end
    for key, count in pairs(saved) do
        if key:find("^owed/") or key:find("^fresh/") then new[key] = count end -- may have been added in the meantime
        if key:find("^sold/") then new[key] = nil end
    end
    new.lastDay, new.mark, new.gain, new.expected, new.people = morning.day, mark, 0, 0, #people
    if not real then -- what would have been sold yesterday is not offered again today
        for item, count in pairs(day.goods) do new["sold/" .. item] = count end
    end
    keep(new)
    if real then feed(day, people) end
    local paid = payPlayer()
    if broken then return end
    if problems == before then problems = 0 end -- only two bad days in a row stop everything

    customers, last = {}, day
    for _, person in ipairs(people) do customers[person.id] = (saved["wage/" .. person.id] or 0) > 0 or nil end
    report(day, income, paid, people)
    local items, isNew = makeWishes(facts, stock)
    wishList = items
    if real then Demand.set("economy", items, isNew) end
    hint(facts)
    Core.saveVillage("economy")
    Core.log(string.format("ECONOMY booked in %.0f ms", (os.clock() - started) * 1000))
end

local TICKS_PER_CHECK = 5
local function isCalm()
    if ticks % TICKS_PER_CHECK ~= 0 then return false end
    morning.ticks = morning.ticks + TICKS_PER_CHECK
    local save = Game.lastSave()
    if save ~= morning.save then morning.save, morning.saveTicks = save, 0 end
    morning.saveTicks = morning.saveTicks + TICKS_PER_CHECK
    return morning.ticks >= TICKS_AFTER_MORNING and morning.saveTicks >= TICKS_AFTER_SAVE
end

-- Everything that has to be known before a day can be booked. Any step may need some ticks.
local function morningStep()
    if not isCalm() or not market or looking or People.round < 1 then return end
    if not morning.counted then
        if not morning.stock then startCounting() end
        return
    end
    local people, hungry = readPeople()
    if not people then
        if morning.ticks % 500 == 0 then Core.log("ECONOMY waits: the list of villagers looks incomplete") end
        return
    end
    local income, mark = readIncome()
    if not income then return end
    book(income, mark, people, hungry)
    morning = nil
end

---------------------------------------------------------------- what single villagers feel, asked by influence.lua
local function services()
    local kinds = 0
    for _ in pairs(market and market.kinds or {}) do kinds = kinds + 1 end
    return kinds >= 2 and (saved.hungry or 0) == 0 and (saved.foodDays or 0) >= 3
end

local function mood(person)
    if not real or broken or Core.store("hardtimes_tests").mood == "failed" then return 0 end
    return (Plan.mood(saved, person.id, person.lacks.food == true or person.lacks.water == true, services()))
end

---------------------------------------------------------------- called by main.lua
function Economy.worldLoaded()
    saved = Core.village(real and "economy" or "economy_trial")
    ticks, jobs, market, looking, morning, problems, broken, customers, last = 0, {}, nil, nil, nil, 0, false, {}, nil
    saved.seen, wishList, Economy.wishes = nil, {}, { wanted = {}, money = 0 }
    Walk.worldLoaded()
    Influence.join("economy", { mood = mood })
    local books = Plan.books(saved)
    Core.log(string.format("ECONOMY mode %s, tax %.0f%%, %.0f days booked, purse %s, pockets %s of %.0f people", real and "real" or "log, nothing is touched",
        TAX * 100, saved.days or 0, coins(books.purse), coins(books.pockets), books.people))
    local wrong = Plan.problem(saved)
    if wrong then halt("the books of this save don't balance (" .. wrong .. ")"); return end
    local time = World.time()
    if time then
        startLook(time)
        -- Saved after midnight, but before the day was booked.
        if saved.lastDay and saved.lastDay ~= stamp(time) then morning = { ticks = 0, saveTicks = 0, day = stamp(time) } end
    end
    if not looked then
        looked = true
        jobs[#jobs + 1] = function() Core.try(Game.lookAtOutfits, "look at outfits") end
    end
end

function Economy.newHour(time)
    if broken then return end
    startLook(time)
    if real then Goods.giveOwed(saved) end
end

function Economy.newDay(time)
    Walk.newDay()
    if broken or not saved.lastDay or saved.lastDay == stamp(time) then return end
    morning = { ticks = 0, saveTicks = 0, day = stamp(time) }
end

function Economy.tick()
    if broken then return end
    Influence.tick("economy")
    ticks = ticks + 1
    local job = table.remove(jobs, 1)
    if job then job()
    elseif morning then morningStep() end
    if walks and market and ticks % 5 == 0 then
        local time = World.time()
        if time then Walk.step(market.stalls, customers, time) end
    end
end

-- Purses and clothes are only numbers of ours and stay in the save data. Coins and goods you have are yours.
function Economy.stop()
    Walk.stop()
    Demand.set("economy", {}, false)
    Influence.leave("economy")
end

function Economy.summary()
    if broken then return "The economy stopped itself, see the log." end
    if not saved.lastDay then return "No market stall yet, so no economy." end
    local books = Plan.books(saved)
    if not last then return string.format("%s coins in the village purse, %s in pockets. The next booking is tomorrow morning.", coins(books.purse), coins(books.pockets)) end
    return string.format("%sWages %s coins, tax %.0f%% = %s for you, %.0f new outfits. Purse %s, pockets %s.", real and "" or "(trial) ", coins(last.wages), TAX * 100,
        coins(last.tax), last.outfits, coins(books.purse), coins(books.pockets))
end

---------------------------------------------------------------- for other modules
-- One villager, for conversations: { coins, wage (whole coins), clothes (0 to 3), bought (item), mood, reasons = { { points, text } } }, or nil.
function Economy.person(id, lacks)
    if not saved["coins/" .. id] then return nil end
    local sum, reasons = Plan.mood(saved, id, lacks == true, services())
    return { coins = saved["coins/" .. id] / COIN, wage = (saved["wage/" .. id] or 0) / COIN, clothes = saved["level/" .. id] or 0,
        bought = saved["bought/" .. id], mood = sum, reasons = reasons }
end

-- For the needs page, like HardTimes.needs(): a list of { what, bad, why, helps }.
function Economy.needs()
    local list, wishes = {}, Economy.wishes
    if not saved.lastDay or broken or not wishes then return list end
    for level = 1, 3 do
        local count = wishes.wanted[level]
        if count then
            list[#list + 1] = { what = CLOTHES[level], bad = 1, why = string.format("%.0f villagers would like some, they have %s coins.", count, coins(wishes.money)),
                helps = "Make clothes in a Sewing Hut and sell them at a Market Stall." }
        end
    end
    if TAX > 0.05 and (saved.hungry or 0) > 0.1 then
        list[#list + 1] = { what = "tax", bad = 2, why = "People pay tax while there is not enough to eat.", helps = "A lower village_tax in config.txt calms them." }
    end
    return list
end

-- People pay together for something that is not on a stall's list, for example a shelf for their home: a list of { id, amount in tenths of
-- a coin }. Everybody pays or nobody.
function Economy.pay(bill)
    if not real or broken or not saved.lastDay then return false end
    local new = Plan.copy(saved)
    for _, part in ipairs(bill) do Plan.pay(new, part.id, part.amount) end
    if Plan.problem(new) then return false end
    keep(new)
    return true
end

return Economy
