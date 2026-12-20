-- What the Production Manager says when something can't work: which single thing is missing, and what helps. No game access.
local Advice = {}

-- Farm goods: when to sow them. Seasons from the game's own files (pindrop.gg), they fit the field plans in our saves.
local CROPS = { Wheat = "in spring or autumn", Rye = "in autumn", Oat = "in spring", Flax = "in spring", Poppy = "in spring", Beetroot = "in spring", Onion = "in spring",
    Cabbage = "in spring or summer", Carrot = "in spring or winter" }
for _, grain in ipairs({ "Wheat", "Rye", "Oat" }) do CROPS[grain .. "Grain"] = CROPS[grain] end
CROPS.FlaxStalk, CROPS.PoppySeed = CROPS.Flax, CROPS.Poppy
local ORCHARD = { APPLE = "an apple tree", Pear = "a pear tree", Plum = "a plum tree", Cherry = "a cherry tree", Hop = "some hop" }

-- Where things come from that no workplace of the village makes yet.
local MADE_IN = { Log = "Woodshed", Plank = "Woodshed", Stick = "Woodshed", Firewood = "Woodshed", SpruceBark = "Woodshed", Rock = "Excavation Shed", Clay = "Excavation Shed",
    Limestone = "Excavation Shed", Straw = "Excavation Shed", Salt = "Mine", OreCopper = "Mine", OreTin = "Mine", OreIron = "Mine", Copper = "Smithy", Tin = "Smithy", Bronze = "Smithy",
    Iron = "Smithy", Flour = "Windmill", LinenThread = "Sewing Hut", LinenFabric = "Sewing Hut", WoodenBowl_A = "Workshop", WoodenPlate_A = "Workshop", Bucket = "Workshop",
    Meat = "Hunting Lodge", Leather = "Hunting Lodge", Fur = "Hunting Lodge", Feather = "Hunting Lodge", Fish = "Fishing Hut", Wool = "Fold", Egg = "Hen House", BucketWithWater = "Well",
    BucketWithMilk = "Cowshed", Manure = "Pigsty", Honeycomb = "Apiary", Daub = "Barn", AnimalFeed = "Barn", Fertilizer = "Barn" }
local PLACES = { ExcavationShed = "Excavation Shed", HuntingLodge = "Hunting Lodge", FishingHut = "Fishing Hut", HerbalistsHut = "Herbalist's Hut", HenHouse = "Hen House", Henhouse = "Hen House",
    GooseHouse = "Goose House", FarmShed = "Farm Shed", Sewing = "Sewing Hut", BuildersHut = "Builder's Hut" }
local WORDS = { Log = "logs", Plank = "planks", Rock = "stones", Stick = "sticks", Straw = "straw", LinenFabric = "linen fabric", LinenThread = "linen thread", WoodenBowl_A = "bowls",
    WoodenPlate_A = "plates", APPLE = "apples", Pear = "pears", Plum = "plums", Cherry = "cherries", Egg = "eggs", OreCopper = "copper ore", OreTin = "tin ore", OreIron = "iron ore",
    BucketWithWater = "water", BucketWithMilk = "milk", BucketWithSouredMilk = "soured milk", Onion = "onions", Cabbage = "cabbages", Carrot = "carrots", Beetroot = "beetroots", Bucket = "buckets" }

function Advice.word(item)
    return WORDS[item] or (item:gsub("_.*$", ""):gsub("(%l)(%u)", "%1 %2"):lower())
end

function Advice.place(kind)
    return PLACES[kind] or kind
end

local UNKNOWN = "A trader may have some."

local function capital(text)
    return text:sub(1, 1):upper() .. text:sub(2)
end

-- The one thing that helps, as a sentence.
function Advice.cure(reason)
    local item, place = reason.item, reason.place and Advice.place(reason.place)
    if reason.lies then return string.format("%.0f lie in the %s. Carry them over, or let the hauler do it.", reason.lies, Advice.place(reason.liesIn)) end
    if CROPS[item] then return "Sow some " .. CROPS[item] .. "." end
    if ORCHARD[item] then return "Plant " .. ORCHARD[item] .. " in an orchard." end
    if reason.why == "idle" then return "Nobody works in the " .. place .. "." end
    if reason.why == "locked" then return "We haven't learned how to make it yet." end
    if reason.why == "season" then return "It has the wrong season for that." end
    if reason.why == "tool" then return "We need the tool for it first." end
    if MADE_IN[item] then return "A " .. MADE_IN[item] .. " would help." end
    return UNKNOWN
end

local function list(names, most)
    local parts = {}
    for index = 1, math.min(most, #names) do parts[index] = Advice.word(names[index]) end
    local rest = #names - #parts
    if rest > 0 then return table.concat(parts, ", ") .. " and " .. rest .. " more" end
    if #parts < 2 then return parts[1] or "" end
    local last = table.remove(parts)
    return table.concat(parts, ", ") .. " and " .. last
end

-- "I would cook flatbread, rye bread and 9 more, but there is no rye. Sow some in autumn."
function Advice.forDishes(problem)
    if #problem.dishes < 2 or problem.reason.why == "season" then return nil end
    local cure = Advice.cure(problem.reason)
    if cure == UNKNOWN then return nil end -- no hint without a way to fix it
    table.sort(problem.dishes)
    return string.format("I would like to cook %s, but we have no %s. %s", list(problem.dishes, 2), Advice.word(problem.reason.item), cure)
end

-- Too much work in one place, and somebody else who has little to do. Only advice, she never moves anybody.
function Advice.forCrowded(place, helper)
    local text = string.format("The %s has more work than its people can do.", Advice.place(place))
    if helper then return text .. string.format(" Somebody from the %s could help there, they have little to do.", Advice.place(helper)) end
    return text .. " One more pair of hands would help."
end

Advice.capital, Advice.list = capital, list
return Advice
