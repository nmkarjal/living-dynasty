-- Hard times, the rules: how long somebody goes without, what that does to them, and who leaves. No game access here.
local Plan = {}

Plan.NEEDS = { "food", "water", "firewood" }
Plan.FINE, Plan.HUNGRY, Plan.WEAK, Plan.SICK, Plan.LEAVES, Plan.DIES = 0, 1, 2, 3, 4, 5

-- Days without until each step. deaths = the most people who can die in one season.
local LEVELS = {
    relaxed = { weak = 3, deaths = 0 },
    normal = { weak = 2, sick = 4, leaves = 6, dies = 12, deaths = 1 },
    hard = { weak = 1, sick = 3, leaves = 4, dies = 8, deaths = 3 },
}
local TINY = 5 -- villages up to this size always get the relaxed rules
local WINTER = 3
local GROWN_UP = 18
local MOST_LOST = 0.25 -- of the village, per season

-- What one person uses in a day. Food and water: 30 points, seen in the game. Firewood: summer measured, autumn from the
-- co-op save, spring and winter guessed. Only used to tell how long the storage will last.
local DAILY = { food = { 0.3, 0.3, 0.3, 0.3 }, water = { 0.3, 0.3, 0.3, 0.3 }, firewood = { 28, 9, 28, 56 } }

-- Whoever makes food, water or firewood is never slowed down, otherwise hunger would feed on itself. They also leave last.
local FEEDS = { Woodshed = true, Well = true, HuntingLodge = true, FishingHut = true, HerbalistsHut = true, Kitchen = true, FarmShed = true,
    Barn = true, Windmill = true, Apiary = true, HenHouse = true, GooseHouse = true, Cowshed = true, Fold = true, Pigsty = true, Tavern = true }

function Plan.isLevel(name)
    return LEVELS[name] ~= nil
end

function Plan.rules(level, people)
    return people <= TINY and LEVELS.relaxed or LEVELS[level]
end

function Plan.daily(need, season)
    return DAILY[need][season + 1]
end

function Plan.feeds(job)
    return job ~= nil and FEEDS[job] == true
end

---------------------------------------------------------------- what going without does to one person
-- Without a fire you only fall sick in winter. The rest of the year it is uncomfortable.
local function isDangerous(need, season)
    return need ~= "firewood" or season == WINTER
end

-- New number of days without. It falls twice as fast as it rises, and never goes far past the last step, so everybody can recover.
function Plan.count(days, isShort, hours, need, season, rules)
    if not isShort then return math.max(0, days - 2 * hours / 24) end
    local most = isDangerous(need, season) and (rules.dies or rules.weak) or rules.weak
    return math.max(days, math.min(days + hours / 24, most + 0.5))
end

function Plan.stage(days, need, season, rules, age)
    if days <= 0 then return Plan.FINE end
    if age < GROWN_UP or days < rules.weak then return Plan.HUNGRY end
    if not rules.sick or days < rules.sick or not isDangerous(need, season) then return Plan.WEAK end
    if days < rules.leaves then return Plan.SICK end
    return days < rules.dies and Plan.LEAVES or Plan.DIES
end

function Plan.speed(stage, job)
    if stage < Plan.WEAK or Plan.feeds(job) then return 1 end
    return stage == Plan.WEAK and 0.75 or 0.4
end

---------------------------------------------------------------- who leaves or dies
-- season = { people = at its start, lost, deaths }. How many more the village may lose until the next one.
function Plan.room(season)
    return math.floor(season.people * MOST_LOST) - season.lost
end

-- Who goes first: people without a job, then those who don't make food, water or firewood, then the rest.
function Plan.order(people)
    local function rank(person)
        return Plan.feeds(person.job) and 2 or person.job and 1 or 0
    end
    table.sort(people, function(a, b)
        if rank(a) ~= rank(b) then return rank(a) < rank(b) end
        if a.days ~= b.days then return a.days > b.days end
        return a.id < b.id
    end)
end

-- "dies", "leaves" or nil for one person. family = { group = people who go along, themselves included, hasChildren }
function Plan.loss(stage, family, season, rules)
    local room = Plan.room(season)
    -- Parents take their children away instead.
    if stage == Plan.DIES and not family.hasChildren and season.deaths < rules.deaths and room >= 1 then return "dies" end
    return stage >= Plan.LEAVES and family.group <= room and "leaves" or nil
end

---------------------------------------------------------------- variety
-- kinds = how many kinds of food there were lately, plainDays = days in a row with only one.
function Plan.varietyMood(kinds, plainDays)
    if kinds >= 3.5 then return 5 end
    if kinds < 1.5 then return -math.min(10, 2 * plainDays) end
    return 0
end

return Plan
