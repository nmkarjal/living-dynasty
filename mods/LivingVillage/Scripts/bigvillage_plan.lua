-- The thinking behind bigvillage.lua: who is frozen and why, who may rest, how long frames take, and how high the building
-- limit has to be. No game access, so all of it can be tested.
local Plan = {}

local MOVED = 1.5 -- metres
local TOUCHING = 1.5 -- metres between two people who block each other
local SLOW_FRAME = 0.05 -- seconds
local TALKING = 22 -- blackboard Task of two villagers who meet to talk, seen in our logs
local MOVING = 3 -- Unreal's number for "on the way"
local ROOM_STEP = 5 -- buildings added on top of the room, so the limit doesn't change with every building

-- Work that is only done when the person is there, and builders, who belong to the builders module.
local HANDS_ON = { FarmShed = true, Barn = true, BuildersHut = true }

local function metres(a, b)
    local x, y, z = a.X - b.X, a.Y - b.Y, a.Z - b.Z
    return math.sqrt(x * x + y * y + z * z) / 100
end

---------------------------------------------------------------- who is frozen
-- What somebody is doing, from two blackboard values. Read off 1,602 lines of our own logs: with state 2, and with state 0
-- during a task, 205 of 211 villagers without an animation were on the move. With state 1 they stand and wait.
function Plan.mode(state, task)
    if state == 2 or (state == 0 and task == 2) then return "walk" end
    if state == 1 then return "wait" end
    return "busy"
end

-- Remembers where somebody is. Returns for how many seconds they have been in this mode without moving, and whether they moved.
-- A mode only counts as left after two looks, because a villager who tries again and again flickers between two modes.
-- After a gap of more than "longest" seconds it starts counting again.
function Plan.follow(person, place, now, mode, longest)
    local lost = not person.seen or now - person.seen > longest or now < person.seen
    local moved = not person.spot or metres(person.spot, place) > MOVED
    if lost or moved then person.spot, person.stillSince = place, now end
    if lost then person.mode, person.modeSince, person.other = mode, now, 0 end
    person.other = mode == person.mode and 0 or person.other + 1
    if person.other >= 2 then person.mode, person.modeSince, person.other = mode, now, 0 end
    person.seen = now
    return now - math.max(person.stillSince, person.modeSince), moved and not lost
end

-- The study's four suspects, from what was read about one frozen villager.
function Plan.suspect(facts)
    if not facts.brain then return "C", "switched off, their routine isn't running" end
    if not facts.mapHere then return "A", "no walking map under their feet" end
    if not facts.mapAhead then return "A", "no walking map in front of them" end
    if facts.nextTo and facts.nextTo <= TOUCHING and facts.nextToStands then return "D", "somebody else stands in the way" end
    if facts.moving ~= MOVING then return "B", "the map is there, but nothing moves them" end
    return "E", "the game says they walk, so something blocks them"
end

---------------------------------------------------------------- how smooth the game runs
function Plan.newFrames()
    return { frames = 0, seconds = 0, worst = 0, slow = 0 }
end

-- We only look five times a second. If fewer frames than usual fit into that time, one of them was long, and this is how long.
function Plan.addFrames(stats, frames, seconds)
    if frames <= 0 or seconds <= 0 or seconds > 5 then return end
    local each = seconds / frames
    local usual = stats.usual or each
    local longest = math.max(each, seconds - (frames - 1) * usual)
    stats.frames, stats.seconds = stats.frames + frames, stats.seconds + seconds
    stats.worst = math.max(stats.worst, longest)
    if longest > SLOW_FRAME and longest > usual * 2 then stats.slow = stats.slow + 1 end
    stats.usual = usual + (math.min(each, usual * 2) - usual) * 0.1
end

function Plan.frameText(stats)
    if stats.seconds == 0 then return "FPS not measured" end
    return string.format("%.0f FPS, longest frame about %.0f ms, %.0f slow frames", stats.frames / stats.seconds, stats.worst * 1000, stats.slow)
end

---------------------------------------------------------------- who may rest
-- Returns why somebody has to stay awake, or nil. Anything that could not be read counts as a reason.
function Plan.staysAwake(facts, restAt)
    if not facts.distance or facts.distance < restAt then return "near you" end
    if facts.special ~= false then return "not a normal villager" end
    if facts.family ~= false then return "your family" end
    if facts.quest ~= false then return "part of a quest" end
    if facts.leaving ~= false then return "leaving the village" end
    if facts.field ~= false or (facts.job and HANDS_ON[facts.job]) then return "works by hand" end
    if facts.task == TALKING then return "talking to a neighbour" end
    return nil
end

-- All resting people who should be woken up, the closest first. all = everybody, wherever you are.
function Plan.toWake(resting, you, wakeAt, all)
    local list = {}
    for _, rester in pairs(resting) do
        if not rester.ready then
            rester.distance = you and metres(rester.place, you) or 0
            if all or rester.reason or rester.distance < wakeAt then list[#list + 1] = rester end
        end
    end
    table.sort(list, function(a, b) return a.distance < b.distance end)
    return list
end

---------------------------------------------------------------- the building limit
function Plan.limit(base, multiplier)
    return math.floor(base * multiplier + 0.001)
end

-- The new multiplier that leaves room for a few more buildings, or nil when there is enough room already. Never lower than now.
function Plan.raise(count, base, multiplier, room)
    if not count or not base or not multiplier or base <= 0 or multiplier <= 0 then return nil end
    if Plan.limit(base, multiplier) - count >= room then return nil end
    return (count + room + ROOM_STEP + 0.5) / base
end

-- "Buildings: 41/140" -> 41, 140
function Plan.readBook(text)
    local count, limit = text:match("(%d+)%s*/%s*(%d+)")
    return tonumber(count), tonumber(limit)
end

---------------------------------------------------------------- is everything made that should be made
-- rates = { item = sum of the hourly rates seen }, looks = how often they were read, hours = working hours of a day.
function Plan.compareWork(rates, looks, hours, made)
    local names, parts, expected, got = {}, {}, 0, 0
    for item, sum in pairs(rates) do
        if sum / looks * hours >= 5 then names[#names + 1] = item end
    end
    table.sort(names)
    for _, item in ipairs(names) do
        local should = rates[item] / looks * hours
        local is = made[item] or 0
        parts[#parts + 1] = string.format("%s %.0f of %.0f", item, is, should)
        expected, got = expected + 1, got + math.min(2, is / should)
    end
    if expected == 0 then return nil end
    return string.format("%.0f%% on average: %s", got / expected * 100, table.concat(parts, ", "))
end

return Plan
