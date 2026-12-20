-- The spouse as production manager, the thinking: which gift fits, and what they say. No game access, so tools/test_spouse.py can run it.
local Plan = {}

Plan.LOVED = 50 -- affection below this: they don't want to hear about work
local NEARLY = 0.65 -- a gift that gives this share of the best one's points is accepted as well

-- gifts: list of { item, points }. Best first, names decide when two are equal, so the order never changes by itself.
local function sorted(gifts)
    local list = {}
    for _, gift in ipairs(gifts) do
        if gift.points > 0 then list[#list + 1] = gift end
    end
    table.sort(list, function(a, b)
        if a.points ~= b.points then return a.points > b.points end
        return a.item < b.item
    end)
    return list
end

-- What they ask for: one of the two best, always the same one for the same person (number comes from their ID).
function Plan.wish(gifts, number)
    local list = sorted(gifts)
    if #list == 0 then return nil end
    local second = list[2] and list[2].points >= list[1].points * NEARLY and 2 or 1
    return list[number % second + 1].item
end

-- Every gift they would accept: { [item] = true }
function Plan.accepted(gifts, wish)
    local list, good = sorted(gifts), {}
    for _, gift in ipairs(list) do
        if gift.points >= list[1].points * NEARLY then good[gift.item] = true end
    end
    if wish then good[wish] = true end
    return good
end

-- What else would make them happy, at most two: "dried dates or a flute", or nil.
function Plan.others(gifts, wish)
    local good, names = Plan.accepted(gifts, wish), {}
    for _, gift in ipairs(sorted(gifts)) do
        if good[gift.item] and gift.item ~= wish then names[#names + 1] = gift end
    end
    -- The second best, and the one that is easiest to please with.
    if #names == 0 then return nil end
    local first, last = Plan.gift(names[1].item), Plan.gift(names[#names].item)
    return first == last and first or first .. " or " .. last
end

-- A number from a text, for choices that should stay the same.
function Plan.number(text)
    local sum = 0
    for index = 1, #text do sum = (sum * 31 + #text + index * (tonumber(text:sub(index, index)) or 7)) % 100003 end
    return sum
end

---------------------------------------------------------------- what they say. %s is the gift
local SAYS = {
    cold = { "Run your village? You hardly find the time to talk to me.", "Ask me that when you know the colour of my eyes." },
    wish = { "I'll do it. But first I would love %s. Then the work will go twice as fast.", "Gladly, if you bring me %s. I have dreamed of one for years.",
        "Oh, I could do that better than you. Bring me %s, and it's a deal." },
    remind = { "You know what I'm waiting for: %s.", "First %s, then the workplaces. We have a deal." },
    wrong = { "That's kind of you, but keep it. I was hoping for %s.", "Pretty, but not for me. I would love %s." },
    thanks = { "Oh, %s! Just what I wanted. Leave the workplaces to me from now on.", "%s! You remembered. Go and build something, I take care of the rest." },
    stop = { "Then they are yours again. Just ask when it gets too much.", "As you wish. Your old settings are back." },
    again = { "I thought you'd never ask. Leave it to me.", "Gladly. Sit down, I'll sort it out." },
}

function Plan.says(what, number, gift)
    local line = SAYS[what][number % #SAYS[what] + 1]
    local text = gift and line:format(gift) or line
    return text:sub(1, 1):upper() .. text:sub(2)
end

local SOME = { Perfume = true, Incense = true, Malmasia = true }
local NAMES = { PouchofSpices = "a pouch of spices", Malmasia = "some malmsey wine" }

-- "FangNecklace" -> "a fang necklace", "SilverEarrings" -> "silver earrings"
function Plan.gift(title)
    if NAMES[title] then return NAMES[title] end
    local text = title:gsub("(%l)(%u)", "%1 %2"):lower()
    if SOME[title] then return "some " .. text end
    if text:find("s$") then return text end
    return (text:find("^[aeiou]") and "an " or "a ") .. text
end

return Plan
