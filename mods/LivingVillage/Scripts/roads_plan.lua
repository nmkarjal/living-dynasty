-- Where are your roads, and which way along them would be worth it? Pure thinking, no game access. Places are in centimetres, like in the
-- game. Villagers find their own way, this only tells how good it is.
--
-- A road you built is a chain of straight pieces, 1.5 to 15 m long in the author's village. First the pieces are joined to a network, then a
-- route is searched in it. The numbers were tried out on a copy of the author's village, see docs/design/roads.md.
local Plan = {}

Plan.OFF_ROAD = 2 -- a metre on the grass counts as this many on the road
Plan.LONGER = 1.5 -- but a way is never longer than this, compared with walking straight
Plan.LEAST_ON_ROAD, Plan.LEAST_SHARE = 600, 0.3 -- a route has to be on the road for this far, and for this part of the way
Plan.SHORTEST_WALK = 1200 -- shorter walks stay as they are
Plan.LONGEST_WALK = 15000 -- longer ones are left to the game until they come closer
local GAP = 450 -- ends closer than this to another piece belong together. the author's pieces end up to 4 m from each other
local LINK = 1500 -- a bigger hole, crossed on the grass
Plan.HALF = 100 -- half the width of a road
Plan.ON_ROAD = 60 -- this far beside the road still counts as on it

local function distance(a, b)
    local x, y = a.X - b.X, a.Y - b.Y
    return math.sqrt(x * x + y * y)
end
Plan.distance = distance

local function between(a, b, share)
    return { X = a.X + (b.X - a.X) * share, Y = a.Y + (b.Y - a.Y) * share, Z = a.Z + (b.Z - a.Z) * share }
end

-- The closest place on a piece: how far along (0 to 1) and how far away.
local function closest(piece, place)
    local x, y = piece.to.X - piece.from.X, piece.to.Y - piece.from.Y
    local share = math.max(0, math.min(1, ((place.X - piece.from.X) * x + (place.Y - piece.from.Y) * y) / (piece.length * piece.length)))
    local dx, dy = place.X - piece.from.X - x * share, place.Y - piece.from.Y - y * share
    return share, math.sqrt(dx * dx + dy * dy)
end

---------------------------------------------------------------- the network
-- pieces = { { from, to }, ... }
function Plan.newNetwork(pieces)
    local network = { pieces = {}, nodes = 0, done = 0, length = 0, loose = 0 }
    for _, piece in ipairs(pieces) do
        local length = distance(piece.from, piece.to)
        if length > 10 then
            network.pieces[#network.pieces + 1] = { index = #network.pieces + 1, from = piece.from, to = piece.to, length = length, nodes = {} }
            network.length = network.length + length
        end
    end
    return network
end

local function addNode(network, piece, share)
    for _, node in ipairs(piece.nodes) do
        if math.abs(node.share - share) * piece.length < 30 then return node end
    end
    local node = between(piece.from, piece.to, share)
    network.nodes = network.nodes + 1
    node.index, node.piece, node.share, node.joined = network.nodes, piece, share, {}
    piece.nodes[#piece.nodes + 1] = node
    table.sort(piece.nodes, function(a, b) return a.share < b.share end)
    return node
end

local function join(a, b, onRoad)
    local length = distance(a, b)
    a.joined[#a.joined + 1] = { node = b, length = length, onRoad = onRoad }
    b.joined[#b.joined + 1] = { node = a, length = length, onRoad = onRoad }
end

-- Where two pieces cross each other, as shares of both, or nil.
local function crossing(a, b)
    local ax, ay, bx, by = a.to.X - a.from.X, a.to.Y - a.from.Y, b.to.X - b.from.X, b.to.Y - b.from.Y
    local cross = ax * by - ay * bx
    if math.abs(cross) < 1 then return nil end
    local x, y = b.from.X - a.from.X, b.from.Y - a.from.Y
    local s, t = (x * by - y * bx) / cross, (x * ay - y * ax) / cross
    if s < 0 or s > 1 or t < 0 or t > 1 then return nil end
    return s, t
end

-- Joins the next few pieces with the others. Returns true when all are done. Every end is tied to everything close to it, and an end
-- with nothing close is tied to the nearest piece across the grass.
function Plan.buildSome(network, count)
    local pieces = network.pieces
    for _ = 1, count do
        local index = network.done + 1
        local piece = pieces[index]
        if not piece then return true end
        network.done = index
        for share = 0, 1 do
            local node = addNode(network, piece, share)
            local best, bestShare, gap
            for other, target in ipairs(pieces) do
                if other ~= index then
                    local where, away = closest(target, node)
                    if away <= GAP then join(node, addNode(network, target, where), true) end
                    if not gap or away < gap then best, bestShare, gap = target, where, away end
                end
            end
            if gap and gap > GAP then
                if gap <= LINK then join(node, addNode(network, best, bestShare), false) else network.loose = network.loose + 1 end
            end
        end
        for other = index + 1, #pieces do
            local s, t = crossing(piece, pieces[other])
            if s then join(addNode(network, piece, s), addNode(network, pieces[other], t), true) end
        end
    end
    return network.done >= #pieces
end

-- The distance to the edge of the nearest road, in centimetres. 0 = on it.
function Plan.besideRoad(network, place)
    local best = math.huge
    for _, piece in ipairs(network.pieces) do
        local _, away = closest(piece, place)
        best = math.min(best, math.max(0, away - Plan.HALF))
    end
    return best
end

---------------------------------------------------------------- the search
local function push(heap, item)
    local i = #heap + 1
    heap[i] = item
    while i > 1 do
        local parent = i // 2
        if heap[parent].guess <= heap[i].guess then break end
        heap[parent], heap[i] = heap[i], heap[parent]
        i = parent
    end
end

local function pop(heap)
    local first, last = heap[1], #heap
    heap[1] = heap[last]
    heap[last] = nil -- one after the other: with a single item left both are the same place
    last = last - 1
    local i = 1
    while true do
        local child = i * 2
        if child > last then break end
        if child < last and heap[child + 1].guess < heap[child].guess then child = child + 1 end
        if heap[i].guess <= heap[child].guess then break end
        heap[i], heap[child] = heap[child], heap[i]
        i = child
    end
    return first
end

-- The buildings that can be in the way between two places.
local function nearby(buildings, from, to, reach)
    local list = {}
    for _, building in ipairs(buildings or {}) do
        if distance(building, from) + distance(building, to) < reach + 2 * building.radius then list[#list + 1] = building end
    end
    return list
end

-- Walking distance on the grass. Every building is a circle, and going round one takes up to 1.14 times its radius longer.
local function walking(from, to, buildings)
    local length = distance(from, to)
    if length < 1 then return length end
    local line, extra = { from = from, to = to, length = length }, 0
    for _, building in ipairs(buildings) do
        local share, away = closest(line, building)
        if share > 0 and share < 1 and away < building.radius then extra = extra + 1.14 * (building.radius - away) end
    end
    return length + extra
end

-- Places where somebody could step on or off a piece: straight across, or at an angle to both sides. Only those that can still be
-- better than walking straight.
local function doors(network, place, other, limit, buildings)
    local list = {}
    for _, piece in ipairs(network.pieces) do
        local share, away = closest(piece, place)
        if away * Plan.OFF_ROAD < limit then
            -- People walk to a road at an angle. This is the cheapest one.
            local slant = away / math.sqrt(Plan.OFF_ROAD * Plan.OFF_ROAD - 1) / piece.length
            local last
            for _, try in ipairs({ share - slant, share, share + slant }) do
                try = math.max(0, math.min(1, try))
                if try ~= last then
                    last = try
                    local door = between(piece.from, piece.to, try)
                    door.piece, door.share = piece, try
                    if distance(place, door) * Plan.OFF_ROAD + distance(door, other) < limit then
                        door.walk = walking(place, door, buildings)
                        door.cost = door.walk * Plan.OFF_ROAD
                        list[#list + 1] = door
                    end
                end
            end
        end
    end
    return list
end

-- The cheapest way from one place to another along the roads, or nil when walking straight is better.
-- buildings = { { X, Y, radius }, ... }. Returns { points, length, onRoad, direct }, the points without start and goal.
function Plan.route(network, from, to, buildings)
    local direct = distance(from, to)
    if #network.pieces == 0 or direct < Plan.SHORTEST_WALK or direct > Plan.LONGEST_WALK then return nil end
    buildings = nearby(buildings, from, to, direct * Plan.OFF_ROAD)
    direct = walking(from, to, buildings)
    local limit = direct * Plan.OFF_ROAD
    local exits = {}
    for _, exit in ipairs(doors(network, to, from, limit, buildings)) do
        local index = exit.piece.index
        exits[index] = exits[index] or {}
        table.insert(exits[index], exit)
    end
    if not next(exits) then return nil end

    local heap, best, done, reached = {}, { cost = limit }, {}, {}
    -- step = { place, cost, before = the step before it, road = way on the road so far, length = the whole way so far }
    local function leave(step, piece)
        for _, exit in ipairs(exits[piece.index] or {}) do
            local along = distance(step.place, exit)
            if step.cost + along + exit.cost < best.cost then
                best = { cost = step.cost + along + exit.cost, last = { place = exit, before = step, road = step.road + along, length = step.length + along + exit.walk } }
            end
        end
    end
    local function go(step, node, length, onRoad)
        local cost = step.cost + length * (onRoad and 1 or Plan.OFF_ROAD)
        local guess = cost + distance(node, to)
        if done[node.index] or guess >= best.cost or cost >= (reached[node.index] or math.huge) then return end
        reached[node.index] = cost
        push(heap, { place = node, cost = cost, before = step, road = step.road + (onRoad and length or 0), length = step.length + length, guess = guess })
    end

    for _, entry in ipairs(doors(network, from, to, limit, buildings)) do
        local step = { place = entry, cost = entry.cost, road = 0, length = entry.walk }
        leave(step, entry.piece)
        for _, node in ipairs(entry.piece.nodes) do go(step, node, distance(entry, node), true) end
    end
    while #heap > 0 do
        local step = pop(heap)
        local node = step.place
        if step.guess >= best.cost then break end
        if not done[node.index] then
            done[node.index] = true
            leave(step, node.piece)
            for _, neighbour in ipairs(node.piece.nodes) do
                if neighbour ~= node then go(step, neighbour, distance(node, neighbour), true) end
            end
            for _, other in ipairs(node.joined) do go(step, other.node, other.length, other.onRoad) end
        end
    end
    if not best.last then return nil end

    local steps, points = {}, {}
    local step = best.last
    while step do
        steps[#steps + 1] = step.place
        step = step.before
    end
    for i = #steps, 1, -1 do points[#points + 1] = { X = steps[i].X, Y = steps[i].Y, Z = steps[i].Z } end
    local length = best.last.length
    if best.last.road < Plan.LEAST_ON_ROAD or best.last.road < length * Plan.LEAST_SHARE or length > direct * Plan.LONGER then return nil end
    return { points = points, length = length, onRoad = best.last.road, direct = direct }
end

-- How much of a way lies on a road, 0 to 1. Looks at every metre.
function Plan.share(network, points)
    local all, on = 0, 0
    for i = 2, #points do
        local length = distance(points[i - 1], points[i])
        local steps = math.max(1, math.ceil(length / 100))
        for step = 1, steps do
            all = all + length / steps
            if Plan.besideRoad(network, between(points[i - 1], points[i], (step - 0.5) / steps)) <= Plan.ON_ROAD then on = on + length / steps end
        end
    end
    return all > 0 and on / all or 0
end

return Plan
