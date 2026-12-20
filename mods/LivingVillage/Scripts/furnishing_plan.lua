-- The thinking behind homes: what a household likes, what it wishes for next, whether it can pay. No game access, so
-- tools/test_furnishing.py can run it.
--
-- opening: one place where something could be changed: { key, kind, now, allowed = { names } }. For walls now and allowed are names of pieces,
--          for beds, fireplaces and chests numbers (0 = the simple one that came with the house).
-- option:  { key, kind, piece, cost = { { item, count } }, price (coins) }
-- member:  { id, coins, clothes (0 to 3), wage }, grown-ups only
-- roll:    a function that gives a random number from 0 up to 1
local Plan = {}

Plan.EMPTY = "Empty"
Plan.GROWN_UP = 18
Plan.KINDS = { "shelf", "rack", "light", "curtain", "door", "bed", "fireplace", "chest" }
local ON_WALLS = { shelf = true, rack = true, light = true }
local FOOD_MONEY = 30 -- coins everybody keeps for food, about three days
local PATIENCE = 10 -- days of wages somebody is ready to save for one wish
local SAME_AGAIN = 0.3 -- twice the same kind in a row is less likely
local FAVOURITE = 4 -- how much more likely the piece is that they like best
local SHORTEST_REST, LONGEST_REST = 4, 10 -- days between two new things

-- share = how much of their free money goes into one piece, rest = how long they wait afterwards
local TASTES = {
    shelves = { words = "loves shelves", share = 0.5, rest = 1, full = 1, weights = { shelf = 6, rack = 2 } },
    light = { words = "likes light", share = 0.5, rest = 1, full = 0.8, weights = { light = 6, curtain = 3 } },
    comfort = { words = "comfort first", share = 0.7, rest = 1, full = 0.7, weights = { bed = 6, fireplace = 4, curtain = 2 } },
    tidy = { words = "everything in its place", share = 0.5, rest = 1, full = 1, weights = { rack = 5, chest = 3, shelf = 3 } },
    proud = { words = "likes to show off", share = 0.7, rest = 0.8, full = 0.9, weights = { door = 4, fireplace = 4, chest = 3 } },
    saver = { words = "saves money", share = 0.25, rest = 1.6, full = 0.5, weights = {} },
}
local ORDER = { "shelves", "light", "comfort", "tidy", "proud", "saver" }

---------------------------------------------------------------- small helpers
-- A number from 0 up to 1 that is always the same for the same text.
function Plan.dice(text)
    local value = 7
    for index = 1, #text do value = (value * 31 + text:byte(index)) % 1000003 end
    return value * 7919 % 100003 % 1000 / 1000
end

local function draw(weights, roll)
    local sum = 0
    for _, entry in ipairs(weights) do sum = sum + entry.weight end
    if sum <= 0 then return nil end
    local point = roll() * sum
    for _, entry in ipairs(weights) do
        point = point - entry.weight
        if point < 0 then return entry.value end
    end
    return weights[#weights].value
end

---------------------------------------------------------------- pieces
-- What a wall piece is, or nil for everything villagers leave alone (trophies, banners, ivy and so on).
function Plan.kindOf(piece)
    if piece == "Candlestick" then return "light" end
    return piece:find("^Shelf_") and "shelf" or piece:find("^Rack_") and "rack" or piece:find("^WindowCurtain_") and "curtain" or piece:find("^Door_") and "door" or nil
end

local OUTSIDE = { "Ivy", "Shutters", "Outdoor", "Planter", "lowerpot" }

-- Looks at everything the game allows at one place of a wall. Returns "inside", "outside", "door" or nil when that is unclear, and the
-- pieces villagers may choose from. One thing that only belongs outside is enough to stay away.
function Plan.side(names)
    local pieces, doors = {}, false
    for _, name in ipairs(names) do
        for _, word in ipairs(OUTSIDE) do
            if name:find(word, 1, true) then return "outside", {} end
        end
        local kind = Plan.kindOf(name)
        if kind then pieces[#pieces + 1] = name end
        doors = doors or kind == "door"
    end
    if #pieces == 0 then return nil, {} end
    return doors and "door" or "inside", pieces
end

-- The simple door every house comes with.
local function isStandardDoor(piece)
    return piece == "Door_A_Left" or piece == "Door_A_Right"
end

-- True when nobody has chosen anything here yet.
function Plan.isOpen(opening)
    if type(opening.now) == "number" then return opening.now == 0 end
    return opening.now == Plan.EMPTY and opening.kind ~= "door" or opening.kind == "door" and isStandardDoor(opening.now)
end

---------------------------------------------------------------- taste: "light:483920" = the name and a number that makes everybody different
function Plan.newTaste(roll)
    return ORDER[math.floor(roll() * #ORDER) + 1] .. ":" .. math.floor(roll() * 1000000)
end

function Plan.taste(text)
    local name, number = text:match("^(%w+):(%d+)$")
    if not name or not TASTES[name] then return nil end
    local base, taste = TASTES[name], { name = name, seed = number, words = TASTES[name].words, share = TASTES[name].share, rest = TASTES[name].rest, weights = {} }
    for _, kind in ipairs(Plan.KINDS) do
        taste.weights[kind] = (base.weights[kind] or 1) * (0.5 + Plan.dice(number .. kind))
    end
    taste.full = math.min(0.85, (0.4 + 0.45 * Plan.dice(number .. "full")) * base.full)
    taste.lights = 1 + (name == "light" and 1 or 0) + (Plan.dice(number .. "lights") > 0.7 and 1 or 0)
    return taste
end

-- The piece of a kind they like best. Always the same one for the same household.
local function favourite(taste, pieces)
    local best, most = nil, -1
    for _, piece in ipairs(pieces) do
        local value = Plan.dice(taste.seed .. piece)
        if value > most then best, most = piece, value end
    end
    return best
end

---------------------------------------------------------------- money, in whole coins unless it says tenths
local function spare(member, clothesAreSold)
    -- A first set of proper clothes comes before anything for the home.
    if clothesAreSold and member.clothes < 1 then return 0 end
    return math.max(0, member.coins - FOOD_MONEY)
end

-- What a household would spend on one piece now, and what it could save for.
function Plan.budget(members, taste, clothesAreSold)
    local now, daily = 0, 0
    for _, member in ipairs(members) do
        now = now + spare(member, clothesAreSold)
        if not clothesAreSold or member.clothes >= 1 then daily = daily + (member.wage or 0) end
    end
    return now * taste.share, (now + daily * PATIENCE) * taste.share
end

-- Who pays how much, in tenths of a coin: everybody by what they can spare. nil when it is not enough.
function Plan.bill(members, price, clothesAreSold)
    local total, all, parts = math.ceil(price * 10 - 0.0001), 0, {}
    for _, member in ipairs(members) do
        local has = math.floor(spare(member, clothesAreSold) * 10)
        if has > 0 then parts[#parts + 1], all = { id = member.id, has = has, amount = 0 }, all + has end
    end
    if total <= 0 or all < total then return nil end
    local left = total
    for _, part in ipairs(parts) do
        part.amount = math.floor(total * part.has / all)
        left = left - part.amount
    end
    for _, part in ipairs(parts) do -- the last tenths that rounding left over
        local more = math.min(left, part.has - part.amount)
        part.amount, left = part.amount + more, left - more
    end
    local bill = {}
    for _, part in ipairs(parts) do
        if part.amount > 0 then bill[#bill + 1] = { id = part.id, amount = part.amount } end
    end
    return bill
end

function Plan.price(cost, priceOf)
    local sum = 0
    for _, need in ipairs(cost) do
        local price = priceOf(need.item)
        if not price then return nil end
        sum = sum + need.count * price
    end
    return sum > 0 and sum or nil
end

---------------------------------------------------------------- the next wish
-- home = { openings (free ones), walls (places on inside walls), used (of those, how many have something), lights, curtain (what hangs at
--          another window, or nil) }
-- offer(opening, piece) gives { cost, price }, or nil when the piece is locked or its cost is not known.
-- Returns the options by kind, and how many pieces were left out because offer said no.
function Plan.options(home, taste, mayLight, offer)
    local options, refused = {}, 0
    local isFull = home.used >= math.max(1, math.floor(home.walls * taste.full + 0.5))
    for _, opening in ipairs(home.openings) do
        for _, piece in ipairs(opening.allowed) do
            local kind = type(piece) == "string" and Plan.kindOf(piece) or opening.kind
            local isWanted = not (ON_WALLS[kind] and isFull) and not (kind == "light" and (not mayLight or home.lights >= taste.lights))
                and not (kind == "curtain" and home.curtain and home.curtain ~= piece) and not (kind == "door" and isStandardDoor(piece))
                and not (kind == "door" and piece:match("_(%w+)$") ~= opening.now:match("_(%w+)$"))
            if isWanted then
                local offered = offer(opening, piece)
                if offered then
                    options[kind] = options[kind] or {}
                    table.insert(options[kind], { key = opening.key, kind = kind, piece = piece, cost = offered.cost, price = offered.price })
                else
                    refused = refused + 1
                end
            end
        end
    end
    return options, refused
end

-- A weighted draw: first what kind of thing, then which one, then where. The price only decides what is out of reach.
function Plan.wish(options, taste, last, now, later, roll)
    local kinds = {}
    for _, kind in ipairs(Plan.KINDS) do
        local pieces, places = {}, {}
        for _, option in ipairs(options[kind] or {}) do
            if option.price <= later then
                if not places[option.piece] then
                    pieces[#pieces + 1], places[option.piece] = option.piece, {}
                end
                table.insert(places[option.piece], option)
            end
        end
        if #pieces > 0 then
            local isNear = false
            for _, piece in ipairs(pieces) do isNear = isNear or places[piece][1].price <= now end
            kinds[#kinds + 1] = { value = { pieces = pieces, places = places }, weight = taste.weights[kind] * (kind == last and SAME_AGAIN or 1) * (isNear and 1 or 0.5) }
        end
    end
    local chosen = draw(kinds, roll)
    if not chosen then return nil end
    local best, weights = favourite(taste, chosen.pieces), {}
    for _, piece in ipairs(chosen.pieces) do weights[#weights + 1] = { value = piece, weight = piece == best and FAVOURITE or 1 } end
    local places = chosen.places[draw(weights, roll)]
    return places[math.floor(roll() * #places) + 1]
end

-- Finds a wish again among today's options, with today's price.
function Plan.find(options, key, piece)
    for _, list in pairs(options) do
        for _, option in ipairs(list) do
            if option.key == key and option.piece == piece then return option end
        end
    end
    return nil
end

function Plan.restDays(taste, roll)
    return math.floor((SHORTEST_REST + roll() * (LONGEST_REST - SHORTEST_REST)) * taste.rest + 0.5)
end

-- How many homes may get something new on one day.
function Plan.perDay(households)
    return math.max(1, math.ceil(households / 8))
end

---------------------------------------------------------------- who lives there
-- people = grown-ups in the house: { id, age }, known = ids that lived there at the last look (by id), head = the one whose taste counts.
-- Returns the head now, and true when everybody is new.
function Plan.head(people, known, head)
    local best, bestKnown
    for _, person in ipairs(people) do
        if person.id == head then return head, false end
        if not best or person.age > best.age or person.age == best.age and person.id < best.id then best = person end
        if known[person.id] and (not bestKnown or person.age > bestKnown.age) then bestKnown = person end
    end
    if bestKnown then return bestKnown.id, false end
    return best and best.id, true
end

---------------------------------------------------------------- words
local THINGS = { shelf = "a shelf", rack = "a hanging rack", light = "a candlestick", curtain = "curtains", door = "a new door", bed = "a better bed", fireplace = "a nicer fireplace",
    chest = "a better chest" }
-- The item table calls a bar simply by its metal.
local ITEMS = { Iron = "iron bars", Copper = "copper bars", Bronze = "bronze bars", Log = "logs", Plank = "planks", Rock = "stones", Straw = "straw", Clay = "clay", Leather = "leather",
    Feather = "feathers", LinenFabric = "linen fabric", WoolFabric = "wool fabric", LinenThread = "linen thread", WoolThread = "wool thread", Stick = "sticks" }

function Plan.thing(kind)
    return THINGS[kind] or "something nice"
end

function Plan.word(item)
    return ITEMS[item] or (item:gsub("(%l)(%u)", "%1 %2"):lower())
end

-- "2 Iron, 4 Log" and back.
function Plan.costText(cost)
    local parts = {}
    for _, need in ipairs(cost) do parts[#parts + 1] = string.format("%.0f %s", need.count, need.item) end
    return table.concat(parts, ", ")
end

function Plan.readCost(text)
    local cost = {}
    for count, item in text:gmatch("(%d+) ([%w_]+)") do cost[#cost + 1] = { item = item, count = tonumber(count) } end
    return #cost > 0 and cost or nil
end

return Plan
