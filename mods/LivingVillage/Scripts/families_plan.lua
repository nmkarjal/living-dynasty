-- When a couple that already has a child gets another one. No game access, so tools/test_families.py can run it.
-- Vanilla decides about the first child, this is only about the ones after it. Real life is the reference.
local Plan = {}

Plan.MOST_CHILDREN = 4
Plan.GAP = 2 -- years between two births
local GROWN_UP = 18
local FERTILE, TOO_OLD = 35, 45 -- the mother's chance is full up to the first age and gone at the second
local BASE = 0.3 -- chance per season for the second child

-- family: motherAge, fatherAge (nil when unknown), children (how many), youngest (age or nil), and the yes/no values below.
-- Returns why there is no child now, or nil when there could be one.
function Plan.reason(family, most, gap)
    if family.children == 0 then return "no child yet, the game decides about the first one" end
    if family.pregnant then return "already pregnant" end
    if family.children >= most then return "enough children" end
    if not family.fatherAlive then return "the father is gone" end
    if family.motherAge < GROWN_UP or (family.fatherAge or GROWN_UP) < GROWN_UP then return "too young" end
    if family.motherAge >= TOO_OLD then return "the mother is too old" end
    if family.hasInfant then return "there is still an infant" end
    if family.youngest and family.youngest < gap then return "the last birth was not long ago" end
    if not family.together then return "they do not live together" end
    if not family.hasRoom then return "no room at home" end
    return nil
end

-- 30%, 20%, 10% for the second, third and fourth child, and less for an older mother.
function Plan.chance(family, most)
    local byChildren = BASE * (most - family.children) / math.max(1, most - 1)
    local byAge = math.min(1, (TOO_OLD - family.motherAge) / (TOO_OLD - FERTILE))
    return math.max(0, byChildren * byAge)
end

-- A pregnancy we started, looked at some hours after the season changed. before and now: timeToBirth, children, pregnant.
-- "born", "ended" (no longer pregnant, no child), "counting" (the game does it), "count" (we have to), "birth" (overdue)
function Plan.follow(before, now)
    if now.children > before.children then return "born" end
    if not now.pregnant then return "ended" end
    if now.timeToBirth < before.timeToBirth then return "counting" end
    return now.timeToBirth > 1 and "count" or "birth"
end

return Plan
