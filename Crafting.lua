-- BarTab: crafting from bars (incl. with the profession window closed), bar frames.
-- Shares BarTab's private namespace; see the top of BarTab.lua.
local _, ns = ...
setfenv(1, ns)

-- Crafting with the profession window closed -------------------------------
--
-- The game only crafts while the recipe's profession is loaded, and it
-- unloads a profession when its window closes. Loading one (OpenTradeSkill)
-- is allowed from a hover or a click, and normally pops up the window via
-- whatever frames listen for TRADE_SKILL_SHOW. Muting those frames for that
-- one event loads the profession without the window ("silent load").
-- Hovering a crafting bar loads its profession ahead of the click; a click
-- loads it if needed and crafts once it's ready. A silently loaded
-- profession is closed again once nothing needs it.
-- (Same approach as the QuickCraft Forever addon.)

silent = {}          -- .waiting, .loaded (profession name), .idle
mutedFrames = {}

-- /bartab debug craft: a timestamped log of crafting steps, saved with
-- /reload, for bug reports.
function CraftLog(message)
    if not settings.debugCraft then return end
    local line = ("%.2f %s"):format(GetTime(), message)
    settings.debugLog = settings.debugLog or {}
    table.insert(settings.debugLog, line)
    while #settings.debugLog > 300 do table.remove(settings.debugLog, 1) end
end

function ProfessionsOpen()
    return ProfessionsFrame ~= nil and ProfessionsFrame.IsShown ~= nil
        and ProfessionsFrame:IsShown() and true or false
end

-- Someone else's profession is showing: a linked one from chat, a guild
-- member's, or an NPC's. Its recipes aren't yours: BarTab reads nothing from
-- it (no new-recipe offers, no recipes you "can make", no colors).
function OthersProfessionShown()
    local api = C_TradeSkillUI
    if not api then return false end
    for _, check in ipairs({ api.IsTradeSkillLinked, api.IsTradeSkillGuild, api.IsTradeSkillGuildMember, api.IsNPCCrafting }) do
        if check then
            local ok, shown = pcall(check)
            if ok and shown then return true end
        end
    end
    return false
end

-- Name and ID of the profession the game has loaded, if any (yours).
function LoadedProfession()
    if not (C_TradeSkillUI and C_TradeSkillUI.GetBaseProfessionInfo) then return nil end
    if OthersProfessionShown() then return nil end
    local ok, info = pcall(C_TradeSkillUI.GetBaseProfessionInfo)
    if ok and type(info) == "table" and info.professionName and info.professionName ~= "" then
        -- The game can report ID 0 (unknown); that's no ID at all.
        local id = tonumber(info.professionID)
        return info.professionName, (id and id > 0) and id or nil
    end
end

-- The profession's skill line ID (165 for Leatherworking), used to load it.
-- An ID of 0 (saved from a moment the game didn't know it) is ignored.
function GetProfessionSkillLine(item)
    if item.skillLineID and item.skillLineID > 0 then return item.skillLineID end
    item.skillLineID = nil
    if C_TradeSkillUI and C_TradeSkillUI.GetTradeSkillLineForRecipe then
        local ok, tradeSkillID, _, parentID =
            pcall(C_TradeSkillUI.GetTradeSkillLineForRecipe, item.recipeID)
        if ok then
            local id = (parentID and parentID > 0) and parentID or tradeSkillID
            if id and id > 0 then
                item.skillLineID = id
                return id
            end
        end
    end
    -- Else by name, from your professions.
    if item.profession and GetProfessions and GetProfessionInfo then
        local indexes = { GetProfessions() }
        for i = 1, 6 do
            if indexes[i] then
                local okInfo, name, _, _, _, _, _, skillLine = pcall(GetProfessionInfo, indexes[i])
                if okInfo and name and skillLine and skillLine > 0
                    and string.lower(name) == string.lower(item.profession) then
                    item.skillLineID = skillLine
                    return skillLine
                end
            end
        end
    end
end

function IsProfessionLoaded(item)
    local name, id = LoadedProfession()
    if not name then return false end
    return name == item.profession
        or (id ~= nil and id == GetProfessionSkillLine(item))
end

function Unmute()
    if not silent.waiting then return end
    silent.waiting = false
    for _, frame in ipairs(mutedFrames) do
        frame:RegisterEvent("TRADE_SKILL_SHOW")
    end
    wipe(mutedFrames)
end

-- Must run from a hover or click. Returns whether the game accepted it.
function SilentLoad(item)
    if InCombatLockdown() or ProfessionsOpen() then return false end
    local skillLine = GetProfessionSkillLine(item)
    if not (skillLine and C_TradeSkillUI.OpenTradeSkill) then return false end

    Unmute()
    if GetFramesRegisteredForEvent then
        for _, frame in ipairs({ GetFramesRegisteredForEvent("TRADE_SKILL_SHOW") }) do
            if not (frame.IsForbidden and frame:IsForbidden()) and not frame.barTabOwn then
                frame:UnregisterEvent("TRADE_SKILL_SHOW")
                mutedFrames[#mutedFrames + 1] = frame
            end
        end
    end
    silent.waiting = true
    silent.profession = item.profession
    silent.token = (silent.token or 0) + 1
    local token = silent.token
    C_Timer.After(1.5, function()
        if silent.token == token then Unmute() end
    end)

    local ok, result = pcall(C_TradeSkillUI.OpenTradeSkill, skillLine)
    if not (ok and result ~= false) then
        Unmute()
        return false
    end
    return true
end

-- The colors of every tracked recipe of the loaded profession, Inactive ones
-- too (bars only note a color when they're drawn). Whether any changed.
-- Runs whenever a profession loads: opening its window, or hovering one of
-- its bars (which loads it quietly, ready for a click). The game won't load
-- a profession without a hover or click, so it can't be done at login.
function RefreshRecipeColors()
    local loaded = LoadedProfession()
    if not loaded then return false end
    settings.recipeColors = settings.recipeColors or {}
    local known = settings.recipeColors[CharacterKey()] or {}
    local changed = false
    for _, item in pairs(trackedItems) do
        local recipeID = item.recipeID or item.forRecipe
        if recipeID and not item.container and not item.altNeed
            and (not item.profession or string.lower(item.profession) == string.lower(loaded)) then
            local before = known[recipeID]
            if RecipeColorForDisplay(recipeID) ~= before then changed = true end
            known = settings.recipeColors[CharacterKey()] or known
        end
    end
    return changed
end

-- TRADE_SKILL_SHOW while muted: the profession loaded without its window.
function OnTradeSkillShow()
    if not silent.waiting then return end
    silent.loaded = silent.profession
    silent.loadedAt = GetTime()
    silent.idle = nil
    -- Next frame, so the muted frames don't receive this event after all.
    C_Timer.After(0, Unmute)
end

-- How long crafts take -------------------------------------------------------
-- The time BarTab saw a recipe take last (settings.craftTimes[recipeID], in
-- seconds), else the cast time the game gives for it. nil if unknown or
-- instant.
castStarts = {}

function CraftSeconds(recipeID)
    local seen = settings.craftTimes and settings.craftTimes[recipeID]
    if seen then return seen end
    local ms
    if C_Spell and C_Spell.GetSpellInfo then
        local ok, info = pcall(C_Spell.GetSpellInfo, recipeID)
        if ok and type(info) == "table" then ms = info.castTime end
    end
    if not ms and GetSpellInfo then
        local ok, _, _, _, castTime = pcall(GetSpellInfo, recipeID)
        if ok then ms = castTime end
    end
    ms = tonumber(ms)
    if ms and ms > 0 then return ms / 1000 end
    return nil
end

-- "about 45 sec", "about 4 min", "about 1 h 20 min".
function FormatDuration(seconds)
    if seconds < 60 then
        return ("about %d sec"):format(math.max(1, math.floor(seconds / 5 + 0.5) * 5))
    end
    local minutes = math.floor(seconds / 60 + 0.5)
    if minutes < 60 then return ("about %d min"):format(minutes) end
    local hours = math.floor(minutes / 60)
    local rest = minutes - hours * 60
    return rest > 0 and ("about %d h %d min"):format(hours, rest) or ("about %d h"):format(hours)
end

-- "about 4 min" for that many crafts of the recipe; nil if unknown or quick.
function BatchTimeText(recipeID, crafts)
    local each = CraftSeconds(recipeID)
    if not (each and crafts and crafts > 0) then return nil end
    local total = each * crafts
    if total < 10 then return nil end
    return FormatDuration(total)
end

function NoteCraftStarted(recipeID)
    castStarts[recipeID] = GetTime()
end

function NoteCraftFinished(recipeID)
    local started = castStarts[recipeID]
    castStarts[recipeID] = nil
    if not started then return end
    local seconds = GetTime() - started
    if seconds > 0.3 and seconds < 900 then
        settings.craftTimes = settings.craftTimes or {}
        settings.craftTimes[recipeID] = math.floor(seconds * 10 + 0.5) / 10
    end
end

-- After crafting in a profession BarTab loaded behind the scenes, keep it
-- loaded this long: a craft asked for right after loading can be ignored
-- (it's no longer part of your key press or click), and the next press only
-- works if it finds the profession still loaded.
SILENT_KEEP = 60

function CraftNow(item, amount)
    CraftLog("CraftRecipe " .. tostring(item.recipeID) .. " x" .. tostring(amount)
        .. " (craftable " .. tostring((GetCraftableCount(item.recipeID))) .. ", loaded silently: " .. tostring(silent.loaded ~= nil) .. ")")
    if silent.loaded then silent.keepUntil = GetTime() + SILENT_KEEP end
    recentlyStopped[item.recipeID] = nil -- a new click: craft it again
    crafting = { id = item.recipeID, amount = amount, done = 0, last = GetTime() }
    local ok, err = CraftCall(item.recipeID, amount)
    -- (An enchant onto a chosen item goes one per click: say what's made.)
    if ok and crafting and crafting.amount and crafting.amount < amount then amount = crafting.amount end
    if not ok then
        crafting = nil
        Print("Craft failed: " .. tostring(err))
        return
    end
    -- A profession just loaded behind the scenes (switching from another,
    -- say Blacksmithing to Mining) can ignore the request without a word,
    -- and asking again outside a click is blocked. No cast after a moment:
    -- say so, and let the next click pick up where this left off.
    local started = crafting
    -- (Allows for the global cooldown after a craft that just finished. Just
    -- loaded behind the scenes, the game takes no craft until the next key
    -- press or click, so say so sooner.)
    local justLoaded = silent.loaded and silent.loadedAt and GetTime() - silent.loadedAt < 1
    local function NoCast()
        if crafting ~= started or started.cast or CastingNow() then return end
        -- The game is asking first ("replace the enchant?"): the craft waits
        -- on your answer, so wait with it.
        local okAsk, asking = pcall(EnchantQuestionShowing)
        if okAsk and asking then
            started.last = GetTime()
            if silent.loaded then silent.keepUntil = GetTime() + SILENT_KEEP end
            C_Timer.After(1, NoCast)
            return
        end
        CraftLog("no cast; waiting for another click")
        crafting = nil
        if chainJob then
            chainJob.paused = true
            chainJob.index = chainJob.index - 1
        end
        if justLoaded then
            Print(("%s is loaded now; press your craft key (or click the bar) again to make %s. The game doesn't take a craft in the same press that loads a profession."):format(
                item.profession or "The profession", GetRecipeName(item.recipeID) or DisplayName(item)))
        else
            Print(("The game didn't start crafting %s; click the bar or press your craft key again (%s is ready now)."):format(
                GetRecipeName(item.recipeID) or DisplayName(item), item.profession or "the profession"))
        end
    end
    C_Timer.After(justLoaded and 1 or 3, NoCast)
    -- Long batches say how long they'll take.
    local each = CraftSeconds(item.recipeID)
    local okGoal, goal = pcall(SkillGoalOf, item)
    if okGoal and goal and amount > 1 then
        Print(("Crafting %s until %s reaches %d (materials for up to %d)."):format(
            GetRecipeName(item.recipeID) or DisplayName(item), item.profession or "your skill", goal, amount))
    elseif each and each * amount >= 30 then
        Print(("Crafting %d %s, %s."):format(amount, GetRecipeName(item.recipeID) or DisplayName(item),
            FormatDuration(each * amount)))
    end
end

function RunCraftJob()
    local job = craftJob
    if not job then return end
    if GetTime() - job.time > 3 then
        craftJob = nil
        Print("Couldn't load " .. (job.item.profession or "the profession")
            .. " to craft " .. DisplayName(job.item) .. ". Try opening its window.")
    elseif IsProfessionLoaded(job.item) then
        craftJob = nil
        CraftNow(job.item, job.amount)
    else
        C_Timer.After(0.1, RunCraftJob)
    end
end

-- Runs from the click. Returns false when it couldn't start (and said why).
function TryCraft(item, amount)
    if InCombatLockdown() then
        Print("Nothing can be crafted in combat.")
        return false
    end
    local unmet = UnmetRequirements(item.recipeID)
    if #unmet > 0 then
        Print(("Can't make %s here: requires %s."):format(
            (item.goal == nil and item.name) or GetRecipeName(item.recipeID) or DisplayName(item), JoinNames(unmet)))
        return false
    end
    if not CraftHasRoom(item.recipeID) then
        Print(("Your bags are full: free a slot for the %s, then click again."):format(
            GetItemNameByID((GetRecipeOutput(item.recipeID))) or GetRecipeName(item.recipeID) or "craft"))
        return false
    end
    if IsProfessionLoaded(item) then
        CraftNow(item, amount)
    elseif ProfessionsOpen() then
        local open = LoadedProfession() or "another profession"
        Print(("Can't make %s while the %s window is open: close it (BarTab opens %s by itself), then click again."):format(
            -- A chain step names what it makes (Copper Bar), a bar its recipe.
            (item.goal == nil and item.name) or GetRecipeName(item.recipeID) or DisplayName(item),
            open, item.profession or "the right profession"))
        return false
    else
        craftJob = { item = item, amount = amount, time = GetTime() }
        if SilentLoad(item) then
            RunCraftJob()
        else
            craftJob = nil
            Print("Open your " .. (item.profession or "profession") .. " window to craft "
                .. DisplayName(item) .. ".")
            return false
        end
    end
    return true
end

-- Room in your bags for what a craft makes: a free slot, a stack of it with
-- room, or an ingredient the craft uses up (its slot comes free). Unknown
-- counts as room.
function CraftHasRoom(recipeID)
    if not recipeID or FreeBagSlots() > 0 then return true end
    local outputID, made = GetRecipeOutput(recipeID)
    if not outputID then return true end
    local _, size = StackCrafts(recipeID)
    local have = CountOwned(outputID)
    if size and have > 0 and (size - have % size) % size >= (made or 1) then return true end
    local ok, reagents = pcall(GetRecipeReagents, recipeID)
    for _, reagent in ipairs((ok and reagents) or {}) do
        if reagent.itemID and reagent.need and CountOwned(reagent.itemID) <= reagent.need then return true end
    end
    return false
end

-- Bag space warnings (settings.bagSpaceWarn, on by default): once when your
-- bags get down to BAG_SPACE_LOW free slots, and once when they're full.
BAG_SPACE_LOW = 2
lastFreeSlots = nil
function CheckBagSpace()
    local free = FreeBagSlots()
    local before = lastFreeSlots
    lastFreeSlots = free
    if settings.bagSpaceWarn == false or before == nil or free >= before then return end
    if free == 0 then
        Print("Your bags are full.")
    elseif free <= BAG_SPACE_LOW and before > BAG_SPACE_LOW then
        Print(("Your bags are nearly full: %d %s left."):format(free, free == 1 and "slot" or "slots"))
    end
end
bagSpaceWatcher = CreateFrame("Frame")
pcall(bagSpaceWatcher.RegisterEvent, bagSpaceWatcher, "BAG_UPDATE_DELAYED")
pcall(bagSpaceWatcher.RegisterEvent, bagSpaceWatcher, "PLAYER_ENTERING_WORLD")
bagSpaceWatcher:SetScript("OnEvent", function()
    C_Timer.After(0.2, function() Safe("bag space", CheckBagSpace)() end)
end)

-- Hovering a crafting bar loads its profession ahead of the click.
function PreloadProfession(item)
    if not (item and item.recipeID) then return end
    -- A click that makes a material in another profession first (smelting
    -- Copper Bar for a Copper Mace) needs that profession ready instead:
    -- the game ignores a craft asked for the moment a profession switches.
    local ok, first = pcall(ChainFirstStep, item)
    local target = (ok and first) or item
    if not IsProfessionLoaded(target) then
        SilentLoad(target)
    end
end

-- The recipe a click on the bar would craft first, as a bar-like table:
-- the bar itself, or the first material its chain would make.
-- Crafting stations and tools ---------------------------------------------------
-- What a recipe needs besides materials (Anvil, Forge, Blacksmith Hammer),
-- straight from the game, live: whether you're by one, or carry it, right
-- now (the profession window needn't be open). Bars name what's missing for
-- what a click would make (a red tag, and "Requires Anvil" in the tooltip,
-- blue when met), glow when a click would craft right here, and a chain makes
-- its materials and stops when the next step needs a station you're not at.

function RecipeRequirements(recipeID)
    if not (recipeID and C_TradeSkillUI and C_TradeSkillUI.GetRecipeRequirements) then return {} end
    local ok, list = pcall(C_TradeSkillUI.GetRecipeRequirements, recipeID)
    if not ok or type(list) ~= "table" then return {} end
    local out = {}
    for _, requirement in ipairs(list) do
        if type(requirement) == "table" and requirement.name and requirement.name ~= "" then
            out[#out + 1] = { name = requirement.name, met = requirement.met and true or false }
        end
    end
    watchedRecipes[recipeID] = true
    return out
end

function UnmetRequirements(recipeID)
    local names = {}
    for _, requirement in ipairs(RecipeRequirements(recipeID)) do
        if not requirement.met then names[#names + 1] = requirement.name end
    end
    return names
end

-- "an Anvil", "a Forge".
function WithArticle(name)
    return (name:match("^[AEIOUaeiou]") and "an " or "a ") .. name
end

-- The recipe bar behind a bar (a recipe bar crafts as its first material bar).
function BarRecipeItem(item)
    if not item or item.container or item.altNeed or item.notLearned then return nil end
    if item.recBar then
        local real = item.recipes and trackedItems[item.recipes[1]]
        return real and real.recipeID and real or nil
    end
    if item.matBar or not item.recipeID then return nil end
    return item
end

-- What a click on the bar would craft here: the recipe itself if you can
-- make one now, else the first step of a chain that ends in a whole craft
-- (smelting the bars for the belt). { recipeID, name, final, plan, unmet,
-- ready }, or nil when a click can't make anything toward it.
function CraftState(item)
    local real = BarRecipeItem(item)
    if not real then return nil end
    makeableCache = makeableCache or {}
    local key = "state:" .. tostring(real.recipeID)
    if makeableCache[key] ~= nil then return makeableCache[key] or nil end
    local state = false
    local done = IsOutputBar(real) and CraftsToTarget(real) <= 0
    if not done then
        local okNow, now = pcall(BarCraftable, real)
        if okNow and now and now >= 1 then
            state = { recipeID = real.recipeID, final = true }
        elseif (settings.chainCraft or "auto") ~= "menu" then
            local ok, plan = pcall(PlanChain, real, 1)
            local step = ok and plan and plan.steps and plan.steps[1]
            if step and step.recipeID then
                state = { recipeID = step.recipeID, name = step.name, plan = plan }
            end
        end
        -- Short only of vendor items (thread, flux), everything else in hand
        -- or makeable: name them (a gray tag), but it's not ready.
        if not state then
            local vendor, steps = {}, {}
            local ok, feasible = pcall(ChainFeasible, real.recipeID, 1, {}, 0, { [real.recipeID] = true },
                steps, real.profession, nil, vendor)
            if ok and feasible and next(vendor) then
                local list = {}
                for _, entry in pairs(vendor) do list[#list + 1] = entry end
                table.sort(list, function(a, b) return a.name < b.name end)
                state = { vendorOnly = true, vendor = list }
            end
        end
    end
    if state and state.vendorOnly then
        state.unmet, state.ready = {}, false
    elseif state then
        state.unmet = UnmetRequirements(state.recipeID)
        state.ready = #state.unmet == 0
    end
    -- Held up only by a station last time, ready now: you walked up to it (or
    -- lit the fire). A quiet ping, if wanted (settings.stationSound).
    local wasBlocked = stationBlocked[real.recipeID]
    stationBlocked[real.recipeID] = (state and not state.ready and not state.vendorOnly) and true or nil
    if (wasBlocked and true or nil) ~= stationBlocked[real.recipeID] then
        CraftLog(("station %s: %s"):format(tostring(real.recipeID),
            stationBlocked[real.recipeID] and ("blocked by " .. table.concat(state.unmet, ", "))
            or (state and "ready" or "nothing to make")))
    end
    if state and state.ready and wasBlocked then PlayStationSound() end
    makeableCache[key] = state
    return state or nil
end

stationBlocked = {} -- recipeID -> true while a station or tool is all it lacks

-- Tooltip: each requirement of the recipe (and of the materials a click would
-- make first), red when you're not by it or don't carry it, blue when you do.
function AddRequirementLines(item)
    local real = BarRecipeItem(item)
    if not real then return end
    local seen, lines = {}, {}
    local function Add(recipeID, forName)
        for _, requirement in ipairs(RecipeRequirements(recipeID)) do
            local text = "Requires " .. requirement.name .. (forName and (" (for " .. forName .. ")") or "")
            if not seen[text] then
                seen[text] = true
                lines[#lines + 1] = { text = text, met = requirement.met }
            end
        end
    end
    Add(real.recipeID)
    local state = CraftState(item)
    if state and state.plan then
        for _, step in ipairs(state.plan.steps or {}) do
            if step.recipeID ~= real.recipeID then
                Add(step.recipeID, step.name or GetRecipeName(step.recipeID))
            end
        end
    end
    for _, line in ipairs(lines) do
        if line.met then
            GameTooltip:AddLine(line.text, 0.35, 0.65, 1)
        else
            GameTooltip:AddLine(line.text, 1, 0.25, 0.25)
        end
    end
    if state and state.vendorOnly then
        local buy = {}
        for _, entry in ipairs(state.vendor) do buy[#buy + 1] = entry.count .. " " .. entry.name end
        GameTooltip:AddLine("Buy at a vendor: " .. JoinNames(buy), 0.75, 0.75, 0.75, true)
    end
    -- At the forge with ore for the belt: say what a click does here.
    if state and state.ready and not state.final then
        local later = UnmetRequirements(real.recipeID)
        if #later > 0 then
            GameTooltip:AddLine(("A click here makes the %s; %s then requires %s."):format(
                state.name or GetRecipeName(state.recipeID) or "materials",
                GetRecipeName(real.recipeID) or DisplayName(real), JoinNames(later)), 0.5, 1, 0.5, true)
        end
    end
end

-- Stations come and go as you walk: each second, check the requirements of
-- recipes the bars have looked at, and refresh the bars when one changes.
watchedRecipes = {}
lastRequirementState = nil
function CheckRequirementChanges()
    if not (C_TradeSkillUI and C_TradeSkillUI.GetRecipeRequirements) then return end
    local ids = {}
    for recipeID in pairs(watchedRecipes) do ids[#ids + 1] = recipeID end
    if #ids == 0 then return end
    table.sort(ids)
    local parts = {}
    for _, recipeID in ipairs(ids) do
        local ok, list = pcall(C_TradeSkillUI.GetRecipeRequirements, recipeID)
        if ok and type(list) == "table" then
            for _, requirement in ipairs(list) do
                if type(requirement) == "table" and not requirement.met then
                    parts[#parts + 1] = recipeID .. ":" .. tostring(requirement.name)
                end
            end
        end
    end
    local now = table.concat(parts, ",")
    if lastRequirementState ~= nil and now ~= lastRequirementState then
        lastRequirementState = now
        UpdateBars()
        return
    end
    lastRequirementState = now
end

-- Sounds to choose from (settings.stationSoundKind), on the main volume
-- channel like the goal alert: the game's names where it has them, else ids.
STATION_SOUNDS = {
    { key = "boop", name = "Boop", kit = "TELL_MESSAGE", id = 3081 },
    { key = "chime", name = "Chime", kit = "IG_QUEST_LIST_COMPLETE", id = 878 },
    { key = "ping", name = "Map ping", kit = "MAP_PING", id = 3175 },
    { key = "bell", name = "Ready check", kit = "READY_CHECK", id = 8960 },
}
function StationSoundChoice()
    for _, choice in ipairs(STATION_SOUNDS) do
        if choice.key == settings.stationSoundKind then return choice end
    end
    return STATION_SOUNDS[1]
end
lastStationSound = 0
function PlayStationSound(force)
    if not force and not settings.stationSound then CraftLog("station ping: setting off") return end
    if not PlaySound then return end
    local now = GetTime and GetTime() or 0
    if not force and now - lastStationSound < 10 then CraftLog("station ping: too soon") return end
    lastStationSound = now
    local choice = StationSoundChoice()
    local sound = (SOUNDKIT and SOUNDKIT[choice.kit]) or choice.id
    local ok, willPlay = pcall(PlaySound, sound, "Master")
    CraftLog(("station ping: sound %s, %s"):format(tostring(sound),
        ok and ("will play " .. tostring(willPlay)) or ("error " .. tostring(willPlay))))
end

function StartRequirementWatch()
    if requirementTicker or not (C_Timer and C_Timer.NewTicker) then return end
    requirementTicker = C_Timer.NewTicker(1, function() Safe("stations", CheckRequirementChanges)() end)
end

function ChainFirstStep(item)
    if (GetCraftableCount(item.recipeID) or 0) >= 1 then return item end
    if (settings.chainCraft or "auto") == "menu" then return item end
    local wanted = ChainWanted(item, GetClickAction("click")) or 1
    local plan = PlanChain(item, wanted) or PlanChain(item, wanted, true) or PartialChainPlan(item, "one")
    local step = plan and plan.steps and plan.steps[1]
    if not step or not step.profession then return item end
    return { recipeID = step.recipeID, profession = step.profession, skillLineID = step.skillLineID,
        name = step.name }
end

-- Closes a silently loaded profession once nothing needs it. Never during a
-- craft: closing would stop a multi-craft partway.
function IsMouseOverCraftBar()
    for _, bar in ipairs(bars) do
        if bar:IsVisible() and bar:IsMouseOver() then return true end
    end
    return false
end

-- Whether you're casting right now (a craft can take a minute or more).
function CastingNow()
    if UnitCastingInfo and UnitCastingInfo("player") then return true end
    if UnitChannelInfo and UnitChannelInfo("player") then return true end
    return false
end

function CraftTick()
    if crafting then
        -- Gone quiet for 20 seconds: the batch has ended without telling us.
        -- Not while a craft is still being cast or the game is repeating it.
        if CastingNow() or IsRepeatingCraft() then
            crafting.last = GetTime()
        elseif GetTime() - crafting.last > 20 then
            CraftLog("batch timed out (nothing for 20 seconds)")
            crafting = nil
        end
    end
    if not silent.loaded then return end
    if ProfessionsOpen() then
        silent.loaded = nil -- the visible window owns it now
    elseif crafting or craftJob or chainJob or IsMouseOverCraftBar() or InCombatLockdown()
        or (EnchantQuestionShowing and EnchantQuestionShowing())
        or CastingNow() or IsRepeatingCraft() or GetTime() < (silent.keepUntil or 0) then
        silent.idle = nil
    else
        silent.idle = (silent.idle or 0) + 0.5
        if silent.idle >= 1.5 then
            silent.loaded, silent.idle, silent.keepUntil = nil, nil, nil
            CraftLog("closing the silently loaded profession (idle)")
            if C_TradeSkillUI.CloseTradeSkill then
                C_TradeSkillUI.CloseTradeSkill()
            end
        end
    end
end
C_Timer.NewTicker(0.5, function()
    local started = PerfStart()
    CraftTick()
    PerfStop("craft tick", started)
end)

-- Opens the profession window on the bar's recipe (Ctrl-click, or "Open
-- recipe" on the right-click menu).
function OpenBarRecipe(itemKey)
    local item = itemKey and trackedItems[itemKey]
    if not item then return end
    -- A recipe or material bar opens (the first of) its recipes.
    if item.virtual then
        local real = item.recipes and item.recipes[1]
        if real and trackedItems[real] then OpenBarRecipe(real) end
        return
    end
    if not item.recipeID or item.container then
        Print(DisplayName(item) .. " has no recipe. Right-click it to assign one, with the recipe selected in the profession window.")
        return
    end
    if InCombatLockdown() then
        Print("Professions can't be opened in combat.")
        return
    end
    -- A profession BarTab loaded without its window has to be closed first,
    -- or opening it again doesn't bring the window up.
    if silent.loaded and not ProfessionsOpen() then
        silent.loaded, silent.idle = nil, nil
        if C_TradeSkillUI.CloseTradeSkill then pcall(C_TradeSkillUI.CloseTradeSkill) end
    end
    Unmute()
    local recipeID = item.recipeID
    if C_TradeSkillUI.OpenRecipe and pcall(C_TradeSkillUI.OpenRecipe, recipeID) then
        C_Timer.After(0.3, function() SelectRecipeInWindow(recipeID) end)
        return
    end
    local skillLine = GetProfessionSkillLine(item)
    if skillLine and C_TradeSkillUI.OpenTradeSkill and pcall(C_TradeSkillUI.OpenTradeSkill, skillLine) then
        C_Timer.After(0.3, function() SelectRecipeInWindow(recipeID) end)
    else
        Print("Couldn't open " .. (item.profession or "the profession") .. ". Try opening its window yourself.")
    end
end

-- Selects the recipe once the profession window is up, if the game didn't.
function SelectRecipeInWindow(recipeID, tries)
    tries = tries or 0
    if not ProfessionsOpen() then
        if tries < 10 then
            C_Timer.After(0.2, function() SelectRecipeInWindow(recipeID, tries + 1) end)
        end
        return
    end
    if GetSelectedRecipeID() == recipeID then return end
    local page = ProfessionsFrame.CraftingPage
    local list = page and page.RecipeList
    local ok, info = pcall(C_TradeSkillUI.GetRecipeInfo, recipeID)
    if list and list.SelectRecipe and ok and info then
        pcall(list.SelectRecipe, list, info, true)
    elseif page and page.SelectRecipe and ok and info then
        pcall(page.SelectRecipe, page, info)
    end
end

-- action: what to do ("one", "fit", "max"); by default whatever this click
-- (with its modifier) is set to do.
function CraftItem(itemKey, action)
    lastCraftClick = GetTime() -- (your click or key press: see AnswerEnchantQuestion)
    local item = trackedItems[itemKey]
    if item and item.notLearned then
        local okWhere, where = pcall(RecipeSources, item.recipeName)
        where = okWhere and where or {}
        Print("You haven't learned " .. (item.recipeName or DisplayName(item)) .. " yet"
            .. (item.needSkill and (" (needs " .. item.needSkill .. ")") or "")
            .. (#where > 0 and (". " .. table.concat(where, "; ")) or "") .. ".")
        return
    end

    if item and item.container then
        local count, full = GetFillState(item)
        if not full then
            Print("Still need " .. (item.goal - count) .. " more " .. item.name .. ".")
        elseif not FindFullStack(item.name, item.goal) and not InCombatLockdown() then
            if MergeStacks(item.name) then
                Print("Combining your " .. item.name .. " stacks; click again when the bar says Ready.")
            else
                Print("Couldn't combine your " .. item.name .. " stacks into one of "
                    .. item.goal .. "; it may not stack that high.")
            end
        elseif InCombatLockdown() then
            Print("Can't use items in combat.")
        else
            Print("Click the bar itself (not the name) to use " .. item.container.name .. ".")
        end
        return
    end

    if item and item.matBar then
        HandleMaterialBarClick(item)
        return
    end
    -- A recipe bar crafts like the recipe's own bars (the first of them).
    if item and item.recBar then
        local real = item.recipes and item.recipes[1]
        if real and trackedItems[real] then CraftItem(real, action) end
        return
    end
    if item and item.altNeed then
        if CraftForAlt(item) then return end
        Print(("%s's bars need %d %s; gather them and BarTab offers to mail them at a mailbox."):format(
            item.altName, item.goal, item.name))
        return
    end
    if not item or not item.recipeID then
        Print("No recipe assigned to this item.")
        return
    end

    -- What this click does is chosen in the settings window.
    local chosen = action or GetClickAction(CurrentModifier())
    -- Short of a material you can make: make it first (settings.chainCraft).
    if chosen ~= "none" and TryChainCraft(item, chosen) then return end
    local amount, problem = ResolveCraftAmount(item, chosen)
    if not amount then
        if problem then Print(ChainBlockedText(item) or problem) end
        return
    end
    -- A bar for what the recipe makes: craft only what's still missing.
    if IsOutputBar(item) then
        local crafts = CraftsToTarget(item)
        if crafts <= 0 then
            Print(("You already have %d %s."):format(CountItem(item), item.name))
            return
        end
        if chosen ~= "one" then
            local craftable = GetCraftableCount(item.recipeID)
            amount = craftable and math.min(craftable, crafts) or crafts
        end
    end

    -- Say what's missing rather than letting the game quietly refuse.
    local craftable = GetCraftableCount(item.recipeID)
    if craftable and craftable < 1 then
        local short = {}
        for _, reagent in ipairs(GetRecipeReagents(item.recipeID) or {}) do
            if reagent.have < reagent.need then
                local okNote, note = pcall(AltNote, reagent.itemID, reagent.name)
                short[#short + 1] = reagent.name .. " (" .. reagent.have .. "/" .. reagent.need
                    .. ((okNote and note) and ("; " .. note) or "") .. ")"
            end
        end
        local claimed = ClaimedByEarlierText(item.recipeID)
        local chainText = ChainBlockedText(item)
        if chainText then
            Print(chainText .. (claimed or ""))
            return
        end
        -- A "Make until I have..." bar: what the rest of it is short of too
        -- ("for all 2, also 1 Turtle Scale"), vendor items aside.
        local rest = ""
        if IsOutputBar(item) then
            local crafts = CraftsToTarget(item)
            if crafts > 1 then
                local more = {}
                for _, reagent in ipairs(GetRecipeReagents(item.recipeID) or {}) do
                    local lacking = reagent.need * crafts - reagent.have
                    if lacking > 0 and reagent.have >= reagent.need
                        and not IsVendorMaterial({ name = reagent.name, itemID = reagent.itemID }) then
                        more[#more + 1] = lacking .. " " .. reagent.name
                    end
                end
                if #more > 0 then
                    rest = (" For all %d, also %s."):format(crafts, JoinNames(more, 4))
                end
            end
        end
        Print("Can't craft " .. DisplayName(item) .. " yet"
            .. (#short > 0 and (": missing " .. table.concat(short, ", ")) or "") .. "." .. rest .. (claimed or ""))
        return
    end

    TryCraft(item, amount)
end

function CreateBar(key, barID)
    local bar = CreateFrame("StatusBar", nil, UIParent)
    bar:SetSize(240, 20)
    bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
    bar:SetMinMaxValues(0, 1)
    bar:SetValue(0)

    local background = bar:CreateTexture(nil, "BACKGROUND")
    background:SetAllPoints()
    background:SetColorTexture(0.08, 0.08, 0.08, 0.85)

    local text = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    -- Keep the text inside the bar; anything too long is cut off with "...".
    text:SetPoint("LEFT", 4, 0)
    text:SetPoint("RIGHT", -4, 0)
    text:SetJustifyH("CENTER")
    if text.SetWordWrap then text:SetWordWrap(false) end
    bar.text = text
    bar.isBar = true

    -- Shown on the bar you're about to drop onto while Ctrl-dragging.
    local dropHighlight = bar:CreateTexture(nil, "OVERLAY")
    dropHighlight:SetAllPoints()
    dropHighlight:SetColorTexture(1, 0.82, 0, 0.35)
    dropHighlight:Hide()
    bar.dropHighlight = dropHighlight

    bar:EnableMouse(true)

    -- Refresh the tooltip if Shift or Alt is pressed or released while
    -- hovering (only watched while the mouse is over the bar).
    local function WatchModifiers(self)
        if not self:IsMouseOver() then
            self:SetScript("OnUpdate", nil)
            return
        end
        local modifiers = (IsShiftKeyDown() and 1 or 0) + (IsAltKeyDown() and 2 or 0)
        if modifiers ~= self.lastModifiers then
            self.lastModifiers = modifiers
            ShowBarTooltip(self)
        end
    end

    bar:SetScript("OnEnter", function(self)
        ShowBarTooltip(self)
        PreloadProfession(trackedItems[self.itemKey])
        self.lastModifiers = (IsShiftKeyDown() and 1 or 0) + (IsAltKeyDown() and 2 or 0)
        self:SetScript("OnUpdate", WatchModifiers)
    end)

    bar:SetScript("OnLeave", function(self)
        GameTooltip:Hide()
        self:SetScript("OnUpdate", nil)
    end)

    bar:SetScript("OnMouseDown", function(self, button)
        if button == "LeftButton" and IsControlKeyDown() then
            self.dragStarted = true
            BeginDrag(self)
        end
    end)

    bar:SetScript("OnMouseUp", function(self, button)
        if button == "RightButton" then
            ShowItemMenu(self, self.itemKey)
            return
        end
        if button ~= "LeftButton" then return end

        -- A Ctrl-drag never crafts. Dropped on another bar it reorders;
        -- released on the same bar it's a Ctrl-click: open the recipe.
        if self.dragStarted then
            self.dragStarted = nil
            if not EndDrag() then OpenBarRecipe(self.itemKey) end
            return
        end

        CraftItem(self.itemKey)
    end)

    bar.itemKey = key
    bars[#bars + 1] = bar
    barsByKey[barID] = bar
    return bar
end

-- Each section keeps its own bar per item. When an item moves to another
-- section (e.g. after assigning a recipe), it gets a new bar there, so the old
-- section tidying up its bar can't hide the one now in use.
function GetBar(key, section)
    local barID = (section or "") .. "\0" .. key
    return barsByKey[barID] or CreateBar(key, barID)
end


-- After a craft ----------------------------------------------------------------
-- Each recipe bar can be kept (default), moved to Inactive, or untracked once
-- its recipe has been crafted (the whole batch): item.afterCraft.
AFTER_CRAFT_MODES = {
    { key = "keep", name = "Keep the bar", phrase = "keep the bar" },
    { key = "inactive", name = "Move to Inactive", phrase = "move to Inactive" },
    { key = "untrack", name = "Untrack", phrase = "untrack" },
}

function IsTrackedRecipe(recipeID)
    for _, item in pairs(trackedItems) do
        if item.recipeID == recipeID and not item.container then
            return true
        end
    end
    return false
end

-- reason: said instead of "crafted" when something else finished the
-- recipe's job (its appearance got collected).
function AfterCraftDone(recipeID, reason, tries)
    if not recipeID then return end
    CraftLog("after-craft check " .. tostring(recipeID) .. (reason and (" (" .. reason .. ")") or ""))
    if not reason and not tries then Safe("appearances", RemindToEquip)(recipeID) end
    -- Counting down: the rule waits until no crafts are left.
    if not reason then
        local left = CraftsLeft(recipeID)
        if left and left > 0 then return end
        -- "Make until I have...": the rule waits until you have that many.
        -- What you made can reach your bags a moment after the materials
        -- leave them, so look again a few times before deciding.
        for _, item in pairs(trackedItems) do
            if item.recipeID == recipeID and not item.container and IsOutputBar(item)
                and CraftsToTarget(item) > 0 then
                CraftLog("after-craft waits: " .. CountItem(item) .. " of " .. tostring(item.goal))
                if (tries or 0) < 4 then
                    C_Timer.After(1, function()
                        bagsDirty = true
                        Safe("after crafting", AfterCraftDone)(recipeID, nil, (tries or 0) + 1)
                    end)
                end
                return
            end
        end
        -- Bars working toward a skill level: the rule waits for the level
        -- (running out of materials isn't done); the level's own stop rule
        -- takes over when you get there.
        for _, item in pairs(trackedItems) do
            if item.recipeID == recipeID and not item.container and item.skillGoal then
                local rank = GetProfessionSkill(item)
                if not rank or rank < item.skillGoal then
                    CraftLog("after-craft waits: skill " .. tostring(rank) .. " of " .. item.skillGoal)
                    return
                end
            end
        end
        -- A stop rule says how long to keep it ("stop tracking at 240", "when
        -- it turns gray"): that wins over untracking or shelving it after a
        -- craft (an appearance recipe comes with "untrack after crafting").
        -- The stop rule removes it when it's reached.
        for _, item in pairs(trackedItems) do
            if item.recipeID == recipeID and not item.container
                and (item.afterCraft == "untrack" or item.afterCraft == "inactive") then
                if item.untilSkill then
                    local rank = GetProfessionSkill(item)
                    if not rank or rank < item.untilSkill then
                        CraftLog("after-craft waits for the stop rule: skill " .. tostring(rank) .. " of " .. item.untilSkill)
                        return
                    end
                elseif item.untilColor then
                    local color = GetRecipeColor(recipeID)
                    if AtMaxSkill(item) then color = "gray" end
                    if not color or COLOR_RANK[color] < (COLOR_RANK[item.untilColor] or 9) then
                        CraftLog("after-craft waits for the stop rule: " .. tostring(color) .. ", stops at " .. item.untilColor)
                        return
                    end
                end
            end
        end
    end
    -- The rule is the recipe's: if any of its bars has one, it applies to
    -- them all (set from one bar before 1.60.1.21, it could be on just one
    -- ingredient's bar, leaving the rest of the recipe behind).
    local mode
    for _, item in pairs(trackedItems) do
        if item.recipeID == recipeID and not item.container then
            if item.afterCraft == "untrack" then mode = "untrack"
            elseif item.afterCraft == "inactive" and not mode then mode = "inactive" end
        end
    end
    local moved, removed, name = 0, 0, nil
    for key, item in pairs(trackedItems) do
        if item.recipeID == recipeID and not item.container then
            item.afterCraft = mode
            if item.afterCraft == "untrack" then
                trackedItems[key] = nil
                removed = removed + 1
                name = name or DisplayName(item)
            elseif item.afterCraft == "inactive" and not item.inactive then
                item.inactive = true
                if item.countFrom then -- full size again in Inactive
                    item.goal, item.countFrom, item.countDone = item.countFrom, nil, nil
                end
                moved = moved + 1
                name = name or DisplayName(item)
            end
        end
    end
    -- Bars the rule kept (countdown run out) go to Inactive at full size.
    local restart = not reason and CraftsLeft(recipeID) == 0
    if moved + removed == 0 then
        if restart then RestartCountdown(recipeID) end
        return
    end
    if removed > 0 and settings.recipeFocus and not IsTrackedRecipe(recipeID) then
        settings.recipeFocus[recipeID] = nil
    end
    UpdateBars()
    local parts = {}
    if removed > 0 then parts[#parts + 1] = "untracked " .. removed .. " bar(s)" end
    if moved > 0 then parts[#parts + 1] = "moved " .. moved .. " bar(s) to Inactive" end
    Print(name .. " " .. (reason or "crafted") .. "; " .. table.concat(parts, ", ") .. ".")
    if restart then RestartCountdown(recipeID) end
end

-- Right-click submenu for a recipe bar. allBars: set it on every bar of the
-- recipe (the rule is about the recipe, so the bar menu and the profession
-- window's BarTab button both do).
function AfterCraftMenuEntry(item, allBars)
    local current = item.afterCraft or "keep"
    local choices = {}
    for _, mode in ipairs(AFTER_CRAFT_MODES) do
        choices[#choices + 1] = {
            mode.name,
            function()
                local value = (mode.key ~= "keep") and mode.key or nil
                if allBars then
                    for _, other in pairs(trackedItems) do
                        if other.recipeID == item.recipeID and not other.container then
                            other.afterCraft = value
                        end
                    end
                else
                    item.afterCraft = value
                end
                Print(DisplayName(item) .. ": after crafting, " .. mode.phrase .. ".")
            end,
            selected = current == mode.key,
        }
    end
    return { "After crafting", choices = choices }
end

function AfterCraftLabel(item)
    for _, mode in ipairs(AFTER_CRAFT_MODES) do
        if mode.key == item.afterCraft and mode.key ~= "keep" then return mode.phrase end
    end
end

-- Called on each successful craft cast. Crafts BarTab started finish when
-- their count is reached; crafts from the profession window when the
-- window's queue (Create All / a typed amount) runs out.
-- The rules wait for the bag update that takes the craft's materials out of
-- your bags. Run before that, a removed bar's share of a shared material
-- would briefly go to the other bars, counting materials already used up
-- (and could set off their goal alerts).
pendingAfterCraft = {}

function QueueAfterCraft(recipeID)
    pendingAfterCraft[recipeID] = true
    -- In case no bag update comes (nothing left the bags), go ahead anyway.
    C_Timer.After(2, function()
        ApplyCountdowns()
        if pendingAfterCraft[recipeID] then
            pendingAfterCraft[recipeID] = nil
            AfterCraftDone(recipeID)
        end
    end)
end

function RunPendingAfterCraft()
    if not next(pendingAfterCraft) and not next(pendingCountdown) then return end
    -- Next frame, once the bag counts have refreshed.
    C_Timer.After(0.1, function()
        ApplyCountdowns()
        for recipeID in pairs(pendingAfterCraft) do
            pendingAfterCraft[recipeID] = nil
            AfterCraftDone(recipeID)
        end
    end)
end

-- Counting down --------------------------------------------------------------
-- With "Count down as you craft" (item.countDown, or settings.countDownDefault
-- for bars not set either way), each craft lowers the goal of each of the
-- recipe's ingredient bars by one craft's worth: 8/32 Bolt of Linen Cloth
-- for 8 Red Linen Bags becomes 4/28 after one, not 4/32. The After crafting
-- rule then waits for the count to run out; with "keep the bar" the bars go
-- back to their full size for another round. Like the rule, the countdown
-- waits for the bag update, so a bar never briefly counts materials the
-- craft already used.
pendingCountdown = {} -- recipeID -> crafts not yet counted down

function CountsDown(item)
    if item.container or not item.recipeID then return false end
    if item.skillGoal then return false end -- sized by skill instead
    if item.countDown ~= nil then return item.countDown end
    return settings.countDownDefault and true or false
end

-- The recipe's ingredient bars that count down, each with its per-craft amount.
function CountdownBars(recipeID)
    local list = {}
    for key, item in pairs(trackedItems) do
        if item.recipeID == recipeID and CountsDown(item) then
            local need = GetReagentQuantity(recipeID, item.name)
            if need and need > 0 then list[#list + 1] = { key = key, item = item, need = need } end
        end
    end
    return list
end

-- Crafts left before the countdown runs out (nil: the recipe doesn't count down).
function CraftsLeft(recipeID)
    local left
    for _, entry in ipairs(CountdownBars(recipeID)) do
        local crafts = entry.item.countDone and 0
            or math.floor(((entry.item.goal or 0) - (entry.item.start or 0)) / entry.need)
        left = math.min(left or crafts, crafts)
    end
    return left
end

function QueueCountdown(recipeID)
    pendingCountdown[recipeID] = (pendingCountdown[recipeID] or 0) + 1
    C_Timer.After(2, ApplyCountdowns)
end

function ApplyCountdowns()
    if not next(pendingCountdown) then return end
    CraftLog("countdown applied")
    local changed = false
    for recipeID, crafts in pairs(pendingCountdown) do
        pendingCountdown[recipeID] = nil
        for _, entry in ipairs(CountdownBars(recipeID)) do
            local item = entry.item
            item.countFrom = item.countFrom or item.goal
            local goal = item.goal - entry.need * crafts
            if goal <= (item.start or 0) then
                -- Last craft: the bar keeps its size until the After
                -- crafting rule deals with it (a goal of nothing would count
                -- as reached and set off its alert).
                item.countDone = true
            else
                item.goal = goal
            end
            changed = true
        end
    end
    if changed then UpdateBars() end
end

-- Countdown ran out and the bars are kept: they move to Inactive at full
-- size, out of the way but ready to use again.
function RestartCountdown(recipeID)
    local name
    for _, entry in ipairs(CountdownBars(recipeID)) do
        local item = entry.item
        if item.countFrom then
            item.goal, item.countFrom, item.countDone = item.countFrom, nil, nil
            item.inactive = true
            name = name or DisplayName(item)
        end
    end
    if name then
        UpdateBars()
        Print(name .. ": all crafts done; its bars moved to Inactive (full size again, for next time).")
    end
end

-- Sizing a recipe's bars by crafts (right-click > Crafts): 1, 5, 10, or as
-- many as it takes to reach the next multiple of 5 in the profession (at
-- 162 Leatherworking: 3 crafts, to 165), assuming a skill point a craft.
function SizeRecipeBars(recipeID, crafts, quiet)
    local name
    for key, item in pairs(trackedItems) do
        if item.recipeID == recipeID and not item.container then
            local need = GetReagentQuantity(recipeID, item.name)
            if need and need > 0 then
                item.goal = (item.start or 0) + need * crafts
                item.countFrom, item.countDone = nil, nil
                item.skillGoal = nil -- a size you picked replaces the skill sizing
                -- A size you just picked isn't a goal you just reached: no alert.
                goalReached[key] = nil
                name = name or DisplayName(item)
            end
        end
    end
    if name and not quiet then
        UpdateBars()
        Print(name .. ": bars sized for " .. crafts .. (crafts == 1 and " craft." or " crafts."))
    end
end

-- How many crafts the recipe's bars are sized for now (nil if unknown).
function SizedCrafts(item)
    local need = GetReagentQuantity(item.recipeID, item.name)
    if not need or need <= 0 then return nil end
    return math.floor(((item.goal or 0) - (item.start or 0)) / need)
end

function CraftsMenuEntry(item)
    if not GetReagentQuantity(item.recipeID, item.name) then return nil end
    local current = SizedCrafts(item)
    local choices = {}
    for _, crafts in ipairs({ 1, 5, 10 }) do
        choices[#choices + 1] = {
            crafts == 1 and "1 craft" or (crafts .. " crafts"),
            function() SizeRecipeBars(item.recipeID, crafts) end,
            selected = current == crafts,
        }
    end
    local skill, profession, cap = GetProfessionSkill(item)
    if skill then
        local tier = (math.floor(skill / 5) + 1) * 5
        if cap and cap > 0 then tier = math.min(tier, cap) end
        local crafts = tier - skill
        if crafts > 0 then
            choices[#choices + 1] = {
                ("To %s %d (%d %s)"):format(profession or "skill", tier, crafts, crafts == 1 and "craft" or "crafts"),
                function() SizeRecipeBars(item.recipeID, crafts) end,
                selected = current == crafts,
            }
        end
    end
    -- As many crafts as this bar's material in your bags covers (37 Heavy
    -- Leather at 8 a craft: 4). Other ingredients (thread, dye) can be bought.
    local need = GetReagentQuantity(item.recipeID, item.name)
    local have = CountItem(item)
    local fromBags = need and need > 0 and math.floor(have / need) or 0
    if fromBags > 0 then
        choices[#choices + 1] = {
            ("Use all your %s (%d %s)"):format(item.name, fromBags, fromBags == 1 and "craft" or "crafts"),
            function() SizeRecipeBars(item.recipeID, fromBags) end,
            selected = current == fromBags,
        }
    end
    -- A full stack of what the recipe makes (10 Heavy Armor Kits: 10 crafts).
    local stackCrafts, stackSize = StackCrafts(item.recipeID)
    if stackCrafts then
        choices[#choices + 1] = {
            stackCrafts == stackSize
                and ("A full stack (%d crafts)"):format(stackCrafts)
                or ("A full stack of %d (%d %s)"):format(stackSize, stackCrafts, stackCrafts == 1 and "craft" or "crafts"),
            function() SizeRecipeBars(item.recipeID, stackCrafts) end,
            selected = current == stackCrafts,
        }
    end
    -- One dot: the first choice matching the bars' size, else "Other amount".
    local matched = false
    for _, choice in ipairs(choices) do
        if choice.selected and matched then choice.selected = false end
        if choice.selected then matched = true end
    end
    choices[#choices + 1] = {
        "Other amount...",
        function() AskCraftCount(item.recipeID, current) end,
        selected = current ~= nil and not matched and not item.skillGoal,
    }
    -- Change what the bars are for: a goal for what the recipe makes, or a
    -- skill level.
    local outputID = GetRecipeOutput(item.recipeID)
    local outputName = outputID and GetItemNameByID(outputID)
    if outputName then
        choices[#choices + 1] = { "Until I have... (" .. outputName .. ")",
            function() AskMakeGoal(item.recipeID) end, selected = false }
    end
    choices[#choices + 1] = { "Until I reach a skill level...",
        function() AskSkillGoal(item.recipeID) end, selected = item.skillGoal ~= nil }
    if item.skillGoal then
        for _, choice in ipairs(choices) do
            if choice[1] ~= "Until I reach a skill level..." then choice.selected = false end
        end
        choices[#choices][1] = ("Until I reach a skill level... (%d)"):format(item.skillGoal)
    end
    return { "Crafts" .. (current and (" (" .. current .. ")") or ""), choices = choices }
end

-- Crafts for a "Make until I have..." bar: its target, or a different purpose.
function GoalCraftsMenuEntry(item)
    return { ("Crafts (until %d)"):format(item.goal), choices = {
        { ("Change target... (now %d)"):format(item.goal),
            function() AskMakeGoal(item.recipeID, item.goal) end, selected = true },
        { "Until I reach a skill level...", function() AskSkillGoal(item.recipeID) end, selected = false },
        { "Track its ingredients instead", function() GoalToIngredients(item) end, selected = false },
    } }
end

-- The recipe's "Make until I have..." bar, if any, removed.
function RemoveGoalBar(recipeID)
    for key, item in pairs(trackedItems) do
        if item.recipeID == recipeID and IsOutputBar(item) then
            trackedItems[key] = nil
        end
    end
end

-- From a goal bar back to an ingredient bar (the recipe's main ingredient),
-- sized for the crafts still to go (at least one).
function GoalToIngredients(item)
    local recipeID = item.recipeID
    local reagents = GetRecipeReagents(recipeID)
    if not reagents or #reagents == 0 then
        Print("Couldn't read this recipe's ingredients.")
        return
    end
    local crafts = math.max(1, CraftsToTarget(item))
    RemoveGoalBar(recipeID)
    local main = reagents[MainReagentIndex(reagents)]
    AssignMaterial(main.name, recipeID, 0, main.need * crafts)
    UpdateBars()
    Print(("%s: tracking %s for %d %s instead."):format(GetRecipeName(recipeID) or DisplayName(item),
        main.name, crafts, crafts == 1 and "craft" or "crafts"))
end

-- How many crafts make a full stack of what the recipe makes, and the stack
-- size; nil if it doesn't stack (or isn't known yet).
function StackCrafts(recipeID)
    local outputID, made = GetRecipeOutput(recipeID)
    if not outputID then return nil end
    local size
    if C_Item and C_Item.GetItemMaxStackSizeByID then
        local ok, value = pcall(C_Item.GetItemMaxStackSizeByID, outputID)
        if ok then size = tonumber(value) end
    end
    if not size then
        local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
        if getInfo then
            local results = { pcall(getInfo, outputID) }
            if results[1] then size = tonumber(results[9]) end
        end
    end
    if not size or size <= 1 then return nil end
    return math.ceil(size / math.max(1, made or 1)), size
end

-- "Other amount..." under Crafts: size the recipe's bars for any number.
function AskCraftCount(recipeID, current)
    if not (StaticPopupDialogs and StaticPopup_Show) then return end
    StaticPopupDialogs.BARTAB_CRAFT_COUNT = StaticPopupDialogs.BARTAB_CRAFT_COUNT or {
        text = "Size the bars of %s for how many crafts?",
        button1 = OKAY or "OK",
        button2 = CANCEL or "Cancel",
        hasEditBox = true,
        maxLetters = 4,
        OnShow = function(self, data)
            local box = self.editBox or self.EditBox
            if box then
                box:SetText(data.current and tostring(data.current) or "")
                box:HighlightText()
                box:SetFocus()
            end
        end,
        OnAccept = function(self, data)
            local box = self.editBox or self.EditBox
            ApplyCraftCount(data.recipeID, box and box:GetText())
        end,
        EditBoxOnEnterPressed = function(box, data)
            local parent = box:GetParent()
            data = data or parent.data
            ApplyCraftCount(data.recipeID, box:GetText())
            parent:Hide()
        end,
        EditBoxOnEscapePressed = function(box) box:GetParent():Hide() end,
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
    }
    StaticPopup_Show("BARTAB_CRAFT_COUNT", GetRecipeName(recipeID) or "this recipe", nil,
        { recipeID = recipeID, current = current })
end

function ApplyCraftCount(recipeID, text)
    local crafts = tonumber(text)
    if not crafts or crafts < 1 then
        Print("Give a number of crafts, 1 or more.")
        return
    end
    SizeRecipeBars(recipeID, math.floor(crafts))
end

-- Right-click toggle for a recipe bar (all of the recipe's bars together).
function CountdownMenuEntry(item)
    -- Bars sized for a skill level count down a craft's worth for each skill
    -- point instead (a craft without a point leaves them as they are).
    if item.skillGoal then
        local function On() return item.countDown ~= false end
        return {
            "Count down as you skill up",
            function()
                local on = not On()
                for _, other in pairs(trackedItems) do
                    if other.recipeID == item.recipeID and not other.container and other.skillGoal then
                        other.countDown = on
                    end
                end
                Print(DisplayName(item) .. (on
                    and (": each skill point takes one craft's worth off its bars, so they show about how many crafts are left to "
                        .. item.skillGoal .. ".")
                    or ": bars keep their size as you craft."))
                if on then Safe("skill", ResizeSkillGoalBars)() end
                UpdateBars()
            end,
            selected = On(),
            isSelected = On,
            check = true,
        }
    end
    return {
        "Count down as you craft",
        function()
            local on = not CountsDown(item)
            for _, other in pairs(trackedItems) do
                if other.recipeID == item.recipeID and not other.container then
                    other.countDown = on
                    if not on then other.countFrom, other.countDone = nil, nil end
                end
            end
            Print(DisplayName(item) .. (on
                and ": each craft now takes one craft's worth off its bars."
                or ": bars keep their size as you craft."))
            UpdateBars()
        end,
        selected = CountsDown(item),
        isSelected = function() return CountsDown(item) end,
        check = true,
    }
end

-- A craft is starting that may bring the skill to a recipe's stop level
-- (one point short of it). Stop the batch now and let this craft finish;
-- waiting for the skill-up is too late, as the next craft has begun by then
-- (and addons can't cancel a craft in progress). An orange recipe always
-- gives the point; a yellow or green one may not, and then a click carries
-- on toward it.
-- recentlyStopped: recipes a stop rule just ended (and may have untracked),
-- so a batch the game carries on with anyway is stopped again.
recentlyStopped = {}

function OnCraftStarted(recipeID)
    NoteCraftStarted(recipeID)
    local stoppedAt = recentlyStopped[recipeID]
    if stoppedAt and GetTime() - stoppedAt < 20 then
        CraftLog("batch of " .. tostring(recipeID) .. " carried on after its stop; stopping again")
        EndBatch()
        crafting = nil
    end
    if not IsTrackedRecipe(recipeID) then return end
    -- A "Make until I have..." goal this craft will reach (a craft always
    -- makes its item): stop the batch now, while this is the last craft.
    -- Checking after it finishes is too late; the next has begun by then.
    for _, item in pairs(trackedItems) do
        if item.recipeID == recipeID and not item.inactive and IsOutputBar(item) then
            local _, made = GetRecipeOutput(recipeID)
            local have = CountItem(item)
            if have < item.goal and have + (made or 1) >= item.goal then
                local ours = crafting and crafting.id == recipeID
                local batch = (ours and crafting.amount > crafting.done + 1) or IsRepeatingCraft()
                if ours and crafting.amount > crafting.done + 1 then
                    crafting.amount = crafting.done + 1
                end
                -- Always stop: harmless with no batch, and whether the game
                -- says it's repeating isn't reliable.
                EndBatch()
                CraftLog("stopping after this craft of " .. tostring(recipeID) .. " (makes " .. item.goal .. ")")
                if batch then
                    Print(("Stopping after this %s: it makes %d."):format(item.name, item.goal))
                end
                return
            end
        end
    end
    -- Looked at now and again a moment into the craft: the point the last
    -- craft gave can show up after this one has started, and stopping any
    -- time before this craft ends still stops the next.
    local cast = castStarts[recipeID]
    CheckSkillStop(recipeID)
    C_Timer.After(1, function()
        if castStarts[recipeID] == cast then Safe("skill stop", CheckSkillStop)(recipeID) end
    end)
end

skillStopSaid = {}

function CheckSkillStop(recipeID)
    if not IsTrackedRecipe(recipeID) then return end
    for _, item in pairs(trackedItems) do
        if item.recipeID == recipeID and not item.container and item.untilSkill then
            local skill, profession = GetProfessionSkill(item)
            if skill and skill + 1 >= item.untilSkill and skill < item.untilSkill then
                local ours = crafting and crafting.id == recipeID
                local batch = (ours and crafting.amount > crafting.done + 1) or IsRepeatingCraft()
                if ours and crafting.amount > crafting.done + 1 then
                    crafting.amount = crafting.done + 1
                end
                if batch and skillStopSaid[recipeID] ~= castStarts[recipeID] then
                    skillStopSaid[recipeID] = castStarts[recipeID]
                    EndBatch()
                    CraftLog("stopping after this craft of " .. tostring(recipeID) .. " (may reach " .. item.untilSkill .. ")")
                    if GetRecipeColor(recipeID) == "orange" then
                        Print(("Stopping after this %s: it brings %s to %d."):format(DisplayName(item),
                            profession or item.profession or "your skill", item.untilSkill))
                    else
                        -- Yellow or green: it may not give the point. The
                        -- last ones are made one at a time, each after the
                        -- skill's had a moment to show the point.
                        if not (skillResume and skillResume.recipeID == recipeID) then
                            Print(("Almost there: %s is one point from %d, so BarTab makes %s one at a time from here, checking your skill after each. Expect a short pause between crafts."):format(
                                profession or item.profession or "your skill", item.untilSkill, GetRecipeName(recipeID) or DisplayName(item)))
                        end
                        skillResume = { recipeID = recipeID, goal = item.untilSkill }
                    end
                end
            end
            return
        end
    end
end

-- The last point of "Make until I reach..." with a recipe that may not give
-- it (skillResume): after each craft, once the skill has updated (a skill
-- message, or a few seconds), one more if it's still short.
skillResume = nil

function ResumeSkillCraft()
    local resume = skillResume
    if not resume or resume.checking then return end
    resume.waiting = nil
    local item
    for _, other in pairs(trackedItems) do
        if other.recipeID == resume.recipeID and not other.container and not other.inactive then item = other break end
    end
    if not item then skillResume = nil return end
    local skill, profession = GetProfessionSkill(item)
    if not skill or skill >= resume.goal then
        CraftLog("skill resume: reached " .. tostring(skill))
        skillResume = nil
        return
    end
    if crafting or CastingNow() or IsRepeatingCraft() then return end
    local name = GetRecipeName(resume.recipeID) or DisplayName(item)
    if (GetCraftableCount(resume.recipeID) or 0) < 1 then
        skillResume = nil
        Print(("Out of materials for %s: %s is at %d of %d."):format(name, profession or item.profession or "your skill",
            skill, resume.goal))
        return
    end
    if InCombatLockdown() or not IsProfessionLoaded(item) or craftNeedsClick then
        skillResume = nil
        Print(("%s is at %d of %d; click the %s bar to carry on."):format(profession or item.profession or "Your skill",
            skill, resume.goal, name))
        return
    end
    CraftLog("skill resume: one more at " .. skill)
    CraftNow(item, 1)
    skillResume = resume -- (CraftNow doesn't clear it)
end

function ResumeSkillCraftSoon(delay)
    local resume = skillResume
    if not resume then return end
    resume.token = (resume.token or 0) + 1
    local token = resume.token
    C_Timer.After(delay, function()
        if skillResume == resume and resume.token == token then Safe("skill resume", ResumeSkillCraft)() end
    end)
end

skillResumeWatcher = CreateFrame("Frame")
for _, skillEvent in ipairs({ "CHAT_MSG_SKILL", "SKILL_LINES_CHANGED" }) do
    pcall(skillResumeWatcher.RegisterEvent, skillResumeWatcher, skillEvent)
end
skillResumeWatcher:SetScript("OnEvent", function()
    if skillResume and skillResume.waiting then ResumeSkillCraftSoon(0.3) end
end)

-- Now and then the game makes one of a batch and stops, without a word.
-- Asking for the rest by itself doesn't work (the game only takes a craft
-- from your click or key press: logged as asked for and never cast), so
-- when no next craft starts within 2 seconds of one finishing, and nothing
-- ended the batch on purpose (moving interrupts it, a stop rule ends it),
-- BarTab says so: the next click carries on with the rest (a chain of
-- materials picks up where it stopped).
function WatchBatchCarriesOn(job)
    local done = job.done
    C_Timer.After(2, function()
        if crafting ~= job or job.done ~= done then return end
        if CastingNow() or IsRepeatingCraft() or InCombatLockdown() then return end
        -- Waiting on you: "replace the enchant?" or "this will bind it".
        if EnchantQuestionShowing and EnchantQuestionShowing() then
            WatchBatchCarriesOn(job)
            return
        end
        local left = job.amount - job.done
        local can = GetCraftableCount(job.id) or 0
        crafting = nil
        if left < 1 or can < 1 then
            CraftLog("batch ended after " .. done .. " of " .. job.amount .. " (no materials for more)")
            QueueAfterCraft(job.id)
            return
        end
        CraftLog("batch stopped after " .. done .. " of " .. job.amount .. "; waiting for a click")
        if chainJob then
            -- The rest of this step, then on down the chain.
            local step = chainJob.steps and chainJob.steps[chainJob.index]
            if step and step.recipeID == job.id and step.crafts then step.crafts = math.max(1, step.crafts - done) end
            chainJob.paused = true
            chainJob.index = chainJob.index - 1
        end
        Print(("The game stopped after %d of %d %s; click the bar (or press your craft key) to make the rest."):format(
            done, job.amount, GetRecipeName(job.id) or "crafts"))
    end)
end

function OnCraftSucceeded(spellID)
    lastCraftRecipe = spellID
    if skillResume and skillResume.recipeID == spellID then
        -- A point shows as a skill message; without one, look again after
        -- a few seconds (it can lag behind the craft).
        skillResume.waiting = true
        ResumeSkillCraftSoon(3)
    end
    Safe("session", SessionNoteCraft)(spellID)
    NoteCraftFinished(spellID)
    CraftLog("craft succeeded " .. tostring(spellID) .. (crafting and (" (" .. (crafting.done + 1) .. " of " .. crafting.amount .. ")") or " (not BarTab's)"))
    if spellID and IsTrackedRecipe(spellID) then
        for _, item in pairs(trackedItems) do
            if item.recipeID == spellID and CountsDown(item) then
                QueueCountdown(spellID)
                break
            end
        end
    end
    if crafting and spellID == crafting.id then
        crafting.done = crafting.done + 1
        if crafting.done >= crafting.amount then
            crafting = nil
            QueueAfterCraft(spellID)
        else
            WatchBatchCarriesOn(crafting)
        end
        return
    end
    if crafting or not IsTrackedRecipe(spellID) then return end
    local remaining = 0
    if C_TradeSkillUI and C_TradeSkillUI.GetRemainingRecasts then
        local ok, value = pcall(C_TradeSkillUI.GetRemainingRecasts)
        if ok and tonumber(value) then remaining = tonumber(value) end
    end
    if remaining <= 0 then
        QueueAfterCraft(spellID)
    end
end


-- Stop tracking ---------------------------------------------------------------
-- A recipe's bars can be untracked once its profession reaches a skill level
-- (item.untilSkill, e.g. Leatherworking 125) or once the recipe turns a
-- color (item.untilColor: "yellow", "green" or "gray"). One or the other.

RECIPE_COLORS = { "orange", "yellow", "green", "gray" }
COLOR_RANK = { orange = 1, yellow = 2, green = 3, gray = 4 }
COLOR_CODES = { orange = "ffff8040", yellow = "ffffff00", green = "ff40c040", gray = "ff808080" }
DIFFICULTY_COLORS = {
    [0] = "orange", [1] = "yellow", [2] = "green", [3] = "gray",
    optimal = "orange", medium = "yellow", easy = "green", trivial = "gray",
}

-- The recipe's color now, if the game will say (usually only while the
-- profession is loaded: hovering a bar or with the window open).
function GetRecipeColor(recipeID)
    if not (C_TradeSkillUI and C_TradeSkillUI.GetRecipeInfo) then return nil end
    -- (Someone else's: colored for their skill, not yours.)
    if OthersProfessionShown() then return nil end
    local ok, info = pcall(C_TradeSkillUI.GetRecipeInfo, recipeID)
    if not ok or type(info) ~= "table" or info.learned == false then return nil end
    local difficulty = info.relativeDifficulty
    if difficulty == nil then difficulty = info.difficulty end
    return difficulty ~= nil and DIFFICULTY_COLORS[difficulty] or nil
end

-- The highest skill a profession goes to: nothing gives a point there.
PROFESSION_MAX_SKILL = 300

function AtMaxSkill(item)
    local ok, rank = pcall(GetProfessionSkill, item)
    return ok and rank ~= nil and rank >= PROFESSION_MAX_SKILL
end

function ColorText(color)
    return "|c" .. (COLOR_CODES[color] or "ffffffff") .. color .. "|r"
end

-- Current skill in the item's profession, the profession's name, and its cap.
function GetProfessionSkill(item)
    local wantName = item.profession and string.lower(item.profession)
    if GetProfessions and GetProfessionInfo then
        local indexes = { GetProfessions() }
        for i = 1, 6 do
            local index = indexes[i]
            if index then
                local ok, name, _, rank, rankMax, _, _, skillLine = pcall(GetProfessionInfo, index)
                if ok and name and ((item.skillLineID and skillLine == item.skillLineID)
                    or (wantName and string.lower(name) == wantName)) then
                    return tonumber(rank), name, tonumber(rankMax)
                end
            end
        end
    end
    if GetNumSkillLines and GetSkillLineInfo and wantName then
        for index = 1, GetNumSkillLines() do
            local name, header, _, rank, _, _, rankMax = GetSkillLineInfo(index)
            if name and not header and string.lower(name) == wantName then
                return tonumber(rank), name, tonumber(rankMax)
            end
        end
    end
end

-- Recipes waiting on a "Stop tracking?" answer, asked one at a time.
stopPrompts = { queue = {}, waiting = {} }

function UntrackRecipe(recipeID)
    for key, item in pairs(trackedItems) do
        if item.recipeID == recipeID and not item.container then
            trackedItems[key] = nil
        end
    end
    UpdateBars()
end

function ShowNextStopPrompt()
    if stopPrompts.showing then return end
    local ask = table.remove(stopPrompts.queue, 1)
    if not ask then return end
    if not IsTrackedRecipe(ask.recipeID) then
        stopPrompts.waiting[ask.recipeID] = nil
        return ShowNextStopPrompt()
    end
    if not (StaticPopupDialogs and StaticPopup_Show) then
        stopPrompts.waiting[ask.recipeID] = nil
        UntrackRecipe(ask.recipeID)
        Print(ask.done)
        return ShowNextStopPrompt()
    end
    StaticPopupDialogs.BARTAB_STOP_ASK = StaticPopupDialogs.BARTAB_STOP_ASK or {
        text = "%s\nStop tracking it?",
        button1 = YES or "Yes",
        button2 = NO or "No",
        OnAccept = function(_, data)
            UntrackRecipe(data.recipeID)
            Print(data.done)
        end,
        OnCancel = function(_, data, reason)
            if reason == "clicked" then
                -- Keep the bars and drop the rule, so it doesn't ask again.
                SetStopRule(data.recipeID, nil, nil, true)
                Print(data.label .. ": kept; its stop rule is off now.")
            end
        end,
        OnHide = function()
            local current = stopPrompts.showing
            stopPrompts.showing = nil
            if type(current) == "table" then stopPrompts.waiting[current.recipeID] = nil end
            C_Timer.After(0.2, ShowNextStopPrompt)
        end,
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        noCancelOnEscape = true, -- Escape = not now: ask again at the next check
    }
    stopPrompts.showing = ask
    StaticPopup_Show("BARTAB_STOP_ASK", ask.reason, nil, ask)
end

-- Stops a batch of the recipe in progress (from a bar, or the profession
-- window's Create All), if there is one.
-- Ends the batch for good. Asking the game to stop repeating isn't always
-- enough here, so a profession BarTab loaded in the background is closed
-- too: that ends the batch, and the craft being cast still finishes.
function EndBatch()
    if C_TradeSkillUI and C_TradeSkillUI.StopRecipeRepeat then
        pcall(C_TradeSkillUI.StopRecipeRepeat)
    end
    -- Kept loaded while a craft queue still has recipes to go: loading it
    -- again outside a click doesn't work.
    if silent.loaded and not ProfessionsOpen() and not chainJob then
        silent.loaded, silent.idle = nil, nil
        CraftLog("closing the silently loaded profession (batch stopped)")
        if C_TradeSkillUI and C_TradeSkillUI.CloseTradeSkill then pcall(C_TradeSkillUI.CloseTradeSkill) end
    end
end

function StopCraftingRecipe(recipeID, label, reason)
    local ours = crafting and crafting.id == recipeID
    local repeating = false
    if lastCraftRecipe == recipeID and C_TradeSkillUI and C_TradeSkillUI.IsRecipeRepeating then
        local ok, value = pcall(C_TradeSkillUI.IsRecipeRepeating)
        repeating = ok and value and true or false
    end
    -- Also a batch still being cast after BarTab lost track of it.
    local casting = lastCraftRecipe == recipeID and CastingNow()
    recentlyStopped[recipeID] = GetTime()
    if not (ours or repeating or casting) then return end
    EndBatch()
    crafting = nil
    CraftLog("stopped repeating " .. tostring(recipeID) .. " (" .. (reason or "stop rule") .. ")")
    Print("Stopped crafting " .. (label or "it") .. ": " .. (reason or "its stop rule was reached") .. ".")
end

-- Recently removed bars ------------------------------------------------------------
-- Bars that leave the list (a stop rule or goal reached, Untrack, a bar
-- replaced by another) are remembered so they can be brought back:
-- /bartab undo, or "Recently removed..." on the profession window's BarTab
-- button. They're found by comparing the list before and after each
-- refresh, so every way a bar can go is covered. Fill-up item bars (crates)
-- aren't kept: they come and go with the item. Per character, newest first,
-- in settings.removedBars; each entry is the bars that went together.
REMOVED_KEEP = 10
removedShadow = { items = {} }

-- Seconds since 1970 (the game's time()); 0 if there's no clock.
function Now()
    return (time and time()) or 0
end

function DeepCopy(value, seen)
    if type(value) ~= "table" then return value end
    seen = seen or {}
    if seen[value] then return seen[value] end
    local copy = {}
    seen[value] = copy
    for k, v in pairs(value) do copy[DeepCopy(k, seen)] = DeepCopy(v, seen) end
    return copy
end

function RemovedBars()
    settings.removedBars = settings.removedBars or {}
    local key = CharacterKey()
    settings.removedBars[key] = settings.removedBars[key] or {}
    return settings.removedBars[key]
end

-- "Thick Leather", "Fine Thread for Hillman's Cloak", "Hillman's Cloak (3
-- bars)", "Thick Leather and 2 more".
function RemovedLabel(entry)
    local first = entry.bars[1].item
    local label = DisplayName(first)
    local same = true
    for _, bar in ipairs(entry.bars) do
        if DisplayName(bar.item) ~= label then same = false end
    end
    if #entry.bars == 1 then
        -- One material bar of a recipe: "Fine Thread for Hillman's Cloak".
        if first.label and first.name and first.label ~= first.name then
            return first.name .. " for " .. first.label
        end
        return label
    end
    if same then return ("%s (%d bars)"):format(label, #entry.bars) end
    return ("%s and %d more"):format(label, #entry.bars - 1)
end

function AgoText(when)
    local minutes = math.floor((Now() - (when or Now())) / 60)
    if minutes < 1 then return "just now" end
    if minutes < 60 then return minutes .. " min ago" end
    local hours = math.floor(minutes / 60)
    if hours < 24 then return hours .. (hours == 1 and " hour ago" or " hours ago") end
    local days = math.floor(hours / 24)
    return days .. (days == 1 and " day ago" or " days ago")
end

-- Runs after every refresh: anything in the last snapshot that's gone now
-- (and wasn't just renamed to another key) was removed.
function NoteRemovedBars()
    local shadow = removedShadow
    if shadow.list == trackedItems then
        local still = {}
        for _, item in pairs(trackedItems) do still[item] = true end
        local gone = {}
        for key, saved in pairs(shadow.items) do
            -- Bars for a craft request come and go with the request: not undo's.
            if not trackedItems[key] and not still[saved.ref] and not saved.copy.requestFor then
                gone[#gone + 1] = { key = key, item = saved.copy }
            end
        end
        local added = false
        for key, item in pairs(trackedItems) do
            if not item.container and not item.altNeed and not item.virtual and not shadow.items[key] then added = true end
        end
        if #gone > 0 then
            table.sort(gone, function(a, b) return (a.item.order or 0) < (b.item.order or 0) end)
            local entry = { bars = gone, time = Now() }
            local list = RemovedBars()
            table.insert(list, 1, entry)
            while #list > REMOVED_KEEP do table.remove(list) end
            -- A bar replaced by another (a goal bar for ingredient bars)
            -- isn't news; otherwise say how to get it back, after whatever
            -- message the removal printed.
            if not added then
                local label = RemovedLabel(entry)
                C_Timer.After(0, function()
                    Print("Type /bartab undo to bring back " .. label .. ".")
                end)
            end
        end
    end
    -- Snapshot for next time. A different list (logging in) starts fresh.
    local items = {}
    for key, item in pairs(trackedItems) do
        if not item.container and not item.altNeed and not item.virtual then items[key] = { ref = item, copy = DeepCopy(item) } end
    end
    shadow.list, shadow.items = trackedItems, items
end

-- Brings back a group of removed bars (index into the list; 1 = newest).
-- A stop rule that's already been met is cleared, or it would take the bar
-- away again straight away.
function RestoreRemoved(index)
    index = index or 1
    local list = RemovedBars()
    local entry = list[index]
    if not entry then
        Print("Nothing to bring back: no bars have been removed lately.")
        return
    end
    table.remove(list, index)
    local back, already, cleared = 0, 0, {}
    for _, bar in ipairs(entry.bars) do
        if trackedItems[bar.key] then
            already = already + 1
        else
            local item = DeepCopy(bar.item)
            if item.untilSkill then
                local rank = GetProfessionSkill(item)
                if rank and rank >= item.untilSkill then
                    cleared[#cleared + 1] = "stop at skill " .. item.untilSkill
                    item.untilSkill = nil
                end
            end
            if item.untilColor and item.recipeID then
                local color = GetRecipeColor(item.recipeID)
                if color and COLOR_RANK[color] >= (COLOR_RANK[item.untilColor] or 9) then
                    cleared[#cleared + 1] = "stop when " .. item.untilColor
                    item.untilColor = nil
                end
            end
            trackedItems[bar.key] = item
            goalReached[bar.key] = nil
            back = back + 1
        end
    end
    UpdateBars()
    local label = RemovedLabel(entry)
    if back == 0 then
        Print(label .. " is already back.")
        return
    end
    local text = "Brought back " .. label
    if already > 0 then text = text .. (" (%d already tracked)"):format(already) end
    if #cleared > 0 then
        text = text .. "; cleared its " .. cleared[1] .. ", since that's already been reached"
    end
    Print(text .. ".")
end

-- The profession window's "Recently removed..." list.
function ShowRemovedMenu(owner)
    local list = RemovedBars()
    if #list == 0 then
        Print("No bars have been removed lately.")
        return
    end
    local entries = {}
    for index, entry in ipairs(list) do
        entries[#entries + 1] = { RemovedLabel(entry) .. "  |cff999999" .. AgoText(entry.time) .. "|r",
            function() RestoreRemoved(index) end }
    end
    entries[#entries + 1] = { divider = true }
    entries[#entries + 1] = { "Clear the list", function()
        for i = #list, 1, -1 do list[i] = nil end
        Print("Cleared the list of removed bars.")
    end }
    ShowMenu(owner, "Bring back a removed bar", entries)
end

-- Bars from "Make until I reach...": one craft's worth per skill point still
-- needed, so a craft that gives a point shrinks them and one that doesn't
-- leaves them as they are.
function ResizeSkillGoalBars()
    local changed = false
    for key, item in pairs(trackedItems) do
        if item.skillGoal and item.recipeID and not item.container and item.countDown ~= false then
            local skill = GetProfessionSkill(item)
            local need = skill and GetReagentQuantity(item.recipeID, item.name)
            if need and need > 0 then
                local crafts = math.max(1, item.skillGoal - skill)
                local goal = (item.start or 0) + need * crafts
                if goal ~= item.goal then
                    item.goal = goal
                    goalReached[key] = nil -- resized, not reached: no alert
                    changed = true
                end
            end
        end
    end
    if changed then UpdateBars() end
end

function IsRepeatingCraft()
    if not (C_TradeSkillUI and C_TradeSkillUI.IsRecipeRepeating) then return false end
    local ok, repeating = pcall(C_TradeSkillUI.IsRecipeRepeating)
    return ok and repeating and true or false
end

function CheckSkillLimits()
    Safe("skill", ResizeSkillGoalBars)()
    local messages, colorCache, asks, stopped = {}, {}, {}, {}
    for key, item in pairs(trackedItems) do
        if item.recipeID and not item.container
            and (item.untilSkill or item.untilColor) then
            local label = DisplayName(item)
            if item.untilSkill then
                local rank, profession = GetProfessionSkill(item)
                if rank and rank >= item.untilSkill then
                    local done = ("%s reached %d; stopped tracking %s."):format(
                        profession, item.untilSkill, label)
                    if item.stopAsk then
                        stopped[item.recipeID] = label
                        asks[item.recipeID] = asks[item.recipeID] or { recipeID = item.recipeID,
                            label = label, done = done,
                            reason = ("%s reached %s %d."):format(label, profession, item.untilSkill) }
                    else
                        trackedItems[key] = nil
                        stopped[item.recipeID] = label
                        messages[label] = done
                    end
                end
            else
                local color = colorCache[item.recipeID]
                if color == nil then
                    color = GetRecipeColor(item.recipeID) or false
                    -- At the top skill (300) nothing gives a point any more:
                    -- gray, whatever the game reports or if it's not loaded.
                    if AtMaxSkill(item) then color = "gray" end
                    colorCache[item.recipeID] = color
                end
                if color and COLOR_RANK[color] >= (COLOR_RANK[item.untilColor] or 9) then
                    local done = ("%s turned %s; stopped tracking it."):format(
                        label, ColorText(color))
                    if item.stopAsk then
                        stopped[item.recipeID] = label
                        asks[item.recipeID] = asks[item.recipeID] or { recipeID = item.recipeID,
                            label = label, done = done,
                            reason = ("%s is now %s."):format(label, ColorText(color)) }
                    else
                        trackedItems[key] = nil
                        stopped[item.recipeID] = label
                        messages[label] = done
                    end
                end
            end
        end
    end
    -- A batch of a recipe whose stop rule was just reached stops too.
    for recipeID, label in pairs(stopped) do StopCraftingRecipe(recipeID, label) end
    local any = false
    for _, message in pairs(messages) do
        any = true
        Print(message)
    end
    if any then UpdateBars() end
    for recipeID, ask in pairs(asks) do
        if not stopPrompts.waiting[recipeID] then
            stopPrompts.waiting[recipeID] = true
            stopPrompts.queue[#stopPrompts.queue + 1] = ask
        end
    end
    ShowNextStopPrompt()
end

-- Sets the stop rule on all of a recipe's bars: a level, a color, or neither.
function SetStopRule(recipeID, level, color, quiet)
    local item
    for _, other in pairs(trackedItems) do
        if other.recipeID == recipeID and not other.container then
            other.untilSkill, other.untilColor = level, color
            item = item or other
        end
    end
    if not item or quiet then return end
    if level then
        Print(("%s: stops tracking at %s %d."):format(DisplayName(item),
            item.profession or "skill", level))
    elseif color then
        Print(("%s: stops tracking when it turns %s."):format(DisplayName(item), ColorText(color)))
    else
        Print(DisplayName(item) .. ": no stop rule.")
    end
    CheckSkillLimits()
end

function AskSkillLimit(item)
    local recipeID = item.recipeID
    local profession = item.profession or "your profession"
    if not (StaticPopupDialogs and StaticPopup_Show) then return end
    StaticPopupDialogs.BARTAB_SKILL_LIMIT = StaticPopupDialogs.BARTAB_SKILL_LIMIT or {
        text = "Stop tracking %s when %s reaches skill level:",
        button1 = OKAY or "OK",
        button2 = CANCEL or "Cancel",
        hasEditBox = true,
        maxLetters = 4,
        OnShow = function(self, data)
            local box = self.editBox or self.EditBox
            if box then
                box:SetText(data.current and tostring(data.current) or "")
                box:HighlightText()
                box:SetFocus()
            end
        end,
        OnAccept = function(self, data)
            local box = self.editBox or self.EditBox
            SetStopRule(data.recipeID, tonumber(box and box:GetText() or ""), nil)
        end,
        EditBoxOnEnterPressed = function(box, data)
            local parent = box:GetParent()
            data = data or parent.data
            SetStopRule(data.recipeID, tonumber(box:GetText()), nil)
            parent:Hide()
        end,
        EditBoxOnEscapePressed = function(box)
            box:GetParent():Hide()
        end,
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
    }
    StaticPopup_Show("BARTAB_SKILL_LIMIT", DisplayName(item), profession,
        { recipeID = recipeID, current = item.untilSkill })
end

-- Right-click submenu: Never / At a skill level... / When yellow, green, gray.
function StopMenuEntry(item)
    local recipeID = item.recipeID
    local choices = {
        { "Never", function() SetStopRule(recipeID, nil, nil) end,
          selected = not item.untilSkill and not item.untilColor },
        { item.untilSkill and ("At skill level " .. item.untilSkill .. "...") or "At a skill level...",
          function() AskSkillLimit(item) end,
          selected = item.untilSkill ~= nil },
    }
    for _, color in ipairs({ "yellow", "green", "gray" }) do
        choices[#choices + 1] = {
            "When it turns " .. color,
            function() SetStopRule(recipeID, nil, color) end,
            selected = item.untilColor == color,
        }
    end
    choices[#choices + 1] = {
        "Ask before removing",
        function()
            local ask = not item.stopAsk or nil
            for _, other in pairs(trackedItems) do
                if other.recipeID == recipeID and not other.container then
                    other.stopAsk = ask
                end
            end
            Print(DisplayName(item) .. (ask and ": will ask before a stop rule removes it."
                or ": stop rules remove it without asking."))
        end,
        selected = item.stopAsk == true,
        isSelected = function() return item.stopAsk == true end,
        check = true,
    }
    return { "Stop tracking", choices = choices }
end

-- Tooltip line: "Stops at Leatherworking 125 (now 118)" or
-- "Stops when it turns gray (now green)".
-- Tooltip line for "Make until I reach..." bars: "At least 14 crafts to
-- Leatherworking 75" (at least: not every craft gives a point).
function SkillGoalLine(item)
    if not item.skillGoal then return nil end
    local rank, profession = GetProfessionSkill(item)
    if not rank or rank >= item.skillGoal then return nil end
    local crafts = item.skillGoal - rank
    local time = BatchTimeText(item.recipeID, crafts)
    return ("At least %d %s to %s %d%s"):format(crafts, crafts == 1 and "craft" or "crafts",
        profession or item.profession or "skill", item.skillGoal, time and (", " .. time) or "")
end

function SkillLimitLine(item)
    if item.untilSkill then
        local rank, profession = GetProfessionSkill(item)
        return ("Stops at %s %d%s%s"):format(profession or item.profession or "skill",
            item.untilSkill, rank and (" (now " .. rank .. ")") or "",
            item.stopAsk and ", asks first" or "")
    elseif item.untilColor then
        local color = GetRecipeColor(item.recipeID)
        return "Stops when it turns " .. ColorText(item.untilColor)
            .. (color and (" (now " .. ColorText(color) .. ")") or "")
            .. (item.stopAsk and ", asks first" or "")
    end
end

-- Skill-ups, logins and the profession loading (when colors can be read).
skillWatcher = CreateFrame("Frame")
skillWatcher.barTabOwn = true -- never muted by BarTab's silent profession loads
for _, skillEvent in ipairs({ "SKILL_LINES_CHANGED", "CHAT_MSG_SKILL", "PLAYER_ENTERING_WORLD",
    "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE", "TRADE_SKILL_DATA_SOURCE_CHANGED" }) do
    pcall(skillWatcher.RegisterEvent, skillWatcher, skillEvent)
end
skillCheckPending = false
skillWatcher:SetScript("OnEvent", function(_, event)
    if event == "CHAT_MSG_SKILL" or event == "SKILL_LINES_CHANGED" then
        CraftLog("skill event " .. event)
        -- Right away too while a batch is running, so a stop rule halts it
        -- before its next craft. (Not otherwise: a level-up sends a burst
        -- of these, one per weapon and defense skill.)
        if crafting or IsRepeatingCraft() then
            Safe("skill", CheckSkillLimits)()
        end
    end
    -- Skill info can lag the event a moment; many events come in a burst.
    if skillCheckPending then return end
    skillCheckPending = true
    C_Timer.After(1, function()
        skillCheckPending = false
        CheckSkillLimits()
        Safe("training", CheckTraining)()
        RequestUpdate(0) -- skill levels on the profession headings
    end)
end)

-- Chain crafting ---------------------------------------------------------------
-- A click on a recipe bar that's short of a material you can make (Thick
-- Leather for an Ammo Pouch, from Heavy Leather) makes that first, then the
-- recipe; several steps deep (Medium -> Heavy -> Thick Leather). Only your
-- own recipes, from the same profession unless settings.chainOtherProfessions
-- (smelting bars for Blacksmithing). settings.chainCraft: "auto" (default),
-- "ask" (a prompt lists the steps) or "menu" (only "Craft, making materials
-- first" on a bar's right-click menu).
CHAIN_MODES = {
    { key = "auto", name = "Make missing materials first" },
    { key = "ask", name = "Ask before making materials first" },
    { key = "menu", name = "Only from a bar's right-click menu" },
}
CHAIN_DEPTH = 5
CHAIN_MOST = 100 -- the most crafts one click plans for
chainJob = nil

-- Your recipe that makes this item, by ID or name.
function ProducerFor(itemID, itemName)
    local mine = settings.producers and settings.producers[CharacterKey()]
    if mine and itemID and mine[itemID] then return mine[itemID] end
    return FindProducer(itemName)
end

-- Whether crafts of recipeID can be made from inv (item ID -> count, filled
-- from your bags as needed, and changed as the plan uses and makes things),
-- making materials as needed. Appends the steps (deepest first) to steps.
-- why (optional): collects what stops it, for the "Can't craft" message:
-- { name=, have=, need=, itemID= } for something you'd have to get, or
-- { name=, profession= } for something another profession makes.
-- vendor (optional): vendor items you're short of (thread, dye) don't stop
-- it; they're collected here instead (itemID -> { name=, count= }).
function ChainFeasible(recipeID, crafts, inv, depth, visiting, steps, profession, why, vendor)
    local reagents = GetRecipeReagents(recipeID)
    if not reagents or #reagents == 0 then return false end
    local feasible = true
    for _, reagent in ipairs(reagents) do
        local id = reagent.itemID
        if inv[id] == nil then inv[id] = CountOwned(id) end
        local need = reagent.need * crafts
        local blocked = false
        local producer = inv[id] < need and ProducerFor(id, reagent.name)
        if inv[id] < need and vendor and not producer and VendorBuyPrice(id) then
            -- Bought later, at a vendor: plan as if you had it.
            local entry = vendor[id] or { name = reagent.name, count = 0 }
            entry.count = entry.count + (need - inv[id])
            vendor[id] = entry
            inv[id] = need
        end
        if inv[id] < need then
            if not producer or depth >= CHAIN_DEPTH or visiting[producer.recipeID] then
                blocked = true
                if why then why[#why + 1] = { name = reagent.name, have = inv[id], need = need, itemID = id } end
            elseif not settings.chainOtherProfessions and profession and producer.profession
                and string.lower(producer.profession) ~= string.lower(profession) then
                blocked = true
                if why then why[#why + 1] = { name = reagent.name, profession = producer.profession } end
            else
                local qty = math.max(1, producer.qty or 1)
                local sub = math.ceil((need - inv[id]) / qty)
                visiting[producer.recipeID] = true
                -- Reasons go one step down only: "missing Heavy Leather" for a
                -- Thick Armor Kit, not the scraps at the bottom of the chain.
                local ok = ChainFeasible(producer.recipeID, sub, inv, depth + 1, visiting, steps, profession,
                    depth == 0 and why or nil, vendor)
                visiting[producer.recipeID] = nil
                if not ok then
                    blocked = true
                    if why and depth >= 1 then
                        why[#why + 1] = { name = reagent.name, have = inv[id], need = need, itemID = id }
                    end
                else
                    inv[id] = inv[id] + sub * qty
                    local last = steps[#steps]
                    if last and last.recipeID == producer.recipeID then
                        last.crafts = last.crafts + sub
                    else
                        steps[#steps + 1] = { recipeID = producer.recipeID, crafts = sub, qty = qty,
                            name = producer.name or reagent.name, profession = producer.profession,
                            skillLineID = producer.skillLineID }
                    end
                end
            end
        end
        if blocked then
            feasible = false
            if not why then return false end -- no need to look further
        else
            inv[id] = inv[id] - need
        end
    end
    return feasible
end

-- Your other characters, for messages: who can make an item (from the
-- recipes saved when you opened their professions), and who has some (their
-- last saved bags and bank).
function AltMakers(itemID, itemName)
    local me, names = CharacterKey(), {}
    local wanted = itemName and string.lower(itemName)
    for character, recipes in pairs(settings.producers or {}) do
        if character ~= me then
            local found = itemID and recipes[itemID]
            if not found and wanted then
                for _, entry in pairs(recipes) do
                    if entry.name and string.lower(entry.name) == wanted then found = entry break end
                end
            end
            if found then names[#names + 1] = CharacterName(character) end
        end
    end
    table.sort(names)
    return names
end

function AltStock(itemID)
    local me, list = CharacterKey(), {}
    if not itemID then return list end
    for character, snapshot in pairs(settings.inventory or {}) do
        if character ~= me then
            local count = ((snapshot.bags or {})[itemID] or 0) + ((snapshot.bank or {})[itemID] or 0)
            if count > 0 then list[#list + 1] = { name = CharacterName(character), count = count } end
        end
    end
    table.sort(list, function(a, b) return a.count > b.count end)
    return list
end

-- "[Alt] can make it; [Alt] has 30", or nil.
function AltNote(itemID, itemName)
    local parts = {}
    local makers = AltMakers(itemID, itemName)
    if #makers > 0 then parts[#parts + 1] = JoinNames(makers, 3) .. " can make it" end
    local stock = AltStock(itemID or ResolveItemID(itemName))
    if #stock > 0 then
        local holders = {}
        for index = 1, math.min(2, #stock) do
            holders[#holders + 1] = stock[index].name .. " has " .. stock[index].count
        end
        parts[#parts + 1] = table.concat(holders, ", ")
    end
    return #parts > 0 and table.concat(parts, "; ") or nil
end

-- Why one craft can't be made even making materials first: a sentence, or
-- nil when making materials doesn't come into it (nothing makeable).
function ChainBlockedText(item)
    local reagents = GetRecipeReagents(item.recipeID)
    if not reagents then return nil end
    local makeable = {}
    for _, reagent in ipairs(reagents) do
        if reagent.have < reagent.need and ProducerFor(reagent.itemID, reagent.name) then
            makeable[#makeable + 1] = reagent.name
        end
    end
    if #makeable == 0 then return nil end
    local why = {}
    ChainFeasible(item.recipeID, 1, {}, 0, { [item.recipeID] = true }, {}, item.profession, why)
    if #why == 0 then return nil end
    local parts, seen = {}, {}
    for _, reason in ipairs(why) do
        if not seen[reason.name] then
            seen[reason.name] = true
            if reason.profession then
                parts[#parts + 1] = reason.name .. " (made with " .. reason.profession
                    .. "; turn on \"Use my other professions too\" in settings)"
            else
                local where = VendorBuyPrice(reason.itemID) and "from a vendor" or "to get"
                local okNote, note = pcall(AltNote, reason.itemID, reason.name)
                if okNote and note then where = where .. "; " .. note end
                parts[#parts + 1] = ("%s (%d/%d, %s)"):format(reason.name, reason.have, reason.need, where)
            end
        end
    end
    return ("Can't craft %s yet, even making the %s first: missing %s."):format(
        GetRecipeName(item.recipeID) or DisplayName(item), JoinNames(makeable), table.concat(parts, ", "))
end

-- The most crafts (up to wanted) of the bar's recipe that making materials
-- allows, and the steps: { crafts=, steps={...} }, or nil.
-- vendorLater: plan as if vendor items you're short of were there (they're
-- listed in plan.vendor), to make the rest now.
function PlanChain(item, wanted, vendorLater)
    local bestVendor
    local function Try(n)
        local steps, vendor = {}, vendorLater and {} or nil
        if ChainFeasible(item.recipeID, n, {}, 0, { [item.recipeID] = true }, steps, item.profession, nil, vendor) then
            bestVendor = vendor
            return steps
        end
    end
    local low, best = 0, nil
    local high = math.min(wanted, CHAIN_MOST)
    -- Feasible counts run 1..k: find k.
    while low < high do
        local mid = math.floor((low + high + 1) / 2)
        local steps = Try(mid)
        if steps then low, best = mid, steps else high = mid - 1 end
    end
    if low < 1 or not best or #best == 0 then return nil end
    -- The vendor list that goes with the count found (Try ran last on it
    -- only if it succeeded last; run it again to be sure).
    if vendorLater then best = Try(low) end
    local plan = { crafts = low, steps = best, item = item }
    if vendorLater then
        plan.vendor = {}
        for _, entry in pairs(bestVendor or {}) do plan.vendor[#plan.vendor + 1] = entry end
        table.sort(plan.vendor, function(a, b) return a.name < b.name end)
        if #plan.vendor > 0 then plan.prepOnly = true end
    end
    return plan
end

-- How many crafts this click wants, before materials limit it.
function ChainWanted(item, chosen)
    local wanted
    if chosen == "one" then
        wanted = 1
    elseif chosen == "max" then
        wanted = CHAIN_MOST
    elseif chosen == "fit" then
        local perCraft = GetReagentQuantity(item.recipeID, item.name)
        if perCraft and perCraft > 0 then
            wanted = math.floor((item.goal or 0) / perCraft)
        else
            local _, perOutput = GetRecipeOutput(item.recipeID)
            wanted = math.floor(math.max(0, (item.goal or 0) - GetBarCount(item)) / math.max(1, perOutput or 1))
        end
    end
    if wanted and IsOutputBar(item) then wanted = math.min(wanted, CraftsToTarget(item)) end
    return wanted
end

-- Some progress when the whole recipe is out of reach: as much of each
-- makeable material as your bags allow (1 Thick Leather toward a Thick
-- Armor Kit that needs 4 more), up to what the click aims for (one craft,
-- or the bar's crafts for Shift- and Alt-click). Vendor items don't count
-- against it. nil if nothing can be made.
function PartialChainPlan(item, chosen)
    local target = 1
    if chosen ~= "one" then
        local perCraft = GetReagentQuantity(item.recipeID, item.name)
        if IsOutputBar(item) then
            target = math.max(1, CraftsToTarget(item))
        elseif perCraft and perCraft > 0 then
            target = math.max(1, math.ceil(((item.goal or 0) - (item.start or 0)) / perCraft))
        end
    end
    target = math.min(target, CHAIN_MOST)
    local reagents = GetRecipeReagents(item.recipeID)
    if not reagents then return nil end
    local steps, missing = {}, {}
    -- What this recipe can count, after recipes above it in your list.
    local claimed = (RecipeClaims and RecipeClaims()[item.recipeID]) or {}
    for _, reagent in ipairs(reagents) do
        local have = reagent.have
        local share = claimed[string.lower(reagent.name)]
        if share and share < have then have = share end
        local short = reagent.need * target - have
        local made = 0
        local producer = short > 0 and ProducerFor(reagent.itemID, reagent.name)
        local allowed = producer and (settings.chainOtherProfessions or not (item.profession and producer.profession)
            or string.lower(item.profession) == string.lower(producer.profession))
        if allowed then
            local qty = math.max(1, producer.qty or 1)
            local function Try(n)
                local sub = {}
                if ChainFeasible(producer.recipeID, n, {}, 1, { [producer.recipeID] = true, [item.recipeID] = true },
                    sub, item.profession, nil, {}) then
                    return sub
                end
            end
            local low, best, high = 0, nil, math.min(math.ceil(short / qty), CHAIN_MOST)
            while low < high do
                local mid = math.floor((low + high + 1) / 2)
                local sub = Try(mid)
                if sub then low, best = mid, sub else high = mid - 1 end
            end
            if low > 0 then
                made = low * qty
                for _, step in ipairs(best) do steps[#steps + 1] = step end
                steps[#steps + 1] = { recipeID = producer.recipeID, crafts = low, qty = qty,
                    name = producer.name or reagent.name, profession = producer.profession,
                    skillLineID = producer.skillLineID }
            end
        end
        -- What still holds the recipe up after this: "1 Weak Flux".
        if short > made then missing[#missing + 1] = (short - made) .. " " .. reagent.name end
    end
    if #steps == 0 then return nil end
    return { crafts = target, steps = steps, item = item, prepOnly = true, partial = true, missing = missing }
end

function ChainText(plan)
    local parts = {}
    for _, step in ipairs(plan.steps) do
        parts[#parts + 1] = (step.crafts * step.qty) .. " " .. step.name
    end
    local recipeName = GetRecipeName(plan.item.recipeID) or DisplayName(plan.item)
    if plan.partial then
        local still = plan.missing and #plan.missing > 0
            and ("still missing " .. JoinNames(plan.missing, 4)) or "not enough for all of it yet"
        return ("%s now, toward %d %s (%s)"):format(JoinNames(parts, 6), plan.crafts, recipeName, still)
    end
    if plan.prepOnly then
        local buy = {}
        for _, entry in ipairs(plan.vendor) do buy[#buy + 1] = entry.count .. " " .. entry.name end
        return ("%s now; buy %s at a vendor to finish %d %s"):format(JoinNames(parts, 6),
            JoinNames(buy), plan.crafts, recipeName)
    end
    return ("%s first, then %d %s"):format(JoinNames(parts, 6), plan.crafts, recipeName)
end

-- Whether a paused chain belongs to a click on this recipe's bar: the
-- recipe it's making, or one of its steps.
function PausedChainIsFor(recipeID)
    local job = chainJob
    if not job then return false end
    if job.forRecipe == recipeID then return true end
    for _, step in ipairs(job.steps or {}) do
        if step.recipeID == recipeID then return true end
    end
    return false
end

function DropPausedChain()
    local job = chainJob
    if not job then return end
    chainJob = nil
    local final = job.forRecipe and GetRecipeName(job.forRecipe)
    CraftLog("dropped paused chain" .. (final and (" for " .. final) or ""))
    if final then Print(("Stopped the paused chain for %s."):format(final)) end
end

-- From a click: true if it started (or asked about) a chain.
function TryChainCraft(item, chosen, forced)
    if not (item and item.recipeID) or item.container or item.notLearned then return false end
    if ChainActive() then
        chainJob = nil
        Print("Stopped making materials first; still finishing a craft in progress.")
        return true
    end
    -- Waiting on a click after the game ignored a craft: carry on, from a
    -- click on the chain's own bar. A click on another recipe drops it.
    if chainJob and chainJob.paused then
        if PausedChainIsFor(item.recipeID) then
            chainJob.paused = nil
            RunChainStep()
            return true
        end
        DropPausedChain()
    end
    local mode = settings.chainCraft or "auto"
    if mode == "menu" and not forced then return false end
    if InCombatLockdown and InCombatLockdown() then return false end
    local wanted = ChainWanted(item, chosen)
    if not wanted or wanted < 1 then return false end
    local craftable = GetCraftableCount(item.recipeID) or 0
    if craftable >= wanted then return false end
    local plan = PlanChain(item, wanted)
    if not plan or plan.crafts <= craftable then
        -- Held up only by vendor items (thread)? Make the rest now; the
        -- vendor prompt offers the thread once the other materials are in.
        if craftable >= 1 then return false end
        plan = PlanChain(item, wanted, true)
        -- A "Make until I have..." bar whose next craft waits only on a
        -- vendor item: make materials for the rest of the bar instead (Thick
        -- Leather for the second Turtle Scale Breastplate).
        if not (plan and plan.prepOnly) and IsOutputBar(item) then
            local rest = CraftsToTarget(item)
            if rest > wanted then
                local whole = PlanChain(item, rest, true)
                if whole and whole.prepOnly and whole.steps and #whole.steps > 0 then plan = whole end
            end
        end
        if not (plan and plan.prepOnly) then
            -- Not enough for even one: make what you can of its materials,
            -- toward the bar.
            plan = PartialChainPlan(item, chosen)
            -- A "Make until I have..." bar: toward the rest of it, when the
            -- next craft has all it can make (1 Thick Leather toward the
            -- second pair of bracers).
            if not plan and IsOutputBar(item) and CraftsToTarget(item) > (wanted or 1) then
                plan = PartialChainPlan(item, "fit")
            end
            if not plan then return false end
        end
    end
    -- The first material needs a station you're not at: say so, don't start.
    local firstStep = plan.steps and plan.steps[1]
    local firstUnmet = firstStep and UnmetRequirements(firstStep.recipeID) or {}
    if #firstUnmet > 0 then
        Print(("Can't make %s here: requires %s."):format(
            firstStep.name or GetRecipeName(firstStep.recipeID) or "the materials", JoinNames(firstUnmet)))
        return true
    end
    if mode == "ask" and not forced and StaticPopupDialogs and StaticPopup_Show then
        StaticPopupDialogs.BARTAB_CHAIN = StaticPopupDialogs.BARTAB_CHAIN or {
            text = "BarTab: make %s?",
            button1 = "Make",
            button2 = CANCEL or "Cancel",
            OnAccept = function(_, data) StartChain(data) end,
            timeout = 0,
            whileDead = false,
            hideOnEscape = true,
        }
        StaticPopup_Show("BARTAB_CHAIN", ChainText(plan), nil, plan)
        return true
    end
    StartChain(plan)
    return true
end

function StartChain(plan)
    local steps = {}
    for _, step in ipairs(plan.steps) do steps[#steps + 1] = step end
    if not plan.prepOnly then
        steps[#steps + 1] = { recipeID = plan.item.recipeID, crafts = plan.crafts, final = true, item = plan.item }
    end
    chainJob = { steps = steps, index = 0, forRecipe = plan.item.recipeID }
    Print("Making " .. ChainText(plan)
        .. ((plan.prepOnly and not plan.partial) and " (BarTab offers it when you visit one)." or ".")
        .. " Click the bar again to stop.")
    RunChainStep()
end

-- Whether a chain is really still going: crafting, or between steps. One
-- that ended without BarTab noticing (a stop rule, an interrupted cast)
-- doesn't count, so the next click starts afresh instead of "stopping" it.
function ChainActive()
    local job = chainJob
    if not job or job.paused then return false end
    -- A batch the game stopped without a word (opening another profession's
    -- window mid-smelt) leaves crafting set, and the game can still say it's
    -- repeating: only a cast now, or one that just ended, counts.
    if craftJob or CastingNow() then return true end
    if crafting and crafting.castAt and GetTime() - crafting.castAt < 2 then return true end
    crafting = nil
    if job.started and GetTime() - job.started < 3 then return true end
    chainJob = nil
    return false
end

-- One step at a time: craft it, wait until the batch is over, then the next.
-- fromTimer: between steps, not from a click. A step in a profession that
-- isn't loaded then waits for a click: loading one outside a click doesn't work.
function RunChainStep(fromTimer)
    local job = chainJob
    if not job then return end
    job.index = job.index + 1
    local step = job.steps[job.index]
    if not step then
        chainJob = nil
        return
    end
    local stepItem = step.item or { recipeID = step.recipeID, profession = step.profession,
        skillLineID = step.skillLineID, name = step.name, label = GetRecipeName(step.recipeID) }
    local craftable = GetCraftableCount(step.recipeID) or 0
    local amount = math.min(step.crafts, craftable)
    if amount < 1 then
        chainJob = nil
        Print("Couldn't make " .. (GetRecipeName(step.recipeID) or step.name or "the next step")
            .. ": the materials aren't there. Stopped.")
        return
    end
    -- Between steps (not from a click): the game takes a craft only from
    -- your click or key press (asking from BarTab's side is a blocked
    -- action), so the next step waits for one.
    if fromTimer then
        job.paused = true
        job.index = job.index - 1
        local profession = not IsProfessionLoaded(stepItem) and stepItem.profession
        Print(("Next: %d %s%s. Click the bar again (or press your craft key) to go on."):format(amount,
            GetRecipeName(step.recipeID) or step.name or "", profession and (" (" .. profession .. ")") or ""))
        return
    end
    -- Materials made, and the next step needs a station you're not at.
    local unmet = UnmetRequirements(step.recipeID)
    if #unmet > 0 and job.index > 1 then
        chainJob = nil
        Print(("Materials made. %s requires %s: click the bar again once you're there."):format(
            GetRecipeName(step.recipeID) or step.name or "The next step", JoinNames(unmet)))
        return
    end
    -- Couldn't start (another profession's window is open): stop here; it said why.
    if TryCraft(stepItem, amount) == false then
        chainJob = nil
        return
    end
    job.started = GetTime()
    C_Timer.After(0.5, WaitChainStep)
end

function WaitChainStep()
    local job = chainJob
    if not job or job.paused then return end
    -- Still loading the profession, crafting, or casting. (The game can say
    -- it's still repeating a batch a stop rule ended; not for long.)
    local busy = craftJob or crafting or CastingNow()
    if not busy and IsRepeatingCraft() then
        job.repeatWaits = (job.repeatWaits or 0) + 1
        busy = job.repeatWaits <= 6
    end
    if busy then
        if craftJob or crafting or CastingNow() then job.repeatWaits = nil end
        C_Timer.After(0.5, WaitChainStep)
        return
    end
    job.repeatWaits = nil
    job.started = GetTime()
    -- A moment for the bags to catch up, then the next step.
    C_Timer.After(0.6, function() Safe("chain", RunChainStep)(true) end)
end

-- Recipe chains ----------------------------------------------------------------
-- When a bar's material is something you can craft (Heavy Leather, from
-- Medium Leather), BarTab can track that recipe too, sized to what the bar
-- is still short. Which of your recipes make what is noted whenever a
-- profession loads, per character, so it works with the window closed:
-- settings.producers["Name-Realm"][outputItemID] =
--   { recipeID, recipeName, profession, skillLineID, qty, name }

function ScanProducers()
    if not (C_TradeSkillUI and C_TradeSkillUI.GetAllRecipeIDs
        and C_TradeSkillUI.GetRecipeSchematic) then return end
    if OthersProfessionShown() then return end
    local okInfo, base = pcall(C_TradeSkillUI.GetBaseProfessionInfo)
    local profession = okInfo and type(base) == "table" and base.professionName
    if not profession or profession == "" then return end
    local ok, ids = pcall(C_TradeSkillUI.GetAllRecipeIDs)
    if not ok or type(ids) ~= "table" or #ids == 0 then return end

    settings.producers = settings.producers or {}
    local mine = settings.producers[CharacterKey()] or {}
    settings.producers[CharacterKey()] = mine
    -- Start this profession over, so forgotten recipes drop out.
    for itemID, entry in pairs(mine) do
        if entry.profession == profession then mine[itemID] = nil end
    end
    -- Every recipe of the profession by name, learned or not, so a recipe
    -- item ("Pattern: Red Woolen Bag") can be matched to its recipe.
    settings.recipeIndex = settings.recipeIndex or {}
    local index = settings.recipeIndex[CharacterKey()] or {}
    settings.recipeIndex[CharacterKey()] = index
    for name, entry in pairs(index) do
        if entry.profession == profession then index[name] = nil end
    end
    -- A recipe's category in the profession window (Intellect Food, Mail
    -- Armor), and its place in the list, for the craft request window.
    local categoryNames = {}
    local function CategoryName(categoryID)
        if not categoryID then return nil end
        if categoryNames[categoryID] == nil then
            local ok, category = pcall(C_TradeSkillUI.GetCategoryInfo, categoryID)
            categoryNames[categoryID] = (ok and type(category) == "table" and category.name) or false
        end
        return categoryNames[categoryID] or nil
    end
    for position, recipeID in ipairs(ids) do
        local okRecipe, info = pcall(C_TradeSkillUI.GetRecipeInfo, recipeID)
        if okRecipe and type(info) == "table" and info.name then
            index[string.lower(info.name)] = { recipeID = recipeID, profession = profession,
                skillLineID = (tonumber(base.professionID) or 0) > 0 and base.professionID or nil,
                learned = info.learned and true or nil }
        end
        if okRecipe and type(info) == "table" and info.learned then
            local okSchematic, schematic = pcall(C_TradeSkillUI.GetRecipeSchematic, recipeID, false)
            local output = okSchematic and type(schematic) == "table" and schematic.outputItemID
            if output and not mine[output] then
                mine[output] = {
                    recipeID = recipeID,
                    recipeName = info.name,
                    profession = profession,
                    skillLineID = (tonumber(base.professionID) or 0) > 0 and base.professionID or nil,
                    qty = math.max(1, tonumber(schematic.quantityMin) or 1),
                    name = GetItemNameByID(output),
                    category = C_TradeSkillUI.GetCategoryInfo and CategoryName(info.categoryID) or nil,
                    position = position,
                    -- Its color for this character's skill now (orange..gray).
                    color = DIFFICULTY_COLORS[info.relativeDifficulty ~= nil and info.relativeDifficulty
                        or info.difficulty or -1],
                }
            end
        end
    end
end

-- Your recipe that makes the named item, if BarTab has seen one.
function FindProducer(itemName)
    local mine = settings.producers and settings.producers[CharacterKey()]
    if not (mine and itemName) then return nil end
    local wanted = string.lower(itemName)
    if C_Item and C_Item.GetItemInfoInstant then
        local ok, itemID = pcall(C_Item.GetItemInfoInstant, itemName)
        if ok and itemID and mine[itemID] then return mine[itemID] end
    end
    for itemID, entry in pairs(mine) do
        entry.name = entry.name or GetItemNameByID(itemID)
        if entry.name and string.lower(entry.name) == wanted then return entry end
    end
end

-- Bars for the recipe that makes this bar's material, sized to the shortfall.
-- How many crafts of the producing recipe cover what the bar is short of.
function ChainShortfallCrafts(item, producer)
    local short = item.goal - GetBarCount(item)
    if short <= 0 then return 0 end
    return math.ceil(short / producer.qty)
end

-- whole: size the new bars to the bar's whole shortfall (Alt-click);
-- otherwise one craft.
function TrackChain(parentKey, whole)
    local parent = trackedItems[parentKey]
    if not parent then return end
    local producer = FindProducer(parent.name)
    if not producer then
        Print("BarTab doesn't know a recipe of yours that makes " .. parent.name
            .. ". Open that profession once so BarTab can see your recipes.")
        return
    end
    -- Not short: you asked for it anyway, so one craft (to stock up).
    local short = parent.goal - GetBarCount(parent)
    local enough = short <= 0
    local reagents = GetRecipeReagents(producer.recipeID)
    if not reagents or #reagents == 0 then
        Print("Couldn't read the " .. (producer.recipeName or parent.name) .. " recipe right now; try again with the profession open.")
        return
    end

    local crafts = (whole and not enough) and math.ceil(short / producer.qty) or 1
    local recipeName = producer.recipeName or GetRecipeName(producer.recipeID) or parent.name
    local parts = {}
    for index, reagent in ipairs(reagents) do
        local goal = crafts * reagent.need
        local key = RecipeKey(reagent.name, producer.recipeID)
        local item = trackedItems[key]
        if item then
            if item.goal < goal then item.goal, item.countFrom, item.countDone = goal, nil, nil end
        else
            trackedItems[key] = {
                name = reagent.name,
                itemID = reagent.itemID,
                start = 0,
                goal = goal,
                recipeID = producer.recipeID,
                profession = producer.profession,
                skillLineID = producer.skillLineID,
                label = recipeName,
                chainFor = parentKey,
                -- Just above the bar it feeds: crafted first.
                order = (parent.order or NextOrder()) - 0.5 + index * 0.01,
            }
        end
        parts[#parts + 1] = goal .. " " .. reagent.name
    end
    NormalizeOrder()
    UpdateBars()
    if enough then
        Print(("You already have enough %s for %s; tracking one craft of %s anyway, needing %s. Use Crafts on its bar for more."):format(
            parent.name, DisplayName(parent), recipeName, table.concat(parts, ", ")))
        return
    end
    Print(("Tracking how to make %d %s for %s: %d craft(s) of %s, needing %s."):format(
        crafts * producer.qty, parent.name, DisplayName(parent), crafts, recipeName,
        table.concat(parts, ", ")))
end

-- The recipe that makes this bar's material, unless you already track it.
function CanTrackChain(item)
    if item.container then return nil end
    local producer = FindProducer(item.name)
    if producer and not IsTrackedRecipe(producer.recipeID) then return producer end
end

-- Tooltip lines: what this bar feeds, and whether you can make its material.
function AddChainLines(item)
    if item.container then return end
    local fed = item.chainFor and trackedItems[item.chainFor]
    if fed then
        GameTooltip:AddLine("Makes " .. fed.name .. " for " .. DisplayName(fed), 0.8, 0.8, 0.8)
    end
    -- What the lighter stretch on the bar means.
    local count = GetBarCount(item)
    local okMake, makeable = pcall(MakeableCount, item, count)
    if okMake and makeable and makeable > 0 then
        GameTooltip:AddLine(("You could make %d more %s from what's in your bags%s"):format(makeable, item.name,
            (count + makeable >= item.goal) and ", enough for the rest of the bar" or ""), 0.5, 1, 0.5, true)
    end
    -- Only one of your other characters can make it.
    if not ProducerFor(ItemIDFor(item), item.name) and count < item.goal then
        local okMakers, makers = pcall(AltMakers, ItemIDFor(item), item.name)
        if okMakers and #makers > 0 then
            GameTooltip:AddLine(JoinNames(makers, 3) .. " can make " .. item.name .. ".", 0.5, 0.8, 1, true)
        end
    end
    local producer = CanTrackChain(item)
    if producer and GetBarCount(item) < item.goal then
        local how = producer.profession or producer.recipeName or "a recipe"
        if producer.recipeName and producer.profession
            and string.lower(producer.recipeName) ~= string.lower(item.name) then
            how = producer.profession .. " (" .. producer.recipeName .. ")"
        end
        GameTooltip:AddLine("You can make " .. item.name .. " with " .. how
            .. "; right-click to track that too (one craft, or Alt-click the menu for all you're short).",
            0.5, 1, 0.5, true)
    end
end

producerWatcher = CreateFrame("Frame")
producerWatcher.barTabOwn = true -- never muted by BarTab's silent profession loads
for _, tradeEvent in ipairs({ "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE",
    "TRADE_SKILL_DATA_SOURCE_CHANGED", "NEW_RECIPE_LEARNED" }) do
    pcall(producerWatcher.RegisterEvent, producerWatcher, tradeEvent)
end
producerScanPending = false
producerWatcher:SetScript("OnEvent", function(_, event, arg1)
    if event == "NEW_RECIPE_LEARNED" and arg1 then
        -- Appearance offers are only made for recipes you know, so a mark on
        -- one you're only now learning is stray (an older trainer window).
        if settings.appearanceOffered and settings.appearanceOffered[CharacterKey()] then
            settings.appearanceOffered[CharacterKey()][arg1] = nil
        end
        Safe("trainer", ActivateLearnedRecipe)(arg1)
        C_Timer.After(1, function() Safe("appearances", CheckNewRecipe)(arg1, 1) end)
    end
    if producerScanPending then return end
    producerScanPending = true
    C_Timer.After(0.5, function()
        producerScanPending = false
        pcall(ScanProducers)
        Safe("whole recipes", CompleteTrackedRecipes)()
        Safe("trainer", CheckLearnedRecipes)()
        Safe("appearances", ScanAppearanceRecipes)()
        local okColors, changed = pcall(RefreshRecipeColors)
        if okColors and changed then UpdateBars() end
    end)
end)

-- Appearances ------------------------------------------------------------------
-- Optionally (settings.appearanceRecipes), recipes that make gear whose
-- appearance you haven't collected get bars: one craft's worth of each
-- ingredient, untracked after crafting. Checked when you learn a recipe and
-- whenever a profession loads. Each recipe is offered once per character
-- (settings.appearanceOffered), so untracking one keeps it gone.
-- Recipes that no longer give skill (green, gray) are left out unless
-- settings.appearanceAllColors is on.

-- Whether an offered recipe is asked about or tracked straight away
-- (settings.appearanceBars: "ask" or "all"; "main", from before 1.60.1.27,
-- becomes "all" at login). Either way the whole recipe is tracked.
APPEARANCE_MODES = {
    { key = "ask", name = "Ask about each recipe" },
    { key = "all", name = "Track them straight away" },
}
appearanceQueue = {} -- recipes waiting for you to pick ingredients
appearanceSettled = {} -- recipeID -> true: not gear, can't collect, or collected (this session)

-- "uncollected", "collected", "none" (not gear), "unusable" (this character
-- can't collect it) or "loading" (ask again later).
function AppearanceStatus(itemID)
    local T = C_TransmogCollection
    if not (itemID and T and T.GetItemInfo) then return "none" end
    if not IsItemLoaded(itemID) then
        if C_Item and C_Item.RequestLoadItemDataByID then
            pcall(C_Item.RequestLoadItemDataByID, itemID)
        end
        return "loading"
    end
    local ok, appearanceID, sourceID = pcall(T.GetItemInfo, itemID)
    if not ok or not appearanceID then return "none" end
    if sourceID and T.PlayerCanCollectSource then
        local okCan, hasData, canCollect = pcall(T.PlayerCanCollectSource, sourceID)
        if okCan and hasData and not canCollect then return "unusable" end
    end
    -- Any item with the same look counts, not just this one.
    if sourceID and T.GetAppearanceInfoBySource then
        local okInfo, info = pcall(T.GetAppearanceInfoBySource, sourceID)
        if okInfo and type(info) == "table" and info.appearanceIsCollected ~= nil then
            return info.appearanceIsCollected and "collected" or "uncollected"
        end
    end
    if sourceID and T.GetSourceInfo then
        local okInfo, info = pcall(T.GetSourceInfo, sourceID)
        if okInfo and type(info) == "table" and info.isCollected then return "collected" end
    end
    if T.PlayerHasTransmog then
        local okHas, has = pcall(T.PlayerHasTransmog, itemID)
        if okHas and has then return "collected" end
    end
    return "uncollected"
end

-- A copy already crafted (bags, bank or an alt) just needs
-- equipping or disenchanting, not another craft.
function OwnsCopy(itemID)
    if CountWhere(itemID, true, false) > 0 then return true end
    for _, snapshot in pairs(settings.inventory or {}) do
        if ((snapshot.bags or {})[itemID] or 0) + ((snapshot.bank or {})[itemID] or 0) > 0 then
            return true
        end
    end
    return false
end

function AppearanceOffered()
    settings.appearanceOffered = settings.appearanceOffered or {}
    local key = CharacterKey()
    settings.appearanceOffered[key] = settings.appearanceOffered[key] or {}
    return settings.appearanceOffered[key]
end

-- Whether the recipe's color lets it in. Unknown colors (profession not
-- loaded) count: a newly learned recipe is almost always orange.
function AppearanceColorOK(recipeID)
    if settings.appearanceAllColors then return true end
    local color = GetRecipeColor(recipeID)
    return color ~= "green" and color ~= "gray"
end

-- The profession a recipe belongs to, named the way BarTab's headings are
-- (the name your other bars or recipes of that skill line already use).
function RecipeProfession(recipeID)
    local id, name
    if C_TradeSkillUI and C_TradeSkillUI.GetTradeSkillLineForRecipe then
        local ok, lineID, lineName, parentID, parentName = pcall(C_TradeSkillUI.GetTradeSkillLineForRecipe, recipeID)
        if ok then
            if parentID and parentID > 0 then
                id, name = parentID, parentName
            else
                id, name = lineID, lineName
            end
        end
    end
    if id then
        for _, item in pairs(trackedItems) do
            if item.skillLineID == id and item.profession then return item.profession, id end
        end
        local mine = settings.producers and settings.producers[CharacterKey()]
        for _, entry in pairs(mine or {}) do
            if entry.skillLineID == id and entry.profession then return entry.profession, id end
        end
    end
    local loaded, loadedID = LoadedProfession()
    if loaded and (not id or loadedID == id) then return loaded, loadedID end
    if name and name ~= "" then return name, id end
    return loaded, loadedID
end

-- The ingredient needed most (Heavy Leather for Hillman's Cloak, not its
-- thread or hide); the first one listed wins a tie.
-- The ingredient a recipe is mostly about: the one it takes most of, not
-- counting vendor-bought ones (vials, thread) unless that's all there is.
function MainReagentIndex(reagents)
    local best
    for index, reagent in ipairs(reagents) do
        local vendor = IsVendorMaterial and IsVendorMaterial({ name = reagent.name, itemID = reagent.itemID })
        if not vendor and (not best or reagent.need > reagents[best].need) then best = index end
    end
    if best then return best end
    best = 1
    for index, reagent in ipairs(reagents) do
        if reagent.need > reagents[best].need then best = index end
    end
    return best
end

-- Adds one craft's worth of bars for the recipe: for the ingredients picked
-- (a set of indexes), else the whole recipe (every ingredient but the
-- vendor-bought ones; all of them if that's all there is).
-- Bars go to Inactive when settings.appearanceInactive is on. Returns the
-- recipe's name, or nil.
function TrackRecipeForAppearance(recipeID, outputID, profession, skillLineID, picks, which, kind, crafts)
    local forAppearance = kind == nil or kind == "appearance"
    local reagents = GetRecipeReagents(recipeID)
    if not reagents or #reagents == 0 then return nil end
    if not picks then
        picks = {}
        for index, reagent in ipairs(reagents) do
            if settings.showVendorMats or not IsVendorMaterial({ name = reagent.name, itemID = reagent.itemID }) then
                picks[index] = true
            end
        end
        if not next(picks) then
            for index in ipairs(reagents) do picks[index] = true end
        end
    end
    local recipeName = GetRecipeName(recipeID) or GetItemNameByID(outputID) or ("recipe " .. recipeID)
    for index, reagent in ipairs(reagents) do
        local key = RecipeKey(reagent.name, recipeID)
        if picks[index] and not trackedItems[key] then
            trackedItems[key] = {
                name = reagent.name,
                itemID = reagent.itemID,
                start = 0,
                goal = reagent.need * (crafts or 1),
                recipeID = recipeID,
                profession = profession,
                skillLineID = skillLineID,
                label = recipeName,
                afterCraft = forAppearance and "untrack" or nil,
                forAppearance = forAppearance and outputID or nil,
                inactive = forAppearance and settings.appearanceInactive or nil,
                order = NextOrder(),
            }
        end
    end
    if forAppearance then AppearanceOffered()[recipeID] = true end
    return recipeName
end

-- Checks one recipe. Returns a candidate { recipeID, outputID, profession,
-- skillLineID } if it qualifies, "retry" if its item hasn't loaded yet,
-- else nil.
function ConsiderAppearanceRecipe(recipeID, profession, skillLineID)
    local offered = AppearanceOffered()
    if appearanceSettled[recipeID] or offered[recipeID] or IsTrackedRecipe(recipeID)
        or IsAppearanceQueued(recipeID) then
        return nil
    end
    local outputID = GetRecipeOutput(recipeID)
    if not outputID then return nil end
    local status = AppearanceStatus(outputID)
    if status == "loading" then return "retry" end
    if status == "none" or status == "unusable" or status == "collected" then
        appearanceSettled[recipeID] = true
        return nil
    end
    if status ~= "uncollected" or OwnsCopy(outputID) or not AppearanceColorOK(recipeID) then
        return nil
    end
    return { recipeID = recipeID, outputID = outputID, profession = profession, skillLineID = skillLineID }
end

function AnnounceAppearanceBars(names, kind)
    if #names == 0 then return end
    UpdateBars()
    if kind == "favorite" then
        if #names == 1 then
            Print("Tracking " .. names[1] .. " (one craft).")
        else
            Print("Tracking " .. #names .. " favorite recipes (one craft each): " .. table.concat(names, ", ") .. ".")
        end
        return
    end
    local where = settings.appearanceInactive and "; in Inactive" or ""
    if #names == 1 then
        Print("Tracking " .. names[1] .. " for an appearance you haven't collected (one craft"
            .. where .. "; untracked after crafting).")
    else
        Print("Tracking " .. #names .. " recipes for appearances you haven't collected (one craft each"
            .. where .. "; untracked after crafting): " .. table.concat(names, ", ") .. ".")
    end
end

-- Adds bars for each candidate; which = "main" or "all".
-- Whether every ingredient of these recipes has its name loaded (an item
-- the game hasn't loaded yet reads "item 1529"). Asks the game for any
-- that aren't.
function ReagentNamesLoaded(recipeIDs)
    local ready = true
    for _, recipeID in ipairs(recipeIDs) do
        for _, reagent in ipairs(GetRecipeReagents(recipeID) or {}) do
            if reagent.name == "item " .. tostring(reagent.itemID) then ready = false end
        end
    end
    return ready
end

-- Runs fn once the ingredients' names have loaded (or after 3 seconds).
function WhenReagentNamesLoaded(recipeIDs, fn, tries)
    tries = tries or 0
    if tries >= 10 or ReagentNamesLoaded(recipeIDs) then return fn() end
    C_Timer.After(0.3, function() WhenReagentNamesLoaded(recipeIDs, fn, tries + 1) end)
end

-- Places a BarTab window beside the settings window when that's open, so
-- neither hides the other; otherwise near the top of the screen.
function PlaceBesideSettings(frame)
    frame:ClearAllPoints()
    if configFrame and configFrame:IsShown() then
        frame:SetPoint("TOPLEFT", configFrame, "TOPRIGHT", 8, 0)
    else
        frame:SetPoint("TOP", UIParent, "TOP", 0, -135)
    end
end

function TrackAppearanceCandidates(list, which)
    local ids = {}
    for _, entry in ipairs(list) do ids[#ids + 1] = entry.recipeID end
    WhenReagentNamesLoaded(ids, function() TrackAppearanceCandidatesNow(list, which) end)
end

function TrackAppearanceCandidatesNow(list)
    local names = {}
    for _, entry in ipairs(list) do
        local name = TrackRecipeForAppearance(entry.recipeID, entry.outputID,
            entry.profession, entry.skillLineID, nil, nil, entry.kind)
        if name then names[#names + 1] = name end
    end
    AnnounceAppearanceBars(names, list[1] and list[1].kind)
end

-- One recipe: ask about it, or track it as the setting says.
function OfferAppearanceRecipe(entry)
    if (settings.appearanceBars or "ask") == "ask" then
        appearanceQueue[#appearanceQueue + 1] = entry
        ShowAppearancePrompt()
    else
        TrackAppearanceCandidates({ entry })
    end
end

-- Whether BarTab may ask now: not while a window is already up, and not
-- after you closed one with "Later" until you next open a profession window
-- yourself (profession loads also happen when you just hover a bar).
function AppearanceAskBlocked()
    if appearanceSnoozed then return true end
    if #appearanceQueue > 0 then return true end
    if appearanceSummary and appearanceSummary:IsShown() then return true end
    return false
end

-- A recipe you just learned. Always asked about, even after you closed an
-- earlier window: learning it is a fresh reason to ask.
function CheckNewRecipe(recipeID, attempt)
    if not settings.appearanceRecipes then return end
    if appearanceSummary and appearanceSummary:IsShown() then return end
    local profession, skillLineID = RecipeProfession(recipeID)
    local result = ConsiderAppearanceRecipe(recipeID, profession, skillLineID)
    if result == "retry" then
        if attempt < 4 then
            C_Timer.After(2, function() Safe("appearances", CheckNewRecipe)(recipeID, attempt + 1) end)
        end
    elseif result then
        OfferAppearanceRecipe(result)
    end
end

-- Every learned recipe of the loaded profession. Several at once (your first
-- scan, usually) get one summary window instead of a window each.
function ScanAppearanceRecipes()
    if not settings.appearanceRecipes or AppearanceAskBlocked() then return end
    if not (C_TradeSkillUI and C_TradeSkillUI.GetAllRecipeIDs) then return end
    local profession, professionID = LoadedProfession()
    if not profession then return end
    local ok, ids = pcall(C_TradeSkillUI.GetAllRecipeIDs)
    if not ok or type(ids) ~= "table" then return end
    local list = {}
    for _, recipeID in ipairs(ids) do
        local okRecipe, info = pcall(C_TradeSkillUI.GetRecipeInfo, recipeID)
        if okRecipe and type(info) == "table" and info.learned then
            local result = ConsiderAppearanceRecipe(recipeID, profession, professionID)
            if type(result) == "table" then list[#list + 1] = result end
        end
    end
    if #list == 1 then
        OfferAppearanceRecipe(list[1])
    elseif #list > 1 then
        ShowAppearanceSummary(list, profession)
    end
end

-- The summary window: N recipes found; track them all (whole recipes), go
-- one by one, skip them all, or decide later.
function CreateAppearanceSummary()
    local ok, frame = pcall(CreateBarTabWindow, "BarTabAppearanceSummary")
    if not ok then
        frame = CreateFrame("Frame", "BarTabAppearanceSummary", UIParent, "BackdropTemplate")
        if frame.SetBackdrop then
            frame:SetBackdrop({
                bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
                edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
                tile = true, tileSize = 32, edgeSize = 32,
                insets = { left = 11, right = 12, top = 12, bottom = 11 },
            })
        end
        local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
        close:SetPoint("TOPRIGHT", -4, -4)
    end
    frame:SetWidth(360)
    frame:SetPoint("TOP", UIParent, "TOP", 0, -135)
    -- Above BarTab's settings window (turning the option on there can
    -- open this) and other dialogs.
    frame:SetFrameStrata("FULLSCREEN_DIALOG")
    frame:SetToplevel(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
    frame:SetClampedToScreen(true)
    tinsert(UISpecialFrames, "BarTabAppearanceSummary") -- Escape closes it (Later)

    local title = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    title:SetPoint("TOP", 0, -6)
    title:SetText("BarTab: new appearances")

    frame.text = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    frame.text:SetPoint("TOPLEFT", 16, -32)
    frame.text:SetPoint("RIGHT", -16, 0)
    frame.text:SetJustifyH("LEFT")

    frame.names = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    frame.names:SetPoint("TOPLEFT", frame.text, "BOTTOMLEFT", 0, -6)
    frame.names:SetPoint("RIGHT", -16, 0)
    frame.names:SetJustifyH("LEFT")

    local function button(text, onClick)
        local b = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
        b:SetSize(158, 22)
        b:SetText(text)
        b:SetScript("OnClick", onClick)
        return b
    end
    frame.trackButton = button("Track them all", function() AnswerAppearanceSummary("track") end)
    frame.trackButton:SetPoint("BOTTOMRIGHT", frame, "BOTTOM", -4, 40)
    local each = button("One by one", function() AnswerAppearanceSummary("each") end)
    each:SetPoint("BOTTOMLEFT", frame, "BOTTOM", 4, 40)
    frame.skipButton = button("Skip all", function() AnswerAppearanceSummary("skip") end)
    frame.skipButton:SetPoint("BOTTOMRIGHT", frame, "BOTTOM", -4, 12)
    frame.laterButton = button("Later", function() AnswerAppearanceSummary("later") end)
    frame.laterButton:SetPoint("BOTTOMLEFT", frame, "BOTTOM", 4, 12)
    frame.title = title

    -- Closed with X or Escape: the same as Later (for favorites, Cancel).
    frame:SetScript("OnHide", function(self)
        if self.list and self.kind == "favorite" then
            self.list = nil
        elseif self.list then
            self.list = nil
            appearanceSnoozed = true
            Print("BarTab will ask about them again next time you open a profession window, or now with /bartab appearances scan.")
        end
    end)

    frame:Hide()
    return frame
end

APPEARANCE_SUMMARY_NAMES = 8

function ShowAppearanceSummary(list, profession, kind)
    local frame = appearanceSummary
    if not frame then
        frame = CreateAppearanceSummary()
        appearanceSummary = frame
    end
    frame.list, frame.kind = list, kind
    if kind == "favorite" then
        frame.title:SetText("BarTab: favorite recipes")
        frame.text:SetText(("%d of your favorite %s recipes aren't tracked yet. Track one craft of each?")
            :format(#list, profession or ""))
        frame.skipButton:Hide()
        frame.laterButton:SetText(CANCEL or "Cancel")
        frame.laterButton:ClearAllPoints()
        frame.laterButton:SetPoint("BOTTOM", frame, "BOTTOM", 0, 12)
    else
        frame.title:SetText("BarTab: new appearances")
        frame.text:SetText(("BarTab found %d %s recipes for appearances you haven't collected. Track one craft of each%s?")
            :format(#list, profession or "", settings.appearanceInactive and " (in Inactive)" or ""))
        frame.skipButton:Show()
        frame.laterButton:SetText("Later")
        frame.laterButton:ClearAllPoints()
        frame.laterButton:SetPoint("BOTTOMLEFT", frame, "BOTTOM", 4, 12)
    end
    local names = {}
    for i, entry in ipairs(list) do
        if i > APPEARANCE_SUMMARY_NAMES then
            names[#names + 1] = "and " .. (#list - APPEARANCE_SUMMARY_NAMES) .. " more"
            break
        end
        names[#names + 1] = GetRecipeName(entry.recipeID) or GetItemNameByID(entry.outputID) or ("recipe " .. entry.recipeID)
    end
    frame.names:SetText(table.concat(names, ", "))
    local textHeight = (frame.text:GetStringHeight() or 24) + 6 + (frame.names:GetStringHeight() or 24)
    frame:SetHeight(38 + textHeight + 6 + 72)
    PlaceBesideSettings(frame)
    frame:Show()
    frame:Raise()
end

function AnswerAppearanceSummary(answer)
    local frame = appearanceSummary
    local list = frame and frame.list
    if not list then return end
    frame.list = nil -- answered: hiding isn't "Later"
    frame:Hide()
    if answer == "track" then
        TrackAppearanceCandidates(list, "all")
    elseif answer == "each" then
        for _, entry in ipairs(list) do appearanceQueue[#appearanceQueue + 1] = entry end
        ShowAppearancePrompt()
    elseif frame.kind == "favorite" then
        return -- Cancel
    elseif answer == "skip" then
        local offered = AppearanceOffered()
        for _, entry in ipairs(list) do offered[entry.recipeID] = true end
        Print("Skipped " .. #list .. " recipes; BarTab won't offer them again. New recipes you learn will still be offered.")
    else
        appearanceSnoozed = true
        Print("BarTab will ask about them again next time you open a profession window, or now with /bartab appearances scan.")
    end
end

function IsAppearanceQueued(recipeID)
    for _, entry in ipairs(appearanceQueue) do
        if entry.recipeID == recipeID then return true end
    end
    return false
end

-- The one-recipe window, one recipe at a time. Track adds bars for the
-- whole recipe; Not this one skips the recipe for good; closing it asks
-- again next session (or with /bartab appearances scan).
-- "Track with settings..." (the profession window's BarTab button): the same
-- window with the recipe's settings, so the bars start out sized and set up
-- rather than needing a trip to the right-click menu.
TRACK_OPTIONS_HEIGHT = 112
PROMPT_TITLES = {
    appearance = "BarTab: new appearance", favorite = "BarTab: favorite recipe",
    trainer = "BarTab: trainer recipe", skill = "BarTab: make until I reach",
    track = "BarTab: track recipe",
}
STOP_CHOICES = { "never", "skill", "yellow", "green", "gray" }

function TrackWithOptions(recipeID)
    if not recipeID then
        Print("Select the recipe in your profession window first.")
        return
    end
    local profession, skillLineID = LoadedProfession()
    if not profession then profession, skillLineID = RecipeProfession(recipeID) end
    local reagents = GetRecipeReagents(recipeID)
    if not reagents or #reagents == 0 then
        Print("Couldn't read this recipe's ingredients.")
        return
    end
    if (appearanceSummary and appearanceSummary:IsShown()) or #appearanceQueue > 0 then
        Print("Finish the BarTab window that's open first.")
        return
    end
    -- Start from the recipe's current settings if it already has bars.
    local existing
    for _, item in pairs(trackedItems) do
        if item.recipeID == recipeID and not item.container and not IsOutputBar(item)
            and (not existing or (item.order or 0) < (existing.order or 0)) then
            existing = item
        end
    end
    local options = {
        crafts = math.max(1, existing and SizedCrafts(existing) or 1),
        afterCraft = existing and existing.afterCraft or "keep",
        untilSkill = existing and existing.untilSkill or nil,
        untilColor = existing and existing.untilColor or nil,
    }
    if existing then
        options.countDown = CountsDown(existing)
    else
        options.countDown = settings.countDownDefault and true or false
    end
    appearanceQueue[1] = { recipeID = recipeID, outputID = GetRecipeOutput(recipeID),
        profession = profession, skillLineID = skillLineID, kind = "track",
        crafts = options.crafts, options = options }
    ShowAppearancePrompt()
end

-- The next multiple of 5 in the recipe's profession (capped), and the
-- current skill; nil if the skill can't be read.
function NextSkillTier(entry)
    local skill, profession, cap = GetProfessionSkill({ recipeID = entry.recipeID,
        profession = entry.profession, skillLineID = entry.skillLineID })
    if not skill then return nil end
    local tier = (math.floor(skill / 5) + 1) * 5
    if cap and cap > 0 then tier = math.min(tier, cap) end
    return tier, skill, profession or entry.profession
end

local function StopText(options)
    if options.untilColor then return "Stop tracking: when it turns " .. options.untilColor end
    if options.untilSkill ~= nil then return "Stop tracking: at skill" end
    return "Stop tracking: never"
end

local function AfterText(options)
    for _, mode in ipairs(AFTER_CRAFT_MODES) do
        if mode.key == (options.afterCraft or "keep") then return "After crafting: " .. mode.phrase end
    end
    return "After crafting: keep the bar"
end

function CreateTrackOptions(frame)
    local panel = CreateFrame("Frame", nil, frame)
    panel:SetSize(288, TRACK_OPTIONS_HEIGHT)

    local craftsLabel = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    craftsLabel:SetPoint("TOPLEFT", 4, -6)
    craftsLabel:SetText("Crafts:")
    local craftsBox = CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
    craftsBox:SetSize(44, 20)
    craftsBox:SetPoint("LEFT", craftsLabel, "RIGHT", 10, 0)
    craftsBox:SetAutoFocus(false)
    craftsBox:SetNumeric(true)
    craftsBox:SetMaxLetters(4)
    craftsBox:SetScript("OnTextChanged", function(self)
        local entry = frame.entry
        local crafts = tonumber(self:GetText())
        if entry and entry.options and crafts and crafts >= 1 then
            entry.crafts, entry.options.crafts = crafts, crafts
        end
    end)
    craftsBox:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    craftsBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    panel.craftsBox = craftsBox

    local tierButton = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    tierButton:SetSize(150, 22)
    tierButton:SetPoint("LEFT", craftsBox, "RIGHT", 10, 0)
    tierButton:SetScript("OnClick", function(self)
        if self.crafts then craftsBox:SetText(tostring(self.crafts)) end
    end)
    panel.tierButton = tierButton

    local afterButton = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    afterButton:SetSize(288, 22)
    afterButton:SetPoint("TOPLEFT", 0, -32)
    afterButton:SetScript("OnClick", function(self)
        local options = frame.entry and frame.entry.options
        if not options then return end
        local index = 1
        for i, mode in ipairs(AFTER_CRAFT_MODES) do
            if mode.key == (options.afterCraft or "keep") then index = i end
        end
        options.afterCraft = AFTER_CRAFT_MODES[index % #AFTER_CRAFT_MODES + 1].key
        self:SetText(AfterText(options))
    end)
    panel.afterButton = afterButton

    local stopButton = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    stopButton:SetSize(230, 22)
    stopButton:SetPoint("TOPLEFT", 0, -60)
    local stopBox = CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
    stopBox:SetSize(44, 20)
    stopBox:SetPoint("LEFT", stopButton, "RIGHT", 12, 0)
    stopBox:SetAutoFocus(false)
    stopBox:SetNumeric(true)
    stopBox:SetMaxLetters(4)
    stopBox:SetScript("OnTextChanged", function(self)
        local options = frame.entry and frame.entry.options
        if options and options.untilSkill ~= nil then
            options.untilSkill = tonumber(self:GetText()) or false
        end
    end)
    stopBox:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    stopBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    stopButton:SetScript("OnClick", function(self)
        local entry = frame.entry
        local options = entry and entry.options
        if not options then return end
        local current = options.untilColor or (options.untilSkill ~= nil and "skill") or "never"
        local index = 1
        for i, key in ipairs(STOP_CHOICES) do
            if key == current then index = i end
        end
        local nextKey = STOP_CHOICES[index % #STOP_CHOICES + 1]
        options.untilSkill, options.untilColor = nil, nil
        if nextKey == "skill" then
            options.untilSkill = NextSkillTier(entry) or false
            stopBox:SetText(options.untilSkill and tostring(options.untilSkill) or "")
        elseif nextKey ~= "never" then
            options.untilColor = nextKey
        end
        stopBox:SetShown(options.untilSkill ~= nil)
        self:SetText(StopText(options))
    end)
    panel.stopButton, panel.stopBox = stopButton, stopBox

    local countCheck = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
    countCheck:SetSize(24, 24)
    countCheck:SetPoint("TOPLEFT", 0, -86)
    if type(countCheck.Text) == "table" then countCheck.Text:SetText("") end
    local countLabel = countCheck:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    countLabel:SetPoint("LEFT", countCheck, "RIGHT", 4, 0)
    countLabel:SetText("Count down as you craft")
    countCheck:SetScript("OnClick", function(self)
        local options = frame.entry and frame.entry.options
        if options then options.countDown = self:GetChecked() and true or false end
    end)
    panel.countCheck = countCheck

    panel:Hide()
    return panel
end

function FillTrackOptions(panel, entry)
    local options = entry.options
    panel.craftsBox:SetText(tostring(options.crafts or 1))
    local tier, skill, profession = NextSkillTier(entry)
    if tier and tier > skill then
        panel.tierButton.crafts = tier - skill
        panel.tierButton:SetText(("To %s %d"):format(profession or "skill", tier))
        panel.tierButton:Show()
    else
        panel.tierButton.crafts = nil
        panel.tierButton:Hide()
    end
    panel.afterButton:SetText(AfterText(options))
    panel.stopButton:SetText(StopText(options))
    panel.stopBox:SetText(options.untilSkill and tostring(options.untilSkill) or "")
    panel.stopBox:SetShown(options.untilSkill ~= nil)
    panel.countCheck:SetChecked(options.countDown and true or false)
end

-- After Track in the "Track with settings..." window: size and set up all of
-- the recipe's bars (new and existing ones alike).
-- A recipe first tracked for its appearance, now set up for something else
-- ("Make until I reach...", "Track with settings..."): its bars become
-- ordinary ones, no longer removed once the look is collected.
function ClearAppearanceRule(recipeID)
    for _, item in pairs(trackedItems) do
        if item.recipeID == recipeID and not item.container and item.forAppearance then
            item.forAppearance = nil
            if item.afterCraft == "untrack" then item.afterCraft = nil end
        end
    end
end

function ApplyTrackOptions(entry, name)
    local recipeID, options = entry.recipeID, entry.options
    ClearAppearanceRule(recipeID)
    local crafts = math.max(1, math.floor(tonumber(options.crafts) or 1))
    SizeRecipeBars(recipeID, crafts, true)
    local afterCraft = (options.afterCraft ~= "keep") and options.afterCraft or nil
    for _, item in pairs(trackedItems) do
        if item.recipeID == recipeID and not item.container then
            item.afterCraft = afterCraft
            if not IsOutputBar(item) then item.countDown = options.countDown and true or false end
        end
    end
    local level = options.untilSkill or nil
    local _, skill, profession = NextSkillTier(entry)
    if level and skill and level <= skill then
        Print(("Your %s is already %d, so no skill level to stop at was set."):format(profession or "skill", skill))
        level = nil
    end
    SetStopRule(recipeID, level, options.untilColor, true)
    UpdateBars()

    local parts = { crafts .. (crafts == 1 and " craft" or " crafts") }
    if afterCraft then
        for _, mode in ipairs(AFTER_CRAFT_MODES) do
            if mode.key == afterCraft then parts[#parts + 1] = "after crafting, " .. mode.phrase end
        end
    end
    if level then
        parts[#parts + 1] = ("stops at %s %d"):format(profession or "skill", level)
    elseif options.untilColor then
        parts[#parts + 1] = "stops when it turns " .. ColorText(options.untilColor)
    end
    if options.countDown then parts[#parts + 1] = "counts down as you craft" end
    Print(("Tracking %s: %s."):format(name, table.concat(parts, "; ")))
end

function CreateAppearancePrompt()
    local ok, frame = pcall(CreateBarTabWindow, "BarTabAppearanceFrame")
    if not ok then
        frame = CreateFrame("Frame", "BarTabAppearanceFrame", UIParent, "BackdropTemplate")
        if frame.SetBackdrop then
            frame:SetBackdrop({
                bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
                edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
                tile = true, tileSize = 32, edgeSize = 32,
                insets = { left = 11, right = 12, top = 12, bottom = 11 },
            })
        end
        local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
        close:SetPoint("TOPRIGHT", -4, -4)
    end
    frame:SetSize(320, 150)
    frame:SetPoint("TOP", UIParent, "TOP", 0, -135)
    -- Above BarTab's settings window (turning the option on there can
    -- open this) and other dialogs.
    frame:SetFrameStrata("FULLSCREEN_DIALOG")
    frame:SetToplevel(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
    frame:SetClampedToScreen(true)
    tinsert(UISpecialFrames, "BarTabAppearanceFrame") -- Escape closes it

    frame.title = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    frame.title:SetPoint("TOP", 0, -6)
    frame.title:SetText("BarTab: new appearance")

    frame.text = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    frame.text:SetPoint("TOPLEFT", 16, -32)
    frame.text:SetPoint("RIGHT", -16, 0)
    frame.text:SetJustifyH("LEFT")

    frame.more = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    frame.options = CreateTrackOptions(frame)

    local track = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    track:SetSize(110, 22)
    track:SetPoint("BOTTOMRIGHT", frame, "BOTTOM", -4, 12)
    track:SetText("Track")
    track:SetScript("OnClick", function() AnswerAppearancePrompt("track") end)

    local skip = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    skip:SetSize(110, 22)
    skip:SetPoint("BOTTOMLEFT", frame, "BOTTOM", 4, 12)
    skip:SetText("Not this one")
    skip:SetScript("OnClick", function() AnswerAppearancePrompt("skip") end)
    frame.skipButton = skip

    -- Closed without an answer (X or Escape): ask again next session.
    frame:SetScript("OnHide", function(self)
        if self.answered then self.answered = nil return end
        if self.entry then
            local appearance = self.entry.kind == nil or self.entry.kind == "appearance"
            self.entry = nil
            for i = #appearanceQueue, 1, -1 do appearanceQueue[i] = nil end
            if appearance then
                appearanceSnoozed = true
                Print("BarTab will ask again next time you open a profession window, or now with /bartab appearances scan.")
            end
        end
    end)

    frame:Hide()
    return frame
end

function ShowAppearancePrompt()
    local frame = appearancePrompt
    if frame and frame:IsShown() then return end
    local entry = appearanceQueue[1]
    if not entry then return end
    -- Wait (up to 3 seconds) for ingredient names, so the bars don't read
    -- "item 1529".
    if not ReagentNamesLoaded({ entry.recipeID }) and (entry.nameTries or 0) < 10 then
        entry.nameTries = (entry.nameTries or 0) + 1
        if not appearancePromptWaiting then
            appearancePromptWaiting = true
            C_Timer.After(0.3, function()
                appearancePromptWaiting = nil
                ShowAppearancePrompt()
            end)
        end
        return
    end
    local reagents = GetRecipeReagents(entry.recipeID)
    if not reagents or #reagents == 0 then
        table.remove(appearanceQueue, 1)
        return ShowAppearancePrompt()
    end
    if not frame then
        frame = CreateAppearancePrompt()
        appearancePrompt = frame
    end
    frame.entry, frame.reagents = entry, reagents
    frame.title:SetText(PROMPT_TITLES[entry.kind or "appearance"] or PROMPT_TITLES.appearance)
    -- "Not this one" means "don't offer it again"; for something you asked
    -- for yourself it's just Cancel.
    frame.skipButton:SetText((entry.kind == "track" or entry.kind == "skill") and (CANCEL or "Cancel") or "Not this one")
    local recipeName = GetRecipeName(entry.recipeID) or GetItemNameByID(entry.outputID) or "This recipe"
    frame.text:SetText(recipeName .. (entry.kind == "skill" and (" until " .. (entry.profession or "skill") .. " "
            .. entry.level .. " (at least " .. entry.crafts .. (entry.crafts == 1 and " craft" or " crafts")
            .. "). All its ingredients are tracked for that many.")
        or entry.kind == "track" and ": all its ingredients are tracked (vendor-bought ones aside). Set it up:"
        or entry.kind == "favorite" and " is a favorite recipe."
        or entry.kind == "trainer" and (entry.notLearned and (" (not learned yet"
            .. (entry.needSkill and ("; needs " .. entry.needSkill) or "") .. ").") or ".")
        or " makes an appearance you haven't collected.")
        .. ((entry.kind == "skill" or entry.kind == "track") and "" or " Track one craft of it (all its ingredients)?"))
    local textHeight = frame.text:GetStringHeight() or 24
    local y = -36 - textHeight
    if entry.kind == "track" then
        frame.options:ClearAllPoints()
        frame.options:SetPoint("TOPLEFT", 16, y - 6)
        FillTrackOptions(frame.options, entry)
        frame.options:Show()
        y = y - 6 - TRACK_OPTIONS_HEIGHT
    else
        frame.options:Hide()
    end
    local waiting = #appearanceQueue - 1
    frame.more:ClearAllPoints()
    frame.more:SetPoint("TOPLEFT", 20, y - 4)
    frame.more:SetText(waiting > 0 and (waiting .. " more after this one") or "")
    frame:SetHeight(-y + (waiting > 0 and 62 or 48))
    PlaceBesideSettings(frame)
    frame:Show()
    frame:Raise()
end

function AnswerAppearancePrompt(answer)
    local frame = appearancePrompt
    local entry = frame and frame.entry
    if not entry then return end
    table.remove(appearanceQueue, 1)
    if entry.kind == nil or entry.kind == "appearance" then AppearanceOffered()[entry.recipeID] = true end
    if answer == "track" then
        do
            -- The whole recipe.
            local name = TrackRecipeForAppearance(entry.recipeID, entry.outputID,
                entry.profession, entry.skillLineID, nil, nil, entry.kind, entry.crafts)
            if name and entry.kind == "skill" then
                RemoveGoalBar(entry.recipeID)
                SetStopRule(entry.recipeID, entry.level, nil, true)
                ClearAppearanceRule(entry.recipeID)
                -- Bars the recipe already had are resized too, and brought
                -- back from Inactive: the whole recipe now works toward it.
                for key, item in pairs(trackedItems) do
                    if item.recipeID == entry.recipeID and not item.container and not IsOutputBar(item) then
                        item.skillGoal = entry.level
                        item.countFrom, item.countDone = nil, nil
                        item.inactive = nil
                        local need = GetReagentQuantity(entry.recipeID, item.name)
                        if need and need > 0 then
                            item.goal = (item.start or 0) + need * entry.crafts
                            goalReached[key] = nil
                        end
                    end
                end
                Safe("skill", ResizeSkillGoalBars)()
                UpdateBars()
                Print(("Tracking %s until %s %d (at least %d %s). Click a bar to craft; it stops when you get there."):format(
                    name, entry.profession or "skill", entry.level, entry.crafts, entry.crafts == 1 and "craft" or "crafts"))
            elseif name and entry.kind == "trainer" then
                MarkTrainerBars(entry, name)
            elseif name and entry.kind == "track" then
                ApplyTrackOptions(entry, name)
            elseif name then
                AnnounceAppearanceBars({ name }, entry.kind)
            end
        end
    end
    frame.entry = nil
    frame.answered = true
    frame:Hide()
    if appearanceQueue[1] then ShowAppearancePrompt() end
end

-- Recipes from the trainer ----------------------------------------------------
-- Alt-Shift-click a recipe in a profession trainer's list (or select it and
-- type /bartab trainer) to track its ingredients, even before you've
-- learned it. Until you do, its bars wait in Inactive, marked not learned;
-- they can't craft and vendor buying skips them. Learning the recipe makes
-- them ordinary active bars.

-- The trainer row's recipe ID, read from its tooltip.
function TrainerRecipeID(index)
    local tip = GetScanTooltip()
    if not (tip and tip.SetTrainerService and tip.GetSpell) then return nil end
    tip:SetOwner(_G.WorldFrame or UIParent, "ANCHOR_NONE")
    tip:ClearLines()
    local ok = pcall(tip.SetTrainerService, tip, index)
    local spellID
    if ok then spellID = select(2, tip:GetSpell()) end
    tip:Hide()
    return spellID
end

function TrackTrainerService(index)
    if not (index and GetTrainerServiceInfo) then return end
    local name, status = GetTrainerServiceInfo(index)
    if not name or status == "header" then return end
    local recipeID = TrainerRecipeID(index)
    if not recipeID then
        Print("Couldn't tell which recipe " .. name .. " is.")
        return
    end
    if IsTrackedRecipe(recipeID) then
        Print(name .. " is already tracked.")
        return
    end
    local reagents = GetRecipeReagents(recipeID)
    if not reagents or #reagents == 0 then
        Print("Couldn't read the ingredients for " .. name .. ". Open your profession window as well, then try again.")
        return
    end
    local profession, skillLineID
    local needSkill
    if GetTrainerServiceSkillReq then
        local skill, rank = GetTrainerServiceSkillReq(index)
        if skill and skill ~= "" then
            profession = skill
            if rank and rank > 0 then needSkill = skill .. " " .. rank end
        end
    end
    local lineProfession, lineID = RecipeProfession(recipeID)
    profession = profession or lineProfession
    skillLineID = lineID
    local okInfo, info = pcall(C_TradeSkillUI.GetRecipeInfo, recipeID)
    local learned = status == "used" or (okInfo and type(info) == "table" and info.learned)
    if (appearanceSummary and appearanceSummary:IsShown()) or #appearanceQueue > 0 then
        Print("Finish the BarTab window that's open first.")
        return
    end
    appearanceQueue[1] = { recipeID = recipeID, outputID = GetRecipeOutput(recipeID),
        profession = profession, skillLineID = skillLineID, kind = "trainer",
        recipeName = name, notLearned = not learned or nil, needSkill = needSkill }
    ShowAppearancePrompt()
end

-- The new bars: waiting in Inactive until the recipe is learned.
function MarkTrainerBars(entry, name)
    for _, item in pairs(trackedItems) do
        if item.recipeID == entry.recipeID then
            item.recipeName = entry.recipeName or name
            if entry.notLearned then
                item.notLearned = true
                item.inactive = true
                item.needSkill = entry.needSkill
                item.label = item.recipeName .. " (not learned)"
            end
        end
    end
    UpdateBars()
    if entry.notLearned then
        Print("Tracking " .. (entry.recipeName or name) .. " (one craft), in Inactive until you learn it"
            .. (entry.needSkill and (" (needs " .. entry.needSkill .. ")") or "") .. ".")
    else
        Print("Tracking " .. (entry.recipeName or name) .. " (one craft).")
    end
end

-- A recipe you've learned: its waiting bars become active.
function ActivateLearnedRecipe(recipeID)
    local name
    for _, item in pairs(trackedItems) do
        if item.recipeID == recipeID and item.notLearned then
            item.notLearned, item.inactive, item.needSkill = nil, nil, nil
            item.label = item.recipeName or GetRecipeName(recipeID) or item.label
            name = name or item.label
        end
    end
    if name then
        UpdateBars()
        Print(name .. " learned; its bars are now active.")
    end
end

-- Recipes learned while BarTab wasn't looking (another addon set, an older
-- session): checked whenever a profession loads.
function CheckLearnedRecipes()
    local seen = {}
    for _, item in pairs(trackedItems) do
        if item.notLearned and item.recipeID and not seen[item.recipeID] then
            seen[item.recipeID] = true
            local ok, info = pcall(C_TradeSkillUI.GetRecipeInfo, item.recipeID)
            if ok and type(info) == "table" and info.learned then
                ActivateLearnedRecipe(item.recipeID)
            end
        end
    end
end

-- Hovering a trainer row: say how to track it.
function TrainerHint(index)
    if not (index and GetTrainerServiceInfo) then return nil end
    local name, status = GetTrainerServiceInfo(index)
    if not name or status == "header" then return nil end
    local recipeID = TrainerRecipeID(index)
    if not recipeID then return nil end
    if IsTrackedRecipe(recipeID) then return "BarTab: tracking this recipe" end
    if status == "used" or IsRecipeLearned(recipeID) then
        return "BarTab: Alt-Shift-click to track this recipe"
    end
    return "BarTab: Alt-Shift-click to add this recipe to your Inactive list"
end

if GameTooltip and GameTooltip.SetTrainerService and hooksecurefunc then
    pcall(hooksecurefunc, GameTooltip, "SetTrainerService", function(self, index)
        if settings.itemTooltips == false then return end
        local ok, hint = pcall(TrainerHint, index)
        if ok and hint then
            self:AddLine(hint, 0.4, 0.8, 1)
            self:Show()
        end
    end)
end

-- Alt-Shift-click a trainer row: clicking one selects it.
if hooksecurefunc and SelectTrainerService then
    pcall(hooksecurefunc, "SelectTrainerService", function(index)
        if IsAltKeyDown() and IsShiftKeyDown() and not IsControlKeyDown() then
            Safe("trainer", TrackTrainerService)(index)
        end
    end)
end

-- Recipe items ("Pattern: Red Woolen Bag") -------------------------------------
-- Alt-Shift-clicking one (at a vendor, in your bags)
-- tracks the recipe it teaches the way the trainer does: in Inactive until
-- you learn it. Matched by name to your professions' recipes, which BarTab
-- notes whenever a profession loads.
RECIPE_ITEM_PREFIXES = { "Pattern", "Recipe", "Plans", "Formula", "Schematic", "Manual", "Design", "Technique" }

-- The recipe a recipe item teaches: { recipeID, profession, skillLineID }.
function RecipeFromItemName(itemName)
    if not itemName then return nil end
    local rest
    for _, prefix in ipairs(RECIPE_ITEM_PREFIXES) do
        rest = itemName:match("^" .. prefix .. ":%s*(.+)$")
        if rest then break end
    end
    if not rest then return nil end
    local index = settings.recipeIndex and settings.recipeIndex[CharacterKey()]
    return index and index[string.lower(rest)], rest
end

function IsRecipeLearned(recipeID)
    local ok, info = pcall(C_TradeSkillUI.GetRecipeInfo, recipeID)
    return ok and type(info) == "table" and info.learned and true or false
end

-- Where to learn a recipe: the trainers (any of your characters visited)
-- and vendors (noted at every vendor you open) that teach or sell it.
-- settings.recipeVendors[lower recipe name] = { vendor, zone, item, price, limited }.
function RecordRecipeVendors()
    if not (GetMerchantNumItems and GetMerchantItemInfo) then return end
    local vendor = UnitName and UnitName("npc")
    if not vendor or (issecretvalue and issecretvalue(vendor)) then return end
    local zone = GetZoneText and GetZoneText() or nil
    settings.recipeVendors = settings.recipeVendors or {}
    for index = 1, GetMerchantNumItems() do
        local itemName, _, price, _, numAvailable = GetMerchantItemInfo(index)
        if type(itemName) == "string" then
            for _, prefix in ipairs(RECIPE_ITEM_PREFIXES) do
                local rest = itemName:match("^" .. prefix .. ":%s*(.+)$")
                if rest then
                    settings.recipeVendors[string.lower(rest)] = { vendor = vendor, zone = zone, item = itemName,
                        price = price, limited = (numAvailable and numAvailable ~= -1) or nil }
                    break
                end
            end
        end
    end
end

-- { "Trainer: Brikk Keencraft (Booty Bay), skill 225", "Sold by ... " }, or {}.
function RecipeSources(recipeName)
    local lines = {}
    if not recipeName then return lines end
    local key = string.lower(recipeName)
    local trainers = {}
    for _, data in pairs(settings.training or {}) do
        for _, recipes in pairs(data.recipes or {}) do
            for name, entry in pairs(recipes) do
                if string.lower(name) == key and entry.trainer then
                    local where = entry.trainer .. ((entry.zone and entry.zone ~= "") and (" (" .. entry.zone .. ")") or "")
                    if not trainers[where] then
                        trainers[where] = true
                        lines[#lines + 1] = "Trainer: " .. where
                            .. ((entry.skill or 0) > 0 and (", skill " .. entry.skill) or "")
                    end
                end
            end
        end
    end
    local sold = settings.recipeVendors and settings.recipeVendors[key]
    if sold then
        lines[#lines + 1] = ("Sold by %s%s%s%s"):format(sold.vendor,
            (sold.zone and sold.zone ~= "") and (" (" .. sold.zone .. ")") or "",
            (sold.price and sold.price > 0 and FormatMoney) and (", " .. FormatMoney(sold.price)) or "",
            sold.limited and ", limited stock" or "")
    end
    return lines
end

-- Tooltip line for a recipe item, or nil.
function RecipeItemHint(itemName)
    local recipe = RecipeFromItemName(itemName)
    if not recipe then return nil end
    if IsTrackedRecipe(recipe.recipeID) then return "BarTab: tracking this recipe" end
    if IsRecipeLearned(recipe.recipeID) then return nil end
    return "BarTab: Alt-Shift-click to add this recipe to your Inactive list"
end

-- Alt-Shift-click on a recipe item. Returns true if it was one BarTab knows.
function TrackRecipeItem(itemName)
    local recipe, recipeName = RecipeFromItemName(itemName)
    if not recipe then return false end
    if IsTrackedRecipe(recipe.recipeID) then
        Print(recipeName .. " is already tracked.")
        return true
    end
    local reagents = GetRecipeReagents(recipe.recipeID)
    if not reagents or #reagents == 0 then
        Print("Couldn't read the ingredients for " .. recipeName .. ". Open your " .. (recipe.profession or "profession")
            .. " window as well, then try again.")
        return true
    end
    if (appearanceSummary and appearanceSummary:IsShown()) or #appearanceQueue > 0 then
        Print("Finish the BarTab window that's open first.")
        return true
    end
    appearanceQueue[1] = { recipeID = recipe.recipeID, outputID = GetRecipeOutput(recipe.recipeID),
        profession = recipe.profession, skillLineID = recipe.skillLineID, kind = "trainer",
        recipeName = recipeName, notLearned = not IsRecipeLearned(recipe.recipeID) or nil }
    ShowAppearancePrompt()
    return true
end

-- Make until you have N ---------------------------------------------------------
-- A bar for what a recipe makes ("Handful of Copper Bolts 12/52"). Its clicks
-- craft only what's still missing, and a batch (Create All in the profession
-- window too) stops once you have that many. Made from the profession
-- window's BarTab button ("Make until I have...") or /bartab make <count>.

function IsOutputBar(item)
    if not (item and item.recipeID) or item.container then return false end
    local outputID = GetRecipeOutput(item.recipeID)
    if not outputID then return false end
    if item.itemID and item.itemID == outputID then return true end
    local name = GetItemNameByID(outputID)
    return name ~= nil and string.lower(name) == string.lower(item.name)
end

-- Crafts it takes to reach the bar's target (rounded up: one craft can make
-- several).
function CraftsToTarget(item)
    local _, perCraft = GetRecipeOutput(item.recipeID)
    local missing = (item.goal or 0) - CountItem(item)
    if missing <= 0 then return 0 end
    return math.ceil(missing / math.max(1, perCraft or 1))
end

function MakeUntil(recipeID, goal)
    goal = tonumber(goal)
    if not recipeID then
        Print("Select the recipe in your profession window first.")
        return
    end
    if not goal or goal < 1 then
        Print("Give the number you want, e.g. /bartab make 52.")
        return
    end
    local outputID, perCraft = GetRecipeOutput(recipeID)
    local name = outputID and GetItemNameByID(outputID)
    if not name then
        Print("Couldn't tell what that recipe makes.")
        return
    end
    local profession, skillLineID = LoadedProfession()
    if not profession then profession, skillLineID = RecipeProfession(recipeID) end
    local key = RecipeKey(name, recipeID)
    local item = trackedItems[key]
    if item then
        item.start, item.goal, item.countFrom, item.countDone = 0, goal, nil, nil
        item.inactive = nil
    else
        -- Where the recipe's bars were (changing a one-craft recipe to "until
        -- I have 2" keeps its place in the list); a new recipe goes last.
        local order
        for otherKey, other in pairs(trackedItems) do
            if otherKey ~= key and other.recipeID == recipeID and not other.container and other.order
                and (not order or other.order < order) then
                order = other.order
            end
        end
        item = { name = name, itemID = outputID, start = 0, goal = goal, recipeID = recipeID,
            profession = profession, skillLineID = skillLineID,
            label = GetRecipeName(recipeID) or name, order = order or NextOrder() }
        trackedItems[key] = item
    end
    goalReached[key] = nil
    -- The goal bar replaces the recipe's ingredient bars: one bar, one
    -- purpose (two bars headed with the same recipe name were confusing).
    local replaced = {}
    for otherKey, other in pairs(trackedItems) do
        if otherKey ~= key and other.recipeID == recipeID and not other.container then
            replaced[#replaced + 1] = other.name
            trackedItems[otherKey] = nil
        end
    end
    UpdateBars()
    if #replaced > 0 then
        table.sort(replaced)
        local list = #replaced > 1
            and (table.concat(replaced, ", ", 1, #replaced - 1) .. " and " .. replaced[#replaced])
            or replaced[1]
        Print(("Replaced the %s %s for %s with the goal bar."):format(list,
            #replaced == 1 and "bar" or "bars", GetRecipeName(recipeID) or name))
    end
    local have = CountItem(item)
    local crafts = CraftsToTarget(item)
    Print(("Crafting %s until you have %d (you have %d%s)."):format(name, goal, have,
        crafts > 0 and ("; " .. crafts .. (crafts == 1 and " craft" or " crafts") .. " to go") or ""))
end

function AskMakeGoal(recipeID, current)
    if not (StaticPopupDialogs and StaticPopup_Show) then return end
    local outputID = GetRecipeOutput(recipeID)
    local name = outputID and GetItemNameByID(outputID) or GetRecipeName(recipeID) or "it"
    StaticPopupDialogs.BARTAB_MAKE_GOAL = StaticPopupDialogs.BARTAB_MAKE_GOAL or {
        text = "Craft %s until you have how many?",
        button1 = OKAY or "OK",
        button2 = CANCEL or "Cancel",
        hasEditBox = true,
        maxLetters = 5,
        OnShow = function(self, data)
            local box = self.editBox or self.EditBox
            if box then
                box:SetText(data.current and tostring(data.current) or "")
                box:HighlightText()
                box:SetFocus()
            end
        end,
        OnAccept = function(self, data)
            local box = self.editBox or self.EditBox
            MakeUntil(data.recipeID, box and box:GetText())
        end,
        EditBoxOnEnterPressed = function(box, data)
            local parent = box:GetParent()
            data = data or parent.data
            MakeUntil(data.recipeID, box:GetText())
            parent:Hide()
        end,
        EditBoxOnEscapePressed = function(box) box:GetParent():Hide() end,
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
    }
    StaticPopup_Show("BARTAB_MAKE_GOAL", name, nil, { recipeID = recipeID, current = current })
end

-- Make until you reach a skill level: the recipe's ingredient bars (sized for
-- the fewest crafts it could take, one point a craft), a "stop at skill" rule
-- that ends the batch and clears the bars at that level, and a batch of as
-- many as your materials allow, started right away.
function CraftUntilSkill(recipeID, level)
    level = tonumber(level)
    if not recipeID then
        Print("Select the recipe in your profession window first.")
        return
    end
    local profession, skillLineID = LoadedProfession()
    if not profession then profession, skillLineID = RecipeProfession(recipeID) end
    local skill, _, cap = GetProfessionSkill({ recipeID = recipeID, profession = profession, skillLineID = skillLineID })
    if not level or level < 1 then
        Print("Give the skill level to reach, e.g. 165.")
        return
    end
    if cap and cap > 0 and level > cap then
        Print(("%s can only go to %d for now (train to raise it)."):format(profession or "This profession", cap))
        return
    end
    if skill and skill >= level then
        Print(("Your %s is already %d."):format(profession or "skill", skill))
        return
    end
    local reagents = GetRecipeReagents(recipeID)
    if not reagents or #reagents == 0 then
        Print("Couldn't read this recipe's ingredients.")
        return
    end
    local crafts = math.max(1, level - (skill or 0))
    if (appearanceSummary and appearanceSummary:IsShown()) or #appearanceQueue > 0 then
        Print("Finish the BarTab window that's open first.")
        return
    end
    -- The usual window: the whole recipe, sized for the crafts.
    appearanceQueue[1] = { recipeID = recipeID, outputID = GetRecipeOutput(recipeID),
        profession = profession, skillLineID = skillLineID, kind = "skill",
        level = level, crafts = crafts }
    ShowAppearancePrompt()
end

function AskSkillGoal(recipeID)
    if not (StaticPopupDialogs and StaticPopup_Show) then return end
    local profession = LoadedProfession() or "your profession"
    local skill = GetProfessionSkill({ recipeID = recipeID, profession = profession })
    StaticPopupDialogs.BARTAB_SKILL_GOAL = StaticPopupDialogs.BARTAB_SKILL_GOAL or {
        text = "Craft %s until %s reaches skill level:",
        button1 = OKAY or "OK",
        button2 = CANCEL or "Cancel",
        hasEditBox = true,
        maxLetters = 4,
        OnShow = function(self, data)
            local box = self.editBox or self.EditBox
            if box then
                box:SetText(data.default and tostring(data.default) or "")
                box:HighlightText()
                box:SetFocus()
            end
        end,
        OnAccept = function(self, data)
            local box = self.editBox or self.EditBox
            CraftUntilSkill(data.recipeID, box and box:GetText())
        end,
        EditBoxOnEnterPressed = function(box, data)
            local parent = box:GetParent()
            data = data or parent.data
            CraftUntilSkill(data.recipeID, box:GetText())
            parent:Hide()
        end,
        EditBoxOnEscapePressed = function(box) box:GetParent():Hide() end,
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
    }
    local default = skill and (math.floor(skill / 5) + 1) * 5 or nil
    StaticPopup_Show("BARTAB_SKILL_GOAL", GetRecipeName(recipeID) or "this recipe", profession,
        { recipeID = recipeID, default = default })
end

-- After each bag update: a batch of a recipe whose output bar has reached
-- its target stops.
function CheckMakeTargets()
    local recipeID = (crafting and crafting.id) or lastCraftRecipe
    if not recipeID then return end
    for _, item in pairs(trackedItems) do
        if item.recipeID == recipeID and not item.inactive and IsOutputBar(item)
            and CountItem(item) >= item.goal then
            StopCraftingRecipe(recipeID, item.name, ("you have %d"):format(CountItem(item)))
            return
        end
    end
end

-- Training reminders -----------------------------------------------------------
-- Two nudges to visit a trainer (settings.trainingReminders, on by default):
--  * a profession reaching its current limit (75, 150, 225), once per limit;
--  * recipes you saw at a trainer that you couldn't learn yet, once your
--    skill (and level) is high enough. Each trainer visit notes what it
--    teaches; learned ones drop off. Kept per character in settings.training.
PROFESSION_NAMES = {
    alchemy = true, blacksmithing = true, enchanting = true, engineering = true,
    herbalism = true, leatherworking = true, mining = true, skinning = true,
    tailoring = true, jewelcrafting = true, inscription = true,
    cooking = true, ["first aid"] = true, fishing = true,
}
PROFESSION_TOP = 300 -- the highest limit; nothing to train past it
NEXT_RANKS = { [75] = { "Journeyman", 10 }, [150] = { "Expert", 20 }, [225] = { "Artisan", 35 } }

function TrainingData()
    settings.training = settings.training or {}
    local key = CharacterKey()
    settings.training[key] = settings.training[key] or {}
    local data = settings.training[key]
    data.capped = data.capped or {}
    data.recipes = data.recipes or {}
    return data
end

-- { { name=, rank=, rankMax= }, ... } for every profession you have.
function AllProfessionSkills()
    local list = {}
    if GetProfessions and GetProfessionInfo then
        local indexes = { GetProfessions() }
        for i = 1, 6 do
            if indexes[i] then
                local ok, name, _, rank, rankMax = pcall(GetProfessionInfo, indexes[i])
                if ok and name then
                    list[#list + 1] = { name = name, rank = tonumber(rank) or 0, rankMax = tonumber(rankMax) or 0 }
                end
            end
        end
        if #list > 0 then return list end
    end
    if GetNumSkillLines and GetSkillLineInfo then
        for index = 1, GetNumSkillLines() do
            local name, header, _, rank, _, _, rankMax = GetSkillLineInfo(index)
            if name and not header and PROFESSION_NAMES[string.lower(name)] then
                list[#list + 1] = { name = name, rank = tonumber(rank) or 0, rankMax = tonumber(rankMax) or 0 }
            end
        end
    end
    return list
end

function PlayerLevel()
    return (UnitLevel and UnitLevel("player")) or 0
end

-- "A, B and C", or "A, B, C and 4 more" for long lists.
function JoinNames(names, most)
    most = most or 4
    if #names <= 1 then return names[1] or "" end
    if #names > most then
        return table.concat(names, ", ", 1, most - 1) .. (" and %d more"):format(#names - most + 1)
    end
    return table.concat(names, ", ", 1, #names - 1) .. " and " .. names[#names]
end

function CheckSkillCaps()
    local data = TrainingData()
    for _, skill in ipairs(AllProfessionSkills()) do
        local lower = string.lower(skill.name)
        if skill.rankMax > 0 and skill.rankMax < PROFESSION_TOP and skill.rank >= skill.rankMax then
            if data.capped[lower] ~= skill.rankMax then
                data.capped[lower] = skill.rankMax
                local nextRank = NEXT_RANKS[skill.rankMax]
                local text = ("%s is at its limit (%d/%d): learn %s to keep gaining skill."):format(
                    skill.name, skill.rank, skill.rankMax,
                    nextRank and (nextRank[1] .. " " .. skill.name) or "the next rank")
                if nextRank and PlayerLevel() > 0 and PlayerLevel() < nextRank[2] then
                    text = text .. (" (Needs level %d.)"):format(nextRank[2])
                end
                PlayGoalAlert(text)
            end
        elseif data.capped[lower] and skill.rankMax > data.capped[lower] then
            data.capped[lower] = nil -- trained: remind again at the next limit
        end
    end
end

-- Recipes noted at a trainer that you've now reached, grouped by trainer.
function CheckTrainerRecipes()
    local data = TrainingData()
    local level = PlayerLevel()
    local ranks = {}
    for _, skill in ipairs(AllProfessionSkills()) do ranks[string.lower(skill.name)] = skill.rank end
    local byTrainer, order = {}, {}
    for profession, recipes in pairs(data.recipes) do
        local rank = ranks[profession]
        if rank then
            for name, recipe in pairs(recipes) do
                if not recipe.told and rank >= (recipe.skill or 0) and level >= (recipe.level or 0) then
                    recipe.told = true
                    local where = recipe.trainer or "your trainer"
                    if recipe.zone and recipe.zone ~= "" then where = where .. " (" .. recipe.zone .. ")" end
                    if not byTrainer[where] then
                        byTrainer[where] = { names = {}, profession = recipe.professionName or profession }
                        order[#order + 1] = where
                    end
                    table.insert(byTrainer[where].names, name)
                end
            end
        end
    end
    table.sort(order)
    for _, where in ipairs(order) do
        local group = byTrainer[where]
        table.sort(group.names)
        PlayGoalAlert(("%d new %s %s to learn at %s: %s."):format(#group.names, group.profession,
            #group.names == 1 and "recipe" or "recipes", where, JoinNames(group.names)))
    end
end

function CheckTraining()
    if settings.trainingReminders == false then return end
    CheckSkillCaps()
    CheckTrainerRecipes()
end

-- At a profession trainer: note what it teaches and what each needs. Every
-- type filter is turned on for the read (recipes you can't learn yet are
-- hidden by default), then put back as it was.
function ScanTrainer()
    if not (GetNumTrainerServices and GetTrainerServiceInfo and GetTrainerServiceSkillReq) then return end
    if IsTradeskillTrainer and not IsTradeskillTrainer() then return end
    local saved
    if GetTrainerServiceTypeFilter and SetTrainerServiceTypeFilter then
        saved = {}
        for _, kind in ipairs({ "available", "unavailable", "used" }) do
            -- On/off is true/false on this client (1/0 on older ones).
            local value = GetTrainerServiceTypeFilter(kind)
            saved[kind] = (value == true or value == 1) and 1 or 0
            if saved[kind] == 0 then pcall(SetTrainerServiceTypeFilter, kind, true) end
        end
    end
    local data = TrainingData()
    local trainer = UnitName and UnitName("npc")
    local zone = GetZoneText and GetZoneText()
    local ok, err = pcall(function()
        for index = 1, GetNumTrainerServices() do
            local name, status = GetTrainerServiceInfo(index)
            if name and status ~= "header" then
                local skillName, skillRank = GetTrainerServiceSkillReq(index)
                if skillName and skillName ~= "" then
                    local profession = string.lower(skillName)
                    data.recipes[profession] = data.recipes[profession] or {}
                    local recipes = data.recipes[profession]
                    if status == "used" then
                        recipes[name] = nil
                    else
                        local level = GetTrainerServiceLevelReq and GetTrainerServiceLevelReq(index)
                        local old = recipes[name]
                        recipes[name] = {
                            skill = tonumber(skillRank) or 0, level = tonumber(level) or 0,
                            trainer = trainer, zone = zone, professionName = skillName,
                            -- What you can learn now is in front of you already.
                            told = status == "available" or (old and old.told) or nil,
                        }
                    end
                end
            end
        end
    end)
    if saved then
        for kind, value in pairs(saved) do
            if value == 0 then pcall(SetTrainerServiceTypeFilter, kind, false) end
        end
    end
    if not ok then error(err) end
end

trainingWatcher = CreateFrame("Frame")
trainingWatcher.barTabOwn = true
for _, trainingEvent in ipairs({ "TRAINER_SHOW", "PLAYER_LEVEL_UP" }) do
    pcall(trainingWatcher.RegisterEvent, trainingWatcher, trainingEvent)
end
trainingWatcher:SetScript("OnEvent", function(_, event)
    if event == "TRAINER_SHOW" then
        -- A moment for the trainer's list to fill.
        C_Timer.After(0.2, function() Safe("training", ScanTrainer)() end)
    else
        C_Timer.After(1, function() Safe("training", CheckTraining)() end)
    end
end)

-- Favorite recipes ------------------------------------------------------------
-- /bartab favorites (or the settings button) tracks the loaded profession's
-- starred recipes that have no bars yet, through the same windows as
-- appearances. With settings.autoFavorites, starring a recipe offers it.

function FavoriteEntry(recipeID, profession, skillLineID)
    return { recipeID = recipeID, outputID = GetRecipeOutput(recipeID),
        profession = profession, skillLineID = skillLineID, kind = "favorite" }
end

function ImportFavoriteRecipes()
    local profession, professionID = LoadedProfession()
    if not profession or not (C_TradeSkillUI and C_TradeSkillUI.GetAllRecipeIDs) then
        Print("Open a profession first; BarTab imports the favorites of the profession that's open.")
        return
    end
    if (appearanceSummary and appearanceSummary:IsShown()) or #appearanceQueue > 0 then
        Print("Finish the BarTab window that's open first.")
        return
    end
    local ok, ids = pcall(C_TradeSkillUI.GetAllRecipeIDs)
    if not ok or type(ids) ~= "table" then return end
    local list, already = {}, 0
    for _, recipeID in ipairs(ids) do
        local okRecipe, info = pcall(C_TradeSkillUI.GetRecipeInfo, recipeID)
        if okRecipe and type(info) == "table" and info.favorite and info.learned ~= false then
            if IsTrackedRecipe(recipeID) then
                already = already + 1
            else
                local reagents = GetRecipeReagents(recipeID)
                if reagents and #reagents > 0 then
                    list[#list + 1] = FavoriteEntry(recipeID, profession, professionID)
                end
            end
        end
    end
    if #list == 0 then
        Print(already > 0 and ("All your favorite " .. profession .. " recipes are already tracked.")
            or ("You have no favorite " .. profession .. " recipes. Click the star beside a recipe in the profession window to make it one."))
    elseif #list == 1 then
        appearanceQueue[1] = list[1]
        ShowAppearancePrompt()
    else
        ShowAppearanceSummary(list, profession, "favorite")
    end
end

function OnRecipeFavorited(recipeID, favorite)
    if not (favorite and settings.autoFavorites and recipeID) then return end
    if IsTrackedRecipe(recipeID) or IsAppearanceQueued(recipeID) then return end
    if appearanceSummary and appearanceSummary:IsShown() then return end
    local profession, skillLineID = LoadedProfession()
    if not profession then profession, skillLineID = RecipeProfession(recipeID) end
    appearanceQueue[#appearanceQueue + 1] = FavoriteEntry(recipeID, profession, skillLineID)
    ShowAppearancePrompt()
end

if C_TradeSkillUI and C_TradeSkillUI.SetRecipeFavorite and hooksecurefunc then
    pcall(hooksecurefunc, C_TradeSkillUI, "SetRecipeFavorite", function(recipeID, favorite)
        Safe("favorites", OnRecipeFavorited)(recipeID, favorite)
    end)
end

-- Appearance bars whose appearance you've since collected some other way
-- (looted or bought the item, an alt equipped one, or by crafting it) are
-- done: they follow their After crafting rule (untrack, unless you changed
-- it). Unless you've given the recipe a goal or a stop rule since.
function CheckCollectedAppearances()
    if not trackedItems then return end
    local done = {}
    for _, item in pairs(trackedItems) do
        if item.forAppearance and item.recipeID and not done[item.recipeID]
            and AppearanceStatus(item.forAppearance) == "collected" then
            done[item.recipeID] = true
        end
    end
    for recipeID in pairs(done) do
        -- A goal or stop rule you gave it ("stop tracking at 265", "make
        -- until I reach...") keeps it: it's no longer just for the look.
        local kept = false
        for _, item in pairs(trackedItems) do
            if item.recipeID == recipeID and not item.container
                and (item.untilSkill or item.untilColor or item.skillGoal or IsOutputBar(item)) then
                kept = true
            end
        end
        if kept then
            for _, item in pairs(trackedItems) do
                if item.recipeID == recipeID and not item.container then item.forAppearance = nil end
            end
            CraftLog("appearance collected for " .. tostring(recipeID) .. "; kept for its goal or stop rule")
        else
            AfterCraftDone(recipeID, "appearance collected")
        end
    end
end

collectionWatcher = CreateFrame("Frame")
collectionWatcher.barTabOwn = true
pcall(collectionWatcher.RegisterEvent, collectionWatcher, "TRANSMOG_COLLECTION_UPDATED")
pcall(collectionWatcher.RegisterEvent, collectionWatcher, "PLAYER_ENTERING_WORLD")
collectionCheckPending = false
collectionWatcher:SetScript("OnEvent", function()
    if collectionCheckPending then return end
    collectionCheckPending = true
    C_Timer.After(2, function()
        collectionCheckPending = false
        Safe("appearances", CheckCollectedAppearances)()
    end)
end)

-- After crafting gear for an appearance: crafting alone doesn't collect it.
function RemindToEquip(recipeID)
    if not settings.appearanceRecipes then return end
    for _, item in pairs(trackedItems) do
        if item.recipeID == recipeID and item.forAppearance then
            if AppearanceStatus(item.forAppearance) == "uncollected" then
                local name = GetItemNameByID(item.forAppearance) or DisplayName(item)
                Print("Equip or disenchant " .. name .. " to collect its appearance (crafting it doesn't add it to your collection).")
            end
            return
        end
    end
end

-- Vendor materials -------------------------------------------------------------
-- At a vendor, offers to buy (or just buys) what your Crafting bars are short
-- of, when the vendor sells it for gold. settings.vendorBuy: "ask" (default),
-- "auto" or "off".
VENDOR_MODES = {
    { key = "ask", name = "Ask before buying missing materials" },
    { key = "auto", name = "Buy missing materials automatically" },
    { key = "off", name = "Off (buy by hand)" },
}

-- Right-click checkbox: whether vendor buying covers this bar (for a recipe
-- bar, the whole recipe). On unless turned off: item.noVendor.
function VendorMenuEntry(item)
    local function bars()
        local list = {}
        for _, other in pairs(trackedItems) do
            if other == item or (item.recipeID and other.recipeID == item.recipeID
                and not other.container) then
                list[#list + 1] = other
            end
        end
        return list
    end
    return {
        "Buy materials at vendors",
        function()
            local off = not item.noVendor or nil
            for _, other in ipairs(bars()) do other.noVendor = off end
            Print(DisplayName(item) .. (off and ": materials won't be bought at vendors."
                or ": materials can be bought at vendors."))
        end,
        selected = not item.noVendor,
        isSelected = function() return not item.noVendor end,
        check = true,
    }
end

-- Material name (lower case) -> how many your active Crafting bars are short.
-- Includes ingredients of tracked recipes that have no bar of their own
-- (Fine Thread for Hillman's Cloak when only Heavy Leather has a bar): the
-- recipe's bars say how many crafts are planned.
-- forAuction: the auction house list, which also covers the Items section
-- and recipes left out of vendor buying.
-- sold: what this vendor sells ({ ids = {[id]=true}, names = {[lower]=true} }).
-- With settings.vendorWhenReady, a recipe's vendor materials are only bought
-- for the crafts its tracked bars (the ones this vendor doesn't sell) already
-- cover: 8 of 10 Heavy Leather at 5 a craft -> thread for 1 craft. Ingredients
-- without a bar don't count.
function GetShortages(forAuction, sold)
    local short, names, ids = {}, {}, {}   -- ids: item ID -> material key
    local barMaterials = {}   -- recipeID -> { material = true } with a bar
    local plannedCrafts = {}  -- recipeID -> crafts the bars are sized for

    local function IsSold(name, itemID)
        return (itemID and sold.ids[itemID]) or sold.names[string.lower(name)]
    end

    -- recipeID -> crafts your other ingredients cover (only with the setting).
    local readyCrafts = {}
    if not forAuction and settings.vendorWhenReady and sold then
        local bars = {}   -- recipeID -> { material = bar }
        for _, item in pairs(trackedItems) do
            if item.recipeID and not item.container and not item.inactive then
                bars[item.recipeID] = bars[item.recipeID] or {}
                bars[item.recipeID][string.lower(item.name)] = item
            end
        end
        -- Only the recipe's tracked bars count: an ingredient with no bar
        -- (an Iron Buckle you'll get later) doesn't hold the purchase up.
        for recipeID, recipeBars in pairs(bars) do
            local crafts
            for _, bar in pairs(recipeBars) do
                if IsOutputBar(bar) then
                    -- "Make until I have...": the crafts your materials (and
                    -- those you'd make first) would cover with the vendor
                    -- items bought.
                    local okCounts, counts = pcall(OutputCraftCounts, bar)
                    local covered = okCounts and counts and counts.vendor or 0
                    if not crafts or covered < crafts then crafts = covered end
                elseif not IsSold(bar.name, ItemIDFor(bar)) then
                    local perCraft = GetReagentQuantity(recipeID, bar.name)
                    if perCraft and perCraft > 0 then
                        -- What you have, plus what you could make of it
                        -- first (Heavy Leather into Thick Leather): chain
                        -- crafting will.
                        local have = GetBarCount(bar)
                        local okMake, makeable = pcall(MakeableCount, bar, have)
                        if okMake and makeable then have = have + makeable end
                        local covered = math.floor(have / perCraft)
                        if not crafts or covered < crafts then crafts = covered end
                    end
                end
            end
            readyCrafts[recipeID] = crafts -- nil: every tracked bar is sold here
        end
    end

    for _, item in pairs(trackedItems) do
        local section = GetSection(item)
        -- Inactive bars only on the auction house list, and only with
        -- settings.auctionInactive (shelved or not-yet-learned recipes).
        if not item.container and not item.altNeed and not item.virtual and (not item.inactive or (forAuction and settings.auctionInactive))
            and (forAuction or not (item.noVendor or item.notLearned))
            and (section == CRAFT_SECTION or (forAuction and section == ITEM_SECTION)) then
            local key = string.lower(item.name)
            local id = ItemIDFor(item)
            if id then ids[id] = key end
            local target = item.goal
            local ready = item.recipeID and readyCrafts[item.recipeID]
            if ready then
                -- Only enough for the crafts the other ingredients cover.
                local perCraft = GetReagentQuantity(item.recipeID, item.name)
                if perCraft and perCraft > 0 then
                    target = math.min(target, ready * perCraft)
                end
            end
            local missing = target - GetBarCount(item)
            if missing > 0 then
                short[key] = (short[key] or 0) + missing
                names[key] = item.name
            end
            if item.recipeID and IsOutputBar(item) then
                -- "Make until I have...": its ingredients have no bars; the
                -- crafts still to go size them (thread for 2 Turtle Scale
                -- Breastplates).
                barMaterials[item.recipeID] = barMaterials[item.recipeID] or {}
                local okTarget, crafts = pcall(CraftsToTarget, item)
                crafts = okTarget and crafts or 0
                if crafts > (plannedCrafts[item.recipeID] or 0) then plannedCrafts[item.recipeID] = crafts end
            elseif item.recipeID then
                barMaterials[item.recipeID] = barMaterials[item.recipeID] or {}
                barMaterials[item.recipeID][key] = true
                local perCraft = GetReagentQuantity(item.recipeID, item.name)
                if perCraft and perCraft > 0 then
                    local crafts = math.ceil(item.goal / perCraft)
                    if crafts > (plannedCrafts[item.recipeID] or 0) then
                        plannedCrafts[item.recipeID] = crafts
                    end
                end
            end
        end
    end

    -- Ingredients without a bar: crafts x amount per craft, less what you
    -- have (and less what other recipes already claimed above).
    local claimed = {}
    for recipeID, crafts in pairs(plannedCrafts) do
        if readyCrafts[recipeID] then crafts = math.min(crafts, readyCrafts[recipeID]) end
        for _, reagent in ipairs(GetRecipeReagents(recipeID) or {}) do
            local key = string.lower(reagent.name)
            if not barMaterials[recipeID][key] then
                claimed[key] = (claimed[key] or 0) + crafts * reagent.need
                names[key] = names[key] or reagent.name
                if reagent.itemID then ids[reagent.itemID] = key end
            end
        end
    end
    for key, needed in pairs(claimed) do
        local missing = needed - GetItemCount(names[key])
        if missing > 0 then short[key] = (short[key] or 0) + missing end
    end
    return short, names, ids
end

-- One merchant slot: name, price per purchase, items per purchase, stock
-- (-1 = unlimited), and whether it costs only gold.
function GetMerchantSlot(index)
    if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
        local ok, info = pcall(C_MerchantFrame.GetItemInfo, index)
        if ok and type(info) == "table" then
            return info.name, info.price, info.stackCount, info.numAvailable,
                info.isPurchasable ~= false and not info.hasExtendedCost
        end
    end
    if GetMerchantItemInfo then
        local name, _, price, quantity, numAvailable, isPurchasable, _, extendedCost =
            GetMerchantItemInfo(index)
        return name, price, quantity, numAvailable, isPurchasable ~= false and not extendedCost
    end
end

-- The item ID of a vendor's slot, if the game says.
function GetMerchantSlotID(index)
    local merchantID = GetMerchantItemID and GetMerchantItemID(index)
    if not merchantID and GetMerchantItemLink then
        local link = GetMerchantItemLink(index)
        merchantID = link and tonumber(link:match("item:(%d+)"))
    end
    return merchantID
end

function FindVendorPurchases()
    if not GetMerchantNumItems then return {} end
    -- What this vendor sells, so "only when ready" knows which bars to wait on.
    local sold = { ids = {}, names = {} }
    for index = 1, GetMerchantNumItems() do
        local slotName = GetMerchantSlot(index)
        local slotID = GetMerchantSlotID(index)
        if slotID then sold.ids[slotID] = true end
        if slotName then sold.names[string.lower(slotName)] = true end
    end
    local short, names, ids = GetShortages(false, sold)
    local list = {}
    for index = 1, GetMerchantNumItems() do
        local name, price, perPurchase, available, goldOnly = GetMerchantSlot(index)
        -- Match by item ID when the vendor says which item it is.
        local merchantID = GetMerchantSlotID(index)
        local key = (merchantID and ids[merchantID]) or (name and string.lower(name))
        if key and short[key] and goldOnly and price and price > 0 then
            perPurchase = math.max(1, tonumber(perPurchase) or 1)
            local purchases = math.ceil(short[key] / perPurchase)
            if available and available >= 0 then purchases = math.min(purchases, available) end
            if purchases > 0 then
                list[#list + 1] = {
                    index = index, name = names[key], perPurchase = perPurchase,
                    purchases = purchases, count = purchases * perPurchase,
                    cost = purchases * price,
                }
                short[key] = nil -- in case the vendor lists it twice
            end
        end
    end
    return list
end

function FormatMoney(copper)
    if GetCoinTextureString then return GetCoinTextureString(copper) end
    if GetMoneyString then return GetMoneyString(copper) end
    return (copper / 10000) .. "g"
end

DEFAULT_VENDOR_LIMIT = 10000 -- 1 gold, in copper

function GetVendorLimit()
    return tonumber(settings.vendorLimit) or DEFAULT_VENDOR_LIMIT
end

-- "2g 50s", "75s", "1.5g", "30c" or a bare number of gold -> copper.
function ParseMoney(text)
    text = string.lower(Trim(text or ""))
    if text == "" then return nil end
    if text:match("^%d+%.?%d*$") then return math.floor(tonumber(text) * 10000 + 0.5) end
    local total, matched = 0, false
    for amount, unit in text:gmatch("(%d+%.?%d*)%s*([gsc])") do
        local value = tonumber(amount)
        total = total + value * (unit == "g" and 10000 or unit == "s" and 100 or 1)
        matched = true
    end
    if matched then return math.floor(total + 0.5) end
    return nil
end

-- copper -> "2g 50s" (plain text, for the settings box).
function MoneyText(copper)
    local gold = math.floor(copper / 10000)
    local silver = math.floor((copper % 10000) / 100)
    local rest = copper % 100
    local parts = {}
    if gold > 0 then parts[#parts + 1] = gold .. "g" end
    if silver > 0 then parts[#parts + 1] = silver .. "s" end
    if rest > 0 or #parts == 0 then parts[#parts + 1] = rest .. "c" end
    return table.concat(parts, " ")
end

-- Trims the shopping list to fit the per-visit limit, in list order.
-- Returns the list that fits and what was left out.
function ApplyVendorLimit(list)
    local budget = GetVendorLimit()
    local kept, skipped = {}, {}
    for _, entry in ipairs(list) do
        local pricePer = entry.cost / entry.purchases
        local affordable = math.min(entry.purchases, math.floor(budget / pricePer))
        if affordable > 0 then
            kept[#kept + 1] = {
                index = entry.index, name = entry.name, perPurchase = entry.perPurchase,
                purchases = affordable, count = affordable * entry.perPurchase,
                cost = affordable * pricePer,
            }
            budget = budget - affordable * pricePer
        end
        if affordable < entry.purchases then
            skipped[#skipped + 1] = (entry.purchases - affordable) * entry.perPurchase .. " " .. entry.name
        end
    end
    return kept, skipped
end

function SkippedNote(skipped)
    if #skipped == 0 then return nil end
    return "Left out over your " .. MoneyText(GetVendorLimit()) .. " limit: "
        .. table.concat(skipped, ", ") .. " (change the limit in /bartab config)."
end

function DescribePurchases(list)
    local parts, total = {}, 0
    for _, entry in ipairs(list) do
        parts[#parts + 1] = entry.count .. " " .. entry.name
        total = total + entry.cost
    end
    return table.concat(parts, ", "), total
end

function BuyPurchases(list)
    local _, total = DescribePurchases(list)
    if GetMoney and GetMoney() < total then
        Print("Not enough money for the missing materials (" .. FormatMoney(total) .. ").")
        return
    end
    for _, entry in ipairs(list) do
        if entry.perPurchase == 1 then
            -- Single items: buy in chunks of at most one stack per call.
            local left = entry.count
            local maxStack = (GetMerchantItemMaxStack and GetMerchantItemMaxStack(entry.index)) or 20
            maxStack = math.max(1, maxStack)
            while left > 0 do
                local amount = math.min(left, maxStack)
                BuyMerchantItem(entry.index, amount)
                left = left - amount
            end
        else
            -- Sold in bundles: one bundle per call.
            for _ = 1, entry.purchases do
                BuyMerchantItem(entry.index)
            end
        end
    end
    local text = DescribePurchases(list)
    -- Bought: if crafting uses it up again before you leave, offer it again.
    if vendorVisit then
        C_Timer.After(2, function()
            if vendorVisit then for _, entry in ipairs(list) do vendorVisit.offered[entry.name] = nil end end
        end)
    end
    Safe("session", SessionNoteSpent)("vendor", total)
    Print("Bought " .. text .. " for " .. FormatMoney(total) .. ".")
end

-- vendorVisit: this visit's offers. declined[name]: said No to (not
-- offered again this visit); offered[name]: in the prompt now or bought.
-- recheck: called again as your bags change while the window is open
-- (crafting at the vendor uses up the vials): only offers what's new.
function OnMerchantShow(recheck)
    local mode = settings.vendorBuy or "ask"
    if mode == "off" then return end
    if not recheck then vendorVisit = { declined = {}, offered = {} } end
    local visit = vendorVisit or { declined = {}, offered = {} }
    vendorVisit = visit
    if recheck and StaticPopup_Visible and StaticPopup_Visible("BARTAB_VENDOR_BUY") then return end
    local wanted = FindVendorPurchases()
    if recheck then
        -- While you craft at the vendor: only once you're out of it, not
        -- every time a craft dips below what your bars plan.
        local out = {}
        for _, entry in ipairs(wanted) do
            local itemID = entry.itemID or (entry.index and GetMerchantSlotID(entry.index))
            local have = itemID and CountOwned(itemID) or GetItemCount(entry.name)
            if (have or 0) == 0 then out[#out + 1] = entry end
        end
        wanted = out
        local fresh = false
        for _, entry in ipairs(wanted) do
            if not visit.declined[entry.name] and not visit.offered[entry.name] then fresh = true end
        end
        if not fresh then return end
        local keep = {}
        for _, entry in ipairs(wanted) do
            if not visit.declined[entry.name] then keep[#keep + 1] = entry end
        end
        wanted = keep
    end
    if #wanted == 0 then return end
    for _, entry in ipairs(wanted) do visit.offered[entry.name] = true end
    local list, skipped = ApplyVendorLimit(wanted)
    local note = SkippedNote(skipped)
    if #list == 0 then
        Print("This vendor sells materials your bars need, but even one is over your "
            .. MoneyText(GetVendorLimit()) .. " limit (change it in /bartab config).")
        return
    end
    if mode == "auto" or not (StaticPopupDialogs and StaticPopup_Show) then
        BuyPurchases(list)
        if note then Print(note) end
        return
    end
    StaticPopupDialogs.BARTAB_VENDOR_BUY = StaticPopupDialogs.BARTAB_VENDOR_BUY or {
        text = "BarTab: this vendor sells materials your bars need.\n\n%s\n\nBuy them for %s?",
        button1 = "Buy",
        button2 = NO or "No",
        OnAccept = function(_, data) BuyPurchases(data) end,
        -- No: not offered again this visit.
        OnCancel = function(_, data, reason)
            if reason == "clicked" and vendorVisit then
                for _, entry in ipairs(data or {}) do vendorVisit.declined[entry.name] = true end
            end
        end,
        timeout = 0,
        whileDead = false,
        hideOnEscape = true,
    }
    local text, total = DescribePurchases(list)
    if note then
        text = text .. "\n|cffff8040" .. note .. "|r"
    end
    StaticPopup_Show("BARTAB_VENDOR_BUY", text, FormatMoney(total), list)
end

vendorWatcher = CreateFrame("Frame")
pcall(vendorWatcher.RegisterEvent, vendorWatcher, "MERCHANT_SHOW")
pcall(vendorWatcher.RegisterEvent, vendorWatcher, "MERCHANT_CLOSED")
pcall(vendorWatcher.RegisterEvent, vendorWatcher, "MERCHANT_UPDATE")
pcall(vendorWatcher.RegisterEvent, vendorWatcher, "BAG_UPDATE_DELAYED")
vendorWatcher:SetScript("OnEvent", function(_, event)
    if event == "MERCHANT_SHOW" or event == "MERCHANT_UPDATE" then pcall(RecordRecipeVendors) end
    if event == "MERCHANT_UPDATE" then
        -- Item details that arrived late (the list fills in as they load).
        pcall(RecordVendorPrices)
        return
    end
    if event == "BAG_UPDATE_DELAYED" then
        -- Still at the vendor and your bags changed (a craft used the last
        -- vial): offer what's newly short, a moment later.
        if not vendorVisit or vendorRecheckPending then return end
        vendorRecheckPending = true
        C_Timer.After(1, function()
            vendorRecheckPending = nil
            if vendorVisit and MerchantFrame and MerchantFrame.IsShown and MerchantFrame:IsShown() then
                Safe("vendor", OnMerchantShow)(true)
            end
        end)
        return
    end
    if event == "MERCHANT_CLOSED" then
        vendorVisit = nil
        merchantOpen = false
        sellJob = nil
        if StaticPopup_Hide then StaticPopup_Hide("BARTAB_VENDOR_BUY") end
        if itemPrompt and itemPrompt.spec and itemPrompt.spec.kind == "sell" then HideItemPrompt() end
        return
    end
    merchantOpen = true
    toolAskedThisVisit = {}
    -- The vendor's list can take a moment to fill in.
    C_Timer.After(0.3, function()
        if MerchantFrame and MerchantFrame.IsShown and not MerchantFrame:IsShown() then return end
        pcall(RecordVendorPrices)
        pcall(OnMerchantShow)
    end)
    C_Timer.After(0.8, function()
        if merchantOpen then Safe("vendor sell", OfferVendorSales)() end
    end)
    C_Timer.After(1.2, function()
        if merchantOpen then Safe("vendor tools", OfferProfessionTools)() end
    end)
end)

-- Profession tools ------------------------------------------------------------
-- A vendor selling a tool one of your professions needs (a Blacksmith Hammer,
-- a Mining Pick, a fishing pole...) that you don't have in your bags, bank
-- or hands: offer to buy it. "Don't ask again" is per character, per tool
-- (settings.toolDeclined[character][itemID]); "Not now" until next time.
PROFESSION_TOOLS = {
    { profession = "Blacksmithing", name = "Blacksmith Hammer", id = 5956 },
    { profession = "Mining", name = "Mining Pick", id = 2901 },
    { profession = "Skinning", name = "Skinning Knife", id = 7005 },
    { profession = "Engineering", name = "Arclight Spanner", id = 6219 },
    { profession = "Fishing", name = "Fishing Pole", fishingPole = true },
}

-- Multi-tools: each counts as these tools (by name, so any version counts).
MULTI_TOOLS = {
    ["Gnomish Army Knife"] = { "Blacksmith Hammer", "Mining Pick", "Skinning Knife", "Arclight Spanner" },
}

-- What the game says about a tool your recipes need, whatever their
-- profession (Handful of Copper Bolts, Engineering, needs a Blacksmith
-- Hammer): true (you have it, or something that counts), false (a recipe of
-- yours needs it and you don't), nil (no recipe of yours asks). Your known
-- recipes and the ones on your bars.
function ToolRequirementMet(tool)
    local recipes = {}
    for _, entry in pairs((settings.producers and settings.producers[CharacterKey()]) or {}) do
        if entry.recipeID then recipes[entry.recipeID] = true end
    end
    for _, item in pairs(trackedItems) do
        if item.recipeID and not item.container then recipes[item.recipeID] = true end
    end
    -- (Second result: a recipe that needs it, to name in the offer; one on
    -- your bars first.)
    local answer, needing
    for recipeID in pairs(recipes) do
        for _, requirement in ipairs(RecipeRequirements(recipeID)) do
            if requirement.name == tool.name then
                if requirement.met then return true end
                answer = false
                if not needing or IsTrackedRecipe(recipeID) then needing = recipeID end
            end
        end
    end
    return answer, needing
end

-- Whether something you own counts as the tool: a multi-tool in your bags,
-- bank or hands.
function HasMultiToolFor(tool)
    local ids = {}
    for id in pairs(ScanBags().byID) do ids[id] = true end
    local snapshot = settings.inventory and settings.inventory[CharacterKey()]
    for id in pairs((snapshot and snapshot.bank) or {}) do ids[id] = true end
    for slot = 1, 19 do
        local id = GetInventoryItemID and GetInventoryItemID("player", slot)
        if id then ids[id] = true end
    end
    for id in pairs(ids) do
        local covers = MULTI_TOOLS[GetItemNameByID(id) or ""]
        for _, name in ipairs(covers or {}) do
            if name == tool.name then return true end
        end
    end
    return false
end

function MyProfessionNames()
    local names = {}
    if not (GetProfessions and GetProfessionInfo) then return names end
    local indexes = { GetProfessions() }
    for i = 1, 6 do
        if indexes[i] then
            local ok, name = pcall(GetProfessionInfo, indexes[i])
            if ok and name then names[name] = true end
        end
    end
    return names
end

-- Fishing poles: weapons of the fishing pole kind (class 2, subclass 20).
function IsFishingPole(itemID)
    if not itemID then return false end
    local info = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    if not info then return false end
    local ok, _, _, _, _, _, classID, subclassID = pcall(info, itemID)
    return ok and classID == 2 and subclassID == 20
end

function HasTool(tool)
    if tool.fishingPole then
        local equipped = GetInventoryItemID and GetInventoryItemID("player", 16)
        if IsFishingPole(equipped) then return true end
        for id in pairs(ScanBags().byID) do
            if IsFishingPole(id) then return true end
        end
        local snapshot = settings.inventory and settings.inventory[CharacterKey()]
        for id in pairs((snapshot and snapshot.bank) or {}) do
            if IsFishingPole(id) then return true end
        end
        return false
    end
    if CountOwned(tool.id) > 0 then return true end
    if IsEquippedItem and IsEquippedItem(tool.id) then return true end
    if HasMultiToolFor(tool) then return true end
    -- The game counts substitutes for what recipes need.
    if ToolRequirementMet(tool) then return true end
    return false
end

toolAskedThisVisit = {}
function OfferProfessionTools()
    if settings.offerTools == false then return end
    if not (merchantOpen and GetMerchantNumItems and StaticPopupDialogs and StaticPopup_Show) then return end
    if InCombatLockdown and InCombatLockdown() then return end
    local mine = MyProfessionNames()
    settings.toolDeclined = settings.toolDeclined or {}
    local declined = settings.toolDeclined[CharacterKey()] or {}
    for _, tool in ipairs(PROFESSION_TOOLS) do
        local key = tool.id or tool.name
        -- Needed: your profession uses it, or a recipe of yours (any
        -- profession) says it's missing.
        local met, needingRecipe = nil, nil
        if not tool.fishingPole then met, needingRecipe = ToolRequirementMet(tool) end
        local needed = mine[tool.profession] or met == false
        if needed and not declined[key] and not toolAskedThisVisit[key] and not HasTool(tool) then
            -- The vendor's cheapest one (fishing poles come in several).
            local best
            for index = 1, GetMerchantNumItems() do
                local name, price, _, available, goldOnly = GetMerchantSlot(index)
                local id = GetMerchantSlotID(index)
                local fits = tool.fishingPole and IsFishingPole(id) or (id and id == tool.id)
                    or (not id and name == tool.name)
                if fits and goldOnly and available ~= 0 and price and (not best or price < best.price) then
                    best = { index = index, name = name or tool.name, price = price }
                end
            end
            if best then
                toolAskedThisVisit[key] = true
                StaticPopupDialogs.BARTAB_BUY_TOOL = StaticPopupDialogs.BARTAB_BUY_TOOL or {
                    text = "",
                    button1 = "Buy",
                    button2 = "Not now",
                    button3 = "Don't ask again",
                    OnAccept = function(_, data)
                        if merchantOpen and BuyMerchantItem then
                            BuyMerchantItem(data.index, 1)
                            Print("Bought a " .. data.name .. ".")
                        end
                    end,
                    OnAlt = function(_, data)
                        settings.toolDeclined = settings.toolDeclined or {}
                        settings.toolDeclined[CharacterKey()] = settings.toolDeclined[CharacterKey()] or {}
                        settings.toolDeclined[CharacterKey()][data.key] = true
                        Print("BarTab won't offer a " .. data.name .. " again on this character.")
                    end,
                    -- Answered (any way): the next tool this vendor has, if any.
                    OnHide = function()
                        C_Timer.After(0.3, function() Safe("vendor tools", OfferProfessionTools)() end)
                    end,
                    timeout = 0, whileDead = false, hideOnEscape = true,
                }
                -- (Written out here: a popup takes only two fill-ins.)
                local who = mine[tool.profession] and tool.profession
                    or (needingRecipe and GetRecipeName(needingRecipe)) or tool.profession
                StaticPopupDialogs.BARTAB_BUY_TOOL.text = ("BarTab: this vendor sells a %s for %s. %s needs one, and you don't have one. Buy it?"):format(
                    best.name, MoneyText(best.price), who)
                StaticPopup_Show("BARTAB_BUY_TOOL", nil, nil, { index = best.index, name = best.name, key = key })
                return -- one at a time; answering it offers the next
            end
        end
    end
end

-- Selling what you crafted -------------------------------------------------------
-- At a vendor: things you made with your recipes (skill-up crafts: daggers,
-- bandages, bags) that no bar uses and your other characters aren't short
-- of. Common and poor quality only, unless settings.sellCraftedBetter:
-- green and better are left for disenchanting. Crafting materials (Copper
-- Bar, Bolt of Linen Cloth) are never offered. Food, potions and bandages
-- start unticked. What you untick is remembered: settings.sellKeep[character].
-- CharSetting("vendorSell"): "ask" (default), "auto" or "off".
SELL_MODES = {
    { key = "ask", name = "Offer to sell crafts no bar needs" },
    { key = "auto", name = "Sell crafts no bar needs automatically" },
    { key = "off", name = "Off (sell by hand)" },
}
CONSUMABLE_CLASS = (Enum and Enum.ItemClass and Enum.ItemClass.Consumable) or 0
-- Tools a recipe needs to be in your bags (they start unticked): Arclight
-- Spanner, Gyromatic Micro-Adjustor, the enchanting rods, Blacksmith
-- Hammer, Mining Pick, Skinning Knife, Philosopher's Stone; also anything
-- named "Runed ... Rod".
CRAFTING_TOOLS = {
    [6219] = true, [10498] = true, [6218] = true, [6339] = true, [11130] = true,
    [11145] = true, [16207] = true, [5956] = true, [2901] = true, [7005] = true, [9149] = true,
}

function IsCraftingTool(itemID, name)
    if CRAFTING_TOOLS[itemID] then return true end
    return name and name:match("^Runed .+ Rod$") and true or false
end

function MaxStackSize(itemID)
    local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if not getInfo then return 1 end
    local ok, _, _, _, _, _, _, _, size = pcall(getInfo, itemID)
    return (ok and tonumber(size)) or 1
end
sellJob = nil
merchantOpen = false

function SellKept()
    settings.sellKeep = settings.sellKeep or {}
    local key = CharacterKey()
    settings.sellKeep[key] = settings.sellKeep[key] or {}
    return settings.sellKeep[key]
end

-- Items any bar is for, or uses, or your other characters need. Unlike
-- putting away, what a tracked recipe makes doesn't count (that's what you
-- sell), unless a bar is for it.
function ItemsToKeep()
    local ids, names = {}, {}
    local function Add(id, name)
        if id then ids[id] = true end
        if name then names[string.lower(name)] = true end
    end
    local recipes = {}
    for _, item in pairs(trackedItems) do
        Add(ItemIDFor(item), item.name)
        if item.recipeID then recipes[item.recipeID] = true end
    end
    for recipeID in pairs(recipes) do
        local ok, reagents = pcall(GetRecipeReagents, recipeID)
        for _, reagent in ipairs((ok and reagents) or {}) do Add(reagent.itemID, reagent.name) end
    end
    local okKeep, keep = pcall(MyKeepCounts)
    for id in pairs((okKeep and keep) or {}) do Add(id) end
    local okAlts, alts = pcall(AltShortfalls)
    for _, need in ipairs((okAlts and alts) or {}) do
        Add(need.itemID, need.name)
        if need.via then Add(need.via.itemID) end
    end
    -- What you're making for another character.
    for _, request in pairs((settings.craftRequests and settings.craftRequests[CharacterKey()]) or {}) do
        Add(request.itemID, request.item)
    end
    return ids, names
end

function ItemQualityAndClass(itemID)
    local quality, classID
    local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if getInfo then
        local ok, _, _, q = pcall(getInfo, itemID)
        if ok then quality = q end
    end
    local getInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    if getInstant then
        local ok, _, _, _, _, _, c = pcall(getInstant, itemID)
        if ok then classID = c end
    end
    return quality, classID
end

-- { { name, itemID, count, price (each), consumable } } in your bags.
function FindVendorSales()
    local okRecipes, recipes = pcall(UselessBoundRecipes)
    recipes = okRecipes and recipes or {}
    local mine = settings.producers and settings.producers[CharacterKey()]
    if not mine then return recipes end
    local ids, names = ItemsToKeep()
    local found, order = {}, {}
    for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4 do
        for slot = 1, ContainerSlots(bag) do
            local itemID, count = ContainerItem(bag, slot)
            if itemID and mine[itemID] and not ids[itemID] then
                if found[itemID] then
                    found[itemID].count = found[itemID].count + count
                else
                    local name = GetItemNameByID(itemID) or mine[itemID].name
                    local price = VendorSellPrice(itemID) or 0
                    local quality, classID = ItemQualityAndClass(itemID)
                    local tooGood = quality and quality >= 2 and not settings.sellCraftedBetter
                    if name and not names[string.lower(name)] and price > 0 and not tooGood
                        and classID ~= TRADE_GOODS_CLASS then
                        local tool = IsCraftingTool(itemID, name)
                        found[itemID] = { name = name, itemID = itemID, count = count, price = price,
                            -- Food, potions, bandages and tools start unticked.
                            keepByDefault = classID == CONSUMABLE_CLASS or tool, tool = tool }
                        order[#order + 1] = found[itemID]
                    else
                        ids[itemID] = true
                    end
                end
            end
        end
    end
    for _, entry in ipairs(recipes) do
        if not found[entry.itemID] then order[#order + 1] = entry end
    end
    table.sort(order, function(a, b) return a.name < b.name end)
    return order
end

-- With settings.sellKeepStack, a full stack of each stackable item stays
-- in your bags and only the rest is offered.
function SellAmount(entry)
    if not settings.sellKeepStack then return entry.count end
    local size = MaxStackSize(entry.itemID)
    if size <= 1 then return entry.count end
    return math.max(0, entry.count - size)
end

-- fromOption: redrawn by the window's own checkbox, so it stays open even
-- when nothing is left to sell.
function OfferVendorSales(force, fromOption)
    local mode = CharSetting("vendorSell") or "ask"
    if mode == "off" and not force then return end
    if sellJob or not merchantOpen then return end
    if InCombatLockdown and InCombatLockdown() then return end
    local list = FindVendorSales()
    local kept = SellKept()
    local function Ticked(entry)
        if kept[entry.itemID] ~= nil then return not kept[entry.itemID] end
        return not entry.keepByDefault
    end
    if mode == "auto" and not force then
        local chosen = {}
        for _, entry in ipairs(list) do
            local amount = SellAmount(entry)
            if Ticked(entry) and amount > 0 then
                entry.count = amount
                chosen[#chosen + 1] = entry
            end
        end
        if #chosen > 0 then SellItems(chosen) end
        return
    end
    local rows = {}
    for _, entry in ipairs(list) do
        local amount = SellAmount(entry)
        if amount > 0 then
            -- "you have N" only when you're keeping some.
            rows[#rows + 1] = { entry = entry, count = amount, max = entry.count, checked = Ticked(entry),
                label = entry.name, note = (amount ~= entry.count and ("you have " .. entry.count .. ", ") or "")
                    .. MoneyText(entry.price) .. " each" .. (entry.tool and ", crafting tool" or "") }
        end
    end
    if #rows == 0 and not fromOption then
        if force then
            Print(#list > 0 and "Nothing to sell beyond the stack of each you keep."
                or "Nothing you crafted to sell: your bars or other characters use it all.")
        end
        return
    end
    -- Arriving at a vendor: only everything you've chosen to keep (unticked
    -- before, or tools and food kept by default)? Don't ask. /bartab sell
    -- (force) still shows them, to change your mind.
    if not force and not fromOption then
        local anyTicked = false
        for _, row in ipairs(rows) do if row.checked then anyTicked = true break end end
        if not anyTicked then return end
    end
    ShowItemPrompt({
        kind = "sell",
        title = "BarTab: sell what you crafted",
        intro = #rows > 0 and "No bar or character of yours needs these. Untick to keep (remembered):"
            or "Nothing to sell beyond the stack of each you keep.",
        emptyText = "Nothing sold; BarTab remembers what you unticked.",
        footer = "The vendor's Buyback tab has them if you change your mind. Settings: Shopping tab.",
        button = "Sell",
        anchor = MerchantFrame,
        more = "/bartab sell",
        rows = rows,
        option = {
            label = "Keep a stack of each, sell the rest",
            checked = settings.sellKeepStack and true or false,
            onClick = function(on)
                settings.sellKeepStack = on or nil
                OfferVendorSales(true, true)
            end,
        },
        onAccept = function(chosen) Safe("vendor sell", SellItems)(chosen) end,
        -- An unticked row is kept from now on; ticking a food, potion or tool
        -- row again sells it next time too.
        onUntick = function(entry, ticked)
            if ticked then
                if entry.keepByDefault then kept[entry.itemID] = false else kept[entry.itemID] = nil end
            else
                kept[entry.itemID] = true
            end
        end,
    })
end

function SellItems(list)
    if sellJob or not merchantOpen then return end
    local wanted = {}
    for _, entry in ipairs(list) do wanted[entry.itemID] = { left = entry.count, price = entry.price or 0 } end
    sellJob = { wanted = wanted, sold = {}, money = 0, waits = 0, steps = 0, reserved = {} }
    SellStep()
end

function FinishSellJob(problem)
    local job = sellJob
    sellJob = nil
    if not job then return end
    local parts = {}
    for id, count in pairs(job.sold) do
        parts[#parts + 1] = count .. " " .. (GetItemNameByID(id) or ("item " .. id))
    end
    table.sort(parts)
    if #parts > 0 then Print("Sold " .. JoinNames(parts, 6) .. " for " .. MoneyText(job.money) .. ".") end
    if problem then Print(problem) end
    RequestUpdate(0.5)
end

-- One stack per step: a stack of no more than you're selling goes whole;
-- a bigger one is split into an empty bag slot first, and that stack sells
-- on the next step.
function SellStep()
    local job = sellJob
    if not job then return end
    if not merchantOpen then
        FinishSellJob("The vendor closed before BarTab finished.")
        return
    end
    job.steps = job.steps + 1
    if job.steps > 300 then
        FinishSellJob()
        return
    end
    if CursorHasItem and CursorHasItem() then
        FinishSellJob("Put down what's on your cursor, then type /bartab sell to finish.")
        return
    end
    local busy, split
    for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4 do
        for slot = 1, ContainerSlots(bag) do
            local itemID, count, locked = ContainerItem(bag, slot)
            local want = itemID and job.wanted[itemID]
            if want and want.left > 0 then
                if locked then
                    busy = true
                elseif count <= want.left then
                    local use = (C_Container and C_Container.UseContainerItem) or _G.UseContainerItem
                    use(bag, slot)
                    job.sold[itemID] = (job.sold[itemID] or 0) + count
                    job.money = job.money + count * want.price
                    want.left = want.left - count
                    job.waits = 0
                    C_Timer.After(0.25, SellStep)
                    return
                elseif not split then
                    split = { bag = bag, slot = slot, itemID = itemID, want = want }
                end
            end
        end
    end
    if busy and job.waits < 20 then
        job.waits = job.waits + 1
        C_Timer.After(0.2, SellStep)
        return
    end
    if split then
        local toBag, toSlot = FreeBagSlot(job.reserved)
        if not toBag then
            FinishSellJob("No empty bag slot to split a stack into; the rest wasn't sold.")
            return
        end
        local splitItem = (C_Container and C_Container.SplitContainerItem) or _G.SplitContainerItem
        local pickup = (C_Container and C_Container.PickupContainerItem) or _G.PickupContainerItem
        splitItem(split.bag, split.slot, split.want.left)
        pickup(toBag, toSlot)
        if CursorHasItem and CursorHasItem() and ClearCursor then ClearCursor() end
        job.waits = 0
        C_Timer.After(0.4, SellStep)
        return
    end
    FinishSellJob()
end

-- Bank materials -----------------------------------------------------------------
-- At the bank, offers to take out (or just takes out) what your Crafting bars
-- are short of in your bags, the same list the vendor prompt works from.
-- settings.bankWithdraw: "ask" (default), "auto" or "off". /bartab bank asks
-- again while the bank is open.
BANK_MODES = {
    { key = "ask", name = "Ask before taking out materials" },
    { key = "auto", name = "Take out materials automatically" },
    { key = "off", name = "Off (take them out by hand)" },
}
bankJob = nil
bankWindowOpen = false

function ContainerSlots(bag)
    local get = (C_Container and C_Container.GetContainerNumSlots) or _G.GetContainerNumSlots
    if not get then return 0 end
    local ok, slots = pcall(get, bag)
    return ok and tonumber(slots) or 0
end

-- itemID, count, locked of a bag slot (nil when empty).
function ContainerItem(bag, slot)
    if C_Container and C_Container.GetContainerItemInfo then
        local ok, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
        if ok and type(info) == "table" and info.itemID then
            return info.itemID, info.stackCount or 1, info.isLocked
        end
        return nil
    end
    if _G.GetContainerItemInfo then
        local _, count, locked, _, _, _, _, _, _, itemID = _G.GetContainerItemInfo(bag, slot)
        if itemID then return itemID, count or 1, locked end
    end
end

-- Whether a bag slot holds a soulbound item (can't be mailed).
function ContainerItemBound(bag, slot)
    if C_Container and C_Container.GetContainerItemInfo then
        local ok, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
        return ok and type(info) == "table" and info.isBound and true or false
    end
    return false
end

-- How many of an item in your bags can be mailed (soulbound stacks left out).
function MailableCount(itemID)
    if not itemID then return 0 end
    local total = 0
    local lastBag = NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4
    for bag = 0, lastBag do
        for slot = 1, (C_Container.GetContainerNumSlots(bag) or 0) do
            local ok, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
            if ok and type(info) == "table" and info.itemID == itemID and not info.isBound then
                total = total + (info.stackCount or 1)
            end
        end
    end
    return total
end

-- The bank's containers: the bank itself and its bags (not your own bags).
function BankContainers()
    local list, seen = {}, {}
    local function Add(bag)
        if bag and not seen[bag] then
            seen[bag] = true
            list[#list + 1] = bag
        end
    end
    local index = Enum and Enum.BagIndex
    Add((index and index.Bank) or BANK_CONTAINER or -1)
    if index then
        for n = 1, 7 do Add(index["BankBag_" .. n]) end
        for n = 1, 6 do Add(index["CharacterBankTab_" .. n]) end
    end
    local first = (NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4) + 1
    for bag = first, first + (NUM_BANKBAGSLOTS or 7) - 1 do Add(bag) end
    return list
end

-- An empty slot in your own bags, not one already used this run.
function FreeBagSlot(reserved)
    for bag = 0, NUM_BAG_SLOTS or 4 do
        for slot = 1, ContainerSlots(bag) do
            if not reserved[bag .. ":" .. slot] and not ContainerItem(bag, slot) then
                return bag, slot
            end
        end
    end
end

-- { { name=, itemID=, count= }, ... }: what the bank holds of what you're short.
function FindBankWithdrawals()
    local short, names, ids = GetShortages(false)
    if not next(short) then return {} end
    local inBank, idFor = {}, {}
    for _, bag in ipairs(BankContainers()) do
        for slot = 1, ContainerSlots(bag) do
            local itemID, count = ContainerItem(bag, slot)
            if itemID then
                local key = ids[itemID]
                if not key then
                    local name = GetItemNameByID(itemID)
                    key = name and string.lower(name)
                end
                if key and short[key] then
                    inBank[key] = (inBank[key] or 0) + count
                    idFor[key] = itemID
                end
            end
        end
    end
    local list = {}
    for key, need in pairs(short) do
        if inBank[key] then
            list[#list + 1] = { name = names[key] or key, itemID = idFor[key], count = math.min(need, inBank[key]) }
        end
    end
    table.sort(list, function(a, b) return a.name < b.name end)
    return list
end

function DescribeWithdrawals(list, field)
    local parts = {}
    for _, entry in ipairs(list) do
        local count = entry[field or "count"]
        if count and count > 0 then
            parts[#parts + 1] = count .. " " .. entry.name .. (entry.forAlts and (" for " .. entry.forAlts) or "")
        end
    end
    return parts
end

-- What your bank holds that your other characters need and you'd mail them
-- (as at a mailbox: only what you don't keep yourself, characters you shop
-- for, nothing you've skipped). { { name, itemID, count, forAlts = "Ein" } }
function FindBankAltWithdrawals()
    if not offerForced and (CharSetting("bankForAlts") == false or (CharSetting("mailSend") or "ask") == "off") then return {} end
    local scan = ScanBags()
    local keep = MyKeepCounts(scan)
    local bank = {}
    for _, bag in ipairs(BankContainers()) do
        for slot = 1, ContainerSlots(bag) do
            local itemID, count = ContainerItem(bag, slot)
            if itemID then bank[itemID] = (bank[itemID] or 0) + count end
        end
    end
    -- Spare in your bags, and in the bank after what you keep for yourself.
    local function BagSpare(id) return math.max(0, (scan.byID[id] or 0) - (keep[id] or 0)) end
    local function BankFree(id)
        local stillNeeded = math.max(0, (keep[id] or 0) - (scan.byID[id] or 0))
        return math.max(0, (bank[id] or 0) - stillNeeded)
    end
    local want, who, names = {}, {}, {}
    local function Want(need, count)
        if count <= 0 then return end
        want[need.itemID] = (want[need.itemID] or 0) + count
        names[need.itemID] = need.name
        who[need.itemID] = who[need.itemID] or {}
        who[need.itemID][need.to] = true
    end
    local shortfalls = AltShortfalls()
    -- What you can make for them yourself (Copper Bar for Ein, smelted here):
    -- the materials come out too, for what you can't send as it is. Their
    -- own "ore for bars" need then goes, so the ore isn't taken out twice.
    local makeHere = {}
    for _, need in ipairs(shortfalls) do
        if not need.via then
            local producer = ProducerFor(need.itemID, need.name)
            local reagents = producer and producer.recipeID and GetRecipeReagents(producer.recipeID)
            if reagents and #reagents > 0 then
                makeHere[need.itemID] = true
                local stillShort = need.short - BagSpare(need.itemID) - BankFree(need.itemID)
                if stillShort > 0 then
                    local crafts = math.ceil(stillShort / math.max(1, producer.qty or 1))
                    for _, reagent in ipairs(reagents) do
                        Want({ itemID = reagent.itemID, name = reagent.name, to = need.to }, crafts * reagent.need)
                    end
                end
            end
        end
    end
    -- Recipe items in the bank another character can learn.
    for itemID, use in pairs(BankRecipeItems()) do
        if use and use ~= "me" and use ~= "held" and use ~= "nobody" then
            Want({ itemID = itemID, name = GetItemNameByID(itemID), to = CharacterName(use) }, 1)
        end
    end
    for _, need in ipairs(shortfalls) do
        if need.via and makeHere[need.via.itemID] then
            -- (Made here instead.)
        elseif need.via then
            -- Ore for bars: only for the bars you can't send them yourself.
            local parentID = need.via.itemID
            local stillShort = need.via.short - BagSpare(parentID) - BankFree(parentID)
            if stillShort > 0 then
                Want(need, math.min(need.short, math.ceil(stillShort / need.via.qty) * need.via.need - need.via.have))
            end
        else
            Want(need, need.short)
        end
    end
    local list = {}
    for id, count in pairs(want) do
        local take = math.min(BankFree(id), count - BagSpare(id))
        if take > 0 then
            local whoList = {}
            for name in pairs(who[id]) do whoList[#whoList + 1] = name end
            table.sort(whoList)
            list[#list + 1] = { name = names[id] or GetItemNameByID(id) or ("item " .. id), itemID = id,
                count = take, forAlts = JoinNames(whoList, 3) }
        end
    end
    table.sort(list, function(a, b) return a.name < b.name end)
    return list
end

-- Moves the list into your bags, one stack at a time (each move locks the
-- slots for a moment): a whole stack if you need all of it, else split off
-- just what you need into an empty bag slot.
-- bankTakenThisVisit[itemID]: taken out at this bank visit (to mail, or
-- for your bars), so putting away doesn't offer it straight back.
bankTakenThisVisit = {}

function TakeOutMaterials(list)
    if bankJob then return end
    for _, entry in ipairs(list) do
        entry.left, entry.got = entry.count, 0
        if entry.itemID then bankTakenThisVisit[entry.itemID] = true end
    end
    bankJob = { list = list, index = 1, reserved = {}, waits = 0 }
    BankStep()
end

function FinishBankJob(problem)
    local job = bankJob
    bankJob = nil
    if not job then return end
    local parts = DescribeWithdrawals(job.list, "got")
    if #parts > 0 then Print("Took out " .. JoinNames(parts, 6) .. ".") end
    if problem then Print(problem) end
    RequestUpdate(0.5)
    if bankWindowOpen then
        C_Timer.After(0.6, function()
            if bankWindowOpen then Safe("bank", OfferBankDeposits)() end
        end)
    end
end

function BankStep()
    local job = bankJob
    if not job then return end
    if not bankWindowOpen then
        FinishBankJob("The bank closed before BarTab finished.")
        return
    end
    local entry = job.list[job.index]
    while entry and entry.left <= 0 do
        job.index = job.index + 1
        entry = job.list[job.index]
    end
    if not entry then
        FinishBankJob()
        return
    end
    -- A stack of it in the bank that isn't mid-move.
    local fromBag, fromSlot, stack, busy
    for _, bag in ipairs(BankContainers()) do
        for slot = 1, ContainerSlots(bag) do
            local itemID, count, locked = ContainerItem(bag, slot)
            if itemID == entry.itemID then
                if locked then
                    busy = true
                elseif not fromBag then
                    fromBag, fromSlot, stack = bag, slot, count
                end
            end
        end
        if fromBag then break end
    end
    if not fromBag then
        if busy and job.waits < 20 then
            job.waits = job.waits + 1
        else
            entry.left = 0 -- none left in the bank
        end
        C_Timer.After(0.2, BankStep)
        return
    end
    job.waits = 0
    local toBag, toSlot = FreeBagSlot(job.reserved)
    if not toBag then
        FinishBankJob("Your bags are full; BarTab took out what fit.")
        return
    end
    job.reserved[toBag .. ":" .. toSlot] = true
    if CursorHasItem and CursorHasItem() then
        FinishBankJob("Put down what's on your cursor, then type /bartab bank to finish.")
        return
    end
    local pickup = (C_Container and C_Container.PickupContainerItem) or _G.PickupContainerItem
    local split = (C_Container and C_Container.SplitContainerItem) or _G.SplitContainerItem
    if stack <= entry.left then
        pickup(fromBag, fromSlot)
        pickup(toBag, toSlot)
        entry.left, entry.got = entry.left - stack, entry.got + stack
    else
        split(fromBag, fromSlot, entry.left)
        pickup(toBag, toSlot)
        entry.got, entry.left = entry.got + entry.left, 0
    end
    if CursorHasItem and CursorHasItem() and ClearCursor then ClearCursor() end
    C_Timer.After(0.25, BankStep)
end

-- force: /bartab bank (asks even with the setting off).
-- kind (optional, from a bank button): just "mine" (your bars), "alts"
-- (your other characters' needs and asks) or "bank" (for your bank character).
function OfferBankWithdrawals(force, kind)
    local mode = settings.bankWithdraw or "ask"
    if bankJob or not bankWindowOpen then return end
    if InCombatLockdown and InCombatLockdown() then return end
    local list = (mode ~= "off" or force) and FindBankWithdrawals() or {}
    for _, entry in ipairs(list) do entry.kind = "mine" end
    local okAlts, forAlts = pcall(FindBankAltWithdrawals)
    if mode == "off" and not force then okAlts, forAlts = true, {} end
    for _, entry in ipairs((okAlts and forAlts) or {}) do entry.kind = "alts" list[#list + 1] = entry end
    -- What nobody needs, for your bank character.
    local bankKept = BankAltKept()
    local okBankAlt, forBankAlt = pcall(FindBankAltBankItems)
    if mode == "off" and not force then okBankAlt, forBankAlt = true, {} end
    for _, entry in ipairs((okBankAlt and forBankAlt) or {}) do
        local taken = false
        for _, other in ipairs(list) do
            if other.itemID == entry.itemID then taken = true end
        end
        -- Unticked last time: left in the bank (and not asked about alone).
        entry.kind = "bank"
        if not taken and not (mode == "auto" and bankKept[entry.itemID]) then list[#list + 1] = entry end
    end
    -- What your other characters asked for, even with taking out turned off.
    local okAsk, asked = pcall(RequestBankWithdrawals)
    for _, entry in ipairs((okAsk and asked) or {}) do
        local merged = false
        for _, other in ipairs(list) do
            if other.itemID == entry.itemID then
                other.count = math.max(other.count, entry.count)
                other.forAlts = entry.forAlts
                merged = true
            end
        end
        if not merged then entry.kind = "alts" list[#list + 1] = entry end
    end
    if kind then
        local only = {}
        for _, entry in ipairs(list) do
            if entry.kind == kind then only[#only + 1] = entry end
        end
        list = only
    end
    if mode == "off" and not force and #list == 0 then return end
    -- Only bank-character items you've chosen to leave: don't ask.
    if not force and #list > 0 then
        local anyToAsk = false
        for _, entry in ipairs(list) do
            if not (entry.forBank and bankKept[entry.itemID]) then anyToAsk = true end
        end
        if not anyToAsk then
            Safe("bank", OfferBankDeposits)()
            return
        end
    end
    if #list == 0 then
        if force then Print("Your bank has nothing your bars are short of.") end
        Safe("bank", OfferBankDeposits)()
        return
    end
    local altNote = (okAlts and #forAlts > 0)
        and "\n\n(Items for your other characters are taken out so you can mail them. You can turn that off in /bartab config, Characters tab.)"
        or ""
    if mode == "auto" and not force then
        TakeOutMaterials(list)
        if altNote ~= "" then Print((altNote:gsub("^%s+", ""):gsub("^%(", ""):gsub("%)$", ""))) end
        return
    end
    local inBank = BankItemCounts()
    local rows = {}
    for _, entry in ipairs(list) do
        rows[#rows + 1] = { entry = entry, count = entry.count, max = inBank[entry.itemID] or entry.count,
            checked = not (entry.forBank and bankKept[entry.itemID]),
            label = entry.name .. (entry.forAlts and (" for " .. entry.forAlts) or ""),
            note = "bank has " .. (inBank[entry.itemID] or entry.count) }
    end
    ShowItemPrompt({
        kind = "take",
        title = "BarTab: take out of the bank",
        intro = "Your bars need these. Untick or change amounts:",
        footer = (okAlts and #forAlts > 0)
            and "Items for your other characters come out so you can mail them (Characters settings)." or nil,
        button = "Take out",
        rows = rows,
        onAccept = function(chosen) TakeOutMaterials(chosen) end,
        onDecline = function() Safe("bank", OfferBankDeposits)() end,
        onUntick = function(entry, ticked)
            if entry.forBank then bankKept[entry.itemID] = (not ticked) or nil end
        end,
    })
end

-- itemID -> count in the bank (its own slots and bags).
function BankItemCounts()
    local counts = {}
    for _, bag in ipairs(BankContainers()) do
        for slot = 1, ContainerSlots(bag) do
            local itemID, count = ContainerItem(bag, slot)
            if itemID then counts[itemID] = (counts[itemID] or 0) + count end
        end
    end
    return counts
end

-- The item window used at the bank: a row per item with a checkbox, an
-- amount (up to row.max) and a label. spec: kind, title, intro, footer,
-- button, rows = { { entry, count, max, checked, label, note } },
-- onAccept(list of entries with .count set), onDecline(), onUntick(entry, ticked).
ITEM_PROMPT_ROWS = 16

function HideItemPrompt()
    if itemPrompt and itemPrompt:IsShown() then
        itemPrompt.spec = nil -- closing with the bank isn't declining
        itemPrompt:Hide()
    end
end

function AcceptItemPrompt()
    local frame = itemPrompt
    local spec = frame and frame.spec
    if not spec then return end
    local list = {}
    for _, row in ipairs(frame.rows) do
        if row:IsShown() and row.data then
            local ticked = row.check:GetChecked() and true or false
            if spec.onUntick then spec.onUntick(row.data.entry, ticked) end
            local amount = math.floor(tonumber(row.box:GetText()) or 0)
            amount = math.min(amount, row.data.max or amount)
            if ticked and amount > 0 then
                local copy = {}
                for field, value in pairs(row.data.entry) do copy[field] = value end
                copy.count = amount
                list[#list + 1] = copy
            end
        end
    end
    frame.spec = nil
    frame:Hide()
    if #list == 0 then
        Print(spec.emptyText or "Nothing ticked.")
        if spec.onDecline then spec.onDecline() end
        return
    end
    spec.onAccept(list)
end

local function ItemPromptRow(frame, index)
    local row = frame.rows[index]
    if row then return row end
    row = CreateFrame("Frame", nil, frame)
    row:SetSize(400, 24)
    row:SetPoint("TOPLEFT", 16, -54 - (index - 1) * 26)
    row.check = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
    row.check:SetSize(24, 24)
    row.check:SetPoint("LEFT", 0, 0)
    if type(row.check.Text) == "table" then row.check.Text:SetText("") end
    row.box = CreateFrame("EditBox", nil, row, "InputBoxTemplate")
    row.box:SetSize(40, 20)
    row.box:SetPoint("LEFT", row.check, "RIGHT", 10, 0)
    row.box:SetAutoFocus(false)
    if row.box.SetNumeric then row.box:SetNumeric(true) end
    if row.box.SetMaxLetters then row.box:SetMaxLetters(4) end
    row.box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    row.box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    row.box:SetScript("OnEditFocusLost", function(self)
        local amount = math.floor(tonumber(self:GetText()) or 0)
        if row.data and row.data.max and amount > row.data.max then self:SetText(tostring(row.data.max)) end
    end)
    row.label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    row.label:SetPoint("LEFT", row.box, "RIGHT", 6, 0)
    row.label:SetPoint("RIGHT", row, "RIGHT", 0, 0)
    row.label:SetJustifyH("LEFT")
    if row.label.SetWordWrap then row.label:SetWordWrap(false) end
    frame.rows[index] = row
    return row
end

function ShowItemPrompt(spec)
    local frame = itemPrompt
    if not frame then
        local ok
        ok, frame = pcall(CreateBarTabWindow, "BarTabItemPrompt")
        if not ok then
            frame = CreateFrame("Frame", "BarTabItemPrompt", UIParent, "BackdropTemplate")
            frame:SetBackdrop({ bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
                edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border", tile = true, tileSize = 32,
                edgeSize = 32, insets = { left = 11, right = 12, top = 12, bottom = 11 } })
            local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
            close:SetPoint("TOPRIGHT", -4, -4)
        end
        frame:SetFrameStrata("DIALOG")
        frame:SetMovable(true)
        frame:EnableMouse(true)
        frame:RegisterForDrag("LeftButton")
        frame:SetScript("OnDragStart", frame.StartMoving)
        frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
        frame:SetClampedToScreen(true)
        tinsert(UISpecialFrames, "BarTabItemPrompt")
        frame.title = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        frame.title:SetPoint("TOP", 0, -6)
        frame.intro = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        frame.intro:SetPoint("TOPLEFT", 18, -32)
        frame.intro:SetWidth(404)
        frame.intro:SetJustifyH("LEFT")
        if frame.intro.SetWordWrap then frame.intro:SetWordWrap(false) end
        frame.rows = {}
        frame.more = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        frame.option = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate")
        frame.option:SetSize(24, 24)
        if type(frame.option.Text) == "table" then frame.option.Text:SetText("") end
        frame.option.label = frame.option:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        frame.option.label:SetPoint("LEFT", frame.option, "RIGHT", 2, 0)
        frame.option:SetScript("OnClick", function(box)
            local spec = itemPrompt and itemPrompt.spec
            local option = spec and spec.option
            if option then
                -- Keep the ticks you've changed: the redraw reads them back.
                if spec.onUntick then
                    for _, row in ipairs(itemPrompt.rows) do
                        if row:IsShown() and row.data then
                            spec.onUntick(row.data.entry, row.check:GetChecked() and true or false)
                        end
                    end
                end
                -- Redrawn by the option; not a decline.
                itemPrompt.spec = nil
                itemPrompt:Hide()
                option.onClick(box:GetChecked() and true or false)
            end
        end)
        frame.footer = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        frame.footer:SetJustifyH("LEFT")
        frame.footer:SetWidth(400)
        frame.okButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
        frame.okButton:SetSize(110, 24)
        frame.okButton:SetScript("OnClick", function() AcceptItemPrompt() end)
        frame.cancelButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
        frame.cancelButton:SetSize(110, 24)
        frame.cancelButton:SetText(CANCEL or "Cancel")
        frame.cancelButton:SetScript("OnClick", function() frame:Hide() end)
        -- Closing it any way but the button (Cancel, the X, Escape) declines.
        frame:SetScript("OnHide", function(self)
            local declined = self.spec
            self.spec = nil
            if declined and declined.onDecline then Safe("bank", declined.onDecline)() end
        end)
        itemPrompt = frame
    end
    if frame:IsShown() then HideItemPrompt() end
    frame.title:SetText(spec.title)
    frame.intro:SetText(spec.intro)
    frame.okButton:SetText(spec.button)
    local rows = spec.rows
    local shown = math.min(#rows, ITEM_PROMPT_ROWS)
    for index = 1, shown do
        local data, row = rows[index], ItemPromptRow(frame, index)
        row.data = data
        row.check:SetChecked(data.checked)
        row.box:SetText(tostring(data.count))
        row.label:SetText(data.label .. (data.note and ("  |cff808080(" .. data.note .. ")|r") or ""))
        row:Show()
    end
    for index = shown + 1, #frame.rows do
        frame.rows[index].data = nil
        frame.rows[index]:Hide()
    end
    local bottom = -54 - shown * 26
    frame.more:ClearAllPoints()
    frame.more:SetPoint("TOPLEFT", 22, bottom - 2)
    frame.more:SetText(#rows > shown and ("and " .. (#rows - shown) .. " more; type " .. (spec.more or "/bartab bank") .. " again after") or "")
    if #rows > shown then bottom = bottom - 16 end
    frame.option:ClearAllPoints()
    if spec.option then
        frame.option:SetPoint("TOPLEFT", 16, bottom - 4)
        frame.option.label:SetText(spec.option.label)
        frame.option:SetChecked(spec.option.checked)
        frame.option:Show()
        bottom = bottom - 28
    else
        frame.option:Hide()
    end
    frame.footer:ClearAllPoints()
    frame.footer:SetPoint("TOPLEFT", 22, bottom - 4)
    frame.footer:SetText(spec.footer or "")
    if spec.footer then bottom = bottom - 28 end
    frame.okButton:ClearAllPoints()
    frame.okButton:SetPoint("TOPRIGHT", frame, "TOP", -6, bottom - 8)
    frame.cancelButton:ClearAllPoints()
    frame.cancelButton:SetPoint("TOPLEFT", frame, "TOP", 6, bottom - 8)
    frame:SetSize(440, -(bottom - 8) + 40)
    frame:ClearAllPoints()
    local anchor = spec.anchor or BankFrame
    if anchor and anchor.IsShown and anchor:IsShown() then
        frame:SetPoint("TOPLEFT", anchor, "TOPRIGHT", 12, 0)
    else
        frame:SetPoint("CENTER")
    end
    frame.spec = spec
    frame:Show()
    if frame.Raise then frame:Raise() end
end

-- Putting away what no bar needs ---------------------------------------------------
-- After the take-out offer: crafting materials in your bags (trade goods:
-- ore, herbs, cloth, leather, parts) that none of your bars use, active or
-- Inactive, that your other characters aren't short of, and that aren't
-- vendor-bought (thread, vials) can go into the bank: in a window where you
-- untick items (remembered) or change amounts.
-- CharSetting("bankDeposit"): "ask" (default), "auto" or "off".
DEPOSIT_MODES = {
    { key = "ask", name = "Offer to bank materials no bar needs" },
    { key = "auto", name = "Bank materials no bar needs automatically" },
    { key = "off", name = "Off (bank them by hand)" },
}
TRADE_GOODS_CLASS = (Enum and Enum.ItemClass and Enum.ItemClass.Tradegoods) or 7
depositJob = nil

function IsCraftingMaterial(itemID)
    local getInfo = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    if not getInfo then return false end
    local ok, _, _, _, _, _, classID = pcall(getInfo, itemID)
    return ok and classID == TRADE_GOODS_CLASS
end

-- Items any bar (or a bar's recipe, or what you'd mail) uses: { [itemID] = true },
-- and the same by lowercase name.
function MaterialsInUse()
    local ids, names = {}, {}
    local function Add(id, name)
        if id then ids[id] = true end
        if name then names[string.lower(name)] = true end
    end
    local recipes = {}
    for _, item in pairs(trackedItems) do
        Add(ItemIDFor(item), item.name)
        if item.recipeID then recipes[item.recipeID] = true end
    end
    for recipeID in pairs(recipes) do
        local ok, reagents = pcall(GetRecipeReagents, recipeID)
        for _, reagent in ipairs((ok and reagents) or {}) do Add(reagent.itemID, reagent.name) end
        local okOut, outputID = pcall(GetRecipeOutput, recipeID)
        if okOut then Add(outputID) end
    end
    local okNeeds, needs = pcall(BarNeeds, trackedItems)
    for id in pairs((okNeeds and needs) or {}) do Add(id) end
    local okKeep, keep = pcall(MyKeepCounts)
    for id in pairs((okKeep and keep) or {}) do Add(id) end
    for _, request in pairs((settings.craftRequests and settings.craftRequests[CharacterKey()]) or {}) do
        Add(request.itemID, request.item)
    end
    -- What your other characters are short of (and the ore for their bars).
    local okAlts, alts = pcall(AltShortfalls)
    for _, need in ipairs((okAlts and alts) or {}) do
        Add(need.itemID, need.name)
        if need.via then Add(need.via.itemID) end
    end
    return ids, names
end

-- { { name, itemID, count } }: what in your bags could go to the bank.
-- Materials you unticked in the put-away window: they start unticked next
-- time (and automatic putting away skips them). settings.depositKeep[character][itemID].
function DepositKept()
    settings.depositKeep = settings.depositKeep or {}
    local key = CharacterKey()
    settings.depositKeep[key] = settings.depositKeep[key] or {}
    return settings.depositKeep[key]
end

function FindBankDeposits()
    local ids, names = MaterialsInUse()
    local found, order = {}, {}
    for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4 do
        for slot = 1, ContainerSlots(bag) do
            local itemID, count = ContainerItem(bag, slot)
            if itemID and not ids[itemID] then
                if found[itemID] then
                    found[itemID].count = found[itemID].count + count
                elseif IsCraftingMaterial(itemID) then
                    local name = GetItemNameByID(itemID)
                    if name and not names[string.lower(name)]
                        and not IsVendorMaterial({ itemID = itemID, name = name }) then
                        found[itemID] = { name = name, itemID = itemID, count = count }
                        order[#order + 1] = found[itemID]
                    else
                        ids[itemID] = true -- not this one; skip its other stacks
                    end
                end
            end
        end
    end
    table.sort(order, function(a, b) return a.name < b.name end)
    return order
end

function OfferBankDeposits(force)
    local mode = CharSetting("bankDeposit") or "ask"
    if mode == "off" and not force then return end
    if depositJob or bankJob or not bankWindowOpen then return end
    if InCombatLockdown and InCombatLockdown() then return end
    local list = FindBankDeposits()
    -- Not what you just took out.
    do
        local rest = {}
        for _, entry in ipairs(list) do
            if not bankTakenThisVisit[entry.itemID] then rest[#rest + 1] = entry end
        end
        list = rest
    end
    -- Going to your bank character instead (mailed at a mailbox).
    if BankAltFromBankOn() then
        local keepInBank = BankAltKept()
        local rest = {}
        for _, entry in ipairs(list) do
            if keepInBank[entry.itemID] then rest[#rest + 1] = entry end
        end
        list = rest
    end
    if #list == 0 then
        if force then Print("Nothing in your bags to put away: your bars use all your materials.") end
        return
    end
    local kept = DepositKept()
    if mode == "auto" and not force then
        local chosen = {}
        for _, entry in ipairs(list) do
            if not kept[entry.itemID] then chosen[#chosen + 1] = entry end
        end
        if #chosen > 0 then PutAwayMaterials(chosen) end
        return
    end
    local rows = {}
    local anyTicked = false
    for _, entry in ipairs(list) do
        rows[#rows + 1] = { entry = entry, count = entry.count, max = entry.count,
            checked = not kept[entry.itemID], label = entry.name, note = "you have " .. entry.count }
        if not kept[entry.itemID] then anyTicked = true end
    end
    -- Only what you've chosen to keep: don't ask (/bartab bank put still shows it).
    if not anyTicked and not force then return end
    ShowItemPrompt({
        kind = "put",
        title = "BarTab: put away in the bank",
        intro = "None of your bars need these. Untick to keep them (remembered):",
        emptyText = "Nothing put away; BarTab remembers what you unticked.",
        footer = "Ask, automatic or off: /bartab config, Shopping tab.",
        button = "Put away",
        rows = rows,
        onAccept = function(chosen) Safe("bank", PutAwayMaterials)(chosen) end,
        onUntick = function(entry, ticked) kept[entry.itemID] = (not ticked) or nil end,
    })
end

-- Whether a bag takes the item: any ordinary bag; a profession bag
-- (leather, herbs, ore...) only what fits it.
function BagAccepts(bag, itemID)
    local get = (C_Container and C_Container.GetContainerNumFreeSlots) or _G.GetContainerNumFreeSlots
    if not get then return true end
    local ok, _, family = pcall(get, bag)
    if not ok or not family or family == 0 then return true end
    local getFamily = (C_Item and C_Item.GetItemFamily) or _G.GetItemFamily
    local okItem, itemFamily = pcall(getFamily or function() return nil end, itemID)
    if not okItem or not itemFamily then return false end
    if bit and bit.band then return bit.band(family, itemFamily) ~= 0 end
    return family == itemFamily
end

function BankHasRoom(itemID)
    local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    local maxStack = getInfo and tonumber((select(8, getInfo(itemID)))) or 1
    for _, bag in ipairs(BankContainers()) do
        for slot = 1, BagAccepts(bag, itemID) and ContainerSlots(bag) or 0 do
            local id, count = ContainerItem(bag, slot)
            if not id then return true end
            if id == itemID and count < maxStack then return true end
        end
    end
    return false
end

function PutAwayMaterials(list)
    if depositJob or not bankWindowOpen then return end
    local wanted = {}
    for _, entry in ipairs(list) do wanted[entry.itemID] = { left = entry.count } end
    depositJob = { wanted = wanted, put = {}, full = {}, waits = 0, steps = 0 }
    DepositStep()
end

-- An empty bank slot, or failing that a bank stack of the item with room
-- for amount.
function BankSlotFor(itemID, amount)
    local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    local maxStack = getInfo and tonumber((select(8, getInfo(itemID)))) or 1
    local partialBag, partialSlot
    for _, bag in ipairs(BankContainers()) do
        for slot = 1, BagAccepts(bag, itemID) and ContainerSlots(bag) or 0 do
            local id, count, locked = ContainerItem(bag, slot)
            if not id then return bag, slot end
            if id == itemID and not locked and count + amount <= maxStack and not partialBag then
                partialBag, partialSlot = bag, slot
            end
        end
    end
    return partialBag, partialSlot
end

function FinishDepositJob(problem)
    local job = depositJob
    depositJob = nil
    if not job then return end
    local parts = {}
    for id, count in pairs(job.put) do
        parts[#parts + 1] = count .. " " .. (GetItemNameByID(id) or ("item " .. id))
    end
    table.sort(parts)
    if #parts > 0 then Print("Put away " .. JoinNames(parts, 6) .. ".") end
    if next(job.full) then Print("Your bank is full; the rest stayed in your bags.") end
    if problem then Print(problem) end
    RequestUpdate(0.5)
end

function DepositStep()
    local job = depositJob
    if not job then return end
    if not bankWindowOpen then
        FinishDepositJob("The bank closed before BarTab finished.")
        return
    end
    job.steps = job.steps + 1
    if job.steps > 300 then
        FinishDepositJob()
        return
    end
    if CursorHasItem and CursorHasItem() then
        FinishDepositJob("Put down what's on your cursor, then type /bartab bank to finish.")
        return
    end
    -- Did the last move go through? The game says nothing when the bank
    -- has no room: the stack just stays in your bags.
    local last = job.pending
    if last then
        local id, count, locked = ContainerItem(last.bag, last.slot)
        if locked and job.waits < 20 then
            job.waits = job.waits + 1
            C_Timer.After(0.2, DepositStep)
            return
        end
        job.pending = nil
        local moved
        if last.split then
            moved = id == last.itemID and (count or 0) >= last.before + last.count
        else
            moved = not (id == last.itemID and (count or 0) >= last.count)
        end
        if not moved then
            job.put[last.itemID] = (job.put[last.itemID] or 0) - last.count
            if job.put[last.itemID] <= 0 then job.put[last.itemID] = nil end
            job.full[last.itemID] = true
            if CursorHasItem and CursorHasItem() and ClearCursor then ClearCursor() end
        end
    end
    local busy
    for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4 do
        for slot = 1, ContainerSlots(bag) do
            local itemID, count, locked = ContainerItem(bag, slot)
            local want = itemID and job.wanted[itemID]
            if want and want.left > 0 and not job.full[itemID] then
                if locked then
                    busy = true
                elseif count <= want.left then
                    -- A whole stack: the bank takes it (and tops up its stacks).
                    if BankHasRoom(itemID) then
                        local use = (C_Container and C_Container.UseContainerItem) or _G.UseContainerItem
                        use(bag, slot)
                        job.put[itemID] = (job.put[itemID] or 0) + count
                        want.left = want.left - count
                        job.pending = { bag = bag, slot = slot, itemID = itemID, count = count }
                        job.waits = 0
                        C_Timer.After(0.25, DepositStep)
                        return
                    end
                    job.full[itemID] = true
                else
                    -- Part of a stack: split it straight into a bank slot.
                    local toBag, toSlot = BankSlotFor(itemID, want.left)
                    if toBag then
                        local split = (C_Container and C_Container.SplitContainerItem) or _G.SplitContainerItem
                        local pickup = (C_Container and C_Container.PickupContainerItem) or _G.PickupContainerItem
                        local _, before = ContainerItem(toBag, toSlot)
                        split(bag, slot, want.left)
                        pickup(toBag, toSlot)
                        if CursorHasItem and CursorHasItem() and ClearCursor then ClearCursor() end
                        job.pending = { bag = toBag, slot = toSlot, itemID = itemID, count = want.left,
                            before = before or 0, split = true }
                        job.put[itemID] = (job.put[itemID] or 0) + want.left
                        want.left = 0
                        job.waits = 0
                        C_Timer.After(0.3, DepositStep)
                        return
                    end
                    job.full[itemID] = true
                end
            end
        end
    end
    if busy and job.waits < 20 then
        job.waits = job.waits + 1
        C_Timer.After(0.2, DepositStep)
        return
    end
    FinishDepositJob()
end

-- The bank closed (however the game says so): its windows close with it.
function OnBankClosed()
    bankWindowOpen = false
    bankTakenThisVisit = {}
    if itemPrompt and itemPrompt.spec and (itemPrompt.spec.kind == "take" or itemPrompt.spec.kind == "put") then
        HideItemPrompt()
    end
end

-- Newer clients also report closing a bank or mailbox as an "interaction"
-- ending; some only that way.
local function InteractionType(name, fallback)
    return Enum and Enum.PlayerInteractionType and Enum.PlayerInteractionType[name] or fallback
end

bankWatcher = CreateFrame("Frame")
pcall(bankWatcher.RegisterEvent, bankWatcher, "BANKFRAME_OPENED")
pcall(bankWatcher.RegisterEvent, bankWatcher, "BANKFRAME_CLOSED")
pcall(bankWatcher.RegisterEvent, bankWatcher, "PLAYER_INTERACTION_MANAGER_FRAME_HIDE")
bankWatcher:SetScript("OnEvent", function(_, event, kind)
    if event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" then
        if kind == InteractionType("Banker", 8) then OnBankClosed() end
        if kind == InteractionType("MailInfo", 17) then Safe("mail", OnMailboxClosed)() end
        return
    end
    if event == "BANKFRAME_CLOSED" then
        OnBankClosed()
        return
    end
    bankWindowOpen = true
    bankTakenThisVisit = {}
    -- The bank's contents can take a moment to arrive.
    C_Timer.After(0.4, function()
        if bankWindowOpen then Safe("bank", OfferBankWithdrawals)() end
    end)
end)

-- Send to your other characters ---------------------------------------------------
-- At a mailbox, BarTab offers to mail your other characters (same realm and
-- faction) what their bars are short of and you have spare: ore for the
-- blacksmith, leather for the leatherworker. Their needs come from their bars
-- and their last saved bags and bank; "spare" is what's left after your own
-- bars' goals. settings.mailSend: "ask" (default) or "off". /bartab mail
-- asks again while the mailbox is open. Sent items are remembered until that
-- character next logs in, so they aren't offered twice.
MAIL_MODES = {
    { key = "ask", name = "Offer to mail what others need" },
    { key = "off", name = "Off (mail by hand)" },
}
MAIL_ATTACHMENTS = ATTACHMENTS_MAX_SEND or 12
MAIL_SUBJECT = "BarTab: materials"
mailJob = nil
mailboxOpen = false


-- item ID -> total of the goals of a bar list's active, non-crate bars.
-- What a list of bars needs: { [itemID] = count }, { [itemID] = name }.
-- A recipe's ingredients without a bar of their own count too (the Linen
-- Cloth a Copper Mace takes when only its Copper Bar is tracked), sized for
-- the crafts its bars plan; vendor-bought ones (thread) don't.
-- skip: { [recipeID] = true } recipes to leave out. Also returns sources:
-- { [itemID] = { [recipeID] = true } }, the recipes each need comes from.
function BarNeeds(list, skip)
    local needs, names, recipes, sources = {}, {}, {}, {}
    local function From(id, recipeID)
        if not recipeID then return end
        sources[id] = sources[id] or {}
        sources[id][recipeID] = true
    end
    for _, item in pairs(list or {}) do
        if not item.container and not item.inactive and not item.altNeed and not item.virtual and item.goal and item.goal > 0
            and not (skip and item.recipeID and skip[item.recipeID]) then
            local id = ItemIDFor(item)
            if id then
                needs[id] = (needs[id] or 0) + item.goal
                names[id] = item.name
                From(id, item.recipeID)
            end
            if item.recipeID and not IsOutputBar(item) then
                local recipe = recipes[item.recipeID] or { planned = 1, tracked = {} }
                recipes[item.recipeID] = recipe
                recipe.tracked[string.lower(item.name)] = true
                local perCraft = GetReagentQuantity(item.recipeID, item.name)
                if perCraft and perCraft > 0 then
                    recipe.planned = math.max(recipe.planned, math.ceil(item.goal / perCraft))
                end
            end
        end
    end
    for recipeID, recipe in pairs(recipes) do
        local ok, reagents = pcall(GetRecipeReagents, recipeID)
        for _, reagent in ipairs((ok and reagents) or {}) do
            if reagent.itemID and not recipe.tracked[string.lower(reagent.name)]
                and not IsVendorMaterial({ name = reagent.name, itemID = reagent.itemID }) then
                needs[reagent.itemID] = (needs[reagent.itemID] or 0) + reagent.need * recipe.planned
                names[reagent.itemID] = names[reagent.itemID] or reagent.name
                From(reagent.itemID, recipeID)
            end
        end
    end
    return needs, names, sources
end

-- What your other characters' bars are short of (same realm and faction):
-- { { to = "[Alt]", character = key, itemID, name, short }, ... }, from
-- their bars and last saved bags and bank, less what you've mailed them.
function AltShortfalls()
    local me = CharacterKey()
    local myRealm = me:match("%-(.*)$")
    local myFaction = UnitFactionGroup and UnitFactionGroup("player")
    settings.mailed = settings.mailed or {}
    local list = {}
    local characters = (BarTabDB and BarTabDB.characters) or {}
    local keys = {}
    for key in pairs(characters) do keys[#keys + 1] = key end
    table.sort(keys)
    for _, key in ipairs(keys) do
        local realm = key:match("%-(.*)$")
        local snapshot = settings.inventory and settings.inventory[key]
        -- settings.altShopSkip[character]: .all, or recipes not to shop for.
        local skip = settings.altShopSkip and settings.altShopSkip[key]
        if key ~= me and realm == myRealm and snapshot and not (skip and skip.all)
            and not (snapshot.faction and myFaction and snapshot.faction ~= myFaction) then
            -- Mail sent since they last logged in still counts as theirs.
            local mailed = settings.mailed[key]
            if mailed and snapshot.updated and mailed.time and snapshot.updated > mailed.time then
                settings.mailed[key], mailed = nil, nil
            end
            local function Has(id)
                return ((snapshot.bags or {})[id] or 0) + ((snapshot.bank or {})[id] or 0)
                    + ((mailed and mailed.items[id]) or 0)
            end
            local needs, names, sources = BarNeeds(characters[key], skip and skip.recipes)
            local direct, byID = {}, {}
            for id, need in pairs(needs) do
                local short = need - Has(id)
                if short > 0 then
                    local entry = { to = CharacterName(key), character = key, itemID = id,
                        name = names[id] or GetItemNameByID(id) or ("item " .. id), short = short,
                        recipes = sources[id] }
                    list[#list + 1] = entry
                    direct[#direct + 1] = entry
                    byID[id] = entry
                end
            end
            -- What they could make it from with their own recipes, one step
            -- down: Copper Ore for Ein, who's short of Copper Bar and can
            -- smelt. (Sending the material itself counts against this.)
            local producers = settings.producers and settings.producers[key]
            for _, entry in ipairs(producers and direct or {}) do
                local producer = producers[entry.itemID]
                if producer and producer.recipeID then
                    local qty = math.max(1, producer.qty or 1)
                    local crafts = math.ceil(entry.short / qty)
                    local okReagents, reagents = pcall(GetRecipeReagents, producer.recipeID)
                    for _, reagent in ipairs((okReagents and reagents) or {}) do
                        if reagent.itemID and reagent.itemID ~= entry.itemID
                            and not IsVendorMaterial({ name = reagent.name, itemID = reagent.itemID }) then
                            local have = Has(reagent.itemID)
                            local short = reagent.need * crafts - have
                            if short > 0 then
                                local existing = byID[reagent.itemID]
                                if existing then
                                    existing.short = existing.short + short
                                else
                                    local made = { to = CharacterName(key), character = key, itemID = reagent.itemID,
                                        name = reagent.name, short = short, recipes = entry.recipes,
                                        via = { itemID = entry.itemID, name = entry.name, short = entry.short,
                                            qty = qty, need = reagent.need, have = have } }
                                    list[#list + 1] = made
                                    byID[reagent.itemID] = made
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    return list
end

-- { { to = "[Alt]", character = key, itemID, name, count }, ... }
-- allSpare: send all you have spare of each, not just what's short (the
-- rest goes to the first character who needs it).
-- What this character keeps for itself: { [itemID] = count }, its bars'
-- needs (every ingredient of its tracked recipes) and what it would make
-- its own short materials from (Copper Ore for the Copper Bar its
-- Blacksmithing needs, when it can smelt).
function MyKeepCounts(scan)
    scan = scan or ScanBags()
    local myNeeds = BarNeeds(trackedItems)
    local mine = settings.producers and settings.producers[CharacterKey()]
    if mine then
        local extra = {}
        for id, need in pairs(myNeeds) do
            local short = need - (scan.byID[id] or 0)
            local producer = short > 0 and mine[id]
            if producer and producer.recipeID then
                local crafts = math.ceil(short / math.max(1, producer.qty or 1))
                local okReagents, reagents = pcall(GetRecipeReagents, producer.recipeID)
                for _, reagent in ipairs((okReagents and reagents) or {}) do
                    if reagent.itemID and reagent.itemID ~= id then
                        extra[reagent.itemID] = (extra[reagent.itemID] or 0) + reagent.need * crafts
                    end
                end
            end
        end
        for id, count in pairs(extra) do myNeeds[id] = (myNeeds[id] or 0) + count end
    end
    return myNeeds
end

function FindMailSends(allSpare)
    local scan = ScanBags()
    local myNeeds = MyKeepCounts(scan)
    local spare = {}
    for id, count in pairs(scan.byID) do
        -- (Soulbound stacks can't be mailed, so they don't count as spare.)
        local left = math.min(count - (myNeeds[id] or 0), MailableCount(id))
        if left > 0 then spare[id] = left end
    end
    local sends, sent = {}, {}   -- sent: character -> itemID -> count
    for _, need in ipairs(AltShortfalls()) do
        local short = need.short
        -- Ore for bars they can smelt: only for the bars you aren't sending.
        if need.via then
            local bars = (sent[need.character] or {})[need.via.itemID] or 0
            local stillShort = need.via.short - bars
            short = stillShort > 0
                and math.min(short, math.ceil(stillShort / need.via.qty) * need.via.need - need.via.have) or 0
        end
        if short > 0 and (spare[need.itemID] or 0) > 0 then
            local count = math.min(short, spare[need.itemID])
            spare[need.itemID] = spare[need.itemID] - count
            sent[need.character] = sent[need.character] or {}
            sent[need.character][need.itemID] = (sent[need.character][need.itemID] or 0) + count
            sends[#sends + 1] = { to = need.to, character = need.character, itemID = need.itemID,
                name = need.name, count = count }
        end
    end
    -- All you have spare: the extra shared out evenly between everyone
    -- getting that item (5 Linen Cloth for two who need 1 each: 3 and 2),
    -- not all to the first.
    if allSpare then
        local byItem = {}
        for _, send in ipairs(sends) do
            byItem[send.itemID] = byItem[send.itemID] or {}
            table.insert(byItem[send.itemID], send)
        end
        for itemID, list in pairs(byItem) do
            local left = spare[itemID] or 0
            local each, extra = math.floor(left / #list), left % #list
            for index, send in ipairs(list) do
                send.count = send.count + each + (index <= extra and 1 or 0)
            end
            spare[itemID] = 0
        end
    end
    -- Recipe items you carry that another character could learn (has the
    -- profession, doesn't know it): "Pattern: Red Woolen Boots to Shadowpope".
    local okRecipes, recipeSends = pcall(RecipeItemSends, scan)
    for _, send in ipairs((okRecipes and recipeSends) or {}) do sends[#sends + 1] = send end
    -- Crafted greens for your enchanter to disenchant.
    local okDE, deSends = pcall(DisenchantSends)
    for _, send in ipairs((okDE and deSends) or {}) do sends[#sends + 1] = send end
    -- Materials nobody's bars use, for your bank character.
    local okBank, bankSends = pcall(BankAltSends, sends)
    for _, send in ipairs((okBank and bankSends) or {}) do sends[#sends + 1] = send end
    -- What your other characters asked for (/bartab ask): even what your own
    -- bars would keep. Merged with a send of the same item to them.
    local okAsk, askSends = pcall(RequestSends, scan)
    for _, ask in ipairs((okAsk and askSends) or {}) do
        local merged = false
        for _, send in ipairs(sends) do
            if send.character == ask.character and send.itemID == ask.itemID and not send.note then
                send.count = math.max(send.count, ask.count)
                send.note = "asked"
                merged = true
            end
        end
        if not merged then sends[#sends + 1] = ask end
    end
    -- What you made because another character asked (/bartab request).
    local okCraft, craftSends = pcall(CraftRequestSends, scan)
    for _, send in ipairs((okCraft and craftSends) or {}) do sends[#sends + 1] = send end
    table.sort(sends, function(a, b)
        if a.to ~= b.to then return a.to < b.to end
        return a.name < b.name
    end)
    return sends
end

-- Crafts for your enchanter ------------------------------------------------------
-- At a mailbox: gear you made with your recipes, uncommon (green) or better,
-- that no bar uses, goes to your character with Enchanting to disenchant.
-- (Selling leaves these out unless you ask; see FindVendorSales.)
-- settings.enchanter: a character key, "none", or nil for the first of
-- your characters (same realm and faction) seen with Enchanting.
-- CharSetting("mailDisenchant") ~= false: this character sends them.
DISENCHANT_CLASSES = {
    [(Enum and Enum.ItemClass and Enum.ItemClass.Weapon) or 2] = true,
    [(Enum and Enum.ItemClass and Enum.ItemClass.Armor) or 4] = true,
}

-- Your characters with Enchanting on this realm and faction, sorted.
function EnchanterCharacters()
    local me = CharacterKey()
    local myRealm = me:match("%-(.*)$")
    local myFaction = UnitFactionGroup and UnitFactionGroup("player")
    local list = {}
    for key, index in pairs(settings.recipeIndex or {}) do
        local snapshot = settings.inventory and settings.inventory[key]
        if key:match("%-(.*)$") == myRealm
            and not (snapshot and snapshot.faction and myFaction and snapshot.faction ~= myFaction) then
            for _, entry in pairs(index) do
                if entry.profession == "Enchanting" then
                    list[#list + 1] = key
                    break
                end
            end
        end
    end
    table.sort(list)
    return list
end

-- The character key crafts go to, or nil.
function EnchanterCharacter()
    local choice = settings.enchanter
    if choice == "none" then return nil end
    local list = EnchanterCharacters()
    for _, key in ipairs(list) do
        if key == choice then return key end
    end
    return list[1]
end

function DisenchantSends()
    local list = {}
    if CharSetting("mailDisenchant") == false and not offerForced then return list end
    local enchanter = EnchanterCharacter()
    local me = CharacterKey()
    if not enchanter or enchanter == me then return list end
    local mine = settings.producers and settings.producers[me]
    if not mine then return list end
    local ids, names = ItemsToKeep()
    local found = {}
    for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4 do
        for slot = 1, ContainerSlots(bag) do
            local ok, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
            local itemID = ok and type(info) == "table" and info.itemID
            if itemID and mine[itemID] and not ids[itemID] and not info.isBound then
                if found[itemID] then
                    found[itemID].count = found[itemID].count + (info.stackCount or 1)
                    found[itemID].max = found[itemID].count
                else
                    local quality, classID = ItemQualityAndClass(itemID)
                    local name = GetItemNameByID(itemID) or mine[itemID].name
                    if quality and quality >= 2 and DISENCHANT_CLASSES[classID]
                        and name and not names[string.lower(name)] then
                        found[itemID] = { to = CharacterName(enchanter), character = enchanter, itemID = itemID,
                            name = name, count = info.stackCount or 1, max = info.stackCount or 1,
                            note = "to disenchant", kind = "disenchant" }
                        list[#list + 1] = found[itemID]
                    else
                        ids[itemID] = true
                    end
                end
            end
        end
    end
    return list
end

-- Your bank character ------------------------------------------------------------
-- settings.bankAlt: a character key (same realm and faction), or nil. At a
-- mailbox, crafting materials (ore, herbs, cloth, leather, parts) that none
-- of your characters' bars use go to them, like putting them away at the bank.
-- What any character needs stays out: those go to that character instead.
-- CharSetting("mailBankAlt") ~= false: this character sends them.

-- Your characters on this realm and faction, this one included, sorted.
function RealmCharacters()
    local list = OtherCharacters()
    list[#list + 1] = CharacterKey()
    table.sort(list)
    return list
end

function BankAltCharacter()
    local choice = settings.bankAlt
    if not choice then return nil end
    for _, key in ipairs(RealmCharacters()) do
        if key == choice then return key end
    end
    return nil
end

-- sends: what's already going out, so nothing is offered twice.
function BankAltSends(sends)
    local list = {}
    if CharSetting("mailBankAlt") == false and not offerForced then return list end
    local bankAlt = BankAltCharacter()
    if not bankAlt or bankAlt == CharacterKey() then return list end
    local going = {}
    for _, send in ipairs(sends or {}) do going[send.itemID] = true end
    local kept = DepositKept()
    for _, entry in ipairs(FindBankDeposits()) do
        -- Only what can be mailed: soulbound stacks (Demonic Rune) stay.
        local mailable = math.min(entry.count or 0, MailableCount(entry.itemID))
        if not going[entry.itemID] and not kept[entry.itemID] and mailable > 0 then
            list[#list + 1] = { to = CharacterName(bankAlt), character = bankAlt, itemID = entry.itemID,
                name = entry.name, count = mailable, max = mailable, note = "for the bank", kind = "bank" }
        end
    end
    return list
end

-- At the bank (CharSetting("bankAltFromBank"), off by default): what your
-- bank holds that nobody's bars use is offered to take out, to mail to your
-- bank character. Unticked items stay in the bank next time:
-- settings.bankAltKeep[character][itemID].
function BankAltFromBankOn()
    if not offerForced then
        if CharSetting("bankAltFromBank") ~= true then return false end
        if CharSetting("mailBankAlt") == false or (CharSetting("mailSend") or "ask") == "off" then return false end
    end
    local bankAlt = BankAltCharacter()
    return bankAlt ~= nil and bankAlt ~= CharacterKey()
end

function BankAltKept()
    settings.bankAltKeep = settings.bankAltKeep or {}
    local key = CharacterKey()
    settings.bankAltKeep[key] = settings.bankAltKeep[key] or {}
    return settings.bankAltKeep[key]
end

-- { { name, itemID, count, forAlts, forBank = true } }
function FindBankAltBankItems()
    local list = {}
    if not BankAltFromBankOn() then return list end
    local bankAlt = BankAltCharacter()
    local ids, names = MaterialsInUse()
    local found = {}
    for _, bag in ipairs(BankContainers()) do
        for slot = 1, ContainerSlots(bag) do
            local itemID, count = ContainerItem(bag, slot)
            if itemID and not ids[itemID] then
                if found[itemID] then
                    found[itemID].count = found[itemID].count + count
                elseif IsCraftingMaterial(itemID) then
                    local name = GetItemNameByID(itemID)
                    if name and not names[string.lower(name)]
                        and not IsVendorMaterial({ itemID = itemID, name = name }) then
                        found[itemID] = { name = name, itemID = itemID, count = count,
                            forAlts = CharacterName(bankAlt) .. " (for the bank)", forBank = true }
                        list[#list + 1] = found[itemID]
                    else
                        ids[itemID] = true
                    end
                end
            end
        end
    end
    for itemID, use in pairs(BankRecipeItems()) do
        if use == "nobody" and not found[itemID] then
            local name = GetItemNameByID(itemID)
            if name then
                found[itemID] = { name = name, itemID = itemID, count = BankItemCounts()[itemID] or 1,
                    forAlts = CharacterName(bankAlt) .. " (for the bank; no one can learn it)", forBank = true }
                list[#list + 1] = found[itemID]
            end
        end
    end
    table.sort(list, function(a, b) return a.name < b.name end)
    return list
end

-- Whether a character knows a recipe, from what BarTab saw last time its
-- profession was open.
function CharacterKnowsRecipe(character, recipeID, entry)
    if entry and entry.learned then return true end
    for _, producer in pairs((settings.producers and settings.producers[character]) or {}) do
        if producer.recipeID == recipeID then return true end
    end
    return false
end

-- A recipe item in your bags that can be mailed (not soulbound).
local function RecipeItemSlots()
    local found = {}
    for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4 do
        for slot = 1, ContainerSlots(bag) do
            local ok, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
            if ok and type(info) == "table" and info.itemID and not info.isBound then
                found[info.itemID] = true
            end
        end
    end
    return found
end

-- Who a recipe item (Pattern:, Plans:...) is for, from what BarTab saw of
-- each character's professions: "me" (you could learn it), a character key
-- (another of yours, same realm and faction, could learn it and holds no
-- copy), "held" (one who could already has a copy), "nobody" (none of
-- your characters can learn it), or nil (not a recipe item).
function RecipeItemUse(itemID, itemName)
    itemName = itemName or GetItemNameByID(itemID)
    if not itemName then return nil end
    local rest
    for _, prefix in ipairs(RECIPE_ITEM_PREFIXES) do
        rest = itemName:match("^" .. prefix .. ":%s*(.+)$")
        if rest then break end
    end
    if not rest then return nil end
    local wanted = string.lower(rest)
    local me = CharacterKey()
    local mine = settings.recipeIndex and settings.recipeIndex[me] and settings.recipeIndex[me][wanted]
    if mine and not CharacterKnowsRecipe(me, mine.recipeID, mine) then return "me" end
    local myRealm = me:match("%-(.*)$")
    local myFaction = UnitFactionGroup and UnitFactionGroup("player")
    local keys = {}
    for key in pairs(settings.recipeIndex or {}) do keys[#keys + 1] = key end
    table.sort(keys)
    local held = false
    for _, key in ipairs(keys) do
        local snapshot = settings.inventory and settings.inventory[key]
        local skip = settings.altShopSkip and settings.altShopSkip[key]
        local entry = settings.recipeIndex[key][wanted]
        if key ~= me and key:match("%-(.*)$") == myRealm and snapshot and entry
            and not (skip and skip.all)
            and not (snapshot.faction and myFaction and snapshot.faction ~= myFaction)
            and not CharacterKnowsRecipe(key, entry.recipeID, entry) then
            local mailed = settings.mailed and settings.mailed[key]
            if (mailed and mailed.items and mailed.items[itemID])
                or (snapshot.bags or {})[itemID] or (snapshot.bank or {})[itemID] then
                held = true
            else
                return key
            end
        end
    end
    return held and "held" or "nobody"
end

-- Recipe items in your bags, mailable (not soulbound): to a character who
-- can learn it, or, when none of yours can, to your bank character.
function RecipeItemSends(scan)
    local list = {}
    if not (C_Container and C_Container.GetContainerItemInfo) then return list end
    local bankAlt = BankAltCharacter()
    local toBank = bankAlt and bankAlt ~= CharacterKey()
        and (CharSetting("mailBankAlt") ~= false or offerForced)
    for itemID in pairs(RecipeItemSlots()) do
        local itemName = GetItemNameByID(itemID)
        local use = RecipeItemUse(itemID, itemName)
        if use == "nobody" then
            if toBank then
                list[#list + 1] = { to = CharacterName(bankAlt), character = bankAlt, itemID = itemID,
                    name = itemName, count = CountWhere(itemID, false, false), note = "no one can learn it",
                    kind = "bank" }
            end
        elseif use and use ~= "me" and use ~= "held" then
            list[#list + 1] = { to = CharacterName(use), character = use, itemID = itemID,
                name = itemName, count = 1, note = "to learn" }
        end
    end
    return list
end

-- Recipe items in your bank (not soulbound): { itemID = use } as RecipeItemUse says.
function BankRecipeItems()
    local found = {}
    if not (C_Container and C_Container.GetContainerItemInfo) then return found end
    for _, bag in ipairs(BankContainers()) do
        for slot = 1, ContainerSlots(bag) do
            local ok, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
            if ok and type(info) == "table" and info.itemID and not info.isBound and found[info.itemID] == nil then
                local use = RecipeItemUse(info.itemID)
                found[info.itemID] = use or false
            end
        end
    end
    return found
end

-- Soulbound recipe items in your bags that you can't learn (no such
-- profession, or you know it already): only good for a vendor.
function UselessBoundRecipes()
    local list, seen = {}, {}
    if not (C_Container and C_Container.GetContainerItemInfo) then return list end
    for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4 do
        for slot = 1, ContainerSlots(bag) do
            local ok, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
            local itemID = ok and type(info) == "table" and info.itemID
            if itemID and info.isBound and not seen[itemID] then
                seen[itemID] = true
                local name = GetItemNameByID(itemID)
                local use = RecipeItemUse(itemID, name)
                local price = VendorSellPrice(itemID) or 0
                if use and use ~= "me" and price > 0 then
                    list[#list + 1] = { name = name, itemID = itemID, count = CountWhere(itemID, false, false),
                        price = price, note = "soulbound recipe you can't learn" }
                end
            end
        end
    end
    return list
end

function DescribeMailSends(sends)
    local lines = {}
    for _, send in ipairs(sends) do
        lines[#lines + 1] = ("%d %s to %s"):format(send.count, send.name, send.to)
    end
    return table.concat(lines, "\n")
end

-- Sending: one recipient at a time, a stack per step (each attach locks the
-- slot for a moment), up to 12 attachments a letter; BarTab fills in the
-- name and subject and you click Send; the next letter follows once the
-- game says it went.
-- inClick: called from your own click or key press, which is the only time
-- the game lets an addon send mail. With settings.mailAutoSend, the first
-- letter is then filled and sent at once.
function SendMailNow(sends, inClick)
    if mailJob then return end
    CraftLog("mailing: " .. DescribeMailSends(sends):gsub("\n", "; "))
    if not ClickSendMailItemButton then
        Print("Couldn't reach the mail window.")
        return
    end
    for i = 1, MAIL_ATTACHMENTS do
        if GetSendMailItem and GetSendMailItem(i) then
            Print("Clear the items already attached to your letter first, then type /bartab mail.")
            return
        end
    end
    if MailFrameTab2 and MailFrameTab2.Click and not (SendMailFrame and SendMailFrame:IsShown()) then
        MailFrameTab2:Click()
    end
    -- Letters: per recipient, items in order.
    local letters, byTo = {}, {}
    for _, send in ipairs(sends) do
        send.left = send.count
        if not byTo[send.to] then
            byTo[send.to] = { to = send.to, character = send.character, items = {} }
            letters[#letters + 1] = byTo[send.to]
        end
        table.insert(byTo[send.to].items, send)
    end
    mailJob = { letters = letters, index = 1, attached = 0, sent = {}, waits = 0 }
    if inClick and settings.mailAutoSend then
        RunMailNow()
    else
        C_Timer.After(0.2, MailStep)
    end
end

-- The next mail step: straight away while inside your click (so the letter
-- can go out in it), otherwise after a short wait.
function MailLater(job, delay)
    if job.sync then
        job.again = true
    else
        C_Timer.After(delay, MailStep)
    end
end

-- Fill (and send, if it's ready) the current letter inside your click.
function RunMailNow()
    local job = mailJob
    if not job then return end
    job.sync = true
    for _ = 1, 60 do
        job.again = nil
        MailStep()
        if not (mailJob == job and job.sync and job.again) then break end
    end
    if mailJob == job and job.sync then
        local pending = job.again
        job.sync = nil
        if pending then C_Timer.After(0.2, MailStep) end
    end
end

-- Sends the filled-in letter, if all its items are attached. Only works
-- inside your own click or key press.
function TrySendLetter()
    local job = mailJob
    if not (job and job.waitingSend and job.letter and SendMail) then return false end
    local attached = 0
    for i = 1, MAIL_ATTACHMENTS do
        if GetSendMailItem and GetSendMailItem(i) then attached = attached + 1 end
    end
    if attached < job.attached then return false end
    CraftLog("SendMail to " .. tostring(job.letter.address))
    SendMail(job.letter.address, MAIL_SUBJECT, "")
    return true
end

-- The craft-next key (and /bartab craft) at an open mailbox, with one-press
-- mail on: sends the letter that's ready, or mails what the prompt has ticked.
-- Mailing only starts from BarTab's mail prompt (the key then sends what's
-- ticked in it); with no prompt showing, the key crafts as usual. A letter
-- that has stalled (emptied, or nothing happening for a while) is given up,
-- so the key goes back to crafting.
function MailKeyPress()
    if not (mailboxOpen and settings.mailAutoSend) then return false end
    local job = mailJob
    if job then
        if TrySendLetter() then return true end
        local attached = 0
        for i = 1, MAIL_ATTACHMENTS do
            if GetSendMailItem and GetSendMailItem(i) then attached = attached + 1 end
        end
        local now = GetTime and GetTime() or 0
        local emptied = job.waitingSend and job.attached > 0 and attached == 0
        local idle = job.lastStep and now - job.lastStep > 8
        if emptied or idle then
            local to = job.letter and job.letter.to
            FinishMailJob(("Stopped mailing%s: the letter %s. Type /bartab mail to try again."):format(
                to and (" to " .. to) or "", emptied and "was emptied" or "wasn't going anywhere"))
            return false
        end
        Print("The letter isn't ready yet; press again in a moment.")
        return true
    end
    if mailPrompt and mailPrompt:IsShown() then
        AcceptMailPrompt()
        return true
    end
    return false
end

function FinishMailJob(problem)
    local job = mailJob
    mailJob = nil
    if not job then return end
    if #job.sent > 0 then Print("Mailed " .. table.concat(job.sent, "; ") .. ".") end
    if job.missing then Print("Couldn't find " .. JoinNames(job.missing, 6) .. " in your bags to attach.") end
    if problem then Print(problem) end
end

function MailStep()
    local job = mailJob
    if not job then return end
    job.lastStep = GetTime and GetTime() or 0
    if not mailboxOpen then
        FinishMailJob("The mailbox closed before BarTab finished.")
        return
    end
    if job.waitingSend then return end -- MAIL_SEND_SUCCESS / MAIL_FAILED moves on
    local letter = job.letters[job.index]
    if not letter then
        FinishMailJob()
        return
    end
    -- The next item that still needs attaching.
    local send
    for _, item in ipairs(letter.items) do
        if item.left > 0 then send = item break end
    end
    if send and job.attached < MAIL_ATTACHMENTS then
        if CursorHasItem and CursorHasItem() then
            FinishMailJob("Put down what's on your cursor, then type /bartab mail.")
            return
        end
        -- A stack of it in your bags that isn't mid-move.
        -- Every bag you carry, the reagent bag included (herbs and leather
        -- often sit there).
        -- One attachment per item where possible (postage is per item):
        -- a stack of exactly what's left goes in whole; else the smallest
        -- bigger stack is split; else stacks are merged first; else the
        -- biggest goes in whole and the rest follows.
        local fromBag, fromSlot, stack, busy
        local exact, bigger, largest, stacks = nil, nil, nil, {}
        for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4 do
            for slot = 1, ContainerSlots(bag) do
                local itemID, count, locked = ContainerItem(bag, slot)
                -- A soulbound copy can't be mailed; another copy might.
                if itemID == send.itemID and not ContainerItemBound(bag, slot) then
                    if locked then busy = true
                    else
                        local entry = { bag = bag, slot = slot, count = count }
                        stacks[#stacks + 1] = entry
                        if count == send.left and not exact then exact = entry end
                        if count > send.left and (not bigger or count < bigger.count) then bigger = entry end
                        if not largest or count > largest.count then largest = entry end
                    end
                end
            end
        end
        -- Just split some off into another slot: wait for it to land.
        if job.staged and not exact and busy and (job.stageWaits or 0) < 10 then
            job.stageWaits = (job.stageWaits or 0) + 1
            job.sync = nil
            C_Timer.After(0.3, MailStep)
            return
        end
        if not exact and not bigger and #stacks >= 2 and not busy and (job.merges or 0) < 6 then
            local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
            local maxStack = getInfo and select(8, getInfo(send.itemID)) or 1
            if (tonumber(maxStack) or 1) > largest.count then
                local other
                for _, entry in ipairs(stacks) do
                    if entry ~= largest and (not other or entry.count < other.count) then other = entry end
                end
                CraftLog(("mail: merging %d %s (bag %d slot %d) onto %d (bag %d slot %d)"):format(other.count,
                    tostring(send.name), other.bag, other.slot, largest.count, largest.bag, largest.slot))
                local pickupItem = (C_Container and C_Container.PickupContainerItem) or _G.PickupContainerItem
                pickupItem(other.bag, other.slot)
                pickupItem(largest.bag, largest.slot)
                if CursorHasItem and CursorHasItem() and ClearCursor then ClearCursor() end
                job.merges = (job.merges or 0) + 1
                job.sync = nil
                C_Timer.After(0.4, MailStep)
                return
            end
        end
        local pick = exact or bigger or largest
        if pick then fromBag, fromSlot, stack = pick.bag, pick.slot, pick.count end
        job.stageWaits = nil
        if not fromBag then
            if busy and job.waits < 20 then
                job.waits = job.waits + 1
                -- A stack still locked: carry on after a wait, outside the click.
                if job.sync then
                    job.sync = nil
                    C_Timer.After(0.2, MailStep)
                    return
                end
            else
                if (send.sentNow or 0) == 0 and send.left == send.count then
                    job.missing = job.missing or {}
                    job.missing[#job.missing + 1] = send.name
                end
                send.left = 0 -- none left to send
            end
            MailLater(job, 0.2)
            return
        end
        job.waits = 0
        local pickup = (C_Container and C_Container.PickupContainerItem) or _G.PickupContainerItem
        local split = (C_Container and C_Container.SplitContainerItem) or _G.SplitContainerItem
        local amount = math.min(stack, send.left)
        -- Splitting a stack straight into a letter puts the whole stack in
        -- (any bag), so split into an empty slot of a regular bag first; the
        -- next step then sends that stack whole.
        local regularBags = NUM_BAG_SLOTS or 4
        if amount < stack then
            local emptyBag, emptySlot
            for bag = 0, regularBags do
                for slot = 1, ContainerSlots(bag) do
                    if not ContainerItem(bag, slot) then emptyBag, emptySlot = bag, slot break end
                end
                if emptyBag then break end
            end
            if emptyBag and not job.staged then
                CraftLog(("mail: splitting %d %s from bag %d slot %d into bag %d slot %d first"):format(
                    amount, tostring(send.name), fromBag, fromSlot, emptyBag, emptySlot))
                split(fromBag, fromSlot, amount)
                pickup(emptyBag, emptySlot)
                if CursorHasItem and CursorHasItem() and ClearCursor then ClearCursor() end
                job.staged = true
                job.sync = nil
                C_Timer.After(0.4, MailStep)
                return
            end
        end
        job.staged = nil
        if amount < stack then split(fromBag, fromSlot, amount) else pickup(fromBag, fromSlot) end
        job.attached = job.attached + 1
        CraftLog(("mail to %s: slot %d gets %d %s (bag %d slot %d holds %d; %s)"):format(tostring(letter.to),
            job.attached, amount, tostring(send.name), fromBag, fromSlot, stack, amount < stack and "split" or "whole stack"))
        ClickSendMailItemButton(job.attached)
        if GetSendMailItem then
            local _, _, _, attachedCount = GetSendMailItem(job.attached)
            CraftLog("  the letter's slot now holds " .. tostring(attachedCount))
            -- More went in than meant (the whole stack, not the part split
            -- off): take it back out and try again in a moment.
            if tonumber(attachedCount) and attachedCount > amount then
                CraftLog("  too many; taking it back out")
                ClickSendMailItemButton(job.attached, true)
                if CursorHasItem and CursorHasItem() and ClearCursor then ClearCursor() end
                job.attached = job.attached - 1
                job.splitRetries = (job.splitRetries or 0) + 1
                if job.splitRetries > 3 then
                    FinishMailJob("Couldn't split " .. tostring(send.name) .. " for the letter: BarTab needs an empty slot in a"
                        .. " regular bag (not the reagent bag) to split " .. amount .. " into. Free one, or split them off"
                        .. " yourself, and type /bartab mail.")
                    return
                end
                job.sync = nil
                C_Timer.After(0.5, MailStep)
                return
            end
        end
        if CursorHasItem and CursorHasItem() and ClearCursor then ClearCursor() end
        send.left = send.left - amount
        send.sentNow = (send.sentNow or 0) + amount
        MailLater(job, 0.3)
        return
    end
    if job.attached == 0 then
        -- Nothing could be attached for this one: next recipient.
        job.index = job.index + 1
        MailLater(job, 0.1)
        return
    end
    -- Postage.
    local price = GetSendMailPrice and GetSendMailPrice() or 0
    if GetMoney and GetMoney() < price then
        FinishMailJob("Not enough money for the postage (" .. MoneyText(price) .. "); the items are still attached.")
        return
    end
    job.waitingSend = true
    job.letter = letter
    letter.postage = price
    -- Fill in the letter and let you click Send (the game only sends mail
    -- from your own click); the next letter follows once it's gone.
    local nameBox = _G.SendMailNameEditBox or (SendMailFrame and SendMailFrame.SendMailNameEditBox)
    local subjectBox = _G.SendMailSubjectEditBox or (SendMailFrame and SendMailFrame.SendMailSubjectEditBox)
    local bodyBox = _G.SendMailBodyEditBox or (SendMailFrame and SendMailFrame.SendMailBodyEditBox)
    -- WoW Forever names have a surname ("[Alt] [Surname]"); address the full
    -- name when BarTab has seen it, so it can't reach someone else's [Alt].
    -- If the game turns that down, the first name is tried next.
    local snapshot = settings.inventory and settings.inventory[letter.character]
    local fullName = snapshot and snapshot.fullName
    letter.address = letter.address or ((fullName and fullName ~= letter.to) and fullName or letter.to)
    if nameBox and nameBox.SetText then nameBox:SetText(letter.address) end
    if subjectBox and subjectBox.SetText then subjectBox:SetText(MAIL_SUBJECT) end
    -- No body text: a letter with text can't be deleted in one click once emptied.
    if bodyBox and bodyBox.SetText then bodyBox:SetText("") end
    if SendMailFrame_Update then pcall(SendMailFrame_Update) end
    -- The mail window puts the cursor in the name box, which would swallow
    -- the craft key that sends the letter: take it out.
    if settings.mailAutoSend then
        for _, box in ipairs({ nameBox, subjectBox, bodyBox }) do
            if box and box.ClearFocus then box:ClearFocus() end
        end
        local focus = GetCurrentKeyBoardFocus and GetCurrentKeyBoardFocus()
        if focus and focus.ClearFocus then focus:ClearFocus() end
    end
    local left = #job.letters - job.index
    local more = left > 0 and (" (" .. left .. " more to follow)") or ""
    if job.sync and TrySendLetter() then
        Print(("Sending to %s%s."):format(letter.address, more))
        return
    end
    Print(("Letter to %s is ready: %s%s."):format(letter.address,
        settings.mailAutoSend and "press your BarTab craft key or click Send" or "click Send", more))
end

function OnMailSent(success)
    CraftLog("mail " .. (success and "sent" or "failed"))
    local job = mailJob
    if not (job and job.waitingSend) then return end
    job.waitingSend = false
    local letter = job.letter
    if not success then
        -- Full name refused: try the first name once, on the same letter.
        if letter.address ~= letter.to then
            letter.address = letter.to
            job.waitingSend = true
            local nameBox = _G.SendMailNameEditBox or (SendMailFrame and SendMailFrame.SendMailNameEditBox)
            if nameBox and nameBox.SetText then nameBox:SetText(letter.to) end
            Print("The game didn't take the full name; trying " .. letter.to .. ". Click Send again.")
            return
        end
        FinishMailJob("Couldn't mail " .. letter.to .. " (the game said no). The items are still attached.")
        return
    end
    -- (Before the loop below zeroes what each item sent.)
    Safe("requests", NoteRequestsMailed)(letter)
    Safe("requests", NoteCraftRequestsMailed)(letter)
    settings.mailed = settings.mailed or {}
    local mailed = settings.mailed[letter.character] or { items = {} }
    mailed.time = time and time() or 0
    local parts = {}
    for _, item in ipairs(letter.items) do
        if item.sentNow and item.sentNow > 0 then
            mailed.items[item.itemID] = (mailed.items[item.itemID] or 0) + item.sentNow
            parts[#parts + 1] = item.sentNow .. " " .. item.name
            item.sentNow = 0
        end
    end
    if #parts > 0 then job.sent[#job.sent + 1] = JoinNames(parts, 8) .. " to " .. letter.to end
    Safe("session", SessionNoteSpent)("postage", letter.postage)
    settings.mailed[letter.character] = mailed
    Safe("alt shopping", SyncAltNeedBars)()
    job.attached = 0
    -- More of this letter's items (over 12 stacks)? Another letter to them.
    local more = false
    for _, item in ipairs(letter.items) do if item.left > 0 then more = true end end
    if not more then job.index = job.index + 1 end
    -- Give the mail window a moment to clear itself before the next letter.
    C_Timer.After(1, MailStep)
end

-- One bar per material --------------------------------------------------------------
-- A profession can show its recipe bars as one bar per material instead of
-- one per ingredient: "Peacebloom 2 / 3" for every tracked recipe that uses
-- it. The ingredient bars stay tracked (they still drive shopping, rules,
-- countdowns and crafting); the material bars are made fresh on every
-- refresh, never saved. settings.materialMode[profession] (lower case),
-- else settings.materialModeDefault.
-- How a profession's recipe bars show: "ingredient" (a bar per ingredient
-- per recipe, as tracked), "material" (one bar per material) or "recipe"
-- (one bar per recipe, counting crafts).
BAR_MODES = {
    { key = "ingredient", name = "one per ingredient", menu = "Show each ingredient" },
    { key = "material", name = "one per material", menu = "Show one bar per material" },
    { key = "recipe", name = "one per recipe", menu = "Show one bar per recipe" },
}

-- Older saves stored true / false (material / ingredient).
local function BarModeValue(value)
    if value == true then return "material" end
    if value == false or value == nil then return nil end
    return value
end

function MaterialMode(profession)
    if not profession or profession == OTHER_GROUP or profession == INACTIVE_GROUP or profession == ALT_GROUP then
        return "ingredient"
    end
    local own = BarModeValue(settings.materialMode and settings.materialMode[string.lower(profession)])
    if own then return own end
    if settings.materialModeDefault == false then return "ingredient" end
    return BarModeValue(settings.materialModeDefault) or "recipe"
end

function SetMaterialMode(profession, mode)
    settings.materialMode = settings.materialMode or {}
    if mode == true then mode = "material" elseif mode == false then mode = "ingredient" end
    settings.materialMode[string.lower(profession)] = mode
    UpdateBars()
    Safe("material bars", RefreshTracker)(true)
end

-- An ingredient bar that a material or recipe bar stands in for.
-- An Inactive recipe's ingredient bar, shown on one bar for the recipe
-- (unless its profession shows each ingredient: Inactive itself is a group
-- without a layout of its own, so it's the profession's that counts).
function IsInactiveRecipePart(item)
    return item.inactive and item.recipeID and not item.container and not item.altNeed and not item.virtual
        and not IsOutputBar(item) and item.profession and MaterialMode(item.profession) ~= "ingredient"
end

function IsMaterialModeBar(item)
    if not item.recipeID or item.container or item.altNeed or item.virtual or item.inactive then return false end
    if IsOutputBar(item) then return false end
    return ModeFor(item) ~= "ingredient"
end

-- How a bar's profession shows its recipes. A craft another character asked
-- for sits with what's for them, but shows the way its profession does:
-- one bar for the recipe, unless that profession shows each ingredient.
function ModeFor(item)
    if item.requestFor then
        return MaterialMode(item.profession) == "ingredient" and "ingredient" or "recipe"
    end
    return MaterialMode(GetGroup(item))
end

-- Vendor-bought materials (vials, thread) are left off recipe bars unless
-- settings.showVendorMats: you buy them as you go, so they'd only clutter.
vendorMatCache = {}
-- The item ID of a recipe's ingredient, from the recipe itself.
function ReagentItemID(recipeID, itemName)
    if not (recipeID and itemName and C_TradeSkillUI and C_TradeSkillUI.GetRecipeSchematic) then return nil end
    local ok, schematic = pcall(C_TradeSkillUI.GetRecipeSchematic, recipeID, false)
    if not ok or type(schematic) ~= "table" or type(schematic.reagentSlotSchematics) ~= "table" then return nil end
    local wanted = string.lower(itemName)
    for _, slot in ipairs(schematic.reagentSlotSchematics) do
        for _, reagent in ipairs(slot.reagents or {}) do
            local name = reagent.itemID and GetItemNameByID(reagent.itemID)
            if name and string.lower(name) == wanted then return reagent.itemID end
        end
    end
end

-- Crafting supplies every trade-goods vendor sells, so they count as
-- vendor-bought before you've opened a vendor that has them.
KNOWN_VENDOR_ITEMS = {
    [3371] = true, [3372] = true, [8925] = true, [18256] = true, -- vials
    [2320] = true, [2321] = true, [4291] = true, [8343] = true, [14341] = true, -- thread
    [2880] = true, [3466] = true, -- flux
    [4289] = true, -- salt
    [6217] = true, [4470] = true, -- copper rod, simple wood
    [2324] = true, [2325] = true, [2604] = true, [2605] = true, [4340] = true, [4341] = true,
    [4342] = true, [6260] = true, [6261] = true, [10290] = true, -- bleach and dyes
    [159] = true, [1179] = true, [2678] = true, [2692] = true, [3713] = true, [30817] = true, -- cooking
}
KNOWN_VENDOR_NAMES = {
    ["empty vial"] = true, ["leaded vial"] = true, ["crystal vial"] = true, ["imbued vial"] = true,
    ["coarse thread"] = true, ["fine thread"] = true, ["silken thread"] = true,
    ["heavy silken thread"] = true, ["rune thread"] = true, ["weak flux"] = true, ["strong flux"] = true,
    ["salt"] = true, ["copper rod"] = true, ["simple wood"] = true, ["bleach"] = true,
}

function IsVendorMaterial(item)
    if item.name and KNOWN_VENDOR_NAMES[string.lower(item.name)] then return true end
    local id = ItemIDFor(item)
    if not id and item.recipeID then
        id = ReagentItemID(item.recipeID, item.name)
        if id then item.itemID = id end
    end
    if not id then return false end
    if vendorMatCache[id] or KNOWN_VENDOR_ITEMS[id] then return true end
    if VendorBuyPrice(id) then
        vendorMatCache[id] = true
        return true
    end
    return false
end

-- An ingredient bar hidden for being vendor-bought. Shown after all when
-- it's all a recipe has left in the "each ingredient" layout, so the
-- recipe doesn't vanish (material and recipe bars read the whole recipe).
function HidesVendorMaterial(item)
    if settings.showVendorMats or not item.recipeID or item.container or item.virtual or item.altNeed then
        return false
    end
    if IsOutputBar(item) or not IsVendorMaterial(item) then return false end
    if ModeFor(item) ~= "ingredient" then return true end
    for _, other in pairs(trackedItems) do
        if other ~= item and other.recipeID == item.recipeID and not other.virtual and not other.altNeed
            and not other.container and not IsOutputBar(other) and not IsVendorMaterial(other) then
            return true
        end
    end
    return false
end

-- A recipe bar's materials: units you have (each ingredient counted up to
-- what it needs, so 1 of 1 Peacebloom and 0 of 2 Earthroot fills a third),
-- units needed, crafts your materials cover, and crafts planned.
-- A recipe bar's rows: every ingredient the recipe takes (tracked as a bar
-- or not, so 0 / 2 Mageroyal counts even after its bar is gone), sized for
-- the crafts its bars plan: { name, count, goal, perCraft, vendor }, crafts.
-- What each tracked recipe can count of each of its ingredients, shared out
-- in list order like ingredient bars: one Rough Grinding Stone in your bags
-- counts for the first recipe that takes it, not for both.
-- { [recipeID] = { [lower-case name] = count } }, worked out once a frame.
function RecipeClaims()
    local now = GetTime()
    if recipeClaims and recipeClaims.time == now then return recipeClaims.claims end
    local recipes, order = {}, {}
    for _, item in pairs(trackedItems) do
        if item.recipeID and not item.container and not item.virtual and not item.altNeed
            and not item.inactive then
            local recipe = recipes[item.recipeID]
            if not recipe then
                recipe = { recipeID = item.recipeID, order = item.order or 0, planned = 0, bars = {} }
                recipes[item.recipeID] = recipe
                order[#order + 1] = recipe
            end
            if (item.order or 0) < recipe.order then recipe.order = item.order or 0 end
            if IsOutputBar(item) then
                -- "Make until I have...": the crafts still to go.
                local okTarget, crafts = pcall(CraftsToTarget, item)
                recipe.planned = math.max(recipe.planned, okTarget and crafts or 0)
            else
                recipe.bars[string.lower(item.name)] = item
                local perCraft = GetReagentQuantity(item.recipeID, item.name)
                recipe.planned = math.max(recipe.planned, 1)
                if perCraft and perCraft > 0 then
                    recipe.planned = math.max(recipe.planned, math.ceil((item.goal or 0) / perCraft))
                end
            end
        end
    end
    table.sort(order, function(a, b) return a.order < b.order end)
    -- In priority (list) order, each recipe takes what's left toward its
    -- goal; held[recipeID][name] = the first recipe above that took some,
    -- for "held for Swim Speed Potion (higher priority)".
    -- With settings.craftableFirst, a first pass comes before that: in
    -- priority order, each recipe takes what its whole crafts need, as many
    -- as your materials make (vendor-bought ones like vials don't count:
    -- BarTab buys those). So a recipe that can't be crafted yet (Swim Speed
    -- Potion waiting on Swiftthistle) doesn't keep the Briarthorn from one
    -- below that can (Lesser Healing Potion). A recipe left short still
    -- shows what you have, noted as going to the recipe that can craft now:
    -- shared[recipeID][name] = that recipe.
    local claims, left, shared, held, takers = {}, {}, {}, {}, {}
    local function Have(recipe, reagent)
        local name = string.lower(reagent.name)
        local bar = recipe.bars[name]
        local id = reagent.itemID or name
        if left[id] == nil then left[id] = bar and CountItem(bar) or reagent.have end
        return id, bar
    end
    local takenBy = {} -- item -> recipe that took it in the first pass
    for _, recipe in ipairs(order) do claims[recipe.recipeID] = {} end
    for _, recipe in ipairs(settings.craftableFirst and order or {}) do
        local reagents = GetRecipeReagents(recipe.recipeID) or {}
        local crafts = recipe.planned
        for _, reagent in ipairs(reagents) do
            local id = Have(recipe, reagent)
            if reagent.need and reagent.need > 0
                and not IsVendorMaterial({ name = reagent.name, itemID = reagent.itemID }) then
                crafts = math.min(crafts, math.floor(left[id] / reagent.need))
            end
        end
        if crafts > 0 then
            for _, reagent in ipairs(reagents) do
                local id = Have(recipe, reagent)
                local take = math.min(left[id], reagent.need * crafts)
                claims[recipe.recipeID][string.lower(reagent.name)] = take
                left[id] = left[id] - take
                if take > 0 then
                    takenBy[id] = recipe.recipeID
                    takers[id] = takers[id] or recipe.recipeID
                end
            end
        end
    end
    for _, recipe in ipairs(order) do
        local mine = claims[recipe.recipeID]
        local reagents = GetRecipeReagents(recipe.recipeID) or {}
        -- Blocked by something you don't have at all (not by sharing)?
        local blocked = false
        for _, reagent in ipairs(reagents) do
            local bar = recipe.bars[string.lower(reagent.name)]
            local total = bar and CountItem(bar) or reagent.have or 0
            if reagent.need and total < reagent.need
                and not IsVendorMaterial({ name = reagent.name, itemID = reagent.itemID }) then
                blocked = true
            end
        end
        for _, reagent in ipairs(reagents) do
            local name = string.lower(reagent.name)
            local id, bar = Have(recipe, reagent)
            local wanted = bar and (bar.goal or 0) or reagent.need * recipe.planned
            local already = mine[name] or 0
            local take = math.max(0, math.min(left[id], wanted - already))
            -- Short because a recipe above took some: who.
            if already + take < wanted and takers[id] and takers[id] ~= recipe.recipeID then
                held[recipe.recipeID] = held[recipe.recipeID] or {}
                held[recipe.recipeID][name] = takers[id]
            end
            left[id] = left[id] - take
            mine[name] = already + take
            if take > 0 then takers[id] = takers[id] or recipe.recipeID end
            -- Short, and a recipe that can craft now took some: show what
            -- you have (up to the goal), marked as going there.
            if blocked and mine[name] < wanted and takenBy[id] and takenBy[id] ~= recipe.recipeID then
                local total = bar and CountItem(bar) or reagent.have or 0
                local shown = math.min(wanted, total)
                if shown > mine[name] then
                    shared[recipe.recipeID] = shared[recipe.recipeID] or {}
                    shared[recipe.recipeID][name] = takenBy[id]
                    mine[name] = shown
                end
            end
        end
    end
    recipeClaims = { time = now, claims = claims, shared = shared, held = held }
    return claims
end

-- Ingredients a recipe shows but that go to a recipe that can craft now:
-- { [name] = recipeID }.
function RecipeShared(recipeID)
    RecipeClaims()
    return (recipeClaims and recipeClaims.shared and recipeClaims.shared[recipeID]) or {}
end

-- Whole crafts a recipe's share of what you carry makes (vendor-bought
-- ingredients don't count; BarTab buys those).
function ClaimedCrafts(recipeID)
    local claims = RecipeClaims()[recipeID]
    if not claims then return 0 end
    local crafts
    for _, reagent in ipairs(GetRecipeReagents(recipeID) or {}) do
        if reagent.need and reagent.need > 0
            and not IsVendorMaterial({ name = reagent.name, itemID = reagent.itemID }) then
            local share = claims[string.lower(reagent.name)] or 0
            local n = math.floor(share / reagent.need)
            if not crafts or n < crafts then crafts = n end
        end
    end
    return crafts or 0
end

-- Ingredients a recipe is short of because a recipe higher in priority
-- took them: { [name] = recipeID }.
function RecipeHeld(recipeID)
    RecipeClaims()
    return (recipeClaims and recipeClaims.held and recipeClaims.held[recipeID]) or {}
end

-- " Copper Bar (you have 6) also goes to recipes above it in your list."
-- for ingredients you have enough of for one craft that recipes earlier in
-- your list count first; nil if none.
function ClaimedByEarlierText(recipeID)
    local claims = RecipeClaims()[recipeID]
    if not claims then return nil end
    local parts = {}
    local held = RecipeHeld(recipeID)
    local holders = {}
    for _, reagent in ipairs(GetRecipeReagents(recipeID) or {}) do
        local name = string.lower(reagent.name)
        local mine = claims[name]
        if mine and reagent.have >= reagent.need and mine < reagent.need then
            parts[#parts + 1] = ("%s (you have %d; %d left after them)"):format(reagent.name, reagent.have, mine)
            local holder = held[name] and GetRecipeName(held[name])
            if holder then holders[holder] = true end
        end
    end
    if #parts == 0 then return nil end
    local names = {}
    for holder in pairs(holders) do names[#names + 1] = holder end
    table.sort(names)
    if #names > 0 then
        return " " .. JoinNames(names, 3) .. " (higher priority) " .. (#names == 1 and "uses " or "use ")
            .. JoinNames(parts, 4) .. "; change priority to use them here."
    end
    return " Other recipes in your list use " .. JoinNames(parts, 4) .. "."
end

function RecipeBarRows(item)
    local tracked, planned = {}, 1
    for _, key in ipairs(item.recipes or {}) do
        local bar = trackedItems[key]
        if bar then
            tracked[string.lower(bar.name)] = bar
            local perCraft = GetReagentQuantity(bar.recipeID, bar.name)
            if perCraft and perCraft > 0 then
                planned = math.max(planned, math.ceil((bar.goal or 0) / perCraft))
            end
        end
    end
    local rows = {}
    local reagents = GetRecipeReagents(item.forRecipe)
    local claimed = RecipeClaims()[item.forRecipe] or {}
    -- Watching just one ingredient (the bar's right-click menu): the others
    -- still count toward what you can craft, not toward the bar.
    local watching = settings.recipeFocus and settings.recipeFocus[item.forRecipe]
    if reagents then
        for _, reagent in ipairs(reagents) do
            local bar = tracked[string.lower(reagent.name)]
            local vendor = not settings.showVendorMats
                and IsVendorMaterial({ name = reagent.name, itemID = reagent.itemID })
            local count = claimed[string.lower(reagent.name)]
            if count == nil then count = bar and CountItem(bar) or reagent.have end
            rows[#rows + 1] = { name = reagent.name, count = count,
                goal = reagent.need * planned, perCraft = reagent.need, vendor = vendor,
                unwatched = watching ~= nil and string.lower(reagent.name) ~= watching or nil }
        end
    else
        -- The recipe can't be read yet: its bars, as tracked.
        for _, bar in pairs(tracked) do
            local perCraft = GetReagentQuantity(bar.recipeID, bar.name) or 1
            rows[#rows + 1] = { name = bar.name, count = CountItem(bar), goal = bar.goal or 0,
                perCraft = perCraft, vendor = HidesVendorMaterial(bar) }
        end
    end
    return rows, planned
end

-- A recipe bar's materials: units you have (each ingredient counted up to
-- what it needs, so 1 of 1 Peacebloom and 0 of 2 Earthroot fills a third),
-- units needed, crafts your materials cover, and crafts planned. Vendor-bought
-- ingredients aren't counted, unless they're all there is.
function RecipeBarCounts(item)
    local rows, planned = RecipeBarRows(item)
    local counted = false
    for _, row in ipairs(rows) do
        if not row.vendor then counted = true end
    end
    -- whole: units in whole crafts' worth of each ingredient.
    local units, needed, have, whole = 0, 0, nil, 0
    for _, row in ipairs(rows) do
        if not row.vendor or not counted then
            if not row.unwatched then
                units = units + math.min(row.count, row.goal)
                needed = needed + row.goal
            end
            local covers = math.floor(row.count / math.max(1, row.perCraft))
            if not have or covers < have then have = covers end
            whole = whole + math.min(covers, planned) * math.max(1, row.perCraft)
        end
    end
    return units, math.max(1, needed), have or 0, planned, whole
end

-- Units of a recipe bar you have but that recipes higher in priority hold
-- (drawn striped after the bar's fill).
function RecipeHeldUnits(item)
    local held = RecipeHeld(item.forRecipe)
    if not next(held) then return 0 end
    local have = {}
    for _, reagent in ipairs(GetRecipeReagents(item.forRecipe) or {}) do
        have[string.lower(reagent.name)] = reagent.have or 0
    end
    local units = 0
    for _, row in ipairs((RecipeBarRows(item))) do
        local name = string.lower(row.name)
        if not row.vendor and not row.unwatched and held[name] then
            local counted = math.min(row.count, row.goal)
            units = units + math.max(0, math.min(row.goal, have[name] or 0) - counted)
        end
    end
    return units
end

function SyncMaterialBars()
    local wanted, recipesSeen = {}, {}
    for key, item in pairs(trackedItems) do
        if IsMaterialModeBar(item) and ModeFor(item) == "recipe" then
            local recKey = "rec:" .. item.recipeID
            local entry = wanted[recKey]
            if not entry then
                entry = { recipe = true, profession = GetGroup(item), recipeID = item.recipeID,
                    name = GetRecipeName(item.recipeID) or DisplayName(item), recipes = {}, order = item.order or 0,
                    -- A craft another character asked for keeps its "for Ein".
                    requestFor = item.requestFor, requestLabel = item.requestFor and item.label or nil }
                wanted[recKey] = entry
            end
            entry.recipes[#entry.recipes + 1] = key
            if (item.order or 0) < entry.order then entry.order = item.order or 0 end
        elseif IsInactiveRecipePart(item) then
            -- Inactive: one bar per recipe, as in a profession shown per
            -- recipe (or per material: an inactive recipe's materials don't
            -- count toward the material bars), not a bar per ingredient.
            local recKey = "rec:" .. item.recipeID
            local entry = wanted[recKey]
            if not entry then
                entry = { recipe = true, inactive = true, profession = GetGroup(item), recipeID = item.recipeID,
                    name = GetRecipeName(item.recipeID) or DisplayName(item), recipes = {}, order = item.order or 0,
                    requestFor = item.requestFor, requestLabel = item.requestFor and item.label or nil }
                wanted[recKey] = entry
            end
            entry.recipes[#entry.recipes + 1] = key
            if (item.order or 0) < entry.order then entry.order = item.order or 0 end
        elseif IsMaterialModeBar(item) then
            -- Material bars: gathered per recipe first (below), so every
            -- ingredient a recipe takes gets counted, tracked as a bar or not.
            local recipe = recipesSeen[item.recipeID]
            if not recipe then
                recipe = { recipeID = item.recipeID, group = GetGroup(item), keys = {}, planned = 1 }
                recipesSeen[item.recipeID] = recipe
            end
            recipe.keys[#recipe.keys + 1] = key
            local perCraft = GetReagentQuantity(item.recipeID, item.name)
            if perCraft and perCraft > 0 then
                recipe.planned = math.max(recipe.planned, math.ceil((item.goal or 0) / perCraft))
            end
        end
    end
    local function AddMaterial(group, id, name, goal, key, order)
        local matKey = "mat:" .. group .. ":" .. tostring(id or string.lower(name))
        local entry = wanted[matKey]
        if not entry then
            entry = { profession = group, name = name, itemID = id, goal = 0, recipes = {}, order = order }
            wanted[matKey] = entry
        end
        entry.goal = entry.goal + goal
        entry.recipes[#entry.recipes + 1] = key
        if order < entry.order then entry.order = order end
    end
    for _, recipe in pairs(recipesSeen) do
        table.sort(recipe.keys, function(a, b)
            return (trackedItems[a].order or 0) < (trackedItems[b].order or 0)
        end)
        local first = recipe.keys[1]
        local order = trackedItems[first].order or 0
        local reagents = GetRecipeReagents(recipe.recipeID)
        if reagents and #reagents > 0 then
            for _, reagent in ipairs(reagents) do
                if settings.showVendorMats or not IsVendorMaterial({ name = reagent.name, itemID = reagent.itemID }) then
                    AddMaterial(recipe.group, reagent.itemID, reagent.name, reagent.need * recipe.planned, first, order)
                end
            end
        else
            -- The recipe can't be read yet: its bars, as tracked.
            for _, key in ipairs(recipe.keys) do
                local bar = trackedItems[key]
                if not HidesVendorMaterial(bar) then
                    AddMaterial(recipe.group, ItemIDFor(bar), bar.name, bar.goal or 0, key, bar.order or 0)
                end
            end
        end
    end
    for key, item in pairs(trackedItems) do
        if item.virtual and not wanted[key] then trackedItems[key] = nil end
    end
    for key, entry in pairs(wanted) do
        local item = trackedItems[key]
        if not item then
            item = { virtual = true, start = 0 }
            if entry.recipe then item.recBar = true else item.matBar = true end
            trackedItems[key] = item
            CraftLog("bar for " .. tostring(key) .. (entry.inactive and " (Inactive)" or ""))
        end
        table.sort(entry.recipes, function(a, b)
            return (trackedItems[a].order or 0) < (trackedItems[b].order or 0)
        end)
        item.recipes = entry.recipes
        item.profession, item.order = entry.profession, entry.order
        item.inactive = entry.inactive or nil
        if entry.recipe then
            -- Counted in materials: "1 / 3 materials", headed with the recipe.
            item.forRecipe, item.label, item.name = entry.recipeID, entry.requestLabel or entry.name, "materials"
            -- Watching one ingredient: the bar is that ingredient.
            local watching = settings.recipeFocus and settings.recipeFocus[entry.recipeID]
            if watching then
                for _, reagent in ipairs(GetRecipeReagents(entry.recipeID) or {}) do
                    if string.lower(reagent.name) == watching then item.name = reagent.name end
                end
            end
            item.requestFor = entry.requestFor
            local _, needed = RecipeBarCounts(item)
            item.goal = needed
        else
            item.name, item.itemID, item.goal = entry.name, entry.itemID, entry.goal
            -- A place you dragged it to.
            local moved = settings.materialOrder and settings.materialOrder[key]
            if moved then item.order = moved end
        end
    end
end

function RemoveMaterialBars()
    for key, item in pairs(trackedItems) do
        if item.virtual then trackedItems[key] = nil end
    end
end

function AddRecipeBarTooltip(item)
    GameTooltip:SetText(item.label or "Recipe")
    pcall(AddEnchantTargetLine, item.forRecipe)
    local units, needed, have, planned = RecipeBarCounts(item)
    GameTooltip:AddLine(("You have %d of %d materials; enough for %d of %d planned %s."):format(units, needed,
        have, planned, planned == 1 and "craft" or "crafts"), 1, 1, 1, true)
    local bought, sharedNotes = {}, {}
    local shared = RecipeShared(item.forRecipe)
    for _, row in ipairs((RecipeBarRows(item))) do
        if row.vendor then
            bought[#bought + 1] = ("%s (%d / %d)"):format(row.name, row.count, row.goal)
        else
            local done = row.count >= row.goal
            GameTooltip:AddDoubleLine(row.name, ("%d / %d"):format(row.count, row.goal), 0.9, 0.9, 0.9,
                done and 0.3 or 1, done and 1 or 0.5, done and 0.3 or 0.25)
            local holder = RecipeHeld(item.forRecipe)[string.lower(row.name)]
            if holder and not shared[string.lower(row.name)] then
                sharedNotes[#sharedNotes + 1] = ("Your %s is held for %s (higher priority). Change priority to use it here."):format(
                    row.name, GetRecipeName(holder) or "another recipe")
            end
            local other = shared[string.lower(row.name)]
            if other then
                sharedNotes[#sharedNotes + 1] = ("Your %s goes to %s for now, which you can craft."):format(
                    row.name, GetRecipeName(other) or "another recipe")
            end
        end
    end
    for _, note in ipairs(sharedNotes) do GameTooltip:AddLine(note, 0.7, 0.7, 0.7, true) end
    pcall(AddShortSourceLines, (RecipeBarRows(item)))
    pcall(AddRequirementLines, item)
    local pos, total = RecipePriority(item.forRecipe)
    if pos and total > 1 then
        GameTooltip:AddLine(("Priority: %s of %d tracked crafts"):format(Ordinal(pos), total), 0.8, 0.8, 0.8)
    end
    if #bought > 0 then
        GameTooltip:AddLine("Bought from vendors (not counted): " .. table.concat(bought, ", "), 0.7, 0.7, 0.7, true)
    end
    local craftable = GetCraftableCount(item.forRecipe)
    if craftable then
        GameTooltip:AddDoubleLine("You can craft now", tostring(craftable), 0.9, 0.9, 0.9, 1, 1, 1)
    end
    local okExtra, extra = pcall(RecipeExtraCrafts, item)
    if okExtra and extra then
        GameTooltip:AddLine(("You can make %d more by making materials first; clicking the bar does that."):format(extra),
            0.6, 0.85, 1, true)
    end
    if craftable and craftable < 1 then
        local why = MissingMaterialsText(item.forRecipe)
        if why then GameTooltip:AddLine(why, 1, 0.5, 0.25, true) end
    end
    GameTooltip:AddLine("Click, Shift-click, Alt-click: craft, as for any recipe bar", 0.7, 0.7, 0.7)
    GameTooltip:AddLine("Right-click: the recipe's options", 0.7, 0.7, 0.7)
    ShowSolidTip(GameTooltip)
end

-- The recipes a material bar stands for, in list order: { key, bar,
-- recipeID, name, ready (crafts you can make now), missing (text) }.
function MaterialRecipes(item)
    local list = {}
    for _, key in ipairs(item.recipes or {}) do
        local bar = trackedItems[key]
        if bar and bar.recipeID then
            local ready = GetCraftableCount(bar.recipeID) or 0
            local missing
            if ready < 1 then
                for _, reagent in ipairs(GetRecipeReagents(bar.recipeID) or {}) do
                    if reagent.have < reagent.need then
                        missing = (missing and (missing .. ", ") or "") .. reagent.name
                    end
                end
            end
            list[#list + 1] = { key = key, bar = bar, recipeID = bar.recipeID, ready = ready, missing = missing,
                name = GetRecipeName(bar.recipeID) or DisplayName(bar),
                perCraft = GetReagentQuantity(bar.recipeID, item.name) }
        end
    end
    return list
end

-- Click: pick a recipe. Shift-click: all that's ready of the first recipe
-- that's ready. Alt-click: everything that's ready, one recipe after another.
function HandleMaterialBarClick(item)
    if ChainActive() then
        chainJob = nil
        Print("Stopped crafting; still finishing a craft in progress.")
        return
    end
    if chainJob and chainJob.paused then
        if chainJob.forMaterial == item then
            chainJob.paused = nil
            RunChainStep()
            return
        end
        DropPausedChain()
    end
    local list = MaterialRecipes(item)
    if #list == 0 then return end
    local modifier = CurrentModifier()
    -- Only one recipe uses it: no menu, the click crafts it as its own bar would.
    if #list == 1 then
        CraftItem(list[1].key)
        return
    end
    if modifier == "click" then
        local entries = {}
        for _, recipe in ipairs(list) do
            local status = recipe.ready > 0 and (recipe.ready .. " ready")
                or ("missing " .. (recipe.missing or "materials"))
            entries[#entries + 1] = { recipe.name .. ": " .. status, function() CraftItem(recipe.key, "one") end }
        end
        ShowMenu(UIParent, item.name .. ": craft", entries)
        return
    end
    local ready = {}
    for _, recipe in ipairs(list) do
        if recipe.ready > 0 then ready[#ready + 1] = recipe end
    end
    if #ready == 0 then
        -- Nothing ready: the first recipe says why (or makes materials first).
        CraftItem(list[1].key, modifier == "alt" and "max" or "fit")
        return
    end
    if modifier == "shift" or #ready == 1 then
        -- All that's ready of it (the materials you have; nothing made first).
        if InCombatLockdown and InCombatLockdown() then
            Print("Nothing can be crafted in combat.")
            return
        end
        TryCraft(ready[1].bar, ready[1].ready)
        return
    end
    local steps, parts = {}, {}
    for _, recipe in ipairs(ready) do
        steps[#steps + 1] = { recipeID = recipe.recipeID, crafts = recipe.ready, item = recipe.bar }
        parts[#parts + 1] = recipe.ready .. " " .. recipe.name
    end
    chainJob = { steps = steps, index = 0, forMaterial = item }
    Print("Crafting what's ready: " .. JoinNames(parts, 6) .. ". Click a bar to stop.")
    RunChainStep()
end

function AddMaterialBarTooltip(item)
    GameTooltip:SetText(item.name)
    local count = CountItem(item)
    GameTooltip:AddLine(("You have %d; your %s recipes here need %d."):format(count, item.profession or "", item.goal),
        1, 1, 1, true)
    for _, recipe in ipairs(MaterialRecipes(item)) do
        local status = recipe.ready > 0 and ("|cff4dff4d" .. recipe.ready .. " ready|r")
            or ("|cffff8040missing " .. (recipe.missing or "materials") .. "|r")
        GameTooltip:AddDoubleLine(("%s (%d per craft)"):format(recipe.name, recipe.perCraft or 1), status,
            0.9, 0.9, 0.9, 1, 1, 1)
    end
    AddStorageLines(item.name)
    if count < (item.goal or 0) then pcall(AddSourceLines, item.name) end
    GameTooltip:AddLine("Click: pick a recipe to craft", 0.7, 0.7, 0.7)
    GameTooltip:AddLine("Shift-click: craft the first that's ready", 0.7, 0.7, 0.7)
    GameTooltip:AddLine("Alt-click: craft everything that's ready", 0.7, 0.7, 0.7)
    GameTooltip:AddLine("Right-click: options", 0.7, 0.7, 0.7)
    ShowSolidTip(GameTooltip)
end

-- Shopping for your other characters ----------------------------------------------
-- With settings.altShopping, the Crafting section gets a "For your other
-- characters" subsection: a bar per material their bars are short of
-- ("Copper Ore for [Alt]"), counting what you carry (your own bars claim
-- it first). These bars are made fresh each session and never saved: they're
-- taken out at logout. settings.altShopHidden[key] hides one.
function AltNeedKey(character, itemID)
    return "altneed:" .. character .. ":" .. itemID
end

-- Whether this character can get the item for someone else: gather it
-- with one of its skills, make it with one of its recipes, or already has
-- some (bags or bank). Not things only another character can get.
function CanGetForAlt(itemID, itemName)
    if CountWhere(itemID, true, false) > 0 then return true end
    local mine = settings.producers and settings.producers[CharacterKey()]
    if mine and mine[itemID] then return true end
    local ok, skill = pcall(CanGather, itemID, itemName, GatherSkills())
    return ok and skill and true or false
end

function SyncAltNeedBars()
    local wanted = {}
    if CharSetting("altShopping") then
        settings.altShopHidden = settings.altShopHidden or {}
        for _, need in ipairs(AltShortfalls()) do
            local key = AltNeedKey(need.character, need.itemID)
            if not settings.altShopHidden[key] and CanGetForAlt(need.itemID, need.name) then
                wanted[key] = need
            end
        end
    end
    local changed = false
    for key, item in pairs(trackedItems) do
        if item.altNeed and not wanted[key] then
            trackedItems[key] = nil
            changed = true
        end
    end
    local order = 100000
    for key, need in pairs(wanted) do
        local item = trackedItems[key]
        if not item then
            item = { altNeed = true, start = 0 }
            trackedItems[key] = item
            changed = true
        end
        if item.goal ~= need.short then changed = true end
        item.name, item.itemID, item.goal = need.name, need.itemID, need.short
        item.altName, item.altCharacter, item.altRecipes = need.to, need.character, need.recipes
        item.label = need.name .. " for " .. need.to .. (need.via and (" (" .. need.via.name .. ")") or "")
        order = order + 1
        item.order = item.order and item.order >= 100000 and item.order or order
    end
    if changed then UpdateBars() end
end

-- A bar for another character's material that this one can make (Copper
-- Bar from the ore in your bags): a click makes what's still short, as many
-- as your materials allow. Returns true when it handled the click (crafted,
-- or said why it couldn't); false when this character has no such recipe.
function AltNeedProducer(item)
    local producer = ProducerFor(item.itemID, item.name)
    if not (producer and producer.recipeID) then return nil end
    return producer
end

function CraftForAlt(item)
    local producer = AltNeedProducer(item)
    if not producer then return false end
    local short = item.goal - math.min(GetBarCount(item), item.goal)
    if short <= 0 then
        Print(("You have the %d %s for %s: mail them at a mailbox."):format(item.goal, item.name, item.altName))
        return true
    end
    local crafts = math.ceil(short / math.max(1, producer.qty or 1))
    local craftable = GetCraftableCount(producer.recipeID) or 0
    if craftable < 1 then
        local missing = {}
        for _, reagent in ipairs(GetRecipeReagents(producer.recipeID) or {}) do
            if reagent.have < reagent.need then
                missing[#missing + 1] = reagent.name .. " (" .. reagent.have .. "/" .. reagent.need .. ")"
            end
        end
        Print(("Can't make %s for %s yet%s."):format(producer.recipeName or item.name, item.altName,
            #missing > 0 and (": missing " .. table.concat(missing, ", ")) or ""))
        return true
    end
    local amount = math.min(crafts, craftable)
    -- Made like a chain step: named for what it makes, no bar of its own.
    TryCraft({ recipeID = producer.recipeID, profession = producer.profession, skillLineID = producer.skillLineID,
        name = item.name, label = producer.recipeName }, amount)
    return true
end

-- At login: one line about what you're already carrying for your other
-- characters (a bar that starts out full gets no goal alert).
function AnnounceAltNeeds()
    if not CharSetting("altShopping") then return end
    local ready, partly = {}, {}
    for _, item in pairs(trackedItems) do
        if item.altNeed then
            local count = math.min(GetBarCount(item), item.goal)
            if count >= item.goal then
                ready[#ready + 1] = item.goal .. " " .. item.name .. " for " .. item.altName
            elseif count > 0 then
                partly[#partly + 1] = count .. "/" .. item.goal .. " " .. item.name .. " for " .. item.altName
            end
        end
    end
    table.sort(ready)
    table.sort(partly)
    if #ready > 0 then
        Print("You're carrying " .. JoinNames(ready, 5) .. ". Mail it at a mailbox.")
    end
    if #partly > 0 then
        Print("Partway: " .. JoinNames(partly, 5) .. ".")
    end
end

-- Never saved: out at logout (and at login, in case a session ended badly).
function RemoveAltNeedBars()
    for key, item in pairs(trackedItems) do
        if item.altNeed then trackedItems[key] = nil end
    end
end

altShopWatcher = CreateFrame("Frame")
pcall(altShopWatcher.RegisterEvent, altShopWatcher, "PLAYER_LOGOUT")
pcall(altShopWatcher.RegisterEvent, altShopWatcher, "PLAYER_LOGIN")
pcall(altShopWatcher.RegisterEvent, altShopWatcher, "BAG_UPDATE_DELAYED")
altShopSyncPending = false
altShopWatcher:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGOUT" then
        pcall(RemoveAltNeedBars)
        pcall(RemoveMaterialBars)
    elseif event == "BAG_UPDATE_DELAYED" then
        -- Picking up something an alt needs can add its bar.
        if not settings or not CharSetting("altShopping") or altShopSyncPending then return end
        altShopSyncPending = true
        C_Timer.After(2, function()
            altShopSyncPending = false
            Safe("alt shopping", SyncAltNeedBars)()
        end)
    else
        C_Timer.After(4, function()
            pcall(RemoveAltNeedBars)
            Safe("alt shopping", SyncAltNeedBars)()
            Safe("alt shopping", AnnounceAltNeeds)()
        end)
    end
end)

-- force: /bartab mail (asks even with the setting off).
function OfferMailSends(force, kind)
    mailFilter = kind
    -- Late (a letter taken after the mailbox closed): nothing to offer.
    if not mailboxOpen then
        if force then Print("Open a mailbox first.") end
        return
    end
    if (CharSetting("mailSend") or "ask") == "off" and not force then
        -- Off, except for what your other characters asked for.
        if mailJob or (InCombatLockdown and InCombatLockdown()) then return end
        local okAsk, asks = pcall(RequestSends)
        asks = okAsk and asks or {}
        local okCraft, made = pcall(CraftRequestSends)
        for _, send in ipairs((okCraft and made) or {}) do asks[#asks + 1] = send end
        if #asks > 0 and not AllMailKept(asks) then ShowMailPrompt(asks) end
        return
    end
    -- /bartab mail starts over: a letter left half done (Escape, or the
    -- letter cleared by hand) shouldn't keep the prompt away.
    if mailJob and force then
        CraftLog("mail: /bartab mail drops the letter in progress")
        mailJob = nil
    end
    if mailJob or (InCombatLockdown and InCombatLockdown()) then return end
    local sends = FilterMailSends(FindMailSends(settings.mailAll), kind)
    if #sends == 0 then
        if force then Print("Nothing your other characters' bars need that you have spare.") end
        return
    end
    -- Arriving at a mailbox with only what you've unticked before: don't
    -- ask. /bartab mail (force) still shows it.
    if not force and AllMailKept(sends) then return end
    ShowMailPrompt(sends)
end

function AllMailKept(sends)
    local kept = MailKept()
    for _, send in ipairs(sends) do
        if not kept[MailKeptKey(send)] then return false end
    end
    return true
end

-- The mail prompt: a row per item and character, each with a checkbox and
-- an amount you can change (up to what's in your bags), and "Mail all I
-- have of each". Mail sends the ticked rows.
MAIL_PROMPT_ROWS = 16

function HideMailPrompt()
    if mailPrompt then mailPrompt:Hide() end
end

-- Rows you untick in the mail prompt stay unticked next time (this
-- character mailing that item to that character): settings.mailKeep[me]["Vespera-Realm:2589"].
function MailKept()
    settings.mailKeep = settings.mailKeep or {}
    local key = CharacterKey()
    settings.mailKeep[key] = settings.mailKeep[key] or {}
    return settings.mailKeep[key]
end

function MailKeptKey(send)
    return tostring(send.character or send.to) .. ":" .. tostring(send.itemID)
end

function AcceptMailPrompt()
    local frame = mailPrompt
    if not frame then return end
    local list = {}
    local kept = MailKept()
    for _, row in ipairs(frame.rows) do
        if row:IsShown() and row.send then
            kept[MailKeptKey(row.send)] = (not row.check:GetChecked()) or nil
        end
        if row:IsShown() and row.send and row.check:GetChecked() then
            local amount = math.floor(tonumber(row.box:GetText()) or 0)
            amount = math.min(amount, row.max or amount)
            if amount > 0 then
                local send = {}
                for field, value in pairs(row.send) do send[field] = value end
                send.count = amount
                list[#list + 1] = send
            end
        end
    end
    frame:Hide()
    if #list == 0 then
        Print("Nothing ticked to mail.")
        return
    end
    SendMailNow(list, true)
end

local function MailPromptRow(frame, index)
    local row = frame.rows[index]
    if row then return row end
    row = CreateFrame("Frame", nil, frame)
    row:SetSize(400, 24)
    row:SetPoint("TOPLEFT", 16, -54 - (index - 1) * 26)
    row.check = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
    row.check:SetSize(24, 24)
    row.check:SetPoint("LEFT", 0, 0)
    if type(row.check.Text) == "table" then row.check.Text:SetText("") end
    row.box = CreateFrame("EditBox", nil, row, "InputBoxTemplate")
    row.box:SetSize(40, 20)
    row.box:SetPoint("LEFT", row.check, "RIGHT", 10, 0)
    row.box:SetAutoFocus(false)
    if row.box.SetNumeric then row.box:SetNumeric(true) end
    if row.box.SetMaxLetters then row.box:SetMaxLetters(4) end
    row.box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    row.box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    row.box:SetScript("OnEditFocusLost", function(self)
        local amount = math.floor(tonumber(self:GetText()) or 0)
        if row.max and amount > row.max then self:SetText(tostring(row.max)) end
    end)
    row.label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    row.label:SetPoint("LEFT", row.box, "RIGHT", 6, 0)
    row.label:SetPoint("RIGHT", row, "RIGHT", 0, 0)
    row.label:SetJustifyH("LEFT")
    if row.label.SetWordWrap then row.label:SetWordWrap(false) end
    frame.rows[index] = row
    return row
end

-- all: "Mail all I have of each" for this prompt (nil: the default setting).
-- mailFilter: which sends a mailbox button asked for ("crafting",
-- "disenchant" or "bank"), or nil for all of them.
function MailSendKind(send)
    return send.kind or "crafting"
end

function FilterMailSends(sends, kind)
    if not kind then return sends end
    local list = {}
    for _, send in ipairs(sends) do
        if MailSendKind(send) == kind then list[#list + 1] = send end
    end
    return list
end

function ShowMailPrompt(sends, all)
    sends = FilterMailSends(sends, mailFilter)
    if all == nil then all = settings.mailAll and true or false end
    mailAllNow = all
    local frame = mailPrompt
    if not frame then
        local ok
        ok, frame = pcall(CreateBarTabWindow, "BarTabMailPrompt")
        if not ok then
            frame = CreateFrame("Frame", "BarTabMailPrompt", UIParent, "BackdropTemplate")
            frame:SetBackdrop({ bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
                edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border", tile = true, tileSize = 32,
                edgeSize = 32, insets = { left = 11, right = 12, top = 12, bottom = 11 } })
            local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
            close:SetPoint("TOPRIGHT", -4, -4)
        end
        frame:SetFrameStrata("DIALOG")
        frame:SetMovable(true)
        frame:EnableMouse(true)
        frame:RegisterForDrag("LeftButton")
        frame:SetScript("OnDragStart", frame.StartMoving)
        frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
        frame:SetClampedToScreen(true)
        tinsert(UISpecialFrames, "BarTabMailPrompt")
        local title = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        title:SetPoint("TOP", 0, -6)
        title:SetText("BarTab: mail your other characters")
        frame.intro = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        frame.intro:SetPoint("TOPLEFT", 18, -32)
        frame.intro:SetText("For your other characters. Untick (remembered) or change amounts:")
        frame.rows = {}
        frame.allCheck = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate")
        frame.allCheck:SetSize(24, 24)
        if type(frame.allCheck.Text) == "table" then frame.allCheck.Text:SetText("") end
        frame.allCheck.label = frame.allCheck:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        frame.allCheck.label:SetPoint("LEFT", frame.allCheck, "RIGHT", 2, 0)
        frame.allCheck.label:SetText("Mail all I have of each, not just what's needed")
        frame.allCheck:SetScript("OnClick", function(box)
            -- This visit only; the Characters setting is the default.
            local all = box:GetChecked() and true or false
            ShowMailPrompt(FindMailSends(all), all)
        end)
        frame.more = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        frame.mailButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
        frame.mailButton:SetSize(110, 24)
        frame.mailButton:SetText("Mail")
        frame.mailButton:SetScript("OnClick", function() AcceptMailPrompt() end)
        frame.cancelButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
        frame.cancelButton:SetSize(110, 24)
        frame.cancelButton:SetText(CANCEL or "Cancel")
        frame.cancelButton:SetScript("OnClick", function() frame:Hide() end)
        mailPrompt = frame
    end
    local inBags = ScanBags().byID
    local shown = math.min(#sends, MAIL_PROMPT_ROWS)
    for index = 1, shown do
        local send, row = sends[index], MailPromptRow(frame, index)
        row.send = send
        row.max = send.max or inBags[send.itemID] or send.count
        row.check:SetChecked(not MailKept()[MailKeptKey(send)])
        row.box:SetText(tostring(send.count))
        -- "you have N" only when it says something: more than this row sends.
        local have = row.max ~= send.count and ("you have " .. row.max) or nil
        local note = send.note and (have and (send.note .. ", " .. have) or send.note) or have
        row.label:SetText(("%s to %s"):format(send.name, send.to)
            .. (note and ("  |cff808080(" .. note .. ")|r") or ""))
        row:Show()
    end
    -- "Mail all" only changes rows for what a character's bars are short of
    -- (not recipes to learn or crafts to disenchant).
    local allApplies = false
    for _, send in ipairs(sends) do
        if not send.note then allApplies = true end
    end
    for index = shown + 1, #frame.rows do
        frame.rows[index].send = nil
        frame.rows[index]:Hide()
    end
    local bottom = -54 - shown * 26
    frame.more:ClearAllPoints()
    frame.more:SetPoint("TOPLEFT", 22, bottom - 2)
    frame.more:SetText(#sends > shown and ("and " .. (#sends - shown) .. " more; type /bartab mail again after sending") or "")
    if #sends > shown then bottom = bottom - 16 end
    frame.allCheck:ClearAllPoints()
    frame.allCheck:SetChecked(mailAllNow and true or false)
    if allApplies or mailAllNow then
        frame.allCheck:SetPoint("TOPLEFT", 16, bottom - 4)
        frame.allCheck:Show()
        bottom = bottom - 28
    else
        frame.allCheck:Hide()
    end
    frame.mailButton:ClearAllPoints()
    frame.mailButton:SetPoint("TOPRIGHT", frame, "TOP", -6, bottom - 8)
    frame.cancelButton:ClearAllPoints()
    frame.cancelButton:SetPoint("TOPLEFT", frame, "TOP", 6, bottom - 8)
    frame:SetSize(440, -(bottom - 8) + 40)
    frame:ClearAllPoints()
    if MailFrame and MailFrame.IsShown and MailFrame:IsShown() then
        frame:SetPoint("TOPLEFT", MailFrame, "TOPRIGHT", 12, 0)
    else
        frame:SetPoint("CENTER")
    end
    frame:Show()
end

-- Collect BarTab mail on arrival ---------------------------------------------
-- On the character the letters went to: at the mailbox, BarTab offers to take
-- everything from letters your other characters sent with BarTab (subject
-- "BarTab: materials", from a character of yours, no cash on delivery), or
-- takes it straight away. Other mail is left alone.
-- CharSetting("mailCollect"): "ask" (default), "auto" or "off".
COLLECT_MODES = {
    { key = "ask", name = "Offer to take BarTab letters" },
    { key = "auto", name = "Take BarTab letters automatically" },
    { key = "off", name = "Off (open them by hand)" },
}
collectJob = nil
collectChecked = false

function MyCharacterNames()
    local names = {}
    for key in pairs((BarTabDB and BarTabDB.characters) or {}) do
        local name = key:match("^([^%-%s]+)")
        if name then names[name] = true end
    end
    return names
end

-- Inbox letters BarTab sent you that still hold items: { index, items }.
function BarTabLetters()
    local list = {}
    if not (GetInboxNumItems and GetInboxHeaderInfo) then return list end
    local mine = MyCharacterNames()
    local me = UnitName and UnitName("player")
    me = me and me:match("^([^%-%s]+)")
    for i = 1, (GetInboxNumItems() or 0) do
        local _, _, sender, subject, _, cod, _, itemCount = GetInboxHeaderInfo(i)
        -- Names here can carry a surname ("Taura Barkhoof") or a realm.
        sender = sender and sender:match("^([^%-%s]+)")
        if subject == MAIL_SUBJECT and (cod or 0) == 0 and (itemCount or 0) > 0
            and sender and mine[sender] and sender ~= me then
            local count = 0
            for a = 1, (ATTACHMENTS_MAX_RECEIVE or 16) do
                local _, _, _, stack = GetInboxItem(i, a)
                count = count + (stack or 0)
            end
            list[#list + 1] = { index = i, items = math.max(count, itemCount) }
        end
    end
    return list
end

function FreeBagSlots()
    local free = 0
    local get = (C_Container and C_Container.GetContainerNumFreeSlots) or _G.GetContainerNumFreeSlots
    if not get then return 99 end
    for bag = 0, NUM_BAG_SLOTS or 4 do
        local ok, count, family = pcall(get, bag)
        if ok and count and (family == nil or family == 0) then free = free + count end
    end
    return free
end

-- The mailbox closed (MAIL_CLOSED, the interaction ending, or its window
-- hiding): BarTab's mail windows close with it.
function OnMailboxClosed()
    if not mailboxOpen and not (mailPrompt and mailPrompt:IsShown()) then return end
    mailboxOpen = false
    collectJob = nil
    -- Closing the mailbox returns attached items to your bags: the
    -- letter in progress is over.
    if mailJob then FinishMailJob(mailJob.waitingSend and "The mailbox closed before the letter was sent." or nil) end
    if StaticPopup_Hide then StaticPopup_Hide("BARTAB_COLLECT") end
    HideMailPrompt()
end

-- Once per mailbox visit, after the inbox has loaded. Offers the mail-out
-- prompt afterwards (or straight away if there's nothing to take).
function CheckBarTabLetters()
    if not mailboxOpen or collectChecked then return end
    collectChecked = true
    local mode = CharSetting("mailCollect") or "ask"
    local letters = mode ~= "off" and BarTabLetters() or {}
    if #letters == 0 then
        OfferMailSends()
        return
    end
    if mode == "auto" or not (StaticPopupDialogs and StaticPopup_Show) then
        StartCollect()
        return
    end
    local items = 0
    for _, letter in ipairs(letters) do items = items + letter.items end
    StaticPopupDialogs.BARTAB_COLLECT = StaticPopupDialogs.BARTAB_COLLECT or {
        text = "BarTab: %s from your other characters (%s). Take everything?",
        button1 = "Take",
        button2 = NO or "No",
        OnAccept = function() Safe("mail", StartCollect)() end,
        OnCancel = function(_, _, reason)
            if reason ~= "override" then Safe("mail", OfferMailSends)() end
        end,
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
    }
    StaticPopup_Show("BARTAB_COLLECT",
        #letters == 1 and "1 letter" or (#letters .. " letters"),
        items == 1 and "1 item" or (items .. " items"))
end

function StartCollect()
    if collectJob or not mailboxOpen then return end
    collectJob = { taken = 0, letters = 0, tries = 0 }
    CollectStep()
end

function FinishCollect(note)
    local job = collectJob
    collectJob = nil
    if not job then return end
    if job.taken > 0 then
        Print(string.format("Took %d item%s from BarTab letters.", job.taken, job.taken == 1 and "" or "s")
            .. (note and (" " .. note) or ""))
    elseif note then
        Print(note)
    end
    -- What you asked for may have just arrived.
    C_Timer.After(1, function() Safe("requests", PruneMyRequests)() end)
    if mailboxOpen then
        C_Timer.After(0.5, function()
            if mailboxOpen then Safe("mail", OfferMailSends)() end
        end)
    end
end

-- One attachment at a time; the inbox is read again each step, since a
-- letter emptied of items (BarTab letters have no text) goes away and the
-- others move up.
function CollectStep()
    local job = collectJob
    if not job then return end
    if not mailboxOpen then collectJob = nil return end
    local letter = BarTabLetters()[1]
    if not letter then
        FinishCollect()
        return
    end
    if FreeBagSlots() == 0 then
        FinishCollect("Your bags are full; the rest is still in your mailbox.")
        return
    end
    local slot
    for a = 1, (ATTACHMENTS_MAX_RECEIVE or 16) do
        if GetInboxItem and GetInboxItem(letter.index, a) then slot = a break end
    end
    job.tries = job.tries + 1
    if not slot or job.tries > 200 then
        FinishCollect(slot and "Stopped: the mailbox didn't hand over the items." or nil)
        return
    end
    local _, _, _, count = GetInboxItem(letter.index, slot)
    TakeInboxItem(letter.index, slot)
    job.taken = job.taken + (count or 1)
    C_Timer.After(0.6, function() Safe("mail", CollectStep)() end)
end

mailWatcher = CreateFrame("Frame")
for _, mailEvent in ipairs({ "MAIL_SHOW", "MAIL_CLOSED", "MAIL_SEND_SUCCESS", "MAIL_FAILED", "MAIL_INBOX_UPDATE" }) do
    pcall(mailWatcher.RegisterEvent, mailWatcher, mailEvent)
end
mailWatcher:SetScript("OnEvent", function(_, event)
    if event == "MAIL_SHOW" then
        mailboxOpen = true
        if MailFrame and MailFrame.HookScript and not mailFrameHooked then
            mailFrameHooked = true
            MailFrame:HookScript("OnHide", function() Safe("mail", OnMailboxClosed)() end)
        end
        collectChecked = false
        C_Timer.After(2.5, function()
            if mailboxOpen then Safe("mail", CheckBarTabLetters)() end
        end)
    elseif event == "MAIL_INBOX_UPDATE" then
        if mailboxOpen and not collectChecked then
            C_Timer.After(0.3, function()
                if mailboxOpen then Safe("mail", CheckBarTabLetters)() end
            end)
        end
    elseif event == "MAIL_CLOSED" then
        OnMailboxClosed()
    elseif event == "MAIL_SEND_SUCCESS" then
        Safe("mail", OnMailSent)(true)
    elseif event == "MAIL_FAILED" then
        Safe("mail", OnMailSent)(false)
    end
end)

-- What crafts are worth at a vendor (/bartab profit) ---------------------------
-- For each recipe the open profession knows: what the item sells to a vendor
-- for, less what its ingredients cost. Two lists: using materials you have
-- (only vendor-bought ingredients such as thread cost anything), and buying
-- the rest at auction prices (from an auction addon, if you have one).

-- Vendor prices (copper per item) of things vendors sell for gold, noted as
-- you visit them: settings.vendorPrices[itemID].
function RecordVendorPrices()
    if not GetMerchantNumItems then return end
    settings.vendorPrices = settings.vendorPrices or {}
    local newItems = false
    for index = 1, GetMerchantNumItems() do
        local _, price, quantity, numAvailable, goldOnly = GetMerchantSlot(index)
        local itemID = GetMerchantSlotID(index)
        -- Unlimited stock only: limited items aren't a steady source.
        if itemID and goldOnly and price and price > 0 and numAvailable == -1 then
            if not settings.vendorPrices[itemID] then newItems = true end
            settings.vendorPrices[itemID] = price / math.max(1, quantity or 1)
        end
    end
    -- Newly seen vendor items drop off recipe bars straight away.
    if newItems and not settings.showVendorMats then
        UpdateBars()
        Safe("vendor items", RefreshTracker)(true)
    end
end

function AuctionAddonAPI()
    local addon = _G.Auctionator
    return addon and addon.API and addon.API.v1
end

-- What a vendor charges for the item (copper each), if known.
function VendorBuyPrice(itemID)
    local seen = settings.vendorPrices and settings.vendorPrices[itemID]
    if seen then return seen end
    local api = AuctionAddonAPI()
    if api and api.GetVendorPriceByItemID then
        local ok, price = pcall(api.GetVendorPriceByItemID, "BarTab", itemID)
        if ok and tonumber(price) and tonumber(price) > 0 then return tonumber(price) end
    end
end

-- Auction price (copper each), if an auction addon has one.
function AuctionPrice(itemID)
    local api = AuctionAddonAPI()
    if api and api.GetAuctionPriceByItemID then
        local ok, price = pcall(api.GetAuctionPriceByItemID, "BarTab", itemID)
        if ok and tonumber(price) and tonumber(price) > 0 then return tonumber(price) end
    end
end

-- How many days ago your auction addon last saw the item listed (0: today),
-- or nil if it can't say.
function AuctionAge(itemID)
    local api = AuctionAddonAPI()
    if api and api.GetAuctionAgeByItemID then
        local ok, days = pcall(api.GetAuctionAgeByItemID, "BarTab", itemID)
        if ok and tonumber(days) then return tonumber(days) end
    end
end

-- What a vendor pays for the item: copper, 0 if it can't be sold, or nil
-- while the item's data is still loading.
function VendorSellPrice(itemID)
    local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if not getInfo then return 0 end
    local results = { pcall(getInfo, itemID) }
    if not results[1] or results[2] == nil then
        if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, itemID) end
        return nil
    end
    return tonumber(results[12]) or 0
end

-- The cheapest way to get one of an item, in copper: from a vendor, at the
-- auction house, or made with a recipe BarTab has seen this character know
-- (its ingredients priced the same way, several steps deep: ore to bar to
-- part). Returns the cost and whether making it was cheapest, or nil if it
-- can't be priced. state.memo remembers answers for one /bartab profit;
-- state.visiting stops chains that loop back (essences that convert both
-- ways).
PROFIT_MAX_DEPTH = 5

function BestCost(itemID, itemName, state, depth)
    local key = itemID or itemName
    if not key then return nil end
    local known = state.memo[key]
    if known ~= nil then
        if known then return known.cost, known.made, known.from end
        return nil
    end
    if state.visiting[key] then return nil end
    local vendor = itemID and VendorBuyPrice(itemID)
    if vendor then
        state.memo[key] = { cost = vendor, made = false }
        return vendor, false
    end
    -- The profit window can count what you gather yourself as free.
    if state.gathered and state.gathered(itemID, itemName) then
        state.memo[key] = { cost = 0, made = false }
        return 0, false
    end
    local best, made, from = itemID and AuctionPrice(itemID), false, nil
    if depth <= PROFIT_MAX_DEPTH then
        local mine = settings.producers and settings.producers[CharacterKey()]
        local producer = (mine and itemID and mine[itemID]) or FindProducer(itemName)
        local reagents = producer and producer.recipeID and GetRecipeReagents(producer.recipeID)
        if reagents and #reagents > 0 then
            state.visiting[key] = true
            local total, names = 0, {}
            for _, reagent in ipairs(reagents) do
                local each = BestCost(reagent.itemID, reagent.name, state, depth + 1)
                if not each then total = nil break end
                total = total + each * reagent.need
                names[#names + 1] = reagent.name
            end
            state.visiting[key] = nil
            if total then
                local each = total / math.max(1, producer.qty or 1)
                if not best or each < best then
                    best, made, from = each, true, table.concat(names, " and ")
                end
            end
        end
    end
    state.memo[key] = best and { cost = best, made = made, from = from } or false
    return best, made, from
end

-- One recipe's numbers, "loading", or nil if what it makes can't be vendored.
function RecipeProfit(recipeID, state)
    state = state or { memo = {}, visiting = {} }
    local outputID, made = GetRecipeOutput(recipeID)
    if not outputID then return nil end
    local sell = VendorSellPrice(outputID)
    if sell == nil then return "loading" end
    if sell <= 0 then return nil end
    local income = sell * (made or 1)
    local vendorCost, gatheredCost, unpriced, made = 0, 0, nil, {}
    -- This recipe's own item never counts as one of its ingredients' sources.
    state.visiting[outputID] = true
    for _, reagent in ipairs(GetRecipeReagents(recipeID) or {}) do
        local each = VendorBuyPrice(reagent.itemID)
        if each then
            vendorCost = vendorCost + each * reagent.need
        else
            -- Something you can make (a bar from ore, Thick Leather from
            -- Heavy Leather): whichever is cheaper, buying it or making it.
            local cost, ownMade = BestCost(reagent.itemID, reagent.name, state, 1)
            if cost then
                gatheredCost = gatheredCost + cost * reagent.need
                if ownMade then made[#made + 1] = reagent.name end
            else
                unpriced = unpriced or reagent.name
            end
        end
    end
    state.visiting[outputID] = nil
    return {
        name = GetRecipeName(recipeID) or GetItemNameByID(outputID) or ("recipe " .. recipeID),
        own = income - vendorCost,
        bought = (not unpriced) and (income - vendorCost - gatheredCost) or nil,
        unpriced = unpriced,
        made = #made > 0 and table.concat(made, ", ") or nil,
        seconds = CraftSeconds(recipeID),
    }
end

function SignedMoney(copper)
    copper = math.floor(copper + 0.5)
    if copper < 0 then return "-" .. FormatMoney(-copper) end
    return FormatMoney(copper)
end

function ShowProfitList()
    local profession = LoadedProfession()
    if not profession or not (C_TradeSkillUI and C_TradeSkillUI.GetAllRecipeIDs) then
        Print("Open the profession window first; BarTab checks the recipes of the profession that's open.")
        return
    end
    local results, loading = {}, 0
    local state = { memo = {}, visiting = {} }
    for _, recipeID in ipairs(C_TradeSkillUI.GetAllRecipeIDs() or {}) do
        local ok, info = pcall(C_TradeSkillUI.GetRecipeInfo, recipeID)
        if ok and type(info) == "table" and info.learned then
            local result = RecipeProfit(recipeID, state)
            if result == "loading" then
                loading = loading + 1
            elseif result then
                results[#results + 1] = result
            end
        end
    end
    local function Line(rank, result, value, showMade)
        local perHour = ""
        if result.seconds and result.seconds > 0 and value > 0 then
            perHour = ", about " .. SignedMoney(value * 3600 / result.seconds) .. " an hour"
        end
        local made = (showMade and result.made) and (" (making your own " .. result.made .. ")") or ""
        Print(("  %d. %s: %s a craft%s%s"):format(rank, result.name, SignedMoney(value), perHour, made))
    end
    local SHOWN = 8

    table.sort(results, function(a, b) return a.own > b.own end)
    Print(profession .. ", sold to a vendor, using materials you have (vendor items like thread at their price):")
    local shown = 0
    for _, result in ipairs(results) do
        if result.own <= 0 or shown >= SHOWN then break end
        shown = shown + 1
        Line(shown, result, result.own)
    end
    if shown == 0 then Print("  Nothing earns more at a vendor than its vendor-bought materials cost.") end

    local bought = {}
    for _, result in ipairs(results) do
        if result.bought then bought[#bought + 1] = result end
    end
    table.sort(bought, function(a, b) return a.bought > b.bought end)
    Print("Buying the other materials at auction prices (or their ingredients, where making them yourself is cheaper):")
    if #bought == 0 then
        Print("  No auction prices for these materials. Scan the auction house with your auction addon first.")
    else
        for rank = 1, math.min(SHOWN, #bought) do Line(rank, bought[rank], bought[rank].bought, true) end
        if bought[1].bought <= 0 then Print("  None of them make money this way.") end
        local skipped = #results - #bought
        if skipped > 0 then
            Print(("  (%d %s left out: no auction price for an ingredient.)"):format(skipped,
                skipped == 1 and "recipe" or "recipes"))
        end
    end
    if loading > 0 then
        Print(("%d %s still loading; type /bartab profit again in a moment for the full list."):format(loading,
            loading == 1 and "item was" or "items were"))
    end
    Print("Vendor items are priced once BarTab (or your auction addon) has seen them at a vendor.")
end


-- Craft the next ready bar (key binding and /bartab craft) -----------------------
-- The first active recipe bar, in list order, that can craft now (counting
-- only its share of a shared material), crafted as a plain click would.

function BarCraftable(item)
    local craftable = GetCraftableCount(item.recipeID)
    if not craftable then return 0 end
    local count = GetBarCount(item)
    if count < CountItem(item) then
        local perCraft = GetReagentQuantity(item.recipeID, item.name)
        if perCraft and perCraft > 0 then
            craftable = math.min(craftable, math.floor(count / perCraft))
        end
    end
    return craftable
end

function CraftNextReady()
    -- A chain waiting for a key or click (its next step is in another
    -- profession): carry it on first, whatever else is ready.
    if chainJob and chainJob.paused then
        chainJob.paused = nil
        CraftLog("craft key: carrying on the paused chain")
        RunChainStep()
        return true
    end
    local candidates = {}
    local elsewhere
    for _, key in ipairs(GetSortedKeys()) do
        local item = trackedItems[key]
        -- Hidden ingredient bars behind a material bar count too.
        if item.recipeID and not item.container and not item.inactive
            and (IsShown(item) or IsMaterialModeBar(item) or HidesVendorMaterial(item)) then
            local unmetHere = UnmetRequirements(item.recipeID)
            if BarCraftable(item) >= 1 and #unmetHere == 0 then
                CraftItem(key, GetClickAction("click"))
                return true
            end
            if BarCraftable(item) >= 1 and not elsewhere then
                elsewhere = ("%s requires %s"):format(GetRecipeName(item.recipeID) or DisplayName(item), JoinNames(unmetHere))
            end
            candidates[#candidates + 1] = key
        end
    end
    -- Nothing craftable as it stands: the first bar whose click would make a
    -- material first (smelting Copper Bar for a Copper Dagger), as a click does.
    local seen = {}
    for _, key in ipairs(candidates) do
        local item = trackedItems[key]
        if not seen[item.recipeID] then
            seen[item.recipeID] = true
            local ok, first = pcall(ChainFirstStep, item)
            if ok and first and first ~= item and first.recipeID
                and (ComputeCraftableCount(first.recipeID) or 1) >= 1
                and #UnmetRequirements(first.recipeID) == 0 then
                CraftLog("craft key: chain for " .. tostring(item.recipeID) .. " starts with " .. tostring(first.recipeID))
                CraftItem(key, GetClickAction("click"))
                return true
            end
        end
    end
    -- Then what your other characters need that this one can make (Copper
    -- Bar for Ein), in list order.
    for _, key in ipairs(GetSortedKeys()) do
        local item = trackedItems[key]
        if item.altNeed and IsShown(item) and GetBarCount(item) < item.goal then
            local producer = AltNeedProducer(item)
            if producer and (GetCraftableCount(producer.recipeID) or 0) >= 1 then
                local unmet = UnmetRequirements(producer.recipeID)
                if #unmet == 0 then
                    CraftLog("craft key: making " .. item.name .. " for " .. tostring(item.altName))
                    CraftForAlt(item)
                    return true
                elseif not elsewhere then
                    elsewhere = ("%s for %s requires %s"):format(producer.recipeName or item.name, item.altName,
                        JoinNames(unmet))
                end
            end
        end
    end
    Print(elsewhere and ("Nothing can be crafted here (" .. elsewhere .. ").") or "Nothing is ready to craft.")
    return false
end

_G.BINDING_HEADER_BARTAB = "BarTab"
-- Shown in Key Bindings > AddOns, where the header isn't, so it names BarTab.
_G.BINDING_NAME_BARTAB_CRAFT_NEXT = "BarTab: Craft the next ready bar"
_G.BarTab_CraftNext = function()
    local ok, handled = pcall(MailKeyPress)
    if not ok then ReportError("mail", handled) mailJob = nil elseif handled then return end
    CraftNextReady()
end


-- Auction house shopping list ----------------------------------------------------
-- A BarTab tab on the right edge of the auction house (beside All The
-- Things' tab, sharing its tab strip) opens a panel listing what your bars
-- are short of, each with a Search button that runs the auction house's own
-- search. settings.auctionList (on by default); settings.auctionPanelOpen
-- remembers whether it was open.

function AuctionHouseOpen()
    local frame = AuctionHouseFrame or AuctionFrame
    return frame and frame.IsShown and frame:IsShown() and true or false
end

function SearchAuctionHouse(name)
    local frame = AuctionHouseFrame
    if frame and frame.SearchBar and frame.SearchBar.SearchBox and frame.SearchBar.StartSearch then
        -- Make sure the Buy tab is showing.
        if frame.SetDisplayMode and AuctionHouseFrameDisplayMode and AuctionHouseFrameDisplayMode.Buy then
            pcall(frame.SetDisplayMode, frame, AuctionHouseFrameDisplayMode.Buy)
        end
        frame.SearchBar.SearchBox:SetText(name)
        frame.SearchBar:StartSearch()
    elseif BrowseName and AuctionFrameBrowse_Search then
        BrowseName:SetText(name)
        AuctionFrameBrowse_Search()
    else
        Print("Couldn't reach the auction house search.")
    end
end

-- { {name=, count=}, ... } sorted by name.
function GetShoppingList()
    local short, names = GetShortages(true)
    local list = {}
    for key, count in pairs(short) do
        list[#list + 1] = { name = names[key] or key, count = count }
    end
    table.sort(list, function(a, b) return a.name < b.name end)
    return list
end

AUCTION_ROWS = 24
AUCTION_PANEL_WIDTH = 270

function CreateAuctionPanel(parent)
    local ok, frame = pcall(CreateFrame, "Frame", "BarTabAuctionPanel", parent, "BackdropTemplate")
    if not ok or not frame then frame = CreateFrame("Frame", "BarTabAuctionPanel", parent) end
    if frame.SetBackdrop then
        frame:SetBackdrop({
            bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true, tileSize = 16, edgeSize = 14,
            insets = { left = 3, right = 3, top = 3, bottom = 3 },
        })
        frame:SetBackdropColor(0.05, 0.05, 0.05, 0.95)
    end
    -- A solid fill too: the tooltip background alone lets nameplates show through.
    frame.fill = frame:CreateTexture(nil, "BACKGROUND", nil, -1)
    frame.fill:SetPoint("TOPLEFT", 3, -3)
    frame.fill:SetPoint("BOTTOMRIGHT", -3, 3)
    frame.fill:SetColorTexture(0.06, 0.06, 0.055, 0.97)
    frame:SetWidth(AUCTION_PANEL_WIDTH)

    frame.title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    frame.title:SetPoint("TOPLEFT", 12, -10)
    frame.title:SetText("BarTab shopping list")

    frame.empty = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    frame.empty:SetPoint("TOPLEFT", 12, -34)
    frame.empty:SetPoint("RIGHT", -12, 0)
    frame.empty:SetJustifyH("LEFT")
    frame.empty:SetText("Your bars aren't short of anything.")

    frame.more = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    frame.more:SetJustifyH("LEFT")

    frame.rows = {}
    for i = 1, AUCTION_ROWS do
        local row = CreateFrame("Frame", nil, frame)
        row:SetSize(AUCTION_PANEL_WIDTH - 24, 20)
        row:SetPoint("TOPLEFT", 12, -32 - (i - 1) * 22)
        row.label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.label:SetPoint("LEFT", 0, 0)
        row.label:SetPoint("RIGHT", -70, 0)
        row.label:SetJustifyH("LEFT")
        row.label:SetWordWrap(false)
        row.button = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
        row.button:SetSize(64, 20)
        row.button:SetPoint("RIGHT", 0, 0)
        row.button:SetText(SEARCH or "Search")
        row.button:SetScript("OnClick", function(self)
            if self.itemName then SearchAuctionHouse(self.itemName) end
        end)
        frame.rows[i] = row
    end
    frame:Hide()
    return frame
end

function UpdateAuctionPanel()
    local frame = auctionPanel
    if not (frame and frame:IsShown()) then return end
    -- As many rows as fit the auction house's height.
    local fit = math.max(1, math.floor(((frame:GetHeight() or 400) - 60) / 22))
    local limit = math.min(AUCTION_ROWS, fit)
    local list = GetShoppingList()
    for i, row in ipairs(frame.rows) do
        local entry = i <= limit and list[i]
        if entry then
            row.label:SetText(entry.count .. "  " .. entry.name)
            row.button.itemName = entry.name
            row:Show()
        else
            row:Hide()
        end
    end
    frame.empty:SetShown(#list == 0)
    if #list > limit then
        frame.more:ClearAllPoints()
        frame.more:SetPoint("TOPLEFT", 12, -32 - limit * 22)
        frame.more:SetText("and " .. (#list - limit) .. " more")
        frame.more:Show()
    else
        frame.more:Hide()
    end
end

-- The tab strip on the auction house's right edge, shared with other addons
-- (All The Things makes the same one if it gets there first).
function GetAuctionSideBar()
    if not _G.AuctionHouseFrameTabSideBar then
        local bar = CreateFrame("Frame", nil, AuctionHouseFrame)
        bar:SetWidth(1)
        bar:SetPoint("TOPLEFT", AuctionHouseFrame, "TOPRIGHT")
        bar:SetPoint("BOTTOMLEFT", AuctionHouseFrame, "BOTTOMRIGHT")
        bar.Tabs = {}
        bar.selTab = 0
        _G.AuctionHouseFrameTabSideBar = bar
    end
    return _G.AuctionHouseFrameTabSideBar
end

function SetAuctionTabChecked(checked)
    local tab = auctionTab
    if not tab then return end
    if tab.SetChecked then pcall(tab.SetChecked, tab, checked) end
    if type(tab.Icon) == "table" then
        tab.Icon:SetTexture("Interface\\AddOns\\BarTab\\Media\\icon")
        tab.Icon:SetSize(24, 24)
    end
end

function SetAuctionPanelOpen(open)
    local bar = GetAuctionSideBar()
    local frame = auctionPanel
    bar:ClearAllPoints()
    if open then
        -- Close whichever other addon's tab is open (the way they close ours).
        for i, other in ipairs(bar.Tabs) do
            if bar.selTab == i and other ~= auctionTab then
                local handler = other:GetScript("OnMouseUp")
                if handler then pcall(handler, other) end
            end
        end
        for i, other in ipairs(bar.Tabs) do
            if other == auctionTab then bar.selTab = i end
        end
        frame:ClearAllPoints()
        frame:SetPoint("TOPLEFT", AuctionHouseFrame, "TOPRIGHT", 0, 0)
        frame:SetPoint("BOTTOMLEFT", AuctionHouseFrame, "BOTTOMRIGHT", 0, 0)
        frame:Show()
        UpdateAuctionPanel()
        -- The tab strip follows the open panel's right edge.
        bar:SetPoint("TOPLEFT", frame, "TOPRIGHT")
        bar:SetPoint("BOTTOMLEFT", frame, "BOTTOMRIGHT")
    else
        frame:Hide()
        bar.selTab = 0
        bar:SetPoint("TOPLEFT", AuctionHouseFrame, "TOPRIGHT")
        bar:SetPoint("BOTTOMLEFT", AuctionHouseFrame, "BOTTOMRIGHT")
    end
    SetAuctionTabChecked(open)
end

function ToggleAuctionPanel()
    local open = not (auctionPanel and auctionPanel:IsShown())
    settings.auctionPanelOpen = open or nil
    SetAuctionPanelOpen(open)
end

function SetUpAuctionTab()
    if settings.auctionList == false then return end
    if not AuctionHouseFrame then return end
    if not auctionTab then
        auctionPanel = auctionPanel or CreateAuctionPanel(AuctionHouseFrame)
        local bar = GetAuctionSideBar()
        -- Blizzard's side-tab button (the one the world map's quest log uses).
        local ok, tab = pcall(CreateFrame, "Frame", "BarTabAuctionHouseTab", bar,
            "QuestLogTabButtonTemplate")
        if not ok or not tab then
            tab = CreateFrame("Button", "BarTabAuctionHouseTab", bar)
            tab:SetSize(32, 32)
            tab.Icon = tab:CreateTexture(nil, "ARTWORK")
            tab.Icon:SetPoint("CENTER")
        end
        if QuestLogDisplayMode then tab.displayMode = QuestLogDisplayMode.Quests end
        tab.tooltipText = "|cff66ccffBarTab|r shopping list"
        bar.Tabs[#bar.Tabs + 1] = tab
        -- Below the tabs already there (All The Things' sits at the top).
        local slot = #bar.Tabs
        if slot == 1 and C_AddOns and C_AddOns.IsAddOnLoaded
            and C_AddOns.IsAddOnLoaded("AllTheThings") then
            slot = 2 -- leave its spot free even if its tab isn't made yet
        end
        local height = math.max(tab:GetHeight() or 0, 40)
        tab:SetPoint("TOPLEFT", bar, "TOPRIGHT", -2, -52 - (slot - 1) * (height + 4))
        if tab.SetCustomOnMouseUpHandler then
            tab:SetCustomOnMouseUpHandler(ToggleAuctionPanel)
        else
            tab:EnableMouse(true)
            tab:SetScript("OnMouseUp", ToggleAuctionPanel)
        end
        if not tab.tooltipText or not tab.GetScript or not tab:GetScript("OnEnter") then
            tab:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetText("BarTab shopping list")
                ShowSolidTip(GameTooltip)
            end)
            tab:SetScript("OnLeave", function() GameTooltip:Hide() end)
        end
        auctionTab = tab
        AuctionHouseFrame:HookScript("OnHide", function()
            if auctionPanel and auctionPanel:IsShown() then SetAuctionPanelOpen(false) end
        end)
    end
    auctionTab:Show()
    SetAuctionTabChecked(false)
    if settings.auctionPanelOpen then SetAuctionPanelOpen(true) end
end

-- Warning before posting what your crafts need ----------------------------------
-- Posting an auction that leaves you short of what your bars (or your other
-- characters' bars) need asks first: "Copper Bar: your bars need 24 (Copper
-- Mace...), and Ein is short 10. Posting 20 leaves you 6. Post anyway?"
-- settings.auctionWarn (Features tab) turns it off.
function AuctionWarnOn()
    return settings.auctionWarn ~= false
end

-- The warning text for posting quantity of itemID, or nil if it's fine.
function AuctionNeedWarning(itemID, quantity)
    if not itemID or not quantity or quantity <= 0 then return nil end
    local own = (MyKeepCounts() or {})[itemID] or 0
    local altParts, altTotal = {}, 0
    local okAlts, alts = pcall(AltShortfalls)
    local byAlt = {}
    for _, need in ipairs((okAlts and alts) or {}) do
        if need.itemID == itemID and need.short > 0 then
            byAlt[need.to] = (byAlt[need.to] or 0) + need.short
            altTotal = altTotal + need.short
        end
    end
    for name, short in pairs(byAlt) do altParts[#altParts + 1] = name .. " is short " .. short end
    table.sort(altParts)
    local needed = own + altTotal
    if needed <= 0 then return nil end
    local have = CountWhere(itemID, true, false)
    local after = have - quantity
    if after >= needed then return nil end
    local name = GetItemNameByID(itemID) or "This item"
    -- Which of your crafts use it.
    local uses, seen = {}, {}
    for _, item in pairs(trackedItems) do
        if not item.altNeed and not item.container and ItemIDFor(item) == itemID then
            local label = item.recipeName or (item.recipeID and GetRecipeName(item.recipeID))
            if label and not seen[label] then seen[label] = true uses[#uses + 1] = label end
        end
    end
    table.sort(uses)
    local parts = {}
    if own > 0 then
        parts[#parts + 1] = ("your bars need %d%s"):format(own, #uses > 0 and (" (" .. JoinNames(uses, 3) .. ")") or "")
    end
    for _, part in ipairs(altParts) do parts[#parts + 1] = part end
    return ("%s: %s. Posting %d leaves you %d of the %d needed.\n\nPost it anyway?"):format(name,
        table.concat(parts, ", and "), quantity, math.max(0, after), needed)
end

-- Runs post() now, or after you agree to the warning.
function CheckAuctionPost(itemID, quantity, post)
    if not AuctionWarnOn() then return post() end
    local okWarn, text = pcall(AuctionNeedWarning, itemID, quantity)
    if not (okWarn and text) or not (StaticPopupDialogs and StaticPopup_Show) then return post() end
    StaticPopupDialogs.BARTAB_AUCTION_WARN = StaticPopupDialogs.BARTAB_AUCTION_WARN or {
        button1 = "Post anyway",
        button2 = CANCEL or "Cancel",
        OnAccept = function(_, data) if data and data.post then data.post() end end,
        timeout = 0, whileDead = true, hideOnEscape = true,
    }
    StaticPopupDialogs.BARTAB_AUCTION_WARN.text = "BarTab: " .. text:gsub("%%", "%%%%")
    StaticPopup_Show("BARTAB_AUCTION_WARN", nil, nil, { post = post })
end

-- Wraps the sell frames' PostItem: the item and quantity being posted.
local function WrapSellFrame(frame)
    if type(frame) ~= "table" or frame.barTabWarnWrapped or type(frame.PostItem) ~= "function" then return end
    frame.barTabWarnWrapped = true
    local original = frame.PostItem
    frame.PostItem = function(self, ...)
        local args = { ... }
        local itemID, quantity
        local okItem, location = pcall(self.GetItem, self)
        if okItem and location and C_Item and C_Item.GetItemID then
            local okID, id = pcall(C_Item.GetItemID, location)
            itemID = okID and id or nil
        end
        if self.GetQuantity then
            local okQty, qty = pcall(self.GetQuantity, self)
            quantity = okQty and tonumber(qty) or nil
        end
        if not quantity and itemID and location and C_Item and C_Item.GetStackCount then
            local okStack, stack = pcall(C_Item.GetStackCount, location)
            quantity = okStack and stack or 1
        end
        return CheckAuctionPost(itemID, quantity or 1, function() return original(self, unpack(args)) end)
    end
end

function SetUpAuctionWarning()
    local ah = _G.AuctionHouseFrame
    if not ah then return end
    WrapSellFrame(ah.ItemSellFrame)
    WrapSellFrame(ah.CommoditiesSellFrame)
end

auctionWatcher = CreateFrame("Frame")
for _, auctionEvent in ipairs({ "AUCTION_HOUSE_SHOW", "BAG_UPDATE_DELAYED" }) do
    pcall(auctionWatcher.RegisterEvent, auctionWatcher, auctionEvent)
end
auctionWatcher:SetScript("OnEvent", function(_, event)
    if event == "AUCTION_HOUSE_SHOW" then
        -- The auction house window is built on first open; wait a moment.
        C_Timer.After(0.2, function()
            pcall(SetUpAuctionTab)
            Safe("auction warning", SetUpAuctionWarning)()
        end)
    elseif auctionPanel and auctionPanel:IsShown() then
        pcall(UpdateAuctionPanel)
    end
end)

-- A recipe's ingredients without a bar of their own (the Linen Cloth of a
-- Copper Mace tracked with just its Copper Bar), not counting vendor-bought
-- ones unless settings.showVendorMats: { reagent, ... }, and a bar of the
-- recipe to copy settings from.
function UntrackedIngredients(recipeID)
    local tracked, sample = {}, nil
    for _, item in pairs(trackedItems) do
        if item.recipeID == recipeID and not item.container and not item.virtual and not item.altNeed
            and not IsOutputBar(item) then
            tracked[string.lower(item.name)] = true
            if not sample or (item.order or 0) < (sample.order or 0) then sample = item end
        end
    end
    local list = {}
    if not sample then return list end
    for _, reagent in ipairs(GetRecipeReagents(recipeID) or {}) do
        if not tracked[string.lower(reagent.name)] and (settings.showVendorMats
            or not IsVendorMaterial({ name = reagent.name, itemID = reagent.itemID })) then
            list[#list + 1] = reagent
        end
    end
    return list, sample
end

-- Adds bars for those, sized for the crafts the recipe's bars plan, with
-- the same rules (after crafting, stop, count down). quiet: no message;
-- returns whether it added any.
function TrackOtherIngredients(recipeID, quiet)
    local list, sample = UntrackedIngredients(recipeID)
    if #list == 0 then return false end
    local planned = math.max(1, SizedCrafts(sample) or 1)
    local parts = {}
    for index, reagent in ipairs(list) do
        local bar = {}
        for field, value in pairs(sample) do bar[field] = value end
        bar.name, bar.itemID, bar.start = reagent.name, reagent.itemID, 0
        bar.goal = reagent.need * planned
        bar.countFrom, bar.countDone, bar.chainFor = nil, nil, nil
        bar.order = (sample.order or 0) + index * 0.01
        trackedItems[RecipeKey(reagent.name, recipeID)] = bar
        parts[#parts + 1] = bar.goal .. " " .. reagent.name
    end
    NormalizeOrder()
    UpdateBars()
    if not quiet then
        Print(("Also tracking %s for %s."):format(JoinNames(parts, 6),
            GetRecipeName(recipeID) or DisplayName(sample)))
    end
    return true
end

-- Once per character (1.60.1.27): recipes tracked before BarTab tracked
-- whole recipes may have only some of their ingredients; the rest are added.
-- A recipe whose ingredients can't be read yet is tried again when a
-- profession loads. settings.wholeRecipes[character] = true once done.
function CompleteTrackedRecipes()
    settings.wholeRecipes = settings.wholeRecipes or {}
    local me = CharacterKey()
    if settings.wholeRecipes[me] then return end
    local recipes, pending = {}, false
    for _, item in pairs(trackedItems) do
        if item.recipeID and not item.container and not item.virtual and not item.altNeed then
            recipes[item.recipeID] = true
        end
    end
    local completed = {}
    for recipeID in pairs(recipes) do
        local reagents = GetRecipeReagents(recipeID)
        if not reagents or #reagents == 0 then
            pending = true
        elseif TrackOtherIngredients(recipeID, true) then
            completed[#completed + 1] = GetRecipeName(recipeID) or ("recipe " .. recipeID)
        end
    end
    if #completed > 0 then
        table.sort(completed)
        Print("BarTab now tracks whole recipes: added the rest of the ingredients for "
            .. JoinNames(completed, 5) .. ".")
    end
    if not pending then settings.wholeRecipes[me] = true end
end

-- Session summary (/bartab session) --------------------------------------------
-- Since you logged in (a /reload doesn't start a new one): crafts, skill
-- gained, materials gathered, gold spent at vendors and on postage, and
-- your gold overall. Kept per character in settings.sessions[character]:
-- { current = {...}, last = {...} }; the last one is summed up at login.

local function NewSession()
    return { start = time and time() or 0, money = GetMoney and GetMoney() or 0, crafts = {}, skills = {},
        gathered = {}, vendor = 0, postage = 0, letters = 0 }
end

function SessionData()
    settings.sessions = settings.sessions or {}
    local key = CharacterKey()
    local mine = settings.sessions[key] or {}
    settings.sessions[key] = mine
    mine.current = mine.current or NewSession()
    return mine.current, mine
end

-- Notes each profession's skill: where it started (the first time seen) and now.
function SessionNoteSkills(session)
    session = session or SessionData()
    for _, profession in ipairs(AllProfessionSkills()) do
        local entry = session.skills[profession.name]
        if not entry then
            entry = { from = profession.rank }
            session.skills[profession.name] = entry
        end
        entry.to = profession.rank
    end
end

function SessionNoteCraft(spellID)
    local name = spellID and GetRecipeName(spellID)
    if not name then return end
    local session = SessionData()
    session.crafts[name] = (session.crafts[name] or 0) + 1
end

function SessionNoteGathered(name, amount)
    if not (name and amount and amount > 0) then return end
    local session = SessionData()
    session.gathered[name] = (session.gathered[name] or 0) + amount
end

function SessionNoteSpent(kind, copper)
    if not (copper and copper > 0) then return end
    local session = SessionData()
    if kind == "postage" then
        session.postage = session.postage + copper
        session.letters = session.letters + 1
    else
        session.vendor = session.vendor + copper
    end
end

-- "Name 6, Other 4" from { [name] = count }, most first.
local function CountList(counts, most)
    local list = {}
    for name, count in pairs(counts) do list[#list + 1] = { name = name, count = count } end
    table.sort(list, function(a, b)
        if a.count ~= b.count then return a.count > b.count end
        return a.name < b.name
    end)
    local parts = {}
    for _, entry in ipairs(list) do parts[#parts + 1] = entry.count .. " " .. entry.name end
    return JoinNames(parts, most or 6), #list
end

-- The summary as chat lines; nil if nothing happened.
function SessionLines(session, title)
    local lines, any = {}, false
    local seconds = (session.ended or (time and time()) or 0) - (session.start or 0)
    local crafts, craftCount = CountList(session.crafts)
    if craftCount > 0 then lines[#lines + 1] = "  Crafted " .. crafts .. "."; any = true end
    local skills = {}
    for name, entry in pairs(session.skills) do
        if entry.to and entry.from and entry.to > entry.from then
            skills[#skills + 1] = ("%s %d to %d"):format(name, entry.from, entry.to)
        end
    end
    table.sort(skills)
    if #skills > 0 then lines[#lines + 1] = "  Skill: " .. table.concat(skills, ", ") .. "."; any = true end
    local gathered, gatheredCount = CountList(session.gathered, 8)
    if gatheredCount > 0 then lines[#lines + 1] = "  Gathered " .. gathered .. "."; any = true end
    local spent = {}
    if session.vendor > 0 then spent[#spent + 1] = MoneyText(session.vendor) .. " at vendors" end
    if session.postage > 0 then
        spent[#spent + 1] = ("%s on postage (%d %s)"):format(MoneyText(session.postage), session.letters,
            session.letters == 1 and "letter" or "letters")
    end
    if #spent > 0 then lines[#lines + 1] = "  Spent " .. table.concat(spent, " and ") .. "."; any = true end
    local now = session.endMoney or (GetMoney and GetMoney()) or session.money
    local change = now - (session.money or now)
    if change ~= 0 then
        lines[#lines + 1] = "  Gold overall: " .. (change > 0 and "+" or "-") .. MoneyText(math.abs(change)) .. "."
    end
    if not any then return nil end
    table.insert(lines, 1, ("%s (%s):"):format(title, FormatDuration(math.max(60, seconds)):gsub("^about ", "")))
    return lines
end

function ShowSession(which)
    local session, mine = SessionData()
    if which == "last" then
        session = mine.last
        if not session then Print("No earlier session recorded on this character yet.") return end
    else
        SessionNoteSkills(session)
    end
    local lines = SessionLines(session, which == "last" and "Last session" or "This session")
    if not lines then
        Print(which == "last" and "Nothing crafted or gathered last session." or "Nothing crafted or gathered yet this session.")
        return
    end
    Print(lines[1])
    for i = 2, #lines do DEFAULT_CHAT_FRAME:AddMessage(lines[i]) end
end

sessionWatcher = CreateFrame("Frame")
sessionWatcher.barTabOwn = true
pcall(sessionWatcher.RegisterEvent, sessionWatcher, "PLAYER_ENTERING_WORLD")
pcall(sessionWatcher.RegisterEvent, sessionWatcher, "PLAYER_LOGOUT")
pcall(sessionWatcher.RegisterEvent, sessionWatcher, "SKILL_LINES_CHANGED")
sessionWatcher:SetScript("OnEvent", function(_, event, isInitialLogin)
    if not settings then return end
    if event == "PLAYER_ENTERING_WORLD" then
        local _, mine = SessionData()
        if isInitialLogin then
            -- A new session; the one before is kept as "last".
            mine.last = mine.current
            mine.current = NewSession()
            if mine.last and settings.sessionAtLogin ~= false then
                C_Timer.After(4, function()
                    local lines = mine.last and SessionLines(mine.last, "Last session")
                    if lines then
                        Print(lines[1])
                        for i = 2, #lines do DEFAULT_CHAT_FRAME:AddMessage(lines[i]) end
                    end
                end)
            end
        end
        -- Professions' skill can read empty for a moment at login.
        C_Timer.After(3, function() Safe("session", SessionNoteSkills)() end)
    elseif event == "SKILL_LINES_CHANGED" then
        Safe("session", SessionNoteSkills)()
    elseif event == "PLAYER_LOGOUT" then
        local session = SessionData()
        pcall(SessionNoteSkills, session)
        session.ended = time and time() or 0
        session.endMoney = GetMoney and GetMoney() or nil
    end
end)

-- Stops shopping (and mailing) for another character's recipe, or for the
-- character altogether ("all").
function SkipAltShopping(character, recipeID)
    settings.altShopSkip = settings.altShopSkip or {}
    local skip = settings.altShopSkip[character] or {}
    settings.altShopSkip[character] = skip
    if recipeID == "all" then
        skip.all = true
    else
        skip.recipes = skip.recipes or {}
        skip.recipes[recipeID] = true
    end
    SyncAltNeedBars()
end

-- How many things are hidden or skipped, and putting them all back.
function AltShopHiddenCount()
    local count = 0
    for _ in pairs(settings.altShopHidden or {}) do count = count + 1 end
    for _, skip in pairs(settings.altShopSkip or {}) do
        if skip.all then count = count + 1 end
        for _ in pairs(skip.recipes or {}) do count = count + 1 end
    end
    return count
end

function ResetAltShopHidden()
    settings.altShopHidden, settings.altShopSkip = nil, nil
    Safe("alt shopping", SyncAltNeedBars)()
end

-- Tracking a recipe (the profession window's "Track in BarTab", the BarTab
-- button's Track this recipe, or the game's Track Recipe on the recipe
-- list's right-click menu): the whole recipe, every ingredient but the
-- vendor-bought ones, for one craft, straight away. (Right-click its bar to
-- watch just one ingredient.)
function TrackRecipeQuick(recipeID)
    if not recipeID then return end
    local profession, skillLineID = LoadedProfession()
    if not profession then profession, skillLineID = RecipeProfession(recipeID) end
    if profession then
        local reagents = GetRecipeReagents(recipeID)
        if reagents and #reagents > 0 then
            local picks, any = {}, false
            for index, reagent in ipairs(reagents) do
                if settings.showVendorMats or not IsVendorMaterial({ name = reagent.name, itemID = reagent.itemID }) then
                    picks[index], any = true, true
                end
            end
            if not any then
                for index in ipairs(reagents) do picks[index] = true end
            end
            local name = TrackRecipeForAppearance(recipeID, GetRecipeOutput(recipeID), profession, skillLineID,
                picks, nil, "track", 1)
            CraftLog("tracked " .. tostring(recipeID) .. " (" .. tostring(name) .. ")")
            if name then
                UpdateBars()
                Print("Tracking " .. name .. " (one craft). Right-click its bar for crafts, rules, or to watch just one ingredient.")
                return
            end
        end
    end
    TrackWithOptions(recipeID)
end

-- The game's own recipe tracking (Track Recipe on the recipe list's
-- right-click menu) goes to BarTab instead, with "Track Recipe tracks in
-- BarTab" on: the game's tracking is undone and BarTab tracks the recipe.
-- (Untracking is left alone: the game untracks recipes for its own reasons.)
if C_TradeSkillUI and C_TradeSkillUI.SetRecipeTracked and hooksecurefunc then
    hooksecurefunc(C_TradeSkillUI, "SetRecipeTracked", function(recipeID, tracked, isRecraft)
        if redirectingTracking or not tracked or isRecraft then return end
        if not (settings and settings.trackCheckboxBarTab) then return end
        redirectingTracking = true
        pcall(C_TradeSkillUI.SetRecipeTracked, recipeID, false, isRecraft)
        redirectingTracking = false
        if not IsTrackedRecipe(recipeID) then Safe("track recipe", TrackRecipeQuick)(recipeID) end
    end)
end


-- Restocking -------------------------------------------------------------------
-- /bartab restock: what this character's bars are short of, and where to get
-- it: your bank, your other characters, making it, gathering it, a vendor or
-- the auction house. /bartab ask: ask your other characters for what they
-- hold; they're offered it at their next mailbox (or bank), even if their own
-- bars would keep it or mailing for others is off on them.
-- settings.requests[holder]["Ein-Realm:2770"] = { to, itemID, name, count, time }.

-- Your other characters on this realm and faction, sorted.
function OtherCharacters()
    local me = CharacterKey()
    local myRealm = me:match("%-(.*)$")
    local myFaction = UnitFactionGroup and UnitFactionGroup("player")
    local list = {}
    for key, snapshot in pairs(settings.inventory or {}) do
        if key ~= me and key:match("%-(.*)$") == myRealm
            and not (snapshot.faction and myFaction and snapshot.faction ~= myFaction) then
            list[#list + 1] = key
        end
    end
    table.sort(list)
    return list
end

-- What you're short of in your bags: { { name, itemID, count } }.
function RestockNeeds()
    local short, names, ids = GetShortages(true)
    local idFor = {}
    for id, key in pairs(ids) do idFor[key] = id end
    local list = {}
    for key, count in pairs(short) do
        local name = names[key] or key
        local id = idFor[key] or ResolveItemID(name)
        if count > 0 then list[#list + 1] = { name = name, itemID = id, count = count } end
    end
    table.sort(list, function(a, b) return a.name < b.name end)
    return list
end

function MyBankCount(itemID)
    if not itemID then return 0 end
    if bankWindowOpen then return BankItemCounts()[itemID] or 0 end
    local ok, total = pcall(CountWhere, itemID, true, false)
    local bags = ScanBags().byID[itemID] or 0
    if ok and total then return math.max(0, total - bags) end
    local snapshot = settings.inventory and settings.inventory[CharacterKey()]
    return (snapshot and snapshot.bank and snapshot.bank[itemID]) or 0
end

-- Who else has it: { { key, name, bags, bank } }, most first.
function HoldersOf(itemID)
    local list = {}
    if not itemID then return list end
    for _, key in ipairs(OtherCharacters()) do
        local snapshot = settings.inventory[key]
        local bags = (snapshot.bags or {})[itemID] or 0
        local bank = (snapshot.bank or {})[itemID] or 0
        if bags + bank > 0 then
            list[#list + 1] = { key = key, name = CharacterName(key), bags = bags, bank = bank }
        end
    end
    table.sort(list, function(a, b) return a.bags + a.bank > b.bags + b.bank end)
    return list
end

function RequestsFor(holder)
    settings.requests = settings.requests or {}
    settings.requests[holder] = settings.requests[holder] or {}
    return settings.requests[holder]
end

function RequestKey(to, itemID) return tostring(to) .. ":" .. tostring(itemID) end

-- { bank = {}, others = {}, make = {}, gather = {}, vendor = {}, auction = {} },
-- each a list of { text, name, itemID, count }.
function RestockPlan()
    local plan = { bank = {}, others = {}, make = {}, gather = {}, vendor = {}, auction = {} }
    local function Add(group, need, count, text)
        plan[group][#plan[group] + 1] = { text = text, name = need.name, itemID = need.itemID, count = count }
    end
    local me = CharacterKey()
    local mine = settings.producers and settings.producers[me]
    local okSkills, skills = pcall(AllGatherSkills)
    skills = (okSkills and skills) or {}
    for _, need in ipairs(RestockNeeds()) do
        local left = need.count
        local inBank = math.min(left, MyBankCount(need.itemID))
        if inBank > 0 then
            Add("bank", need, inBank, inBank .. " " .. need.name)
            left = left - inBank
        end
        if left > 0 then
            for _, holder in ipairs(HoldersOf(need.itemID)) do
                if left <= 0 then break end
                local take = math.min(left, holder.bags + holder.bank)
                local asked = RequestsFor(holder.key)[RequestKey(me, need.itemID)]
                local where = holder.bags > 0 and (holder.bank > 0 and "bags and bank" or "bags") or "bank"
                Add("others", need, take, ("%d %s from %s (%s%s)"):format(take, need.name, holder.name,
                    where, asked and ", asked" or ""))
                left = left - take
            end
        end
        if left > 0 then
            local producer = need.itemID and mine and mine[need.itemID]
            local okGather, gather = pcall(CanGather, need.itemID, need.name, skills)
            if producer then
                -- The recipe's name only when it says more than the item's (Smelt Copper).
                local recipe = producer.recipeName
                Add("make", need, left, left .. " " .. need.name
                    .. ((recipe and recipe ~= need.name) and (" (" .. recipe .. ")") or ""))
            elseif okGather and gather then
                local holder = skills[string.lower(gather)]
                Add("gather", need, left, ("%d %s (%s)"):format(left, need.name,
                    type(holder) == "string" and (holder .. "'s " .. gather) or ("your " .. gather)))
            elseif IsVendorMaterial({ itemID = need.itemID, name = need.name }) then
                local price = need.itemID and VendorBuyPrice(need.itemID)
                Add("vendor", need, left, ("%d %s%s"):format(left, need.name,
                    price and (" (" .. MoneyText(price * left) .. ")") or ""))
            else
                local price = need.itemID and AuctionPrice(need.itemID)
                Add("auction", need, left, ("%d %s%s"):format(left, need.name,
                    price and (" (about " .. MoneyText(price * left) .. ")") or ""))
            end
        end
    end
    return plan
end

RESTOCK_GROUPS = {
    { key = "bank", name = "Your bank" },
    { key = "others", name = "Your other characters" },
    { key = "make", name = "Make it" },
    { key = "gather", name = "Gather it" },
    { key = "vendor", name = "Vendor" },
    { key = "auction", name = "Auction house" },
}

-- The restock window: what your bars are short of, a line per item under each
-- group (scroll for more), with
-- Ask beside your other characters and a Search button on auction house lines
-- while the auction house is open. Redraws as your bags change.
RESTOCK_ROWS = 30

local function RestockRow(frame, index)
    local row = frame.rows[index]
    if row then return row end
    row = CreateFrame("Frame", nil, frame)
    row:SetSize(400, 18)
    row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.text:SetPoint("LEFT", 0, 0)
    row.text:SetJustifyH("LEFT")
    if row.text.SetWordWrap then row.text:SetWordWrap(false) end
    row.button = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
    row.button:SetSize(64, 18)
    row.button:SetPoint("RIGHT", 0, 0)
    row.text:SetPoint("RIGHT", row.button, "LEFT", -6, 0)
    frame.rows[index] = row
    return row
end

function ShowRestock()
    Safe("requests", PruneMyRequests)()
    local frame = restockFrame
    if not frame then
        local ok
        ok, frame = pcall(CreateBarTabWindow, "BarTabRestockFrame")
        if not ok then
            frame = CreateFrame("Frame", "BarTabRestockFrame", UIParent, "BackdropTemplate")
            frame:SetBackdrop({ bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
                edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border", tile = true, tileSize = 32,
                edgeSize = 32, insets = { left = 11, right = 12, top = 12, bottom = 11 } })
            local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
            close:SetPoint("TOPRIGHT", -4, -4)
        end
        frame:SetFrameStrata("DIALOG")
        frame:SetMovable(true)
        frame:EnableMouse(true)
        frame:RegisterForDrag("LeftButton")
        frame:SetScript("OnDragStart", frame.StartMoving)
        frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
        frame:SetClampedToScreen(true)
        tinsert(UISpecialFrames, "BarTabRestockFrame")
        frame.title = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        frame.title:SetPoint("TOP", 0, -6)
        frame.title:SetText("BarTab: restock")
        frame.intro = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        frame.intro:SetPoint("TOPLEFT", 18, -32)
        frame.intro:SetWidth(404)
        frame.intro:SetJustifyH("LEFT")
        frame.rows = {}
        frame.more = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        frame:SetPoint("CENTER")
        -- More than fits: the mouse wheel scrolls.
        frame:EnableMouseWheel(true)
        frame:SetScript("OnMouseWheel", function(self, delta)
            self.offset = (self.offset or 0) - delta * 3
            Safe("restock", DrawRestock)()
        end)
        -- Bags changed (you took something out, crafted, bought): redraw.
        frame:RegisterEvent("BAG_UPDATE_DELAYED")
        -- The auction house opening or closing shows or hides Search buttons.
        for _, event in ipairs({ "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED" }) do
            pcall(frame.RegisterEvent, frame, event)
        end
        frame:SetScript("OnEvent", function(self)
            if self:IsShown() and not self.pending then
                self.pending = true
                C_Timer.After(0.5, function()
                    self.pending = nil
                    if self:IsShown() then Safe("restock", DrawRestock)() end
                end)
            end
        end)
        restockFrame = frame
    end
    DrawRestock()
    frame:Show()
end

function DrawRestock()
    local frame = restockFrame
    if not frame then return end
    local plan = RestockPlan()
    local lines = {}
    for _, group in ipairs(RESTOCK_GROUPS) do
        local entries = plan[group.key]
        if #entries > 0 then
            local header = { header = group.name }
            if group.key == "others" then
                header.button, header.action = "Ask...", function() Safe("requests", ShowAskWindow)() end
            end
            lines[#lines + 1] = header
            for _, entry in ipairs(entries) do
                local line = { text = entry.text }
                if group.key == "auction" and AuctionHouseOpen() then
                    line.button, line.action = "Search", function() SearchAuctionHouse(entry.name) end
                end
                lines[#lines + 1] = line
            end
        end
    end
    frame.intro:SetText(#lines > 0 and "What your bars are short of in your bags, and where to get it:"
        or "Your bags have everything your bars need.")
    local most = math.max(0, #lines - RESTOCK_ROWS)
    frame.offset = math.max(0, math.min(frame.offset or 0, most))
    local shown = math.min(#lines, RESTOCK_ROWS)
    for index = 1, shown do
        local line, row = lines[index + frame.offset], RestockRow(frame, index)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", line.header and 16 or 28, -50 - (index - 1) * 19)
        row:SetWidth(line.header and 404 or 392)
        if line.header then
            row.text:SetText("|cffffd200" .. line.header .. "|r")
        else
            row.text:SetText(line.text)
        end
        if line.button then
            row.button:SetText(line.button)
            row.button:SetScript("OnClick", line.action)
            row.button:Show()
        else
            row.button:Hide()
        end
        row:Show()
    end
    for index = shown + 1, #frame.rows do frame.rows[index]:Hide() end
    local bottom = -50 - shown * 19
    frame.more:ClearAllPoints()
    frame.more:SetPoint("TOPLEFT", 22, bottom - 2)
    local below = #lines - frame.offset - shown
    local above = frame.offset
    frame.more:SetText((below > 0 or above > 0) and ((below > 0 and ("Scroll for " .. below .. " more") or "Scroll up for the rest")
        .. (above > 0 and below > 0 and (" (" .. above .. " above)") or "")) or "")
    if #lines > shown then bottom = bottom - 16 end
    frame:SetSize(440, -bottom + 16)
end

-- /bartab ask: a window of what your other characters hold that you're short
-- of (after your bank); ticked rows (all, to start) become requests to
-- them; unticking one you asked for earlier cancels it.
function ShowAskWindow()
    Safe("requests", PruneMyRequests)()
    local me = CharacterKey()
    local rows = {}
    for _, need in ipairs(RestockNeeds()) do
        local left = need.count - MyBankCount(need.itemID)
        if left > 0 then
            for _, holder in ipairs(HoldersOf(need.itemID)) do
                if left <= 0 then break end
                local has = holder.bags + holder.bank
                local asked = RequestsFor(holder.key)[RequestKey(me, need.itemID)]
                local count = asked and asked.count or math.min(left, has)
                rows[#rows + 1] = { entry = { holder = holder.key, itemID = need.itemID, name = need.name, count = count },
                    count = count, max = has, checked = true,
                    label = need.name .. " from " .. holder.name, note = holder.name .. " has " .. has }
                left = left - math.min(left, has)
            end
        end
    end
    -- Requests you made that no longer show (you have enough now): still listed, to cancel.
    for _, holder in ipairs(OtherCharacters()) do
        for _, request in pairs(RequestsFor(holder)) do
            if request.to == me then
                local listed = false
                for _, row in ipairs(rows) do
                    if row.entry.holder == holder and row.entry.itemID == request.itemID then listed = true end
                end
                if not listed then
                    rows[#rows + 1] = { entry = { holder = holder, itemID = request.itemID, name = request.name,
                        count = request.count }, count = request.count, max = math.max(request.count, 999), checked = true,
                        label = request.name .. " from " .. CharacterName(holder), note = "asked earlier" }
                end
            end
        end
    end
    if #rows == 0 then
        Print("Your other characters don't have anything your bars are short of (as of their last login).")
        return
    end
    ShowItemPrompt({
        kind = "ask",
        title = "BarTab: ask your other characters",
        intro = "Tick what to ask for; they're offered it at their next mailbox:",
        emptyText = "No requests; any you had are cancelled.",
        footer = "Counts are from each character's last login. Unticking a request cancels it.",
        button = "Ask",
        -- Beside the restock window when that's where you came from.
        anchor = (restockFrame and restockFrame:IsShown()) and restockFrame or false,
        more = "/bartab ask",
        rows = rows,
        onUntick = function(entry, ticked)
            if not ticked then RequestsFor(entry.holder)[RequestKey(me, entry.itemID)] = nil end
        end,
        onAccept = function(chosen)
            local parts = {}
            for _, entry in ipairs(chosen) do
                RequestsFor(entry.holder)[RequestKey(me, entry.itemID)] = { to = me, itemID = entry.itemID,
                    name = entry.name, count = entry.count, time = time and time() or 0 }
                parts[#parts + 1] = entry.count .. " " .. entry.name .. " from " .. CharacterName(entry.holder)
            end
            Print("Asked for " .. JoinNames(parts, 6) .. ". BarTab offers it to them at their next mailbox or bank.")
        end,
    })
end

-- Holder side: requests to this character, as mail sends (what's in your bags).
function RequestSends(scan)
    local list = {}
    local me = CharacterKey()
    scan = scan or ScanBags()
    for _, request in pairs(RequestsFor(me)) do
        local have = scan.byID[request.itemID] or 0
        if request.to ~= me and have > 0 then
            list[#list + 1] = { to = CharacterName(request.to), character = request.to, itemID = request.itemID,
                name = request.name, count = math.min(request.count, have), note = "asked" }
        end
    end
    return list
end

-- What's asked for that's in your bank rather than your bags.
function RequestBankWithdrawals()
    local list = {}
    local me = CharacterKey()
    local scan = ScanBags()
    local bank = BankItemCounts()
    for _, request in pairs(RequestsFor(me)) do
        local short = request.count - (scan.byID[request.itemID] or 0)
        local take = math.min(short, bank[request.itemID] or 0)
        if take > 0 then
            list[#list + 1] = { name = request.name, itemID = request.itemID, count = take,
                forAlts = CharacterName(request.to) .. " (asked)" }
        end
    end
    return list
end

-- After a letter goes: what it carried comes off the requests to that character.
function NoteRequestsMailed(letter)
    local requests = RequestsFor(CharacterKey())
    for _, item in ipairs(letter.items or {}) do
        local key = RequestKey(letter.character, item.itemID)
        local request = requests[key]
        if request and (item.sentNow or 0) > 0 then
            request.count = request.count - item.sentNow
            if request.count <= 0 then requests[key] = nil end
        end
    end
end

-- Requester side: requests for what you're no longer short of in your bags
-- go away (the mail arrived, or you got it another way); the rest shrink to
-- what you're still short.
function PruneMyRequests()
    local me = CharacterKey()
    local short = {}
    for _, need in ipairs(RestockNeeds()) do
        if need.itemID then short[need.itemID] = need.count end
    end
    for holder, requests in pairs(settings.requests or {}) do
        for key, request in pairs(requests) do
            if request.to == me then
                local still = short[request.itemID]
                if not still or still <= 0 then
                    requests[key] = nil
                elseif still < request.count then
                    request.count = still
                end
            end
        end
        if not next(requests) then settings.requests[holder] = nil end
    end
end

function RequestNotice()
    if settings.requestNotices == false then return end
    local parts = {}
    for _, request in pairs(RequestsFor(CharacterKey())) do
        parts[#parts + 1] = request.count .. " " .. request.name .. " for " .. CharacterName(request.to)
    end
    if #parts == 0 then return end
    table.sort(parts)
    Print("Your other characters asked for " .. JoinNames(parts, 6)
        .. ". BarTab offers it at a mailbox (and takes it out of the bank for you).")
end


-- Craft requests -------------------------------------------------------------------
-- /bartab request: browse what your other characters can craft (their recipes
-- as of the last time they opened each profession) and ask one of them to
-- make something. The crafter gets a note at login and, unless they turn it
-- off (CharSetting("requestBars")), bars for the crafts, marked "for Ein" and
-- removed once done. What they make is offered in their mail window
-- ("requested") and the request clears as it's mailed. Items that bind when
-- picked up can't be mailed: BarTab warns when you ask.
-- settings.craftRequests[crafter]["Ein-Realm:2865"] =
--   { to, recipeID, itemID, item, recipe, profession, count, sent, bop, time }

function CraftRequestsFor(crafter)
    settings.craftRequests = settings.craftRequests or {}
    settings.craftRequests[crafter] = settings.craftRequests[crafter] or {}
    return settings.craftRequests[crafter]
end

-- From the item's data, or failing that its tooltip ("Binds when picked up").
function ItemBindsOnPickup(itemID)
    if not itemID then return false end
    local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if getInfo then
        local results = { pcall(getInfo, itemID) }
        if results[1] and results[15] == 1 then return true end
    end
    local ok, facts = pcall(ItemTooltipFacts, itemID)
    return ok and facts and facts.bop or false
end

-- Recipes a character knows that make something: { { itemID, entry } }, sorted.
function CraftableBy(character, search, profession)
    local list = {}
    local wanted = search and search ~= "" and string.lower(search) or nil
    for itemID, entry in pairs((settings.producers and settings.producers[character]) or {}) do
        local name = entry.name or GetItemNameByID(itemID) or entry.recipeName or ("item " .. itemID)
        if (not profession or entry.profession == profession) and (not wanted
            or string.find(string.lower(name), wanted, 1, true)
            or string.find(string.lower(entry.recipeName or ""), wanted, 1, true)) then
            -- The color the crafter last saw (the scan, or their bars).
            local seen = settings.recipeColors and settings.recipeColors[character]
            list[#list + 1] = { itemID = itemID, entry = entry, name = name,
                color = entry.color or (seen and seen[entry.recipeID]) }
        end
    end
    -- Profession, then category in the profession window's order (where its
    -- first recipe sits), then the recipe's own place (or its name).
    local categoryFirst = {}
    for _, craft in ipairs(list) do
        local key = (craft.entry.profession or "") .. "\0" .. (craft.entry.category or "")
        local position = craft.entry.position or math.huge
        if not categoryFirst[key] or position < categoryFirst[key] then categoryFirst[key] = position end
    end
    table.sort(list, function(a, b)
        if (a.entry.profession or "") ~= (b.entry.profession or "") then
            return (a.entry.profession or "") < (b.entry.profession or "")
        end
        local ka = (a.entry.profession or "") .. "\0" .. (a.entry.category or "")
        local kb = (b.entry.profession or "") .. "\0" .. (b.entry.category or "")
        if ka ~= kb then
            if categoryFirst[ka] ~= categoryFirst[kb] then return categoryFirst[ka] < categoryFirst[kb] end
            return ka < kb
        end
        -- Orange first, then yellow, green, gray (the colors as of the
        -- crafter's last look at the profession), then the window's order.
        local ra, rb = COLOR_RANK[a.color or ""] or 5, COLOR_RANK[b.color or ""] or 5
        if ra ~= rb then return ra < rb end
        local pa, pb = a.entry.position or math.huge, b.entry.position or math.huge
        if pa ~= pb then return pa < pb end
        return a.name < b.name
    end)
    return list
end

-- Whether you (the character you're on) could use an item: nothing on its
-- tooltip in red, the game's color for a requirement you don't meet
-- (level, armor or weapon type, class, profession). Unknown (not loaded
-- yet) counts as usable. Remembered per item until your level changes.
usableCache = { level = nil, items = {} }
local function IsRed(r, g, b)
    return r and g and b and r > 0.9 and g < 0.3 and b < 0.3
end

-- What an item's tooltip says that matters here: usable (nothing in red)
-- and soulbound on pickup ("Binds when picked up"). nil while it isn't
-- loaded. Remembered per item until your level changes.
function ItemTooltipFacts(itemID)
    local level = UnitLevel and UnitLevel("player") or 0
    if usableCache.level ~= level then usableCache = { level = level, items = {} } end
    if usableCache.items[itemID] ~= nil then return usableCache.items[itemID] end
    local facts, known = { usable = true, bop = false }, false
    local bopText = string.lower(_G.ITEM_BIND_ON_PICKUP or "Binds when picked up")
    local function Line(text, r, g, b)
        if not text or text == "" then return end
        known = true
        if IsRed(r, g, b) then facts.usable = false end
        if string.lower(text) == bopText then facts.bop = true end
    end
    local surface = TooltipUtil and TooltipUtil.SurfaceArgs
    local getter = C_TooltipInfo and (C_TooltipInfo.GetItemByID or C_TooltipInfo.GetHyperlink)
    if getter then
        local arg = C_TooltipInfo.GetItemByID and itemID or ("item:" .. itemID)
        local ok, data = pcall(getter, arg)
        if ok and type(data) == "table" then
            if surface then pcall(surface, data) end
            for _, line in ipairs(data.lines or {}) do
                if surface and not line.leftText then pcall(surface, line) end
                local lc, rc = type(line.leftColor) == "table" and line.leftColor or {},
                    type(line.rightColor) == "table" and line.rightColor or {}
                Line(line.leftText, lc.r, lc.g, lc.b)
                Line(line.rightText, rc.r, rc.g, rc.b)
            end
        end
    end
    if not known then
        -- No tooltip data: a hidden tooltip, reading each line and its color.
        local tip = GetScanTooltip and GetScanTooltip()
        if tip and tip.SetHyperlink then
            tip:SetOwner(_G.WorldFrame or UIParent, "ANCHOR_NONE")
            tip:ClearLines()
            if pcall(tip.SetHyperlink, tip, "item:" .. itemID) then
                for i = 1, (tip.NumLines and tip:NumLines()) or 0 do
                    for _, side in ipairs({ "Left", "Right" }) do
                        local text = _G["BarTabScanTooltipText" .. side .. i]
                        if text and text.GetText then Line(text:GetText(), text:GetTextColor()) end
                    end
                end
            end
        end
    end
    if not known then
        if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, itemID) end
        return nil -- not remembered: ask again once it's loaded
    end
    usableCache.items[itemID] = facts
    return facts
end

function UsableByMe(itemID)
    local facts = ItemTooltipFacts(itemID)
    return not facts or facts.usable
end

function AddCraftRequest(crafter, itemID, count)
    local entry = settings.producers and settings.producers[crafter] and settings.producers[crafter][itemID]
    if not entry or not count or count < 1 then return end
    local me = CharacterKey()
    local name = entry.name or GetItemNameByID(itemID) or entry.recipeName
    local key = RequestKey(me, entry.recipeID)
    local requests = CraftRequestsFor(crafter)
    local existing = requests[key]
    requests[key] = { to = me, recipeID = entry.recipeID, itemID = itemID, item = name, recipe = entry.recipeName,
        profession = entry.profession, count = (existing and existing.count or 0) + count, sent = existing and existing.sent or 0,
        bop = ItemBindsOnPickup(itemID) or nil, time = time and time() or 0 }
    Print(("Asked %s for %d %s. They'll see it at login%s."):format(CharacterName(crafter), requests[key].count, name,
        requests[key].bop and "; it binds when picked up, so they can't mail it to you" or " and can mail it to you"))
    if requestFrame and requestFrame:IsShown() then Safe("requests", DrawRequestWindow)() end
end

-- Your other characters who know a recipe (as of their last look at the
-- profession), for "Ask ... to craft this": { { key, itemID } }. Not for
-- what binds when picked up: it couldn't be mailed to you.
function CraftersOfRecipe(recipeID)
    local list = {}
    if not recipeID then return list end
    for _, key in ipairs(OtherCharacters()) do
        for itemID, entry in pairs((settings.producers and settings.producers[key]) or {}) do
            if entry.recipeID == recipeID then
                local okBop, bop = pcall(ItemBindsOnPickup, itemID)
                if not (okBop and bop) then list[#list + 1] = { key = key, itemID = itemID } end
                break
            end
        end
    end
    return list
end

function AskCraftRequestCount(crafter, itemID)
    if not (StaticPopupDialogs and StaticPopup_Show) then
        AddCraftRequest(crafter, itemID, 1)
        return
    end
    local entry = settings.producers[crafter][itemID]
    local name = entry.name or GetItemNameByID(itemID) or entry.recipeName
    StaticPopupDialogs.BARTAB_CRAFT_REQUEST = StaticPopupDialogs.BARTAB_CRAFT_REQUEST or {
        text = "Ask %s to make how many %s?",
        button1 = "Ask",
        button2 = CANCEL or "Cancel",
        hasEditBox = true,
        maxLetters = 4,
        OnShow = function(self)
            local box = self.editBox or self.EditBox
            if box then box:SetText("1") box:HighlightText() box:SetFocus() end
        end,
        OnAccept = function(self, data)
            local box = self.editBox or self.EditBox
            AddCraftRequest(data.crafter, data.itemID, math.floor(tonumber(box and box:GetText() or "") or 0))
        end,
        EditBoxOnEnterPressed = function(box, data)
            local parent = box:GetParent()
            data = data or parent.data
            AddCraftRequest(data.crafter, data.itemID, math.floor(tonumber(box:GetText()) or 0))
            parent:Hide()
        end,
        EditBoxOnEscapePressed = function(box) box:GetParent():Hide() end,
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
    }
    local note = ItemBindsOnPickup(itemID)
        and ("\n\n|cffff8040" .. name .. " binds when picked up: " .. CharacterName(crafter) .. " can't mail it to you.|r") or ""
    local dialog = StaticPopup_Show("BARTAB_CRAFT_REQUEST", CharacterName(crafter), name .. note,
        { crafter = crafter, itemID = itemID })
    if dialog then dialog.data = { crafter = crafter, itemID = itemID } end
end

-- The request window -----------------------------------------------------------------
-- One size: your other characters down the left (click one), a tab per
-- profession across the top (and All), a search box, the recipes (a page at
-- a time), and at the bottom your open requests and what's asked of you.
REQUEST_WIDTH, REQUEST_HEIGHT = 660, 480
REQUEST_LEFT = 150          -- width of the character column
REQUEST_LIST_ROWS = 12
REQUEST_BOTTOM_ROWS = 5
REQUEST_CRAFTER_ROWS = 13     -- two lines each: name, then what waits on them
REQUEST_TABS = 6

local function RequestRow(frame, index)
    local row = frame.rows[index]
    if row then return row end
    row = CreateFrame("Frame", nil, frame)
    row:SetSize(REQUEST_WIDTH - REQUEST_LEFT - 50, 18)
    row.button = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
    row.button:SetSize(64, 18)
    row.button:SetPoint("RIGHT", 0, 0)
    row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.text:SetPoint("LEFT", 0, 0)
    row.text:SetPoint("RIGHT", row.button, "LEFT", -6, 0)
    row.text:SetJustifyH("LEFT")
    if row.text.SetWordWrap then row.text:SetWordWrap(false) end
    -- A section heading: click to collapse or open it.
    row:SetScript("OnMouseUp", function(self)
        if self.sectionKey and requestFrame then
            requestFrame.collapsed = requestFrame.collapsed or {}
            requestFrame.collapsed[self.sectionKey] = not requestFrame.collapsed[self.sectionKey] or nil
            DrawRequestWindow()
        end
    end)
    -- Hover: the item's own tooltip, as in your bags.
    row:EnableMouse(true)
    row:SetScript("OnEnter", function(self)
        if not self.itemID then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if GameTooltip.SetItemByID then
            GameTooltip:SetItemByID(self.itemID)
        else
            GameTooltip:SetHyperlink("item:" .. self.itemID)
        end
        ShowSolidTip(GameTooltip)
    end)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    frame.rows[index] = row
    return row
end

-- The professions BarTab has seen a character's recipes for, sorted.
function CrafterProfessions(character)
    local seen, list = {}, {}
    for _, entry in pairs((settings.producers and settings.producers[character]) or {}) do
        if entry.profession and not seen[entry.profession] then
            seen[entry.profession] = true
            list[#list + 1] = entry.profession
        end
    end
    table.sort(list)
    return list
end

-- Your other characters who have recipes BarTab has seen.
-- What's waiting on a character: craft requests they're to make and asks for
-- what they hold, each { item, count, to }; and what they've requested and
-- asked of others, each { item, count, from }.
function RequestsWaitingOn(key)
    local crafts, asks = {}, {}
    for _, request in pairs((settings.craftRequests and settings.craftRequests[key]) or {}) do
        local left = (request.count or 0) - (request.sent or 0)
        if left > 0 then
            crafts[#crafts + 1] = { item = request.item or tostring(request.itemID), count = left, to = request.to }
        end
    end
    for _, request in pairs((settings.requests and settings.requests[key]) or {}) do
        if (request.count or 0) > 0 then
            asks[#asks + 1] = { item = request.name or tostring(request.itemID), count = request.count, to = request.to }
        end
    end
    local function ByItem(a, b) if a.item ~= b.item then return a.item < b.item end return (a.to or "") < (b.to or "") end
    table.sort(crafts, ByItem); table.sort(asks, ByItem)
    return crafts, asks
end

function RequestsMadeBy(key)
    local crafts, asks = {}, {}
    for crafter, list in pairs(settings.craftRequests or {}) do
        for _, request in pairs(list) do
            local left = (request.count or 0) - (request.sent or 0)
            if request.to == key and left > 0 then
                crafts[#crafts + 1] = { item = request.item or tostring(request.itemID), count = left, from = crafter }
            end
        end
    end
    for holder, list in pairs(settings.requests or {}) do
        for _, request in pairs(list) do
            if request.to == key and (request.count or 0) > 0 then
                asks[#asks + 1] = { item = request.name or tostring(request.itemID), count = request.count, from = holder }
            end
        end
    end
    local function ByItem(a, b) if a.item ~= b.item then return a.item < b.item end return a.from < b.from end
    table.sort(crafts, ByItem); table.sort(asks, ByItem)
    return crafts, asks
end

-- "2 craft requests, 1 ask", or "" when nothing waits on them.
function RequestCountText(key)
    local crafts, asks = RequestsWaitingOn(key)
    local parts = {}
    if #crafts > 0 then parts[#parts + 1] = #crafts .. (#crafts == 1 and " craft request" or " craft requests") end
    if #asks > 0 then parts[#parts + 1] = #asks .. (#asks == 1 and " ask" or " asks") end
    return table.concat(parts, ", ")
end

-- Hovering a character in the craft requests window: what's waiting on them,
-- and what they've requested and asked for.
function ShowRequestDetails(owner, key)
    local name = CharacterName(key)
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:SetText(name)
    local MAX = 12
    local function Section(title, list)
        if #list == 0 then return false end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(title, 1, 0.82, 0)
        for i, entry in ipairs(list) do
            if i > MAX then
                GameTooltip:AddLine(("  and %d more"):format(#list - MAX), 0.6, 0.6, 0.6)
                break
            end
            local who = entry.to and ("for " .. CharacterName(entry.to)) or ("from " .. CharacterName(entry.from))
            GameTooltip:AddDoubleLine(("  %s x%d"):format(entry.item, entry.count),
                who, 1, 1, 1, 0.7, 0.7, 0.7)
        end
        return true
    end
    local crafts, asks = RequestsWaitingOn(key)
    local madeCrafts, madeAsks = RequestsMadeBy(key)
    local any = false
    if #crafts > 0 then any = Section("Crafts " .. name .. " is to make", crafts) or any end
    if #asks > 0 then any = Section(name .. " is asked to mail", asks) or any end
    if #madeCrafts > 0 then any = Section(name .. " requested crafts", madeCrafts) or any end
    if #madeAsks > 0 then any = Section(name .. " asked for", madeAsks) or any end
    if not any then
        GameTooltip:AddLine("No craft requests or asks to or from " .. name .. ".", 0.7, 0.7, 0.7, true)
    end
    ShowSolidTip(GameTooltip)
end

-- Every other character on the realm and faction, crafters or not (asks can
-- wait on anyone).
function RequestCrafters()
    return OtherCharacters()
end

function KnowsRecipes(key)
    return settings.producers and settings.producers[key] and next(settings.producers[key]) and true or false
end

function ShowRequestWindow()
    local frame = requestFrame
    if not frame then
        local ok
        ok, frame = pcall(CreateBarTabWindow, "BarTabRequestFrame")
        if not ok then
            frame = CreateFrame("Frame", "BarTabRequestFrame", UIParent, "BackdropTemplate")
            frame:SetBackdrop({ bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
                edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border", tile = true, tileSize = 32,
                edgeSize = 32, insets = { left = 11, right = 12, top = 12, bottom = 11 } })
            local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
            close:SetPoint("TOPRIGHT", -4, -4)
        end
        frame:SetSize(REQUEST_WIDTH, REQUEST_HEIGHT)
        frame:SetFrameStrata("DIALOG")
        frame:SetMovable(true)
        frame:EnableMouse(true)
        frame:RegisterForDrag("LeftButton")
        frame:SetScript("OnDragStart", frame.StartMoving)
        frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
        frame:SetClampedToScreen(true)
        tinsert(UISpecialFrames, "BarTabRequestFrame")
        frame.title = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        frame.title:SetPoint("TOP", 0, -6)
        frame.title:SetText("BarTab: craft requests")

        -- Characters, down the left.
        frame.whoTitle = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        frame.whoTitle:SetPoint("TOPLEFT", 18, -32)
        frame.whoTitle:SetText("Characters")
        frame.crafterButtons = {}
        for i = 1, REQUEST_CRAFTER_ROWS do
            local button = CreateFrame("Button", nil, frame)
            button:SetSize(REQUEST_LEFT - 20, 28)
            button:SetPoint("TOPLEFT", 14, -52 - (i - 1) * 30)
            button.text = button:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            button.text:SetPoint("TOPLEFT", 4, -2)
            button.text:SetPoint("RIGHT", -2, 0)
            button.text:SetJustifyH("LEFT")
            if button.text.SetWordWrap then button.text:SetWordWrap(false) end
            -- "2 craft requests, 1 ask": what's waiting on this character.
            button.counts = button:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
            button.counts:SetPoint("BOTTOMLEFT", 4, 2)
            button.counts:SetPoint("RIGHT", -2, 0)
            button.counts:SetJustifyH("LEFT")
            if button.counts.SetWordWrap then button.counts:SetWordWrap(false) end
            button:SetScript("OnEnter", function(self)
                if self.crafter then Safe("requests", ShowRequestDetails)(self, self.crafter) end
            end)
            button:SetScript("OnLeave", function() GameTooltip:Hide() end)
            button.highlight = button:CreateTexture(nil, "BACKGROUND")
            button.highlight:SetAllPoints(button)
            button.highlight:SetColorTexture(1, 0.82, 0, 0.15)
            button:SetScript("OnClick", function(self)
                frame.crafter = self.crafter
                frame.profession = nil
                frame.offset = 0
                DrawRequestWindow()
            end)
            frame.crafterButtons[i] = button
        end
        -- More characters than rows: a thin bar on the column's right, and
        -- the mouse wheel over the column.
        frame.crafterScroll = CreateFrame("Slider", nil, frame)
        frame.crafterScroll:SetOrientation("VERTICAL")
        frame.crafterScroll:SetSize(8, REQUEST_CRAFTER_ROWS * 30 - 2)
        frame.crafterScroll:SetPoint("TOPLEFT", REQUEST_LEFT - 12, -52)
        frame.crafterScroll.track = frame.crafterScroll:CreateTexture(nil, "BACKGROUND")
        frame.crafterScroll.track:SetAllPoints(frame.crafterScroll)
        frame.crafterScroll.track:SetColorTexture(0, 0, 0, 0.4)
        frame.crafterScroll:SetThumbTexture("Interface\\Buttons\\UI-ScrollBar-Knob")
        local crafterThumb = frame.crafterScroll.GetThumbTexture and frame.crafterScroll:GetThumbTexture()
        if crafterThumb then crafterThumb:SetSize(12, 20) end
        frame.crafterScroll:SetValueStep(1)
        if frame.crafterScroll.SetObeyStepOnDrag then frame.crafterScroll:SetObeyStepOnDrag(true) end
        frame.crafterScroll:SetScript("OnValueChanged", function(_, value)
            value = math.floor(value + 0.5)
            if not frame.drawing and value ~= (frame.crafterOffset or 0) then
                frame.crafterOffset = value
                DrawRequestWindow()
            end
        end)
        frame.divider = frame:CreateTexture(nil, "ARTWORK")
        frame.divider:SetColorTexture(1, 1, 1, 0.15)
        frame.divider:SetPoint("TOPLEFT", REQUEST_LEFT, -30)
        frame.divider:SetPoint("BOTTOMLEFT", REQUEST_LEFT, 12)
        frame.divider:SetWidth(1)

        -- A tab per profession across the top.
        frame.tabs = {}
        local tabWidth = math.floor((REQUEST_WIDTH - REQUEST_LEFT - 24) / REQUEST_TABS) - 2
        for i = 1, REQUEST_TABS do
            local tab = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
            tab:SetSize(tabWidth, 22)
            tab:SetPoint("TOPLEFT", REQUEST_LEFT + 10 + (i - 1) * (tabWidth + 2), -30)
            tab:SetScript("OnClick", function(self)
                frame.profession = self.profession
                frame.offset = 0
                DrawRequestWindow()
            end)
            frame.tabs[i] = tab
        end

        frame.searchLabel = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        frame.searchLabel:SetPoint("TOPLEFT", REQUEST_LEFT + 12, -62)
        frame.searchLabel:SetText("Search:")
        frame.search = CreateFrame("EditBox", nil, frame, "InputBoxTemplate")
        frame.search:SetSize(200, 20)
        frame.search:SetPoint("LEFT", frame.searchLabel, "RIGHT", 10, 0)
        frame.search:SetAutoFocus(false)
        frame.search:SetScript("OnTextChanged", function() frame.offset = 0 Safe("requests", DrawRequestWindow)() end)
        frame.search:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
        frame.usable = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate")
        frame.usable:SetSize(22, 22)
        frame.usable:SetPoint("LEFT", frame.search, "RIGHT", 16, 0)
        if type(frame.usable.Text) == "table" then frame.usable.Text:SetText("") end
        frame.usable.label = frame.usable:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        frame.usable.label:SetPoint("LEFT", frame.usable, "RIGHT", 2, 0)
        frame.usable.label:SetText("Usable by me")
        frame.usable:SetScript("OnClick", function(box)
            settings.requestUsableOnly = box:GetChecked() and true or nil
            frame.offset = 0
            DrawRequestWindow()
        end)
        frame.usable:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText("Usable by me")
            GameTooltip:AddLine("Only what the character you're on could use: nothing on the item's tooltip in red (level, armor or weapon type, class, profession).", 1, 1, 1, true)
            ShowSolidTip(GameTooltip)
        end)
        frame.usable:SetScript("OnLeave", function() GameTooltip:Hide() end)

        frame.more = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        frame.more:SetPoint("TOPLEFT", REQUEST_LEFT + 14, -84 - REQUEST_LIST_ROWS * 19 - 4)
        -- The recipe list scrolls: a bar on its right, and the mouse wheel.
        frame.scroll = CreateFrame("Slider", nil, frame)
        frame.scroll:SetOrientation("VERTICAL")
        frame.scroll:SetSize(14, REQUEST_LIST_ROWS * 19 - 4)
        frame.scroll:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -12, -84)
        frame.scroll.track = frame.scroll:CreateTexture(nil, "BACKGROUND")
        frame.scroll.track:SetAllPoints(frame.scroll)
        frame.scroll.track:SetColorTexture(0, 0, 0, 0.4)
        frame.scroll:SetThumbTexture("Interface\\Buttons\\UI-ScrollBar-Knob")
        local thumb = frame.scroll.GetThumbTexture and frame.scroll:GetThumbTexture()
        if thumb then thumb:SetSize(18, 24) end
        frame.scroll:SetValueStep(1)
        if frame.scroll.SetObeyStepOnDrag then frame.scroll:SetObeyStepOnDrag(true) end
        frame.scroll:SetScript("OnValueChanged", function(_, value)
            value = math.floor(value + 0.5)
            if not frame.drawing and value ~= (frame.offset or 0) then
                frame.offset = value
                DrawRequestWindow()
            end
        end)
        frame:EnableMouseWheel(true)
        frame:SetScript("OnMouseWheel", function(self, delta)
            -- Over the character column: scroll the characters.
            local x = GetCursorPosition and GetCursorPosition()
            local left, scale = self.GetLeft and self:GetLeft(), self.GetEffectiveScale and self:GetEffectiveScale()
            if x and left and scale and scale > 0 and x / scale - left < REQUEST_LEFT then
                frame.crafterOffset = (frame.crafterOffset or 0) - delta
            else
                frame.offset = (frame.offset or 0) - delta * 3
            end
            DrawRequestWindow()
        end)

        frame.bottomTitle = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        frame.bottomTitle:SetPoint("TOPLEFT", REQUEST_LEFT + 12, -84 - REQUEST_LIST_ROWS * 19 - 30)
        frame.bottomTitle:SetText("Requests")
        frame.bottomMore = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        frame.bottomMore:SetPoint("BOTTOMLEFT", REQUEST_LEFT + 14, 16)
        frame.rows = {}
        frame:SetPoint("CENTER")
        requestFrame = frame
    end
    frame.offset = 0
    frame.crafterOffset = nil
    frame.usable:SetChecked(settings.requestUsableOnly and true or false)
    DrawRequestWindow()
    frame:Show()
    if frame.Raise then frame:Raise() end
end

function DrawRequestWindow()
    local frame = requestFrame
    if not frame then return end
    local me = CharacterKey()

    -- Characters.
    local crafters = RequestCrafters()
    local valid, selectedAt = false, nil
    for i, key in ipairs(crafters) do if key == frame.crafter then valid = true; selectedAt = i end end
    if not valid then
        -- The first who knows recipes, else the first.
        frame.crafter, selectedAt = crafters[1], crafters[1] and 1 or nil
        for i, key in ipairs(crafters) do
            if KnowsRecipes(key) then frame.crafter, selectedAt = key, i; break end
        end
        frame.crafterOffset = nil
    end
    local mostCrafters = math.max(0, #crafters - REQUEST_CRAFTER_ROWS)
    if frame.crafterOffset == nil then
        -- Newly opened: the selected character in view.
        frame.crafterOffset = selectedAt and math.max(0, selectedAt - REQUEST_CRAFTER_ROWS) or 0
    end
    frame.crafterOffset = math.max(0, math.min(frame.crafterOffset, mostCrafters))
    if frame.crafterScroll then
        frame.drawing = true
        frame.crafterScroll:SetMinMaxValues(0, mostCrafters)
        frame.crafterScroll:SetValue(frame.crafterOffset)
        frame.drawing = nil
        frame.crafterScroll:SetShown(mostCrafters > 0)
    end
    for i, button in ipairs(frame.crafterButtons) do
        local key = crafters[i + frame.crafterOffset]
        button:SetWidth(REQUEST_LEFT - (mostCrafters > 0 and 30 or 20))
        if key then
            button.crafter = key
            local selected = key == frame.crafter
            button.text:SetText((selected and "|cffffd200" or "") .. CharacterName(key) .. (selected and "|r" or ""))
            local okCounts, countText = pcall(RequestCountText, key)
            button.counts:SetText(okCounts and countText or "")
            button.highlight:SetShown(selected)
            button:Show()
        else
            button:Hide()
        end
    end

    -- Profession tabs: All, then each of the character's.
    local professions = frame.crafter and CrafterProfessions(frame.crafter) or {}
    local known = false
    for _, name in ipairs(professions) do if name == frame.profession then known = true end end
    if not known then frame.profession = nil end
    local tabs = { false }
    for _, name in ipairs(professions) do tabs[#tabs + 1] = name end
    if #professions <= 1 then tabs = { professions[1] or false } end
    if #professions == 0 then tabs = {} end
    -- Each as wide as its name; a smaller font if they don't all fit.
    local available = REQUEST_WIDTH - REQUEST_LEFT - 24
    local function Lay(font)
        local widths, total = {}, 0
        for i, tab in ipairs(frame.tabs) do
            if i <= #tabs then
                tab:SetText(tabs[i] or "All")
                local label = tab.GetFontString and tab:GetFontString()
                if label and font then label:SetFontObject(font) end
                local textWidth = label and label.GetStringWidth and label:GetStringWidth() or 60
                widths[i] = math.max(44, math.ceil(textWidth) + 20)
                total = total + widths[i] + 2
            end
        end
        return widths, total
    end
    local widths, total = Lay("GameFontNormal")
    if total > available then widths, total = Lay("GameFontNormalSmall") end
    if total > available then
        -- Still too wide: share the room evenly.
        for i in pairs(widths) do widths[i] = math.floor(available / #tabs) - 2 end
    end
    local x = REQUEST_LEFT + 10
    for i, tab in ipairs(frame.tabs) do
        local choice = tabs[i]
        if widths[i] then
            tab:SetWidth(widths[i])
            tab:ClearAllPoints()
            tab:SetPoint("TOPLEFT", x, -30)
            x = x + widths[i] + 2
        end
        if choice ~= nil and i <= #tabs then
            tab.profession = choice or nil
            tab:SetText(choice or "All")
            local selected = (choice or nil) == frame.profession
                or (#tabs == 1)
            if tab.SetEnabled then tab:SetEnabled(not selected) end
            tab:Show()
        else
            tab:Hide()
        end
    end

    -- Recipes.
    local lines = {}
    if frame.crafter and not KnowsRecipes(frame.crafter) then
        frame.more:SetText("")
        frame.scroll:Hide()
        lines[1] = { header = true, text = "|cffffd200No crafting professions known for " .. CharacterName(frame.crafter) .. ".|r" }
        lines[2] = { header = true, text = "|cff999999If they have one, open it once on them so BarTab learns their recipes.|r" }
        lines[3] = { header = true, text = "|cff999999You can still ask them for items they hold: /bartab ask.|r" }
    elseif frame.crafter then
        local list = CraftableBy(frame.crafter, frame.search:GetText(), frame.profession)
        -- Soulbound on pickup can't be mailed: left out. "Usable by me":
        -- only what the character you're on could use.
        local kept = {}
        for _, craft in ipairs(list) do
            local okBop, bop = pcall(ItemBindsOnPickup, craft.itemID)
            local okUse, usable = true, true
            if settings.requestUsableOnly then okUse, usable = pcall(UsableByMe, craft.itemID) end
            if not (okBop and bop) and (not okUse or usable) then kept[#kept + 1] = craft end
        end
        list = kept
        -- Sections as in the profession window: a heading per category (per
        -- profession on the All tab), click to collapse. Searching opens them.
        frame.collapsed = frame.collapsed or {}
        local searching = (frame.search:GetText() or "") ~= ""
        local all, counts = {}, {}
        for _, craft in ipairs(list) do
            local section = craft.entry.category or craft.entry.profession or "Recipes"
            if not frame.profession and #professions > 1 then
                section = (craft.entry.profession or "?") .. (craft.entry.category and (": " .. craft.entry.category) or "")
            end
            craft.section = section
            counts[section] = (counts[section] or 0) + 1
        end
        local current
        local crafter = frame.crafter
        for _, craft in ipairs(list) do
            local key = crafter .. "\0" .. craft.section
            if craft.section ~= current then
                current = craft.section
                local open = searching or not frame.collapsed[key]
                all[#all + 1] = { header = true, text = (open and "|cffffd200- " or "|cffffd200+ ") .. craft.section
                    .. "|r  |cff808080(" .. counts[craft.section] .. ")|r", key = key }
            end
            if searching or not frame.collapsed[key] then
                local okMark, marked = pcall(MarkWithColor, craft.name, craft.color)
                all[#all + 1] = { itemID = craft.itemID,
                    text = okMark and marked or craft.name,
                    button = "Ask...", action = function() AskCraftRequestCount(crafter, craft.itemID) end }
            end
        end
        local most = math.max(0, #all - REQUEST_LIST_ROWS)
        frame.offset = math.max(0, math.min(frame.offset or 0, most))
        for i = frame.offset + 1, math.min(#all, frame.offset + REQUEST_LIST_ROWS) do lines[#lines + 1] = all[i] end
        frame.more:SetText(#list == 0 and "No recipes match." or (#list .. (#list == 1 and " recipe" or " recipes")))
        frame.drawing = true
        frame.scroll:SetMinMaxValues(0, most)
        frame.scroll:SetValue(frame.offset)
        frame.drawing = nil
        frame.scroll:SetShown(most > 0)
    else
        frame.more:SetText("Open a profession on your other characters once so BarTab knows their recipes.")
        frame.scroll:Hide()
    end
    local index = 0
    for i = 1, REQUEST_LIST_ROWS do
        local line = lines[i]
        index = index + 1
        local row = RequestRow(frame, index)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", REQUEST_LEFT + 14 + ((line and not line.header) and 10 or 0), -84 - (i - 1) * 19)
        if line then
            row.text:SetText(line.text)
            row.itemID = line.itemID
            row.sectionKey = line.header and line.key or nil
            if line.button then
                row.button:SetText(line.button)
                row.button:SetScript("OnClick", line.action)
                row.button:Show()
            else
                row.button:Hide()
            end
            row:Show()
        else
            row.itemID = nil
            row:Hide()
        end
    end

    -- Requests: yours, then what's asked of you.
    local bottom = {}
    local function Left(request) return math.max(0, request.count - (request.sent or 0)) end
    for crafter, requests in pairs(settings.craftRequests or {}) do
        for key, request in pairs(requests) do
            if request.to == me then
                bottom[#bottom + 1] = { itemID = request.itemID, text = ("You asked %s for %d %s%s"):format(
                    CharacterName(crafter), Left(request), request.item or "?",
                    request.bop and "  |cffff8040(binds when picked up)|r" or ""),
                    button = "Cancel", action = function()
                        CraftRequestsFor(crafter)[key] = nil
                        Print(("Cancelled your request to %s for %s."):format(CharacterName(crafter), request.item or "it"))
                        DrawRequestWindow()
                    end }
            elseif crafter == me then
                bottom[#bottom + 1] = { itemID = request.itemID, text = ("%s asked you for %d %s"):format(
                    CharacterName(request.to), Left(request), request.item or "?"),
                    button = "Decline", action = function()
                        CraftRequestsFor(me)[key] = nil
                        Safe("requests", SyncRequestBars)()
                        Print(("Declined %s's request for %s."):format(CharacterName(request.to), request.item or "it"))
                        DrawRequestWindow()
                    end }
            end
        end
    end
    table.sort(bottom, function(a, b) return a.text < b.text end)
    local top = -84 - REQUEST_LIST_ROWS * 19 - 50
    for i = 1, REQUEST_BOTTOM_ROWS do
        local line = bottom[i]
        index = index + 1
        local row = RequestRow(frame, index)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", REQUEST_LEFT + 14, top - (i - 1) * 19)
        row.sectionKey = nil
        if line then
            row.text:SetText(line.text)
            row.itemID = line.itemID
            row.button:SetText(line.button)
            row.button:SetScript("OnClick", line.action)
            row.button:Show()
            row:Show()
        else
            row.itemID = nil
            row:Hide()
        end
    end
    frame.bottomMore:SetText(#bottom == 0 and "No open requests."
        or (#bottom > REQUEST_BOTTOM_ROWS and ("and " .. (#bottom - REQUEST_BOTTOM_ROWS) .. " more") or ""))
end

-- Crafter side ----------------------------------------------------------------------
-- Bars for what's asked of you (unless turned off): the recipe's ingredients,
-- sized for the crafts, marked with who asked, counting down and removed
-- when done. Bars whose request is gone (cancelled, declined) go too.
function SyncRequestBars()
    local me = CharacterKey()
    local requests = CraftRequestsFor(me)
    local wanted = {}
    if CharSetting("requestBars") ~= false then
        local scan = ScanBags()
        for key, request in pairs(requests) do
            -- What's made already (in your bags, waiting for the mailbox) counts.
            local left = math.max(0, request.count - (request.sent or 0) - (scan.byID[request.itemID] or 0))
            local entry = settings.producers and settings.producers[me] and settings.producers[me][request.itemID]
            if left > 0 and entry then
                wanted[request.recipeID] = { key = key, request = request, entry = entry,
                    crafts = math.ceil(left / math.max(1, entry.qty or 1)) }
            end
        end
    end
    local changed = false
    -- Bars for requests that are gone.
    for key, item in pairs(trackedItems) do
        if item.requestFor and not item.virtual and not wanted[item.recipeID] then
            trackedItems[key] = nil
            changed = true
        end
    end
    for recipeID, want in pairs(wanted) do
        local has = IsTrackedRecipe(recipeID)
        if not has then
            local ok, name = pcall(TrackRecipeForAppearance, recipeID, want.request.itemID, want.entry.profession,
                want.entry.skillLineID, nil, "all", "request", want.crafts)
            if ok and name then
                for _, item in pairs(trackedItems) do
                    if item.recipeID == recipeID and not item.container then
                        item.requestFor = want.request.to
                        item.label = (GetRecipeName(recipeID) or name) .. " for " .. CharacterName(want.request.to)
                        item.countDown = true
                        item.afterCraft = "untrack"
                    end
                end
                changed = true
            end
        end
    end
    if changed then UpdateBars() end
end

-- Crafter: what you've made that's asked for, as mail sends.
function CraftRequestSends(scan)
    local list = {}
    local me = CharacterKey()
    scan = scan or ScanBags()
    for _, request in pairs(CraftRequestsFor(me)) do
        local left = math.max(0, request.count - (request.sent or 0))
        local have = scan.byID[request.itemID] or 0
        if left > 0 and have > 0 and not request.bop and request.to ~= me then
            list[#list + 1] = { to = CharacterName(request.to), character = request.to, itemID = request.itemID,
                name = request.item or GetItemNameByID(request.itemID) or "item", count = math.min(left, have),
                note = "requested" }
        end
    end
    return list
end

-- After a letter: what it carried counts toward requests to that character.
function NoteCraftRequestsMailed(letter)
    local requests = CraftRequestsFor(CharacterKey())
    for key, request in pairs(requests) do
        if request.to == letter.character then
            for _, item in ipairs(letter.items or {}) do
                if item.itemID == request.itemID and (item.sentNow or 0) > 0 then
                    request.sent = (request.sent or 0) + item.sentNow
                end
            end
            if (request.sent or 0) >= request.count then
                requests[key] = nil
                Print(("Done: %s's request for %d %s."):format(CharacterName(request.to), request.count, request.item or "it"))
            end
        end
    end
    Safe("requests", SyncRequestBars)()
end

-- At login, who else has crafts or asks waiting on them, so you know who to
-- log in on next: "Ein Hornbreaker (2 craft requests), Coquette (1 ask)".
function OthersRequestNotice()
    if settings.requestNotices == false then return end
    local parts = {}
    for _, key in ipairs(OtherCharacters()) do
        local counts = RequestCountText(key)
        if counts ~= "" then parts[#parts + 1] = CharacterName(key) .. " (" .. counts .. ")" end
    end
    if #parts == 0 then return end
    Print("Waiting on your other characters: " .. JoinNames(parts, 8)
        .. ". /bartab request and hover a name for details.")
end

function CraftRequestNotice()
    if settings.requestNotices == false then return end
    local parts = {}
    for _, request in pairs(CraftRequestsFor(CharacterKey())) do
        local left = math.max(0, request.count - (request.sent or 0))
        if left > 0 then parts[#parts + 1] = left .. " " .. (request.item or "?") .. " for " .. CharacterName(request.to) end
    end
    if #parts == 0 then return end
    table.sort(parts)
    Print("Craft requests from your other characters: " .. JoinNames(parts, 6)
        .. (CharSetting("requestBars") ~= false and ". Their bars are in your list." or ".")
        .. " /bartab request to see or decline them.")
end

-- Profession cooldowns ---------------------------------------------------------
-- Crafts and items you can only use every so often (Mooncloth, transmutes,
-- the Salt Shaker), for every character: settings.cooldowns["Name-Realm"]
-- [key] = { name =, readyAt = (time() when it's ready; 0 = ready now),
-- announced = the readyAt already announced }. key: "r<recipeID>" or
-- "i<itemID>". Noted when a profession loads, after one is made or used,
-- and at login; a note at login lists what's ready, and a line in the
-- session when one of yours comes off cooldown. settings.cooldownNotes
-- (Features tab) turns the notes off.
COOLDOWN_RECIPES = {
    [18560] = "Mooncloth",
    [17187] = "Transmute: Arcanite",
    [11479] = "Transmute: Iron to Gold",
    [11480] = "Transmute: Mithril to Truesilver",
    [17559] = "Transmute: Air to Fire",
    [17560] = "Transmute: Fire to Earth",
    [17561] = "Transmute: Earth to Water",
    [17562] = "Transmute: Water to Air",
    [17563] = "Transmute: Undeath to Water",
    [17564] = "Transmute: Water to Undeath",
    [17565] = "Transmute: Life to Earth",
    [17566] = "Transmute: Earth to Life",
    [25146] = "Transmute: Elemental Fire",
}
COOLDOWN_ITEMS = {
    [15846] = "Salt Shaker",
}

function CooldownNotesOn()
    return settings.cooldownNotes ~= false
end

local function MyCooldowns()
    settings.cooldowns = settings.cooldowns or {}
    local key = CharacterKey()
    settings.cooldowns[key] = settings.cooldowns[key] or {}
    return settings.cooldowns[key]
end

local function NoteCooldown(key, name, remaining)
    local list = MyCooldowns()
    local entry = list[key] or {}
    list[key] = entry
    entry.name = name or entry.name
    local now = time()
    if remaining and remaining > 1 then
        entry.readyAt = now + math.floor(remaining)
    else
        entry.readyAt = 0
    end
end

-- Seconds left on a recipe's cooldown (0 = ready), or nil if unknown.
function RecipeCooldownLeft(recipeID)
    if C_TradeSkillUI and C_TradeSkillUI.GetRecipeCooldown then
        local ok, left = pcall(C_TradeSkillUI.GetRecipeCooldown, recipeID)
        if ok and type(left) == "number" and not (issecretvalue and issecretvalue(left)) then return left end
    end
    local start, duration
    if C_Spell and C_Spell.GetSpellCooldown then
        local ok, info = pcall(C_Spell.GetSpellCooldown, recipeID)
        if ok and type(info) == "table" then start, duration = info.startTime, info.duration end
    elseif GetSpellCooldown then
        local ok, s, d = pcall(GetSpellCooldown, recipeID)
        if ok then start, duration = s, d end
    end
    if type(start) ~= "number" or type(duration) ~= "number" then return nil end
    -- In combat the game can hand back cooldowns as secret values that
    -- addons may not compare or do sums with: unknown for now (it's read
    -- again later).
    if issecretvalue and (issecretvalue(start) or issecretvalue(duration)) then return nil end
    -- (A global cooldown of a second or two isn't the recipe's.)
    if start == 0 or duration <= 2 then return 0 end
    return math.max(0, start + duration - GetTime())
end

-- The open (or quietly loaded) profession's cooldown recipes: the known
-- ones, and any other learned recipe that's on cooldown now.
function ScanRecipeCooldowns()
    if not (C_TradeSkillUI and C_TradeSkillUI.GetAllRecipeIDs) then return end
    if OthersProfessionShown() then return end
    local ok, ids = pcall(C_TradeSkillUI.GetAllRecipeIDs)
    if not ok or type(ids) ~= "table" then return end
    local list = MyCooldowns()
    for _, recipeID in ipairs(ids) do
        local okInfo, info = pcall(C_TradeSkillUI.GetRecipeInfo, recipeID)
        if okInfo and type(info) == "table" and info.learned then
            local known = COOLDOWN_RECIPES[recipeID] or list["r" .. recipeID]
            local left = (known or C_TradeSkillUI.GetRecipeCooldown) and RecipeCooldownLeft(recipeID)
            if left and (known or left > 60) then
                NoteCooldown("r" .. recipeID, info.name or COOLDOWN_RECIPES[recipeID], left)
            end
        end
    end
end

function ScanItemCooldowns()
    local getCooldown = (C_Container and C_Container.GetItemCooldown) or GetItemCooldown
    if not getCooldown then return end
    for itemID, name in pairs(COOLDOWN_ITEMS) do
        if CountOwned(itemID) > 0 then
            local ok, start, duration = pcall(getCooldown, itemID)
            if ok and type(start) == "number" and type(duration) == "number"
                and not (issecretvalue and (issecretvalue(start) or issecretvalue(duration))) then
                local left = (start > 0 and duration > 2) and math.max(0, start + duration - GetTime()) or 0
                NoteCooldown("i" .. itemID, GetItemNameByID(itemID) or name, left)
            end
        end
    end
end

-- "2 days 4 h", "5 h 10 min", "12 min".
function CooldownTimeText(seconds)
    local minutes = math.ceil(seconds / 60)
    if minutes < 60 then return minutes .. " min" end
    local hours = math.floor(minutes / 60)
    if hours < 24 then
        local rest = minutes - hours * 60
        return rest > 0 and (hours .. " h " .. rest .. " min") or (hours .. " h")
    end
    local days = math.floor(hours / 24)
    local rest = hours - days * 24
    return days .. (days == 1 and " day" or " days") .. (rest > 0 and (" " .. rest .. " h") or "")
end

-- { { character, name, left (0 = ready) } }, ready first, then soonest.
function CooldownList()
    local list, now = {}, time()
    for character, entries in pairs(settings.cooldowns or {}) do
        for _, entry in pairs(entries) do
            list[#list + 1] = { character = character, name = entry.name or "?",
                left = math.max(0, (entry.readyAt or 0) - now) }
        end
    end
    table.sort(list, function(a, b)
        if a.left ~= b.left then return a.left < b.left end
        if a.name ~= b.name then return a.name < b.name end
        return a.character < b.character
    end)
    return list
end

local function WhoText(character)
    return character == CharacterKey() and "you" or CharacterName(character)
end

-- At login: one line of what's ready, on any character.
function CooldownLoginNotice()
    if not CooldownNotesOn() then return end
    pcall(ScanItemCooldowns)
    local byName, order = {}, {}
    for _, row in ipairs(CooldownList()) do
        if row.left == 0 then
            if not byName[row.name] then byName[row.name] = {} order[#order + 1] = row.name end
            table.insert(byName[row.name], WhoText(row.character))
        end
    end
    if #order == 0 then return end
    local parts = {}
    for _, name in ipairs(order) do parts[#parts + 1] = name .. " (" .. JoinNames(byName[name], 4) .. ")" end
    Print("Cooldowns ready: " .. JoinNames(parts, 6) .. ". /bartab cooldowns for the rest.")
    -- Said once; the session line is for ones that come off cooldown later.
    for _, entry in pairs(MyCooldowns()) do
        if (entry.readyAt or 0) <= time() then entry.announced = entry.readyAt end
    end
end

-- In the session: yours that just came off cooldown.
function CheckCooldownsReady()
    if not CooldownNotesOn() then return end
    local now = time()
    for _, entry in pairs(MyCooldowns()) do
        local readyAt = entry.readyAt or 0
        if readyAt > 0 and readyAt <= now and entry.announced ~= readyAt then
            entry.announced = readyAt
            Print((entry.name or "A cooldown") .. " is ready to make again.")
            if PlaySound then pcall(PlaySound, 3081, "Master") end
        end
    end
end

function ShowCooldowns()
    local list = CooldownList()
    if #list == 0 then
        Print("No profession cooldowns noted yet. Open a profession that has one (Tailoring for Mooncloth, Alchemy for transmutes), or carry a Salt Shaker, on each character once.")
        return
    end
    Print("Profession cooldowns:")
    for _, row in ipairs(list) do
        Print(("  %s (%s): %s"):format(row.name, WhoText(row.character),
            row.left == 0 and "|cff4dff4dready|r" or ("ready in " .. CooldownTimeText(row.left))))
    end
end

cooldownWatcher = CreateFrame("Frame")
pcall(cooldownWatcher.RegisterEvent, cooldownWatcher, "PLAYER_LOGIN")
pcall(cooldownWatcher.RegisterEvent, cooldownWatcher, "TRADE_SKILL_LIST_UPDATE")
pcall(cooldownWatcher.RegisterEvent, cooldownWatcher, "UNIT_SPELLCAST_SUCCEEDED")
cooldownWatcher:SetScript("OnEvent", function(_, event, unit, _, spellID)
    if event == "PLAYER_LOGIN" then
        C_Timer.After(10, function() Safe("cooldowns", CooldownLoginNotice)() end)
        if C_Timer.NewTicker then
            C_Timer.NewTicker(30, function() Safe("cooldowns", CheckCooldownsReady)() end)
        end
    elseif event == "TRADE_SKILL_LIST_UPDATE" then
        if cooldownScanPending then return end
        cooldownScanPending = true
        C_Timer.After(0.7, function()
            cooldownScanPending = nil
            Safe("cooldowns", ScanRecipeCooldowns)()
        end)
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" and unit == "player" then
        if issecretvalue and issecretvalue(spellID) then return end
        local list = settings and settings.cooldowns and MyCooldowns()
        if spellID and (COOLDOWN_RECIPES[spellID] or (list and list["r" .. spellID])) then
            -- The cooldown starts as the craft finishes.
            C_Timer.After(1, function()
                local left = RecipeCooldownLeft(spellID)
                if left then
                    NoteCooldown("r" .. spellID, (GetRecipeName and GetRecipeName(spellID)) or COOLDOWN_RECIPES[spellID], left)
                end
            end)
        end
        C_Timer.After(1, function() Safe("cooldowns", ScanItemCooldowns)() end)
    end
end)

-- BarTab buttons at the bank and the mailbox ------------------------------------
-- A button beside the bank ("BarTab: take out") and the mailbox ("BarTab:
-- mail") opens BarTab's window there even when this character's settings
-- keep it from opening by itself (offers off, "also take out for my other
-- characters" off...) or you closed it. Shown only while there's something
-- to take out or mail. offerForced: those per-character switches are passed
-- over while it looks.
offerForced = nil

local function Forced(fn, ...)
    offerForced = true
    local ok, result = pcall(fn, ...)
    offerForced = nil
    if not ok then error(result) end
    return result
end

-- Which kinds you could take out now: { mine = true, alts = true, bank = true }.
function BankOfferKinds()
    local kinds = {}
    if not bankWindowOpen or bankJob then return kinds end
    Forced(function()
        if #FindBankWithdrawals() > 0 then kinds.mine = true end
        local okAlts, alts = pcall(FindBankAltWithdrawals)
        if okAlts and #alts > 0 then kinds.alts = true end
        local okAsk, asked = pcall(RequestBankWithdrawals)
        if okAsk and asked and #asked > 0 then kinds.alts = true end
        local okBank, forBank = pcall(FindBankAltBankItems)
        if okBank and #forBank > 0 then kinds.bank = true end
    end)
    return kinds
end

-- Which kinds of send you have now: { crafting = true, disenchant = true, bank = true }.
function MailOfferKinds()
    local kinds = {}
    if not mailboxOpen or mailJob then return kinds end
    Forced(function()
        for _, send in ipairs(FindMailSends(settings.mailAll)) do kinds[MailSendKind(send)] = true end
    end)
    return kinds
end


BANK_BUTTONS = {
    { kind = "mine", text = "BarTab: my bars", title = "BarTab: take out for your bars",
      tip = "What your bars are short of that your bank holds." },
    { kind = "alts", text = "BarTab: for alts", title = "BarTab: take out for your other characters",
      tip = "What your other characters' bars need, or they asked for, to mail them." },
    { kind = "bank", text = "BarTab: bank char", title = "BarTab: take out for your bank character",
      tip = "Materials in your bank that none of your characters' bars use, to mail to your bank character." },
}
bankButtons = {}

-- Whether a window can really be seen: shown, not faded out and on the
-- screen (a bag addon can keep the bank's open but invisible).
function WindowVisible(frame)
    if not (frame and frame.IsVisible and frame:IsVisible()) then return false end
    if frame.GetEffectiveAlpha and frame:GetEffectiveAlpha() < 0.1 then return false end
    local left, top = frame.GetLeft and frame:GetLeft(), frame.GetTop and frame:GetTop()
    if not left or not top then return false end
    local width = frame.GetWidth and frame:GetWidth() or 0
    if width * (frame.GetEffectiveScale and frame:GetEffectiveScale() or 1) < 50 then return false end
    local screenWidth = UIParent and UIParent.GetWidth and UIParent:GetWidth() or 0
    if screenWidth > 0 and (left > screenWidth or left + width < 0 or top < 0) then return false end
    return true
end

-- A row of buttons under a window (or near the top of the screen when
-- that window can't be seen, as a bag addon does with the bank's). Drag
-- the row to move it; where you put it is kept:
-- settings.buttonRows[rowKey] = { point, x, y }.
function UpdateButtonRow(specs, buttons, kinds, frame, open, rowKey)
    local previous
    for _, spec in ipairs(specs) do
        local button = buttons[spec.kind]
        if kinds[spec.kind] then
            if not button then
                button = CreateFrame("Button", nil, UIParent, "UIPanelButtonTemplate")
                button:SetSize(124, 22)
                button:SetText(spec.text)
                button:SetFrameStrata("HIGH")
                button:SetScript("OnClick", function() Forced(open, true, spec.kind) end)
                button:SetScript("OnEnter", function(self)
                    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
                    GameTooltip:SetText(spec.title)
                    GameTooltip:AddLine(spec.tip, 1, 1, 1, true)
                    GameTooltip:AddLine("Opens even when this character's settings keep the window from opening by itself.", 0.7, 0.7, 0.7, true)
                    GameTooltip:AddLine("Drag to move these buttons.", 0.7, 0.7, 0.7)
                    ShowSolidTip(GameTooltip)
                end)
                button:SetScript("OnLeave", function() GameTooltip:Hide() end)
                -- Dragging any button moves the row (by its first button).
                button:SetMovable(true)
                button:RegisterForDrag("LeftButton")
                button:SetScript("OnDragStart", function()
                    local first = buttons.first
                    if first then first:StartMoving() end
                end)
                button:SetScript("OnDragStop", function()
                    local first = buttons.first
                    if not first then return end
                    first:StopMovingOrSizing()
                    -- Kept as the top-left corner on the screen.
                    local left, top = first:GetLeft(), first:GetTop()
                    if left and top then
                        settings.buttonRows = settings.buttonRows or {}
                        settings.buttonRows[rowKey] = { point = "TOPLEFT", x = left, y = top - UIParent:GetHeight() }
                    end
                    UpdateButtonRow(specs, buttons, kinds, frame, open, rowKey)
                end)
                buttons[spec.kind] = button
            end
            button:ClearAllPoints()
            local saved = settings.buttonRows and rowKey and settings.buttonRows[rowKey]
            if previous then
                button:SetPoint("LEFT", previous, "RIGHT", 4, 0)
            elseif saved then
                button:SetPoint(saved.point or "CENTER", UIParent, saved.point or "CENTER", saved.x or 0, saved.y or 0)
            elseif WindowVisible(frame) then
                -- Below the window's tabs (Inbox / Send Mail hang under it).
                button:SetPoint("TOPLEFT", frame, "BOTTOMLEFT", 8, -32)
            else
                button:SetPoint("TOP", UIParent, "TOP", -128, -120)
            end
            if not previous then buttons.first = button end
            button:Show()
            previous = button
        elseif button then
            button:Hide()
        end
    end
end

function UpdateBankButton()
    local kinds = {}
    if bankWindowOpen then
        local ok, found = pcall(BankOfferKinds)
        kinds = ok and found or {}
    end
    UpdateButtonRow(BANK_BUTTONS, bankButtons, kinds, _G.BankFrame, OfferBankWithdrawals, "bank")
end

MAILBOX_BUTTONS = {
    { kind = "crafting", text = "BarTab: crafting", title = "BarTab: mail for crafting",
      tip = "What your other characters' bars need that you have spare, recipes they can learn, and what they asked for." },
    { kind = "disenchant", text = "BarTab: disenchant", title = "BarTab: mail to your enchanter",
      tip = "Gear you made, uncommon or better, that no bar uses, for your enchanter to disenchant." },
    { kind = "bank", text = "BarTab: bank", title = "BarTab: mail to your bank character",
      tip = "Crafting materials none of your characters' bars use, for your bank character." },
}
mailboxButtons = {}

-- A button for each kind of send you have, in a row under the mailbox.
function UpdateMailButton()
    local kinds = {}
    if mailboxOpen then
        local ok, found = pcall(MailOfferKinds)
        kinds = ok and found or {}
    end
    UpdateButtonRow(MAILBOX_BUTTONS, mailboxButtons, kinds, _G.MailFrame, OfferMailSends, "mail")
end

-- Checked when the bank or mailbox opens, and as your bags change there.
local buttonCheckPending
local function QueueButtonCheck(delay)
    if buttonCheckPending then return end
    buttonCheckPending = true
    C_Timer.After(delay or 0.5, function()
        buttonCheckPending = nil
        Safe("bank button", UpdateBankButton)()
        Safe("mail button", UpdateMailButton)()
    end)
end

buttonWatcher = CreateFrame("Frame")
for _, buttonEvent in ipairs({ "BANKFRAME_OPENED", "BANKFRAME_CLOSED", "MAIL_SHOW", "MAIL_CLOSED",
    "BAG_UPDATE_DELAYED", "PLAYERBANKSLOTS_CHANGED", "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" }) do
    pcall(buttonWatcher.RegisterEvent, buttonWatcher, buttonEvent)
end
buttonWatcher:SetScript("OnEvent", function(_, event)
    if event == "BANKFRAME_CLOSED" or event == "MAIL_CLOSED" or event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" then
        -- (The closing itself is handled by the bank and mail watchers.)
        C_Timer.After(0, function()
            Safe("bank button", UpdateBankButton)()
            Safe("mail button", UpdateMailButton)()
        end)
        return
    end
    if event == "BANKFRAME_OPENED" or event == "MAIL_SHOW" then
        -- The bank's contents and your inbox take a moment.
        QueueButtonCheck(1)
    elseif bankWindowOpen or mailboxOpen then
        QueueButtonCheck(0.5)
    end
end)

-- Crafts for quests --------------------------------------------------------------
-- A quest that wants items one of this character's recipes makes ("Bring 2
-- Turtle Scale Breastplates...") offers to track them, as "Make until I
-- have..." bars sized to what it asks. Asked when you accept the quest, and
-- at login for quests already in your log; each quest once
-- (settings.questOffers[character][questID]). Turning the quest in removes
-- its bars (item.forQuest), since the items went with it.
-- settings.questRecipes == false (Features tab) turns the offers off.

local function QuestLogEntries()
    local list = {}
    local count = (C_QuestLog and C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetNumQuestLogEntries())
        or (GetNumQuestLogEntries and GetNumQuestLogEntries()) or 0
    for index = 1, count do
        local title, isHeader, questID
        if C_QuestLog and C_QuestLog.GetInfo then
            local ok, info = pcall(C_QuestLog.GetInfo, index)
            if ok and type(info) == "table" then title, isHeader, questID = info.title, info.isHeader, info.questID end
        end
        if not questID and GetQuestLogTitle then
            local ok, t, _, _, header, _, _, _, id = pcall(GetQuestLogTitle, index)
            if ok then title, isHeader, questID = t, header, id end
        end
        if questID and questID ~= 0 and not isHeader then
            list[#list + 1] = { index = index, title = title, questID = questID }
        end
    end
    return list
end

-- The items a quest asks for: { { name, need, have } }.
function QuestItemObjectives(entry)
    local list = {}
    local objectives
    if C_QuestLog and C_QuestLog.GetQuestObjectives then
        local ok, result = pcall(C_QuestLog.GetQuestObjectives, entry.questID)
        if ok and type(result) == "table" then objectives = result end
    end
    if not objectives and GetNumQuestLeaderBoards and GetQuestLogLeaderBoard then
        objectives = {}
        local okCount, count = pcall(GetNumQuestLeaderBoards, entry.index)
        for i = 1, (okCount and count) or 0 do
            local ok, text, kind, finished = pcall(GetQuestLogLeaderBoard, i, entry.index)
            if ok then objectives[#objectives + 1] = { text = text, type = kind, finished = finished } end
        end
    end
    for _, objective in ipairs(objectives or {}) do
        local text = objective.text
        if objective.type == "item" and type(text) == "string" and not (issecretvalue and issecretvalue(text)) then
            -- "Turtle Scale Breastplate: 0/2" or "0/2 Turtle Scale Breastplate".
            local name, have, need = text:match("^(.-):%s*(%d+)%s*/%s*(%d+)")
            if not name then
                have, need, name = text:match("^(%d+)%s*/%s*(%d+)%s+(.+)$")
            end
            need = tonumber(objective.numRequired) or tonumber(need)
            have = tonumber(objective.numFulfilled) or tonumber(have) or 0
            if name and need and need > 0 then
                list[#list + 1] = { name = name, need = need, have = have }
            end
        end
    end
    return list
end

function QuestOffers()
    settings.questOffers = settings.questOffers or {}
    local key = CharacterKey()
    settings.questOffers[key] = settings.questOffers[key] or {}
    return settings.questOffers[key]
end

-- A recipe of this character's professions, learned or not, that makes
-- the item: the recipe list notes every recipe of a profession you have, so
-- one named for the item (Turtle Scale Breastplate) is found before you
-- learn it. { recipeID, notLearned = true } or nil.
function QuestRecipeFor(itemName)
    local producer = FindProducer(itemName)
    if producer and producer.recipeID then return { recipeID = producer.recipeID } end
    local index = settings.recipeIndex and settings.recipeIndex[CharacterKey()]
    local entry = index and itemName and index[string.lower(itemName)]
    if entry and entry.recipeID and not IsRecipeLearned(entry.recipeID) then
        return { recipeID = entry.recipeID, notLearned = true }
    end
    return nil
end

-- What this character could make for a quest (or could once it learns the
-- recipe) and isn't tracking yet: { { name, need, recipeID, notLearned } }.
function QuestCrafts(entry)
    local list = {}
    for _, wanted in ipairs(QuestItemObjectives(entry)) do
        local producer = QuestRecipeFor(wanted.name)
        if producer and producer.recipeID then
            local tracked = false
            for _, item in pairs(trackedItems) do
                if item.recipeID == producer.recipeID and IsOutputBar(item) then tracked = true end
            end
            if not tracked and CountItem({ name = wanted.name, itemID = producer.itemID }) < wanted.need then
                list[#list + 1] = { name = wanted.name, need = wanted.need, recipeID = producer.recipeID,
                    notLearned = producer.notLearned }
            end
        end
    end
    return list
end

-- Quests waiting for the window while another one shows (two picked up at
-- once): asked one after another.
questOfferQueue = {}

function OfferQuestCrafts(entry)
    if settings.questRecipes == false then return end
    local offered = QuestOffers()
    if offered[entry.questID] then return end
    local crafts = QuestCrafts(entry)
    if #crafts == 0 then return end
    if not (StaticPopupDialogs and StaticPopup_Show) then return end
    if StaticPopup_Visible and StaticPopup_Visible("BARTAB_QUEST_CRAFTS") then
        for _, waiting in ipairs(questOfferQueue) do
            if waiting.questID == entry.questID then return end
        end
        questOfferQueue[#questOfferQueue + 1] = entry
        return
    end
    offered[entry.questID] = true
    local parts, unlearned = {}, {}
    for _, craft in ipairs(crafts) do
        parts[#parts + 1] = craft.need .. " " .. craft.name
        if craft.notLearned then unlearned[#unlearned + 1] = craft.name end
    end
    StaticPopupDialogs.BARTAB_QUEST_CRAFTS = StaticPopupDialogs.BARTAB_QUEST_CRAFTS or {
        button1 = "Track them",
        button2 = NO or "No",
        OnAccept = function(_, data) if data then Safe("quest crafts", TrackQuestCrafts)(data) end end,
        -- The next quest waiting, once this one's answered.
        OnHide = function()
            C_Timer.After(0.2, function()
                local nextEntry = table.remove(questOfferQueue, 1)
                if nextEntry then Safe("quest crafts", OfferQuestCrafts)(nextEntry) end
            end)
        end,
        timeout = 0, whileDead = true, hideOnEscape = true,
    }
    local learnText = #unlearned == 0 and "which you can make"
        or #unlearned == #crafts and "which you can make once you learn the recipe"
        or ("which you can make (" .. JoinNames(unlearned, 3) .. " once you learn the recipe)")
    StaticPopupDialogs.BARTAB_QUEST_CRAFTS.text = ("BarTab: %s wants %s, %s. Track %s?"):format(
        (entry.title or "This quest"):gsub("%%", "%%%%"), JoinNames(parts, 4):gsub("%%", "%%%%"),
        learnText:gsub("%%", "%%%%"), #crafts == 1 and "it" or "them")
    StaticPopup_Show("BARTAB_QUEST_CRAFTS", nil, nil, { questID = entry.questID, title = entry.title, crafts = crafts })
end

-- Each one a "Make until I have..." bar for the quest, untracked once you
-- have them all (or when you turn the quest in). A recipe you haven't
-- learned waits in Inactive, marked, until you do.
function TrackQuestCrafts(data)
    for _, craft in ipairs(data.crafts) do
        MakeUntil(craft.recipeID, craft.need)
        for _, item in pairs(trackedItems) do
            if item.recipeID == craft.recipeID and IsOutputBar(item) then
                item.forQuest = data.questID
                item.afterCraft = "untrack"
                if craft.notLearned then
                    item.notLearned, item.inactive = true, true
                    item.recipeName = GetRecipeName(craft.recipeID) or item.label
                    item.label = (item.recipeName or item.name) .. " (not learned)"
                    local okWhere, where = pcall(RecipeSources, item.recipeName)
                    if okWhere and where and where[1] then
                        Print(item.recipeName .. ": not learned yet; " .. where[1] .. ".")
                    end
                end
            end
        end
    end
    UpdateBars()
end

function CheckQuestCrafts(questID)
    if settings.questRecipes == false then return end
    for _, entry in ipairs(QuestLogEntries()) do
        if not questID or entry.questID == questID then
            -- (More than one waits its turn.)
            OfferQuestCrafts(entry)
        end
    end
end

-- Turned in: its bars go (the items went with it).
function QuestTurnedIn(questID)
    local removed = {}
    for key, item in pairs(trackedItems) do
        if item.forQuest and item.forQuest == questID then
            removed[#removed + 1] = GetRecipeName(item.recipeID) or item.name
            trackedItems[key] = nil
        end
    end
    QuestOffers()[questID] = nil
    if #removed > 0 then
        table.sort(removed)
        UpdateBars()
        Print("Quest turned in; stopped tracking " .. JoinNames(removed, 4) .. ".")
    end
end

questCraftWatcher = CreateFrame("Frame")
for _, questEvent in ipairs({ "QUEST_ACCEPTED", "QUEST_TURNED_IN", "QUEST_REMOVED", "PLAYER_LOGIN" }) do
    pcall(questCraftWatcher.RegisterEvent, questCraftWatcher, questEvent)
end
questCraftWatcher:SetScript("OnEvent", function(_, event, arg1, arg2)
    if event == "PLAYER_LOGIN" then
        C_Timer.After(15, function() Safe("quest crafts", CheckQuestCrafts)() end)
    elseif event == "QUEST_ACCEPTED" then
        -- (Some clients pass the log index first, the quest ID second.)
        local questID = (arg2 and arg2 ~= 0) and arg2 or arg1
        -- A moment for its objectives to load.
        C_Timer.After(1, function() Safe("quest crafts", CheckQuestCrafts)(questID) end)
    elseif event == "QUEST_TURNED_IN" then
        Safe("quest crafts", QuestTurnedIn)(arg1)
    elseif event == "QUEST_REMOVED" then
        -- Abandoned (or turned in): it may ask again if you pick it up again.
        if arg1 and settings.questOffers then QuestOffers()[arg1] = nil end
    end
end)

-- An icon beside each quest's tracking checkbox in the quest log, for a
-- quest that wants items you can make (or could, once you learn the
-- recipe) that aren't tracked yet: click to track them. Works with the map's
-- quest list; checked whenever it redraws.
local function QuestRowIcon(row)
    local icon = row.barTabQuestIcon
    if icon then return icon end
    icon = CreateFrame("Button", nil, row)
    icon:SetSize(16, 16)
    icon:SetNormalTexture("Interface\\AddOns\\BarTab\\Media\\icon")
    icon:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    icon:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("BarTab: track for this quest")
        for _, craft in ipairs(self.crafts or {}) do
            GameTooltip:AddLine(craft.need .. " " .. craft.name .. (craft.notLearned and " (not learned yet)" or ""), 1, 1, 1)
        end
        GameTooltip:AddLine("Click to track them; they're untracked once you have them all.", 0.7, 0.7, 0.7, true)
        ShowSolidTip(GameTooltip)
    end)
    icon:SetScript("OnLeave", function() GameTooltip:Hide() end)
    icon:SetScript("OnClick", function(self)
        if not self.crafts or #self.crafts == 0 then return end
        QuestOffers()[self.questID] = true
        Safe("quest crafts", TrackQuestCrafts)({ questID = self.questID, crafts = self.crafts })
        self:Hide()
    end)
    row.barTabQuestIcon = icon
    return icon
end

function UpdateQuestLogIcons()
    local contents = QuestScrollFrame and QuestScrollFrame.Contents
    if not (contents and contents.GetChildren) then return end
    for _, row in ipairs({ contents:GetChildren() }) do
        local questID = row.questID
        local check = row.Checkbox or row.CheckBox or row.Check
        if questID and check and row:IsShown() and settings.questRecipes ~= false then
            local ok, crafts = pcall(QuestCrafts, { questID = questID })
            local icon = QuestRowIcon(row)
            if ok and crafts and #crafts > 0 then
                icon.questID, icon.crafts = questID, crafts
                icon:ClearAllPoints()
                icon:SetPoint("RIGHT", check, "LEFT", -2, 0)
                icon:Show()
            else
                icon:Hide()
            end
        elseif row.barTabQuestIcon then
            row.barTabQuestIcon:Hide()
        end
    end
end

-- The quest log can load after BarTab: hook it once it's there.
local questIconsHooked = false
function HookQuestLogIcons()
    if questIconsHooked or not hooksecurefunc then return end
    if type(_G.QuestLogQuests_Update) == "function" then
        questIconsHooked = pcall(hooksecurefunc, "QuestLogQuests_Update", function()
            Safe("quest icons", UpdateQuestLogIcons)()
        end)
    end
    if QuestScrollFrame and QuestScrollFrame.HookScript and not QuestScrollFrame.barTabHooked then
        QuestScrollFrame.barTabHooked = true
        QuestScrollFrame:HookScript("OnShow", function()
            C_Timer.After(0.1, function() Safe("quest icons", UpdateQuestLogIcons)() end)
        end)
    end
end
HookQuestLogIcons()
questIconWatcher = CreateFrame("Frame")
pcall(questIconWatcher.RegisterEvent, questIconWatcher, "ADDON_LOADED")
pcall(questIconWatcher.RegisterEvent, questIconWatcher, "QUEST_LOG_UPDATE")
questIconWatcher:SetScript("OnEvent", function(_, event)
    if event == "ADDON_LOADED" then
        HookQuestLogIcons()
    elseif QuestScrollFrame and QuestScrollFrame.IsVisible and QuestScrollFrame:IsVisible() then
        Safe("quest icons", UpdateQuestLogIcons)()
    end
end)

-- Enchant targets -------------------------------------------------------------
-- An enchant bar can be given the item it goes on (right-click > Enchant
-- target): each click then casts the enchant onto that item, through
-- C_TradeSkillUI.CraftEnchant, rather than leaving the cast waiting for you
-- to click the item. Kept per character and recipe in
-- settings.enchantTargets[character][recipeID] = { itemID, name, guid,
-- slot (an equipped slot) }. The game's own "replace the enchant?" and
-- "this will bind it" questions still come up; those are yours to answer.

-- Which inventory types an enchant goes on, from its name ("Enchant Bracer
-- - Lesser Stamina"). Weapon enchants go on any weapon; 2H ones only on
-- two-handers.
ENCHANT_SLOTS = {
    ["bracer"] = { INVTYPE_WRIST = true },
    ["chest"] = { INVTYPE_CHEST = true, INVTYPE_ROBE = true },
    ["cloak"] = { INVTYPE_CLOAK = true },
    ["boots"] = { INVTYPE_FEET = true },
    ["gloves"] = { INVTYPE_HAND = true },
    ["shield"] = { INVTYPE_SHIELD = true },
    ["2h weapon"] = { INVTYPE_2HWEAPON = true },
    ["weapon"] = { INVTYPE_WEAPON = true, INVTYPE_2HWEAPON = true, INVTYPE_WEAPONMAINHAND = true,
        INVTYPE_WEAPONOFFHAND = true },
}

function EnchantSlotsFor(recipeID)
    local name = GetRecipeName(recipeID)
    if not name then return nil end
    local kind = string.lower(name):match("^enchant ([%w%s]-) %- ")
    return kind and ENCHANT_SLOTS[kind] or nil
end

-- An enchant you put on an item ("Enchant Bracer - Lesser Stamina"), as
-- opposed to an Enchanting craft that makes something (a wand, a rod, an
-- oil), which batches like any other.
function IsItemEnchant(recipeID)
    local name = GetRecipeName(recipeID)
    return name and name:find("^Enchant .+ %- ") ~= nil or false
end

function EnchantTargets()
    settings.enchantTargets = settings.enchantTargets or {}
    local key = CharacterKey()
    settings.enchantTargets[key] = settings.enchantTargets[key] or {}
    return settings.enchantTargets[key]
end

-- The item's equip location ("INVTYPE_WRIST"), known even before the game
-- has the rest of the item's details.
local function InvTypeOf(itemID)
    local getInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    if getInstant then
        local ok, _, _, _, equipLoc = pcall(getInstant, itemID)
        if ok and equipLoc and equipLoc ~= "" then return equipLoc end
    end
    return (select(9, GetItemInfo(itemID)))
end

local function LocationGUID(location)
    if C_Item and C_Item.GetItemGUID and location then
        local ok, guid = pcall(C_Item.GetItemGUID, location)
        if ok then return guid end
    end
end

-- Items an enchant could go on: equipped first, then your bags.
-- { { itemID, name, slot | bag+bagSlot, equipped, guid } }
function EnchantCandidates(recipeID)
    local slots = EnchantSlotsFor(recipeID)
    if not slots then return nil end
    local list = {}
    for slot = 1, 19 do
        local itemID = GetInventoryItemID and GetInventoryItemID("player", slot)
        if itemID and slots[InvTypeOf(itemID) or ""] then
            local location = ItemLocation and ItemLocation.CreateFromEquipmentSlot
                and ItemLocation:CreateFromEquipmentSlot(slot)
            list[#list + 1] = { itemID = itemID, name = GetItemNameByID(itemID) or ("item " .. itemID),
                slot = slot, equipped = true, guid = LocationGUID(location) }
        end
    end
    local lastBag = NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4
    for bag = 0, lastBag do
        for bagSlot = 1, (C_Container.GetContainerNumSlots(bag) or 0) do
            local itemID = C_Container.GetContainerItemID and C_Container.GetContainerItemID(bag, bagSlot)
            if itemID and slots[InvTypeOf(itemID) or ""] then
                local location = ItemLocation and ItemLocation.CreateFromBagAndSlot
                    and ItemLocation:CreateFromBagAndSlot(bag, bagSlot)
                list[#list + 1] = { itemID = itemID, name = GetItemNameByID(itemID) or ("item " .. itemID),
                    bag = bag, bagSlot = bagSlot, guid = LocationGUID(location) }
            end
        end
    end
    return list
end

-- Where the chosen item is now: an ItemLocation and its candidate entry, or
-- nil if it's gone (sold, banked, broken down). Found by its GUID where the
-- game gives one, else the same item in the same place, else the same item.
function FindEnchantTarget(recipeID)
    local target = EnchantTargets()[recipeID]
    if not target then return nil end
    local candidates = EnchantCandidates(recipeID) or {}
    local found
    for _, c in ipairs(candidates) do
        if target.guid and c.guid == target.guid then found = c break end
    end
    if not found and target.slot then
        for _, c in ipairs(candidates) do
            if c.itemID == target.itemID and c.slot == target.slot then found = c break end
        end
    end
    if not found then
        -- Unequipped into your bags, or the other way round.
        for _, c in ipairs(candidates) do
            if c.itemID == target.itemID then found = c break end
        end
    end
    if not found or not ItemLocation then return nil end
    local location = found.equipped and ItemLocation:CreateFromEquipmentSlot(found.slot)
        or ItemLocation:CreateFromBagAndSlot(found.bag, found.bagSlot)
    return location, found
end

function EnchantAutoAccept()
    settings.enchantAutoAccept = settings.enchantAutoAccept or {}
    local key = CharacterKey()
    settings.enchantAutoAccept[key] = settings.enchantAutoAccept[key] or {}
    return settings.enchantAutoAccept[key]
end

-- The enchant BarTab last cast onto a chosen item, and when: only the
-- questions that cast raises are answered for you.
lastTargetedEnchant = nil

-- Crafts the recipe, onto its enchant target if it has one. Returns what
-- the game call returned (ok, err).
function CraftCall(recipeID, amount)
    if EnchantTargets()[recipeID] and C_TradeSkillUI.CraftEnchant then
        local location, found = FindEnchantTarget(recipeID)
        if location then
            -- One at a time: once the item has the enchant, the game asks
            -- before each next one ("replace it?"), which ends a batch, and
            -- only a click of yours can answer it.
            if (amount or 1) > 1 then
                if crafting and crafting.id == recipeID then crafting.amount = crafting.done + 1 end
                if not enchantOneSaid then
                    enchantOneSaid = true
                    Print("Enchanting a chosen item goes one cast per click: the game asks before each enchant after the first.")
                end
                amount = 1
            end
            CraftLog(("enchanting %s (%s)"):format(found.name, found.equipped and "equipped" or "in bags"))
            lastTargetedEnchant = { recipeID = recipeID, time = GetTime(), amount = amount or 1 }
            return pcall(C_TradeSkillUI.CraftEnchant, recipeID, amount, nil, location)
        end
        local name = EnchantTargets()[recipeID].name or "Its item"
        EnchantTargets()[recipeID] = nil
        Print(("%s isn't equipped or in your bags any more; %s goes back to None (click the item to enchant it)."):format(
            name, GetRecipeName(recipeID) or "the enchant"))
    end
    -- An enchant with no item chosen: each cast waits for you to click the
    -- item, so one at a time too.
    if (amount or 1) > 1 and IsItemEnchant(recipeID) then
        if crafting and crafting.id == recipeID then crafting.amount = crafting.done + 1 end
        amount = 1
    end
    return pcall(C_TradeSkillUI.CraftRecipe, recipeID, amount)
end

-- "Enchant target" submenu for an enchant's bar.
function EnchantTargetMenuEntry(recipeID)
    local candidates = EnchantCandidates(recipeID)
    if not candidates then return nil end
    local recipeName = GetRecipeName(recipeID) or "This enchant"
    local current = EnchantTargets()[recipeID]
    local choices = {
        { "None (click the item yourself)", function()
            EnchantTargets()[recipeID] = nil
            Print(recipeName .. ": no target; click the item when the cast asks for one.")
        end, selected = current == nil },
    }
    -- Same name twice: say which is which.
    local seen = {}
    for _, c in ipairs(candidates) do seen[c.name] = (seen[c.name] or 0) + 1 end
    for _, c in ipairs(candidates) do
        local label = c.name .. (c.equipped and " (Equipped)" or (seen[c.name] > 1 and (" (bag " .. c.bag .. ")") or ""))
        local isCurrent = current and ((current.guid and current.guid == c.guid)
            or (not current.guid and current.itemID == c.itemID and current.slot == c.slot))
        choices[#choices + 1] = { label, function()
            EnchantTargets()[recipeID] = { itemID = c.itemID, name = c.name, guid = c.guid,
                slot = c.equipped and c.slot or nil }
            Print(("%s: each click enchants %s."):format(recipeName, label))
        end, selected = isCurrent and true or false }
    end
    if #candidates == 0 then
        choices[#choices + 1] = { "(nothing it can go on in your bags or equipped)", function() end }
    end
    -- Answering the game's questions for you (off by default): replacing
    -- the item's enchant, and binding it to you.
    choices[#choices + 1] = { "Don't ask before replacing an enchant or binding the item", function()
        local auto = EnchantAutoAccept()
        auto[recipeID] = (not auto[recipeID]) or nil
        Print(("%s: %s"):format(recipeName, auto[recipeID]
            and "replaces the item's enchant and binds it without asking."
            or "asks before replacing an enchant or binding the item, as the game does."))
    end, check = true, isSelected = function() return EnchantAutoAccept()[recipeID] and true or false end }
    return { "Enchant target", choices = choices }
end

-- "Enchants: Willow Bracers (equipped)" on the bar's tooltip.
function AddEnchantTargetLine(recipeID)
    local target = recipeID and EnchantTargets()[recipeID]
    if not target then return end
    local _, found = FindEnchantTarget(recipeID)
    if found then
        GameTooltip:AddLine(("Enchants: %s%s"):format(found.name, found.equipped and " (equipped)" or ""), 0.6, 0.8, 1)
    else
        GameTooltip:AddLine(("Enchants: %s (not in your bags or equipped)"):format(target.name or "?"), 1, 0.5, 0.25)
    end
end

-- "Replace the enchant?" and "This will bind it to you", answered yes for a
-- recipe with "Don't ask..." ticked, while BarTab is casting it onto its
-- chosen item (a batch included). Any other time the game asks as usual.
-- The answer is the dialog's own Yes button, so it does just what your
-- click would. Watched both ways: the game's event, and the dialog showing.
-- (Enchanting from the profession asks with its own dialog,
-- REPLACE_TRADESKILL_ENCHANT, rather than the one for an enchant you then
-- click onto an item.)
ENCHANT_QUESTIONS = { REPLACE_ENCHANT = true, BIND_ENCHANT = true, REPLACE_TRADESKILL_ENCHANT = true }

-- The enchant question showing now, if any.
function EnchantQuestionShowing()
    if not StaticPopup_Visible then return nil end
    for which in pairs(ENCHANT_QUESTIONS) do
        if StaticPopup_Visible(which) then return which end
    end
end

-- Set once the game has ignored BarTab's answer this session: from then on
-- the questions are left to you (an ignored Yes closes the dialog and the
-- enchant with it).
enchantAnswerIgnored = false

function AnswerEnchantQuestion(which)
    local cast = lastTargetedEnchant
    if not cast then CraftLog(which .. ": not a cast onto a chosen item") return end
    if not EnchantAutoAccept()[cast.recipeID] then CraftLog(which .. ": \"Don't ask\" is off") return end
    if enchantAnswerIgnored then CraftLog(which .. ": left to you (the game ignored BarTab's answer before)") return end
    -- The batch is still going (or it's the moment after the cast).
    local ours = (crafting and crafting.id == cast.recipeID) or GetTime() - cast.time < 15
    if not ours then CraftLog(which .. ": the cast was too long ago") return end
    if cast.answering then return end
    -- Only as part of your click or key press: the game ignores an answer
    -- an addon gives at any other time (and calls it a blocked action).
    if not lastCraftClick or GetTime() - lastCraftClick > 1 then
        CraftLog(which .. ": not part of a click; left to you")
        return
    end
    local function Click()
        local name = StaticPopup_Visible and StaticPopup_Visible(which)
        local dialog = name and _G[name]
        if not dialog then return false end
        cast.answering = true
        CraftLog("answering " .. which .. " for " .. tostring(cast.recipeID))
        local button = dialog.button1 or (dialog.GetButton and dialog:GetButton(1))
        if button and button.Click then
            button:Click()
        elseif StaticPopup_OnClick then
            StaticPopup_OnClick(dialog, 1)
        end
        -- Did the game take it? The enchant starts casting if so.
        local before = castStarts[cast.recipeID]
        C_Timer.After(0.6, function()
            cast.answering = nil
            if CastingNow() or (castStarts[cast.recipeID] and castStarts[cast.recipeID] ~= before) then
                CraftLog(which .. ": answered; the enchant is casting")
                return
            end
            CraftLog(which .. ": answered, but nothing started casting")
            enchantAnswerIgnored = true
            Print("The game didn't take BarTab's answer to its question, so it closed without enchanting. "
                .. "BarTab will leave those questions to you this session; click the bar again and answer Yes.")
        end)
        return true
    end
    -- Right away while it's still part of your click, if the dialog is up
    -- already; else as soon as it shows.
    if Click() then return end
    local tries = 0
    local function Later()
        tries = tries + 1
        if Click() then return end
        if tries < 5 then C_Timer.After(0.1, Later) else CraftLog(which .. ": no dialog showed") end
    end
    C_Timer.After(0, Later)
end

enchantQuestionWatcher = CreateFrame("Frame")
for event in pairs(ENCHANT_QUESTIONS) do
    pcall(enchantQuestionWatcher.RegisterEvent, enchantQuestionWatcher, event)
end
enchantQuestionWatcher:SetScript("OnEvent", function(_, event)
    Safe("enchant questions", AnswerEnchantQuestion)(event)
end)
if hooksecurefunc and StaticPopup_Show then
    hooksecurefunc("StaticPopup_Show", function(which)
        if ENCHANT_QUESTIONS[which] then Safe("enchant questions", AnswerEnchantQuestion)(which) end
    end)
end

-- The game refusing a craft BarTab asked for outside a click ("Interface
-- action failed because of an AddOn"): from then on this session, crafts
-- that would start by themselves (the last point of a skill goal) wait for
-- your click instead.
craftNeedsClick = false
blockedWatcher = CreateFrame("Frame")
for _, blockedEvent in ipairs({ "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN" }) do
    pcall(blockedWatcher.RegisterEvent, blockedWatcher, blockedEvent)
end
blockedWatcher:SetScript("OnEvent", function(_, event, addon, action)
    if addon ~= "BarTab" then return end
    CraftLog(event .. " " .. tostring(action))
    if type(action) == "string" and (action:find("Craft") or action:find("TradeSkill")) then
        craftNeedsClick = true
    end
end)
