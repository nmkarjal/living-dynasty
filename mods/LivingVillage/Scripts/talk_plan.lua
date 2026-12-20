-- The thinking behind conversations: who gets along, which hand-written conversation fits, and whether a line may be shown. No game access, so
-- tools/test_talk.py can run it.
--
-- person: { id, name, female, age, mood, job (kind of workplace or nil), house (id or nil), partner, mother, father (ids or ""), lacks = { food, water, firewood } }
-- talk:   { a, b, kind ("bark", "talk" or "sit"), opener (text or nil), openerKey, time, wet, bond (see Plan.bond), facts = list of { flag } }
local Plan = {}

Plan.FULL, Plan.GONE = 8, 14 -- metres: the game shows its own lines completely up to the first and not at all beyond the second
Plan.LONGEST = 120
Plan.GROWN = 14 -- years. Younger children don't take part
local FRIENDS, RIVALS = 35, -25
local BEST, WORST = 100, -60

---------------------------------------------------------------- small helpers
-- A number from a text, always the same for the same text. Good enough as a dice, and tests can repeat it.
function Plan.hash(text)
    local value = 7
    for index = 1, #text do value = (value * 31 + text:byte(index)) % 1000003 end
    return value
end

function Plan.key(a, b)
    return a < b and a .. "+" .. b or b .. "+" .. a
end

function Plan.opacity(metres)
    return math.max(0, math.min(1, (Plan.GONE - metres) / (Plan.GONE - Plan.FULL)))
end

-- Seconds until the next line, 2 to 4: you need longer for a long one. And how long a line stays.
function Plan.pause(text)
    return math.min(4, 2 + #text / 50)
end

function Plan.stays(text)
    return math.min(10, 5 + #text / 25)
end

-- The game's own lines have curly quotes and long dashes.
function Plan.plain(text)
    for fancy, simple in pairs({ ["\226\128\152"] = "'", ["\226\128\153"] = "'", ["\226\128\156"] = '"', ["\226\128\157"] = '"', ["\226\128\147"] = "-", ["\226\128\148"] = "-",
        ["\226\128\166"] = "...", ["\194\160"] = " " }) do
        text = text:gsub(fancy, simple)
    end
    return text
end

-- The last check before a line reaches the screen, wherever it comes from.
function Plan.isFine(text, longest)
    return type(text) == "string" and #text >= 2 and #text <= (longest or Plan.LONGEST) and not text:find("[^%w ,.!?'\";:%-]") and text:find("%l%l") ~= nil
end

---------------------------------------------------------------- how two people get along
local function parentOf(parent, child)
    return parent.id ~= "" and (child.mother == parent.id or child.father == parent.id)
end

-- The score of two people who never talked: a bit of luck, better when they share a house or a workplace.
function Plan.firstScore(a, b)
    local score = Plan.hash(Plan.key(a.id, b.id)) % 81 - 35
    if a.job and a.job == b.job then score = score + 15 end
    if a.house and a.house == b.house then score = score + 20 end
    return score
end

-- What they are to each other: "rivals", "couple", "family", "friends" or "neighbours".
function Plan.bond(a, b, score, isSore)
    if isSore then return "rivals" end
    if a.partner ~= "" and a.partner == b.id then return "couple" end
    for _, pair in ipairs({ { a, b }, { b, a } }) do
        if parentOf(pair[1], pair[2]) then return "family" end
    end
    if a.mother ~= "" and a.mother == b.mother or a.father ~= "" and a.father == b.father then return "family" end
    if score >= FRIENDS then return "friends" end
    if score <= RIVALS then return "rivals" end
    return "neighbours"
end

local function isMiserable(person)
    return person.mood < -20 or person.lacks.food == true
end

-- What a conversation does to the score: a small step up or down, more often up for two who liked each other from the start. Sometimes a
-- quarrel, sometimes rivals make up. Only words change because of it, never mood or work. Returns the score, and true after a quarrel.
function Plan.afterTalk(score, bond, a, b, dice)
    if bond == "rivals" and dice % 12 == 1 then return math.min(BEST, score + 25), false end
    if bond ~= "couple" and bond ~= "family" and dice % 20 == 0 then return math.max(WORST, score - 12), true end
    local nature = Plan.firstScore(a, b)
    local change = math.floor(dice / 20) % 5 - 2 + (nature > 0 and 2 or nature < -15 and -1 or 0)
    if isMiserable(a) or isMiserable(b) then change = change - 1 end
    return math.max(WORST, math.min(BEST, score + change)), false
end

local SEASONS = { [0] = "spring", "summer", "autumn", "winter" }

local function partOfDay(hour)
    return hour < 5 and "night" or hour < 10 and "morning" or hour < 14 and "about noon" or hour < 18 and "afternoon" or hour < 22 and "evening" or "night"
end

---------------------------------------------------------------- goodbyes
local GOODBYES = {
    couple = { "See you at home.", "I have to go. Don't be late for supper.", "Back to work with me. Behave yourself.", "We'll finish this at home." },
    rivals = { "I've heard enough.", "Some of us have work to do.", "Well. That was plenty for one day.", "I have better things to do." },
    other = { "I have to go. See you later.", "Back to work with me.", "Duty calls. Take care.", "We'll talk later.", "Right, I'm off.", "Sorry, I have to run.", "Tell me the rest tomorrow.",
        "I should get going." },
}

function Plan.goodbye(bond, number)
    local list = GOODBYES[bond] or GOODBYES.other
    return list[number % #list + 1]
end

---------------------------------------------------------------- hand-written conversations
-- on = the vanilla line they answer (the first part of its ID), then the other person speaks first.
-- flag = something that has to be true: a bond, a season, "wet", "sit", "evening", "hungry", "cold", or the flag of a fact.
local WRITTEN = {
    { on = "King", "Careful. The last man who said that got to dig the king's ditches.", "Was he any good at it?", "Best ditches in the valley." },
    { on = "King", "Has he ever been here, the king?", "Once. He asked for the way out.", "Clever man, then." },
    { on = "Rain", "My roof noticed it before you did.", "Still leaking?", "Only when it rains." },
    { on = "Rain", "At least the cabbages are happy.", "I'm not a cabbage.", "No, they complain less." },
    { on = "Mood", "I'd say the same, if my back didn't have its own opinion.", "Your back complains all year.", "It's very loyal that way." },
    { on = "Mood", "Someone slept well.", "Like a stone in a warm ditch.", "I'll take that as a yes." },
    { on = "NoPartner", "You could start by washing that shirt.", "This is my good shirt.", "Ah. Then I see the trouble." },
    { on = "NoPartner", "There's someone for everyone, my mother says.", "Did she say where?", "She was a bit vague about that." },
    { on = "Summer", "Give it a few months and you'll miss the heat.", "I miss the shade already.", "Then stop standing in the sun." },
    { on = "Universal", "You've been thinking again, haven't you?", "It passes the time.", "Work passes it faster." },
    { on = "Universal", "Say that again, slowly.", "I'd rather not. It only worked once.", "Pity. I almost got it." },
    { on = "Walking", "Sit down for a bit, then.", "If I sit down, I won't get up again.", "That's what I like about sitting." },
    { on = "DevStage", "Give it ten years, and we'll have a street.", "With a name?", "And with holes in it. Like a real one." },
    { on = "Lumberjack", "Watch your fingers with that axe.", "I still have nine good ones.", "That's what worries me." },
    { on = "Seamster", "As long as it keeps the wind out, I'm happy.", "That's why nobody asks you about clothes.", "They're warm, though." },
    { on = "WorkerNoProduction", "Don't say it so loud, or they'll find something for you.", "That's what I'm hoping for.", "You're a strange one." },

    { flag = "home", "Have you seen their new shelf?", "It's very straight.", "I know. It makes the house look crooked." },
    { flag = "home", "They've been making their home pretty again.", "Good for them.", "Mine keeps the rain out. Mostly." },
    { flag = "home", "Nice things they have at home now.", "Where did the money come from?", "From working, they say.", "Sounds exhausting." },
    { flag = "wish", "One day I'll have a proper bed.", "What's wrong with yours?", "It's a heap of straw with ambitions." },
    { flag = "wish", "I've been saving up for something nice at home.", "How far are you?", "I have the spot for it already." },
    { flag = "merchant", "There's a stranger at the stall.", "That's a merchant.", "A stranger with prices, then." },
    { flag = "merchant", "Did you see what they carry in those bags?", "I saw the price. Then I stopped looking.", "Wise." },
    { flag = "merchant", "All that way on foot, just to sell us something.", "Or to get away from home.", "Either way, the shoes are good." },
    { flag = "visitors", "More strangers at the stall today.", "They came to buy.", "Then they're not strangers. They're customers." },
    { flag = "visitors", "Somebody walked here all the way from the next village.", "For what?", "For our cabbage.", "Poor soul." },
    { flag = "visitors", "I was in the next village the other day.", "And how is it?", "Like here. But with their people in it." },
    { flag = "valleybad", "They say the next village is having a hard year.", "Then let's sell them something useful.", "And not the turnips again." },
    { flag = "valleybad", "Poor people over there. Nothing on the shelves.", "We've had years like that.", "I remember. I ate the shelf." },
    { flag = "valleygood", "Our neighbours are doing well, I hear.", "How well?", "They've started complaining about small things." },
    { flag = "valleygood", "They've got so much over there, they sell it cheap.", "Show-offs.", "I'll carry some of it home out of spite." },
    { flag = "building", "The builders are at it again.", "I like the sound of hammering.", "I like it better in the afternoon." },
    { flag = "building", "That went up quickly.", "So will I, if one of those beams falls on my foot.", "Then stand somewhere else." },
    { flag = "newcomer", "New faces in the village.", "Friendly?", "They said good morning. I was suspicious at once." },
    { flag = "birth", "The little one has a fine pair of lungs.", "I noticed. At midnight.", "And again before sunrise.", "Yes. Thank you." },
    { flag = "food", "I counted the sausages. Twice.", "And?", "It didn't help." },
    { flag = "firewood", "We're burning more than we're cutting.", "Then sit closer together.", "With you? I'd rather chop wood." },
    { flag = "winter", "My beard froze this morning.", "You don't have a beard.", "Then I'm worried." },
    { flag = "autumn", "The leaves are coming down.", "They do that.", "Every year the same joke, and every year we sweep." },
    { flag = "spring", "Smell that? Spring.", "That's the pigsty.", "The pigsty in spring, then." },
    { flag = "summer", "Too hot to work.", "You said it was too cold in winter.", "I'm very sensitive to work." },
    { flag = "evening", "Another day done.", "What did you get done?", "The day." },
    { flag = "evening", "Come and sit by the fire.", "Is there anything to eat?", "There's the fire." },
    { flag = "sit", "I found the best bench in the village.", "It's the only bench.", "That's how I found it so fast." },
    { flag = "friends", "Remember when we fell into the river?", "You fell. I was pushed.", "I remember it differently." },
    { flag = "friends", "If I ever get rich, half of it is yours.", "And if you stay poor?", "Then also half." },
    { flag = "family", "Mother always said you'd amount to something.", "What did she say about you?", "She said to watch you." },
    { flag = "rivals", "Still carrying things the long way round, I see.", "There's a road now. People use it.", "Some people need one." },
    { flag = "rivals", "You're standing in my spot.", "Is your name on it?", "It will be, once I learn to write." },
    { flag = "wet", "Lovely weather.", "It's pouring.", "I'm practising being cheerful." },
    { "Have you walked on the new road?", "I have. I missed the mud a little.", "It misses you too. It's still on your boots." },
    { "The woodcutters planted new trees.", "So the old ones won't feel lonely?", "So your grandchildren have something to chop." },
    { "They put me in charge of nothing again.", "And how is it going?", "Right on schedule." },
    { "Do you ever wonder what's beyond the hills?", "More hills.", "And beyond those?", "A man wondering about us." },
    { flag = "couple", "You left the door open again.", "I was letting the cold out.", "That's not how doors work.", "It felt warmer to me." },
    { flag = "couple", "Did you eat the last of the bread?", "I was saving it from the mice.", "How brave of you." },
    { flag = "couple", "You're smiling. What did you do?", "Nothing. Yet.", "I'll hide the good plates, then." },
    { flag = "friends", "You still owe me a day's work, you know.", "I thought we said half a day.", "That was before the goat ate my hat." },
    { flag = "friends", "I bet you can't carry two full buckets to the well and back.", "Why would I carry full ones to the well?", "That's the hard part." },
    { flag = "friends", "Remember when you fell into the river?", "I was looking for fish.", "You certainly surprised them." },
    { flag = "rivals", "Still here, are you?", "I could ask you the same.", "I was here first.", "That explains the smell." },
    { flag = "rivals", "Nice work over there. Was it meant to lean like that?", "It leans less than yours.", "Mine is leaning on purpose." },
    { flag = "rivals", "You borrowed my rope in spring.", "And I'll bring it back in spring.", "Which spring?", "I never said." },
    { flag = "family", "Have you eaten properly today?", "You ask me that every day.", "And one day you'll say yes." },
    { flag = "family", "You hum just like grandmother did.", "She hummed all day.", "We know. We all know." },
    { flag = "winter", "I wore both my shirts today.", "Both at once?", "The third one is still an idea.", "Hold on to that idea." },
    { flag = "winter", "The bucket was frozen solid this morning.", "Did you get it out?", "I brought the whole thing in. It's a guest now." },
    { flag = "summer", "Too hot for work.", "You said it was too cold in winter.", "I'm waiting for the right day.", "It was a Tuesday. You missed it." },
    { flag = "autumn", "The leaves are coming down early.", "Somebody should sweep them up.", "Somebody should. Lovely person, that somebody." },
    { flag = "spring", "I heard a cuckoo this morning.", "Then you'll have money all year.", "I had two coins in my pocket. Does that count?" },
    { flag = "wet", "If this goes on, we'll need a boat.", "Can you build one?", "I can build something that floats for a while." },
    { flag = "sit", "Ah. Sitting down is the best part of the day.", "You've been sitting since noon.", "It's been a very good day." },
    { flag = "sit", "We should get up soon.", "We should.", "Any moment now." },
    { flag = "evening", "Long day.", "They're all the same length, I'm told.", "Whoever said that never carried stones." },
    { flag = "hungry", "My stomach just answered you.", "What did it say?", "Nothing polite.", "Mine agrees with yours." },
    { flag = "cold", "I can see my own breath at home.", "Then at least you're breathing.", "I'd rather be warm as well." },
    { flag = "food", "The pantry echoes when you open the door.", "Then don't open it.", "It's the only thing it's good for now." },
    { flag = "water", "I'd give my left boot for a cup of water.", "Nobody wants your left boot.", "It's the good one." },
    { flag = "firewood", "Count the logs by the wall. I did.", "And?", "It didn't take long." },
    { flag = "plain", "The same again for supper?", "The same again.", "I had a dream about a pear last night.", "Keep it to yourself, or we'll all want one." },
    { flag = "tax", "Have you heard? The king wants more.", "He always wants more.", "He could try wanting less, for a change." },
    { flag = "newcomer", "We have a new face in the village.", "I saw. Seems all right.", "Give it a week. We all seemed all right at first." },
    { flag = "birth", "A baby in the village! Did you hear?", "Everyone heard. Half the night.", "Strong lungs. That's a good sign." },
    { flag = "building", "It looks good, the new building.", "Straighter than the last one.", "We don't talk about the last one." },

    { "I can't find my good knife.", "Did you look where you left it?", "If I knew where I left it, it wouldn't be lost." },
    { "A hen followed me all the way here.", "What did she want?", "She didn't say. But she was disappointed." },
    { "I dreamed I could fly.", "Where did you go?", "To the well and back. I'm a simple man, even asleep." , man = true },
    { "My left shoe lets the water in.", "And the right one?", "That one lets it out again." },
    { "Somebody snored so loudly last night, the dogs answered.", "Which house?", "I'm too polite to look at you while I say it." },
    { "I've found a faster way to work.", "Tell me.", "I start later, and then I have to hurry." },
    { "My knee says there's a change in the weather.", "Your knee said that last week.", "It's patient. One day it'll be right." },
    { "What would you eat, if you could have anything?", "A pie. A big one.", "With what in it?", "Another pie." },
}

local function flagsOf(talk)
    local flags = { [talk.bond] = true, [SEASONS[talk.time.season] or ""] = true, wet = talk.wet, sit = talk.kind == "sit", evening = partOfDay(talk.time.hour) == "evening",
        hungry = talk.a.lacks.food or talk.b.lacks.food, cold = talk.a.lacks.firewood or talk.b.lacks.firewood }
    for _, fact in ipairs(talk.facts) do flags[fact.flag] = true end
    return flags
end

-- A fitting conversation that was not heard in the last talks, or nil. used = { [position as text] = number of the conversation }.
-- Returns its lines and its position.
Plan.WRITTEN = WRITTEN
local PAUSE_FOR_WRITTEN = 25 -- other conversations before the same one may come again
function Plan.written(talk, used, number)
    local flags, best, bestDice = flagsOf(talk), nil, -1
    for position, text in ipairs(WRITTEN) do
        local fits
        if talk.opener then
            fits = text.on ~= nil and (talk.openerKey or ""):find("^" .. text.on .. "_") ~= nil
        else
            fits = not text.on and (not text.flag or flags[text.flag] == true) and (not text.man or not talk.a.female)
        end
        local last = used[tostring(position)]
        if fits and (not last or number - last > PAUSE_FOR_WRITTEN) then
            -- What fits this moment goes before what always fits.
            local dice = Plan.hash(position .. "/" .. number) + (text.flag and 2000000 or 0)
            if dice > bestDice then best, bestDice = position, dice end
        end
    end
    if not best then return nil end
    local lines, turn = {}, talk.opener and "b" or "a"
    for index, text in ipairs(WRITTEN[best]) do
        lines[index] = { who = turn, text = text }
        turn = turn == "a" and "b" or "a"
    end
    return lines, best
end

return Plan
