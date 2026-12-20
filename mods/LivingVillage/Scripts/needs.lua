-- The needs page: what the village is missing, why, and the easiest way to fix it. F3 opens and closes it.
--
-- Once an hour, and when you open the page, it goes through the village in small steps and writes a new list. It only reads.
local Core = require("core")
local World = require("world")
local Demand = require("demand")
local Plan = require("needs_plan")
local Game = require("needs_game")
local Ui = Core.enabled("ui") and require("ui") or nil -- without it the page is a few lines in the chatter list

local Needs = { name = "Needs page" }

local VILLAGERS_PER_TICK = 8
local FOODS_PER_TICK = 3
local LOW = 3 -- days of food, water or firewood
local HUNGER = 0.3 -- food one villager eats a day, the same number the Production Manager uses
local THIRST = 0.3 -- and drinks. A full bucket is worth 2, a waterskin 1
local FIREWOOD = { 3.5, 1.1, 3.5, 7 } -- per person and day, by season, the same numbers as in production.lua
local TOOL_DAYS = math.max(1, Core.number("tool_days", 7))

local jobs, state = {}, nil -- what is still to do in this round (a job that returns true is not finished yet), and what we know so far
local known = {} -- kind of building -> { items it can make }, learned once a day, because workplaces can be upgraded
local advice, isOpen, isReady = {}, false, false

---------------------------------------------------------------- other modules, each of them may be missing
local function ask(file, fn)
    local ok, module = pcall(require, file)
    if not ok or not module or not module[fn] then return nil end
    return Core.try(function() return module[fn]() end, "ask " .. file)
end

---------------------------------------------------------------- survival
local function countReserve(days)
    local used = World.yesterday()
    local people = math.max(1, #state.villagers)
    for name, value in pairs(World.foods()) do state.foods[#state.foods + 1] = { name = name, value = value } end
    -- Without a single food the game's list could not be read, so say nothing about food.
    if #state.foods > 0 then days.food = 0 end
    days.water = (World.stock("BucketWithWater") * 2 + World.stock("WaterskinWithWater")) / (people * THIRST)
    days.firewood = World.stock("Firewood") / math.max(used.Firewood or 0, people * FIREWOOD[state.season + 1])
end

local function countFood()
    for _ = 1, FOODS_PER_TICK do
        local item = table.remove(state.foods)
        if not item then return false end
        state.days.food = state.days.food + World.stock(item.name) * item.value / (math.max(1, #state.villagers) * HUNGER)
    end
    return true
end

local function survival()
    for _, entry in ipairs(ask("hardtimes", "needs") or {}) do state.list[#state.list + 1] = Plan.fromHardTimes(entry) end
    for _, entry in ipairs(Core.enabled("events") and ask("events", "needs") or {}) do state.list[#state.list + 1] = Plan.fromHardTimes(entry) end
    for _, entry in ipairs(Core.enabled("furnishing") and ask("furnishing", "needs") or {}) do state.list[#state.list + 1] = Plan.fromHardTimes(entry) end
    if not Core.enabled("hard_times") then countReserve(state.days) end
end

---------------------------------------------------------------- people and buildings, a few at a time
local function lookAtVillagers()
    for _ = 1, VILLAGERS_PER_TICK do
        state.position = state.position + 1
        local npc = state.villagers[state.position]
        if not npc then return false end
        local person = Game.person(npc)
        if person and person.isFree then state.jobless[#state.jobless + 1] = person.name end
        if person and person.isHomeless then state.homeless = state.homeless + 1 end
    end
    return true
end

local function isWanted(items)
    for item in pairs(items) do
        if state.wanted[item] then return true end
    end
    return false
end

local function firstMissing(costs)
    for _, cost in ipairs(costs) do
        if World.stock(cost.item) < cost.count then return cost.item end
    end
    return nil
end

local function lookAtBuilding(building)
    if not Core.isValid(building) or not Game.isFinished(building) then return end
    local kind = World.buildingName(building)
    local place = { place = Plan.place(kind), workers = World.workers(building), full = Game.isFull(building), on = true }
    state.places[kind] = state.places[kind] or {}
    table.insert(state.places[kind], place)
    if known[kind] and not isWanted(known[kind]) then return end
    known[kind] = known[kind] or {}
    for _, product in ipairs(World.products(building, state.season)) do
        local item = Game.itemOf(product)
        known[kind][item] = true
        if state.wanted[item] and product.inSeason then
            for _, cost in ipairs(product.costs) do state.alsoWanted[cost.item] = true end
            state.makers[item] = state.makers[item] or {}
            table.insert(state.makers[item], { place = place.place, workers = place.workers, full = place.full, on = (product.power[state.season + 1] or 0) > 0,
                locked = World.isLocked(product), noTool = product.noTool == true, lacks = firstMissing(product.costs) })
        end
    end
end

---------------------------------------------------------------- the list
local function wishList()
    for item, amount in pairs(Demand.all()) do
        local missing = amount - World.stock(item)
        if missing >= 1 then
            state.missing[item], state.wanted[item] = missing, true
        end
    end
    -- What production.lua found out about tools. Only those that nobody is making already.
    for _, tool in ipairs(ask("production", "tools") or {}) do
        if tool.days < TOOL_DAYS and not tool.maker then
            tool.items = World.toolFamilies()[tool.job] or {}
            if #tool.items > 0 then
                state.tools[#state.tools + 1] = tool
                for _, item in ipairs(tool.items) do state.wanted[item] = true end
            end
        end
    end
    for item in pairs(state.ingredients) do state.wanted[item] = true end
end

-- Married, your spouse gives the advice. Alone you only hear what your people are running out of.
local ESSENTIAL = { food = true, water = true, firewood = true }
local function show(page)
    if Ui then Ui.section("needs", "What your village needs", page) else Game.open(page) end
end

local function draw()
    if not Ui and not isOpen then return end
    local isFree = Core.text("manager", "spouse") == "free"
    local adviser = not isFree and ask("spouse", "adviser") or nil
    if isFree or adviser then
        local page = Plan.page(advice, adviser)
        for _, line in ipairs(Core.enabled("neighbours") and ask("neighbours", "lines") or {}) do page[#page + 1] = line end
        show(page)
        return
    end
    local warnings = {}
    for _, entry in ipairs(advice) do
        if ESSENTIAL[entry.what:lower()] then warnings[#warnings + 1] = entry end
    end
    show(Plan.page(warnings, nil, true))
end

local function finish()
    for need, days in pairs(state.days) do
        if days < LOW then state.list[#state.list + 1] = Plan.reserve(need, days, state) end
    end
    if state.homeless > 0 then state.list[#state.list + 1] = Plan.homeless(state.homeless) end
    for _, tool in ipairs(state.tools) do state.list[#state.list + 1] = Plan.tool(tool, state) end
    for item, missing in pairs(state.missing) do state.list[#state.list + 1] = Plan.material(item, missing, state) end

    local before = advice[1] and advice[1].what .. advice[1].helps
    advice, isReady = Plan.sort(state.list), true
    for index, entry in ipairs(advice) do
        if index <= Plan.MOST then Core.log(string.format("NEEDS %d of %d: %s | %s | %s", index, #advice, entry.what, entry.why, entry.helps)) end
    end
    if #advice == 0 and before then Core.log("NEEDS nothing is missing any more") end
    draw()
end

local ingredients = {} -- what the wanted things are made of, learned in the round before
local startRound
function startRound()
    local time = World.time()
    if not time or #jobs > 0 then return end
    state = { season = time.season, villagers = World.villagers(), position = 0, jobless = {}, homeless = 0, list = {}, days = {}, foods = {}, places = {}, makers = {}, missing = {},
        wanted = {}, alsoWanted = {}, tools = {}, ingredients = ingredients, manager = ask("production", "isOn") == true }
    jobs = { survival, countFood, wishList, lookAtVillagers }
    for _, building in ipairs(World.buildings()) do jobs[#jobs + 1] = function() lookAtBuilding(building) end end
    jobs[#jobs + 1] = function()
        local isNew = false
        for item in pairs(state.alsoWanted) do isNew = isNew or not ingredients[item] end
        ingredients = state.alsoWanted
        finish()
        -- The first time somebody asks for planks we learn that they need logs. Then look again who makes logs.
        if isNew then
            jobs = {}
            startRound()
        end
    end
end

---------------------------------------------------------------- called by main.lua
function Needs.worldLoaded()
    jobs, state, advice, isOpen, isReady, ingredients, known = {}, nil, {}, false, false, {}, {}
    Game.forget()
    startRound()
end

function Needs.newHour()
    startRound()
end

function Needs.newDay()
    known = {}
end

-- One small job per call. An open page also has to be kept visible.
function Needs.tick()
    if isOpen then Game.keepOpen() end
    local job = jobs[1]
    if not job then return end
    local ok, result = pcall(job)
    if not ok then
        jobs = {} -- the next hour starts again
        error(result, 0)
    end
    if jobs[1] == job and result ~= true then table.remove(jobs, 1) end
end

-- F3
function Needs.toggle()
    isOpen = not isOpen
    if not isOpen then Game.close(); return end
    if isReady then draw() else Game.open({ { name = "Village needs", text = "One moment, I am still looking around." } }) end
    startRound()
end

function Needs.stop()
    isOpen, jobs = false, {}
    Game.close()
end

-- The most urgent thing for other modules: { what, why, helps }, or nil.
function Needs.first()
    return advice[1]
end

function Needs.summary()
    local names = {}
    for _, entry in ipairs(advice) do names[#names + 1] = entry.what:lower() end
    return not isReady and "Not counted yet." or #names == 0 and "Nothing is missing." or "Missing: " .. table.concat(names, ", ") .. "."
end

return Needs
