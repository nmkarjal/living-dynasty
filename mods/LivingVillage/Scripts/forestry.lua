-- The forest lives: woodcutters walk to real trees and fell them, trees grow back, and young ones are planted in between.
--
-- The logs still come from the game's own production. Every log that was made yesterday is owed to the forest today, and a felled
-- tree pays for some of them. So this changes how the forest looks, never how many logs you get, whether you watch or not.
-- Near you the trees fall in front of a woodcutter. The others go when you are far away, a few at a time.
local Core = require("core")
local World = require("world")
local Actors = require("actors")
local Clock = require("buildplan")
local Plan = require("forestry_plan")
local Game = require("forestry_game")

local Forestry = { name = "Forestry" }

local VISIBLE = math.max(0, Core.number("forestry_visible", 2))
local PER_DAY = math.max(1, Core.number("forestry_trees_per_day", 8)) -- trees per woodcutter
local REGROW = math.max(1, Core.number("forestry_regrow_days", 21))
local MISSING = math.max(1, math.min(100, Core.number("forestry_most_missing", 25))) / 100 -- of the trees around any spot
local MOST_PLANTED = math.max(0, Core.number("forestry_planted_max", 60)) -- every planted tree is an extra object for the game
local ONE_IN = 3 -- one young tree for every third felled one
local MOST_YOUNG = 6 -- young trees that can wait to be planted

local TICKS_PER_STEP = 5 -- one step a second
local TICKS_PER_SEARCH = 50 -- 10 seconds
local TREES_PER_TICK = 40
local CLOSE, WIDE, ENOUGH = 120, 180, 120 -- metres around a woodshed; the second only when the first has too few trees
local NEAR, FAR = 80, 110 -- metres: people near you go to the trees, and go back to their own life when you are this far away
local UNSEEN, UNSEEN_GROWTH = 90, 50 -- metres from you for felling and for growing without anybody in front of it
local DAY_START, DAY_END = 8, 18
local SKIPPED = 0.5 -- more hours than this in one step means you slept
local BREAK, LAST_START = 0.3, 0.5 -- hours at the woodshed between two trees, hours before the evening when nobody starts any more
local CHOP, VANILLA_CHOP, WAIT_SAFE, FALL, CUT_UP, DIG, STEP_UP, LONGEST_WALK = 15, 12, 40, 4, 8, 8, 5, 90 -- seconds
local STANDSTILL = 1.5 -- hours without any progress on the next log while we borrow people
local MOST_FAILURES = 3
local CUTS_PER_STEP = 5
local SEARCHES = { "forest", "sheds", "buildings", "fields", "roads", "planted", "trunks" }

-- body/<villager> = we are controlling them. Belongs to this start of the game, not to a save.
local saved = Core.store("forestry")
-- Belongs to the save: clock (days so far), day, season, made (logs yesterday), owed (logs), today (trees felled), young (waiting),
-- cut/<kind>/<index> = "day,x,y,z,1 = there was room right after felling", gone/<kind>/<index> = "x,y" (somebody built there), young/<x>/<y> = day or "grown", trunk/<x>/<y> = kind
local data

local sheds, zones, zonesOf, forests, survey = {}, {}, {}, {}, nil
local crew, chopping, rests, lying, cuts, young, still = {}, {}, {}, {}, {}, {}, {}
local plantedList = {}
local ticks, steps, searches, clock, lastTime = 0, 0, 0, 0, nil
local cutAt, youngAt, shedAt, failures = 1, 1, 1, 0
local hasForest, isStopped, noTrips, noGrowth = false, false, false, false
local random = { seed = 1 }

---------------------------------------------------------------- small helpers
local function save()
    Core.saveVillage("forestry")
end

local function cutters()
    local count = 0
    for _, shed in ipairs(sheds) do count = count + #shed.people end
    return count
end

local function mayFellMore()
    return not isStopped and data.owed >= 1 and data.today < PER_DAY * cutters()
end

local function isReady()
    return hasForest and zonesOf.buildings and zonesOf.fields and zonesOf.roads and #sheds > 0
end

local function seasons(time)
    return Plan.seasonsFor(REGROW, time.day, Game.daysPerSeason())
end

local function whole(place)
    return math.floor(place.X), math.floor(place.Y)
end

---------------------------------------------------------------- what is left of a felled tree
local function forgetTrunk(item)
    data[item.key] = nil
    Core.try(function() Game.removeTrunk(item.trunk) end, "trunk")
    save()
end

local function clearTrunks(seconds)
    for position = #lying, 1, -1 do
        local item = lying[position]
        item.left = item.left - seconds
        if item.left <= 0 then
            table.remove(lying, position)
            forgetTrunk(item)
        end
    end
end

local function remember(cut)
    data[string.format("cut/%d/%d", cut.kind, cut.index)] = string.format("%d,%d,%d,%d,%d", cut.day, cut.place.X, cut.place.Y, cut.place.Z, cut.hadRoom and 1 or 0)
end

-- The logs of a tree are paid, and now and then a young one is due.
local function pay(tree, how)
    local worth = Plan.worth(tree.species, data.made, cutters(), PER_DAY)
    local x, y = whole(tree.place)
    tree.felled = true
    data.owed, data.today = data.owed - worth, data.today + 1
    data.young = math.min(MOST_YOUNG, data.young + 1 / ONE_IN)
    local cut = { kind = tree.kind, index = tree.index, day = data.clock, place = { X = x, Y = y, Z = math.floor(tree.place.Z) }, showStumpUntil = steps + FALL + CUT_UP + 1 }
    cut.hadRoom = Game.isBlocked(tree.kind, cut.place) == false
    remember(cut)
    cuts[#cuts + 1] = cut
    save()
    Core.log(string.format("FELLED %s %s #%d at %d %d, stands for %.1f logs, %.1f still owed, %d today", how, tree.species, tree.index, x, y,
        worth, data.owed, data.today))
end

local function failed(tree, how)
    tree.skip = true
    failures = failures + 1
    Core.log(string.format("ERROR %s %s #%d did not fall (%d)", how, tree.species, tree.index, failures))
    if failures < MOST_FAILURES then return end
    isStopped = true
    Core.say("The trees do not want to fall, so your woodcutters work like before. The log says why (data/log.txt).")
end

local function fellBy(npc, tree, how)
    local time = World.time()
    if not time or not Core.try(function() return Game.fell(tree, npc, seasons(time)) end, "fell") then
        failed(tree, how)
        return false
    end
    pay(tree, how)
    local trunk = Core.try(function() return Game.findTrunk(tree, 6) end, "find trunk")
    if not trunk then Core.log("no trunk found"); return true end
    Game.calm(trunk)
    local item = { trunk = trunk, key = string.format("trunk/%d/%d", whole(tree.place)), left = FALL + CUT_UP }
    data[item.key] = tree.kind
    lying[#lying + 1] = item
    save()
    return true
end

---------------------------------------------------------------- looking at the forest around one woodshed, a few trees per tick
local function startSurvey(shed, radius)
    survey = { shed = shed, radius = radius or CLOSE, kind = 1, trees = {} }
end

local function finishSurvey()
    local shed, trees = survey.shed, survey.trees
    if #trees < ENOUGH and survey.radius < WIDE then startSurvey(shed, WIDE); return end
    Plan.sort(trees, shed.place)
    local map = Plan.newMap(trees)
    for _, cut in ipairs(cuts) do Plan.add(map, { place = cut.place, felled = true }) end
    for _, planted in ipairs(plantedList) do Plan.add(map, { place = planted.place, planted = true }) end
    forests[shed.id] = { trees = trees, map = map, day = data.clock, radius = survey.radius }
    Core.log(string.format("FOREST around %s: %d trees within %d m", shed.id, #trees, survey.radius))
    survey = nil
end

local function surveyStep()
    if not survey.indexes then
        if survey.kind > #Plan.KINDS then finishSurvey(); return end
        survey.indexes, survey.position = Game.indexes(survey.kind, survey.shed.place, survey.radius), 1
        return
    end
    for _ = 1, TREES_PER_TICK do
        local index = survey.indexes[survey.position]
        if not index then
            survey.kind, survey.indexes = survey.kind + 1, nil
            return
        end
        survey.position = survey.position + 1
        local place = Game.treeAt(survey.kind, index)
        if place then
            survey.trees[#survey.trees + 1] = { kind = survey.kind, index = index, place = place, species = Plan.KINDS[survey.kind].species }
        end
    end
end

-- The forest of a woodshed as it was this morning, or nil while it is still being looked at.
local function forestOf(shed)
    local forest = forests[shed.id]
    if forest and forest.day == data.clock then return forest end
    if not survey then startSurvey(shed) end
    return nil
end

-- The last question goes to the game: quest places and other villages are off limits.
local function pickTree(forest, accept)
    -- The forest has given what it can. Nothing changes until trees grow back, so don't look through all of it again.
    if not accept and forest.isFull then return nil end
    for _ = 1, 3 do
        local tree = Plan.pickTree(forest.trees, forest.map, zones, MISSING, accept)
        if not tree then
            if not accept then forest.isFull = true end
            return nil
        end
        if not Game.treeAt(tree.kind, tree.index) then
            tree.felled = true -- you were faster
        elseif Game.isRestricted(tree.kind, tree.place) then
            tree.skip = true
        else
            return tree
        end
    end
    return nil
end

---------------------------------------------------------------- one borrowed woodcutter
local function finish(job, why)
    Core.log(string.format("TRIP %s %s: %s", job.name, job.kind, why))
    Actors.giveBack(job.body)
    saved["body/" .. job.id] = nil
    Core.save("forestry")
    crew[job.id] = nil
    rests[job.id] = clock + BREAK
end

local function giveAllBack(why)
    for _, job in pairs(crew) do finish(job, why) end
end

local function go(job, phase)
    job.phase, job.seconds = phase, 0
end

local function chop(job)
    Game.work(job.body, "axe", job.place)
    if job.seconds < CHOP then return end
    if not Game.treeAt(job.tree.kind, job.tree.index) then
        job.tree.felled = true
        finish(job, "the tree was already gone")
    elseif not Plan.isSafe(job.tree.place, World.place(job.body.npc), World.place((World.player()))) then
        if job.seconds > CHOP + WAIT_SAFE then finish(job, "you stood where the tree would fall") end
    elseif fellBy(job.body.npc, job.tree, "in front of you") then
        go(job, "fall")
    else
        finish(job, "the tree did not fall")
    end
end

local function plant(job)
    Game.work(job.body, "shovel", job.place)
    if job.seconds < DIG then return end
    local time = World.time()
    if not time then return end
    job.place.Z = Game.ground(job.body.npc, job.place)
    if Core.try(function() return Game.plant(job.spot, seasons(time)) end, "plant") then
        local x, y = whole(job.place)
        data[string.format("young/%d/%d", x, y)] = data.clock
        young[#young + 1] = { place = { X = x, Y = y }, day = data.clock }
        Plan.add(job.forest.map, { place = job.place, planted = true })
        Core.log(string.format("PLANTED %s at %d %d, %d planted trees", job.spot.seedling, x, y, #young))
    else
        Core.log("ERROR " .. job.spot.seedling .. " could not be planted")
    end
    data.young = math.max(0, data.young - 1)
    save()
    go(job, "look")
end

local PHASES = {
    walk = function(job)
        if Actors.walk(job.body, job.place) then
            go(job, "step")
        elseif job.body.blocked or job.seconds > LONGEST_WALK then
            if job.tree then job.tree.skip = true else data.young = math.max(0, data.young - 1) end
            finish(job, "no way to get there")
        end
    end,
    step = function(job)
        if Game.stepUp(job.body, job.place) or job.seconds >= STEP_UP then go(job, "work") end
    end,
    work = function(job)
        if job.tree then chop(job) else plant(job) end
    end,
    fall = function(job)
        Actors.stopHammering(job.body)
        if job.seconds >= FALL then go(job, "cut") end
    end,
    cut = function(job)
        Game.work(job.body, "axe", job.place)
        if job.seconds < CUT_UP then return end
        Actors.stopHammering(job.body)
        Actors.pickUp(job.body, "Log")
        go(job, "home")
    end,
    home = function(job)
        if Actors.walk(job.body, job.shed.place) or job.body.blocked or job.seconds > LONGEST_WALK then finish(job, "done") end
    end,
    look = function(job)
        Actors.stopHammering(job.body)
        if job.seconds >= FALL then finish(job, "done") end
    end,
}

local function advance(job)
    if not Actors.isUsable(job.body) then finish(job, "gone"); return end
    if World.metersToPlayer(job.body.npc) > FAR then finish(job, "you left"); return end
    if Actors.isBusy(job.body) then return end
    job.seconds = job.seconds + 1
    PHASES[job.phase](job)
end

local function send(person, shed, job)
    local body = Actors.take(person.npc, person.name)
    if not body then return end
    job.body, job.id, job.name, job.shed, job.phase, job.seconds = body, person.id, person.name, shed, "walk", 0
    crew[person.id] = job
    saved["body/" .. person.id] = "1"
    Core.save("forestry")
    Core.log(string.format("TRIP %s goes to %s, %.0f m away", person.name, job.tree and "fell a " .. job.tree.species or "plant a " .. job.spot.seedling,
        Plan.distance(World.place(person.npc), job.place)))
end

-- Work for somebody who is free: a tree if logs are owed, otherwise a young tree.
local function findJob(forest, shed)
    if mayFellMore() then
        local tree = pickTree(forest)
        if tree then return { kind = "fell", tree = tree, place = tree.place, forest = forest } end
    elseif data.young >= 1 and #young < MOST_PLANTED then
        local spot = Plan.plantSpot(forest.trees, forest.map, zones, shed.place, forest.radius, random)
        if spot and not Game.isOnOldRoad(spot.place) then return { kind = "plant", spot = spot, place = spot.place, forest = forest } end
    end
    return nil
end

local function isFree(person, time)
    return not crew[person.id] and not chopping[person.id] and clock >= (rests[person.id] or 0)
        and time.exact >= person.start and time.exact < person.stop - LAST_START
        and Core.isValid(person.npc) and World.metersToPlayer(person.npc) < NEAR and Actors.canTake(person.npc)
end

-- At most one new trip per call.
local function startTrip(time)
    local busy = 0
    for _ in pairs(crew) do busy = busy + 1 end
    if noTrips or busy >= VISIBLE then return end
    for _, shed in ipairs(sheds) do
        for _, person in ipairs(shed.people) do
            if isFree(person, time) then
                local forest = forestOf(shed)
                local job = forest and findJob(forest, shed)
                if job then send(person, shed, job) end
                return
            end
        end
    end
end

---------------------------------------------------------------- finishing what the game's own woodcutters start
local function finishVanilla(person, shed, target, place)
    local forest = forestOf(shed)
    if not forest or not mayFellMore() then return end
    local tree
    for _, known in ipairs(forest.trees) do
        if known.kind == target.kind and known.index == target.index then tree = known end
    end
    if tree and Plan.mayFell(tree, forest.map, zones, MISSING) and not Game.isRestricted(tree.kind, place)
        and Plan.isSafe(place, World.place(person.npc), World.place((World.player()))) then
        fellBy(person.npc, tree, "by the game's own woodcutter")
    else
        Core.log("this tree stays")
    end
end

local function watchVanilla()
    for _, shed in ipairs(sheds) do
        for _, person in ipairs(shed.people) do
            local target = not crew[person.id] and Core.isValid(person.npc) and World.metersToPlayer(person.npc) < NEAR and Game.vanillaTree(person.npc)
            local place = target and Game.treeAt(target.kind, target.index)
            if place and Plan.distance(World.place(person.npc), place) < 4 then
                local key, watched = target.kind .. "/" .. target.index, chopping[person.id]
                if not watched or watched.key ~= key then
                    watched = { key = key, seconds = 0 }
                    chopping[person.id] = watched
                    Core.log(string.format("VANILLA %s chops %s #%s", person.name, Plan.KINDS[target.kind].tree, tostring(target.index)))
                end
                watched.seconds = watched.seconds + 1
                if watched.seconds == VANILLA_CHOP then finishVanilla(person, shed, target, place) end
            else
                chopping[person.id] = nil
            end
        end
    end
end

---------------------------------------------------------------- out of sight
local function fellUnseen(you, time)
    if not mayFellMore() then return end
    shedAt = shedAt % #sheds + 1
    local shed = sheds[shedAt]
    -- While you are near, the woodcutters do it in front of you. Only what they can't manage goes this way.
    if not noTrips and VISIBLE > 0 and Plan.distance(you, shed.place) < NEAR and data.owed < data.made / 2 then return end
    local forest = forestOf(shed)
    local tree = forest and pickTree(forest, function(other) return Plan.distance(other.place, you) > UNSEEN end)
    if not tree then return end
    if Core.try(function() return Game.fellQuietly(tree, shed.people[1].npc, seasons(time)) end, "fell unseen") then
        pay(tree, "unseen")
    else
        failed(tree, "unseen")
    end
end

-- Somebody built a house, a field or a road where the tree stood. Then it is gone for good.
local function isBuiltOver(place)
    return Game.buildingAt(place) or not Plan.isFree(place, zones, "back") and "field or road" or nil
end

local function giveUp(cut, what)
    Core.log(string.format("GONE for good: %s #%d at %d %d, there is a %s now", Plan.KINDS[cut.kind].tree, cut.index, cut.place.X, cut.place.Y, what))
    Game.removeForever(cut.kind, cut.index)
    data[string.format("gone/%d/%d", cut.kind, cut.index)] = string.format("%d,%d", cut.place.X, cut.place.Y)
end

-- Returns true when a felled tree needs no more attention.
local function isDone(cut, you)
    local what = isBuiltOver(cut.place)
    if what then giveUp(cut, what); return true end
    if Game.treeAt(cut.kind, cut.index) then return true end
    if steps >= (cut.showStumpUntil or 0) then Game.hideStump(cut.kind, cut.index) end
    if data.clock - cut.day < REGROW or (cut.waitUntil or 0) > data.clock then return false end
    -- Something else is in the way, a cart or somebody standing there. The answer only counts when there was room right after felling.
    if cut.hadRoom and cut.place.Z and Game.isBlocked(cut.kind, cut.place) then
        Core.log(string.format("no room for %s #%d today, next try tomorrow", Plan.KINDS[cut.kind].tree, cut.index))
        cut.waitUntil = data.clock + 1
        return false
    end
    if noGrowth or Plan.distance(cut.place, you) < UNSEEN_GROWTH then return false end
    if Core.try(function() return Game.growBack(cut.kind, cut.index) end, "grow back") then return true end
    noGrowth = true
    Core.log("ERROR trees don't come back early, the game's own countdown does it")
    return false
end

local function growBack(you)
    for _ = 1, math.min(CUTS_PER_STEP, #cuts) do
        if cutAt > #cuts then cutAt = 1 end
        local cut = cuts[cutAt]
        if isDone(cut, you) then
            data[string.format("cut/%d/%d", cut.kind, cut.index)] = nil
            table.remove(cuts, cutAt)
            save()
        else
            cutAt = cutAt + 1
        end
    end
end

-- Once a day: did the game bring back a tree that somebody has built over? One per step.
local goneList, goneDay = {}, nil
local function keepGone()
    if goneDay ~= data.clock then
        goneDay, goneList = data.clock, {}
        for key, value in pairs(data) do
            local kind, index = key:match("^gone/(%d+)/(%d+)$")
            if kind then goneList[#goneList + 1] = { key = key, kind = tonumber(kind), index = tonumber(index), place = value } end
        end
    end
    local gone = table.remove(goneList)
    if not gone or not Game.treeAt(gone.kind, gone.index) then return end
    local x, y = gone.place:match("^([^,]+),([^,]+)$")
    if isBuiltOver({ X = tonumber(x), Y = tonumber(y) }) then
        local isGone = Game.removeForever(gone.kind, gone.index)
        Core.log((isGone and "a tree came back inside a building and was removed again: " or "ERROR a tree stands inside a building and I can't remove it: ") .. gone.key)
    else
        data[gone.key] = nil -- the building is gone, so the tree may stay
    end
end

local function actorAt(place)
    for _, planted in ipairs(plantedList) do
        if Plan.distance(planted.place, place) < 1 then return planted.actor end
    end
    return nil
end

local function growYoung(you)
    if #young == 0 then return end
    youngAt = youngAt % #young + 1
    local tree = young[youngAt]
    if tree.grown or data.clock - tree.day < REGROW or Plan.distance(tree.place, you) < UNSEEN_GROWTH then return end
    local actor = actorAt(tree.place)
    if not actor then return end -- the next search decides whether it still exists
    local done = Core.try(function() return Game.grow(actor) end, "grow young tree")
    Core.log(string.format("YOUNG tree at %d %d is grown (by %s)", tree.place.X, tree.place.Y, done and "us" or "the game"))
    tree.grown = true
    data[string.format("young/%d/%d", tree.place.X, tree.place.Y)] = "grown"
    save()
end

---------------------------------------------------------------- one search every 10 seconds
local function setZones(kind, list)
    zonesOf[kind] = list
    zones = {}
    for _, some in pairs(zonesOf) do
        for _, zone in ipairs(some) do zones[#zones + 1] = zone end
    end
end

local SEARCH = {
    forest = function()
        if not hasForest then hasForest = Game.findForest() end
    end,
    sheds = function()
        local time = World.time()
        sheds = time and Game.sheds(time.season) or {}
        for _, shed in ipairs(sheds) do
            for _, person in ipairs(shed.people) do
                if saved["body/" .. person.id] and not crew[person.id] then
                    Actors.wakeUp(person.npc) -- the mod was reloaded while they were away
                    saved["body/" .. person.id] = nil
                    Core.save("forestry")
                end
            end
        end
    end,
    buildings = function() setZones("buildings", Game.buildingZones()) end,
    fields = function() setZones("fields", Game.fieldZones()) end,
    roads = function() setZones("roads", Game.roadZones()) end,
    planted = function()
        plantedList = Game.plantedTrees()
        for position = #young, 1, -1 do
            local tree = young[position]
            if not actorAt(tree.place) then
                data[string.format("young/%d/%d", tree.place.X, tree.place.Y)] = nil
                table.remove(young, position)
                Core.log("a planted tree is gone")
            end
        end
    end,
    -- Trunks from before a save was loaded, when nobody was left to clear them away.
    trunks = function()
        local known = {}
        for _, item in ipairs(lying) do known[item.key] = true end
        for key, kind in pairs(data) do
            local x, y = key:match("^trunk/([^/]+)/([^/]+)$")
            if x and not known[key] then
                local trunk = Game.findTrunk({ kind = tonumber(kind), place = { X = tonumber(x), Y = tonumber(y) } }, 8)
                Core.log("old trunk " .. key .. (trunk and " removed" or " not found"))
                forgetTrunk({ key = key, trunk = trunk })
            end
        end
    end,
}

---------------------------------------------------------------- time
local function passed(time)
    local last = lastTime
    lastTime = { exact = time.exact, day = time.day, season = time.season }
    if not last then
        clock = math.floor(clock / 24) * 24 + 24 + time.exact
        return 0
    end
    local days = Plan.daysBetween(last, time, Game.daysPerSeason())
    return math.max(0, math.min(time.exact - last.exact + 24 * days, 48))
end

-- The logs of yesterday are today's debt, spread over the working day. More than one day never piles up.
local function owe(hours)
    local worked = Clock.workHours(clock - hours, clock, DAY_START, DAY_END)
    data.owed = math.min(data.made, data.owed + data.made * worked / (DAY_END - DAY_START))
end

-- Watching must never cost output. If the next log stops growing while somebody is at a tree, nobody goes there any more.
local function guardOutput(hours, time)
    local seen = {}
    for _, job in pairs(crew) do
        local shed = job.shed
        if not seen[shed.id] then
            seen[shed.id] = true
            local progress, watch = Core.isValid(shed.building) and Game.logProgress(shed.building, time.season) or nil, still[shed.id]
            if not watch or not progress or watch.progress ~= progress then
                still[shed.id] = { progress = progress, hours = 0 }
            else
                watch.hours = watch.hours + hours
                noTrips = noTrips or watch.hours > STANDSTILL
            end
        end
    end
    if noTrips and next(crew) then
        giveAllBack("no progress on the next log")
        Core.say("Your woodcutters stay at the woodshed, because their walks would cost you logs.")
    end
end

local function step()
    local time, you = World.time(), World.place((World.player()))
    if not time or not you then return end
    steps = steps + 1
    local hours = passed(time)
    clock = clock + hours
    owe(hours)
    if hours > SKIPPED then giveAllBack("you slept") end
    clearTrunks(1)
    for _, job in pairs(crew) do advance(job) end
    guardOutput(hours, time)
    if hasForest and zonesOf.buildings and zonesOf.fields and zonesOf.roads then
        growBack(you)
        keepGone()
    end
    growYoung(you)
    if not isReady() then return end
    watchVanilla()
    if steps % 3 == 0 then startTrip(time) end
    if steps % 5 == 1 then fellUnseen(you, time) end
end

---------------------------------------------------------------- called by main.lua
local function readMade()
    local made = Core.try(function()
        local _, all = World.yesterday()
        return all.Log
    end, "logs of yesterday")
    data.made = made or 0
end

local function readRecords()
    for key, value in pairs(data) do
        local kind, index = key:match("^cut/(%d+)/(%d+)$")
        local x, y = key:match("^young/([^/]+)/([^/]+)$")
        if kind then
            local day, cx, cy, rest = value:match("^([^,]+),([^,]+),([^,]+)(.*)$")
            local cz, room = rest:match("^,([^,]+),([^,]+)$") -- saves from the first day don't have these two
            cuts[#cuts + 1] = { kind = tonumber(kind), index = tonumber(index), day = tonumber(day), place = { X = tonumber(cx), Y = tonumber(cy), Z = tonumber(cz) },
                hadRoom = room == "1" }
        elseif x then
            local isGrown = value == "grown"
            young[#young + 1] = { place = { X = tonumber(x), Y = tonumber(y) }, day = isGrown and 0 or tonumber(value), grown = isGrown }
        end
    end
end

function Forestry.worldLoaded()
    data = Core.village("forestry")
    sheds, zones, zonesOf, forests, survey, plantedList = {}, {}, {}, {}, nil, {}
    crew, chopping, rests, lying, cuts, young, still = {}, {}, {}, {}, {}, {}, {}
    ticks, steps, searches, lastTime, failures = 0, 0, 0, nil, 0
    hasForest, isStopped, noTrips, noGrowth = false, false, false, false
    Game.forget()

    local time = World.time()
    data.owed, data.today, data.young = data.owed or 0, data.today or 0, data.young or 0
    data.clock = (data.clock or 0) + (data.day and Plan.daysBetween(data, time, Game.daysPerSeason()) or 0)
    data.day, data.season = time.day, time.season
    random.seed = 1 + (data.clock * 7919 + math.floor(time.exact * 100)) % 100000
    readMade()
    readRecords()
    save()
    Core.log(string.format("FORESTRY day %d, %d logs yesterday, %d trees growing back, %d planted", data.clock, data.made, #cuts, #young))
end

function Forestry.newDay(time)
    if not data then return end
    data.clock = data.clock + Plan.daysBetween(data, time, Game.daysPerSeason())
    data.day, data.season, data.today = time.day, time.season, 0
    readMade()
    save()
    Core.log(string.format("FORESTRY day %d, %d logs yesterday, %.1f owed, %d trees growing back, %d planted, %.1f waiting to be planted",
        data.clock, data.made, data.owed, #cuts, #young, data.young))
end

function Forestry.tick()
    if not data then return end
    ticks = ticks + 1
    if survey and Core.isValid(survey.shed.building) then surveyStep() else survey = nil end
    if ticks % TICKS_PER_SEARCH == 1 then
        searches = searches % #SEARCHES + 1
        SEARCH[SEARCHES[searches]]()
    elseif ticks % TICKS_PER_STEP == 0 then
        step()
    end
end

function Forestry.stop()
    giveAllBack("switched off")
    if data then clearTrunks(FALL + CUT_UP) end
end

-- One line for the F8 report.
function Forestry.summary()
    if not data then return "No forest yet." end
    return string.format("%d trees felled today, %d growing back, %d young trees planted.", data.today, #cuts, #young)
end

return Forestry
