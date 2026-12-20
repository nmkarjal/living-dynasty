-- Villagers talk to each other: a few lines of text in the game's own chatter list, with the speakers' names.
--
-- A conversation starts after one of the game's own barks, between two people in one of the game's silent talks, or between two who sit next
-- to each other. The words are a list of hand-written conversations, picked by who they are and what is going on. It is only for show:
-- nobody moves, works or feels different.
local Core = require("core")
local World = require("world")
local Plan = require("talk_plan")
local Game = require("talk_game")

local Talk = { name = "Conversations" }

local SECOND = 5 -- ticks
local AHEAD, HERE, START, REPLY, TOO_FAR = 40, 15, 9, 6, 20 -- metres: people are looked at, these first, a talk begins, somebody answers a bark, you walked away
local TOGETHER, APART = 2, 8 -- metres between two people: they are a pair, they can't hear each other any more
local LOOKED_AT, CENSUS = 10, 5 -- people per tick
local LIST_AGE = 20 * SECOND
local PAUSE = math.max(5, Core.number("talk_pause", 30)) * SECOND
local PAIR_REST = 110 * SECOND -- about an hour in the game
local BARK_IS_OLD = 10 * SECOND
local NEWS_HOURS, MOST_NEWS = 72, 5
local LONGEST_BARK = 200 -- characters

-- Barks somebody can answer. The others are for you, from quests, or only noises.
local ANSWERED = { NPCChatter_Status = true, NPCChatter_Situational = true, NPCChatter_Work = true, NPCChatter_Generic = true, NPCChatter_Sesonal = true, NPCChatter_Family = true }
local NOT_ANSWERED = { Universal_11 = true } -- not family friendly

-- Belongs to the save: number (conversations so far), clock (hours), rel/<pair> = score, sore/<pair> = until when, own/<position> = the number of
-- the conversation in which that hand-written one was last heard, news/<clock>_<n> = "<flag>|<text>", tax
local saved = {}

local now, lastTime = 0, nil
local people, position, listedAt = {}, 1, nil
local near, pairsNear = {}, {} -- by villager ID and by pair
local playing, screen, quietUntil = nil, {}, 0
local bark = nil
local restUntil = {} -- by villager ID and by pair
local facts = nil
local everyone, finished, census, sites = nil, nil, nil, nil
local summary = { talks = 0, early = 0 }

---------------------------------------------------------------- what is going on in the village
local function ask(file, fn)
    local ok, module = pcall(require, file)
    if not ok or not module or not module[fn] then return nil end
    return Core.try(function() return module[fn]() end, "ask " .. file)
end

local NEWS_FLAGS = { newcomer = true, birth = true, building = true, tax = true }

local function addNews(flag, text)
    Core.log("TALK news: " .. text)
    saved["news/" .. saved.clock .. "_" .. Plan.hash(text)] = flag .. "|" .. text
    facts = nil
end

local function readNews(list)
    local news = {}
    for key, value in pairs(saved) do
        local clock = key:match("^news/(%d+)_")
        if clock and saved.clock - tonumber(clock) > NEWS_HOURS then
            saved[key] = nil
        elseif clock then
            local flag, text = value:match("^(%w+)|(.*)$")
            if flag and NEWS_FLAGS[flag] then news[#news + 1] = { clock = tonumber(clock), flag = flag, text = text } end
        end
    end
    table.sort(news, function(a, b)
        if a.clock ~= b.clock then return a.clock > b.clock end
        return a.text < b.text
    end)
    for index, entry in ipairs(news) do
        if index <= MOST_NEWS then list[#list + 1] = entry end
    end
end

-- Which of food, water and firewood is running out, and whether the village eats the same every day. Only the flag matters: it picks the conversation.
local function readShortages(list)
    for _, need in ipairs(ask("hardtimes", "needs") or {}) do
        if (need.what == "food" or need.what == "water" or need.what == "firewood") and need.bad >= 2 then
            list[#list + 1] = { flag = need.what }
        elseif need.what == "variety" then
            list[#list + 1] = { flag = "plain" }
        end
    end
end
local function villageFacts()
    if not facts then
        facts = {}
        readShortages(facts)
        readNews(facts)
        -- What somebody bought for their home lately, or is saving for.
        for _, file in ipairs({ "furnishing", "neighbours", "merchants", "visitors" }) do
            for _, fact in ipairs(Core.enabled(file) and ask(file, "facts") or {}) do facts[#facts + 1] = { flag = fact.flag } end
        end
    end
    return facts
end

---------------------------------------------------------------- who is near you and what are they doing
local function lookAt(npc)
    if not Core.isValid(npc) then return end
    local metres = World.metersToPlayer(npc)
    if metres > AHEAD then return end
    local id, place = Game.id(npc), World.place(npc)
    if not id or not place then return end
    local before, what = near[id], Game.look(npc)
    local isStill = before ~= nil and World.metres(before.place, place) < 0.5
    near[id] = { id = id, npc = npc, metres = metres, place = place, isStill = isStill, isFree = what.isFree, isTalking = what.isTalking,
        isSitting = what.isSitting or isStill and before.isSitting, seenAt = now }
end

local function pairUp(list, kind)
    local taken = {}
    for index, a in ipairs(list) do
        local best, bestMetres = nil, TOGETHER
        for other = index + 1, #list do
            local b = list[other]
            local metres = World.metres(a.place, b.place)
            if not taken[a.id] and not taken[b.id] and metres < bestMetres then best, bestMetres = b, metres end
        end
        if best then
            taken[a.id], taken[best.id] = true, true
            local key = Plan.key(a.id, best.id)
            local pair = pairsNear[key] or { key = key }
            pair.a, pair.b, pair.kind, pair.metres, pair.seenAt = a, best, kind, math.min(a.metres, best.metres), now
            pairsNear[key] = pair
        end
    end
end

local function findPairs()
    local started = listedAt.passAt
    for id, person in pairs(near) do
        if person.seenAt < started then near[id] = nil end
    end
    local talking, sitting = {}, {}
    for _, person in pairs(near) do
        if person.isFree and person.isTalking then talking[#talking + 1] = person
        elseif person.isFree and person.isSitting then sitting[#sitting + 1] = person end
    end
    for _, list in ipairs({ talking, sitting }) do table.sort(list, function(a, b) return a.id < b.id end) end
    pairUp(talking, "talk")
    pairUp(sitting, "sit")
    for key, pair in pairs(pairsNear) do
        if pair.seenAt < now then pairsNear[key] = nil end
    end
end

-- Goes through everybody, a few per tick.
local function scan()
    if not listedAt or position > #people and now - listedAt.at > LIST_AGE then
        people, position, listedAt = World.villagers(), 1, { at = now, passAt = now }
    elseif position > #people then
        if now - listedAt.passAt < SECOND then return end -- a small village doesn't need to be looked at all the time
        position, listedAt.passAt = 1, now
    end
    for _ = 1, LOOKED_AT do
        local npc = people[position]
        if npc then lookAt(npc) end
        position = position + 1
    end
    if position > #people then findPairs() end
end

---------------------------------------------------------------- two people and what stands between them
local function scoreOf(a, b)
    return saved["rel/" .. Plan.key(a.id, b.id)] or Plan.firstScore(a, b)
end

local function newTalk(a, b, kind, heard)
    local one, two, time = Game.person(a.npc), Game.person(b.npc), World.time()
    if not one or not two or not time or one.age < Plan.GROWN or two.age < Plan.GROWN then return nil end
    local score = scoreOf(one, two)
    local isSore = (saved["sore/" .. Plan.key(one.id, two.id)] or 0) > saved.clock
    local talk = { a = one, b = two, kind = kind, score = score, time = time, wet = Game.isWet(), facts = villageFacts() }
    if heard then talk.opener, talk.openerKey = heard.text, heard.key end
    talk.bond = Plan.bond(one, two, score, isSore)
    return talk
end

local function withPrefix(prefix)
    local found = {}
    for key, value in pairs(saved) do
        if key:sub(1, #prefix) == prefix then found[key:sub(#prefix + 1)] = value end
    end
    return found
end

-- Who should talk first: those around you, and of them the ones who have not talked for the longest time.
local function isBetter(pair, other)
    local isHere, isOtherHere = pair.metres <= HERE, other.metres <= HERE
    if isHere ~= isOtherHere then return isHere end
    local last, otherLast = restUntil[pair.key] or 0, restUntil[other.key] or 0
    if isHere and last ~= otherLast then return last < otherLast end
    return pair.metres < other.metres
end

---------------------------------------------------------------- barks
local function findListener(speaker)
    local best, bestMetres = nil, REPLY
    for id, person in pairs(near) do
        local metres = World.metres(speaker.place, person.place)
        if id ~= speaker.id and person.isFree and (person.isStill or person.isSitting) and metres < bestMetres and (restUntil[id] or 0) < now then best, bestMetres = person, metres end
    end
    return best
end

local function hear(sound)
    local id = Game.id(sound.npc)
    local speaker = id and near[id]
    if not speaker or speaker.metres > START then return end
    local key = sound.key:match("^([A-Za-z]+_%d+)") or sound.key
    if not ANSWERED[sound.source] or sound.isQuest or sound.key:find("T[MF]$") or NOT_ANSWERED[key] or not Plan.isFine(Plan.plain(sound.text), LONGEST_BARK) then
        -- Whoever talks to you, or takes part in one of the game's own dialogues, is left alone for a while.
        restUntil[id] = now + 15 * SECOND
        return
    end
    if playing or now < quietUntil or bark or not speaker.isFree then return end
    local place = World.place(speaker.npc)
    if place then speaker.place = place end
    local listener = findListener(speaker)
    local talk = listener and newTalk(speaker, listener, "bark", { text = Plan.plain(sound.text), key = key })
    if not talk then return end
    bark = { a = speaker, b = listener, at = now, kind = "bark", talk = talk, key = Plan.key(speaker.id, listener.id) }
end

---------------------------------------------------------------- lines on the screen
local function put(person, text)
    local widget = Core.try(function() return Game.add(person.npc, person.name, text) end, "show a line")
    if not widget then return end
    screen[#screen + 1] = { widget = widget, npc = person.npc, untilTick = now + math.floor(Plan.stays(text) * SECOND) }
end

local function refresh()
    if #screen == 0 or now % 2 ~= 0 then return end
    local left = {}
    for _, line in ipairs(screen) do
        local metres = Core.isValid(line.npc) and World.metersToPlayer(line.npc) or TOO_FAR
        if now >= line.untilTick then
            Game.remove(line.widget)
        elseif Game.show(line.widget, Plan.opacity(metres)) then
            left[#left + 1] = line
        end
    end
    screen = left
end

---------------------------------------------------------------- one conversation
local function finish(reason)
    local talk, shown = playing.talk, playing.index
    local key = Plan.key(talk.a.id, talk.b.id)
    restUntil[key], restUntil[talk.b.id] = now + PAIR_REST, now + PAIR_REST
    quietUntil = now + PAUSE
    if shown > 0 then
        local said = {}
        for index = 1, shown do said[index] = talk[playing.lines[index].who].name .. ": " .. playing.lines[index].text end
        Core.log(string.format("TALK %.0f (%s, %s, score %.0f, hand-written %s%s)%s %s", saved.number, talk.kind, talk.bond, talk.score, playing.own,
            talk.openerKey and " after " .. talk.openerKey or "", reason and " " .. reason .. ":" or "", table.concat(said, " / ")))
        saved.number = saved.number + 1
        saved["own/" .. playing.own] = saved.number
        local score, isQuarrel = Plan.afterTalk(talk.score, talk.bond, talk.a, talk.b, Plan.hash(key .. saved.number))
        saved["rel/" .. key] = score
        if isQuarrel then saved["sore/" .. key] = saved.clock + 24 end
        summary.talks = summary.talks + 1
        if reason then summary.early = summary.early + 1 end
        Core.saveVillage("talk")
    end
    playing = nil
end

-- "a" or "b" when one of the two has left, "both" when a goodbye makes no sense any more.
local function whoLeft()
    local talk, places = playing.talk, {}
    for _, who in ipairs({ "a", "b" }) do
        places[who] = Core.isValid(talk[who].npc) and World.place(talk[who].npc)
        if not places[who] then return "both" end
    end
    if World.metersToPlayer(talk.a.npc) > TOO_FAR and World.metersToPlayer(talk.b.npc) > TOO_FAR then return "both" end
    for _, who in ipairs({ "a", "b" }) do
        local what = Game.look(talk[who].npc)
        if not what.isFree then return "both" end -- you talk to them, or they went to sleep
        local moved = World.metres(places[who], playing.spots[who])
        if talk.kind ~= "bark" and moved > 1.5 then return who end
        if talk.kind == "talk" then
            playing.silent[who] = what.isTalking and 0 or (playing.silent[who] or 0) + 1
            if playing.silent[who] >= 3 then return who end
        end
        if World.metres(places.a, places.b) > APART and (who == "b" or moved > APART / 2) then return who end
    end
    return nil
end

local function play()
    if not playing.reason and now % SECOND == 0 then
        local who = whoLeft()
        if who == "both" then finish("stopped"); return end
        if who and playing.index == 0 then finish(); return end
        if who and playing.index < #playing.lines then
            -- The rest is not said any more, only a short goodbye.
            local lines = {}
            for index = 1, playing.index do lines[index] = playing.lines[index] end
            lines[#lines + 1] = { who = who, text = Plan.goodbye(playing.talk.bond, saved.number) }
            playing.lines, playing.reason = lines, playing.talk[who].name .. " left"
        end
    end
    if now < playing.nextAt then return end
    local line = playing.lines[playing.index + 1]
    if not line then finish(playing.reason); return end
    playing.index = playing.index + 1
    put(playing.talk[line.who], line.text)
    playing.nextAt = now + math.floor(Plan.pause(line.text) * SECOND)
end

local function start(entry)
    local talk = entry.talk or newTalk(entry.a, entry.b, entry.kind)
    restUntil[entry.key] = now + PAIR_REST
    if not talk then entry.refused = true; return end
    local lines, own = Plan.written(talk, withPrefix("own/"), saved.number)
    if not lines then return end
    playing = { talk = talk, lines = lines, own = own, index = 0, nextAt = now, silent = {},
        spots = { a = World.place(talk.a.npc) or entry.a.place, b = World.place(talk.b.npc) or entry.b.place } }
end

local function begin()
    if bark then
        -- The voiced line first gets the time it needs.
        local age, needs = now - bark.at, math.min(5, 1.5 + #bark.talk.opener / 20) * SECOND
        if age >= needs then
            local entry = bark
            bark = nil
            start(entry)
        elseif age > BARK_IS_OLD then
            bark = nil
        end
        return
    end
    if now < quietUntil then return end
    local best
    for key, pair in pairs(pairsNear) do
        if not pair.refused and pair.metres <= START and (restUntil[key] or 0) < now and (not best or isBetter(pair, best)) then best = pair end
    end
    if best then start(best) end
end

---------------------------------------------------------------- once an hour: newcomers and new buildings
local function takeCensus()
    if census then
        for _ = 1, CENSUS do
            local npc = table.remove(census.list)
            if not npc then
                for id, who in pairs(census.new) do
                    if everyone and not everyone[id] then
                        addNews(who.age < 1 and "birth" or "newcomer", who.age < 1 and "A baby was born lately, called " .. who.name .. "." or who.name .. " is new in the village.")
                    end
                end
                everyone, census = census.all, nil
                return
            end
            local id = Game.id(npc)
            if id then
                census.all[id] = true
                if everyone and not everyone[id] then census.new[id] = Game.nameAndAge(npc) end
            end
        end
    elseif sites then
        local building = table.remove(sites.list)
        if not building then
            finished, sites = sites.all, nil
        elseif Core.isValid(building) and Game.isFinished(building) then
            local id = World.buildingId(building)
            sites.all[id] = true
            if finished and not finished[id] then
                local title = World.buildingName(building):gsub("[_%d]+", ""):gsub("(%l)(%u)", "%1 %2")
                addNews("building", "A new building was finished lately: " .. title .. ".")
            end
        end
    end
end

-- Forgets pairs of which one has left the village for good.
local function forgetGone()
    if not everyone or not next(everyone) then return end
    for key in pairs(saved) do
        local a, b = key:match("^[a-z]+/([^+]+)[+]([^+]+)$")
        if a and (not everyone[a] or not everyone[b]) then saved[key] = nil end
    end
end

-- Old saves may hold records of the word-writing an earlier version did: topic/, line/ and open/ keys and a count of lines. They are deleted
-- when the village is loaded, and the save is written once so they are gone for good.
local function forgetModelRecords()
    local found = saved.lines ~= nil
    saved.lines = nil
    for key in pairs(saved) do
        if key:find("^topic/") or key:find("^line/") or key:find("^open/") then saved[key], found = nil, true end
    end
    if found then Core.saveVillage("talk") end
end

---------------------------------------------------------------- called by main.lua
function Talk.worldLoaded()
    saved = Core.village("talk")
    saved.number, saved.clock = saved.number or 1, saved.clock or 0
    forgetModelRecords()
    lastTime, people, position, listedAt = nil, {}, 1, nil
    near, pairsNear, restUntil = {}, {}, {}
    -- The old lines died with the old world.
    playing, screen, quietUntil, bark, facts = nil, {}, now + 10 * SECOND, nil, nil
    everyone, finished, census, sites = nil, nil, nil, nil
    Game.listen(true)
end

function Talk.newHour(time)
    if lastTime then
        local days = time.season ~= lastTime.season and 1 or time.day - lastTime.day
        saved.clock = saved.clock + math.max(1, time.hour - lastTime.hour + 24 * days)
    end
    lastTime = { hour = time.hour, day = time.day, season = time.season }
    facts = nil
    census = { list = World.villagers(), all = {}, new = {} }
    sites = { list = World.buildings(), all = {} }
end

function Talk.newDay()
    forgetGone()
    local tax = Game.tax()
    if tax and saved.tax and tax > saved.tax * 1.15 and tax > saved.tax + 5 then addNews("tax", "The tax the village owes the king went up.") end
    saved.tax = tax or saved.tax
end

function Talk.tick()
    now = now + 1

    scan()
    takeCensus()
    for _, sound in ipairs(Game.heard()) do hear(sound) end
    if playing then play() else begin() end
    refresh()
end

function Talk.stop()
    Game.listen(false)
    for _, line in ipairs(screen) do Game.remove(line.widget) end
    screen, playing, bark = {}, nil, nil
end

function Talk.summary()
    return string.format("%.0f conversations, %.0f ended early.", summary.talks, summary.early)
end

return Talk
