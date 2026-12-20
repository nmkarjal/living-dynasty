-- Events, the cards besides fire and feast: storm, failed harvest, harsh winter, fever, good year and mild winter.
--
-- One bad and one good card at a time. Each has a sign, then it runs, then it is over. Everything is kept in the save under "bad/" or "good/":
-- card, state (sign or on), season (of the sign), at (when it may begin), until, counted (worked off so far), sum (what it cost or brought).
-- Crops and firewood are only taken from or put into the storage, the fields themselves are never touched.
local Core = require("core")
local World = require("world")
local Demand = require("demand")
local People = require("people")
local Winter = require("hardtimes_plan")
local Plan = require("events_plan")
local Game = require("events_game")

local Cards = {}

local MORNING, LATEST = 8, 19
local SIGN_HOURS, SIGN_EXTRA = 24, 6 -- a bad card comes this long after its sign, at the earliest
local COLD_HOURS, FEVER_HOURS, CURED_AFTER = 120, 72, 24
local MOST_HOURS = 24 -- worked off at once
local TRIES = 30 -- so many buildings a storm looks at
local FERTILIZER, RESERVE_DAYS, EXTRA_DAYS = 10, 1, 2.5
local GROWN_UP = 16
local BAD, GOOD = "bad/", "good/"
local SPRING, SUMMER, AUTUMN, WINTER = Plan.SPRING, Plan.SUMMER, Plan.AUTUMN, Plan.WINTER

local E, saved -- what events.lua lends us (see Cards.worldLoaded), and its part of the save

---------------------------------------------------------------- storm: one building per step
local function stormStep(slot, isTrial)
    if saved[slot .. "left"] <= 0 or saved[slot .. "tries"] <= 0 then return true end
    saved[slot .. "tries"] = saved[slot .. "tries"] - 1
    local buildings = World.buildings()
    local target = #buildings > 0 and Game.roofs(buildings[math.random(1, #buildings)])
    if not target or saved[slot .. "hit/" .. target.id] or #E.keys("hurt/" .. target.id .. "/") > 0 then return false end
    saved[slot .. "hit/" .. target.id], saved[slot .. "left"] = target.title, saved[slot .. "left"] - 1
    for number = 1, Plan.tornRoofs(#target.parts, math.random) do
        local part = table.remove(target.parts, math.random(1, #target.parts))
        if isTrial or E.hurt(target, part.index, part.actor, Plan.condition(number)) then saved[slot .. "sum"] = saved[slot .. "sum"] + 1 end
    end
    Game.refresh(target.building)
    return false
end

local function stormText(slot, isTrial)
    local titles, parts = {}, saved[slot .. "sum"]
    for _, key in ipairs(E.keys(slot .. "hit/")) do titles[#titles + 1] = saved[key] end
    if parts == 0 then return isTrial and "a storm would have passed without damage." or "The storm is over. All the roofs held." end
    return string.format(isTrial and "a storm would have torn %.0f %s off the roofs of the %s." or "A storm! It tore %.0f %s off the roofs of the %s. Nobody is hurt.",
        parts, parts == 1 and "piece" or "pieces", Plan.join(titles))
end

---------------------------------------------------------------- crops: a share of what arrives in the storage
-- Counted from the highest number seen, so nothing is lost or won by taking something out and putting it back.
local function rememberCrops(slot)
    for _, crop in ipairs(Game.CROPS) do saved[slot .. "seen/" .. crop] = World.stock(crop) end
end

local function harvest(slot, share, isGood, isTrial)
    for _, crop in ipairs(Game.CROPS) do
        local seen, part, now = slot .. "seen/" .. crop, slot .. "part/" .. crop, World.stock(crop)
        local came = now - (saved[seen] or now)
        if came > 0 then
            local pieces, rest = Plan.whole(came * share + (saved[part] or 0))
            local done = pieces
            if not isTrial and pieces > 0 then done = isGood and Game.give(crop, pieces) or not isGood and World.takeFromStorage(crop, pieces) or 0 end
            saved[part], saved[slot .. "sum"] = rest, saved[slot .. "sum"] + done
            saved[seen] = World.stock(crop)
            Core.log(string.format("EVENTS %s: %.0f %s came in, %.0f of %.0f %s%s", saved[slot .. "card"], came, crop, done, pieces, isGood and "added" or "lost", isTrial and " (only a trial)" or ""))
        end
    end
end

---------------------------------------------------------------- firewood
local function firewoodPerDay()
    local value = Game.firewoodValue()
    return value and Plan.firewood(E.count(), Winter.daily("firewood", WINTER), value)
end

-- A harsh winter takes more, but always leaves enough for a day. A mild one gives some back.
local function burn(slot, share, isMild, isTrial)
    local hours = math.min(MOST_HOURS, saved.clock - saved[slot .. "counted"])
    local daily = firewoodPerDay()
    if not daily or hours <= 0 then return end
    local pieces, rest = Plan.whole(daily * hours / 24 * share + (saved[slot .. "part"] or 0))
    local done = isMild and pieces or math.max(0, math.min(pieces, math.floor(World.stock("Firewood") - daily * RESERVE_DAYS)))
    if not isTrial and done > 0 then done = isMild and Game.give("Firewood", done) or not isMild and World.takeFromStorage("Firewood", done) or 0 end
    saved[slot .. "part"], saved[slot .. "sum"] = rest, saved[slot .. "sum"] + done
    if pieces > 0 then
        Core.log(string.format("EVENTS %s: %.1f hours, %.0f of %.0f firewood %s%s", saved[slot .. "card"], hours, done, pieces, isMild and "saved" or "burnt", isTrial and " (only a trial)" or ""))
    end
end

---------------------------------------------------------------- fever
local function fallSick(slot)
    local healthy, names = {}, {}
    for _, person in pairs(People.all()) do
        if person.age >= GROWN_UP then healthy[#healthy + 1] = person end
    end
    table.sort(healthy, function(a, b) return a.id < b.id end)
    for _ = 1, math.min(#healthy, Plan.sick((E.count()))) do
        local person = table.remove(healthy, math.random(1, #healthy))
        saved["sick/" .. person.id], names[#names + 1] = saved[slot .. "until"], person.name
    end
    local others = #names - 2
    if others > 1 then names = { names[1], names[2], string.format("%.0f others", others) } end
    saved[slot .. "names"] = Plan.join(names)
end

-- One portion an hour. Whoever gets some is well again a day later.
local function treat(slot, isTrial)
    if isTrial then return end
    for _, key in ipairs(E.keys("sick/")) do
        if saved[key] - saved.clock > CURED_AFTER then
            local medicine = Game.takeMedicine()
            if not medicine then return end
            saved[key], saved[slot .. "sum"] = saved.clock + CURED_AFTER, saved[slot .. "sum"] + 1
            Core.log(string.format("EVENTS fever: %s gets %s", key:sub(6, #key), medicine))
            return
        end
    end
end

---------------------------------------------------------------- the cards
-- signs = in which seasons it can be drawn, runs = the season in which it happens (none: a day after the sign). needs = what must have passed the test.
-- wants = what the village should make after the sign. step (once a second) returns true when it is over, hour works once an hour.
local ORDER = { "storm", "failed_harvest", "harsh_winter", "fever", "good_year", "mild_winter" }
local CARDS = {
    storm = { slot = BAD, signs = { [SPRING] = true, [AUTUMN] = true }, needs = { "damage", "repair", "storm" },
        sign = "The wind is getting up and the sky looks bad. A storm may come tomorrow.", what = "storm", helps = "Logs and straw in storage, and builders for the repairs.",
        possible = function() return #World.buildings() > 0 end,
        begin = function(slot) saved[slot .. "left"], saved[slot .. "tries"] = Plan.storm(#World.buildings(), math.random), TRIES end,
        step = stormStep, over = stormText },
    failed_harvest = { slot = BAD, signs = { [SUMMER] = true }, runs = AUTUMN, needs = { "take" },
        sign = "It hasn't rained for weeks and the fields look thin. The harvest in autumn may be poor.", what = "poor harvest",
        helps = "A Well and 10 fertilizer in storage by autumn save half of it. Hunters and fishers fill the gap.",
        possible = function() return Game.has("FarmShed") end,
        wants = function() return Game.has("Barn") and { Fertilizer = FERTILIZER } or {} end,
        begin = function(slot)
            saved[slot .. "share"] = Game.has("Well") and World.stock("Fertilizer") >= FERTILIZER and Plan.CARED_FOR or Plan.LESS_CROPS
            rememberCrops(slot)
        end,
        begun = function(slot) return string.format("The harvest is poor: %.0f%% of what comes in from the fields this autumn is lost.", saved[slot .. "share"] * 100) end,
        hour = function(slot, isTrial) harvest(slot, saved[slot .. "share"], false, isTrial) end,
        over = function(slot) return string.format("The poor harvest is over. It cost the village %.0f crops.", saved[slot .. "sum"]) end },
    harsh_winter = { slot = BAD, signs = { [AUTUMN] = true }, runs = WINTER, hours = COLD_HOURS, needs = { "take" },
        sign = "The birds leave early this year. It may be a hard winter, so lay in firewood.", what = "hard winter", helps = "More work on firewood in a Woodshed.",
        possible = function() return Game.has("Woodshed") and Game.firewoodValue() ~= nil end,
        wants = function() return { Firewood = math.ceil((firewoodPerDay() or 0) * EXTRA_DAYS) } end,
        begun = function() return "It is bitterly cold. For five days the village burns half again as much firewood." end,
        hour = function(slot, isTrial) burn(slot, Plan.MORE_WOOD, false, isTrial) end,
        over = function(slot) return string.format("The worst of the cold is over. It cost %.0f extra firewood.", saved[slot .. "sum"]) end },
    fever = { slot = BAD, signs = { [WINTER] = true, [SPRING] = true }, hours = FEVER_HOURS, needs = { "speed" },
        sign = "They have the fever in the next village.", what = "fever", helps = "Medicine from an Herbalist's Hut in storage. Whoever gets some is well a day later.",
        possible = function() return next(People.all()) ~= nil end,
        wants = function() return Game.has("HerbalistsHut") and { [Game.MEDICINE[1]] = Plan.sick((E.count())) } or {} end,
        begin = fallSick,
        begun = function(slot) return string.format("The fever is here. %s work slowly for three days. Nobody dies of it.", saved[slot .. "names"]) end,
        hour = treat,
        over = function() return "The fever is over, everybody is well again." end },
    good_year = { slot = GOOD, signs = { [SUMMER] = true, [AUTUMN] = true }, runs = AUTUMN, needs = { "give" },
        sign = "Sun and rain in turns: the fields look better than they have for years.", possible = function() return Game.has("FarmShed") end,
        begin = rememberCrops,
        begun = function() return "What a harvest! The fields give a fifth more than usual this autumn." end,
        hour = function(slot, isTrial) harvest(slot, Plan.MORE_CROPS, true, isTrial) end,
        over = function(slot) return string.format("The good harvest is in. It brought %.0f extra crops.", saved[slot .. "sum"]) end },
    mild_winter = { slot = GOOD, signs = { [WINTER] = true }, runs = WINTER, needs = { "give" },
        possible = function() return Game.has("Woodshed") and Game.firewoodValue() ~= nil end,
        begun = function() return "It is a mild winter. The village needs a quarter less firewood until spring." end,
        hour = function(slot, isTrial) burn(slot, Plan.LESS_WOOD, true, isTrial) end,
        over = function(slot) return string.format("The mild winter is over. It saved %.0f firewood.", saved[slot .. "sum"]) end },
}

local function nameIn(slot)
    return saved[slot .. "card"]
end

local function isTrial(name)
    for _, what in ipairs(CARDS[name].needs) do
        if not E.may(what) then return true end
    end
    return false
end

local function setWishes(isNew)
    local name = nameIn(BAD)
    local items = name and saved[BAD .. "state"] == "sign" and CARDS[name].wants and not isTrial(name) and CARDS[name].wants() or {}
    Demand.set("weather", items, isNew == true and next(items) ~= nil)
end

local function forget(slot)
    E.clear(slot)
    if slot == BAD then E.clear("sick/") end
    setWishes()
    E.refresh(true)
end

---------------------------------------------------------------- from the sign to the end
local function finish(slot, reason)
    local name = nameIn(slot)
    local text, trial = CARDS[name].over(slot, isTrial(name)), isTrial(name)
    Core.log(string.format("EVENTS %s is over (%s), trial=%s", name, reason, tostring(trial)))
    forget(slot)
    if slot == BAD then saved.last = Plan.BAD end -- so the next one doesn't follow right away
    E.say(name .. " over", text, trial)
end

-- It doesn't happen. A bad card goes back into the deck.
local function cancel(slot, reason)
    Core.log(string.format("EVENTS no %s: %s. The card goes back", nameIn(slot), reason))
    forget(slot)
    E.putBack(slot == BAD and Plan.BAD or Plan.GOOD)
end

local function begin(slot)
    local name = nameIn(slot)
    local card = CARDS[name]
    saved[slot .. "state"], saved[slot .. "counted"], saved[slot .. "sum"] = "on", saved.clock, 0
    saved[slot .. "until"] = card.hours and saved.clock + card.hours or nil
    if card.begin then card.begin(slot) end
    Core.log(string.format("EVENTS %s begins, trial=%s", name, tostring(isTrial(name))))
    setWishes()
    if card.begun then E.say(name, card.begun(slot), isTrial(name)) end
    -- A village you helped may send bread. Fires and empty storages they notice by themselves.
    if name == "failed_harvest" and not isTrial(name) and Core.enabled("neighbours") then
        Core.try(function() require("neighbours").badEvent("hunger") end, "tell the neighbours")
    end
    E.refresh()
end

-- Nothing starts while you sleep, and nothing bad while people go hungry.
local function wait(slot, awake, time)
    local card, isSignSeason = CARDS[nameIn(slot)], time.season == saved[slot .. "season"]
    if time.season ~= (card.runs or saved[slot .. "season"]) then
        if not isSignSeason then cancel(slot, "the season is over") end
        return
    end
    if saved.clock < saved[slot .. "at"] or not awake or time.exact < MORNING or time.exact >= LATEST or People.round == 0 then return end
    if slot == BAD and E.isHungry() then cancel(slot, "people go hungry"); return end
    begin(slot)
end

---------------------------------------------------------------- called by events.lua
-- tools = { saved, say, may, hasFailed, isOn, keys, clear, count, isHungry, hurt, refresh, putBack }
function Cards.worldLoaded(tools)
    E, saved = tools, tools.saved
    for _, slot in ipairs({ BAD, GOOD }) do
        -- A card of another version of the mod.
        if nameIn(slot) and not CARDS[nameIn(slot)] then E.clear(slot) end
    end
    setWishes()
end

-- The cards that could be drawn now.
function Cards.fitting(isBad, season)
    local list = {}
    for _, name in ipairs(ORDER) do
        local card, works = CARDS[name], E.isOn(name)
        for _, what in ipairs(card.needs) do works = works and not E.hasFailed(what) end
        if works and card.signs[season] and (card.slot == BAD) == isBad then list[#list + 1] = name end
    end
    return list
end

-- The bad or good card that is announced or going on.
function Cards.current(isBad)
    return nameIn(isBad and BAD or GOOD)
end

-- Returns false when it can't happen in this village.
function Cards.announce(name, time)
    local card = CARDS[name]
    local slot = card.slot
    if nameIn(slot) or not Core.try(card.possible, "is " .. name .. " possible") then return false end
    E.clear(slot)
    local hours = slot == BAD and SIGN_HOURS + math.random(0, SIGN_EXTRA) or 0
    saved[slot .. "card"], saved[slot .. "state"], saved[slot .. "season"], saved[slot .. "at"] = name, "sign", time.season, saved.clock + hours
    Core.log(string.format("EVENTS %s announced, at the earliest in %.0f hours, trial=%s", name, hours, tostring(isTrial(name))))
    setWishes(true)
    -- A good card that begins right away needs no sign.
    if card.sign and (slot == BAD or time.season ~= card.runs) then E.say(name .. " sign", card.sign, isTrial(name)) end
    return true
end

function Cards.callOff(reason)
    if saved[BAD .. "state"] == "sign" then cancel(BAD, reason) end
end

function Cards.step(awake, time)
    for _, slot in ipairs({ BAD, GOOD }) do
        local name = nameIn(slot)
        if name and saved[slot .. "state"] == "sign" then
            wait(slot, awake, time)
        elseif name and CARDS[name].step and CARDS[name].step(slot, isTrial(name)) then
            finish(slot, "done")
        end
    end
end

function Cards.newHour(time)
    for _, slot in ipairs({ BAD, GOOD }) do
        local name = nameIn(slot)
        local card = name and saved[slot .. "state"] == "on" and CARDS[name]
        if card and card.runs and time.season ~= card.runs then
            finish(slot, "the season is over")
        elseif card and saved[slot .. "until"] and saved.clock >= saved[slot .. "until"] then
            finish(slot, "its time is over")
        elseif card and slot == BAD and E.isHungry() then
            finish(slot, "people go hungry")
        elseif card and card.hour then
            card.hour(slot, isTrial(name))
            saved[slot .. "counted"] = saved.clock
        end
    end
    if saved[BAD .. "state"] == "sign" then setWishes() end -- the village grows
end

-- How fast somebody works, asked by influence.lua.
function Cards.speed(person)
    return E.may("speed") and (saved["sick/" .. person.id] or 0) > saved.clock and Plan.FEVER_SPEED or 1
end

-- One entry for the needs page, or nil.
function Cards.need()
    local name = nameIn(BAD)
    local card = name and CARDS[name]
    if not card then return nil end
    local isOn = saved[BAD .. "state"] == "on"
    return { what = card.what, bad = isOn and 2 or 1, why = isOn and card.begun and card.begun(BAD) or card.sign, helps = card.helps }
end

function Cards.summary()
    local parts = {}
    for _, slot in ipairs({ BAD, GOOD }) do
        if nameIn(slot) then parts[#parts + 1] = string.format("%s %s.", (nameIn(slot):gsub("_", " ")), saved[slot .. "state"] == "on" and "is going on" or "is coming") end
    end
    return table.concat(parts, " ")
end

function Cards.stop()
    Demand.set("weather", {}, false)
end

return Cards
