-- The village's one shared list of wishes. Modules put on it what they need, the Production Manager gets it made.
local Demand = {}

local lists = {}

-- Goes up when something new is wanted, so the Production Manager knows it should not wait until tomorrow.
Demand.revision = 0

-- True while firewood is so low that nobody else may touch the logs. Set by the Production Manager.
Demand.firewoodShort = false

-- who = name of the module, items = { Log = 33, ... }. isNew = something was added, not just used up.
function Demand.set(who, items, isNew)
    lists[who] = items
    if isNew then Demand.revision = Demand.revision + 1 end
end

-- Everything that is wanted: { Log = 80, Plank = 24 }
function Demand.all()
    local sum = {}
    for _, items in pairs(lists) do
        for item, amount in pairs(items) do sum[item] = (sum[item] or 0) + amount end
    end
    return sum
end

return Demand
