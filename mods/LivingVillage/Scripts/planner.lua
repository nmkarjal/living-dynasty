-- The Production Manager's thinking, without any game access, so tools/test_planner.py can run it.
--
-- settings: reserveDays, minStock, defaultStock, keepBusy, targets (item -> fixed amount)
-- state:    stock (item -> count), used (item -> per day), groups (name -> days left), groupOf (item -> name),
--           storageFull (item -> true), extra (item -> count wanted as an ingredient),
--           fairShare (food -> how many there should be so that meals stay varied),
--           demand (item -> count wanted for buildings and other modules),
--           needed (item -> how many the village needs of something nobody makes, see Planner.needed),
--           toolDays (job -> days until its tools are worn out), jobOf (tool item -> job), bestTool (tool item -> true)
-- product:  key, item, costs (list of { item, count }), power, makes, inSeason, tool (the job its tool is for, 0 = none),
--           onlyWanted (you never switched it on, so it is only made while the village needs it)
local Planner = {}

local STEP = 5 -- percentages move in steps of five, like in the game's menu
local URGENT = 0.34 -- survival counts as trouble once a third of the reserve is gone
local MOST_AT_ONCE = 6 -- a workplace never works on more products than this

local function clamp(value)
    if value < 0 then return 0 end
    if value > 1 then return 1 end
    return value
end

local function count(map, item)
    return map[item] or 0
end

-- How many of this item the village wants to have in storage.
function Planner.target(item, settings, state)
    if settings.targets[item] then return settings.targets[item] end
    local daily = count(state.used, item)
    local wanted = daily > 0 and daily * settings.reserveDays or settings.defaultStock
    return math.max(settings.minStock, wanted) + count(state.extra, item) + count(state.demand, item)
end

-- What the village needs, besides food, water, firewood and tools, which have their own rules: material for buildings,
-- ingredients for what is being made, and things that were used up yesterday and run low. Returns item -> count.
function Planner.needed(settings, state)
    local needed = {}
    local function add(item, amount)
        if not state.groupOf[item] and not state.jobOf[item] then needed[item] = math.max(count(needed, item), amount) end
    end
    for item, amount in pairs(state.demand) do add(item, amount) end
    for item, amount in pairs(state.extra) do add(item, amount) end
    for item, amount in pairs(state.used) do
        if amount > 0 then add(item, amount * settings.reserveDays) end
    end
    return needed
end

-- Returns the first ingredient that is missing, or "a tool", or nil when it can be made.
function Planner.missingIngredient(product, state)
    for _, cost in ipairs(product.costs) do
        if count(state.stock, cost.item) < cost.count then return cost.item end
    end
    if product.noTool and state.toolDays[product.tool] == 0 then return "a tool" end
    return nil
end

-- 0 when there is plenty of this kind of food, 1 when there is none. Things that are not food count as 1.
local function lackOfKind(product, state)
    local share = state.fairShare[product.item]
    if not share then return 1 end
    return clamp(1 - count(state.stock, product.item) / share)
end

-- How much a product is needed right now, and why. Higher always wins:
-- real survival trouble 1000, worn out tools up to 100, then things running low 10, then everything else 1.
function Planner.weight(product, settings, state)
    if not product.inSeason then return 0, "wrong season" end
    if product.onlyWanted and count(state.needed, product.item) <= count(state.stock, product.item) then return 0, "not needed now" end
    if state.storageFull[product.item] then return 0, "storage full" end

    local have = count(state.stock, product.item)
    local target = Planner.target(product.item, settings, state)
    local shortage = clamp(1 - have / target)
    local weight, reason = 0, "enough in storage"

    local group = state.groupOf[product.item]
    local fixed = settings.targets[product.item]
    if group and not fixed then
        local hunger = clamp(1 - count(state.groups, group) / settings.reserveDays)
        if hunger > URGENT then
            -- Hungry people take what they can get, but even then the rarer food goes first.
            weight, reason = 1000 * hunger * (0.5 + 0.5 * lackOfKind(product, state)), "survival: " .. group
        elseif hunger > 0 then
            -- Slightly below the reserve is normal life. Without this the plan would flip between all and nothing.
            weight, reason = 10 * hunger / URGENT * (0.2 + 0.8 * lackOfKind(product, state)), "topping up " .. group
        elseif state.fairShare[product.item] and lackOfKind(product, state) > 0 then
            weight, reason = 5 * lackOfKind(product, state), "more variety"
        end
    end
    local job = state.jobOf[product.item]
    if job and not fixed and count(state.extra, product.item) == 0 then
        -- Tools are planned by how long they last, and only the best one the village can make.
        local worn = clamp(1 - (state.toolDays[job] or math.huge) / settings.toolDays)
        if worn == 0 then return 0, "enough tools" end
        if not state.bestTool[product.item] then return 0, "a better tool can be made" end
        weight, reason = 100 * worn, "tools are wearing out"
    elseif weight == 0 and shortage > 0 then
        local inUse = count(state.used, product.item) > 0 or count(state.extra, product.item) > 0 or fixed
        if count(state.demand, product.item) > 0 then
            weight, reason = 10 * shortage, "for a building"
        elseif inUse then
            weight, reason = 10 * shortage, "running low"
        elseif not group then
            weight, reason = shortage, "building up stock"
        end
    end
    if weight == 0 then return 0, reason end

    local missing = Planner.missingIngredient(product, state)
    if missing then return 0, "needs " .. missing end
    return weight, reason
end

-- Adds the ingredients of everything that is wanted. Two rounds reach ingredients of ingredients.
function Planner.addIngredientDemand(products, settings, state)
    state.extra = {}
    for _ = 1, 2 do
        local extra = {}
        for _, product in ipairs(products) do
            local have = count(state.stock, product.item)
            local missing = Planner.target(product.item, settings, state) - have
            local group = state.groupOf[product.item]
            local enough = group and count(state.groups, group) >= settings.reserveDays
                and count(state.used, product.item) == 0
            if missing > 0 and product.inSeason and not state.storageFull[product.item] and not enough then
                local crafts = math.ceil(missing / math.max(1, product.makes))
                for _, cost in ipairs(product.costs) do
                    -- No more than a day or so ahead, otherwise one big wish would swallow everything.
                    extra[cost.item] = math.max(count(extra, cost.item), math.min(crafts, 20) * cost.count)
                end
            end
        end
        state.extra = extra
    end
end

-- Only the most needed products stay, otherwise every one of them gets a tiny share.
local function keepMostNeeded(weights)
    local order, kept = {}, {}
    for index = 1, #weights do order[index], kept[index] = index, 0 end
    table.sort(order, function(a, b)
        if weights[a] ~= weights[b] then return weights[a] > weights[b] end
        return a < b
    end)
    for place = 1, math.min(MOST_AT_ONCE, #order) do kept[order[place]] = weights[order[place]] end
    return kept
end

-- Turns weights into percentages that add up to 100 in steps of five.
function Planner.split(allWeights)
    local weights = keepMostNeeded(allWeights)
    local total, largest = 0, nil
    for index, weight in ipairs(weights) do
        total = total + weight
        if weight > 0 and (not largest or weight > weights[largest]) then largest = index end
    end
    local result = {}
    for index = 1, #weights do result[index] = 0 end
    if total == 0 then return result end

    local sum = 0
    for index, weight in ipairs(weights) do
        local percent = math.floor(100 * weight / total / STEP + 0.5) * STEP
        -- Survival may push the rest to zero, but among equals nobody is rounded away.
        if percent == 0 and weight > 0 and weight * 50 >= weights[largest] then percent = STEP end
        result[index] = percent
        sum = sum + percent
    end
    result[largest] = result[largest] + (100 - sum)
    return result
end

-- The plan for one workplace: percentages in the order of its products, a reason for each, and which ones can't be made now.
function Planner.planWorkplace(products, settings, state)
    local weights, reasons, blocked, best, bestRatio = {}, {}, {}, nil, nil
    for index, product in ipairs(products) do
        weights[index], reasons[index] = Planner.weight(product, settings, state)
        local usable = product.inSeason and not product.onlyWanted and not state.storageFull[product.item]
            and not Planner.missingIngredient(product, state)
        blocked[index] = not usable
        local ratio = count(state.stock, product.item) / Planner.target(product.item, settings, state)
        if usable and (not bestRatio or ratio < bestRatio) then best, bestRatio = index, ratio end
    end
    local percent, busy = Planner.split(weights), false
    for index = 1, #percent do
        if percent[index] > 0 then busy = true end
    end
    -- Nothing needed: keep one small task, because workers without any production complain.
    if not busy and best and settings.keepBusy > 0 then
        percent[best] = settings.keepBusy
        reasons[best] = "nothing needed, kept busy"
    end
    return percent, reasons, blocked
end

-- Small corrections are not worth a change, otherwise the percentages would jitter all day.
function Planner.worthChanging(current, wanted)
    for index = 1, #wanted do
        local difference = math.abs(current[index] - wanted[index])
        if difference >= 10 then return true end
        if difference > 0 and (current[index] == 0 or wanted[index] == 0) then return true end
    end
    return false
end

return Planner
