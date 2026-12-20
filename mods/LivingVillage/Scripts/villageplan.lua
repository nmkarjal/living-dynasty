-- The calculated plan for the whole village, without any game access, so tools/test_villageplan.py can run it.
--
-- She hands out the working hours of one day in small portions. Whoever is furthest from what is needed gets the next one. A portion pays
-- for its whole chain (bread: flour, water, grain), or it is not given at all. So no chain starves another, nothing is promised twice, and
-- when something can't be made we know the one thing that is missing.
--
-- village: season 0 to 3, stock (item -> count in the storages), info (item -> { weight, storage, price, hp }), foods (item -> value),
--          foodPerDay, waterPerDay (buckets), firewoodPerDay, groups (name -> days left), use (item -> average used per day),
--          demand (item -> count for buildings and other modules), room ({ food, resource } in kg until tomorrow), spareRoom (the same, what work in spare time must leave free),
--          tools (job -> { left, wear, days } in points), toolItems (job -> tools, best first), spare (item -> count for when there is time),
--          keep (item -> count that stays for sowing), menu (list of dishes), lastOnMenu (item -> days ago), idle (item -> workplace that could make it but has no worker)
--          works (list of { id, name, hours (working hours a day times skill), chest (item -> count in its own chest), products })
-- product: key, item, makes, costs, rate (crafts per hour and skill level now), inSeason, locked, tool, wear, noTool, isYours, now (percent)
local Plan = {}

Plan.SURVIVAL, Plan.DAILY, Plan.NORMAL, Plan.YOURS, Plan.SPARE = 1, 2, 3, 4, 5

local PORTIONS = 8 -- what a need gets today is handed out in this many steps
local SMALLEST_PORTION = 2000 -- smaller than this part of a need is not worth a try
local CATCH_UP = 3 -- days in which a gap is closed, so the work is the same every day instead of all or nothing
local DEEPEST = 6 -- ingredients of ingredients of ...
local MARGIN = 1.1 -- a little more than calculated: the first and last minutes of a day are lost (2 to 3% in our saves)
local STEP = 5 -- percentages move in steps of five, like in the game's menu
local TROUBLE = 0.66 -- below this share of the reserve it is about survival
local SOME = 3 -- crafts that have to be in stock before something nobody makes counts as an ingredient we have
local WATER, FIREWOOD = "BucketWithWater", "Firewood"
local COOKS = { Kitchen = true, Tavern = true }
local EMPTY = {}

---------------------------------------------------------------- small helpers
local function count(map, item)
    return map[item] or 0
end

-- Everything a portion changes is written down first, so it can be taken back when its chain breaks.
local function change(p, map, key, value)
    p.changes = p.changes + 1
    p.journal[p.changes] = { map, key, map[key] }
    map[key] = value
end

local function undo(p, mark)
    for index = p.changes, mark + 1, -1 do
        local entry = p.journal[index]
        entry[1][entry[2]] = entry[3]
    end
    p.changes = mark
end

local function storageOf(p, item)
    local info = p.village.info[item]
    return info and info.storage or "resource"
end

local function weightOf(p, item)
    local info = p.village.info[item]
    return info and info.weight or 0
end

---------------------------------------------------------------- what can be made, and how dear it is
-- Who can make what today. What can't be made keeps the reason.
local function findMakers(p)
    for index, work in ipairs(p.village.works) do
        p.left[index], p.hours[index], p.why[index] = work.hours, {}, {}
        for position, product in ipairs(work.products) do
            local item = product.item
            if product.locked then p.unmade[item] = p.unmade[item] or { item = item, why = "locked", place = work.name }
            elseif not product.inSeason or (product.rate or 0) <= 0 then p.unmade[item] = p.unmade[item] or { item = item, why = "season", place = work.name }
            elseif work.hours > 0 then
                p.makers[item] = p.makers[item] or {}
                table.insert(p.makers[item], { work = index, position = position, product = product })
            end
        end
    end
    for item, place in pairs(p.village.idle or EMPTY) do
        if not p.makers[item] then p.unmade[item] = { item = item, why = "idle", place = place } end
    end
end

-- What one piece costs, as a share of a working day, ingredients included. Second value: the thing that is missing when it can't be made.
local function price(p, item, depth)
    local known = p.prices[item]
    if known then return known.share, known.missing end
    local best, missing = math.huge, p.unmade[item] or { item = item, why = "nobody" }
    if depth <= DEEPEST then
        p.prices[item] = { share = math.huge, missing = { item = item, why = "circle" } } -- milk needs cheese needs milk
        for _, maker in ipairs(p.makers[item] or EMPTY) do
            local product, work = maker.product, p.village.works[maker.work]
            local share, lacks = 1 / (product.rate * work.hours), nil
            for _, cost in ipairs(product.costs) do
                local ready = count(p.village.stock, cost.item) - count(p.village.keep, cost.item) + count(work.chest or EMPTY, cost.item)
                local each, root = price(p, cost.item, depth + 1)
                -- What lies there already is cheap, and the only way for things nobody makes.
                if ready >= SOME * cost.count then each, root = each == math.huge and 0 or each / 4, nil end
                if root then lacks = lacks or root else share = share + each * cost.count end
            end
            maker.share, maker.lacks = lacks and math.huge or share / product.makes, lacks
            if maker.share < best then best = maker.share end
            if lacks then missing = lacks end
        end
    end
    p.prices[item] = { share = best, missing = best == math.huge and missing or nil }
    return best, p.prices[item].missing
end

-- The cheapest recipe first. For the same recipe whoever makes it already, so one Woodshed saws and the other one fells.
local function sortMakers(p)
    for item, makers in pairs(p.makers) do
        price(p, item, 0)
        local dearness = {}
        for _, maker in ipairs(makers) do
            local share = (maker.product.now or 0) > 0 and maker.share * 0.6 or maker.share -- no change of recipe for a small gain
            dearness[maker.product.key] = math.min(dearness[maker.product.key] or 1e9, share)
        end
        table.sort(makers, function(a, b)
            local x, y = a.product, b.product
            if dearness[x.key] ~= dearness[y.key] then return dearness[x.key] < dearness[y.key] end
            if x.key ~= y.key then return x.key < y.key end
            if (x.now or 0) ~= (y.now or 0) then return (x.now or 0) > (y.now or 0) end
            if x.rate ~= y.rate then return x.rate > y.rate end
            return a.work < b.work
        end)
    end
end

---------------------------------------------------------------- one portion
local make

-- Ingredients come from the workplace's own chest, then from the storage, the rest has to be made.
-- What a more important need has claimed stays untouched.
local function take(p, maker, item, amount, depth, need)
    local chest = p.chests[maker.work]
    local inChest = math.min(count(chest, item), amount)
    if inChest > 0 then
        change(p, chest, item, chest[item] - inChest)
        amount = amount - inChest
    end
    local claim = p.claims[item]
    local free = count(p.village.stock, item) - count(p.taken, item) - count(p.village.keep, item) - (claim and claim ~= need and claim.tier <= need.tier and claim.claimed or 0)
    local ready = math.max(0, math.min(free, amount))
    if ready > 0 then change(p, p.taken, item, count(p.taken, item) + ready) end
    -- Less than a hundredth of a piece is only rounding.
    if amount - ready > 0.01 then return make(p, item, amount - ready, depth + 1, need) end
    return nil
end

-- Without a tool nothing can be made, so the first one belongs to the chain. The best one the village can make.
local function getTool(p, job, depth, need)
    local list = p.village.toolItems[job] or EMPTY
    local reason = { item = list[#list] or "tool", why = "tool", job = job }
    if p.getting[job] then return reason end -- an iron hammer is forged with a hammer
    p.getting[job] = true
    for _, tool in ipairs(p.village.toolItems[job] or EMPTY) do
        local mark = p.changes
        local problem = p.makers[tool] and make(p, tool, 1, depth + 1, need)
        if p.makers[tool] and not problem then
            change(p, p.toolsLeft, job, math.max(1, p.village.info[tool].hp or 1))
            reason = nil
            break
        end
        undo(p, mark)
        if problem and problem.why == "hours" then reason = problem end -- it could be made, only not today
    end
    p.getting[job] = nil
    return reason
end

local function craft(p, maker, crafts, depth, need)
    local product, index = maker.product, maker.work
    local hours = crafts / product.rate
    change(p, p.left, index, p.left[index] - hours)
    change(p, p.hours[index], maker.position, count(p.hours[index], maker.position) + hours)
    if not p.why[index][maker.position] then change(p, p.why[index], maker.position, depth == 0 and need.why or "for " .. tostring(need.goal or need.item)) end

    if (product.tool or 0) > 0 and (product.wear or 0) > 0 and count(p.toolsLeft, product.tool) <= 0 then
        local reason = getTool(p, product.tool, depth, need)
        if reason then return reason end
    end
    local kind = storageOf(p, product.item)
    change(p, p.room, kind, count(p.room, kind) - weightOf(p, product.item) * crafts * product.makes)
    for _, cost in ipairs(product.costs) do
        local amount = crafts * cost.count
        local home = storageOf(p, cost.item)
        change(p, p.room, home, count(p.room, home) + weightOf(p, cost.item) * amount)
        local reason = take(p, maker, cost.item, amount, depth, need)
        if reason then return reason end
    end
    return nil
end

-- Returns nil when it worked, otherwise what stands in the way: { item, why, place }.
make = function(p, item, amount, depth, need)
    local makers, reason = p.makers[item], nil
    if not makers then return p.unmade[item] or { item = item, why = "nobody" } end
    if depth > DEEPEST then return { item = item, why = "circle" } end
    local missing = amount
    for _, maker in ipairs(makers) do
        if missing <= 0.01 * amount then break end
        local product = maker.product
        local possible = math.min(missing / product.makes, p.left[maker.work] * product.rate)
        if maker.lacks then reason = reason or maker.lacks
        elseif possible * product.makes < 0.05 * amount then reason = { item = item, why = "hours", place = p.village.works[maker.work].name, work = maker.work }
        else
            local mark = p.changes
            local problem = craft(p, maker, possible, depth, need)
            if problem then
                undo(p, mark)
                reason = problem
            else
                missing = missing - possible * product.makes
            end
        end
    end
    if missing > 0.01 * amount then return reason or { item = item, why = "hours", place = p.village.works[makers[1].work].name, work = makers[1].work } end
    return nil
end

-- One piece of work that either happens completely or not at all. A full storage only takes what makes it lighter.
local function portion(p, item, amount, need)
    p.changes = 0
    local before = { food = p.room.food, resource = p.room.resource }
    local reason = make(p, item, amount, 0, need)
    if not reason then
        for kind, was in pairs(before) do
            local least = need.tier == Plan.SPARE and p.village.spareRoom[kind] or 0
            if p.room[kind] < least and p.room[kind] < was - 0.001 then reason = { item = item, why = "room", place = kind } end
        end
    end
    if reason then undo(p, 0); return reason end
    p.have[item] = count(p.have, item) + amount
    return nil
end

---------------------------------------------------------------- what the village needs
-- need: item (or isFood, isTool with job), tier, target (how many there should be), stock, used (what goes out today), why.
-- quota = how much is made today: what is used, and a part of what is missing. made = how much of it has been handed out.

-- The smallest share of a day is 5%. For quick work that is a lot: 64 salted meat in this village. So small wishes are made in one batch, once half
-- of it is gone, instead of far too much every day.
local function inBatches(p, need)
    local maker = need.item and p.makers[need.item] and p.makers[need.item][1]
    if not maker then return end
    local batch = STEP / 100 * p.village.works[maker.work].hours * maker.product.rate * maker.product.makes
    if need.quota >= batch / 2 then return end
    need.quota = need.stock - need.used < need.target / 2 and math.min(batch, 5 * need.target) or 0
end

local function add(p, need)
    need.stock, need.used, need.made = need.stock or count(p.village.stock, need.item), need.used or 0, 0
    need.quota = need.used + (need.target - need.stock) / (need.isUrgent and 1 or CATCH_UP)
    if need.quota > 0 then inBatches(p, need) end
    if need.target <= 0 or need.quota <= 0.005 * need.target then
        need.quota, need.done = 0, true
    end
    p.needs[#p.needs + 1] = need
    if not need.item or need.tier >= Plan.YOURS then return end
    need.claimed = math.min(need.target, need.stock)
    local claim = p.claims[need.item]
    if not claim or need.tier < claim.tier then p.claims[need.item] = need end
end

local function tierOf(days, reserve)
    return days < reserve * TROUBLE and Plan.SURVIVAL or Plan.DAILY
end

local function addSurvival(p, settings)
    local v, reserve = p.village, settings.reserveDays
    for _, group in ipairs({ "water", "firewood", "food" }) do
        local perDay = group == "water" and v.waterPerDay or group == "firewood" and v.firewoodPerDay or v.foodPerDay
        local item = group == "water" and WATER or group == "firewood" and FIREWOOD or nil
        local days = v.groups[group]
        local tier = tierOf(days, reserve)
        if perDay > 0 then
            add(p, { item = item, isFood = group == "food", goal = group, tier = tier, isUrgent = tier == Plan.SURVIVAL, 
                target = item and settings.targets[item] or (reserve + 1) * perDay, -- a day more, so it never dips below
                stock = days * perDay, used = perDay, why = tier == Plan.SURVIVAL and "survival: " .. group or group .. " for the day" })
        end
    end
end

local function addTools(p, settings)
    for job, tool in pairs(p.village.tools) do
        if tool.wear > 0 and p.village.toolItems[job] then
            local tier = tool.days < 1 and Plan.SURVIVAL or Plan.DAILY
            add(p, { isTool = true, job = job, goal = "tools", tier = tier, isUrgent = tier == Plan.SURVIVAL, target = settings.toolDays * tool.wear, stock = tool.left, used = tool.wear,
                why = "tools are wearing out" })
        end
    end
end

local function addNormal(p, settings)
    local v, isTool = p.village, {}
    for _, list in pairs(v.toolItems) do
        for _, name in ipairs(list) do isTool[name] = true end
    end
    -- Builders wait for their material, so that gap is closed as fast as possible.
    for item, amount in pairs(v.demand) do add(p, { item = item, tier = Plan.NORMAL, isUrgent = true, target = amount, why = "for a building" }) end
    for item, amount in pairs(settings.targets) do
        if item ~= WATER and item ~= FIREWOOD then add(p, { item = item, tier = Plan.NORMAL, target = amount, used = v.use[item], why = "you want this many" }) end
    end
    for item, perDay in pairs(v.use) do
        -- Food, water and firewood have their own rules, and tools too, except buckets and skins that are used up as an ingredient.
        local isOwn = v.foods[item] or item == WATER or item == FIREWOOD or isTool[item] or settings.targets[item]
        if perDay > 0 and not isOwn and (p.makers[item] or p.unmade[item]) then
            add(p, { item = item, tier = Plan.NORMAL, target = math.max(settings.minStock, perDay * settings.reserveDays), used = perDay, why = "running low" })
        end
    end
    -- A small fresh stock of every dish, even when people could live on something else for weeks.
    for _, dish in ipairs(p.menu) do
        add(p, { item = dish, isDish = true, tier = Plan.NORMAL, target = math.max(2, v.foodPerDay / #p.menu / v.foods[dish]), used = v.use[dish], why = "on the menu" })
    end
    for _, work in ipairs(v.works) do
        for _, product in ipairs(work.products) do
            if product.isYours and not v.foods[product.item] and not isTool[product.item] and not settings.targets[product.item] then
                add(p, { item = product.item, tier = Plan.YOURS, target = settings.defaultStock, why = "you switched it on" })
            end
        end
    end
    for item, amount in pairs(v.spare) do
        if p.makers[item] then add(p, { item = item, tier = Plan.SPARE, target = amount, why = "spare time" }) end
    end
end

---------------------------------------------------------------- the menu
local function mainIngredient(p, product)
    local best, most = product.item, 0
    for _, cost in ipairs(product.costs) do
        local worth = cost.item ~= WATER and cost.count * ((p.village.info[cost.item] or EMPTY).price or 0) or 0
        if worth > most then best, most = cost.item, worth end
    end
    return best
end

-- At least one ingredient that isn't water or a bowl lies around for a month.
local function hasPlenty(p, product)
    for _, cost in ipairs(product.costs) do
        if cost.item ~= WATER and p.village.stock[cost.item] and storageOf(p, cost.item) == "food" and p.village.stock[cost.item] >= 30 * cost.count then return true end
    end
    return false
end

-- Every dish the village can make now with its value for the menu, and for the others the one thing that is missing.
local function dishes(p)
    local possible, seen = {}, {}
    for _, work in ipairs(p.village.works) do
        for _, product in ipairs(work.products) do
            local item, value = product.item, p.village.foods[product.item]
            if value and value >= 0.05 and #product.costs > 0 and not seen[item] and not product.locked then
                seen[item] = true
                local share, missing = price(p, item, 0)
                if missing then
                    p.blocked[missing.item] = p.blocked[missing.item] or { reason = missing, dishes = {}, value = 0 }
                    local entry = p.blocked[missing.item]
                    entry.dishes[#entry.dishes + 1], entry.value = item, entry.value + value
                else
                    local days = math.min(p.village.lastOnMenu[item] or 12, 12)
                    possible[#possible + 1] = { item = item, main = mainIngredient(p, p.makers[item][1].product),
                        -- Not eaten for a while counts most. Then a real meal rather than dried meat, what you picked yourself, filling for its work,
                        -- and using up what there is plenty of.
                        score = (1 + days / 4) * (COOKS[work.name] and 3 or 1) * (product.isYours and 1.3 or 1) * (value / share) ^ 0.25 * (hasPlenty(p, product) and 1.3 or 1) }
                end
            end
        end
    end
    return possible
end

-- Keeps the menu of yesterday except for the dish that was on it longest, and fills up with what people haven't had for a while.
local function writeMenu(p, settings)
    local possible, taken, mains = dishes(p), {}, {}
    local byName = {}
    for _, dish in ipairs(possible) do byName[dish.item] = dish end
    local function choose(dish)
        p.menu[#p.menu + 1], taken[dish.item] = dish.item, true
        mains[dish.main] = count(mains, dish.main) + 1
    end
    for _, item in ipairs(p.village.menu or EMPTY) do
        if byName[item] and #p.menu < settings.dishes then choose(byName[item]) end
    end
    while #p.menu < settings.dishes do
        local best, most = nil, 0
        for _, dish in ipairs(possible) do
            local score = dish.score * 0.6 ^ count(mains, dish.main)
            if not taken[dish.item] and (score > most or score == most and best and dish.item < best.item) then best, most = dish, score end
        end
        if not best then break end
        choose(best)
    end
    p.possible = #possible
end

-- Food that fills the day: the menu first, then everything else people can eat, the most filling for its work first.
local function writeFoods(p)
    local onMenu, others = {}, {}
    for _, item in ipairs(p.menu) do onMenu[item] = true end
    for item, value in pairs(p.village.foods) do
        if p.makers[item] and not onMenu[item] then
            local share, missing = price(p, item, 0)
            if not missing and share > 0 then others[#others + 1] = { item = item, worth = value / share } end
        end
    end
    table.sort(others, function(a, b)
        if a.worth ~= b.worth then return a.worth > b.worth end
        return a.item < b.item
    end)
    for _, item in ipairs(p.menu) do p.foods[#p.foods + 1] = { item = item, isDish = true } end
    for _, entry in ipairs(others) do p.foods[#p.foods + 1] = entry end
end

---------------------------------------------------------------- handing out the day
local function giveFood(p, need, points)
    local v, reason = p.village, nil
    while true do
        local best, lowest = nil, math.huge
        for _, food in ipairs(p.foods) do
            if not food.stuck then
                if not food.isDish then best = best or food; break end
                -- Mostly by what is made today, so the kitchen doesn't cook only one thing today and only the other tomorrow.
                local ratio = (count(p.have, food.item) - count(v.stock, food.item) * (1 - 1 / CATCH_UP)) * v.foods[food.item]
                if ratio < lowest then best, lowest = food, ratio end
            end
        end
        if not best then return reason or { item = "food", why = "nobody" } end
        reason = portion(p, best.item, points / v.foods[best.item], need)
        if not reason then return nil end
        best.stuck = reason
    end
end

local function giveTool(p, need, points)
    local reason
    for _, tool in ipairs(p.village.toolItems[need.job]) do
        local hp = p.village.info[tool].hp or 0
        if p.makers[tool] and hp > 0 then
            reason = portion(p, tool, points / hp, need)
            if not reason then
                p.bestTool[need.job] = p.bestTool[need.job] or tool
                p.toolsLeft[need.job] = count(p.toolsLeft, need.job) + points
                return nil
            end
        end
    end
    return reason or { item = p.village.toolItems[need.job][1], why = "nobody" }
end

local function give(p, need, size)
    if need.isFood then return giveFood(p, need, size) end
    if need.isTool then return giveTool(p, need, size) end
    return portion(p, need.item, size, need)
end

local function emptiest(p)
    local best, lowest = nil, math.huge
    for _, need in ipairs(p.needs) do
        if not need.done then
            -- Drinking and a warm house come before baking, which needs water as well.
            local rank = need.tier * 100 + need.made / need.quota - ((need.goal == "water" or need.goal == "firewood") and 10 or 0)
            if rank < lowest then best, lowest = need, rank end
        end
    end
    return best
end

-- settings: reserveDays, minStock, defaultStock, toolDays, keepBusy, targets, dishes (how many on the menu)
function Plan.start(village, settings)
    local p = { village = village, settings = settings, makers = {}, unmade = {}, prices = {}, left = {}, hours = {}, why = {}, taken = {}, claims = {},
        chests = {}, toolsLeft = {}, room = { food = village.room.food, resource = village.room.resource }, have = {}, needs = {}, menu = {}, foods = {},
        getting = {}, blocked = {}, bestTool = {}, journal = {}, changes = 0, possible = 0 }
    for item, amount in pairs(village.stock) do p.have[item] = amount end
    for index, work in ipairs(village.works) do
        p.chests[index] = {}
        for item, amount in pairs(work.chest or EMPTY) do p.chests[index][item] = amount end
    end
    for job, tool in pairs(village.tools) do p.toolsLeft[job] = tool.left end
    findMakers(p)
    sortMakers(p)
    return p
end

-- Second step, because the first one is already a good piece of work for one tick.
function Plan.prepare(p)
    writeMenu(p, p.settings)
    writeFoods(p)
    addSurvival(p, p.settings)
    addTools(p, p.settings)
    addNormal(p, p.settings)
    -- pairs() has no fixed order, and the same village should always get the same plan.
    table.sort(p.needs, function(a, b)
        if a.tier ~= b.tier then return a.tier < b.tier end
        local x, y = tostring(a.item or a.goal) .. tostring(a.job or ""), tostring(b.item or b.goal) .. tostring(b.job or "")
        if x ~= y then return x < y end
        return a.target > b.target
    end)
end

-- What was made for one need also counts for others that want the same thing: a stew for the menu fills people as well.
local function credit(p, need, made)
    need.made = need.made + made
    for _, other in ipairs(p.needs) do
        if other ~= need and other.item and other.item == need.item and not other.done then other.made = other.made + made end
    end
    if need.made >= 0.99 * need.quota then need.done = true end
end

-- Not enough time for a whole portion: the next ones are smaller, until a piece of the day is left that is not worth it. Without this a huge
-- shortage would get nothing at all, because even an eighth of it is more than a day's work.
local function makeSmaller(p, need)
    need.portion = need.portion / 2
    if need.portion < need.quota / SMALLEST_PORTION then return false end
    if need.isFood then
        for _, food in ipairs(p.foods) do
            if food.stuck and food.stuck.why == "hours" then food.stuck = nil end
        end
    end
    return true
end

-- Hands out some portions. Returns true when the day is full or nothing is needed any more.
function Plan.step(p, portions)
    for _ = 1, portions do
        local need = emptiest(p)
        if not need then return true end
        if need.made >= 0.99 * need.quota then need.done = true
        else
            need.portion = need.portion or need.quota / PORTIONS
            local size = math.min(need.quota - need.made, need.portion)
            local reason = give(p, need, size)
            if not reason then credit(p, need, size)
            elseif reason.why ~= "hours" or not makeSmaller(p, need) then need.done, need.stuck = true, reason end
        end
    end
    return false
end

---------------------------------------------------------------- the result
-- Percentages in steps of five that never add up to more than 100.
local function percentages(p, index)
    local work, result, sum = p.village.works[index], {}, 0
    for position = 1, #work.products do
        local hours = count(p.hours[index], position)
        local share = work.hours > 0 and 100 * hours * MARGIN / work.hours or 0
        local percent = math.floor(share / STEP + 0.5) * STEP
        if percent == 0 and share >= 0.5 then percent = STEP end
        result[position] = percent
        sum = sum + percent
    end
    while sum > 100 do
        local largest = 1
        for position = 2, #result do
            if result[position] > result[largest] then largest = position end
        end
        result[largest], sum = result[largest] - STEP, sum - STEP
    end
    return result, sum
end

-- Somebody without any work complains, so they get one small task that costs nothing. Whatever they do already is fine.
local function keepBusy(p, index, result)
    local best, most
    for position, product in ipairs(p.village.works[index].products) do
        if product.inSeason and not product.locked and (product.rate or 0) > 0 and #product.costs == 0 and not product.noTool
            and ((product.tool or 0) == 0 or count(p.toolsLeft, product.tool) > 0) and p.room[storageOf(p, product.item)] > 0 then
            local rank = ((product.now or 0) > 0 and 2 or 0) + (product.isYours and 1 or 0) - math.min(0.9, count(p.village.stock, product.item) / 1000)
            if not most or rank > most then best, most = position, rank end
        end
    end
    if best then result[best], p.why[index][best] = p.settings.keepBusy, "nothing needed, kept busy" end
end

-- plan.percent[work][product], plan.why[work][product] (nil = not needed), plan.load[work] = share of the day that is used.
function Plan.finish(p)
    p.percent, p.load = {}, {}
    for index, work in ipairs(p.village.works) do
        local result, sum = percentages(p, index)
        p.load[index] = work.hours > 0 and 1 - p.left[index] / work.hours or 0
        if sum == 0 and p.settings.keepBusy > 0 then keepBusy(p, index, result) end
        p.percent[index] = result
    end
    return p
end

-- How far an item is from being needed: 1 = exactly enough, 3 = three times too much, math.huge = nobody asks for it.
function Plan.plenty(p, item)
    local v, lowest = p.village, math.huge
    for _, need in ipairs(p.needs) do
        local isMeant = need.item == item or need.isFood and v.foods[item]
        for _, tool in ipairs(need.isTool and v.toolItems[need.job] or EMPTY) do isMeant = isMeant or tool == item end
        if isMeant and need.tier < Plan.SPARE then lowest = math.min(lowest, need.stock / math.max(need.target, 0.01)) end
    end
    -- Ingredients: what today's plan takes, and what was used lately.
    local needed = count(p.taken, item) + 2 * count(v.use, item)
    if needed > 0 then lowest = math.min(lowest, count(v.stock, item) / needed) end
    return lowest
end

-- What is missing most, worst first: { reason = { item, why, place, work, job }, needs = list, dishes = list, tier }.
-- Time that is too short and a full storage are reported as well, they have other cures.
function Plan.problems(p)
    local byItem, list = {}, {}
    local function entry(reason)
        local key = reason.why .. tostring(reason.why == "hours" and reason.place or reason.why == "room" and reason.place or reason.item)
        if not byItem[key] then
            byItem[key] = { reason = reason, needs = {}, dishes = {}, tier = Plan.SPARE }
            list[#list + 1] = byItem[key]
        end
        return byItem[key]
    end
    for _, need in ipairs(p.needs) do
        if need.stuck and need.tier <= Plan.NORMAL and need.stock < 0.95 * need.target then
            local problem = entry(need.stuck)
            problem.needs[#problem.needs + 1] = need
            problem.tier = math.min(problem.tier, need.tier)
        end
    end
    for _, blocked in pairs(p.blocked) do
        local problem = entry(blocked.reason)
        for _, dish in ipairs(blocked.dishes) do problem.dishes[#problem.dishes + 1] = dish end
        problem.value = blocked.value
    end
    table.sort(list, function(a, b)
        if a.tier ~= b.tier then return a.tier < b.tier end
        if (a.value or 0) ~= (b.value or 0) then return (a.value or 0) > (b.value or 0) end
        return tostring(a.reason.item) < tostring(b.reason.item)
    end)
    return list
end

return Plan
