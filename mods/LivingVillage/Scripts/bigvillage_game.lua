-- Everything bigvillage.lua reads from or changes in the game. Names are checked against dumps/run3.
local Core = require("core")
local World = require("world")
local N = require("names")

local Game = {}

-- Struct fields that names.lua doesn't have
local STAGE = { Type = "Type_10_516F173644E7F4378BD4F1A713967AA6", BuildingLimit = "BuildingLimit_7_2B383F2A4DCCF3415AD797A3B00A4043" }
local FIELD = "Field_28_DB0F6D89450FE553DDE6618319FC7170"
local PROGRESS = N.ST_Production_Progress
local STAGES = "/Game/Blueprints/Economy/DT_ListOfDevelopmentStages.DT_ListOfDevelopmentStages"

---------------------------------------------------------------- things that stay the same while a village is loaded
-- One search per loaded village. Everything else hangs on the village manager.
local managers, worldName, tools

local function player()
    return (World.player())
end

-- False when another village is being loaded. Then nothing that was remembered may be touched any more.
function Game.sameWorld()
    local pawn = player()
    local name = Core.nameOf(pawn)
    return name ~= nil and name == worldName
end

function Game.worldLoaded()
    managers, worldName = nil, nil
    local pawn = player()
    local village = Core.first("BP_VillageManager_C")
    if not pawn or not village then return false end
    local systems = village.SystemsManagerReference
    worldName = Core.nameOf(pawn)
    managers = { village = village, mode = systems.GameModeReference, state = systems.GameStateReference, data = systems.DataManagerReference }
    tools = { system = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"),
        ground = StaticFindObject("/Script/NavigationSystem.Default__NavigationSystemV1") }
    return true
end

function Game.you()
    return World.place(player())
end

-- Seconds of play. Stands still while the game is paused, so nobody freezes in a menu.
function Game.seconds()
    return tools.system:GetGameTimeInSeconds(player())
end

function Game.frames()
    return tools.system:GetFrameCount()
end

---------------------------------------------------------------- reading one villager
local keys = {}
local function board(person, name, call)
    keys[name] = keys[name] or FName(name)
    return person.board[call](person.board, keys[name])
end

-- The cheap look, done for everybody again and again. What we remember is checked every time: the game may have put somebody away or
-- given them a new routine, and asking an object that is gone can crash the game.
function Game.look(person)
    if not Core.isValid(person.board) then
        local controller = person.npc.Controller
        local found = Core.isValid(controller) and controller.Blackboard
        person.board = Core.isValid(found) and found or nil
        if not person.board then return World.place(person.npc) end
    end
    return World.place(person.npc), board(person, "ResourceState", "GetValueAsEnum"), board(person, "TaskState", "GetValueAsEnum")
end

function Game.name(npc)
    return Core.try(function() return npc.BP_CharacterStatsComponent.Name:ToString() end) or "?"
end

function Game.job(npc)
    local workplace = World.workplace(npc)
    return workplace and World.buildingName(workplace) or nil
end

function Game.brainRuns(npc)
    return Core.try(function() return npc.Controller.BrainComponent:IsRunning() end) == true
end

-- The closest point with a walking map, or nil. The box is small: 2 m to each side, 5 m up and down.
local function ground(npc, point)
    local found = {}
    local ok = tools.ground:K2_ProjectPointToNavigation(npc, point, found, nil, nil, { X = 200, Y = 200, Z = 500 })
    return ok and found.X and { X = found.X, Y = found.Y, Z = found.Z } or nil
end

local function ahead(from, to, distance)
    local x, y = to.X - from.X, to.Y - from.Y
    local length = math.sqrt(x * x + y * y)
    if length < 1 then return nil end
    local step = math.min(distance, length) / length
    return { X = from.X + x * step, Y = from.Y + y * step, Z = from.Z + (to.Z - from.Z) * step }
end

-- Where they want to go next: the next point of their way, or else the goal itself.
local function goalOf(person)
    local first
    Core.try(function()
        if #person.npc.Paths > 0 then
            local v = person.npc.Paths[1]
            first = { X = v.X, Y = v.Y, Z = v.Z }
        end
    end)
    if first then return first, "way" end
    local v = Core.try(function() return board(person, "TargetLocation", "GetValueAsVector") end)
    -- An empty place on the blackboard is a huge number.
    if v and math.abs(v.X) < 10000000 then return { X = v.X, Y = v.Y, Z = v.Z }, "goal" end
    return nil, "none"
end

-- Everything about one villager who doesn't move. Only for the few who need it.
function Game.details(person)
    local npc, try = person.npc, Core.try
    local here = World.place(npc)
    local goal, kind = goalOf(person)
    local front = goal and ahead(here, goal, 500)
    local facts = {
        brain = Game.brainRuns(npc), moving = try(function() return npc.Controller:GetMoveStatus() end),
        mapHere = try(function() return ground(npc, here) ~= nil end) == true,
        mapAhead = front == nil or try(function() return ground(npc, front) ~= nil end) == true,
    }
    local stage, values = {}, {}
    try(function() npc:AI_GetOptimizationStage(stage) end)
    for _, name in ipairs({ "Task", "CurrentTask", "TaskState", "ResourceState", "CurrentResourceState", "DailyCycle", "NPCBehavior", "Talk" }) do
        values[#values + 1] = name .. "=" .. tostring(try(function() return board(person, name, "GetValueAsEnum") end))
    end
    for _, name in ipairs({ "QuestBlocking", "Follow", "Optimization" }) do
        values[#values + 1] = name .. "=" .. tostring(try(function() return board(person, name, "GetValueAsBool") end))
    end
    facts.text = string.format("map here=%s ahead=%s circle=%s | brain=%s move=%s ticks=%s/%s stage=%s seen=%s | %s to the %s %s, way points=%s | %s | plays %s",
        tostring(facts.mapHere), front and tostring(facts.mapAhead) or "no goal", tostring(try(function() return npc.Controller.NavInvokerRadius end)),
        tostring(facts.brain), tostring(facts.moving), tostring(try(function() return npc:IsActorTickEnabled() end)),
        tostring(try(function() return npc.Controller:IsActorTickEnabled() end)), tostring(stage.optimizationStage), tostring(Game.isSeen(npc)),
        goal and string.format("%.0f m", World.metres(here, goal)) or "?", kind, goal and string.format("(%.0f %.0f %.0f)", goal.X, goal.Y, goal.Z) or "",
        tostring(try(function() return #npc.Paths end)), table.concat(values, " "),
        Core.nameOf(try(function() return npc:GetCurrentMontage() end)) or "nothing")
    return facts
end

-- Was this person on the screen a moment ago?
function Game.isSeen(npc)
    return Core.try(function() return npc:WasRecentlyRendered(0.5) end) ~= false
end

---------------------------------------------------------------- helping somebody who is frozen
-- A point with a walking map a few steps away, first in the direction they want to go.
function Game.groundNearby(person)
    local here = World.place(person.npc)
    local goal = goalOf(person)
    local tries = { goal and ahead(here, goal, 400) }
    for _, side in ipairs({ { 400, 0 }, { -400, 0 }, { 0, 400 }, { 0, -400 } }) do
        tries[#tries + 1] = { X = here.X + side[1], Y = here.Y + side[2], Z = here.Z }
    end
    for _, point in ipairs(tries) do
        local found = ground(person.npc, point)
        if found and World.metres(found, here) > 1.5 then return found end
    end
    return nil
end

function Game.isWorkTime(npc)
    local out = {}
    npc:AI_CheckIsWorkHours(out)
    return out.Success == true
end

-- The game's own function for people of other villages: puts somebody at work or at home, whichever fits the hour.
-- It can refuse, so the result is what really happened.
function Game.sendHomeOrToWork(npc)
    local before, out, toWork = World.place(npc), {}, Game.isWorkTime(npc)
    npc:AI_TeleportToHouseOrWorkplace(not toWork, out)
    local after = World.place(npc)
    return out.Success == true, string.format("%s, the game says %s, moved %.0f m", toWork and "to work" or "home", tostring(out.Success),
        World.metres(before, after))
end

---------------------------------------------------------------- resting
local function isSet(text)
    return text ~= "" and text ~= "None"
end

-- IDs of villagers start with NPC_. Anybody else in the family is a player.
local function isPlayers(id)
    return isSet(id) and id:sub(1, 4) ~= "NPC_"
end

-- What decides whether somebody may rest. What can't be read stays nil, and nil means no.
function Game.restFacts(person)
    local npc, try = person.npc, Core.try
    return {
        job = Game.job(npc),
        task = try(function() return board(person, "Task", "GetValueAsEnum") end),
        special = try(function() return npc.IsStoryNPC or npc.BehaviorTreeName:ToString() ~= "NPC" or npc.BP_CharacterStatsComponent.Dead end),
        quest = Game.isOnQuest(person),
        leaving = Game.isLeaving(npc),
        field = try(function() return Core.isValid(npc.FieldTask[FIELD]) end),
        family = try(function()
            local relations, partner = npc.BP_RelationsComponent, {}
            if isPlayers(relations.PartnerID:ToString()) or isPlayers(relations.MotherID:ToString()) or isPlayers(relations.FatherID:ToString()) then return true end
            for _, id in ipairs(Core.list(relations.SiblingsID, function(text) return text:ToString() end)) do
                if isPlayers(id) then return true end
            end
            npc:AI_CheckIsPlayerPartner(partner)
            return partner.IsPlayerPartner
        end),
    }
end

function Game.isOnQuest(person)
    return Core.try(function()
        return board(person, "QuestBlocking", "GetValueAsBool") or board(person, "Follow", "GetValueAsBool") or person.npc.IsTargetOfTalkGoal
            or isSet(person.npc.QuestNameID:ToString())
    end)
end

function Game.isLeaving(npc)
    return Core.try(function() return npc.Controller.GetOut or npc.ReplicatedGetOut end)
end

-- The walking map is only built around people who are registered for it.
function Game.dropMap(npc)
    return Core.try(function()
        tools.ground:GetNavigationSystem(npc):UnregisterNavigationInvoker(npc)
        return true
    end, "stop the walking map") == true
end

function Game.bringMapBack(npc)
    return Core.try(function()
        local circle = npc.NavigationInvoker
        local radius, removal = circle.TileGenerationRadius, circle.TileRemovalRadius
        if radius <= 0 then radius = npc.Controller.NavInvokerRadius end
        tools.ground:GetNavigationSystem(npc):RegisterNavigationInvoker(npc, radius, math.max(removal, radius))
        return true
    end, "bring back the walking map") == true
end

function Game.hasMap(npc)
    return Core.try(function() return ground(npc, World.place(npc)) ~= nil end) == true
end

---------------------------------------------------------------- the building limit
local function stageText(stage)
    return string.format("%s (%s buildings)", tostring(stage[STAGE.Type]), tostring(stage[STAGE.BuildingLimit]))
end

-- count and the two stages are the game's own numbers. base is the limit of the highest stage you have unlocked.
function Game.cap()
    return Core.try(function()
        local village = managers.village
        return { count = village.NumberOfBuildings, base = village.UnlockedVillageStage[STAGE.BuildingLimit], stage = village.UnlockedVillageStage[STAGE.Type],
            mode = managers.mode.BuildingsLimitMultiplier, state = managers.state.BuildingLimitMultiplier,
            text = string.format("stage now %s, unlocked %s", stageText(village.CurrentVillageStage), stageText(village.UnlockedVillageStage)) }
    end)
end

-- The game keeps the number twice, for the rules and for the screen. Returns what it has afterwards.
function Game.setCap(mode, state)
    Core.try(function()
        managers.mode.BuildingsLimitMultiplier = mode
        managers.state.BuildingLimitMultiplier = state
    end, "building limit")
    return Game.cap()
end

-- What the management page of the book says about buildings, or nil while it was never opened.
function Game.book()
    return Core.try(function()
        local _, controller = World.player()
        local page = controller.UI_PlayerHUDReference.UI_Book.ManagementTabReference
        if not Core.isValid(page) then return nil end
        return page.txt_Buildings:GetText():ToString()
    end)
end

---------------------------------------------------------------- how much is being made
-- Adds what a workplace makes per hour right now, for a few products from position "from" on. Returns where to go on, or nil.
function Game.addRates(building, from, season, rates)
    local list = building.CurrentWorkersProduction
    local last = math.min(#list, from + 7)
    for index = from, last do
        local entry = list[index]
        local perSeason = entry[PROGRESS.NumberPerHour]
        local rate = #perSeason > season and perSeason[season + 1] or 0
        if rate > 0 and not entry[PROGRESS.Overflow] and not entry[PROGRESS.NoResources] and not entry[PROGRESS.NoTool] then
            -- "RoastedMeat_RawMeat" is a way to make RoastedMeat
            local item = entry[PROGRESS.RecipeSettings][N.ST_Production_Recipe.RecipeHandler].RowName:ToString():match("^[^_]+")
            rates[item] = (rates[item] or 0) + rate
        end
    end
    return last < #list and last + 1 or nil
end

---------------------------------------------------------------- the unknown numbers of the study, read once
local function fields(object, names)
    local parts = {}
    for _, name in ipairs(names) do
        parts[#parts + 1] = name .. "=" .. tostring(Core.try(function() return object[name] end))
    end
    return table.concat(parts, " ")
end

-- A list of small jobs. Each returns one line for the log, so they can be spread over ticks.
function Game.numbers(npc)
    return {
        function()
            return "distances: " .. fields(npc.BP_BoostComponent, { "activeRadius", "farRadiusForDisplay", "mediumRadiusForDisplay", "closeRadiusForDisplay",
                "IsBoostEnabled", "ignoreRenderVisibility", "TimeLoopingFunctionCheck" })
        end,
        function()
            return "seconds between two thoughts: " .. fields(npc.BP_BoostComponent, { "TickInterval_Base", "TickInterval_Close", "TickInterval_Medium",
                "TickInterval_Far", "TickInterval_OutOfSight", "TickInterval_OutOfSight_Movement" })
        end,
        function()
            local can = {}
            npc:AI_CanBeOptimized(can)
            return "walking map per person: " .. fields(npc.NavigationInvoker, { "TileGenerationRadius", "TileRemovalRadius" })
                .. " NavInvokerRadius=" .. tostring(npc.Controller.NavInvokerRadius) .. ", the game may put them to sleep: " .. tostring(can.CanBeOptimized)
        end,
        function()
            return "walking map: " .. fields(tools.ground:GetNavigationSystem(npc), { "bGenerateNavigationOnlyAroundNavigationInvokers", "ActiveTilesUpdateInterval",
                "DirtyAreasUpdateFreq", "DataGatheringMode" })
        end,
        function()
            return "walking map size: " .. fields(tools.ground:GetNavigationSystem(npc).MainNavData, { "bFixedTilePoolSize", "TilePoolSize", "TileNumberHardLimit", "TileSizeUU",
                "CellSize", "MaxSimultaneousTileGenerationJobsCount", "bDoFullyAsyncNavDataGathering", "TileSetUpdateInterval", "RuntimeGeneration" })
        end,
        function()
            return "village: " .. fields(managers.village, { "Population", "NumberOfBuildings" }) .. " " .. fields(managers.data, { "NPCsPerTick" })
        end,
        function()
            local _, controller = World.player()
            return "building limit times: rules " .. tostring(managers.mode.BuildingsLimitMultiplier) .. ", screen " .. tostring(managers.state.BuildingLimitMultiplier)
                .. ", menu " .. tostring(Core.try(function() return controller.GameInstanceReference.BuildingsLimitMultiplier end))
        end,
        function()
            local rows, parts = StaticFindObject(STAGES), {}
            for _, name in ipairs(rows:GetRowNames()) do
                parts[#parts + 1] = string.format("%s = %s", name, stageText(rows:FindRow(name)))
            end
            return "village stages: " .. table.concat(parts, ", ")
        end,
    }
end

return Game
