-- The village economy, the rules: one day of purse, wages, tax, shopping and mood. No game access here.
--
-- All amounts are whole numbers of tenths of a coin, like the game stores them. So the books balance exactly, not nearly.
--
-- saved (belongs to the save): purse, due (the player's coins that are not paid out yet), given (coins paid out to the player),
--   outside (everything that ever came in), away (coins people took along), and per villager coins/<id>, level/<id> (clothes 0 to 3),
--   wear/<id> (days they still last), treat/<id> (days until the next treat), happy/<id> (days a treat still cheers up),
--   wage/<id> (the last one after tax), bought/<id>, kid/<id>, gone/<id>. Plus tax, shock, hungry, foodDays, lacks.
local Plan = {}

Plan.COIN = 10
local COIN = Plan.COIN
local STALL_PAYS = 0.5 -- share of the base price a stall pays (proven with one stall)
local OPEN_HOURS = 10.4 -- working hours of a stall (from saves)
local PURSE_PER_HEAD = 400 * COIN
local PAYOUT = 0.25 -- part of the purse offered per day
local MOST_WAGE = 100 * COIN
local WISH_MARGIN, POCKET = 1.5, 100 * COIN -- no wage at all from 1.5 times the wish plus this
local BOARD, BOARD_SHARE = 10 * COIN, 1 / 3 -- a day of food, at most a third of the wage
local GARMENT_DAYS, WORN_OUT = 30, -7
local PRICES = { 220 * COIN, 720 * COIN, 1310 * COIN } -- middle price of clothes per level, when nothing is for sale right now
local SAVINGS = 300 * COIN
local TREAT_EVERY, TREAT_PART, TREAT_RESERVE = 3, 0.25, 5 -- days, part of the wage, days of food that have to be there
local DRAW, MOST_DRAW = 0.10, 0.5 -- extra visitors per kind of stall
local KEEP_TREATS = 10 -- visitors leave these to the village
local HUNGRY = 0.1 -- share of people going without from which nobody visits and taxes hurt
local COMFORT = { [0] = 0, 3, 5, 8 }
local TREAT_COMFORT, MOST_MOOD = 2, 10
local TAX_MOOD = { [0] = 2, 1, 0, -2, -4 } -- at 0, 10, 20, 30 and 40 percent
local SHOCK, FADES = 40, 0.75 -- mood for a jump of 100 percent, and what is left of it a day later
local GROWN_UP = 18

---------------------------------------------------------------- small helpers
local function whole(value)
    return math.floor(value + 0.5)
end

local function add(saved, key, amount)
    saved[key] = (saved[key] or 0) + amount
end

function Plan.clothesLevel(price)
    return price <= 350 * COIN and 1 or price <= 900 * COIN and 2 or price <= 1650 * COIN and 3 or nil
end

-- 1 for a job, a half for mothers, old people and others without one. Children get nothing, their parents pay.
function Plan.share(person)
    if person.age < GROWN_UP then return 0 end
    return person.job and 1 or 0.5
end

-- What somebody brings along from the old life. The same person always brings the same.
function Plan.savings(id)
    local sum = 7
    for position = 1, #id do sum = (sum * 31 + string.byte(id, position)) % 100003 end
    return sum * 7919 % 100003 % (SAVINGS + 1) -- stirred once more, because the game's IDs differ only in the last digit
end

---------------------------------------------------------------- the books
-- What every coin is doing. The last value has to be 0.
function Plan.books(saved)
    local pockets, count = 0, 0
    for key, value in pairs(saved) do
        if type(key) == "string" and key:sub(1, 6) == "coins/" then pockets, count = pockets + value, count + 1 end
    end
    local held = (saved.purse or 0) + pockets + (saved.due or 0) + (saved.given or 0) + (saved.away or 0)
    return { pockets = pockets, people = count, purse = saved.purse or 0, difference = held - (saved.outside or 0) }
end

-- nil when all is well, otherwise what is wrong.
function Plan.problem(saved)
    local books = Plan.books(saved)
    if books.difference ~= 0 then return string.format("%.0f tenths of a coin too many", books.difference) end
    for key, value in pairs(saved) do
        local isMoney = key == "purse" or key == "due" or key == "given" or key == "away" or key:sub(1, 6) == "coins/"
        if isMoney and (value < 0 or value ~= math.floor(value)) then return key .. " is " .. tostring(value) end
    end
    return nil
end

function Plan.copy(saved)
    local copy = {}
    for key, value in pairs(saved) do copy[key] = value end
    return copy
end

---------------------------------------------------------------- what the stalls earned
-- A day of stall income (tenths) when the stalls sell goods of this worth per hour.
function Plan.daySales(perHour)
    return math.floor(perHour * OPEN_HOURS * STALL_PAYS)
end

-- The game's statistics count. They are only doubted when they can't be right. Returns the income and where it comes from.
--   facts = { made (statistics), isNew (it is a new list), expected (the stalls' rates), gain (coins that came into the storage), deposit (ours) }
function Plan.income(facts)
    if not facts.isNew then return math.floor(math.min(facts.gain, facts.expected * 1.2)), "the statistics did not turn over, so from the storage" end
    local made, how = facts.made, "statistics"
    -- Do the statistics count the coins we put in? They should not (goods put in by hand are not in them either).
    if facts.deposit > 0 and made >= facts.deposit and math.abs(made - facts.deposit - facts.gain) < math.abs(made - facts.gain) / 2 then
        made, how = made - facts.deposit, "statistics without our own coins"
    end
    if facts.expected <= 0 then return math.min(made, facts.gain), "no stall was open, so at most what came into the storage" end
    local most = facts.expected * 2 + 20 * COIN
    if made > most then return most, "statistics, but capped: far more than the stalls can sell" end
    return made, how
end

---------------------------------------------------------------- one day
-- A villager pays. The player gets what a stall pays, the purse the rest.
local function payTill(saved, id, amount, day)
    local part = math.floor(amount * STALL_PAYS)
    add(saved, "coins/" .. id, -amount)
    add(saved, "due", part)
    add(saved, "purse", amount - part)
    day.spent, day.sales = day.spent + amount, day.sales + part
end

-- Newcomers bring savings, whoever is away for two days has really left and takes the coins along.
local function census(saved, people)
    local here = {}
    for _, person in ipairs(people) do
        here[person.id] = true
        saved["gone/" .. person.id] = nil
        local key = "coins/" .. person.id
        if person.age < GROWN_UP then
            saved["kid/" .. person.id] = 1
        elseif not saved[key] then
            saved[key] = saved["kid/" .. person.id] and 0 or Plan.savings(person.id)
            add(saved, "outside", saved[key])
            saved["kid/" .. person.id] = nil
        end
    end
    local missing = {}
    for key in pairs(saved) do
        local id = key:match("^coins/(.+)$") or key:match("^kid/(.+)$")
        if id and not here[id] then missing[#missing + 1] = id end
    end
    for _, id in ipairs(missing) do
        if saved["gone/" .. id] then
            add(saved, "away", saved["coins/" .. id] or 0)
            for _, name in ipairs({ "coins", "level", "wear", "treat", "happy", "wage", "bought", "kid", "gone" }) do saved[name .. "/" .. id] = nil end
        else
            saved["gone/" .. id] = 1
        end
    end
end

-- The garment of a level most of the village's stock is made of. most = coins somebody has, or nil for any price.
local function garment(sale, stock, level, most)
    local best
    for _, offer in ipairs(sale) do
        if offer.kind == "clothes" and offer.level == level and (stock[offer.item] or 0) >= 1 and (not most or offer.price <= most) then
            if not best or stock[offer.item] > stock[best.item] or stock[offer.item] == stock[best.item] and offer.item < best.item then best = offer end
        end
    end
    return best
end

-- What somebody saves for: the next better garment, or a new one of the best kind. 0 = nothing to save for.
local function wishPrice(facts, stock, level)
    if not facts.kinds.clothing then return 0 end
    local wanted = math.min(3, level + 1)
    local offer = garment(facts.sale, stock, wanted)
    return offer and offer.price or PRICES[wanted]
end

-- Full wage until the wish can be paid, then it fades out. That is why nobody piles up useless coins.
local function wagePart(coins, wish)
    local full = wish * WISH_MARGIN + POCKET
    return math.min(1, math.max(0, (full - coins) / (full - wish)))
end

local function take(stock, day, item, count)
    stock[item] = stock[item] - count
    day.goods[item] = (day.goods[item] or 0) + count
end

local function buyClothes(saved, id, facts, stock, day)
    local level = saved["level/" .. id] or 0
    if level > 0 then add(saved, "wear/" .. id, -1) end
    if facts.kinds.clothing then
        local coins, worn = saved["coins/" .. id], level > 0 and saved["wear/" .. id] <= 0
        local offer = level < 3 and garment(facts.sale, stock, level + 1, coins) or worn and garment(facts.sale, stock, level, coins) or nil
        if offer then
            payTill(saved, id, offer.price, day)
            take(stock, day, offer.item, 1)
            saved["level/" .. id], saved["wear/" .. id], saved["bought/" .. id] = offer.level, GARMENT_DAYS, offer.item
            day.outfits = day.outfits + 1
            return
        end
    end
    if level > 0 and saved["wear/" .. id] <= WORN_OUT then
        saved["level/" .. id] = level > 1 and level - 1 or nil
        saved["wear/" .. id] = level > 1 and GARMENT_DAYS or nil
    end
end

local function buyTreat(saved, person, facts, stock, day, net)
    local id = person.id
    local wait, happy = (saved["treat/" .. id] or 0) - 1, (saved["happy/" .. id] or 0) - 1
    saved["treat/" .. id], saved["happy/" .. id] = wait > 0 and wait or nil, happy > 0 and happy or nil
    if wait > 0 or net <= 0 or not facts.kinds.food or not person.hasHouse or facts.foodDays < TREAT_RESERVE then return end
    local best
    for _, offer in ipairs(facts.sale) do
        if offer.kind == "treat" and (stock[offer.item] or 0) >= 1 and offer.price <= saved["coins/" .. id] then
            if not best or stock[offer.item] > stock[best.item] then best = offer end
        end
    end
    if not best then return end
    payTill(saved, id, best.price, day)
    take(stock, day, best.item, 1)
    day.treats[#day.treats + 1] = { id = id, item = best.item }
    saved["treat/" .. id] = math.max(TREAT_EVERY, whole(best.price / (net * TREAT_PART)))
    saved["happy/" .. id], saved["bought/" .. id] = TREAT_EVERY, best.item
end

-- More kinds of stalls draw more people. They buy what is for sale, never the everyday food and never what is short.
local function visitors(saved, facts, stock, day)
    if facts.income <= 0 or facts.hungry > HUNGRY then return end
    local kinds = 0
    for _ in pairs(facts.kinds) do kinds = kinds + 1 end
    -- Worth of goods at base price. guests: neighbours who do well send more of them.
    local budget = math.min(MOST_DRAW, DRAW * kinds) * facts.income / STALL_PAYS * (facts.guests or 1)
    local offers = {}
    for _, offer in ipairs(facts.sale) do offers[#offers + 1] = offer end
    table.sort(offers, function(a, b)
        local x, y = (stock[a.item] or 0) * a.price, (stock[b.item] or 0) * b.price
        if x ~= y then return x > y end
        return a.item < b.item
    end)
    for _, offer in ipairs(offers) do
        local free = (stock[offer.item] or 0) - (offer.kind == "treat" and KEEP_TREATS or 0)
        local count = math.min(math.floor(budget / offer.price), math.floor(free / 2))
        if count >= 1 then
            take(stock, day, offer.item, count)
            budget = budget - count * offer.price
            local coins = math.floor(count * offer.price * STALL_PAYS)
            local rest = math.min(coins, math.max(0, day.purseLimit - (saved.purse or 0)))
            add(saved, "due", coins)
            add(saved, "purse", rest)
            add(saved, "outside", coins + rest)
            day.visitors = day.visitors + coins
        end
    end
end

-- How the tax feels after a change fades over some days.
local function noteTax(saved, tax)
    local before = saved.tax or tax
    saved.shock = (saved.shock or 0) * FADES - (tax - before) * SHOCK
    if math.abs(saved.shock) < 0.2 then saved.shock = 0 end
    saved.tax = tax
end

-- One day. Changes saved, uses up stock (free pieces by item), and returns what happened.
--   facts = { income (what the stalls sold yesterday, in tenths), people = { { id, age, job, lacks, hasHouse } },
--     kinds = { food = true, clothing = true, ... }, sale = { { item, kind, price, level } }, tax, foodDays, hungry = share of people who go without }
-- day.goods = what has to leave the storage for it.
function Plan.day(saved, facts, stock)
    local day = { goods = {}, treats = {}, wages = 0, tax = 0, spent = 0, sales = 0, outfits = 0, visitors = 0, half = 0, workers = 0 }
    for _, key in ipairs({ "purse", "due", "given", "outside", "away" }) do saved[key] = saved[key] or 0 end
    census(saved, facts.people)
    noteTax(saved, facts.tax)
    saved.hungry, saved.foodDays, saved.days = facts.hungry, facts.foodDays, (saved.days or 0) + 1

    local shares, grownUps = 0, {}
    for _, person in ipairs(facts.people) do
        local share = Plan.share(person)
        shares = shares + share
        if share > 0 then grownUps[#grownUps + 1] = { person = person, share = share, level = saved["level/" .. person.id] or 0, coins = saved["coins/" .. person.id] } end
    end
    day.purseLimit = math.floor(PURSE_PER_HEAD * shares)

    -- The other half of what outside customers pay. Vanilla throws it away, here it pays the wages.
    day.half = math.max(0, math.min(facts.income, day.purseLimit - saved.purse))
    add(saved, "purse", day.half)
    add(saved, "outside", day.half)

    -- The simplest dressed go first, then whoever has saved most.
    table.sort(grownUps, function(a, b)
        if a.level ~= b.level then return a.level < b.level end
        if a.coins ~= b.coins then return a.coins > b.coins end
        return a.person.id < b.person.id
    end)
    local offer = shares > 0 and math.min(MOST_WAGE, saved.purse * PAYOUT / shares) or 0
    for _, entry in ipairs(grownUps) do
        local person, id = entry.person, entry.person.id
        local part = wagePart(saved["coins/" .. id], wishPrice(facts, stock, saved["level/" .. id] or 0))
        local wage = math.floor(offer * entry.share * part)
        local tax = whole(wage * facts.tax)
        add(saved, "purse", -wage)
        add(saved, "due", tax)
        add(saved, "coins/" .. id, wage - tax)
        saved["wage/" .. id] = wage - tax
        day.wages, day.tax = day.wages + wage, day.tax + tax
        if wage > 0 then day.workers = day.workers + 1 end
        -- Whoever got nothing to eat pays nothing for it.
        if facts.kinds.food and not person.lacks then
            local board = math.floor(math.min(saved["coins/" .. id], BOARD, (wage - tax) * BOARD_SHARE))
            if board > 0 then payTill(saved, id, board, day) end
        end
        buyClothes(saved, id, facts, stock, day)
        buyTreat(saved, person, facts, stock, day, wage - tax)
    end
    -- Locals first, then the visitors.
    visitors(saved, facts, stock, day)
    return day
end

---------------------------------------------------------------- wishes
-- Garments people would buy but can't find, once they have at least half the price: { { level, count } }, and what they have together.
function Plan.wishes(saved, facts, stock)
    local wanted, coins = {}, 0
    if not facts.kinds.clothing then return wanted, coins end
    for _, person in ipairs(facts.people) do
        local pocket, level = saved["coins/" .. person.id], math.min(3, (saved["level/" .. person.id] or 0) + 1)
        if pocket and pocket * 2 >= PRICES[level] and not garment(facts.sale, stock, level) then
            wanted[level], coins = (wanted[level] or 0) + 1, coins + pocket
        end
    end
    return wanted, coins
end

---------------------------------------------------------------- mood
-- The tax as people feel it, for the same reasons as in real life: can I afford it, did it just change, what do I get for it, and is this
-- the right time. Returns a list of { points, text }.
function Plan.taxMood(saved, id, services)
    local tax, reasons = saved.tax or 0, {}
    local function feel(points, text)
        if math.abs(points) >= 0.5 then reasons[#reasons + 1] = { points = points, text = text } end
    end
    local step = math.min(4, tax * 10)
    local low = math.floor(step)
    local base = TAX_MOOD[low] + (step - low) * ((TAX_MOOD[low + 1] or TAX_MOOD[low]) - TAX_MOOD[low])
    feel(base, base > 0 and "hardly any tax" or "high tax")
    if tax > 0.05 and (saved["wage/" .. id] or 0) > 0 and saved["wage/" .. id] < BOARD and (saved["coins/" .. id] or 0) < 2 * BOARD then
        feel(-10 * tax, "the tax takes what they need")
    end
    local shock = math.max(-8, math.min(3, saved.shock or 0))
    feel(shock, shock < 0 and "the tax was just raised" or "the tax was just lowered")
    local hard = (saved.hungry or 0) > HUNGRY
    if hard then
        feel(tax > 0.05 and -20 * tax or 2, tax > 0.05 and "tax while people go without" or "no tax in hard times")
    elseif services then
        feel(math.min(1, 5 * tax), "the village runs well for it")
    end
    return reasons
end

-- Everything the economy does to one person's mood: the sum, and why.
function Plan.mood(saved, id, lacks, services)
    if not saved["coins/" .. id] then return 0, {} end
    local reasons, sum = Plan.taxMood(saved, id, services), 0
    local level = saved["level/" .. id] or 0
    -- Nobody cares about a new shirt while they are hungry.
    if not lacks and COMFORT[level] > 0 then
        reasons[#reasons + 1] = { points = COMFORT[level], text = ({ "everyday clothes", "good clothes", "fine clothes" })[level] }
    end
    if not lacks and saved["happy/" .. id] then reasons[#reasons + 1] = { points = TREAT_COMFORT, text = "had a treat" } end
    for _, reason in ipairs(reasons) do sum = sum + reason.points end
    return math.max(-MOST_MOOD, math.min(MOST_MOOD, sum)), reasons
end

-- Somebody pays for something that is not on a stall's list. The money goes the same way as at a stall.
function Plan.pay(saved, id, amount)
    payTill(saved, id, amount, { spent = 0, sales = 0 })
end

return Plan
