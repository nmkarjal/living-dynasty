-- The thinking behind felling and planting, without any game access, so tools/test_forestry.py can run it.
-- Places are in the game's centimetres (X, Y, Z), distances in metres.
local Plan = {}

-- Logs per tree are from the game's data (2026-12-20). The seedling names are from real saves; the game calls its planted pine a spruce.
Plan.SPECIES = {
    Birch = { logs = 2, seedlings = { "BirchTreeD" } },
    Pine = { logs = 3, seedlings = { "SpruceTreeC" } },
    Maple = { logs = 4, seedlings = { "MapleTreeD", "MapleTreeE" } },
}
Plan.KINDS = {}
for _, name in ipairs({ "Birch", "Pine", "Maple" }) do
    for _, letter in ipairs({ "a", "b", "c", "d", "e" }) do
        Plan.KINDS[#Plan.KINDS + 1] = { species = name, tree = "BP_ResourceFoliage_" .. name .. "_" .. letter .. "_C",
            stump = "BP_ResourceEmptyFoliage_" .. name .. "_" .. letter .. "_C" }
    end
end

local CELL = 15 -- metres, the size of one square of the tree map
local STAND, LEAVE = 15, 3 -- a tree only falls when this many others stand within that many metres
local SPACING, CLUSTER = 3.5, 12 -- a young tree stands at least this far from any other, and at most this far from its "mother"
local DARTS = 30 -- how many places are tried for one young tree
local TALL = 20 -- metres a falling tree can reach

---------------------------------------------------------------- numbers
-- Random numbers that are the same in every Lua, so a test can repeat them. state = { seed }
function Plan.random(state)
    state.seed = (state.seed * 16807) % 2147483647
    return state.seed / 2147483647
end

function Plan.distance(a, b)
    local x, y = a.X - b.X, a.Y - b.Y
    return math.sqrt(x * x + y * y) / 100
end

-- How many logs one tree stands for: its own, or more when the cutters make more than their trees for a day would give.
function Plan.worth(species, madePerDay, cutters, treesPerDay)
    return math.max(Plan.SPECIES[species].logs, madePerDay / math.max(1, cutters * treesPerDay))
end

-- The game counts in seasons. This many season changes have to come until at least so many days are over.
function Plan.seasonsFor(days, day, daysPerSeason)
    local untilFirst = math.max(1, daysPerSeason - day + 1)
    return 1 + math.max(0, math.ceil((days - untilFirst) / daysPerSeason))
end

function Plan.daysBetween(last, now, daysPerSeason)
    if now.season == last.season then return math.max(0, now.day - last.day) end
    return math.max(1, daysPerSeason - last.day + now.day)
end

---------------------------------------------------------------- a map of trees, so neighbours are found without looking at all of them
local function square(place)
    return math.floor(place.X / 100 / CELL), math.floor(place.Y / 100 / CELL)
end

function Plan.add(map, tree)
    local x, y = square(tree.place)
    local key = x .. "," .. y
    map.squares[key] = map.squares[key] or {}
    table.insert(map.squares[key], tree)
end

function Plan.newMap(trees)
    local map = { squares = {} }
    for _, tree in ipairs(trees) do Plan.add(map, tree) end
    return map
end

-- Calls fn(tree, distance) for everything within a radius. Stops when fn returns true.
function Plan.near(map, place, radius, fn)
    local x, y = square(place)
    local reach = math.ceil(radius / CELL)
    for i = x - reach, x + reach do
        for j = y - reach, y + reach do
            for _, tree in ipairs(map.squares[i .. "," .. j] or {}) do
                local distance = Plan.distance(tree.place, place)
                if distance <= radius and fn(tree, distance) then return true end
            end
        end
    end
    return false
end

---------------------------------------------------------------- places to stay away from
local function toSegment(place, a, b)
    local x, y = b.X - a.X, b.Y - a.Y
    local length = x * x + y * y
    local share = length == 0 and 0 or ((place.X - a.X) * x + (place.Y - a.Y) * y) / length
    share = math.max(0, math.min(1, share))
    return Plan.distance(place, { X = a.X + share * x, Y = a.Y + share * y })
end

local function toBox(place, box)
    local x = math.max(box.low.X - place.X, 0, place.X - box.high.X)
    local y = math.max(box.low.Y - place.Y, 0, place.Y - box.high.Y)
    return math.sqrt(x * x + y * y) / 100
end

-- zone: a circle (place), a box (low, high) or a line (from, to), and how many metres to keep for felling (fell) and planting (plant).
function Plan.isFree(place, zones, purpose)
    for _, zone in ipairs(zones) do
        local keep = zone[purpose]
        if keep then
            local distance = zone.place and Plan.distance(place, zone.place) or zone.low and toBox(place, zone) or toSegment(place, zone.from, zone.to)
            if distance < keep then return false end
        end
    end
    return true
end

---------------------------------------------------------------- felling
-- tree: place, species, kind, index, and felled, skip or planted when it must not be touched.
-- share = how much of the forest may be missing. It counts around every single tree, so no bare spot appears anywhere.
function Plan.mayFell(tree, map, zones, share)
    if tree.felled or tree.skip or tree.planted or not Plan.isFree(tree.place, zones, "fell") then return false end
    local standing, missing = 0, 0
    Plan.near(map, tree.place, STAND, function(other)
        if other == tree then return false end
        if other.felled then missing = missing + 1 else standing = standing + 1 end
        return false
    end)
    return standing >= LEAVE and missing + 1 <= share * (standing + missing + 1)
end

-- Sorts the trees around a woodshed: close ones first, but a little mixed, so no bare circle appears around it.
function Plan.sort(trees, from)
    for _, tree in ipairs(trees) do tree.order = Plan.distance(tree.place, from) + (tree.index * 7 % 13) * 2 end
    table.sort(trees, function(a, b)
        if a.order ~= b.order then return a.order < b.order end
        return a.index < b.index
    end)
end

-- The next tree from a sorted list. accept(tree) can refuse, for example because you are watching.
function Plan.pickTree(trees, map, zones, share, accept)
    for _, tree in ipairs(trees) do
        if not tree.felled and not tree.skip and (not accept or accept(tree)) and Plan.mayFell(tree, map, zones, share) then return tree end
    end
    return nil
end

-- A tree falls away from whoever cuts it. Nobody may stand there.
function Plan.isSafe(tree, cutter, person)
    local distance = Plan.distance(tree, person)
    if distance > TALL then return true end
    if distance < 3 then return false end
    local x, y = tree.X - cutter.X, tree.Y - cutter.Y
    local px, py = person.X - tree.X, person.Y - tree.Y
    local length = math.max(1, math.sqrt(x * x + y * y)) * math.max(1, math.sqrt(px * px + py * py))
    return (x * px + y * py) / length < 0.3
end

---------------------------------------------------------------- planting
-- Young trees grow where nature would put them: near an older tree of their kind (so they stand in groups), but never closer
-- than SPACING to anything (Poisson-disk). stumps = places of felled trees, which will need their room again.
function Plan.plantSpot(trees, map, zones, from, radius, random)
    if #trees == 0 then return nil end
    for _ = 1, DARTS do
        local mother = trees[1 + math.floor(Plan.random(random) * #trees)]
        if mother.species and Plan.distance(mother.place, from) <= radius then
            local angle, far = Plan.random(random) * 6.2832, SPACING + Plan.random(random) * (CLUSTER - SPACING)
            local place = { X = mother.place.X + math.cos(angle) * far * 100, Y = mother.place.Y + math.sin(angle) * far * 100, Z = mother.place.Z }
            local isTight = Plan.near(map, place, SPACING, function() return true end)
            if not isTight and Plan.isFree(place, zones, "plant") then
                local seedlings = Plan.SPECIES[mother.species].seedlings
                return { place = place, species = mother.species, seedling = seedlings[1 + math.floor(Plan.random(random) * #seedlings)],
                    turn = Plan.random(random) * 360 }
            end
        end
    end
    return nil
end

return Plan
