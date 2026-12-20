-- Events: one deck of cards for the village. Here: the calendar, fires, the harvest feast, weddings and births. The other cards are in events_cards.lua.
--
-- Everything runs on the village clock and is kept in the save, so it is the same whether you watch, sleep or load in the middle.
-- People with buckets and people at the feast are only for the eyes. Nobody is ever hurt and no building is ever lost.
--
-- events_mode: log = signs and messages as a trial, no building is touched. test = events_test.lua tries what nobody has tried.
-- real = damage, flames, food and mood, but only what passed that test.
local Core = require("core")
local World = require("world")
local Demand = require("demand")
local Actors = require("actors")
local Influence = require("influence")
local People = require("people")
local Plan = require("events_plan")
local Game = require("events_game")
local Repairs = require("repairs")
local Cards = require("events_cards")

local Events = { name = "Events" }

local TICKS_PER_STEP = 5 -- one step a second
local HOURS_BETWEEN_MESSAGES = 12
local SKIPPED = 0.5 -- more hours than this in one step: you slept or skipped time
local MORNING, EVENING, LATEST = 8, 18, 19
local SIGN_HOURS, SIGN_EXTRA = 24, 6 -- a fire comes this long after its sign, at the earliest
local FEAST_HOURS, REHEARSAL_HOURS = 4, 1
local MOOD_HOURS = 72
local HOURS_BETWEEN_WEDDING_FEASTS = 72
local GROWN_UP, INFANT = 16, 2 -- years
local MOST_BORROWED = 8 -- by all modules together
local MOST_WITH_BUCKETS, MOST_AT_FEAST, LEAST_GUESTS = 6, 8, 3
local NEAR, FAR = 80, 110 -- metres: people come below the first and go back to their day above the second
local LIGHT, DARK = 300, 350 -- metres: smoke can be seen from far away
local MOST_FLAMES = 4
local POUR = 4 -- seconds
local HELP, HELP_METRES = 3, 20 -- you count as this many hands, when you are this close
local REPAIRED = 0.6 -- a burnt part that is better than this has been repaired
local WEDDINGS_PER_TICK = 5
local RING = 260 -- cm around the fire

local level = Core.text("events_level", "normal")
if not Plan.isLevel(level) then
    Core.log("events_level = " .. level .. " is not a level I know, so I use normal")
    level = "normal"
end
local mode = Core.text("events_mode", "log")
if mode ~= "test" and mode ~= "real" then mode = "log" end
local Test = require("events_test")

-- Comes back with the save: clock (hours we have seen), turn, turns, last and deck (cards), harvested, own/... (the game's events),
-- fire/... (the one that is announced or burns), feast/..., hurt/<building>/<part> = the condition we left it in, repairing, mood/all,
-- mood/until, couple/<villager> = until when, wed/<villager> = married to, counted = everybody was seen once, wedded = last wedding feast,
-- said/<message> = when, lastBad = the kind of the last bad card, and what events_cards.lua keeps under bad/, good/ and sick/
local saved = {}
-- Belongs to this session: body/<villager> = we are controlling them, effects = there are flames
local session = Core.store("events_session")

local lastTime, ticks, weddings, recheck = nil, 0, nil, false
local burning, crew, lights, water = nil, {}, {}, nil -- burning = the building on fire: { building, id, title, parts }
local guests, meeting = {}, nil
local needs = {} -- for the needs page

---------------------------------------------------------------- small helpers
local function isOn(event)
    return Core.text("events_" .. event, "yes") ~= "no"
end

-- What nobody has tried is only used after it passed the test.
local function may(what)
    return mode ~= "log" and Test.passed(what)
end

local function mayDamage()
    return may("damage") and may("repair")
end

local function paysInLogs()
    return mode == "real" and Test.hasFailed("damage")
end

local function isFireTrial()
    return not mayDamage() and not paysInLogs()
end

-- The same kind of message never comes twice within 12 hours in the game.
local function say(kind, text, isTrial)
    local last = saved["said/" .. kind]
    if last and saved.clock - last < HOURS_BETWEEN_MESSAGES then Core.log("EVENTS not said again: " .. text); return end
    saved["said/" .. kind] = saved.clock
    Core.say((isTrial and "Only a trial: " or "") .. text)
end

local function keys(prefix)
    local list = {}
    for key in pairs(saved) do
        if key:sub(1, #prefix) == prefix then list[#list + 1] = key end
    end
    table.sort(list)
    return list
end

local function clear(prefix)
    for _, key in ipairs(keys(prefix)) do saved[key] = nil end
end

local function word(item)
    return (item:gsub("(%l)(%u)", "%1 %2"):lower())
end

local function itemText(sum)
    local parts = {}
    for item, amount in pairs(sum) do parts[#parts + 1] = string.format("%.0f %s", amount, word(item)) end
    table.sort(parts)
    return Plan.join(parts)
end

local function isHungry()
    if Core.enabled("hard_times") then
        local ok, module = pcall(require, "hardtimes")
        local list = ok and module and Core.try(function() return module.needs() end, "ask hardtimes") or {}
        for _, need in ipairs(list) do
            if (need.what == "food" or need.what == "water" or need.what == "firewood") and need.bad >= 3 then return true end
        end
        return false
    end
    local people, without = 0, 0
    for _, person in pairs(People.all()) do
        people = people + 1
        if person.lacks.food == true or person.lacks.water == true then without = without + 1 end
    end
    return without * 4 > people
end

local function count()
    local people, adults = 0, 0
    for _, person in pairs(People.all()) do
        people = people + 1
        if person.age >= GROWN_UP then adults = adults + 1 end
    end
    return people, adults
end

---------------------------------------------------------------- borrowing people, at most 8 for all modules together
-- The nearest grown-up around a place who has time.
local function borrowNear(place)
    if Actors.count() >= MOST_BORROWED then return nil end
    local best, bestMetres = nil, NEAR
    for _, person in pairs(People.all()) do
        if person.age >= GROWN_UP and Core.isValid(person.npc) then
            local here = World.place(person.npc)
            local metres = here and World.metres(here, place) or math.huge
            if metres < bestMetres and Actors.canTake(person.npc) then best, bestMetres = person, metres end
        end
    end
    local body = best and Actors.take(best.npc, best.name)
    if not body then return nil end
    session["body/" .. best.id] = "1"
    Core.save("events_session")
    return { body = body, id = best.id, wait = 0 }
end

local function letGo(list, index)
    local person = table.remove(list, index)
    Actors.giveBack(person.body)
    session["body/" .. person.id] = nil
    Core.save("events_session")
end

local function letAllGo(list)
    while #list > 0 do letGo(list, #list) end
end

local function playerMetres(place)
    local player = World.player()
    local here = player and World.place(player)
    return here and place and World.metres(here, place) or math.huge
end

---------------------------------------------------------------- what is damaged
-- Damages one part, at fires and storms. It is checked afterwards, and if it didn't work it is put back and never tried again.
local function hurt(target, index, actor, wanted)
    local before = actor and Game.condition(actor)
    if not before then Core.log("EVENTS part " .. tostring(index) .. " can't be read, left alone"); return false end
    if before <= wanted then Core.log(string.format("EVENTS part %.0f is already at %.2f", index, before)); return false end
    if Game.setCondition(actor, wanted, Test.how()) then
        saved["hurt/" .. target.id .. "/" .. string.format("%.0f", index)] = wanted
        Core.log(string.format("EVENTS part %.0f of %s damaged: %.2f -> %.2f", index, target.id, before, wanted))
        return true
    end
    Core.log(string.format("ERROR EVENTS part %.0f is at %s instead of %.2f, so damage is switched off", index, tostring(Game.condition(actor)), wanted))
    Game.setCondition(actor, before, "write")
    Test.failed("damage")
    return false
end

-- A list of { building, id, title, index, actor, condition, needs = { { item, count } } }. index is the same as in sites.lua.
-- Parts that are repaired or gone are forgotten here. The builders hear about the others (repairs.lua).
function Events.damage()
    local list, buildings, hurt = {}, {}, keys("hurt/")
    if #hurt == 0 then return list end
    for _, building in ipairs(World.buildings()) do buildings[World.buildingId(building)] = building end
    for _, key in ipairs(hurt) do
        local id, index = key:match("^hurt/(.+)/(%d+)$")
        local building = buildings[id]
        local actor = building and Game.part(building, tonumber(index))
        local condition = actor and Game.condition(actor)
        if condition and condition < REPAIRED then
            Repairs.report(building)
            list[#list + 1] = { building = building, id = id, title = Game.title(building), index = tonumber(index), actor = actor, condition = condition, needs = Game.repairNeeds(actor) }
        elseif condition or not actor and next(buildings) then
            saved[key] = nil
            Core.log(string.format("EVENTS part %s of %s is %s", index, id, condition and string.format("repaired (%.2f)", condition) or "gone"))
        end
    end
    return list
end

local feastNeeds -- below

local function refreshNeeds(isNew)
    local damage, sum, titles, seen = Events.damage(), {}, {}, {}
    for _, part in ipairs(damage) do
        Plan.add(sum, part.needs)
        if not seen[part.id] then seen[part.id], titles[#titles + 1] = true, part.title end
    end
    -- When the builders repair, they ask for the material themselves.
    local isBuildersJob = Repairs.isOn()
    Demand.set("repairs", isBuildersJob and {} or sum, isNew and #damage > 0 and not isBuildersJob)
    needs = {}
    if #damage > 0 then
        needs[1] = { what = "repairs", bad = 2, why = string.format("%.0f damaged %s at the %s.%s", #damage, #damage == 1 and "part" or "parts", Plan.join(titles),
            next(sum) and " Material: " .. itemText(sum) .. "." or ""), helps = isBuildersJob and "The builders repair it, your hammer helps." or "Your hammer can repair it." }
    elseif saved.repairing and not isBuildersJob then
        say("repaired", "Nothing is damaged any more, everything is repaired.")
    end
    saved.repairing = #damage > 0 and 1 or nil
    if saved["fire/state"] == "sign" then
        needs[#needs + 1] = { what = "fire", bad = 1, why = saved["fire/season"] == Plan.WINTER and "It is cold and every hearth burns high." or "It hasn't rained for days.",
            helps = "A Well close to the houses and buckets in storage keep a fire small." }
    end
    local feast = feastNeeds(isNew)
    needs[#needs + 1] = Cards.need()
    if feast then needs[#needs + 1] = feast end
end

-- For the needs page, the same form as HardTimes.needs().
function Events.needs()
    return needs
end

---------------------------------------------------------------- fire: the sign
local FIRE_SIGN = { [Plan.SUMMER] = "It hasn't rained for days and everything is dry. Keep buckets and water near the houses.",
    [Plan.WINTER] = "It is cold and every hearth burns high. Keep buckets and water near the houses." }

local function planFire(time)
    local targets = Core.try(Game.possibleTargets, "buildings that can burn") or {}
    if #targets == 0 then return false end
    local target = Core.try(function() return Game.target(targets[math.random(1, #targets)]) end, "building for a fire")
    if not target then return false end
    local hours = SIGN_HOURS + math.random(0, SIGN_EXTRA)
    saved["fire/state"], saved["fire/at"], saved["fire/building"], saved["fire/title"], saved["fire/season"] = "sign", saved.clock + hours, target.id, target.title, time.season
    Core.log(string.format("EVENTS fire planned at %s in %.0f hours, %.0f buildings could burn", target.id, hours, #targets))
    say("sign", FIRE_SIGN[time.season], isFireTrial())
    return true
end

-- It doesn't happen: the card goes back into the deck.
local function cancelFire(reason)
    Core.log("EVENTS no fire: " .. reason .. ". The card goes back")
    clear("fire/")
    saved.deck, saved.last = (saved.deck or "") .. Plan.BAD, Plan.QUIET
    refreshNeeds()
end

---------------------------------------------------------------- fire: burning
local FIELDS = { "heat", "damage", "minute", "water", "hands", "arrive" }

local function loadFire()
    local fire = {}
    for _, field in ipairs(FIELDS) do fire[field] = saved["fire/" .. field] end
    return fire
end

local function storeFire(fire)
    for _, field in ipairs(FIELDS) do saved["fire/" .. field] = fire[field] end
end

-- The order in which the parts burn: one at random, then always the closest to it.
local function burnOrder(parts)
    local first = parts[math.random(1, #parts)]
    local sorted, order = {}, {}
    for index, part in ipairs(parts) do sorted[index] = part end
    table.sort(sorted, function(a, b)
        local x, y = World.metres(a.place, first.place), World.metres(b.place, first.place)
        if x ~= y then return x < y end
        return a.index < b.index
    end)
    for index = 1, math.floor(#sorted / 2) do order[index] = string.format("%.0f", sorted[index].index) end
    return table.concat(order, " ")
end

local function orderList()
    local list = {}
    for index in tostring(saved["fire/order"]):gmatch("%d+") do list[#list + 1] = tonumber(index) end
    return list
end

local function startFire(target)
    local _, adults = count()
    water = Game.water(World.place(target.building))
    local fire = Plan.newFire(Plan.hands(adults), water.buckets, water.metres)
    burning = target
    saved["fire/state"], saved["fire/building"], saved["fire/title"] = "burning", target.id, target.title
    saved["fire/parts"], saved["fire/done"], saved["fire/rest"], saved["fire/order"] = #target.parts, 0, 0, burnOrder(target.parts)
    storeFire(fire)
    Core.log(string.format("EVENTS fire at %s: %.0f parts, %.0f hands, %.0f buckets, well %s, first water after %.0f min, damage=%s flames=%s", target.id, #target.parts, fire.hands,
        water.buckets, water.metres and string.format("%.0f m away", water.metres) or "none", fire.arrive, tostring(mayDamage()), tostring(may("flames"))))
    if isFireTrial() then
        say("fire", string.format("the %s would be on fire now.", target.title), true)
    else
        say("fire", string.format("Smoke at the %s, it is on fire! %s", target.title, water.buckets > 0 and "People run for water. Take a bucket and help them." or "There is no water to put it out."))
    end
    refreshNeeds()
end

local function burnPart(building, position)
    saved["fire/done"] = position
    if not mayDamage() then return end
    local index = orderList()[position]
    hurt({ id = saved["fire/building"] }, index, index and Game.part(building, index), Plan.condition(position))
end

-- The building can't be damaged (the test failed): then the repair is paid right away, with logs from the storage.
local function payInLogs(parts)
    local logs = math.max(1, math.ceil(parts * Plan.LOGS_PER_PART))
    local taken = World.takeFromStorage("Log", math.min(logs, World.stock("Log")))
    Core.log(string.format("EVENTS damage doesn't work here, took %.0f of %.0f logs instead", taken, logs))
    return taken
end

local function putOutLights()
    for _, effect in pairs(lights) do
        if not Game.putOut(effect) then Core.log("ERROR EVENTS an effect is still burning") end
    end
    lights = {}
    if session.effects then
        session.effects = nil
        Core.save("events_session")
    end
end

local function endFire(building)
    local parts, title, hurt = saved["fire/done"], saved["fire/title"], #keys("hurt/" .. saved["fire/building"] .. "/")
    local isTrial = isFireTrial()
    if building then Game.refresh(building) end
    Core.log(string.format("EVENTS the fire at the %s is out after %.0f minutes, %.0f of %.0f parts burnt, %.0f really damaged", title, saved["fire/minute"], parts, saved["fire/parts"], hurt))
    clear("fire/")
    Repairs.onFire = nil
    letAllGo(crew)
    putOutLights()
    burning, water = nil, nil
    if isTrial then
        say("out", string.format("the fire at the %s is out. It would have burnt %.0f %s.", title, parts, parts == 1 and "part" or "parts"), true)
    elseif mayDamage() then
        say("out", string.format("The fire at the %s is out, nobody is hurt. %.0f %s burnt. %s", title, hurt, hurt == 1 and "part is" or "parts are",
            Repairs.isOn() and "The builders take care of it." or "You can repair it with your hammer."))
    else
        say("out", string.format("The fire at the %s is out, nobody is hurt. The repair took %.0f logs from the storage.", title, payInLogs(parts)))
    end
    refreshNeeds(true)
end

-- After loading: the save could be a second older than our own data, then a part is still whole.
local function burnAgain(building)
    if not mayDamage() then return end
    for _, key in ipairs(keys("hurt/" .. saved["fire/building"] .. "/")) do
        local actor = Game.part(building, tonumber(key:match("(%d+)$")))
        local condition = actor and Game.condition(actor)
        if condition and condition > saved[key] + 0.1 then
            Core.log(string.format("EVENTS %s was whole after loading, burnt again: %s", key, tostring(Game.setCondition(actor, saved[key], Test.how()))))
        end
    end
end

---------------------------------------------------------------- fire: what you see
local function light(key, what, actor)
    if lights[key] or not Core.isValid(actor) then return end
    lights[key] = Game.light(what, actor)
    if not lights[key] then
        Core.log("ERROR EVENTS no effect could be placed, so flames are switched off")
        Test.failed("flames")
    elseif not session.effects then
        session.effects = "1" -- so they can be found after Ctrl+R
        Core.save("events_session")
    end
end

local function actorOf(index)
    for _, part in ipairs(burning.parts) do
        if part.index == index then return part.actor end
    end
    return nil
end

local function showLights(place)
    local metres = playerMetres(place)
    if metres > DARK or not may("flames") then
        if next(lights) then putOutLights() end
        return
    end
    if metres > LIGHT then return end
    light("smoke", "smoke", Game.roof(burning.parts))
    if saved["fire/minute"] <= Plan.SMOKE then return end
    local order, last = orderList(), math.max(1, saved["fire/done"])
    for position = math.max(1, last - MOST_FLAMES + 1), last do
        if may("flames") then light(position, "flames", actorOf(order[position])) end
    end
    for position, effect in pairs(lights) do
        if position ~= "smoke" and position <= last - MOST_FLAMES then
            Game.putOut(effect)
            lights[position] = nil
        end
    end
end

-- One person: to the water, to the fire, pour, and again.
local function carryWater(person)
    local body = person.body
    if Actors.isBusy(body) then return end
    if person.wait > 0 then
        person.wait = person.wait - 1
        if person.wait == 0 then
            Actors.putDown(body)
            person.full = false
        end
        return
    end
    local goal = person.full and person.spot or water.place
    if not goal then return end
    if not Actors.walk(body, goal) then
        if not body.blocked then return end
        Actors.jump(body, goal)
    end
    if person.full then
        Game.face(body, person.target)
        person.wait = POUR
    else
        person.full = true
        Game.giveBucket(body)
    end
end

local function showCrew(place)
    local metres = playerMetres(place)
    for index = #crew, 1, -1 do
        if metres > FAR or not Actors.isUsable(crew[index].body) then letGo(crew, index) else carryWater(crew[index]) end
    end
    if isFireTrial() and mode ~= "test" or not water.place or metres > NEAR or #crew >= math.min(MOST_WITH_BUCKETS, saved["fire/hands"]) then return end
    local person = borrowNear(place)
    if not person then return end
    person.spot, person.target = Game.spot(burning, #crew + 1, water.place)
    crew[#crew + 1] = person
end

local function findBurning()
    if burning and Core.isValid(burning.building) then return true end
    local building = Game.building(saved["fire/building"])
    burning = building and { building = building, id = saved["fire/building"], title = saved["fire/title"], parts = Game.burnable(building) }
    return burning ~= nil and #burning.parts > 0
end

local function burnStep(hours, awake)
    if not findBurning() then
        Core.log("EVENTS the burning building is gone")
        endFire()
        return
    end
    local place, fire = World.place(burning.building), loadFire()
    if not place then return end
    water = water or Game.water(place)
    Repairs.onFire = saved["fire/building"]
    if recheck then burnAgain(burning.building) end
    recheck = false

    local rest, help = saved["fire/rest"] + hours * 60, awake and Game.isPlayerHelping(place, HELP_METRES) and HELP or 0
    while rest >= Plan.STEP and not Plan.isOut(fire) do
        rest = rest - Plan.STEP
        Plan.burn(fire, help)
    end
    saved["fire/rest"] = rest
    storeFire(fire)
    local done = saved["fire/done"]
    if done < Plan.burnt(fire, saved["fire/parts"]) then
        burnPart(burning.building, done + 1) -- one per step, also after a skipped night
    elseif Plan.isOut(fire) then
        endFire(burning.building)
        return
    end
    showLights(place)
    if awake then showCrew(place) else letAllGo(crew) end
end

local function fireStep(hours, awake, time)
    local state = saved["fire/state"]
    if state == "burning" then burnStep(hours, awake); return end
    if state ~= "sign" then return end
    if time.season ~= saved["fire/season"] then cancelFire("the season is over"); return end
    -- Nothing starts while you sleep. It waits for a normal hour of the day.
    if saved.clock < saved["fire/at"] or not awake or time.exact < MORNING or time.exact >= LATEST or People.round == 0 then return end
    if isHungry() then cancelFire("people go hungry"); return end
    local target = Core.try(function() return Game.target(Game.building(saved["fire/building"])) end, "building for the fire")
    if not target then cancelFire("the building can't burn any more"); return end
    startFire(target)
end

---------------------------------------------------------------- feasts
local FEAST_NAME = { harvest = "harvest feast", wedding = "wedding feast" }
local NOBODY = { drink = "Nobody here makes ale, buy some or bring your own", food = "Nobody here makes good meals, a Kitchen would" }

-- Puts ale and good food on the shared wish list, as long as somebody can make them. Returns the entry for the needs page.
function feastNeeds(isNew)
    if not saved["feast/at"] or saved["feast/state"] == "on" then Demand.set("feast", {}, false); return nil end
    local portions, wishes, has, helps = saved["feast/portions"], {}, {}, {}
    for _, kind in ipairs({ "drink", "food" }) do
        has[kind] = Game.countTable(kind)
        local missing = portions - has[kind]
        if missing > 0 then
            local item = Core.try(function() return Game.maker(kind) end, "who makes " .. kind)
            if item then wishes[item] = World.stock(item) + missing end
            helps[#helps + 1] = item and string.format("Your village can make %s", word(item)) or NOBODY[kind]
        end
    end
    Demand.set("feast", wishes, isNew and next(wishes) ~= nil)
    if #helps == 0 then return nil end
    return { what = FEAST_NAME[saved["feast/kind"]], bad = 1, why = string.format("It is %s. It needs %.0f drinks such as ale, you have %.0f, and %.0f good meals such as pies, you have %.0f.",
        Plan.when(saved["feast/at"] - saved.clock), portions, has.drink, portions, has.food), helps = table.concat(helps, ". ") .. ". With less it is simply a small feast." }
end

local function planFeast(kind, hours, text)
    local people = count()
    local portions = Plan.portions(people)
    saved["feast/kind"], saved["feast/at"], saved["feast/portions"], saved["feast/state"] = kind, saved.clock + hours, portions, "planned"
    Core.log(string.format("EVENTS %s planned in %.0f hours for %.0f people, %.0f portions", FEAST_NAME[kind], hours, people, portions))
    refreshNeeds(true)
    say("feast", text, mode == "log")
end

-- Hours until the evening, this many days from now.
local function untilEvening(time, days)
    return EVENING - time.exact + 24 * days
end

-- Reasons to be happy are not added up, the best one counts.
local function liftMood(value)
    if (saved["mood/until"] or 0) > saved.clock and saved["mood/all"] > value then return end
    saved["mood/all"], saved["mood/until"] = value, saved.clock + MOOD_HOURS
end

local function beginFeast(length)
    local kind, portions, isTrial = saved["feast/kind"], saved["feast/portions"], mode == "log"
    if isHungry() then
        Core.log("EVENTS no feast, people go hungry")
        clear("feast/")
        refreshNeeds()
        say("feast off", "The feast is called off, because people go hungry. Another time!", isTrial)
        return
    end
    -- In a trial the food stays where it is.
    local drinks = isTrial and math.min(portions, Game.countTable("drink")) or Game.serve("drink", portions)
    local meals = isTrial and math.min(portions, Game.countTable("food")) or Game.serve("food", portions)
    local lift = Plan.feastMood(kind, drinks, meals, portions)
    saved["feast/state"], saved["feast/until"] = "on", saved["feast/at"] + length
    liftMood(lift)
    Core.log(string.format("EVENTS %s begins: %.0f drinks and %.0f meals for %.0f portions, taken=%s, mood %+.1f (%s)", FEAST_NAME[kind], drinks, meals, portions, tostring(not isTrial), lift,
        may("mood") and "used" or "only logged"))
    local isOver = saved.clock >= saved["feast/until"]
    say("feast begins", string.format("The %s %s. %s", FEAST_NAME[kind], isOver and "was last night" or "begins", drinks + meals == 0 and "There was little to put on the table, but people sing anyway."
        or string.format("On the table: %.0f drinks and %.0f good meals.", drinks, meals)), isTrial)
    refreshNeeds()
end

local function sendGuestsHome()
    for _, guest in ipairs(guests) do Game.stopCheering(guest.body) end
    letAllGo(guests)
end

local function endFeast()
    Core.log("EVENTS the feast is over")
    sendGuestsHome()
    meeting = nil
    if saved["feast/kind"] == "wedding" then saved.wedded = saved.clock end
    clear("feast/")
    refreshNeeds()
end

local function freeSlot()
    local taken = {}
    for _, guest in ipairs(guests) do taken[guest.slot] = true end
    for slot = 1, MOST_AT_FEAST do
        if not taken[slot] then return slot end
    end
    return 1
end

local function welcome()
    local guest = borrowNear(meeting)
    if not guest then return end
    guest.slot = freeSlot()
    local angle = guest.slot / MOST_AT_FEAST * 6.283
    guest.spot = { X = meeting.X + math.cos(angle) * RING, Y = meeting.Y + math.sin(angle) * RING, Z = meeting.Z }
    guests[#guests + 1] = guest
end

-- Up to 8 people stand around the fire and clap, when you are there.
local function showGuests()
    if meeting == nil then
        meeting = Core.try(Game.meetingPlace, "place for the feast") or false
        Core.log("EVENTS feast place: " .. (meeting and string.format("%.0f m from you", playerMetres(meeting)) or "none found, so nobody gathers"))
    end
    if not meeting then return end
    local metres = playerMetres(meeting)
    for index = #guests, 1, -1 do
        local guest = guests[index]
        if metres > FAR or not Actors.isUsable(guest.body) then
            Game.stopCheering(guest.body)
            letGo(guests, index)
        elseif not Actors.isBusy(guest.body) then
            if guest.there then
                Game.cheer(guest.body)
            elseif Actors.walk(guest.body, guest.spot) or guest.body.blocked then
                guest.there = true
                Game.face(guest.body, meeting)
            end
        end
    end
    if metres < NEAR and #guests < MOST_AT_FEAST then welcome() end
end

local function feastStep(awake)
    if saved["feast/state"] == "planned" and saved.clock >= saved["feast/at"] then beginFeast(saved["feast/length"] or FEAST_HOURS) end
    if saved["feast/state"] ~= "on" then return end
    if saved.clock >= saved["feast/until"] then endFeast() elseif awake then showGuests() else sendGuestsHome() end
end

---------------------------------------------------------------- weddings and births: read, never hooked
local function married(person, partner, time)
    Core.log(string.format("EVENTS wedding: %s and %s", person.name, partner.name or partner.id))
    for _, id in ipairs({ person.id, partner.id }) do saved["couple/" .. id] = saved.clock + MOOD_HOURS end
    local names = partner.isYou and "You and " .. person.name or person.name .. " and " .. (partner.name or "somebody")
    local isSoon = saved.wedded and saved.clock - saved.wedded < HOURS_BETWEEN_WEDDING_FEASTS
    if saved["feast/at"] or isSoon then say("wedding", names .. " are married!"); return end
    local days = time.exact < 13 and 0 or 1
    planFeast("wedding", untilEvening(time, days), string.format("There is a feast in the village %s: %s are married!", days == 0 and "this evening" or "tomorrow evening", names))
end

-- Somebody we have never seen. A small child whose mother or father we know was born here, anybody else moved in.
local function lookForBirth(person)
    if not saved.counted or person.age >= INFANT or not isOn("birth") or Test.hasFailed("birth") then return end
    local parents, names, isOurs = Game.parents(person.npc) or {}, {}, false
    for _, parent in ipairs(parents) do
        names[#names + 1] = parent.name
        isOurs = isOurs or parent.isYou or saved["wed/" .. parent.id] ~= nil
    end
    if not isOurs then return end
    for _, parent in ipairs(parents) do saved["couple/" .. parent.id] = saved.clock + MOOD_HOURS end
    liftMood(Plan.BIRTH_MOOD)
    Core.log(string.format("EVENTS birth: %s (%s) of %s", person.name, person.id, Plan.join(names)))
    say("birth", string.format("A child is born: %s! The parents are %s. The whole village is glad.", person.name, Plan.join(names)))
end

local function lookForWeddings()
    local time = World.time()
    for _ = 1, WEDDINGS_PER_TICK do
        local person = table.remove(weddings)
        if not person then weddings, saved.counted = nil, 1; return end
        local partner = Core.isValid(person.npc) and Game.partner(person.npc)
        if partner then
            local key = "wed/" .. person.id
            local before = saved[key]
            if before == nil then lookForBirth(person) end
            saved[key] = partner.id == "" and "-" or partner.id
            -- Only somebody we knew as single can have married. Newcomers may bring their partner.
            if before == "-" and partner.id ~= "" and not saved["couple/" .. person.id] and isOn("wedding") then married(person, partner, time) end
        end
    end
end

---------------------------------------------------------------- the calendar
-- The game has an event of its own once a season at most, and each one counts as a card of ours. Its list is read, nothing is hooked.
-- Returns a good or bad card, or nil when nothing new happened.
local function newOwnEvent()
    local own = Game.ownEvents()
    if not own then return nil end
    local names, before, known = table.concat(own.names, " "), saved["own/names"], saved["own/count"] or 0
    saved["own/names"], saved["own/count"] = names, own.count
    if not before then return nil end
    local newest = own.count > known and own.newest or nil
    for _, name in ipairs(own.names) do
        if not newest and name ~= "None" and not (" " .. before .. " "):find(" " .. name .. " ", 1, true) then newest = name end
    end
    if not newest then return nil end
    local good = Game.isGoodEvent(newest)
    Core.log(string.format("EVENTS the game had its own event: %s, good=%s", newest, tostring(good)))
    -- When in doubt it was a bad one, so nothing bad follows.
    return good == true and Plan.GOOD or Plan.BAD
end

local function nextTurn(turn, card)
    saved.turn, saved.turns, saved.last = turn, (saved.turns or 0) + 1, card
end

local function countOwnEvent(turn)
    local card = newOwnEvent()
    if not card then return end
    if card == Plan.BAD then
        if saved["fire/state"] == "sign" then cancelFire("the game had a bad event of its own") end
        Cards.callOff("the game had a bad event of its own")
    end
    saved.deck = Plan.remove(saved.deck or Plan.newDeck(level, math.random), card)
    if saved.turn ~= turn then nextTurn(turn, card) end
    if card == Plan.BAD then saved.last = card end
    Core.log(string.format("EVENTS that was the card of turn %s, %.0f cards left", turn, #saved.deck))
end

-- The bad cards that fit this season. The kind that came last waits behind the others, the rest is mixed.
local function badCards(season)
    local list, mixed, again = Cards.fitting(true, season), {}, nil
    if isOn("fire") and (season == Plan.SUMMER or season == Plan.WINTER) then list[#list + 1] = "fire" end
    while #list > 0 do
        local name = table.remove(list, #list > 1 and math.random(1, #list) or 1)
        if name == saved.lastBad then again = name else mixed[#mixed + 1] = name end
    end
    mixed[#mixed + 1] = again
    return mixed
end

local function isAnyBadOn()
    local any = isOn("fire")
    for season = Plan.SPRING, Plan.WINTER do any = any or #Cards.fitting(true, season) > 0 end
    return any
end

-- Announces the first of them that is possible. Returns its name, or nil.
local function announce(names, time)
    for _, name in ipairs(names) do
        if name == "fire" and planFire(time) or name ~= "fire" and Cards.announce(name, time) then return name end
    end
    return nil
end

local function drawCard(time, turn)
    if time.season ~= Plan.AUTUMN then saved.harvested = nil end
    local people, hungry, areBadOff, bad = count(), isHungry(), not isAnyBadOn(), badCards(time.season)
    local mercy = saved["fire/state"] and "there is a fire already" or Cards.current(true) and "the last one is not over: " .. Cards.current(true)
        or Plan.mercy({ turns = saved.turns or 0, last = saved.last, people = people, hungry = hungry, damaged = #keys("hurt/") > 0 })
        or #bad == 0 and "none of them fits this season"
    local isHarvest = time.season == Plan.AUTUMN and not saved.harvested and isOn("feast") and people >= LEAST_GUESTS and not hungry and not saved["feast/at"]
    local card, deck = Plan.draw(saved.deck, level, { bad = areBadOff or not mercy, feast = isHarvest }, math.random)
    local what = "quiet"
    if card == Plan.BAD and areBadOff then
        card, what = Plan.QUIET, "quiet, all bad events are switched off"
    elseif card == Plan.BAD then
        saved.lastBad = announce(bad, time) or saved.lastBad
        what = saved["fire/state"] and "fire" or Cards.current(true)
        if not what then card, deck, what = Plan.QUIET, deck .. Plan.BAD, "quiet, no building can burn and nothing else can happen here, so the card goes back" end
    elseif card == Plan.GOOD and isHarvest then
        what, saved.harvested = "harvest feast", 1
        planFeast("harvest", untilEvening(time, 2), "The harvest is in. In two days, in the evening, there is a feast in the village. Ale and good food would be nice.")
    elseif card == Plan.GOOD then
        what = not Cards.current(false) and announce(Cards.fitting(false, time.season), time) or "quiet, no good event fits now"
    end
    saved.deck = deck
    nextTurn(turn, card)
    Core.log(string.format("EVENTS turn %s (number %.0f, %s): %s. Bad cards %s. %.0f cards left", turn, saved.turns, level, what, mercy and "wait, " .. mercy or "are allowed", #deck))
    refreshNeeds()
end

local function calendarStep(awake, time)
    -- The game's own event comes with the new season, so it is read first. Ours wait until you are up.
    if not awake or time.exact < MORNING or time.exact >= LATEST or People.round == 0 then return end
    local turn = Plan.turn(time.day, time.season, Game.daysPerSeason())
    if saved.turn == turn then return end
    countOwnEvent(turn)
    if saved.turn ~= turn then drawCard(time, turn) end
end

---------------------------------------------------------------- what single villagers feel, asked by influence.lua
local function mood(person)
    if not may("mood") then return 0 end
    local all = (saved["mood/until"] or 0) > saved.clock and saved["mood/all"] or 0
    return all + ((saved["couple/" .. person.id] or 0) > saved.clock and Plan.COUPLE_MOOD or 0)
end

-- What events_cards.lua needs from here.
local function tools()
    return { saved = saved, say = say, may = may, hasFailed = Test.hasFailed, isOn = isOn, keys = keys, clear = clear, count = count, isHungry = isHungry, hurt = hurt,
        refresh = refreshNeeds, putBack = function(card) saved.deck, saved.last = (saved.deck or "") .. card, Plan.QUIET end }
end

local function forgetOld()
    for _, key in ipairs(keys("couple/")) do
        if saved[key] <= saved.clock then saved[key] = nil end
    end
    if People.round == 0 then return end
    for _, key in ipairs(keys("wed/")) do
        if not People.all()[key:sub(5, #key)] then saved[key] = nil end
    end
end

---------------------------------------------------------------- called by main.lua
local function passed(now)
    local last = lastTime
    lastTime = { exact = now.exact, day = now.day, season = now.season }
    if not last then return 0 end
    local days = now.season ~= last.season and 1 or now.day - last.day
    return math.max(0, math.min(now.exact - last.exact + 24 * days, 48))
end

local function step()
    local time = World.time()
    if not time then return end
    local hours = passed(time)
    if hours == 0 then return end -- the game is paused
    Test.tick()
    saved.clock = saved.clock + hours
    local awake = hours <= SKIPPED
    fireStep(hours, awake, time)
    feastStep(awake)
    if mode == "test" or Test.isRunning() then return end
    Cards.step(awake, time)
    calendarStep(awake, time)
end

-- The test plays both events at once, without a sign and without waiting two days.
local rehearsal = {
    fire = function(target)
        if saved["fire/state"] then return end
        clear("said/")
        target = Game.target(target.building)
        if target then startFire(target) end
    end,
    feast = function()
        if saved["feast/at"] then return end
        clear("said/")
        planFeast("harvest", 0, "A short harvest feast, go to the campfire.")
        saved["feast/length"] = REHEARSAL_HOURS
    end,
    busy = function() return saved["fire/state"] == "burning" or saved["feast/at"] ~= nil end,
}

-- After Ctrl+R in the middle of something.
local function tidyUp()
    if session.effects then Game.putOutLeftovers() end
    for _, npc in ipairs(next(session) and World.villagers() or {}) do
        local id = Core.try(function() return npc.ID:ToString() end)
        if id and session["body/" .. id] then Actors.wakeUp(npc) end
    end
    for key in pairs(session) do session[key] = nil end
    Core.save("events_session")
end

local function hurtParts()
    local list = {}
    for _, key in ipairs(keys("hurt/")) do
        local id, index = key:match("^hurt/(.+)/(%d+)$")
        local building = Game.building(id)
        local actor = building and Game.part(building, tonumber(index))
        list[#list + 1] = { wanted = saved[key], is = actor and Game.condition(actor) or nil }
    end
    return list
end

function Events.worldLoaded()
    saved = Core.village("events")
    saved.clock = saved.clock or 0
    lastTime, ticks, weddings, recheck = nil, 0, nil, true
    burning, crew, lights, water, guests, meeting = nil, {}, {}, nil, {}, nil
    tidyUp()
    Cards.worldLoaded(tools())
    Influence.join("events", { mood = mood, speed = Cards.speed })
    Test.worldLoaded(rehearsal, hurtParts(), mode == "test")
    refreshNeeds()
    Core.log(string.format("EVENTS mode %s, level %s, fire=%s feast=%s wedding=%s, damage=%s flames=%s mood=%s, turn %s, %s", mode, level, tostring(isOn("fire")), tostring(isOn("feast")),
        tostring(isOn("wedding")), tostring(mayDamage()), tostring(may("flames")), tostring(may("mood")), tostring(saved.turn), Events.summary()))
end

function Events.newHour(time)
    if not weddings and People.round > 0 then
        weddings = {}
        for _, person in pairs(People.all()) do weddings[#weddings + 1] = person end
    end
    forgetOld()
    -- An event of the game that comes later in the turn counts as well.
    if saved.turn and mode ~= "test" then countOwnEvent(Plan.turn(time.day, time.season, Game.daysPerSeason())) end
    if mode ~= "test" and not Test.isRunning() then Cards.newHour(time) end
    if saved["feast/at"] or saved["fire/state"] or saved.repairing or Cards.current(true) then refreshNeeds() end
end

function Events.tick()
    Influence.tick("events")
    if weddings then lookForWeddings() end
    ticks = ticks + 1
    if ticks < TICKS_PER_STEP then return end
    ticks = 0
    step()
end

-- Nobody stays borrowed, no flames stay, the mood goes back. Burnt parts stay until they are repaired, like any damage in the game.
function Events.stop()
    letAllGo(crew)
    sendGuestsHome()
    putOutLights()
    Test.stop()
    Cards.stop()
    Repairs.onFire = nil
    Demand.set("repairs", {}, false)
    Demand.set("feast", {}, false)
    Influence.leave("events")
end

-- The short test, for a trial of all modules one after the other. It works in every events_mode, damages two parts and repairs them again.
function Events.startTest()
    Test.start()
end

-- nil while it is running or was never started, then "passed" or "failed: why".
function Events.testResult()
    return Test.result()
end

function Events.summary()
    local parts, hurt = {}, #keys("hurt/")
    if saved["fire/state"] == "burning" then parts[1] = "The " .. saved["fire/title"] .. " is on fire!"
    elseif saved["fire/state"] then parts[1] = "A fire starts easily these days." end
    if saved["feast/state"] == "planned" then parts[#parts + 1] = string.format("The %s is %s.", FEAST_NAME[saved["feast/kind"]], Plan.when(saved["feast/at"] - saved.clock)) end
    if hurt > 0 then parts[#parts + 1] = string.format("%.0f damaged parts to repair.", hurt) end
    local cards = Cards.summary()
    if cards ~= "" then parts[#parts + 1] = cards end
    return #parts > 0 and table.concat(parts, " ") or "Nothing special is going on."
end

return Events
