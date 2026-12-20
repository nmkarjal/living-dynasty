-- What to tell the player about things the village is missing, and the one easiest way to fix each. No game access, so
-- tools/test_needs.py can run it.
--
-- maker: one workplace that can make an item: { place = "Woodshed", workers, on (switched on), locked (recipe not learned), full (no free
--        place for a worker), noTool, lacks (first missing ingredient, or nil) }
-- state: { makers = { [item] = list of makers }, jobless = list of names, manager = true when the Production Manager is on }
local Plan = {}

Plan.SURVIVAL, Plan.TOOLS, Plan.MATERIAL, Plan.WISHES = 1, 2, 3, 4
Plan.MOST = 3
local BY_HAND = 25 -- up to this many pieces it is quicker to gather them yourself than to build a workplace

local PLACES = { Woodshed = "Woodshed", ExcavationShed = "Excavation Shed", Mine = "Mine", Smithy = "Smithy", Sewing = "Sewing Hut", Workshop = "Workshop", Barn = "Barn",
    Kitchen = "Kitchen", HuntingLodge = "Hunting Lodge", FishingHut = "Fishing Hut", HerbalistsHut = "Herbalist's Hut", Well = "Well", Windmill = "Windmill",
    Fold = "Fold", HenHouse = "Hen House", GooseHouse = "Goose House", Cowshed = "Cowshed", Pigsty = "Pigsty", Apiary = "Apiary", Tavern = "Tavern", FarmShed = "Farm Shed" }

-- Where a thing is made, from the game's own production tables (dumps/run4/tables.json). Copper ore also comes from a Mine, 3.5 times as fast,
-- but that needs a cave.
local MADE_IN = { Log = "Woodshed", Plank = "Woodshed", Stick = "Woodshed", Firewood = "Woodshed", SpruceBark = "Woodshed", Rock = "ExcavationShed", Clay = "ExcavationShed",
    Limestone = "ExcavationShed", Straw = "ExcavationShed", Salt = "Mine", OreCopper = "ExcavationShed", OreTin = "Mine", OreIron = "Mine", Copper = "Smithy", Tin = "Smithy",
    Bronze = "Smithy", Iron = "Smithy", Daub = "Barn", AnimalFeed = "Barn", Fertilizer = "Barn", Flour = "Windmill", LinenThread = "Sewing", LinenFabric = "Sewing",
    WoolThread = "Sewing", WoolFabric = "Sewing", Bucket = "Workshop", Leather = "HuntingLodge", Fur = "HuntingLodge", Meat = "HuntingLodge", Feather = "HuntingLodge",
    Wool = "Fold", Egg = "HenHouse", BucketWithWater = "Well", BucketWithMilk = "Cowshed", Manure = "Pigsty", Honeycomb = "Apiary" }
local BY_HAND_HOW = { Rock = "Stones lie around everywhere, most of them near the river", Stick = "Sticks lie on the ground under the trees", Log = "Fell some trees with your axe",
    Straw = "Cut reeds at the water" }

local WORDS = { Log = "logs", Plank = "planks", Rock = "stones", Stick = "sticks", Straw = "straw", Clay = "clay", Limestone = "limestone", Daub = "daub", Firewood = "firewood",
    LinenFabric = "linen fabric", LinenThread = "linen thread", Leather = "leather", Bucket = "buckets", Iron = "iron bars", Bronze = "bronze bars", Copper = "copper bars", Tin = "tin bars", OreCopper = "copper ore",
    OreTin = "tin ore", OreIron = "iron ore" }

local TOOLS = { [1] = "Axes", [2] = "Pickaxes", [3] = "Skinning knives", [4] = "Hammers", [5] = "Hoes", [6] = "Scythes and sickles", [7] = "Shears", [11] = "Seed bags", [12] = "Shovels",
    [14] = "Buckets", [17] = "Bows", [19] = "Fishing spears" }
local TOOLS_MADE_IN = { [11] = "Sewing", [14] = "Workshop" } -- everything else in the Smithy

local GROUPS = { food = { "HuntingLodge", "FishingHut", "Kitchen" }, water = { "Well" }, firewood = { "Woodshed" } }
Plan.GROUPS = GROUPS

---------------------------------------------------------------- words
function Plan.word(item)
    return WORDS[item] or (item:gsub("_.*$", ""):gsub("(%l)(%u)", "%1 %2"):lower())
end

function Plan.place(kind)
    return PLACES[kind] or (kind:gsub("[_%d]+", ""):gsub("(%l)(%u)", "%1 %2"))
end

local function article(word)
    return (word:find("^[AEIOU]") and "an " or "a ") .. word
end

local function capital(text)
    return text:sub(1, 1):upper() .. text:sub(2)
end

local function dayText(days)
    return days < 0.5 and "less than a day" or days < 1.5 and "about one more day" or string.format("about %.0f more days", days)
end

---------------------------------------------------------------- the easiest way
local function someone(state)
    return state.jobless[1] or "somebody"
end

local function canBeMade(item, state)
    for _, maker in ipairs(state.makers[item] or {}) do
        if not maker.locked then return true end
    end
    return BY_HAND_HOW[item] ~= nil
end

-- Lower is easier: 1 it runs already, 2 something small is missing, 3 switch it on, 4 give somebody a job, 5 an ingredient nobody can make,
-- 6 the recipe is locked.
local function effort(maker, state)
    if maker.locked then return 6 end
    if maker.lacks and not canBeMade(maker.lacks, state) then return 5 end
    if maker.workers == 0 then return 4 end
    if not maker.on then return 3 end
    return (maker.noTool or maker.lacks) and 2 or 1
end

local function easiest(item, state)
    local best, bestEffort = nil, 99
    for _, maker in ipairs(state.makers[item] or {}) do
        local value = effort(maker, state)
        if value < bestEffort then best, bestEffort = maker, value end
    end
    return best, bestEffort
end

-- The one next step for getting more of something, and how hard it is (1 to 7). word = what the player calls it, kind = the workplace to
-- build when there is none, missing = how many are needed (nil when that has no number).
local function nextStep(item, word, kind, missing, state, isIngredient)
    local maker, how = easiest(item, state)
    if how == 6 then return "The recipe is still locked. Buy some from a vendor, or unlock it under Technology.", 6 end
    if not maker then
        if BY_HAND_HOW[item] and missing and missing <= BY_HAND then return BY_HAND_HOW[item] .. string.format(", %.0f are enough.", missing), 4 end
        if not kind then return "Buy some from a vendor for now.", 7 end
        return string.format("Build %s and give %s a job there.", article(Plan.place(kind)), someone(state)), 7
    end
    local place = maker.place
    if how == 4 then return string.format("Give %s a job in your %s, nobody works there.", someone(state), place), 4 end
    if how == 3 then return string.format("Switch on %s in your %s.", word, place), 3 end
    if how == 2 and maker.noTool then return string.format("The %s has no tool left. Put one into the chest there.", place), 2 end
    if how == 2 or how == 5 then
        local lacks = Plan.word(maker.lacks)
        if isIngredient then return string.format("Your %s needs %s first.", place, lacks), how end
        local step = nextStep(maker.lacks, lacks, MADE_IN[maker.lacks], nil, state, true)
        return string.format("The %s is out of %s. %s", place, lacks, step), how
    end
    if not maker.full and state.jobless[1] then return string.format("The %s is working on it. %s has no job and could help there.", place, state.jobless[1]), 1 end
    if state.manager then return string.format("The %s is working on it. Give it a little time.", place), 1 end
    return string.format("Raise %s in your %s.", word, place), 1
end

---------------------------------------------------------------- single pieces of advice: { level, bad, what, why, helps }
function Plan.material(item, missing, state)
    local word = Plan.word(item)
    local helps, how = nextStep(item, word, MADE_IN[item], missing, state)
    return { level = Plan.MATERIAL, bad = how == 1 and 1 or 2, share = missing, what = capital(word), why = string.format("%.0f more are needed for what you want to build.", missing), helps = helps }
end

-- tool: { job, days, maker (what is being made, or nil), items (all tools for this job) }
function Plan.tool(tool, state)
    -- The easiest of all the tools that do this job.
    local item, best = tool.items[1], 99
    for _, name in ipairs(tool.items) do
        local maker, how = easiest(name, state)
        if maker and how < best then item, best = name, how end
    end
    local word = TOOLS[tool.job] or capital(Plan.word(tool.items[1]))
    return { level = Plan.TOOLS, bad = tool.days < 1.5 and 3 or 2, share = 0, what = word, why = string.format("They last %s.", dayText(tool.days)),
        helps = nextStep(item, word:lower(), TOOLS_MADE_IN[tool.job] or "Smithy", nil, state) }
end

-- Food, water and firewood, when the hard times module does not look after them.
function Plan.reserve(need, days, state)
    local makers = { makers = { [need] = {} }, jobless = state.jobless, manager = state.manager }
    for _, kind in ipairs(GROUPS[need]) do
        for _, maker in ipairs(state.places[kind] or {}) do table.insert(makers.makers[need], maker) end
    end
    return { level = Plan.SURVIVAL, bad = days < 0.1 and 4 or days < 1 and 3 or 2, share = 0, what = capital(need),
        why = days < 0.1 and "The storages are empty." or string.format("The storage lasts %s.", dayText(days)), helps = (nextStep(need, need, GROUPS[need][1], nil, makers)) }
end

function Plan.homeless(count)
    return { level = Plan.SURVIVAL, bad = 2, share = 0, what = "Homes", why = count == 1 and "One villager has no home." or string.format("%.0f villagers have no home.", count),
        helps = "Build a house, or give them a bed where there is still room." }
end

-- An entry of HardTimes.needs(), which already knows what helps.
function Plan.fromHardTimes(entry)
    return { level = GROUPS[entry.what] and Plan.SURVIVAL or Plan.WISHES, bad = entry.bad or 1, share = 0, what = capital(entry.what == "variety" and "other food" or entry.what),
        why = entry.why or "", helps = entry.helps or "" }
end

---------------------------------------------------------------- the page
-- Survival first, then tools, material and wishes. Within one group the worst first.
function Plan.sort(list)
    table.sort(list, function(a, b)
        if a.level ~= b.level then return a.level < b.level end
        if a.bad ~= b.bad then return a.bad > b.bad end
        if a.share ~= b.share then return a.share > b.share end
        return a.what < b.what
    end)
    return list
end

-- Lines for the screen: { name, text }. The first one is the heading.
-- adviser = the name of your spouse. Without one nobody gives advice, then you only hear what is running out.
function Plan.page(list, adviser, isAlone)
    local title = adviser or "Village needs"
    if #list == 0 then return { { name = title, text = "Nothing is missing right now." } } end
    local lines = { { name = title, text = #list == 1 and "One thing is missing." or #list <= Plan.MOST and string.format("%d things are missing, the most urgent first.", #list)
        or string.format("%d things are missing. These %d are the most urgent.", #list, Plan.MOST) } }
    for index = 1, math.min(#list, Plan.MOST) do
        lines[#lines + 1] = { name = list[index].what, text = list[index].why .. (isAlone and "" or " " .. list[index].helps) }
    end
    return lines
end

return Plan
