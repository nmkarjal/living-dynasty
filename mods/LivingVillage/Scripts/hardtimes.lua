-- Hard times: when food, water or firewood really run out, people get hungry, weak, sick, leave and in the end die.
-- Always with a warning first, always recoverable, and never because of a mistake of ours: a day without only counts when
-- both storages were empty, read by ourselves, and the house of that person (or the game) says the same.
local Core = require("core")
local Influence = require("influence")
local People = require("people")
local Plan = require("hardtimes_plan")
local Game = require("hardtimes_game")

local HardTimes = { name = "Hard times" }

local LOW, ENOUGH = 3, 4 -- days of reserve: warn below the first, forget about it above the second
local HOURS_BETWEEN_MESSAGES = 12
local HOURS_BETWEEN_LOSSES = 24
local HOURS_AFTER_LAST_CALL = 12
local ROUNDS_TO_WAIT = 2 -- so that everybody was read again after the hour began
local MOST_CHECKED = 10
local MOST_HOURS = 12 -- counted at once. Nobody starves while you skip a season
local HOUSE_EMPTY = 1.25 -- points, what one person uses in an hour
local UNHAPPY = -70
local DAYS_OF_VARIETY = 5
local DULL_DAYS = 3
local WORD = { food = "food", water = "water", firewood = "firewood" }
local HELPERS = { food = { "HuntingLodge", "FishingHut", "Kitchen", "FarmShed" }, water = { "Well" }, firewood = { "Woodshed" } }
local PLACES = { HuntingLodge = "Hunting Lodge", FishingHut = "Fishing Hut", FarmShed = "Farm Shed", Kitchen = "Kitchen", Well = "Well", Woodshed = "Woodshed" }
local ADVICE = { food = "Build a Hunting Lodge or a Fishing Hut and give somebody work there.",
    water = "Build a Well and give somebody work there.", firewood = "Build a Woodshed and give somebody work there." }

local level = Core.text("hard_times_level", "normal")
if not Plan.isLevel(level) then
    Core.log("hard_times_level = " .. level .. " is not a level I know, so I use normal")
    level = "normal"
end
-- log = only write down who would be marked sick, leave or die. test = try those calls once. real = do it, if the test passed.
local effects = Core.text("hard_times_effects", "log")
local Test = require("hardtimes_test")

-- Comes back with the save: clock (hours we have seen), food/<id> = days without, stage/<id>, gone/<id> = would have left,
-- said/<message> = when, low/<need> = warned, season, people, lost and deaths this season, lastLoss, lastCall, kinds, plainDays
local saved = {}

local lastTime, season, pending = nil, 0, 0
local stock, queue, readyAt = nil, nil, 0 -- the count that is going on: totals by need, what is left to count, and the round to wait for
local was, marked, checkup = {}, {}, nil
local now = {} -- by need: { total, allowed, days, empty, known }
local lonely, dull = nil, nil -- the only kind of food, for messages
local summary = "Nobody has been counted yet."

---------------------------------------------------------------- messages
local function hoursSince(key)
    return saved[key] and saved.clock - saved[key] or math.huge
end

-- The same kind of message never comes twice within 12 hours in the game.
local function say(kind, text)
    if hoursSince("said/" .. kind) < HOURS_BETWEEN_MESSAGES then return end
    saved["said/" .. kind] = saved.clock
    Core.say(text)
end

local function join(words)
    local text = words[1] or ""
    for index = 2, #words do text = text .. (index == #words and " and " or ", ") .. words[index] end
    return text
end

local function namesOf(people)
    table.sort(people, function(a, b) return a.name < b.name end)
    if #people == 1 then return people[1].name, "is" end
    if #people <= 3 then
        local list = {}
        for _, person in ipairs(people) do list[#list + 1] = person.name end
        return join(list), "are"
    end
    return string.format("%s, %s and %.0f others", people[1].name, people[2].name, #people - 2), "are"
end

local function dayText(days)
    return days < 1.5 and "a day" or string.format("%.0f days", days)
end

local function itemText(name)
    return (name:gsub("(%l)(%u)", "%1 %2"):lower())
end

local function helps(need)
    for _, job in ipairs(HELPERS[need]) do
        for _, person in pairs(People.all()) do
            if person.job == job then return string.format("More work on %s in your %s helps most, or one more worker there.", WORD[need], PLACES[job]) end
        end
    end
    return ADVICE[need]
end

---------------------------------------------------------------- counting the storages, one item per tick
local function startCounting()
    local list, complete = Game.usable()
    queue, stock, readyAt = list, { kinds = {} }, People.round + ROUNDS_TO_WAIT
    for _, need in ipairs(Plan.NEEDS) do stock[need] = { total = 0, allowed = 0, known = complete[need] == true } end
end

local function countNext()
    local item = table.remove(queue)
    local sum, amount = stock[item.need], Game.amount(item.name)
    if not amount then sum.known = false; return end
    sum.total = sum.total + amount * item.value
    if not item.allowed then return end
    sum.allowed = sum.allowed + amount * item.value
    if item.need == "food" then stock.kinds[item.name] = amount * item.value end
end

local function finishCounting(people)
    for _, need in ipairs(Plan.NEEDS) do
        local sum, hourly = stock[need], people * Plan.daily(need, season) / 24
        sum.days = sum.allowed / math.max(hourly * 24, 0.01)
        -- Less than the village needs in one hour. Anything else is not an empty storage.
        sum.empty = sum.known and sum.total < hourly
        now[need] = sum
    end
    now.kinds = stock.kinds
    queue, stock = nil, nil
end

---------------------------------------------------------------- one person
local function goesWithout(person, need)
    if not now[need].empty then return false end
    local house = person.house
    return person.lacks[need] == true or not house or house[need] < HOUSE_EMPTY
end

-- Updates the days without, and returns the step this person is at, why, and for how long.
local function update(person, rules, hours)
    local stage, reason, longest = Plan.FINE, nil, 0
    for _, need in ipairs(Plan.NEEDS) do
        local key = need .. "/" .. person.id
        local days, short = saved[key] or 0, goesWithout(person, need)
        -- Time only counts when the person had nothing at the beginning and at the end of it.
        if not short or was[key] then days = Plan.count(days, short, hours, need, season, rules) end
        was[key] = short or nil
        saved[key] = days > 0 and days or nil
        local step = Plan.stage(days, need, season, rules, person.age)
        if step > stage or step == stage and days > longest then stage, reason, longest = step, need, days end
    end
    return stage, reason, longest
end

local function markSick(person, stage)
    local sick = stage >= Plan.SICK
    if (marked[person.id] == true) == sick then return end
    marked[person.id] = sick or nil
    if effects ~= "real" or not Test.passed("sick") then return end
    if not Core.try(function() return Game.setSick(person.npc, sick) end, "mark " .. person.name) then Core.log("HARD could not mark " .. person.name) end
end

---------------------------------------------------------------- losing people
local function failed(how, why)
    Test.failed(how)
    checkup = nil
    Core.log(string.format("ERROR hard times: %s did not work, %s. It won't be tried again.", how, why))
end

local function lose(person, how, group)
    saved.lastLoss = saved.clock
    saved.lost = saved.lost + group
    if how == "dies" then saved.deaths = saved.deaths + 1 end
    local reason = string.format("there was no %s for %s", WORD[person.reason], dayText(person.days))
    Core.log(string.format("HARD LOSS %s (%s) %s: %s, %s, %.0f people, storage %.2f, effects=%s", person.name, person.id, how, reason,
        person.job or "no job", group, now[person.reason].total, effects))
    if effects ~= "real" or not Test.passed(how) then
        saved["gone/" .. person.id] = 1
        say("loss", string.format("Only a trial: %s would %s now, because %s.", person.name, how == "dies" and "die" or "leave", reason))
        return
    end
    local ok, problem = pcall(Game[how], person.npc)
    if not ok then failed(how, tostring(problem)); return end
    checkup = { person = person, how = how, at = saved.clock }
    Core.say(string.format("%s %s, because %s.", person.name, how == "dies" and "died" or "leaves the village", reason))
end

-- Did the last call do what it should? If not, it is never used again.
local function checkLoss()
    if not checkup then return end
    local person, how = checkup.person, checkup.how
    local gone = not People.all()[person.id] or how == "dies" and Game.isDead(person.npc) or how == "leaves" and Game.isLeaving(person.npc)
    if gone then
        Core.log(string.format("HARD %s %s: confirmed", person.name, how))
        checkup = nil
    elseif saved.clock - checkup.at >= 2 then
        failed(how, person.name .. " is still here")
    end
end

-- Nobody is lost unless the game says the same about this person, and you were told at least half a day before.
local function considerLoss(far, rules)
    if #far == 0 or checkup or hoursSince("lastLoss") < HOURS_BETWEEN_LOSSES then return end
    if not saved.lastCall or hoursSince("lastCall") < HOURS_AFTER_LAST_CALL then return end
    local state = { people = saved.people, lost = saved.lost, deaths = saved.deaths }
    if Plan.room(state) < 1 then return end
    Plan.order(far)
    local checked = 0
    for _, person in ipairs(far) do
        local free, why = nil, "the game doesn't say they lack " .. person.reason
        if saved["gone/" .. person.id] then why = nil
        elseif person.lacks[person.reason] == true then free, why = Game.canLose(person.npc) end
        local how = free and Plan.loss(person.stage, free, state, rules)
        if how then lose(person, how, how == "dies" and 1 or free.group); return end
        if why or free then
            checked = checked + 1
            Core.log(string.format("HARD %s stays: %s", person.name, free and "the family is too large" or why))
        end
        if checked >= MOST_CHECKED then return end
    end
end

---------------------------------------------------------------- warnings
local function warnStorage(hungry)
    local low, out = {}, {}
    for _, need in ipairs(Plan.NEEDS) do
        local state, key = now[need], "low/" .. need
        if state.known and state.days < LOW then
            if #hungry[need] > 0 then out[#out + 1] = need
            elseif not saved[key] then low[#low + 1] = string.format("%s (%s)", WORD[need], state.days < 0.5 and "nearly gone" or dayText(state.days)) end
            saved[key] = 1
        elseif state.days > ENOUGH then
            saved[key] = nil
        end
    end
    if #low > 0 then say("low", "Running low: " .. join(low) .. ". " .. helps(low[1]:match("^%w+"))) end
    for _, need in ipairs(out) do
        say("out/" .. need, string.format("There is no %s left, and %.0f people go without. %s", WORD[need], #hungry[need], helps(need)))
    end
end

local function warnSteps(reached)
    for _, need in ipairs(Plan.NEEDS) do
        for stage, text in pairs({ [Plan.WEAK] = "%s %s weak: no %s for %s. They work slower until it is better.",
            [Plan.SICK] = "%s %s sick: no %s for %s. They can hardly work." }) do
            local people = reached[need .. stage]
            if people then
                local names, verb = namesOf(people)
                say(need .. stage, string.format(text, names, verb, WORD[need], dayText(people[1].days)))
            end
        end
    end
end

-- The last call before somebody leaves, a day ahead.
local function warnLastCall(soon)
    if #soon == 0 then saved.lastCall = nil; return end
    if saved.lastCall then return end
    saved.lastCall = saved.clock
    Core.say(string.format("People are giving up because there is no %s. If nothing changes, the first ones leave in about a day. %s", WORD[soon[1].reason],
        helps(soon[1].reason)))
end

-- Vanilla: somebody whose mood gets to -100 leaves on their own (players say).
local function warnUnhappy()
    local sad = {}
    for _, person in pairs(People.all()) do
        if person.mood <= UNHAPPY then sad[#sad + 1] = person end
    end
    now.unhappy = #sad
    if #sad > 0 then
        local names, verb = namesOf(sad)
        say("unhappy", string.format("%s %s very unhappy and may leave on their own.", names, verb))
    end
end

-- There is enough, but people can't get it. That is never counted against them.
local function warnNotAllowed(people)
    for _, need in ipairs(Plan.NEEDS) do
        local state, marks = now[need], 0
        for _, person in pairs(People.all()) do
            if person.lacks[need] == true then marks = marks + 1 end
        end
        state.marks = marks
        if marks > 0 and not state.empty then
            Core.log(string.format("HARD the game says %.0f of %.0f people have no %s, but there is %.2f in storage (%.2f of it allowed)", marks, people,
                WORD[need], state.total, state.allowed))
            if state.known and state.allowed * 5 < state.total and state.days < 0.1 then
                state.locked = true
                say("locked/" .. need, string.format("There is %s in storage, but your villagers may not use it. Allow it in the list of needs in the management menu.", WORD[need]))
            end
        end
    end
end

---------------------------------------------------------------- once an hour, when both the storages and the people are read
local function newSeason(people)
    if saved.season == season and saved.people then return end
    saved.season, saved.people, saved.lost, saved.deaths = season, people, 0, 0
end

local function forgetMissing()
    for key in pairs(saved) do
        local id = key:match("^%w+/(.+)$")
        if id and not People.all()[id] and not key:find("^said/") and not key:find("^low/") then saved[key] = nil end
    end
end

local function judge()
    local people = 0
    for _ in pairs(People.all()) do people = people + 1 end
    if people == 0 then queue, stock = nil, nil; return end
    finishCounting(people)
    newSeason(people)
    local hours, rules = math.min(pending, MOST_HOURS), Plan.rules(level, people)
    saved.clock, pending = (saved.clock or 0) + pending, 0

    local hungry, reached, far, soon = { food = {}, water = {}, firewood = {} }, {}, {}, {}
    local counts, worst = { [0] = 0, 0, 0, 0, 0, 0 }, {}
    for id, person in pairs(People.all()) do
        local stage, reason, days = update(person, rules, hours)
        local before = saved["stage/" .. id] or 0
        person.stage, person.reason, person.days = stage, reason, days
        counts[stage] = counts[stage] + 1
        if reason then worst[reason] = math.max(worst[reason] or 0, stage) end
        for _, need in ipairs(Plan.NEEDS) do
            if was[need .. "/" .. id] then table.insert(hungry[need], person) end
        end
        if math.min(stage, Plan.SICK) > before and reason then
            local key = reason .. math.min(stage, Plan.SICK)
            reached[key] = reached[key] or {}
            table.insert(reached[key], person)
        end
        if stage == 0 then saved["gone/" .. id] = nil end
        if stage >= Plan.LEAVES then far[#far + 1] = person end
        if rules.leaves and stage >= Plan.SICK and days >= rules.leaves - 1 then soon[#soon + 1] = person end
        markSick(person, stage)
        saved["stage/" .. id] = stage > 0 and stage or nil
    end

    now.worst = worst

    warnStorage(hungry)
    warnSteps(reached)
    warnLastCall(soon)
    warnUnhappy()
    warnNotAllowed(people)
    checkLoss()
    considerLoss(far, rules)
    forgetMissing()

    local text = {}
    for _, need in ipairs(Plan.NEEDS) do
        text[#text + 1] = string.format("%s %.1f days%s, %.0f without (the game says %.0f)", need, now[need].days,
            not now[need].known and " UNKNOWN" or now[need].empty and " EMPTY" or "", #hungry[need], now[need].marks)
    end
    Core.log(string.format("HARD hour %.0f, %.0f people, +%.1f h: %s | hungry %.0f, weak %.0f, sick %.0f, would leave %.0f, would die %.0f",
        saved.clock, people, hours, table.concat(text, "; "), counts[1], counts[2], counts[3], counts[4], counts[5]))
    local suffering = people - counts[0]
    summary = suffering == 0 and "Nobody goes without." or string.format("%.0f of %.0f people go or went without, %.0f are weak, %.0f are sick or worse.",
        suffering, people, counts[2], counts[3] + counts[4] + counts[5])
    Core.saveVillage("hardtimes")
end

---------------------------------------------------------------- variety, once a day
local function countKinds()
    local kinds, only, meal = 0, nil, (saved.people or 1) * Plan.daily("food", season) / 5
    for name, value in pairs(now.kinds) do
        if value >= meal then kinds, only = kinds + 1, name end
    end
    return kinds, only
end

local function judgeFood()
    if not now.kinds or not now.food.known then return end
    local kinds, only = countKinds()
    -- An empty storage is hunger, not boredom.
    if kinds == 0 then saved.plainDays, dull = 0, nil; return end
    saved.kinds = saved.kinds and saved.kinds + (kinds - saved.kinds) / DAYS_OF_VARIETY or kinds
    saved.plainDays = kinds == 1 and (saved.plainDays or 0) + 1 or 0
    lonely = kinds == 1 and itemText(only) or nil
    dull = saved.plainDays >= DULL_DAYS and saved.kinds < 1.5
    Core.log(string.format("HARD variety: %.0f kinds today, %.1f lately, %.0f plain days, mood %+.0f (%s)", kinds, saved.kinds, saved.plainDays,
        Plan.varietyMood(saved.kinds, saved.plainDays), Test.passed("mood") and effects == "real" and "used" or "only logged"))
    if saved.plainDays == DULL_DAYS and dull then
        say("dull", string.format("Only %s for %.0f days. People would love something else to eat now and then.", lonely, saved.plainDays))
    end
end

---------------------------------------------------------------- what single villagers feel, asked by influence.lua
local function speed(person)
    return Plan.speed(saved["stage/" .. person.id] or 0, person.job)
end

local function mood(person)
    if effects ~= "real" or not Test.passed("mood") or saved["stage/" .. person.id] or not saved.kinds then return 0 end
    return Plan.varietyMood(saved.kinds, saved.plainDays or 0)
end

---------------------------------------------------------------- called by main.lua
function HardTimes.worldLoaded()
    saved = Core.village("hardtimes")
    saved.clock = saved.clock or 0
    lastTime, pending, stock, queue = nil, 0, nil, nil
    was, marked, checkup, now, lonely, dull = {}, {}, nil, {}, nil, nil
    summary = "Nobody has been counted yet."
    Game.forget()
    Influence.join("hardtimes", { speed = speed, mood = mood })
    if effects == "test" then Test.worldLoaded() end
    Core.log(string.format("HARD level %s, effects %s", level, effects))
end

function HardTimes.newHour(time)
    season = time.season
    if lastTime then
        local days = time.season ~= lastTime.season and 1 or time.day - lastTime.day
        pending = pending + math.max(0, time.hour - lastTime.hour + 24 * days)
    end
    lastTime = { hour = time.hour, day = time.day, season = time.season }
    if not queue then startCounting() end
end

function HardTimes.newDay()
    judgeFood()
end

function HardTimes.tick()
    Influence.tick("hardtimes")
    if effects == "test" and Core.mayTest("hardtimes") then Test.tick() end
    if not queue then return end
    if #queue > 0 then countNext()
    elseif People.round >= readyAt then judge() end
end

-- Everybody is healthy again without the module. The days stay in the save data, in case you switch it on again.
function HardTimes.stop()
    for id in pairs(marked) do
        local person = People.all()[id]
        if person and effects == "real" and Core.isValid(person.npc) then Core.try(function() Game.setSick(person.npc, false) end, "healthy again") end
    end
    marked = {}
    Influence.leave("hardtimes")
end

-- For trial.lua: nil while the test runs.
function HardTimes.testResult()
    return Test.result()
end

function HardTimes.summary()
    return summary
end

-- For the needs page: a list of { what, bad, why, helps }, worst first. bad: 1 = keep an eye on it, 2 = low, 3 = empty,
-- 4 = people are sick or leaving because of it.
function HardTimes.needs()
    local list, worst = {}, now.worst or {}
    for _, need in ipairs(Plan.NEEDS) do
        local state = now[need]
        local stage = worst[need] or 0
        if state and state.locked then
            list[#list + 1] = { what = WORD[need], bad = 3, why = "There is some in storage, but your villagers may not use it.",
                helps = "Allow it in the list of needs in the management menu." }
        elseif state and state.known and (state.days < LOW or stage > 0) then
            local bad = stage >= Plan.SICK and 4 or state.empty and 3 or state.days < LOW and 2 or 1
            local why = state.empty and "The storages are empty." or state.days < LOW and string.format("The storage lasts for about %s.", dayText(state.days))
                or "There is enough again, people are recovering."
            list[#list + 1] = { what = WORD[need], bad = bad, why = why, helps = helps(need) }
        end
    end
    if dull and lonely then
        list[#list + 1] = { what = "variety", bad = 1, why = string.format("Only %s for %.0f days.", lonely, saved.plainDays),
            helps = "A Fishing Hut, a Hunting Lodge, a Kitchen or a field brings something else on the table." }
    end
    if (now.unhappy or 0) > 0 then
        list[#list + 1] = { what = "mood", bad = 2, why = string.format("%.0f people are very unhappy and may leave on their own.", now.unhappy),
            helps = "Food, water, firewood and a good house lift the mood." }
    end
    table.sort(list, function(a, b)
        if a.bad ~= b.bad then return a.bad > b.bad end
        return a.what < b.what
    end)
    return list
end

return HardTimes
