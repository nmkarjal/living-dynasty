-- Builders that really build: they fetch material from the storage, walk to the building and hammer until the next part stands.
-- Damaged buildings are repaired the same way, part by part (repairs.lua finds them).
--
-- The work runs on the village clock, the same whether you watch or not. Near you, the builder's body shows it. Far away only
-- the clock runs, which costs almost nothing, so big villages stay fast.
local Core = require("core")
local World = require("world")
local Demand = require("demand")
local Plan = require("buildplan")
local Sites = require("sites")
local Actors = require("actors")
local Repairs = require("repairs")

local Builders = { name = "Builders" }

local TICKS_PER_STEP = 5 -- one step a second
local STEPS_PER_SCAN = 10
local SCANS_FOR_PREVIEW = 4
local NEAR, FAR = 80, 100 -- metres: bodies are shown below the first and given back above the second
local PATIENCE = 0.2 -- hours a walk may take longer than planned before the builder is moved
local SKIPPED = 0.5 -- more hours than this in one step means you slept, nobody has to act that out
local LATE = 0.5 -- hours somebody may need to get from one wall to the next before they are moved
local LAST_BLOWS = 0.05 -- hours of hammering that are always left when somebody reaches their spot
local UNSEEN = 25 -- metres from you where nobody minds if a villager is put in the right place
local NEARLY_FULL = 0.95 -- from here on another storage of that kind is built first
local HOURS_BETWEEN_WARNINGS = 12
local MOST_BODIES = math.max(0, Core.number("builders_visible", 8))
local WORDS = { Log = { "log", "logs" }, Plank = { "plank", "planks" }, Rock = { "stone", "stones" }, Stick = { "stick", "sticks" },
    Straw = { "straw", "straw" }, LinenFabric = { "linen fabric", "linen fabric" } }

-- Belongs to the save: pause/<building> = you paused it, seen/<building> = you were told about it
local village = {}
-- Belongs to this session: body/<villager> = we are controlling them
local saved = Core.store("builders")

local crew, sites = {}, {}
local clock, lastTime, ticks, steps = 0, nil, 0, 0
local retryAt, warnedAt = 0, {}
local broken = false

---------------------------------------------------------------- small helpers
local function word(item, count)
    local names = WORDS[item] or { item, item }
    return string.format("%.0f %s", count, count == 1 and names[1] or names[2])
end

local function wishText(items)
    local parts = {}
    for item, count in pairs(items) do parts[#parts + 1] = word(item, count) end
    table.sort(parts)
    return table.concat(parts, ", ")
end

-- What is missing in storage to finish a building.
local function shortage(site)
    local lacks = {}
    for item, count in pairs((Plan.open(site.parts))) do
        local short = count - World.stock(item)
        if short > 0 then lacks[item] = short end
    end
    return lacks
end

local function weightOf(item)
    local info = World.item(item)
    return info and info.weight or 1
end

local function workingOn(site, part)
    for _, builder in pairs(crew) do
        if builder.site == site then
            for _, taken in ipairs(builder.load) do
                if taken.index == part.index then return true end
            end
        end
    end
    return false
end

-- What is in storage and not already meant for a part somebody is working on.
local function freeItems()
    local promised, cache = {}, {}
    for _, builder in pairs(crew) do
        for _, part in ipairs(builder.load) do
            if not part.done then
                for _, need in ipairs(part.needs) do promised[need.item] = (promised[need.item] or 0) + need.count end
            end
        end
    end
    return function(item)
        if not cache[item] then
            local blocked = item == "Log" and Demand.firewoodShort
            cache[item] = blocked and 0 or World.stock(item) - (promised[item] or 0)
        end
        return cache[item]
    end
end

---------------------------------------------------------------- bodies
local function giveBack(builder)
    if not builder.body then return end
    Actors.giveBack(builder.body)
    builder.body = nil
    saved["body/" .. builder.id] = nil
    Core.save("builders")
end

local function takeBody(builder)
    if not Actors.canTake(builder.npc) then return end
    builder.body = Actors.take(builder.npc, builder.name)
    if not builder.body then return end
    saved["body/" .. builder.id] = "1"
    Core.save("builders")
    if builder.phase == "carry" then Actors.pickUp(builder.body, builder.item) end

    -- They were somewhere else in the meantime. Move them if you can't see it, otherwise let them walk.
    local here, player = World.place(builder.npc), World.place((World.player()))
    if World.metres(here, player) > UNSEEN and World.metres(builder.goal, player) > UNSEEN and builder.phase ~= "fetch" then
        Actors.jump(builder.body, builder.goal)
    else
        local way = Plan.walkHours(World.metres(here, builder.goal))
        builder.planned = math.max(builder.planned, way)
        builder.left = math.max(builder.left, way)
    end
end

-- Both were remembered for up to ten seconds, so they could be gone by now.
local function metersTo(actor)
    return Core.isValid(actor) and World.metersToPlayer(actor) or math.huge
end

local function distanceToYou(builder)
    return math.min(metersTo(builder.npc), metersTo(builder.site.building))
end

local function showOrHide(builder, bodies)
    if builder.idle then giveBack(builder); return end
    if not builder.site then return end -- between two trips
    local distance = distanceToYou(builder)
    if builder.body and (distance > FAR or not Actors.isUsable(builder.body)) then
        giveBack(builder)
    elseif not builder.body and distance < NEAR and bodies < MOST_BODIES then
        takeBody(builder)
    end
end

---------------------------------------------------------------- one builder's work
local function letGo(builder)
    if builder.body then
        Actors.stopHammering(builder.body)
        Actors.putDown(builder.body)
    end
    builder.phase, builder.site, builder.load, builder.item = "free", nil, {}, nil
end

-- What the load looks like from outside: the kind of item that weighs most.
local function heaviest(items)
    local best, most = "Log", 0
    for item, count in pairs(items) do
        if count * weightOf(item) > most then best, most = item, count * weightOf(item) end
    end
    return best
end

local function startWalk(builder, phase, goal, metres)
    builder.phase, builder.goal = phase, goal
    builder.planned = Plan.walkHours(metres)
    builder.left = builder.planned
end

-- Another storage can't wait when that kind is full.
local STORAGE_OF = { ["Food Storage"] = "food", ["Resource Storage"] = "resource" }
local function isUrgent(site)
    if site.isRepair then return false end
    local storage = STORAGE_OF[site.title] and World.storage(STORAGE_OF[site.title])
    return storage ~= nil and storage.weight >= storage.limit * NEARLY_FULL
end

-- In which order this builder looks at the buildings. With several builders, one of them works on something that is not a house.
local function orderFor(builder)
    local open, at, builders, isOnOthers = {}, {}, 1, false
    for _, site in ipairs(sites) do
        if not village["pause/" .. site.id] and site.storage then open[#open + 1] = site end
    end
    local title = {}
    for _, site in ipairs(open) do title[site.id] = site.title end
    for _, other in pairs(crew) do
        if other ~= builder then
            builders = builders + 1
            local id = other.site and other.site.id or other.last -- between two loads they still belong to their building
            if title[id] then
                at[id] = (at[id] or 0) + 1
                isOnOthers = isOnOthers or not title[id]:find("^House")
            end
        end
    end
    return Plan.order(open, isUrgent, builders > 1 and not isOnOthers, function(site) return at[site.id] or 0 end, builders, builder.last)
end

-- Looks for the next load, at the most important building first. Returns false when there is nothing to do right now.
local function findWork(builder)
    if clock < retryAt then return false end
    local inStorage, missing, missingAt, kept = freeItems(), nil, nil, {}
    local function free(item) return kept[item] and 0 or inStorage(item) end
    for _, site in ipairs(orderFor(builder)) do
        site.brought = site.brought or {}
        local load, lacks, extra = Plan.load(site.parts, function(part) return workingOn(site, part) end, free, weightOf, site.brought)
        if #load > 0 then
            builder.site, builder.load, builder.extra, builder.late = site, load, extra, 0
            builder.last = site.id
            local items = Plan.open(load)
            builder.item = heaviest(items)
            -- Only the first trip starts somewhere else, so the way back from the building is a good guess.
            startWalk(builder, "fetch", site.storage, World.metres(site.place, site.storage))
            site.waiting = nil
            Core.log(string.format("JOB %s (level %d) takes %s to %s for %d parts", builder.name, builder.level, wishText(items), site.id, #load))
            return true
        end
        site.waiting = lacks
        -- What an urgent building waits for is not used up by the others in the meantime.
        if lacks and isUrgent(site) then kept[lacks.item] = true end
        if lacks and not missing then missing, missingAt = lacks, site end
    end
    retryAt = clock + 0.2
    if missing and clock - (warnedAt[missing.item] or -999) >= HOURS_BETWEEN_WARNINGS then
        warnedAt[missing.item] = clock
        if missing.item == "Log" and Demand.firewoodShort then
            Core.say("The builders wait, because the last logs are needed for firewood.")
        else
            local lacks = shortage(missingAt)
            if not next(lacks) then lacks = { [missing.item] = missing.count } end
            Core.say(string.format("The builders wait. Your %s still needs %s.", missingAt.title, wishText(lacks)))
        end
    end
    return false
end

-- One part is due. Returns false when the builder has to stop with this load.
local function finishPart(builder)
    local site, part = builder.site, builder.load[1]
    local result = part.isRepair and Repairs.finishPart(part, site.building) or Sites.finishPart(part)
    Core.log(string.format("PART %s of %s: %s by %s", part.index, site.id, result, builder.name))
    if result == "failed" then
        broken = true
        Core.say("I could not take material from the storage, so the builders stop here. The log says why (data/log.txt).")
        return false
    end
    if result == "missing" or result == "no repair" then retryAt = 0; return false end
    part.done = true
    table.remove(builder.load, 1)
    table.remove(builder.hammer, 1)
    site.built = true
    return #builder.load > 0
end

-- Walking: the body really has to arrive. Without a body only the planned time counts.
local function hasArrived(builder, hours)
    builder.left = builder.left - hours
    if not builder.body then return builder.left <= 0 end
    local there = Actors.walk(builder.body, builder.goal)
    if not there and (builder.body.blocked or builder.left < -(builder.planned + PATIENCE)) then
        Actors.jump(builder.body, builder.goal)
        there = true
    end
    if there then
        builder.late = builder.late + math.max(0, -builder.left)
        Core.log(string.format("ARRIVED %s (%s): planned %.2f h, took %.2f h", builder.name, builder.phase, builder.planned, builder.planned - builder.left))
    end
    return there
end

local function aim(builder)
    builder.goal, builder.target = Sites.spot(builder.site, builder.site.parts, builder.load[1])
end

-- Spends the given working hours. Returns what is left over after a phase ended, or 0.
local function work(builder, hours)
    if builder.phase == "free" then
        builder.idle = not findWork(builder)
        return builder.idle and 0 or hours
    end

    if builder.phase == "fetch" or builder.phase == "carry" then
        local before = builder.left
        if not hasArrived(builder, hours) then return 0 end
        local rest = builder.body and 0 or math.max(0, hours - math.max(before, 0))
        if builder.phase == "fetch" then
            aim(builder)
            startWalk(builder, "carry", builder.goal, World.metres(builder.site.storage, builder.goal))
            if builder.body then Actors.pickUp(builder.body, builder.item) end
        else
            builder.phase = "hammer"
            builder.hammer, builder.late = Plan.hammerHours(builder.load, builder.level, builder.late), 0
            local extra, brought = builder.extra, builder.site.brought
            if extra then brought[extra.index] = (brought[extra.index] or 0) + extra.kilos end
            if builder.body then Actors.putDown(builder.body) end
        end
        return rest
    end

    -- Hammering, part by part. Somebody else may still be busy with the frame below it.
    if not Plan.canHammer(builder.site.parts, builder.load[1]) then
        if builder.body then Actors.stopHammering(builder.body) end
        return 0
    end
    if builder.body then
        if not builder.body.hammering and not Actors.walk(builder.body, builder.goal) then
            -- The clock goes on while they walk over, but the last blows wait until they are there.
            builder.hammer[1] = math.max(math.min(builder.hammer[1], LAST_BLOWS), builder.hammer[1] - hours)
            builder.late = builder.late + hours
            if builder.late > LATE or builder.body.blocked then Actors.jump(builder.body, builder.goal); builder.late = 0 end
            return 0
        end
        builder.late = 0
        Actors.hammer(builder.body, builder.target)
    end
    local used = math.min(hours, builder.hammer[1])
    builder.hammer[1] = builder.hammer[1] - hours
    if builder.hammer[1] > 0 then return 0 end
    if builder.body then Actors.stopHammering(builder.body) end
    if finishPart(builder) then aim(builder) else letGo(builder) end
    return hours - used
end

---------------------------------------------------------------- reading the village
local function tell(site, items)
    if not next(crew) then
        Core.say(string.format("Your %s needs %s, and someone who works in a Builder's Hut.", site.title, wishText(items)))
    else
        Core.say(string.format(site.isRepair and "The builders repair your %s. It needs %s. F4 next to it pauses." or "The builders take care of your %s. It needs %s. F4 next to it pauses.",
            site.title, wishText(items)))
    end
end

local function scanSites()
    local old, found, wishes, isNew = {}, Sites.unfinished(), {}, false
    for _, site in ipairs(Repairs.sites()) do found[#found + 1] = site end
    for _, site in ipairs(sites) do old[site.id] = site end
    local storages = #found > 0 and Sites.storages() or {}
    sites = {}
    for _, site in ipairs(found) do
        local known = old[site.id]
        if not known or World.metres(known.place, site.place) > 0.3 then
            -- You may still be choosing the spot, so wait until it stays in place. Previews get extra time.
            site.waits, site.parts = site.isPreview and SCANS_FOR_PREVIEW or 1, {}
            known = site
            Core.log(string.format("SITE %s, preview=%s", site.id, tostring(site.isPreview)))
        elseif known.waits and known.waits > 1 and site.isPreview then
            known.waits = known.waits - 1
        else
            isNew = isNew or known.waits ~= nil
            known.waits = nil
            known.building, known.place = site.building, site.place
            known.parts, known.isBurnt = (site.isRepair and Repairs or Sites).parts(known.building), site.isBurnt
            known.isRepair = site.isRepair
            known.storage = Sites.closest(storages, known.place)
            local items, open = Plan.open(known.parts)
            known.open = open
            if open == 0 and not site.isRepair then Sites.checkFinished(known.building) end
            if not village["pause/" .. site.id] then
                for item, count in pairs(items) do wishes[item] = (wishes[item] or 0) + count end
            end
            if not village["seen/" .. site.id] then
                village["seen/" .. site.id] = 1
                Core.saveVillage("builders")
                tell(known, items)
            end
        end
        sites[#sites + 1] = known
        old[site.id] = nil
    end
    for id, site in pairs(old) do
        if site.built and Core.isValid(site.building) and Sites.isFinished(site.building) then
            Core.say("Your " .. site.title .. (site.isRepair and " is repaired!" or " is finished!"))
        end
        village["seen/" .. id], village["pause/" .. id] = nil, nil
        Core.saveVillage("builders")
    end
    Demand.set("builders", wishes, isNew)
    if isNew then retryAt = 0 end

    -- The same part objects must be used everywhere, and buildings can disappear.
    for _, builder in pairs(crew) do
        if builder.site then
            local still
            for _, site in ipairs(sites) do
                if site.id == builder.site.id then still = site end
            end
            local load = {}
            for _, mine in ipairs(builder.load) do
                for _, part in ipairs(still and still.parts or {}) do
                    if mine.index == part.index and not part.done then load[#load + 1] = part end
                end
            end
            if not still or village["pause/" .. builder.site.id] or #load ~= #builder.load then
                letGo(builder)
            else
                builder.load = load
            end
        end
    end
end

local function scanCrew()
    local now = {}
    for _, person in ipairs(World.builders()) do
        local builder = crew[person.id] or { id = person.id, phase = "free", load = {} }
        builder.npc, builder.name, builder.level = person.npc, person.name, person.level
        builder.start, builder.stop = person.start, person.stop
        if not builder.start or not builder.stop or builder.stop <= builder.start then builder.start, builder.stop = 8, 18 end
        now[person.id] = builder
        if saved["body/" .. person.id] and not builder.body then
            Actors.wakeUp(person.npc)
            saved["body/" .. person.id] = nil
            Core.save("builders")
        end
    end
    for id, builder in pairs(crew) do
        if not now[id] then giveBack(builder) end
    end
    crew = now
end

-- Hours since the last call. Nights and slept hours are included, working hours are cut out later.
local function passed()
    local now = World.time()
    if not now then return 0 end
    local hour = now.exact
    local last = lastTime
    lastTime = { hour = hour, day = now.day, season = now.season }
    if not last then
        clock = math.floor(clock / 24) * 24 + 24 + hour
        return 0
    end
    local days = now.season ~= last.season and 1 or now.day - last.day
    return math.max(0, math.min(hour - last.hour + 24 * days, 48))
end

---------------------------------------------------------------- called by main.lua
function Builders.worldLoaded()
    crew, sites, lastTime, retryAt, warnedAt, broken = {}, {}, nil, 0, {}, false
    Repairs.forget()
    village = Core.village("builders")
    steps = 0
    Demand.set("builders", {}, false)
end

function Builders.stop()
    for _, builder in pairs(crew) do giveBack(builder) end
end

local function step()
    -- Searching the game takes the longest, so the two searches never share a step.
    if steps % STEPS_PER_SCAN == 0 then scanCrew() end
    if steps % STEPS_PER_SCAN == 1 then scanSites() end
    if steps % STEPS_PER_SCAN > 1 and Repairs.isOn() then Repairs.look() end
    steps = steps + 1
    local hours = passed()
    local from = clock
    clock = clock + hours
    if hours == 0 or broken then
        if broken then Builders.stop() end
        return
    end

    local bodies = 0
    for _, builder in pairs(crew) do
        if builder.body then bodies = bodies + 1 end
    end
    for _, builder in pairs(crew) do
        local mine, rounds = Plan.workHours(from, clock, builder.start, builder.stop), 0
        local isFree = mine == 0 or hours > SKIPPED
        if isFree then giveBack(builder) end
        while mine > 0 and rounds < 200 and not broken and not (builder.body and Actors.isBusy(builder.body)) do
            mine = work(builder, mine)
            rounds = rounds + 1
        end
        if not isFree then
            local had = builder.body ~= nil
            showOrHide(builder, bodies)
            if builder.body and not had then bodies = bodies + 1 end
        end
    end
end

function Builders.tick()
    ticks = ticks + 1
    if ticks < TICKS_PER_STEP then return end
    ticks = 0
    step()
end

-- Pauses the unfinished building next to you, or goes on with it.
function Builders.togglePause()
    local best, bestDistance = nil, 60
    for _, site in ipairs(sites) do
        local distance = metersTo(site.building)
        if distance < bestDistance then best, bestDistance = site, distance end
    end
    if not best then Core.say("No unfinished or damaged building close enough."); return end
    local key = "pause/" .. best.id
    village[key] = not village[key] and 1 or nil
    Core.saveVillage("builders")
    steps, retryAt = 0, 0
    Core.say(village[key] and "The builders leave this " .. best.title .. " alone. F4 gives it back to them."
        or "The builders go on with this " .. best.title .. ".")
end

-- One line for the F8 report.
function Builders.summary()
    local people, busy = 0, 0
    for _, builder in pairs(crew) do
        people = people + 1
        if builder.site then busy = busy + 1 end
    end
    if #sites == 0 then return string.format("Nothing to build for %d builders.", people) end
    local parts = { string.format("%d of %d builders at work.", busy, people) }
    for index, site in ipairs(sites) do
        if index > 3 then break end
        local state = string.format(site.isRepair and "%s: %d parts to repair" or "%s: %d parts to go", site.title, site.open or 0)
        if village["pause/" .. site.id] then state = state .. ", paused"
        elseif site.waiting and next(shortage(site)) then state = state .. ", needs " .. wishText(shortage(site)) end
        parts[#parts + 1] = state .. "."
    end
    return table.concat(parts, " ")
end

return Builders
