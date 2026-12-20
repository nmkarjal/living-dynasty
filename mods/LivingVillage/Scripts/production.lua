-- Auto Production Manager: works out every morning what the village needs, and gives the work out so that every chain gets what it takes.
--
-- The calculation is in villageplan.lua: food, water, firewood and tools first, then buildings, what gets used up and the menu, then what you
-- had switched on, then spare time. The plan holds for a day. It changes earlier only when something is new, in trouble, or pointless.
-- If the calculation fails, for example after a game update, the simple rules of planner.lua take over: they only need stocks, no rates.
-- Workplaces you change by hand are left alone until you give them back.
local Core = require("core")
local World = require("world")
local Planner = require("planner")
local Demand = require("demand")

-- Each of these may be missing. Without them the simple rules still work.
local function optional(file)
    local ok, module = pcall(require, file)
    if ok then return module end
    Core.log("ERROR " .. file .. " can't be loaded, so I use the simple rules: " .. tostring(module))
    return nil
end
local Plan, Advice, Game = optional("villageplan"), optional("villageadvice"), optional("production_game")

local Production = { name = "Production Manager" }

-- servings: the game counts every time somebody drinks. 50 times were exactly 5 buckets (two saves, 2026-12-20).
-- value: how much is in a full one, in the same points as food. Everybody needs 0.3 a day.
local WATER = { BucketWithWater = { servings = 10, value = 2 }, WaterskinWithWater = { servings = 4, value = 1 } }
local THIRST = 0.3
local FIREWOOD = "Firewood"
-- Firewood per person and day, by season. Summer and autumn from our saves, spring and winter are guesses (hardtimes_plan.lua has the same ones).
local FIREWOOD_PER_DAY = { 3.5, 1.1, 3.5, 7 }
local AUTUMN = 2
local TROUBLE = 0.66 -- below this share of the reserve a group may also get products you did not switch on
local HOURS_BETWEEN_CHANGES = 24
local HOURS_BETWEEN_TOOL_CHECKS = 12
local JOB_NAMES = { [1] = "Axes", [3] = "Skinning knives", [4] = "Hammers", [5] = "Hoes", [11] = "Seed bags", [19] = "Fishing spears" }
local STORAGE_FULL = 0.98
local WORKING_HOURS = 10 -- production runs from 8:00 to 18:00
local RECRUIT = 3 -- the skill of a normal recruit
local MORNING = 5 -- a new plan every day before work starts
local HOURS_BETWEEN_PLANS = 3 -- when something can't wait until tomorrow
local WORTH_A_CHANGE = 30 -- percent. Below that a workplace doing pointless things can wait until the morning
local ITEMS_PER_TICK = 40
local PORTIONS_PER_TICK = 25
local TICKS_FOR_BUILDERS = 125 -- 25 seconds. After loading, the builders need a moment to find what is being built
local DAYS_ON_MENU = 3 -- every so many days one dish makes room for another
local SEEDS = { WheatGrain = 60, RyeGrain = 60, OatGrain = 60, FlaxGrain = 60, PoppySeed = 60 } -- never milled or eaten when there is a farm
-- When nothing else is to do: the material for one more small house, and some fertilizer for the next sowing.
local SPARE = { Log = 60, Plank = 40, Rock = 40, Stick = 60, Straw = 60 }
local SPARE_FARM = { Fertilizer = 60 }
local IS_INGREDIENT = { [10] = true, [14] = true } -- waterskins and buckets are used up by the Well, they are no tools here
local LEFT_FREE = 0.2 -- of a storage. Work in spare time never fills the rest
local WINTER_DAYS = 10 -- of winter firewood that are put aside in autumn, if there is time and room
local MATERIALS = { Log = "logs", Plank = "planks", Rock = "stones", Stick = "sticks", Straw = "straw", LinenFabric = "linen fabric" }

local settings = {
    reserveDays = Core.number("reserve_days", 3),
    minStock = Core.number("min_stock", 10),
    defaultStock = Core.number("default_stock", 20),
    keepBusy = Core.number("keep_busy", 5),
    foodKinds = math.max(1, Core.number("food_kinds", 5)),
    dishes = math.max(1, Core.number("dishes", 8)),
    toolDays = math.max(1, Core.number("tool_days", 7)),
    targets = Core.numbersWithPrefix("target."),
}
local warnAt = Core.number("storage_warning", 90) / 100

-- Stored on this computer: on = module running.
-- Stored with the village, because the percentages are in the save as well: orig/<building>/<product> = your own percentages from before,
-- taken/<building> = those are stored, last/<building> = what we set last, lock/<building> = hands off,
-- plus/<building>/<product> = added in trouble ("1") or because the village needs it ("wanted"),
-- use/<item> = average used per day, menu = dishes, since/<dish> and ate/<dish> = days, day = days counted
local store = Core.store("production")
local saved = store

local jobs, hours, lastHour, demandSeen = {}, 0, nil, 0
local lastTime, waiting, plannedAt, plannedDay = nil, 0, nil, nil
local current -- the plan and the state of the last round, for other modules
local shown = {} -- what was planned and how much should come out, to compare it with what was really made
local idlePlaces, idleCheckedAt = {}, nil -- item -> workplace without a worker that could make it
local chests, chestsReadAt, crowded = {}, nil, {}
local running, learned = nil, {} -- the job that is not finished yet, and recipes that are known
local changedAt, warnedAt = {}, {}
local summary = "No plan yet."
local toolsInChests, toolsCheckedAt = {}, nil
local toolReport = {} -- for the needs page: { job, days, maker }
local notStarted = {} -- why something needed was not started, so the log says it once

-- Who manages. Set by spouse.lua, nil = the mod itself.
Production.speaker = nil

local function say(text)
    Core.say(text, Production.speaker)
end

local function join(list)
    local parts = {}
    for index = 1, #list do parts[index] = tostring(math.floor(list[index])) end
    return table.concat(parts, "/")
end

local function split(text)
    local list = {}
    for value in text:gmatch("%d+") do list[#list + 1] = tonumber(value) end
    return list
end

local function signature(products)
    local parts = {}
    for index, product in ipairs(products) do parts[index] = join(product.power) end
    return table.concat(parts, " ")
end

local function anyPower(product)
    for _, value in ipairs(product.power) do
        if value > 0 then return true end
    end
    return false
end

---------------------------------------------------------------- reading the village
-- What was used and made yesterday, water in buckets instead of servings. Days that were skipped leave an empty list.
local function yesterday()
    local used, made = World.yesterday()
    for name, kind in pairs(WATER) do
        if used[name] then used[name] = used[name] / kind.servings end
    end
    return used, made
end

-- What goes out on an average day. One quiet or skipped day must not stop everything.
local function averageUse(used)
    if saved.useDay ~= saved.day and next(used) then
        saved.useDay = saved.day
        for item, amount in pairs(used) do saved["use/" .. item] = tonumber(saved["use/" .. item]) or amount end
        for key, value in pairs(saved) do
            local item = key:match("^use/(.+)$")
            if item then
                local average = tonumber(value) + ((used[item] or 0) - tonumber(value)) * 0.3
                saved[key] = average > 0.02 and math.floor(average * 100 + 0.5) / 100 or nil
            end
        end
    end
    local average = {}
    for key, value in pairs(saved) do
        local item = key:match("^use/(.+)$")
        if item then average[item] = tonumber(value) end
    end
    return average
end

-- Shortly before the season changes she already plans for the next one, because the reserve has to last into it.
local function firewoodPerPerson(time)
    local now, left = FIREWOOD_PER_DAY[time.season + 1], Game and Game.daysLeft(time)
    if left and left <= settings.reserveDays then now = math.max(now, FIREWOOD_PER_DAY[(time.season + 1) % 4 + 1]) end
    return now
end

local function readVillage(time)
    local used, made = yesterday()
    local state = { stock = {}, groups = {}, groupOf = {}, storageFull = {}, extra = {}, fairShare = {}, toolDays = {}, tools = {}, jobOf = {},
        bestTool = {}, foodValue = World.foods(), used = used, made = made, season = time.season, demand = Demand.all() }
    local people = World.population()

    local foodStock, foodUsed = 0, 0
    for name, value in pairs(state.foodValue) do
        state.stock[name] = World.stock(name)
        state.groupOf[name] = "food"
        foodStock = foodStock + state.stock[name] * value
        foodUsed = foodUsed + (state.used[name] or 0) * value
    end
    -- A villager eats about 0.3 a day. Yesterday's list also counts ingredients, so don't believe more than double.
    local foodPerDay = math.max(people * 0.3, math.min(foodUsed, people * 0.6))

    local waterStock, waterUsed = 0, 0
    for name, kind in pairs(WATER) do
        state.stock[name] = World.stock(name)
        state.groupOf[name] = "water"
        waterStock = waterStock + state.stock[name] * kind.value
        waterUsed = waterUsed + (state.used[name] or 0) * kind.value
    end
    local waterPerDay = math.max(people * THIRST, math.min(waterUsed, people * THIRST * 2), 0.1)
    state.stock[FIREWOOD] = World.stock(FIREWOOD)
    state.groupOf[FIREWOOD] = "firewood"
    state.firewoodPerDay = math.max(state.used[FIREWOOD] or 0, people * firewoodPerPerson(time), 1)

    state.groups.food = foodStock / math.max(foodPerDay, 0.1)
    state.groups.water = waterStock / waterPerDay
    state.groups.firewood = state.stock[FIREWOOD] / state.firewoodPerDay
    -- People burn sticks, logs and planks as well once the firewood is gone (the game's own list), so builders have to wait then.
    Demand.firewoodShort = state.groups.firewood < settings.reserveDays * TROUBLE
    state.people = people
    state.foodPerDay = foodPerDay
    state.waterPerDay = waterPerDay / WATER.BucketWithWater.value
    return state
end

-- Variety: the reserve is shared between the kinds of food the village can make now, up to food_kinds.
-- With only one kind, that kind simply gets everything.
local function shareFood(products, state)
    local kinds, seen = 0, {}
    for _, product in ipairs(products) do
        local value = state.foodValue[product.item]
        if value and product.inSeason and not seen[product.item] and not Planner.missingIngredient(product, state) then
            seen[product.item] = value
            kinds = kinds + 1
        end
    end
    for name, value in pairs(seen) do
        state.fairShare[name] = settings.reserveDays * state.foodPerDay / math.min(kinds, settings.foodKinds) / value
    end
end

-- How many kinds of food there are enough of for at least a fifth of a day's meals.
local function kindsInStorage(state)
    local kinds = 0
    for name, value in pairs(state.foodValue) do
        if state.stock[name] * value >= state.foodPerDay * 0.2 then kinds = kinds + 1 end
    end
    return kinds
end

-- Stock and storage space for one product and its ingredients.
local function learnItem(state, storages, name)
    if not state.stock[name] then state.stock[name] = World.stock(name) end
    local item = World.item(name)
    local storage = item and storages[item.storage]
    if storage and storage.weight >= storage.limit * STORAGE_FULL then state.storageFull[name] = true end
end

local function checkStorages()
    local storages = {}
    for _, kind in ipairs({ "food", "resource" }) do
        local storage = World.storage(kind)
        storages[kind] = storage
        if storage then
            local share = storage.weight / storage.limit
            local level = share >= STORAGE_FULL and "full" or share >= warnAt and "nearly full" or nil
            local key = kind .. tostring(level)
            if level and hours - (warnedAt[key] or -999) >= (level == "full" and 24 or 120) then
                warnedAt[key] = hours
                say(string.format("%s Storage is %s: %.0f of %.0f kg.%s", kind == "food" and "Food" or "Resource", level,
                    storage.weight, storage.limit, level == "full" and " I only make what fits in or uses things up." or ""))
            end
        end
    end
    return storages
end

---------------------------------------------------------------- one workplace
-- Tools. How long do they last? What is left in storages and chests, against what today's work wears down.
local function countToolsInChests()
    if toolsCheckedAt and hours - toolsCheckedAt < HOURS_BETWEEN_TOOL_CHECKS then return end
    toolsCheckedAt, toolsInChests = hours, {}
    for _, chest in ipairs(World.chests()) do
        jobs[#jobs + 1] = function()
            if not Core.isValid(chest) then return end
            for _, list in pairs(World.toolFamilies()) do
                for _, name in ipairs(list) do
                    toolsInChests[name] = (toolsInChests[name] or 0) + World.countIn(chest, name)
                end
            end
        end
    end
end

-- How many crafts a workplace makes of something in a day with the percentages it has now.
local function craftsPerDay(work, product, state)
    return (product.rate or 0) * (work.hours or 0) * (product.power[state.season + 1] or 0) / 100
end

-- job -> list of { work, wear }. Two workplaces never share the tools in their chests.
local function wearPerDay(works, state)
    local perJob, counted = {}, {}
    for _, work in ipairs(works) do
        local own = {}
        for _, product in ipairs(work.products) do
            if product.tool > 0 and anyPower(product) then
                local crafts = 0
                if work.hours and product.rate then crafts = craftsPerDay(work, product, state)
                elseif not counted[product.key] then
                    counted[product.key] = true
                    crafts = math.max((state.made[product.item] or 0) / product.makes, 1)
                end
                own[product.tool] = (own[product.tool] or 0) + crafts * product.wear
            end
        end
        for job, wear in pairs(own) do
            if wear > 0 then
                perJob[job] = perJob[job] or {}
                table.insert(perJob[job], { work = work, wear = wear })
            end
        end
    end
    return perJob
end

local function hpIn(list, countOf)
    local sum = 0
    for _, name in ipairs(list) do sum = sum + countOf(name) * World.item(name).hp end
    return sum
end

local function readTools(works, state)
    local perJob = wearPerDay(works, state)
    for job, list in pairs(World.toolFamilies()) do
        local broken = 0
        for _, name in ipairs(list) do
            state.jobOf[name] = job
            state.stock[name] = World.stock(name)
            broken = broken + ((state.use or state.used)[name] or 0) * World.item(name).hp
        end
        local inStorage, inChests = hpIn(list, function(name) return state.stock[name] end), hpIn(list, function(name) return toolsInChests[name] or 0 end)
        local wear, left, days = 0, inStorage, math.huge
        for _, user in ipairs(perJob[job] or {}) do
            local own = Game and hpIn(list, function(name) return Game.countIn(chests[user.work.id], name) end) or inChests
            wear, left = wear + user.wear, left + math.min(own, settings.toolDays * user.wear)
            days = math.min(days, (inStorage + own) / user.wear) -- whoever runs out first
        end
        -- Farmers and builders have no recipe for their work, there only the broken tools show the wear.
        if broken >= wear or not Game then
            wear, left = math.max(wear, broken), inStorage + inChests
            days = wear > 0 and left / wear or math.huge
        end
        state.tools[job] = { left = left, wear = wear, days = days }
        if wear > 0 then state.toolDays[job] = days end
    end
end

-- makers: job -> what is being made against it. reasons: job -> why nothing can be made, see villageplan.lua.
local function reportTools(state, makers, reasons)
    toolReport = {}
    for job, days in pairs(state.toolDays) do
        local maker = makers[job]
        toolReport[#toolReport + 1] = { job = job, days = days, maker = maker }
        Core.log(string.format("TOOLS job %d (%s): %.1f days left%s", job, JOB_NAMES[job] or World.toolFamilies()[job][1], days, maker and ", making " .. maker or ""))
        if days < settings.toolDays / 2 and not maker and JOB_NAMES[job] and hours - (warnedAt["tool" .. job] or -999) >= 48 then
            warnedAt["tool" .. job] = hours
            local left = days < 0.75 and "are nearly worn out" or days < 1.5 and "last about one more day" or string.format("last about %.0f more days", days)
            local reason = reasons and reasons[job]
            say(string.format("%s %s, and nobody can make new ones. %s", JOB_NAMES[job], left,
                reason and "There is no " .. Advice.word(reason.item) .. ". " .. Advice.cure(reason) or "We need a Smithy, or you bring some."))
        end
    end
end

-- Simple rules: the best tool for each job that someone can make right now.
local function checkTools(works, state)
    local makers, keys = {}, {}
    for _, work in ipairs(works) do
        for _, product in ipairs(work.products) do
            local job = state.jobOf[product.item]
            if job and (state.toolDays[job] or math.huge) < settings.toolDays and not World.isLocked(product)
                and not Planner.missingIngredient(product, state) then
                local best = makers[job]
                if not best or World.item(product.item).price > World.item(best.product.item).price then
                    makers[job] = { product = product, work = work }
                end
            end
        end
    end
    for job, maker in pairs(makers) do
        state.bestTool[maker.product.item], keys[job] = true, maker.product.key
        local key = maker.work.id .. "/" .. maker.product.key
        if not saved["orig/" .. key] and not saved["plus/" .. key] then
            saved["plus/" .. key] = "1"
            Core.log("added " .. maker.product.key .. " in " .. maker.work.name .. " because tools for job " .. job .. " run out")
        end
    end
    reportTools(state, keys)
end

-- Remembers your percentages once, before the first change.
local function takeOver(id, products)
    if saved["taken/" .. id] then return end
    saved["taken/" .. id] = "1"
    for _, product in ipairs(products) do
        local key = "orig/" .. id .. "/" .. product.key
        if anyPower(product) and not saved[key] then saved[key] = join(product.power) end
    end
end

local function isManaged(id, product)
    return saved["orig/" .. id .. "/" .. product.key] ~= nil or saved["plus/" .. id .. "/" .. product.key] ~= nil
end

-- In trouble, food, water and firewood may start even where you had them switched off.
local function addInTrouble(id, products, state)
    for _, product in ipairs(products) do
        local group = state.groupOf[product.item]
        local trouble = group ~= nil and state.groups[group] < settings.reserveDays * TROUBLE and not (group == "food" and World.isLocked(product))
        if trouble and product.inSeason and not isManaged(id, product) and not Planner.missingIngredient(product, state) then
            saved["plus/" .. id .. "/" .. product.key] = "1"
            Core.log("added " .. product.key .. " because " .. group .. " is short")
        end
    end
end

-- The village needs something and nobody makes it: every workplace that can make it starts. It stops when there is enough.
local function addWanted(works, state)
    state.needed = Planner.needed(settings, state)
    for item, amount in pairs(state.needed) do
        local makers, isMade, refused = {}, (state.stock[item] or World.stock(item)) >= amount, nil
        for _, work in ipairs(isMade and {} or works) do
            for _, product in ipairs(work.products) do
                if product.item == item then
                    if isManaged(work.id, product) then isMade = true
                    elseif not product.inSeason then refused = product.key .. " has the wrong season"
                    elseif World.isLocked(product) then refused = product.key .. " is not learned yet"
                    else makers[#makers + 1] = { work = work, product = product } end
                end
            end
        end
        if refused and not isMade and #makers == 0 and notStarted[item] ~= refused then
            notStarted[item] = refused
            Core.log(string.format("NOT STARTED the village needs %.0f %s, but %s", amount, item, refused))
        end
        for _, maker in ipairs(isMade and {} or makers) do
            saved["plus/" .. maker.work.id .. "/" .. maker.product.key] = "wanted"
            Core.log(string.format("added %s in %s because the village needs %.0f", maker.product.key, maker.work.name, amount))
        end
    end
end

-- Sets new percentages in one workplace. percent and reasons go by the position of the product, nil leaves it alone.
local function apply(work, percent, reasons, state)
    local id, wanted, parts, seasonal = work.id, {}, {}, World.isSeasonal(work.building)
    for position, product in ipairs(work.products) do
        local now, new = product.power[state.season + 1] or 0, percent[position]
        if new and new ~= now then
            local power = {}
            for season = 1, 4 do
                power[season] = (seasonal and season ~= state.season + 1) and (product.power[season] or 0) or new
            end
            wanted[position] = power
            if new > 0 and not isManaged(id, product) then saved["plus/" .. id .. "/" .. product.key] = "wanted" end
        end
        if new and (now > 0 or new > 0 or not Plan) then
            parts[#parts + 1] = string.format("%s %d->%d (%s)", product.key, now, new, reasons[position] or "not needed now")
        end
    end
    World.setPower(work.building, work.products, wanted)
    changedAt[id] = hours

    local now = World.products(work.building, state.season)
    saved["last/" .. id] = signature(now)
    local ok = saved["last/" .. id] == signature(work.products)
    for _, product in ipairs(now) do
        if (product.power[state.season + 1] or 0) > 0 and product.active and product.active[state.season + 1] ~= true then
            Core.log("ERROR " .. product.key .. " in " .. work.name .. " has work but is still switched off, so nothing will be made")
        end
    end
    Core.log(string.format("SET %s %s: %s%s", work.name, id, table.concat(parts, ", "), ok and "" or "  NOT ACCEPTED: " .. signature(now)))
end

local function planOne(work, state)
    local id, managed, positions = work.id, {}, {}
    addInTrouble(id, work.products, state)
    for index, product in ipairs(work.products) do
        if isManaged(id, product) then
            product.onlyWanted = saved["plus/" .. id .. "/" .. product.key] == "wanted"
            managed[#managed + 1] = product
            positions[#managed] = index
        elseif anyPower(product) then
            Core.log("skipped " .. work.name .. ": unexpected power on " .. product.key)
            return
        end
    end
    if #managed == 0 then return end

    local percent, reasons, blocked = Planner.planWorkplace(managed, settings, state)
    local now, urgent, byPosition, why = {}, false, {}, {}
    for index, product in ipairs(managed) do
        now[index] = product.power[state.season + 1] or 0
        byPosition[positions[index]], why[positions[index]] = percent[index], reasons[index]
        local group = state.groupOf[product.item]
        if group and state.groups[group] < settings.reserveDays * TROUBLE and percent[index] > now[index] then urgent = true end
        -- Work that can't go on is also worth an immediate change.
        if now[index] > 0 and blocked[index] then urgent = true end
    end
    if not Planner.worthChanging(now, percent) then return end
    if not urgent and hours - (changedAt[id] or -99) < HOURS_BETWEEN_CHANGES then return end
    apply(work, byPosition, why, state)
end

-- Something is wanted for a building and no workplace makes it: say so once in a while.
local function adviseOnDemand(managed, state)
    local made = {}
    for _, product in ipairs(managed) do made[product.item] = true end
    for item, wanted in pairs(state.demand) do
        if not made[item] and World.stock(item) < wanted and hours - (warnedAt["demand" .. item] or -999) >= 48 then
            warnedAt["demand" .. item] = hours
            say(string.format("The village needs %.0f %s, but nobody makes them. Switch them on in a workplace, or bring some.",
                wanted - World.stock(item), MATERIALS[item] or item))
        end
    end
end

---------------------------------------------------------------- the calculated plan
local function splitNames(text)
    local list = {}
    for name in tostring(text or ""):gmatch("[^,]+") do list[#list + 1] = name end
    return list
end

local function countDays(time)
    local date = time.season .. "/" .. time.day
    if saved.date ~= date then saved.day, saved.date = (tonumber(saved.day) or 0) + 1, date end
end

-- Yesterday's menu. Every few days the dish that has been on it longest makes room for something else.
local function lastMenu()
    local menu, day = splitNames(saved.menu), tonumber(saved.day)
    if day - (tonumber(saved.menuDay) or day) >= DAYS_ON_MENU and #menu > 1 then
        local oldest = 1
        for index, dish in ipairs(menu) do
            if (tonumber(saved["since/" .. dish]) or 0) < (tonumber(saved["since/" .. menu[oldest]]) or 0) then oldest = index end
        end
        table.remove(menu, oldest)
        saved.menuDay = day
    end
    saved.menuDay = saved.menuDay or day
    return menu
end

local function keepMenu(menu)
    for _, dish in ipairs(menu) do
        if not saved["since/" .. dish] or not (saved.menu or ""):find(dish, 1, true) then saved["since/" .. dish] = saved.day end
        saved["ate/" .. dish] = saved.day
    end
    saved.menu = table.concat(menu, ",")
end

-- What fits until tomorrow: the room there is, and what people eat, drink and burn until then. Without a storage building there is no limit.
local function roomFor(storages, state)
    local food, filling = 0, 0
    for name, value in pairs(state.foodValue) do
        food, filling = food + state.stock[name] * (World.item(name).weight or 0), filling + state.stock[name] * value
    end
    local bucket, wood = World.item("BucketWithWater") or {}, World.item(FIREWOOD) or {}
    local goesOut = { food = (filling > 0 and math.min(food, food / filling * state.foodPerDay) or 0) + state.waterPerDay * (bucket.weight or 0),
        resource = state.firewoodPerDay * (wood.weight or 0) }
    local room, spare = {}, {}
    for _, kind in ipairs({ "food", "resource" }) do
        local storage = storages[kind]
        room[kind] = storage and storage.limit - storage.weight + goesOut[kind] or 1e9
        spare[kind] = storage and storage.limit * LEFT_FREE or 0
    end
    return room, spare
end

-- Everything villageplan.lua wants to know.
local function describe(context)
    local state = context.state
    local farm, spare, tools, info, lastOnMenu = Game.hasFarm(), {}, {}, {}, {}
    for item, amount in pairs(SPARE) do spare[item] = amount end
    for item, amount in pairs(farm and SPARE_FARM or {}) do spare[item] = amount end
    if state.season == AUTUMN then spare[FIREWOOD] = WINTER_DAYS * state.people * FIREWOOD_PER_DAY[4] end
    for job, tool in pairs(state.tools) do
        if not IS_INGREDIENT[job] then tools[job] = tool end
    end
    for item in pairs(state.stock) do info[item] = World.item(item) end
    for key, value in pairs(saved) do
        local dish = key:match("^ate/(.+)$")
        if dish then lastOnMenu[dish] = tonumber(saved.day) - tonumber(value) end
    end
    local room, spareRoom = roomFor(context.storages, state)
    return { season = state.season, stock = state.stock, info = info, foods = state.foodValue, foodPerDay = state.foodPerDay, waterPerDay = state.waterPerDay,
        firewoodPerDay = state.firewoodPerDay, groups = state.groups, use = state.use, demand = state.demand, room = room, spareRoom = spareRoom, tools = tools,
        toolItems = World.toolFamilies(), spare = spare, keep = farm and SEEDS or {}, menu = lastMenu(), lastOnMenu = lastOnMenu, idle = idlePlaces, works = context.works }
end

-- May the plan change now, and why? Normally once a day, before work starts.
local function reasonToChange(context, plan)
    local time, state = context.time, context.state
    if not plannedAt then return "first plan" end
    if context.isNewWish then return "something new is needed" end
    if time.hour >= MORNING and plannedDay ~= saved.day then return "a new day" end
    if hours - plannedAt < HOURS_BETWEEN_PLANS then return nil end
    for index, work in ipairs(plan.village.works) do
        local all, pointless, stays = 0, 0, {}
        for position, product in ipairs(work.products) do
            if plan.percent[index][position] > 0 then stays[product.item] = true end
        end
        for position, product in ipairs(work.products) do
            local new = plan.percent[index][position]
            local group = state.groupOf[product.item]
            if group and state.groups[group] < settings.reserveDays * TROUBLE and new >= product.now + 10 then return group .. " is short" end
            all = all + product.now
            -- Clearly enough of it, or it can't go on. Just above the line is not enough, or the plan would go back and forth.
            if product.now > 0 and not stays[product.item] and (Plan.plenty(plan, product.item) >= 1.5 or Planner.missingIngredient(product, state)) then
                pointless = pointless + product.now
            end
        end
        if all >= WORTH_A_CHANGE and pointless * 2 >= all then return work.name .. " works on things nobody needs now" end
    end
    return nil
end

-- What should come out of it, so the next morning shows whether the calculation is right.
local function remember(plan)
    shown = { day = saved.day, hour = lastHour, items = {} }
    for index, work in ipairs(plan.village.works) do
        for position, product in ipairs(work.products) do
            local pieces = plan.percent[index][position] / 100 * work.hours * (product.rate or 0) * product.makes
            if pieces >= 1 then shown.items[product.item] = (shown.items[product.item] or 0) + pieces end
        end
    end
end

local function compare(state)
    if not shown.day or saved.day ~= shown.day + 1 then return end
    local parts = {}
    for item, planned in pairs(shown.items) do parts[#parts + 1] = string.format("%s %.0f/%.0f", item, planned, state.made[item] or 0) end
    table.sort(parts)
    Core.log("CHECK yesterday, planned/made: " .. table.concat(parts, ", "))
    shown = {}
end

local function describePlan(plan, why)
    local loads, missing = {}, {}
    for index, work in ipairs(plan.village.works) do loads[index] = string.format("%s %.0f%%", work.name, plan.load[index] * 100) end
    for index, problem in ipairs(plan.problems) do
        if index > 8 then break end
        missing[index] = string.format("%s (%s%s) for %d dishes, %d needs", tostring(problem.reason.item), problem.reason.why,
            problem.reason.place and " " .. problem.reason.place or "", #problem.dishes, #problem.needs)
    end
    Core.log(string.format("PLAN %s | menu, %d of %d possible: %s | used hours: %s", why, #plan.menu, plan.possible, table.concat(plan.menu, ", "), table.concat(loads, ", ")))
    if #missing > 0 then Core.log("MISSING " .. table.concat(missing, "; ")) end
end

---------------------------------------------------------------- what she says about it
-- Something for a building that nobody can make. Once in two days for each thing.
local function sayMissingMaterial(plan, state)
    for _, problem in ipairs(plan.problems) do
        for _, need in ipairs(problem.needs) do
            local why = problem.reason.why
            if need.why == "for a building" and why ~= "hours" and why ~= "room" and hours - (warnedAt["demand" .. need.item] or -999) >= 48 then
                warnedAt["demand" .. need.item] = hours
                local text = string.format("The village needs %.0f %s, but nobody makes them.", state.demand[need.item] - (state.stock[need.item] or 0),
                    MATERIALS[need.item] or Advice.word(need.item))
                if problem.reason.item ~= need.item then text = text .. " There is no " .. Advice.word(problem.reason.item) .. "." end
                say(text .. " " .. Advice.cure(problem.reason))
            end
        end
    end
end

-- The one ingredient that would bring the most new dishes. Not more than one hint in ten days, and the same one only after thirty.
local function sayMissingIngredient(plan)
    if hours - (warnedAt.hint or -999) < 240 then return end
    for _, problem in ipairs(plan.problems) do
        local item = problem.reason.item
        if #problem.dishes >= 2 and hours - (warnedAt["hint" .. item] or -999) >= 720 then
            for id, list in pairs(chests) do
                local count = Game.countIn(list, item)
                if count >= 20 then problem.reason.lies, problem.reason.liesIn = count, list[1].place end
            end
            local text = Advice.forDishes(problem)
            if text then
                warnedAt.hint, warnedAt["hint" .. item] = hours, hours
                say(text)
                return
            end
        end
    end
end

-- The same workplace had too little time three days in a row.
local function sayCrowded(plan)
    local isShort, helper, least = {}, nil, 0.25
    for _, problem in ipairs(plan.problems) do
        local weight = 0
        for _, need in ipairs(problem.needs) do weight = weight + (need.isDish and 1 or 3) end
        -- One dish less on the menu is no reason to complain.
        if problem.reason.why == "hours" and weight >= 3 then isShort[problem.reason.place] = true end
    end
    for index, work in ipairs(plan.village.works) do
        if plan.load[index] < least and not isShort[work.name] then helper, least = work.name, plan.load[index] end
    end
    for place in pairs(crowded) do
        if not isShort[place] then crowded[place] = nil end
    end
    for place in pairs(isShort) do
        crowded[place] = (crowded[place] or 0) + 1
        if crowded[place] >= 3 and hours - (warnedAt["crowded" .. place] or -999) >= 480 and hours - (warnedAt.crowded or -999) >= 72 then
            warnedAt["crowded" .. place], warnedAt.crowded = hours, hours
            say(Advice.forCrowded(place, helper))
            return
        end
    end
end

---------------------------------------------------------------- one round, spread over many short steps
-- Each of these is called again in the next tick as long as it returns true.
local function readWork(building, context)
    local work, items, position
    return function()
        if not Core.isValid(building) then return end
        if not work then
            local workers, id, name = World.workers(building), World.buildingId(building), World.buildingName(building)
            if workers == 0 and not context.lookForIdle then return end
            local products = World.products(building, context.time.season)
            if #products == 0 then return end
            if workers == 0 then
                for _, product in ipairs(products) do context.idle[product.item] = name end
                return
            end
            local last = saved["last/" .. id]
            if last and last ~= signature(products) and not saved["lock/" .. id] then
                saved["lock/" .. id] = "1"
                say("You changed the " .. name .. ", so I leave it alone. Press F6 next to it to give it back to me.")
            end
            if saved["lock/" .. id] then context.locked = context.locked + 1; return end
            takeOver(id, products)
            work = { building = building, id = id, name = name, products = products, chest = {}, hours = Game and WORKING_HOURS * (Game.strength(building) or workers * RECRUIT) or nil }
            items, position = {}, 0
            local isListed = {}
            local function learn(item, isIngredient)
                if isListed[item] == nil then items[#items + 1] = item end
                isListed[item] = isListed[item] or isIngredient
            end
            for _, product in ipairs(products) do
                product.rate = product.base and product.base[context.time.season + 1] or nil
                product.now = product.power[context.time.season + 1] or 0
                product.isYours = saved["orig/" .. id .. "/" .. product.key] ~= nil
                context.hasRates = context.hasRates or (product.rate or 0) > 0
                learn(product.item, false)
                for _, cost in ipairs(product.costs) do learn(cost.item, true) end
            end
            work.isIngredient = isListed
            return true
        end
        for _ = 1, ITEMS_PER_TICK do
            position = position + 1
            local item = items[position]
            if not item then context.works[#context.works + 1] = work; return end
            learnItem(context.state, context.storages, item)
            if work.isIngredient[item] and chests[work.id] then work.chest[item] = Game.countIn(chests[work.id], item) end
        end
        return true
    end
end

-- A recipe that was learned stays learned, so only the others are looked up again.
local function checkLocks(context)
    local index = 0
    return function()
        index = index + 1
        local work = context.works[index]
        if not work then return end
        for _, product in ipairs(work.products) do
            if not learned[product.key] then
                if World.isLocked(product) then product.locked = true else learned[product.key] = true end
            end
        end
        return true
    end
end

local function finishRound(context)
    local time, state = context.time, context.state
    local groups = state.groups
    summary = string.format("Food for %.0f days (%d kinds), water %.0f, firewood %.0f. I manage %d workplaces%s.", groups.food,
        kindsInStorage(state), groups.water, groups.firewood, #context.works, context.locked > 0 and ", " .. context.locked .. " are yours" or "")
    Core.save("production")
    Core.log(string.format("ROUND day %d %d:00, %d people, %s errors=%d, %.0f s | %s", time.day, time.hour, state.people,
        summary, Core.errors, os.clock() - context.started, World.ownTotals()))
    for group, days in pairs(groups) do
        if days < 1 and hours - (warnedAt[group] or -99) >= 12 then
            warnedAt[group] = hours
            say(string.format("Less than a day of %s left!", group))
        end
    end
end

-- The simple rules, one workplace at a time. They need no rates.
local function simpleRules(context)
    checkTools(context.works, context.state)
    local function managedProducts()
        local list = {}
        for _, work in ipairs(context.works) do
            for _, product in ipairs(work.products) do
                if isManaged(work.id, product) then list[#list + 1] = product end
            end
        end
        return list
    end
    -- First what is being made and what that takes, then whatever is missing for it, then everything together.
    Planner.addIngredientDemand(managedProducts(), settings, context.state)
    addWanted(context.works, context.state)
    local managed = managedProducts()
    shareFood(managed, context.state)
    adviseOnDemand(managed, context.state)
    Planner.addIngredientDemand(managed, settings, context.state)
    for _, work in ipairs(context.works) do
        jobs[#jobs + 1] = function()
            if Core.isValid(work.building) then planOne(work, context.state) end
        end
    end
    jobs[#jobs + 1] = function() finishRound(context) end
end

local function usePlan(context, plan)
    local state, makers = context.state, {}
    current = { plan = plan, state = state }
    for job, tool in pairs(plan.bestTool) do makers[job] = tool end
    local reasons = {}
    for _, need in ipairs(plan.needs) do
        if need.isTool then
            reasons[need.job] = need.stuck
            -- Too little time is no reason to bring tools, and neither is a storage full of them.
            if need.stuck and need.stuck.why == "hours" or need.quota == 0 then makers[need.job] = makers[need.job] or "some" end
        end
    end
    reportTools(state, makers, reasons)
    compare(state)
    local why = reasonToChange(context, plan)
    if why then
        plannedAt, plannedDay = hours, saved.day
        keepMenu(plan.menu)
        describePlan(plan, why)
        for index, work in ipairs(plan.village.works) do
            jobs[#jobs + 1] = function()
                if not Core.isValid(work.building) then return end
                local now = {}
                for position, product in ipairs(work.products) do now[position] = product.now end
                if Planner.worthChanging(now, plan.percent[index]) then apply(work, plan.percent[index], plan.why[index], state)
                else plan.percent[index] = now end
            end
        end
        if why == "a new day" then
            jobs[#jobs + 1] = function()
                remember(plan)
                sayCrowded(plan)
            end
        end
    end
    sayMissingMaterial(plan, state)
    sayMissingIngredient(plan)
    jobs[#jobs + 1] = function() finishRound(context) end
end

-- The calculation, a piece per tick. When anything goes wrong, this round follows the simple rules.
local function calculate(context)
    local plan, stage = nil, 1
    local stages = {
        function()
            readTools(context.works, context.state)
            if not (Plan and Advice and Game and context.hasRates) then simpleRules(context); return "done" end
            plan = Plan.start(describe(context), settings)
            return "next"
        end,
        function() Plan.prepare(plan); return "next" end,
        function() return Plan.step(plan, PORTIONS_PER_TICK) and "next" or "again" end,
        function()
            Plan.finish(plan)
            plan.problems = Plan.problems(plan)
            usePlan(context, plan)
            return "done"
        end,
    }
    return function()
        local result = Core.try(stages[stage], "village plan")
        if result == "next" then stage = stage + 1; return true end
        if result == "again" then return true end
        if result ~= "done" then
            Core.log("ERROR the calculation failed, this round follows the simple rules")
            simpleRules(context)
        end
    end
end

local function startRound(time)
    local context = { works = {}, locked = 0, time = time, started = os.clock(), idle = {} }
    countDays(time)
    -- A new building is worth a new plan right away.
    if Demand.revision ~= demandSeen then demandSeen, changedAt, context.isNewWish = Demand.revision, {}, true end
    Core.try(function()
        context.state = readVillage(time)
        context.state.use = averageUse(context.state.used)
        context.storages = checkStorages()
        for item in pairs(context.state.demand) do learnItem(context.state, context.storages, item) end
        for item in pairs(settings.targets) do learnItem(context.state, context.storages, item) end
    end, "read village")
    if not context.state or not context.storages then return end

    countToolsInChests()
    if Game and (not chestsReadAt or hours - chestsReadAt >= HOURS_BETWEEN_TOOL_CHECKS) then
        jobs[#jobs + 1] = function() chestsReadAt, chests = hours, Game.chests() end
    end
    context.lookForIdle = not idleCheckedAt or hours - idleCheckedAt >= HOURS_BETWEEN_CHANGES
    for _, building in ipairs(World.buildings()) do jobs[#jobs + 1] = readWork(building, context) end
    jobs[#jobs + 1] = checkLocks(context)
    jobs[#jobs + 1] = function()
        if context.lookForIdle then idleCheckedAt, idlePlaces = hours, context.idle end
    end
    jobs[#jobs + 1] = calculate(context)
end

---------------------------------------------------------------- called by main.lua
function Production.isOn()
    return store.on == "1"
end

-- How long the tools of each job last, and what is being made against it.
function Production.tools()
    return Production.isOn() and toolReport or {}
end

-- For other modules: what is on the menu, what is missing most (see Plan.problems), what has no room, and the numbers of the last round.
function Production.plan()
    if not Production.isOn() or not current then return nil end
    local noRoom = {}
    for _, problem in ipairs(current.plan.problems) do
        if problem.reason.why == "room" then
            for _, need in ipairs(problem.needs) do noRoom[need.item or need.goal] = true end
        end
    end
    return { menu = current.plan.menu, possible = current.plan.possible, problems = current.plan.problems, noRoom = noRoom, state = current.state }
end

-- Older versions kept everything on this computer. What is there belongs to the village that is loaded first.
local function moveOldData()
    if saved == store or next(saved) then return end
    for key, value in pairs(store) do
        if key ~= "on" then saved[key], store[key] = value, nil end
    end
    Core.save("production")
end

-- A different save may be loaded, so forget what we set last, but keep your own percentages. They come back with the save they belong to.
function Production.worldLoaded()
    saved = Core.village and Core.village("production") or store
    moveOldData()
    jobs, running, lastHour, lastTime, changedAt, warnedAt, toolsCheckedAt = {}, nil, nil, nil, {}, {}, nil
    plannedAt, plannedDay, current, shown, idleCheckedAt, chestsReadAt, chests, crowded, learned = nil, nil, nil, {}, nil, nil, {}, {}, {}
    waiting, demandSeen = TICKS_FOR_BUILDERS, Demand.revision
    for key in pairs(saved) do
        if key:sub(1, 5) == "last/" then saved[key] = nil end
    end
end

-- Hours since the last round. Nights that were slept through count.
local function passed(time)
    local last = lastTime
    lastTime = time
    if not last then return 0 end
    local days = time.season ~= last.season and 1 or time.day - last.day
    return math.max(1, time.hour - last.hour + 24 * days)
end

-- Called five times a second. Does one small job per call, so the game never stutters.
function Production.tick()
    if waiting > 0 then
        waiting = Demand.revision == demandSeen and waiting - 1 or 0
        if waiting > 0 then return end
    end
    if not Production.isOn() then return end
    local job = running or table.remove(jobs, 1)
    running = nil
    if job then
        if job() then running = job end
        return
    end
    local time = World.time()
    -- Once an hour, and at once when somebody needs something new.
    if not time or time.hour == lastHour and Demand.revision == demandSeen then return end
    if time.hour ~= lastHour then hours = hours + passed(time) end
    lastHour = time.hour
    startRound(time)
end

local function forget(prefix)
    for key in pairs(saved) do
        if key:sub(1, #prefix) == prefix then saved[key] = nil end
    end
end

-- Everything we know about one workplace.
local function forgetWorkplace(id)
    for _, kind in ipairs({ "orig/", "plus/" }) do forget(kind .. id .. "/") end
    for _, kind in ipairs({ "taken/", "last/", "lock/" }) do saved[kind .. id] = nil end
end

-- Puts back your own percentages, everywhere except in workplaces you changed yourself.
local function restoreAll()
    local time, count = World.time(), 0
    for _, building in ipairs(World.buildings()) do
        local id = World.buildingId(building)
        if not saved["lock/" .. id] then
            local products, wanted, found = World.products(building, time.season), {}, false
            for index, product in ipairs(products) do
                if isManaged(id, product) then
                    local original = saved["orig/" .. id .. "/" .. product.key]
                    wanted[index], found = original and split(original) or { 0, 0, 0, 0 }, true
                end
            end
            if found then World.setPower(building, products, wanted); count = count + 1 end
        end
    end
    return count
end

function Production.start(speaker)
    store.on, Production.speaker = "1", speaker
    lastHour, changedAt, plannedAt = nil, {}, nil
    Core.save("production")
end

-- Returns in how many workplaces your own settings are back.
function Production.stop()
    jobs, running, current, Demand.firewoodShort, toolReport, Production.speaker = {}, nil, nil, false, {}, nil
    local count = restoreAll()
    for key in pairs(saved) do
        if key ~= "on" and key:sub(1, 5) ~= "lock/" then saved[key] = nil end
    end
    store.on = "0"
    Core.save("production")
    return count
end

function Production.toggle()
    if Production.isOn() then
        say("Production Manager is off. Your own settings are back in " .. Production.stop() .. " workplaces.")
    else
        Production.start()
        say("Production Manager is on. F8 shows how the village is doing.")
    end
end

-- extra = what other modules want to add to the same message
function Production.report(extra)
    local text = Production.isOn() and summary or "Production Manager is off. F7 turns it on."
    if Production.isOn() and current and #current.plan.menu > 0 then text = text .. " On the menu: " .. Advice.list(current.plan.menu, 5) .. "." end
    say(text .. (extra and " " .. extra or ""))
end

-- Takes the workplace next to you out of the plan, or gives it back.
function Production.toggleLock()
    local best, bestDistance = nil, 30
    for _, building in ipairs(World.buildings()) do
        local distance = World.metersToPlayer(building)
        if distance < bestDistance and World.workers(building) > 0 and #World.products(building, 0) > 0 then
            best, bestDistance = building, distance
        end
    end
    if not best then say("No workplace with a worker close enough."); return end
    local id, name = World.buildingId(best), World.buildingName(best)
    if saved["lock/" .. id] then
        forgetWorkplace(id) -- what is set now counts as your own settings from here on
        plannedAt, lastHour = nil, nil
        say("I take care of the " .. name .. " again.")
    else
        saved["lock/" .. id] = "1"
        say("The " .. name .. " is yours now, I leave it alone.")
    end
    Core.save("production")
end

return Production
