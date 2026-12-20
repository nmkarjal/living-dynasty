-- Roads: villagers prefer the roads you built, when that isn't much longer.
--
-- Villagers search their way on the game's walking map. This module tells that map where your roads are, and gives your villagers (nobody
-- else) prices for it: a metre of grass costs as much as two metres of road. The engine does the rest. Nothing goes into the save.
--
-- roads_mode = off, test or real. Both check every step and take everything back when one fails. The first time, the test also gives the
-- prices to one villager, then to a few, then to everybody. Once that has passed, "real" skips this and only checks the map.
local Core = require("core")
local World = require("world")
local Actors = require("actors")
local Plan = require("roads_plan")
local Game = require("roads_game")

local Roads = { name = "Roads" }

local DEARER = Plan.OFF_ROAD
local PEOPLE_PER_TICK, LATER_PER_TICK = 8, 3 -- during the test, and after it
local NEAR = 150 -- metres from you. Walks farther away are not measured
local LIST_AGE, ROADS_AGE = 60, 30 -- seconds before the villagers and the roads are fetched again
local ROADS_PER_TICK, JOINS_PER_TICK, BOXES_PER_TICK = 20, 10, 2
local NEW_GOAL = 200 -- cm. Less is the same goal
local STUCK = 10 -- seconds without moving
local LEFT_ALONE = 600 -- seconds without our prices for somebody who got stuck
local WATCH_WALKS, PAIRS, LEAST_PAIRS = 8, 8, 3
local MAP_TIME, MAP_RETRY = 90, 5 -- seconds for the walking map to learn the roads, and between two looks
local FORGET_TIME = 20 -- seconds for the map to forget old boxes
local ONE_TIME = 20 -- seconds for one villager to start walking, then somebody else gets the prices
local NEXT_TURN, ONE_LONGEST = 180, 900 -- seconds until the same villager may try again, and until the test gives up
local FEW, FEW_GOOD, JUDGE_WALKS = 8, 5, 15
local BETTER = 0.05 -- at least this much more of the way on a road, or it wasn't worth it
local TRIES, MOST_ERRORS = 3, 20

local mode = Core.text("roads_mode", "test")
local results = Core.store("roads") -- area = "passed", once everything worked in the game

local now, loaded, stage, stageAt, ticks = 0, false, "idle", 0, 0
local network, building, fetched, pieces, roadsAt, signature = nil, nil, nil, nil, nil, nil
local buildings, seen, boxes, waiting = {}, {}, {}, {} -- boxes: by name of the road, { road, box }. waiting = pieces that still need one
local people, queue, position, listAt, round = {}, {}, 1, nil, 0
local planned -- only one route per tick
local oldBoxesAt -- when boxes from before Ctrl+R were taken away
local areas, roadArea, pairList, jobs, first = nil, nil, {}, {}, nil
local priced = 0 -- people who have our prices
local before, after, map = nil, nil, nil
local good, bad, inARow, proven, errors = 0, 0, 0, 0, 0
local result -- of the test: nil, "passed" or "failed: why"

local function newCount()
    return { walks = 0, walked = 0, onRoad = 0, stood = 0 }
end

local function share(count)
    return count.walked > 0 and count.onRoad / count.walked or 0
end

local function setStage(name, text)
    stage, stageAt = name, now
    Core.log("ROADS STEP " .. name .. ": " .. text)
end

---------------------------------------------------------------- taking everything back
local function takePrices(person)
    if not person.priced then return end
    person.priced, priced = false, priced - 1
    if not Core.isValid(person.npc) then return end
    local ok = Core.try(function() return Game.takeFilter(person.npc) end, "take the prices back")
    if not ok then Core.log("ROADS PROBLEM " .. person.id .. " keeps our prices until the next loading") end
end

local function takeBack()
    for _, person in pairs(people) do takePrices(person) end
    for _, entry in pairs(boxes) do Core.try(function() Game.unmark(entry.road, entry.box) end, "take a box away") end
    boxes, waiting, jobs = {}, {}, {}
end

local function giveUp(why)
    takeBack()
    result = "failed: " .. why
    results.area = result
    Core.save("roads")
    setStage("failed", why .. ". Everybody walks like before")
end

-- One villager who can't be read must not stop the others, many of them must.
local function careful(fn)
    local ok, problem = pcall(fn)
    if ok then return end
    errors = errors + 1
    if errors <= 3 then Core.log("ROADS ERROR " .. tostring(problem)) end
    if errors == MOST_ERRORS then giveUp("too many errors") end
end

---------------------------------------------------------------- your roads
local function isMarking()
    return stage == "mark" or stage == "map" or stage == "one" or stage == "few" or stage == "all"
end

-- Pieces that have no box yet. Boxes of roads you tore down are gone with the road.
local function findUnmarked(list)
    local there = {}
    for _, piece in ipairs(list) do
        there[piece.name] = true
        if not boxes[piece.name] then waiting[#waiting + 1] = piece end
    end
    for name in pairs(boxes) do
        if not there[name] then boxes[name] = nil end
    end
end

-- Reads the roads and joins them, a few per tick. Only starts over when something was built or torn down.
local function updateRoads()
    if building then
        if Plan.buildSome(building, JOINS_PER_TICK) then
            network, building = building, nil
            Core.log(string.format("ROADS network: %.0f pieces, %.0f m, %.0f loose ends", #network.pieces, network.length / 100, network.loose))
        end
        return
    end
    if not fetched then
        if roadsAt and now - roadsAt < ROADS_AGE then return end
        roadsAt, fetched, pieces = now, Game.roads(), {}
        buildings = Game.buildings()
        return
    end
    for _ = 1, ROADS_PER_TICK do
        local road = table.remove(fetched)
        if not road then break end
        local piece = Game.piece(road)
        if piece and not seen[piece.name] then
            seen[piece.name] = true
            if Game.removeOldBoxes(road) then oldBoxesAt = now end -- from before Ctrl+R
        end
        pieces[#pieces + 1] = piece
    end
    if #fetched > 0 then return end
    local sum = #pieces
    for _, piece in ipairs(pieces) do sum = sum + piece.from.X + piece.from.Y * 3 + piece.to.X * 5 + piece.to.Y * 7 end
    if sum ~= signature then
        signature = sum
        building = Plan.newNetwork(pieces)
    end
    if isMarking() and #waiting == 0 then findUnmarked(pieces) end
    fetched, pieces = nil, nil
end

local function markSome()
    for _ = 1, BOXES_PER_TICK do
        local piece = table.remove(waiting)
        if not piece then return end
        if Core.isValid(piece.road) and not boxes[piece.name] then
            local box, problem = Game.mark(piece, roadArea)
            if not box then giveUp(problem); return end
            boxes[piece.name] = { road = piece.road, box = box }
        end
    end
end

---------------------------------------------------------------- looking at the map: the same ways, with and without our prices
local function anybody()
    for _, npc in ipairs(queue) do
        if Core.isValid(npc) then return npc end
    end
end

-- One pair of places per tick. Pairs the map has no way for right now don't count, it is only built around people.
local function measure(done)
    local sum = { ways = 0, lost = 0, plain = 0, plainRoad = 0, plainCost = 0, priced = 0, pricedRoad = 0, pricedCost = 0 }
    for _, pair in ipairs(pairList) do
        jobs[#jobs + 1] = function()
            local npc = anybody()
            local plain = npc and Game.path(npc, pair.from, pair.to, false)
            if not plain or plain.partial then return end
            local way = Game.path(npc, pair.from, pair.to, true)
            if not way or way.partial then sum.lost = sum.lost + 1; return end
            sum.ways = sum.ways + 1
            sum.plain, sum.plainRoad, sum.plainCost = sum.plain + plain.length, sum.plainRoad + plain.length * Plan.share(network, plain.points), sum.plainCost + plain.cost
            sum.priced, sum.pricedRoad, sum.pricedCost = sum.priced + way.length, sum.pricedRoad + way.length * Plan.share(network, way.points), sum.pricedCost + way.cost
        end
    end
    jobs[#jobs + 1] = function()
        Core.log(string.format("ROADS map: %.0f ways, %.0f lost | without prices %.0f m, %.0f%% on a road | with prices %.0f m, %.0f%% on a road, cost x %.2f", sum.ways, sum.lost,
            sum.plain / 100, sum.plain > 0 and 100 * sum.plainRoad / sum.plain or 0, sum.priced / 100, sum.priced > 0 and 100 * sum.pricedRoad / sum.priced or 0,
            sum.plainCost > 0 and sum.pricedCost / sum.plainCost or 0))
        done(sum)
    end
end

local function roadPart(sum)
    return sum.priced > 0 and sum.pricedRoad / sum.priced or 0
end

-- Step "map": the engine has to lead more of the ways over your roads now, and lose none. It needs a moment to build the map again.
local function checkMap()
    measure(function(sum)
        if sum.ways >= 2 and sum.lost <= sum.ways / 4 and roadPart(sum) >= math.min(0.8, roadPart(first) + 0.1) then
            if results.area == "passed" and mode == "real" then
                setStage("all", "the map knows your roads. All your villagers prefer them now")
            else
                setStage("one", "the map knows your roads. One villager gets the prices")
            end
        elseif now - stageAt > MAP_TIME then
            giveUp(sum.lost > sum.ways / 4 and "ways got lost when grass got dearer" or "the map did not learn the roads")
        else
            local at = now + MAP_RETRY
            jobs[#jobs + 1] = function() return now < at end
            jobs[#jobs + 1] = checkMap
        end
    end)
end

-- Step "prices": with dearer grass the same ways have to cost about twice as much. Nobody uses the prices yet.
local function checkPrices()
    local npc = anybody()
    areas = npc and Game.areas(npc) or {}
    local text
    roadArea, text = Game.pickArea(areas)
    Core.log("ROADS area: " .. text)
    if not roadArea then giveUp("no area is free to mean road"); return end
    local problem = Game.setPrices(areas, roadArea, DEARER, npc, pairList[1].from, pairList[1].to)
    if problem then giveUp(problem); return end
    measure(function(sum)
        first = sum
        if sum.lost > sum.ways / 4 then giveUp("ways got lost when grass got dearer")
        elseif sum.ways == 0 then giveUp("the map has no way between places where people walk")
        elseif sum.pricedCost < sum.plainCost * (1 + (DEARER - 1) / 2) then giveUp("the engine did not take our prices")
        else
            setStage("mark", string.format("%.0f pieces of road get a box", #network.pieces))
            roadsAt = nil -- read the roads again, that also finds the pieces without a box
        end
    end)
end

---------------------------------------------------------------- who has our prices
local function failed(person, why)
    bad, inARow = bad + 1, inARow + 1
    person.leaveAlone = now + LEFT_ALONE
    takePrices(person)
    Core.log(string.format("ROADS PROBLEM %s: %s (%.0f good, %.0f bad)", person.name or person.id, why, good, bad))
    -- People also stand around by themselves now and then, so once everybody has the prices only the share counts.
    if stage == "all" then
        if bad >= 6 and bad > good / 2 then giveUp(why) end
    elseif inARow >= TRIES or bad >= 4 and bad > good / 3 then giveUp(why) end
end

local function givePrices(person)
    if person.priced or now < (person.leaveAlone or 0) or not Game.isNormal(person.npc) then return end
    if not Game.giveFilter(person.npc) then failed(person, "could not get the prices"); return end
    person.priced, person.pricedAt, person.ready, priced = true, now, false, priced + 1
    if stage == "one" then
        -- Try right away whether it can be undone. Otherwise nobody else gets it.
        if not Game.takeFilter(person.npc) then giveUp("the prices could not be taken back"); return end
        Game.giveFilter(person.npc)
    end
end

local function offer(person, distance)
    if stage == "all" then givePrices(person)
    elseif person.walk or distance > NEAR then return
    elseif stage == "one" and priced == 0 and now > (person.nextTurn or 0) or stage == "few" and priced < FEW then givePrices(person)
    elseif stage == "one" and person.priced and now - person.pricedAt > ONE_TIME then
        takePrices(person)
        person.nextTurn = now + NEXT_TURN
    end
end

local function worked()
    good, inARow = good + 1, 0
    if stage == "one" then setStage("few", string.format("%.0f villagers get the prices", FEW))
    elseif stage == "few" and good > FEW_GOOD then setStage("all", "all your villagers get the prices") end
end

local function judge()
    if result or stage ~= "all" or after.walks < JUDGE_WALKS then return end
    if results.area == "passed" then result = "passed"; return end
    Core.log(string.format("ROADS RESULT on a road before %.0f%%, now %.0f%%. Stood still %.0f times in %.0f walks before, %.0f in %.0f now. The map was being built %.0f%% of the time before, %.0f%% now",
        100 * share(before), 100 * share(after), before.stood, before.walks, bad, bad + good,
        100 * map.busyBefore / math.max(1, map.looksBefore), 100 * map.busy / math.max(1, map.looks)))
    if before.walks > 0 and share(after) < share(before) + BETTER then giveUp("people are not on your roads more often"); return end
    result, results.area = "passed", "passed"
    Core.save("roads")
end

---------------------------------------------------------------- one walk
local function finish(person, why)
    local walk = person.walk
    if not walk then return end
    person.walk = nil
    if walk.route and walk.walked > 500 then
        local count = walk.priced and after or before
        count.walks, count.walked, count.onRoad = count.walks + 1, count.walked + walk.walked, count.onRoad + walk.onRoad
    end
    if walk.route and not result then
        Core.log(string.format("ROADS walk %s: %.0f m straight, walked %.0f m, %.0f%% on a road | the best way has %.0f m, %.0f%% on a road | %s, %s", person.name or person.id,
            walk.route.direct / 100, walk.walked / 100, 100 * share(walk), walk.route.length / 100, 100 * walk.route.onRoad / walk.route.length,
            walk.priced and "with our prices" or "like before", why))
    end
    if walk.priced and person.priced and why == "there" and walk.walked > 500 and (walk.uses or stage ~= "one" and walk.uses == nil) then worked() end
    judge()
end

local function begin(person, place, goal)
    if planned or World.metersToPlayer(person.npc) > NEAR then return end
    local direct = Plan.distance(place, goal)
    if direct < Plan.SHORTEST_WALK or direct > Plan.LONGEST_WALK or not Game.isNormal(person.npc) or not Actors.canTake(person.npc) then return end
    planned = true
    person.name = person.name or Game.name(person.npc)
    local route = Plan.route(network, place, goal, buildings)
    person.walk = { goal = goal, place = place, at = now, stillSince = now, walked = 0, onRoad = 0, route = route, priced = person.priced and person.ready }
    if route and #pairList < PAIRS then pairList[#pairList + 1] = { from = place, to = goal } end
    if person.walk.priced and proven < FEW_GOOD and not result then
        local uses = Game.usesPrices(person.npc)
        person.walk.uses = uses
        Core.log(string.format("ROADS %s searched the way %s", person.name, uses and "with our prices" or uses == false and "without our prices" or "in a way that can't be told"))
        if uses then proven = proven + 1 elseif uses == false then failed(person, "the way was searched without our prices") end
    end
end

local function follow(person, place)
    local walk = person.walk
    local moved, seconds = Plan.distance(place, walk.place), now - walk.at
    if moved >= 30 then
        -- Out of sight the game moves people in jumps. Those are no walking.
        if moved <= 300 + 400 * seconds then
            walk.walked = walk.walked + moved
            local middle = { X = (place.X + walk.place.X) / 2, Y = (place.Y + walk.place.Y) / 2 }
            if walk.route and Plan.besideRoad(network, middle) <= Plan.ON_ROAD then walk.onRoad = walk.onRoad + moved end
        end
        walk.place, walk.stillSince, walk.stood = place, now, false
    elseif now - walk.stillSince >= STUCK and not walk.stood then
        walk.stood = true
        if person.priced then
            failed(person, string.format("stands still at (%.0f %.0f %.0f)", place.X, place.Y, place.Z))
        else
            before.stood = before.stood + 1
        end
    end
    walk.at = now
end

local function lookAt(npc)
    if not Core.isValid(npc) then return end
    local id = npc.ID:ToString()
    local person = people[id]
    if not person or not Core.isValid(person.npc) then
        if person and person.priced then priced = priced - 1 end
        person = { id = id, npc = npc }
        people[id] = person
        Game.takeFilter(npc) -- from before Ctrl+R
    end
    person.round = round
    if stage ~= "watch" and stage ~= "prices" and stage ~= "mark" and stage ~= "map" then offer(person, stage == "all" and 0 or World.metersToPlayer(npc)) end
    if stage == "failed" then return end
    if not Game.isGoing(person) then
        finish(person, "there")
        person.ready = person.priced -- the next way is searched with our prices. Who is walking right now still goes the old one
        return
    end
    local goal, place = Game.goal(person), World.place(npc)
    if not goal or not place then finish(person, "no goal"); return end
    local walk = person.walk
    if walk and Plan.distance(walk.goal, goal) > NEW_GOAL then finish(person, "a new goal"); walk = nil end
    -- Borrowed by another module or talking to you
    if walk and not Actors.canTake(npc) then finish(person, "busy with something else"); return end
    if walk then follow(person, place) else begin(person, place, goal) end
end

local function startRound()
    for id, person in pairs(people) do
        if person.round ~= round then
            takePrices(person)
            people[id] = nil
        end
    end
    round, position = round + 1, 1
    if not listAt or now - listAt >= LIST_AGE then queue, listAt = World.villagers(), now end
end

---------------------------------------------------------------- the steps
local function advance()
    if #jobs > 0 then
        -- true = not yet
        if jobs[1]() ~= true then table.remove(jobs, 1) end
        return
    end
    if stage == "watch" then
        if #pairList < LEAST_PAIRS or results.area ~= "passed" and before.walks < WATCH_WALKS then return end
        if oldBoxesAt and now - oldBoxesAt < FORGET_TIME then return end
        setStage("prices", string.format("on a road until now: %.0f%% of %.0f m, %.0f times somebody stood still. Now the engine gets prices, nobody uses them yet",
            100 * share(before), before.walked / 100, before.stood))
        checkPrices()
    elseif stage == "mark" and #waiting == 0 and next(boxes) then
        setStage("map", "all pieces have a box. Does the map lead over them?")
        checkMap()
    elseif stage == "one" and now - stageAt > ONE_LONGEST then
        giveUp("nobody with the prices went anywhere, so it can't be told whether they work")
    end
end

local function countMap()
    if ticks % 5 ~= 0 or result then return end
    local busy = Game.isBuilding() and 1 or 0
    if stage == "watch" then map.looksBefore, map.busyBefore = map.looksBefore + 1, map.busyBefore + busy
    elseif stage == "all" then map.looks, map.busy = map.looks + 1, map.busy + busy end
end

function Roads.tick()
    if not loaded or stage == "failed" or stage == "idle" then return end
    now, planned, ticks = Game.seconds(), false, ticks + 1
    updateRoads()
    if not network or #network.pieces == 0 then return end
    careful(function()
        countMap()
        markSome()
        if stage ~= "failed" then advance() end
    end)
    if not queue[position] then startRound() end
    for _ = 1, result and LATER_PER_TICK or PEOPLE_PER_TICK do
        local npc = queue[position]
        if not npc or stage == "failed" then return end
        position = position + 1
        careful(function() lookAt(npc) end)
    end
end

local function start()
    takeBack()
    now = Game.seconds()
    people, queue, position, listAt, round, priced = {}, {}, 1, nil, 0, 0
    network, building, fetched, pieces, roadsAt, signature = nil, nil, nil, nil, nil, nil
    pairList, first, result, seen, oldBoxesAt = {}, nil, nil, {}, nil
    good, bad, inARow, proven, errors = 0, 0, 0, 0, 0
    before, after, map = newCount(), newCount(), { looks = 0, busy = 0, looksBefore = 0, busyBefore = 0 }
    setStage("watch", "only watching, nothing is changed")
end

-- Runs all steps, also when the mode is "off". In the other modes they already run since loading. Needs people who walk.
function Roads.startTest()
    if not loaded or stage ~= "idle" and stage ~= "failed" then return end
    results.area = nil
    start()
end

-- nil = still running or never started
function Roads.testResult()
    return result
end

function Roads.worldLoaded()
    loaded, stage = true, "idle"
    -- The old village is gone, with everything that was changed in it.
    people, boxes, waiting, jobs, result = {}, {}, {}, {}, nil
    Game.worldLoaded()
    if mode == "test" or mode == "real" then start() end
end

function Roads.stop()
    if loaded then takeBack() end
    loaded, stage = false, "idle"
end

function Roads.summary()
    if not loaded or stage == "idle" then return "off" end
    return string.format("%s, step %s, %s, %.0f people have the prices | on a road before %.0f%% (%.0f walks), now %.0f%% (%.0f walks)", mode, stage,
        network and string.format("%.0f m of road", network.length / 100) or "no road read yet", priced, 100 * share(before), before.walks, 100 * share(after), after.walks)
end

return Roads
