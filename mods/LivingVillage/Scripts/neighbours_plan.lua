-- The neighbours, the rules: good and bad years, what a village lacks, what its merchants carry, friendship. No game access here, so
-- tools/test_neighbours.py can run it. The numbers come from docs/design/events-and-world.md and tools/sim/events_sim.py.
local Plan = {}

Plan.POOR, Plan.FINE, Plan.RICH = "struggling", "fine", "doing well"
local DECK = "qqqgggbb"
local GOOD, BAD = 14, 20
local DRY, DRY_COSTS = 0.06, 8 -- now and then bad weather hits the whole valley
local PULL = 0.2 -- everybody drifts back to the middle
local RESCUE_AFTER, RESCUE = 2, 12 -- turns. Then relatives help, so no village is ever lost
local MOST_POOR = 4 -- at once
local POOR_BELOW, POOR_UNTIL, RICH_ABOVE, RICH_UNTIL = 35, 40, 65, 60
Plan.MOST_HELP = 15 -- what the player can do for a village in one turn
Plan.HELP_WORTH = 150 -- coins at base price for all of that
Plan.MOST_FRIENDSHIP = 60
Plan.GIFT_FROM, Plan.GIFT_COSTS = 10, 10 -- friendship
Plan.GIFTS = { fire = { item = "Plank", count = 20, word = "planks" }, hunger = { item = "RyeBread", count = 30, word = "loaves of bread" } }
local COINS = 0.4 -- more or less in a purse
local LACKING, PLENTY = 0.5, 0.4 -- half of what they lack is gone, 40% more of what they have plenty of

-- What villages live on. Only items that lie in merchants' bags in our saves, and nothing that can be half empty like a bucket.
-- sells = the kinds of merchants, lacks = can run short.
Plan.KINDS = {
    grain = { word = "grain and flour", lacks = true, sells = "Farmer", items = "Wheat Rye Oat Flour",
        bad = "%s lost a third of its grain.", good = "The barns of %s are full to the roof." },
    food = { word = "cooked food and bread", lacks = true, sells = "Cook",
        items = "Potage Stew Soup Gruel Porridge VegetableSoup MushroomSoup RyeBread WheatBread Flatbread OatRolls",
        bad = "The pots are half empty in %s.", good = "They built a second oven in %s." },
    meat = { word = "meat and fish", lacks = true, sells = "Hunter Fisherman AnimalBreederPigsty", items = "Meat DriedMeat SaltedMeat Fish DriedFish SaltedFish Perch Roach Pike",
        bad = "The hunters of %s come home with empty hands.", good = "Hunting and fishing go very well in %s." },
    wood = { word = "wood", lacks = true, sells = "Lumberjack", items = "Log Plank Firewood Stick",
        bad = "A storm took several roofs in %s. They need wood.", good = "%s has cut more wood than it can use." },
    metal = { word = "ore and metal", lacks = true, sells = "Miner Blacksmith", items = "OreCopper OreTin OreIron Copper Tin Bronze Iron",
        bad = "The smithy of %s stands still, there is no metal.", good = "They found a new vein of ore near %s." },
    cloth = { word = "flax, wool and fabric", lacks = true, sells = "Seamster AnimalBreederFold", items = "Flax FlaxStalk Wool LinenThread WoolThread LinenFabric WoolFabric",
        bad = "Moths got into the wool and linen of %s.", good = "The looms of %s don't stand still." },
    drinks = { word = "ale and wine", sells = "Innkeeper", items = "OatAle OatBeer RyeBeer WheatBeer Mead AppleWine BerryWine CherryWine PearWine PlumWine",
        good = "The cellar of %s is full of ale and wine." },
    herbs = { word = "herbs and potions", sells = "Herbalist", items = "Thistle Dandelion Daisy Chicory StJohnsWort BroadleafPlantain Henbane Potion_Heal1 Potion_HoT1 Potion_Cure",
        good = "The herbs grow knee-high around %s." },
    crafts = { word = "bowls and baskets", sells = "Craftsman", items = "WickerBasket_A WickerBasket_B WickerBasket_C ClayJug_A ClayBowl_A WoodenBowl_A WoodenPlate_A WineBottle BeerBottle",
        good = "Everybody wants the bowls and baskets from %s." },
}
for _, kind in pairs(Plan.KINDS) do
    local list = {}
    for item in kind.items:gmatch("%S+") do list[#list + 1] = item end
    kind.items = list
end

function Plan.word(kind)
    return kind and Plan.KINDS[kind] and Plan.KINDS[kind].word or "everything"
end

-- The kind of goods a merchant stands for, from the game's name of their stock ("Farmer1"), or nil.
function Plan.kindOf(category)
    local name = (category:gsub("%d", ""))
    for key, kind in pairs(Plan.KINDS) do
        for seller in kind.sells:gmatch("%w+") do
            if seller == name then return key end
        end
    end
    return nil
end

---------------------------------------------------------------- one turn
local function pick(list, random)
    return list[math.min(#list, math.floor(random() * #list) + 1)]
end

local function newDeck(random)
    local cards, deck = {}, ""
    for card in DECK:gmatch("%w") do cards[#cards + 1] = card end
    while #cards > 0 do deck = deck .. table.remove(cards, math.min(#cards, math.floor(random() * #cards) + 1)) end
    return deck
end

-- They run short of something they sell themselves, where you can see it, or of grain.
local function lackOf(kinds, random)
    local list = { "grain" }
    for _, key in ipairs(kinds) do
        if Plan.KINDS[key].lacks and key ~= "grain" then list[#list + 1] = key end
    end
    return pick(list, random)
end

local function wordFor(state, before)
    if state < (before == Plan.POOR and POOR_UNTIL or POOR_BELOW) then return Plan.POOR end
    if state > (before == Plan.RICH and RICH_UNTIL or RICH_ABOVE) then return Plan.RICH end
    return Plan.FINE
end

-- What there is to say about a village that changed, and how much it matters.
local function newsOf(village, before)
    if village.word == Plan.POOR then return 3, string.format(Plan.KINDS[village.lack].bad, village.name) end
    if village.word == Plan.RICH then return 2, string.format(Plan.KINDS[village.plenty].good, village.name) end
    return before == Plan.POOR and 1 or 0, string.format(before == Plan.POOR and "%s is back on its feet." or "Life in %s is back to normal.", village.name)
end

-- villages = list of { name, kinds, metres, state, word, deck, poorFor, help }. Changes them, and returns the one piece of news and
-- whether it is "good" or "bad", or nil.
-- random gives a number from 0 to 1.
function Plan.turn(villages, random)
    local poor, isDry, low, high = 0, random() < DRY, nil, nil
    for _, village in ipairs(villages) do
        village.state = village.state or 30 + 40 * random()
        village.word = village.word or Plan.FINE
        if village.word == Plan.POOR then poor = poor + 1 end
    end
    for _, village in ipairs(villages) do
        if (village.deck or "") == "" then village.deck = newDeck(random) end
        local card = village.deck:sub(1, 1)
        village.deck = village.deck:sub(2, #village.deck)
        if card == "b" and poor >= MOST_POOR then card = "q" end
        local change = card == "g" and GOOD or card == "b" and -BAD or 0
        local state = village.state + change * (0.7 + 0.6 * random()) - (isDry and DRY_COSTS or 0)
        state = state + PULL * (50 - state) + ((village.poorFor or 0) >= RESCUE_AFTER and RESCUE or 0) + math.min(Plan.MOST_HELP, village.help or 0)
        village.state, village.help = state, 0
        if not low or state < low.state then low = village end
        if not high or state > high.state then high = village end
    end
    -- The best-off village sells to the worst-off.
    if low and low ~= high then low.state, high.state = low.state + 4, high.state - 2 end

    local best, bestMetres, kind, news = -1, 0, isDry and "bad" or nil, isDry and "Bad weather all over the valley. Every village has lost a part of its harvest." or nil
    for _, village in ipairs(villages) do
        village.state = math.max(0, math.min(100, village.state))
        local before = village.word
        village.word = wordFor(village.state, before)
        village.poorFor = village.word == Plan.POOR and (village.poorFor or 0) + 1 or 0
        if village.word ~= Plan.POOR then village.lack = nil elseif not village.lack then village.lack = lackOf(village.kinds, random) end
        if village.word ~= Plan.RICH then village.plenty = nil elseif not village.plenty then village.plenty = pick(village.kinds, random) end
        if village.word ~= before then
            local weight, text = newsOf(village, before)
            if weight > best or weight == best and village.metres < bestMetres then best, bestMetres, kind, news = weight, village.metres, weight == 3 and "bad" or weight > 0 and "good" or nil, text end
        end
    end
    return news, kind
end

---------------------------------------------------------------- merchants' bags
-- What a bag should look like, as one word, so we can see whether it already does.
function Plan.look(village)
    local kind = village.word == Plan.POOR and village.lack or village.word == Plan.RICH and village.plenty
    return kind and village.word .. "/" .. kind or Plan.FINE
end

-- How many pieces more (or less) of an item, from how many there are now.
function Plan.difference(word, item, count)
    if word == Plan.FINE then return 0 end
    local share = item == "Coin" and COINS or word == Plan.POOR and LACKING or PLENTY
    return math.floor(count * share + 0.5) * (word == Plan.POOR and -1 or 1)
end

---------------------------------------------------------------- help and friendship
-- had and now: item -> count. Only what is more than at the beginning counts, so buying and selling the same sack is no help.
function Plan.worth(had, now, priceOf)
    local worth = 0
    for item, count in pairs(now) do worth = worth + math.max(0, count - (had[item] or count)) * priceOf(item) end
    return worth
end

function Plan.help(worth)
    return math.min(Plan.MOST_HELP, worth / Plan.HELP_WORTH * Plan.MOST_HELP)
end

-- Who sends a gift: the best friend who can spare something, or nil.
function Plan.giver(villages)
    local best
    for _, village in ipairs(villages) do
        local friend = village.friend or 0
        if village.word ~= Plan.POOR and friend >= Plan.GIFT_FROM and (not best or friend > best.friend) then best = village end
    end
    return best
end

-- More or fewer guests at the player's stalls: 1 is normal.
function Plan.guests(villages)
    local sum = 0
    for _, village in ipairs(villages) do sum = sum + (village.word == Plan.RICH and 1 or village.word == Plan.POOR and -1 or 0) end
    return #villages > 0 and 1 + 0.5 * sum / #villages or 1
end

---------------------------------------------------------------- words
function Plan.capital(text)
    return text:sub(1, 1):upper() .. text:sub(2, #text)
end

local MOST_LINES = 4

-- One line per village that has something to tell: { name, text }. Struggling ones first, then friends and those who do well.
function Plan.lines(villages)
    local list = {}
    for _, village in ipairs(villages) do
        local friend = village.friend or 0
        local parts = {}
        if village.word == Plan.POOR then parts[1] = string.format("Struggling. Their merchants would be glad about %s.", Plan.word(village.lack)) end
        if village.word == Plan.RICH then parts[1] = string.format("Doing well, with plenty of %s.", Plan.word(village.plenty)) end
        if friend >= Plan.GIFT_FROM then parts[#parts + 1] = "They are good friends." elseif friend > 0 then parts[#parts + 1] = "They remember your help." end
        if #parts > 0 then
            list[#list + 1] = { name = Plan.capital(village.name), text = table.concat(parts, " "), weight = (village.word == Plan.POOR and 1000 or 0) + friend, metres = village.metres }
        end
    end
    table.sort(list, function(a, b)
        if a.weight ~= b.weight then return a.weight > b.weight end
        return a.metres < b.metres
    end)
    while #list > MOST_LINES do table.remove(list) end
    return list
end

---------------------------------------------------------------- names
-- The map in the game shows the names, our save data only colours. Both are the same spots in another scale, maybe turned or mirrored.
local CLOSE = 0.06 -- of the size of the map
local TURNS = { { 1, 0, 0, 1 }, { 1, 0, 0, -1 }, { -1, 0, 0, 1 }, { -1, 0, 0, -1 }, { 0, 1, 1, 0 }, { 0, 1, -1, 0 }, { 0, -1, 1, 0 }, { 0, -1, -1, 0 } }

local function centred(points)
    local x, y, size, list = 0, 0, 0, {}
    for _, p in ipairs(points) do x, y = x + p.X / #points, y + p.Y / #points end
    for index, p in ipairs(points) do
        list[index] = { X = p.X - x, Y = p.Y - y }
        size = size + (list[index].X ^ 2 + list[index].Y ^ 2) / #points
    end
    if size <= 0 then return nil end
    for _, p in ipairs(list) do p.X, p.Y = p.X / math.sqrt(size), p.Y / math.sqrt(size) end
    return list
end

-- places and markers: lists of { X, Y }. Returns for every place the number of its marker, or nil when it doesn't fit beyond doubt:
-- every place needs a marker of its own, and only one way of turning the map may work.
function Plan.matchMap(places, markers)
    if #places < 4 or #places ~= #markers then return nil end
    local a, b, found = centred(places), centred(markers), nil
    if not a or not b then return nil end
    for _, turn in ipairs(TURNS) do
        local match, used = {}, {}
        for index, p in ipairs(a) do
            local x, y = p.X * turn[1] + p.Y * turn[2], p.X * turn[3] + p.Y * turn[4]
            for other, q in ipairs(b) do
                if not used[other] and not match[index] and math.abs(q.X - x) < CLOSE and math.abs(q.Y - y) < CLOSE then match[index], used[other] = other, true end
            end
        end
        if #match == #a then
            if found then return nil end
            found = match
        end
    end
    return found
end

return Plan
