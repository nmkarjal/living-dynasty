-- Production balance: one setting for how much experienced gatherers make. vanilla, balanced or realistic.
local Core = require("core")
local Influence = require("influence")
local People = require("people")
local Plan = require("balance_plan")

local Balance = { name = "Production balance" }

local setting = Core.text("production_balance", "balanced")
if not Plan.isSetting(setting) then
    Core.log("production_balance = " .. setting .. " is not a setting I know, so I use balanced")
    setting = "balanced"
end

local joined, reported = false, false

local function speed(person)
    return Plan.factor(setting, person.job, person.level or 1)
end

-- One line per slowed worker, once per loaded village, so the log shows what the setting really does.
local function report()
    reported = true
    local slowed = 0
    for _, person in pairs(People.all()) do
        local factor = speed(person)
        if factor < 1 then
            slowed = slowed + 1
            Core.log(string.format("BALANCE %s, %s level %.0f, mood %.0f: makes %.0f%% of vanilla", person.name, person.job, person.level,
                person.mood, factor * 100))
        end
    end
    Core.log(string.format("BALANCE %s: %.0f workers slowed", setting, slowed))
end

function Balance.worldLoaded()
    reported, joined = false, true
    Influence.join("balance", { speed = speed })
end

function Balance.tick()
    if not joined then return end
    Influence.tick("balance")
    if reported or People.round == 0 then return end
    report()
    -- With vanilla, one round is enough to undo what an earlier setting left in the save.
    if setting == "vanilla" then Balance.stop() end
end

function Balance.stop()
    joined = false
    Influence.leave("balance")
end

function Balance.summary()
    return "Production is " .. setting .. "."
end

return Balance
