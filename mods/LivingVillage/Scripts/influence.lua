-- The one place that changes how fast and how happy a single villager is. Modules only say what they want, for example
-- "half speed", and everything is multiplied here. So two modules never fight over the same value.
--
-- The game has one such value per villager and uses it for its own events. It is also saved with the villager. Therefore:
-- * whatever we find there that isn't ours is respected: we work on top of it and put it back at the end,
-- * our own values carry a mark, so we recognise them after loading a save, even if our data got lost.
local Core = require("core")
local People = require("people")
local N = require("names")

local Influence = {}

local FIELD = { speed = N.ST_Event_CharacterMultipliers.WorkingSpeed, mood = N.ST_Event_CharacterMultipliers.Mood }
local NORMAL = { speed = 1, mood = 0 } -- what the game has when nothing special is going on (450 villagers in three saves)
local MARK = 0.00037
local SLOWEST = 0.02
local CLOSE = 0.01 -- smaller differences are not worth writing. Moods move all the time
local MAX_FAILED = 10

local wishes, driver = {}, nil
local last, failed = {}, 0 -- what we wrote, by field and villager

---------------------------------------------------------------- the mark: every value of ours ends in 37 at the fifth decimal
local function mark(value)
    return math.floor(value * 1000 + 0.5) / 1000 + MARK
end

local function isOurs(value)
    return math.abs((value * 1000) % 1 - MARK * 1000) < 0.02
end

---------------------------------------------------------------- one value of one villager
-- The value without us. saved only holds what isn't normal, so it stays small.
local function without(what, person, now, saved)
    local key = what .. "/" .. person.id
    local before, base = last[key], saved[key] or NORMAL[what]
    if isOurs(now) then
        -- Somebody may have added something to our value.
        if before and math.abs(now - before) > 0.0005 then base = base + now - before end
        last[key] = now
    elseif before and before ~= 0 and math.abs(now / before * 100 % 1 - 0.5) > 0.495 and math.abs(now * 1000 % 1 - 0.5) < 0.48 then
        base = base * now / before -- or multiplied it, for example by 0.8
    else
        base = now
    end
    if math.abs(base - (saved[key] or NORMAL[what])) > 0.0005 then
        Core.log(string.format("INFLUENCE %s: the game itself set %s to %.3f, I respect that", person.name, what, base))
    end
    saved[key] = math.abs(base - NORMAL[what]) > 0.0005 and base or nil
    return base
end

local function write(what, person, value, isMine)
    person.stats.EventMultipliers[FIELD[what]] = value
    last[what .. "/" .. person.id] = isMine and value or nil
    if math.abs(person.stats.EventMultipliers[FIELD[what]] - value) < 0.001 then return end
    failed = failed + 1
    if failed == 1 or failed == MAX_FAILED then Core.log("ERROR the value of " .. person.name .. " did not change, try " .. failed) end
end

local function total(person)
    local speed, mood = 1, 0
    for who, wish in pairs(wishes) do
        local ok, problem = pcall(function()
            local factor, extra = wish.speed and wish.speed(person) or 1, wish.mood and wish.mood(person) or 0
            speed, mood = speed * factor, mood + extra
        end)
        if not ok then
            -- One broken module must not stop the others.
            wishes[who] = nil
            Core.log("ERROR " .. who .. " can't influence people any more: " .. tostring(problem))
        end
    end
    return speed, mood
end

-- Output is level x (speed + 0.2 x mood / 100), proven in the game. So half the output is not exactly half the speed.
function Influence.speedFor(factor, base, mood)
    local bonus = 0.2 * mood / 100
    return math.max(SLOWEST, factor * (base + bonus) - bonus)
end

-- wantedFor(base) gives our value, or nil when nobody wants anything.
local function set(what, person, wantedFor)
    local now = person.stats.EventMultipliers[FIELD[what]]
    local base = without(what, person, now, Core.village("influence"))
    local wanted = wantedFor(base)
    if wanted then
        wanted = mark(wanted)
        if not isOurs(now) or math.abs(wanted - now) > CLOSE then write(what, person, wanted, true) end
    elseif math.abs(now - base) > 0.00001 then
        write(what, person, base)
    end
end

local function apply(person)
    if failed >= MAX_FAILED then return end
    local factor, mood = total(person)
    set("speed", person, function(base)
        return math.abs(factor - 1) > 0.001 and Influence.speedFor(factor, base, person.mood) or nil
    end)
    set("mood", person, function(base) return mood ~= 0 and base + mood or nil end)
end

---------------------------------------------------------------- called by the modules
-- In worldLoaded. wish = { speed = function(person) return 0.5 end, mood = function(person) return 5 end }, both optional.
function Influence.join(who, wish)
    if not next(wishes) or wishes[who] then -- the first one after a village was loaded
        People.forget()
        last, failed = {}, 0
    end
    wishes[who] = wish
    driver = driver or who
end

-- Takes back what this module wanted, for everybody at once.
function Influence.leave(who)
    if not wishes[who] then return end
    wishes[who] = nil
    if driver == who then driver = next(wishes) end
    for _, person in pairs(People.all()) do
        if Core.isValid(person.npc) then Core.try(function() apply(person) end, "give back") end
    end
end

-- Every module calls this in its tick. Only the first one does the work, so nothing happens twice.
function Influence.tick(who)
    if not wishes[driver] then driver = who end
    if who == driver then People.step(apply) end
end

return Influence
