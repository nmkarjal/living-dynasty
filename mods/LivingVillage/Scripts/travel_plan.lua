-- People on the road, the sums: how long a way takes, where to walk in from, and where to stand at a market stall. No game access here.
-- All places are in centimetres, angles in degrees, like in the game.
local Plan = {}

local DETOUR, WALK, SECONDS_PER_HOUR = 1.25, 1.5, 125 -- no straight roads, metres per second, real seconds in an hour of the game
local SETS_OFF, LATEST_ARRIVAL, NEXT_MORNING, OPENS = 7, 14, 9, 8
local STAYS, GOES_HOME = 5, 18

function Plan.hours(metres)
    return metres * DETOUR / WALK / SECONDS_PER_HOUR
end

-- When somebody who sets off this morning is here, in hours from midnight. After 24 = they slept on the way and come tomorrow.
function Plan.arrival(metres)
    local hour = math.max(OPENS, SETS_OFF + Plan.hours(metres))
    return hour > LATEST_ARRIVAL and 24 + NEXT_MORNING or hour
end

function Plan.leaves(arrival)
    return math.min(arrival + STAYS, (arrival >= 24 and 24 or 0) + GOES_HOME)
end

---------------------------------------------------------------- angles
function Plan.yaw(from, to)
    return math.deg(math.atan(to.Y - from.Y, to.X - from.X))
end

-- From one direction to another the short way, -180 to 180.
function Plan.turn(from, to)
    return (to - from + 180) % 360 - 180
end

function Plan.ahead(place, yaw, distance)
    local angle = yaw * 0.017453292519943
    return { X = place.X + math.cos(angle) * distance, Y = place.Y + math.sin(angle) * distance, Z = place.Z }
end

---------------------------------------------------------------- walking in
-- Places to walk in from: around the goal, first in the direction of their home.
function Plan.startSpots(goal, home, metres)
    local base, list = Plan.yaw(goal, home), {}
    for _, turn in ipairs({ 0, 23, -23, 46, -46, 75, -75 }) do list[#list + 1] = Plan.ahead(goal, base + turn, metres * 100) end
    return list
end

-- Heights of the ground around a spot: flat enough to stand on, and not a roof or the bottom of a river? Returns the height or nil.
function Plan.standingHeight(heights, goalHeight, mostStep, mostSlope)
    if #heights < 5 then return nil end
    local low, high = heights[1], heights[1]
    for _, z in ipairs(heights) do low, high = math.min(low, z), math.max(high, z) end
    if high - low > mostSlope or math.abs(heights[1] - goalHeight) > mostStep then return nil end
    return heights[1]
end

---------------------------------------------------------------- at the stall
local HOLDER, SLOT = 2, 1 -- how much each clue counts

-- The side of the stall where the customers stand. facts = { middle, yaw (of the stall's box), holder = direction the stallholder looks in, or nil,
-- slots = directions of the stallholder's places, door = the point where the game puts people, or nil }
-- Returns the direction, always straight out of one side, and which clue decided. nil without any clue.
function Plan.front(facts)
    local votes, best = {}, nil
    local function vote(yaw, weight, clue)
        local side = math.floor(Plan.turn(facts.yaw, yaw) / 90 + 0.5) % 4
        votes[side] = votes[side] or { weight = 0, side = side, clue = clue }
        votes[side].weight = votes[side].weight + weight
        if not best or votes[side].weight > best.weight then best = votes[side] end
    end
    if facts.holder then vote(facts.holder, HOLDER, "the stallholder") end
    for _, yaw in ipairs(facts.slots) do vote(yaw, SLOT, "the places behind the counter") end
    if not best and facts.door then vote(Plan.yaw(facts.middle, facts.door), 1, "the way in") end
    if not best then return nil, "nothing" end
    return Plan.turn(0, facts.yaw + best.side * 90), best.clue, best.side
end

-- stall = { middle, front (direction), depth, width } with half the size towards the front and to the side.
local BESIDE, ALIGNED, BEFORE = 80, 10, 110 -- cm

-- Where a merchant from elsewhere would stand, best first: beside the counter in line with it, looking the way the stallholder looks, with
-- the goods on the side away from the counter. Only then in front of a corner.
function Plan.merchantSpots(stall)
    local list = {}
    for _, spot in ipairs({ { 1, BESIDE, -ALIGNED }, { -1, BESIDE, -ALIGNED }, { 1, BESIDE, BEFORE }, { -1, BESIDE, BEFORE } }) do
        local side = stall.front + 90 * spot[1]
        local place = Plan.ahead(Plan.ahead(stall.middle, stall.front, stall.depth + spot[3]), side, stall.width + spot[2])
        list[#list + 1] = { X = place.X, Y = place.Y, Z = place.Z, yaw = stall.front, outside = side }
    end
    return list
end

-- Where customers stand: before the counter, looking at the goods, with room between them. The last ones wait a step behind.
local COUNTER, APART, BEHIND = 120, 115, 130 -- cm
function Plan.customerSpots(stall)
    local list = {}
    for _, spot in ipairs({ { 0, 0 }, { 1, 0.1 }, { -1, 0.1 }, { 0.5, 1 }, { -0.5, 1 } }) do
        local place = Plan.ahead(Plan.ahead(stall.middle, stall.front, stall.depth + COUNTER + BEHIND * spot[2]), stall.front + 90, APART * spot[1])
        list[#list + 1] = { X = place.X, Y = place.Y, Z = place.Z, yaw = Plan.turn(0, stall.front + 180) }
    end
    return list
end

return Plan
