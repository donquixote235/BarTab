-- BarTab: core: saved data, item counting, recipes, tooltips.
--
-- BarTab is split over several files (listed in BarTab.toc). They all
-- share one private table as their global environment, so what one file
-- defines is visible to the others without adding anything to _G.
-- Names not found there fall back to the real globals.
local addonName, ns = ...
setmetatable(ns, { __index = _G })
setfenv(1, ns)
ADDON_NAME = addonName


-- Replaced with the saved BarTabDB table once ADDON_LOADED fires.
trackedItems = {}
-- Replaced with the saved BarTabSettings table once ADDON_LOADED fires.
settings = {}
bars = {}        -- every bar ever created, for iteration
barsByKey = {}   -- section + item key -> its bar
updatePending = false
trackerSetupTried = false
-- (The settings window, minimap button and help text live in do ... end
-- blocks so their helpers don't count toward Lua's 200-local limit.)

-- Crafting bars assigned to a recipe are labeled with what you're making
-- (e.g. "Hillman's Cloak") while still counting the material (Heavy Leather).
function DisplayName(item)
    return item.label or item.name
end

function Print(message)
    DEFAULT_CHAT_FRAME:AddMessage("|cff66ccffBarTab:|r " .. message)
end

-- BarTab's own tooltips (bars, settings, windows) with a solid background,
-- so what's under them doesn't show through. The tooltip's own color is
-- kept, just made opaque, and put back when it hides (the same tooltip
-- shows the game's item and spell tips too).
local function TipCenter(tip)
    local slice = tip.NineSlice
    if slice and slice.Center and slice.Center.GetVertexColor then
        return function() return slice.Center:GetVertexColor() end,
            function(r, g, b, a) slice.Center:SetVertexColor(r, g, b, a) end
    end
    if tip.GetBackdropColor and tip.SetBackdropColor then
        return function() return tip:GetBackdropColor() end,
            function(r, g, b, a) tip:SetBackdropColor(r, g, b, a) end
    end
end

function ShowSolidTip(tip)
    tip = tip or GameTooltip
    tip:Show()
    -- A solid layer under the tooltip's own background (some clients and
    -- skins draw it see-through whatever its color says), inside the border.
    if not tip.barTabUnder and tip.CreateTexture then
        local okTex, under = pcall(tip.CreateTexture, tip, nil, "BACKGROUND", nil, -8)
        if okTex and under then
            under:SetColorTexture(0.02, 0.02, 0.04, 1)
            under:SetPoint("TOPLEFT", tip, "TOPLEFT", 3, -3)
            under:SetPoint("BOTTOMRIGHT", tip, "BOTTOMRIGHT", -3, 3)
            tip.barTabUnder = under
        end
    end
    if tip.barTabUnder then tip.barTabUnder:Show() end
    if not tip.barTabUnderHook and tip.HookScript then
        tip.barTabUnderHook = true
        tip:HookScript("OnHide", function(self) if self.barTabUnder then self.barTabUnder:Hide() end end)
    end
    local okFind, get, set = pcall(TipCenter, tip)
    if not okFind or not get then return end
    local ok, r, g, b, a = pcall(get)
    if not ok or not r then return end
    if not tip.barTabColor then tip.barTabColor = { r, g, b, a or 1 } end
    local saved = tip.barTabColor
    pcall(set, saved[1], saved[2], saved[3], 1)
    if not tip.barTabSolidHook then
        tip.barTabSolidHook = true
        tip:HookScript("OnHide", function(self)
            local kept = self.barTabColor
            if not kept then return end
            self.barTabColor = nil
            local okAgain, _, setAgain = pcall(TipCenter, self)
            if okAgain and setAgain then pcall(setAgain, kept[1], kept[2], kept[3], kept[4]) end
        end)
    end
end

-- Errors in code BarTab runs inside Blizzard's own updates (the objective
-- tracker) are caught, so they can't stop that update partway and freeze
-- the tracker. They're kept (last 5) for /bartab errors, and mentioned once per
-- session.
errorNoticeShown = false

function ReportError(where, err)
    local log = settings and settings.errorLog
    if settings then
        settings.errorLog = settings.errorLog or {}
        log = settings.errorLog
        table.insert(log, 1, {
            where = where,
            message = tostring(err),
            when = date and date("%Y-%m-%d %H:%M") or "",
            version = C_AddOns and C_AddOns.GetAddOnMetadata
                and C_AddOns.GetAddOnMetadata("BarTab", "Version") or nil,
        })
        while #log > 5 do table.remove(log) end
    end
    if not errorNoticeShown then
        errorNoticeShown = true
        Print("hit an error while updating (" .. where .. "); your tracker keeps working. "
            .. "Type /bartab errors to see it.")
    end
end

-- /bartab debug perf: time spent in each kind of work, by name: count,
-- total ms, slowest single call. (Bar refreshes and tracker redraws have
-- their own counts in Tracker.lua.)
perf = perf or {}
perf.handlers = perf.handlers or {}

function PerfStart()
    return debugprofilestop and debugprofilestop() or nil
end

function PerfStop(name, started)
    if not started then return end
    local ms = debugprofilestop() - started
    local entry = perf.handlers[name]
    if not entry then
        entry = { count = 0, ms = 0, max = 0 }
        perf.handlers[name] = entry
    end
    entry.count = entry.count + 1
    entry.ms = entry.ms + ms
    if ms > entry.max then entry.max = ms end
end

-- Runs fn safely: an error is reported instead of passed on. Timed under
-- its name for /bartab debug perf.
function Safe(where, fn)
    return function(...)
        local started = PerfStart()
        local ok, err = pcall(fn, ...)
        PerfStop(where, started)
        if not ok then ReportError(where, err) end
    end
end

-- BarTab's windows: the game's standard frame, with a solid backing (the
-- frame's own background lets what's behind show through), and brought to
-- the front when clicked.
function CreateBarTabWindow(name)
    local frame = CreateFrame("Frame", name, UIParent, "BasicFrameTemplateWithInset")
    local backing = frame:CreateTexture(nil, "BACKGROUND", nil, -8)
    backing:SetPoint("TOPLEFT", 2, -2)
    backing:SetPoint("BOTTOMRIGHT", -2, 2)
    backing:SetColorTexture(0.05, 0.05, 0.06, 0.96)
    frame.barTabBacking = backing
    if frame.SetToplevel then frame:SetToplevel(true) end
    return frame
end

function CountOwned(itemID)
    if C_Item and C_Item.GetItemCount then
        -- Bags plus reagent bank (if the client has one), like crafting uses.
        return C_Item.GetItemCount(itemID, false, false, true) or 0
    end
    if _G.GetItemCount then
        return _G.GetItemCount(itemID) or 0
    end
    return 0
end

-- Works out how many crafts the current bag contents allow, straight from
-- the recipe's required reagents. The game's own GetCraftableCount is cached
-- and can lag behind bag changes, so it's only used as a fallback.
function ComputeCraftableCount(recipeID)
    if not (C_TradeSkillUI and C_TradeSkillUI.GetRecipeSchematic) then
        return nil
    end

    local ok, schematic = pcall(C_TradeSkillUI.GetRecipeSchematic, recipeID, false)
    if not ok or type(schematic) ~= "table"
        or type(schematic.reagentSlotSchematics) ~= "table" then
        return nil
    end

    local result
    for _, slot in ipairs(schematic.reagentSlotSchematics) do
        local needed = tonumber(slot.quantityRequired) or 0
        if slot.required ~= false and needed > 0 and slot.reagents then
            local owned = 0
            for _, reagent in ipairs(slot.reagents) do
                if reagent.itemID then
                    owned = owned + CountOwned(reagent.itemID)
                end
            end
            local crafts = math.floor(owned / needed)
            if not result or crafts < result then
                result = crafts
            end
        end
    end

    return result
end

function GetItemNameByID(itemID)
    if C_Item and C_Item.GetItemNameByID then
        return C_Item.GetItemNameByID(itemID)
    end
    if C_Item and C_Item.GetItemInfo then
        return (C_Item.GetItemInfo(itemID))
    end
end

-- Bars named "item 1529" (made before the game had loaded that item) get
-- their real name once it's known: at login, and when the game reports the
-- item has loaded. The bar's key holds its name, so it moves to the new key;
-- anything pointing at the old key or name follows. If a bar by the real
-- name already exists for the same recipe, the two are merged.
placeholderPending = {} -- itemID -> true while waiting for its name

function FixPlaceholderNames()
    if not trackedItems then return end
    local found = {}
    for key, item in pairs(trackedItems) do
        local id = tonumber((item.name or ""):match("^item (%d+)$"))
        if id then
            local ok, real = pcall(GetItemNameByID, id)
            if ok and real and real ~= "" then
                found[#found + 1] = { key = key, item = item, id = id, real = real }
                placeholderPending[id] = nil
            else
                placeholderPending[id] = true
                if C_Item and C_Item.RequestLoadItemDataByID then
                    pcall(C_Item.RequestLoadItemDataByID, id)
                end
            end
        end
    end
    if #found == 0 then return end
    for _, entry in ipairs(found) do
        local item, oldKey = entry.item, entry.key
        local oldLower, newLower = string.lower(item.name), string.lower(entry.real)
        item.name = entry.real
        item.itemID = item.itemID or entry.id
        knownItemIDs[newLower] = entry.id
        local newKey = oldKey
        if oldKey:sub(1, #oldLower) == oldLower then
            newKey = newLower .. oldKey:sub(#oldLower + 1)
        end
        if newKey ~= oldKey then
            local existing = trackedItems[newKey]
            trackedItems[oldKey] = nil
            if existing then
                existing.goal = math.max(existing.goal or 0, item.goal or 0)
            else
                trackedItems[newKey] = item
            end
            for _, other in pairs(trackedItems) do
                if other.chainFor == oldKey then other.chainFor = newKey end
            end
        end
        if item.recipeID and settings.recipeFocus and settings.recipeFocus[item.recipeID] == oldLower then
            settings.recipeFocus[item.recipeID] = newLower
        end
        if item.container and settings.containerFocus
            and settings.containerFocus[item.container.id] == oldLower then
            settings.containerFocus[item.container.id] = newLower
        end
    end
    UpdateBars()
end

-- The recipe's required ingredients for one craft:
-- { {name=, have=, need=}, ... }, or nil if the recipe can't be read.
function GetRecipeReagents(recipeID)
    if not (recipeID and C_TradeSkillUI and C_TradeSkillUI.GetRecipeSchematic) then
        return nil
    end
    local ok, schematic = pcall(C_TradeSkillUI.GetRecipeSchematic, recipeID, false)
    if not ok or type(schematic) ~= "table"
        or type(schematic.reagentSlotSchematics) ~= "table" then
        return nil
    end

    local list = {}
    for _, slot in ipairs(schematic.reagentSlotSchematics) do
        local need = tonumber(slot.quantityRequired) or 0
        if slot.required ~= false and need > 0 and slot.reagents and slot.reagents[1] then
            local have, name = 0, nil
            for _, reagent in ipairs(slot.reagents) do
                if reagent.itemID then
                    have = have + CountOwned(reagent.itemID)
                    name = name or GetItemNameByID(reagent.itemID)
                end
            end
            if not name and C_Item and C_Item.RequestLoadItemDataByID then
                pcall(C_Item.RequestLoadItemDataByID, slot.reagents[1].itemID)
            end
            list[#list + 1] = {
                name = name or ("item " .. tostring(slot.reagents[1].itemID)),
                itemID = slot.reagents[1].itemID,
                have = have,
                need = need,
            }
        end
    end
    return list
end

-- How many of the named item one craft of the recipe uses (nil if none).
function GetReagentQuantity(recipeID, itemName)
    if not (recipeID and itemName and C_TradeSkillUI
        and C_TradeSkillUI.GetRecipeSchematic) then
        return nil
    end

    local ok, schematic = pcall(C_TradeSkillUI.GetRecipeSchematic, recipeID, false)
    if not ok or type(schematic) ~= "table"
        or type(schematic.reagentSlotSchematics) ~= "table" then
        return nil
    end

    local wanted = string.lower(itemName)
    for _, slot in ipairs(schematic.reagentSlotSchematics) do
        for _, reagent in ipairs(slot.reagents or {}) do
            local name = reagent.itemID and GetItemNameByID(reagent.itemID)
            if name and string.lower(name) == wanted then
                return tonumber(slot.quantityRequired)
            end
        end
    end
end

function GetCraftableCount(recipeID)
    if not recipeID then return nil end

    local computed = ComputeCraftableCount(recipeID)
    if computed then return computed end

    if C_TradeSkillUI and C_TradeSkillUI.GetCraftableCount then
        local ok, amount = pcall(C_TradeSkillUI.GetCraftableCount, recipeID)
        if ok and type(amount) == "number" then
            return amount
        end
    end
end

function ShowBarTooltip(owner)
    local item = trackedItems[owner.itemKey]
    GameTooltip:SetOwner(owner, "ANCHOR_TOP")

    if item and item.container then
        GameTooltip:SetText(item.container.name)
        AddStorageLines(item.name)
        AddSessionLines(item)
        GameTooltip:AddLine("Fill with any one of:", 1, 0.82, 0)
        for _, option in ipairs(item.container.options or {}) do
            local have = GetItemCount(option.name)
            local done = have >= option.count
            GameTooltip:AddLine(("  %s: %d / %d%s"):format(option.name, math.min(have, option.count),
                option.count, done and " (ready)" or ""), done and 1 or 0.7, done and 1 or 0.7, done and 1 or 0.7)
        end
        local _, full = GetFillState(item)
        if full and FindFullStack(item.name, item.goal) then
            GameTooltip:AddLine("Click: fill " .. item.container.name .. " with "
                .. item.goal .. " " .. item.name, 0.5, 1, 0.5)
        elseif full then
            GameTooltip:AddLine("Your " .. item.name .. " is split across stacks; the crate needs "
                .. item.goal .. " in one stack.", 1, 0.82, 0)
            GameTooltip:AddLine("BarTab is combining them; this bar turns Ready in a moment.", 0.5, 1, 0.5)
        end
        GameTooltip:AddLine("Right-click: options", 0.7, 0.7, 0.7)
        ShowSolidTip(GameTooltip)
        return
    end

    if item and item.matBar then
        AddMaterialBarTooltip(item)
        return
    end
    if item and item.recBar then
        AddRecipeBarTooltip(item)
        return
    end
    if item and item.altNeed then
        GameTooltip:SetText(DisplayName(item))
        GameTooltip:AddLine(("%s's bars are short %d %s (from their last saved bags and bank)."):format(
            item.altName, item.goal, item.name), 1, 1, 1, true)
        local okMake, producer = pcall(AltNeedProducer, item)
        if okMake and producer then
            GameTooltip:AddLine(("Click: make them (%s), and BarTab offers to mail them at a mailbox."):format(
                producer.recipeName or item.name), 0.5, 1, 0.5, true)
        else
            GameTooltip:AddLine("Gather them, and BarTab offers to mail them at a mailbox.", 0.5, 1, 0.5, true)
        end
        AddStorageLines(item.name)
        pcall(AddSourceLines, item.name)
        GameTooltip:AddLine("Right-click: hide it, or turn this off", 0.7, 0.7, 0.7)
        ShowSolidTip(GameTooltip)
        return
    end
    if not item or not item.recipeID then
        GameTooltip:SetText(item and item.name or "No recipe assigned")
        if item then
            GameTooltip:AddLine("No recipe assigned", 0.7, 0.7, 0.7)
            AddStorageLines(item.name)
            AddSharedLines(item)
            AddSessionLines(item)
            AddChainLines(item)
            if item.noVendor then
                GameTooltip:AddLine("Not bought at vendors", 0.8, 0.8, 0.8)
            end
        end
        GameTooltip:AddLine("Right-click: options", 0.7, 0.7, 0.7)
        if owner.isBar then
            GameTooltip:AddLine("Ctrl-drag: reorder", 0.7, 0.7, 0.7)
        end
        ShowSolidTip(GameTooltip)
        return
    end

    local craftable = GetCraftableCount(item.recipeID)
    local barCrafts = GetBarCraftCount(item)

    GameTooltip:SetText(DisplayName(item))
    pcall(AddEnchantTargetLine, item.recipeID)
    if item.label and IsOutputBar(item) then
        GameTooltip:AddLine(("Making: %s, until you have %d"):format(item.name, item.goal), 0.8, 0.8, 0.8)
        -- Toward the next craft past what you can make (or could, buying
        -- vendor items): "Next craft: 16 / 18 materials".
        local okCounts, counts = pcall(OutputCraftCounts, item)
        if okCounts and counts then
            local available = counts.vendor
            if available < CraftsToTarget(item) then
                local okNext, have, need, make = pcall(OutputNextCraft, item, available)
                if okNext and need > 0 then
                    local canMake = math.min(need - have, make or 0)
                    GameTooltip:AddLine(("Next craft: %d / %d materials%s (the dim part of the bar)"):format(have, need,
                        canMake > 0 and (", and you can make " .. canMake .. " more (blue)") or ""), 0.8, 0.8, 0.8, true)
                end
            end
        end
    elseif item.label then
        local perCraft = GetReagentQuantity(item.recipeID, item.name)
        GameTooltip:AddLine("Material: " .. item.name
            .. (perCraft and (" (" .. perCraft .. " per craft)") or ""), 0.8, 0.8, 0.8)
    end

    -- Shopping list for one craft when the recipe needs more than one thing.
    local reagents = GetRecipeReagents(item.recipeID)
    local outputBar = IsOutputBar(item)
    if reagents and (#reagents > 1 or outputBar) then
        if outputBar and craftable and craftable > 0 then
            local _, made = GetRecipeOutput(item.recipeID)
            local more = math.min(craftable * (made or 1), math.max(0, item.goal - GetBarCount(item)))
            GameTooltip:AddLine(("Your bags hold enough to make %d more (the lighter part of the bar)."):format(more),
                0.6, 0.85, 1, true)
        end
        local crafts = outputBar and CraftsToTarget(item) or 1
        if outputBar and crafts > 1 then
            -- For every craft still to go, with what recipes above it in
            -- your list take out first: no mental math for the second one.
            local claims = (RecipeClaims and RecipeClaims()[item.recipeID]) or {}
            GameTooltip:AddLine(("Ingredients for the %d still to make (yours / need):"):format(crafts), 1, 0.82, 0)
            for _, reagent in ipairs(reagents) do
                local total = reagent.need * crafts
                local vendor = IsVendorMaterial({ name = reagent.name, itemID = reagent.itemID })
                local mine = reagent.have
                local share = not vendor and claims[string.lower(reagent.name)]
                if share and share < mine then mine = share end
                -- What recipes above took of what this one needs (not your extra).
                local held = math.max(0, math.min(reagent.have, total) - mine)
                local lacking = total - math.min(mine, total)
                local notes = {}
                if lacking > 0 then notes[#notes + 1] = lacking .. " short" end
                if held > 0 then notes[#notes + 1] = held .. " held by recipes above" end
                GameTooltip:AddLine(("  %s: %d / %d%s"):format(reagent.name, math.min(mine, total), total,
                    #notes > 0 and (" (" .. table.concat(notes, "; ") .. ")") or ""),
                    lacking > 0 and 1 or 0.85, lacking > 0 and 0.82 or 0.85, lacking > 0 and 0 or 0.85)
            end
        else
            GameTooltip:AddLine("Ingredients (have / need):", 1, 0.82, 0)
            for _, reagent in ipairs(reagents) do
                local short = reagent.have < reagent.need
                GameTooltip:AddLine(("  %s: %d / %d%s"):format(reagent.name, reagent.have,
                    reagent.need, short and (" (" .. (reagent.need - reagent.have) .. " short)") or ""),
                    short and 1 or 0.85, short and 0.82 or 0.85, short and 0 or 0.85)
            end
        end
    end

    AddStorageLines(item.name)
    AddSharedLines(item)
    AddSessionLines(item)
    AddChainLines(item)
    pcall(AddRequirementLines, item)
    if GetBarCount(item) < (item.goal or 0) then pcall(AddSourceLines, item.name) end
    if item.noVendor then
        GameTooltip:AddLine("Not bought at vendors", 0.8, 0.8, 0.8)
    end
    local pos, total
    if RecipePriority then pos, total = RecipePriority(item.recipeID) end
    if pos and total and total > 1 then
        GameTooltip:AddLine(("Priority: %s of %d tracked crafts"):format(Ordinal(pos), total), 0.8, 0.8, 0.8)
    end
    local skillLine = SkillLimitLine(item)
    if skillLine then GameTooltip:AddLine(skillLine, 0.8, 0.8, 0.8) end
    local goalLine = SkillGoalLine(item)
    if goalLine then GameTooltip:AddLine(goalLine, 1, 1, 1) end
    if item.notLearned then
        GameTooltip:AddLine("Not learned yet" .. (item.needSkill and (" (needs " .. item.needSkill .. ")") or "")
            .. "; becomes active when you learn it", 1, 0.82, 0, true)
        local okWhere, where = pcall(RecipeSources, item.recipeName)
        if okWhere and where and #where > 0 then
            for _, line in ipairs(where) do GameTooltip:AddLine(line, 0.8, 0.8, 0.8) end
        else
            GameTooltip:AddLine("Where to learn it: not at a trainer or vendor you've visited", 0.6, 0.6, 0.6, true)
        end
    end
    local afterLabel = AfterCraftLabel(item)
    if CountsDown(item) then
        local left = CraftsLeft(item.recipeID)
        if left then
            GameTooltip:AddLine("Counting down: " .. left .. (left == 1 and " craft" or " crafts") .. " left"
                .. (afterLabel and (", then " .. afterLabel) or ", then moves to Inactive"), 0.8, 0.8, 0.8)
            afterLabel = nil
        end
    end
    if afterLabel then
        GameTooltip:AddLine("After crafting: " .. afterLabel, 0.8, 0.8, 0.8)
    end
    -- What each click does (set in the settings window).
    local function timed(crafts)
        local time = BatchTimeText(item.recipeID, crafts)
        return time and (", " .. time) or ""
    end
    -- An enchant with a chosen item goes one cast per click, whatever the
    -- click (the game asks before each enchant after the first).
    local okTarget, _, enchantOnto = pcall(FindEnchantTarget, item.recipeID)
    if not okTarget then enchantOnto = nil end
    local okEnchant, itemEnchant = pcall(IsItemEnchant, item.recipeID)
    itemEnchant = okEnchant and itemEnchant
    local function describe(action)
        if enchantOnto and (action == "one" or action == "fit" or action == "max") then
            return "enchant " .. enchantOnto.name .. " once" .. (BatchTimeText(item.recipeID, 1)
                and (" (" .. BatchTimeText(item.recipeID, 1) .. ")") or "")
        end
        -- No item chosen: each cast waits for you to click the item.
        if itemEnchant and (action == "one" or action == "fit" or action == "max") then
            return "enchant once (click the item)"
        end
        if action == "one" then
            return "craft 1" .. (BatchTimeText(item.recipeID, 1) and (" (" .. BatchTimeText(item.recipeID, 1) .. ")") or "")
        elseif action == "fit" then
            return barCrafts and ("craft " .. barCrafts .. " (fits the bar" .. timed(barCrafts) .. ")") or "craft as many as fit the bar"
        elseif action == "max" then
            -- A goal bar's clicks only craft what's still needed.
            local most = craftable
            if most and outputBar then most = math.min(most, CraftsToTarget(item)) end
            return most and ("craft " .. most .. " (maximum available" .. timed(most) .. ")") or "craft all you can"
        end
        return "nothing"
    end
    for _, modifier in ipairs(CLICK_MODIFIERS) do
        GameTooltip:AddLine(modifier.label .. ": " .. describe(GetClickAction(modifier.key)), 1, 1, 1)
    end
    GameTooltip:AddLine("Current action: " .. describe(GetClickAction(CurrentModifier())), 0.5, 1, 0.5)

    GameTooltip:AddLine("Right-click: options", 0.7, 0.7, 0.7)
    if owner.isBar then
        GameTooltip:AddLine("Ctrl-click: open recipe  ·  Ctrl-drag: reorder", 0.7, 0.7, 0.7)
    else
        GameTooltip:AddLine("Ctrl-click: open recipe", 0.7, 0.7, 0.7)
    end

    ShowSolidTip(GameTooltip)
end

-- Click actions on recipe bars (chosen in the settings window) ---------------

CLICK_ACTIONS = {
    { key = "one", name = "Craft 1" },
    { key = "fit", name = "Craft as many as fit the bar" },
    { key = "max", name = "Craft all you can" },
    { key = "none", name = "Do nothing" },
}
CLICK_MODIFIERS = {
    { key = "click", label = "Click", default = "one" },
    { key = "shift", label = "Shift-click", default = "fit" },
    { key = "alt", label = "Alt-click", default = "max" },
}

function GetClickAction(modifier)
    local chosen = settings.clickActions and settings.clickActions[modifier]
    if chosen then return chosen end
    for _, entry in ipairs(CLICK_MODIFIERS) do
        if entry.key == modifier then return entry.default end
    end
    return "one"
end

-- Alt wins if both Alt and Shift are held.
function CurrentModifier()
    if IsAltKeyDown() then return "alt" end
    if IsShiftKeyDown() then return "shift" end
    return "click"
end

-- "Can't craft Minor Mana Potion: missing Empty Vial (0 / 1, sold by
-- vendors)." when one craft's ingredients aren't all in your bags.
function MissingMaterialsText(recipeID)
    local parts = {}
    for _, reagent in ipairs(GetRecipeReagents(recipeID) or {}) do
        if reagent.have < reagent.need then
            local vendor = reagent.itemID and ((KNOWN_VENDOR_ITEMS and KNOWN_VENDOR_ITEMS[reagent.itemID])
                or (VendorBuyPrice and VendorBuyPrice(reagent.itemID)))
            parts[#parts + 1] = ("%s (%d / %d%s)"):format(reagent.name, reagent.have, reagent.need,
                vendor and ", sold by vendors" or "")
        end
    end
    local claimed = ClaimedByEarlierText and ClaimedByEarlierText(recipeID)
    if #parts == 0 and not claimed then return nil end
    local name = (GetRecipeName and GetRecipeName(recipeID)) or "this recipe"
    if #parts == 0 then return ("Can't craft %s for this bar:%s"):format(name, claimed) end
    return ("Can't craft %s: missing %s.%s"):format(name, table.concat(parts, ", "), claimed or "")
end

-- How many to craft for an action; nil plus a message when there's nothing to do.
-- The skill level a recipe's bars work toward, if any: "Make until I
-- reach...", or a stop rule at a skill level ("stop tracking at 80"), which
-- says the same thing for a one-craft bar: keep going until then.
function SkillGoalOf(item)
    if not (item and item.recipeID) then return nil end
    if item.skillGoal then return item.skillGoal end
    local level
    for _, other in pairs(trackedItems) do
        if other.recipeID == item.recipeID and not other.container then
            if other.skillGoal then return other.skillGoal end
            level = level or other.untilSkill
        end
    end
    return item.untilSkill or level
end

function ResolveCraftAmount(item, action)
    if action == "one" then
        return 1
    elseif action == "max" then
        local amount = GetCraftableCount(item.recipeID) or 0
        if amount < 1 then
            return nil, MissingMaterialsText(item.recipeID) or "You don't have the materials to craft this recipe."
        end
        return amount
    elseif action == "fit" then
        -- "Make until I reach...": as many as your materials allow; the
        -- batch stops when the skill gets there (yellow and green crafts
        -- don't always give a point, so the bar's count can run out first).
        local goal = SkillGoalOf(item)
        if goal then
            local craftable = GetCraftableCount(item.recipeID) or 0
            local bar = GetBarCraftCount(item) or 0
            if craftable > bar then return craftable end
        end
        local amount = GetBarCraftCount(item)
        if not amount then return nil, "Couldn't work out how many fit the bar." end
        if amount < 1 and (GetCraftableCount(item.recipeID) or 1) < 1 then
            return nil, MissingMaterialsText(item.recipeID) or "You don't have the materials to craft this recipe."
        end
        if amount < 1 then return nil, "Nothing to craft within this bar." end
        return amount
    end
    return nil -- "Do nothing"
end

-- Lower-case item name -> item ID, for anything seen in your bags.
knownItemIDs = {}

-- One scan of your bags, shared by everything that counts items until the
-- bags change (or the next frame): counts by item ID and by lower-case name.
bagScan = nil
bagsDirty = true

function ScanBags()
    local now = GetTime()
    if bagScan and not bagsDirty and bagScan.time == now then return bagScan end
    local byID, byName = {}, {}
    -- Includes the reagent bag on clients that have one.
    local lastBag = NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS
    for bag = 0, lastBag do
        local numSlots = C_Container.GetContainerNumSlots(bag) or 0
        for slot = 1, numSlots do
            local link = C_Container.GetContainerItemLink(bag, slot)
            if link then
                local name = link:match("%[(.-)%]")
                local itemID = tonumber(link:match("item:(%d+)"))
                local info = C_Container.GetContainerItemInfo(bag, slot)
                local count = (info and info.stackCount) or 1
                if itemID then byID[itemID] = (byID[itemID] or 0) + count end
                if name then
                    local lower = string.lower(name)
                    byName[lower] = (byName[lower] or 0) + count
                    if itemID then knownItemIDs[lower] = itemID end
                end
            end
        end
    end
    bagScan = { time = now, byID = byID, byName = byName }
    bagsDirty = false
    return bagScan
end

bagWatcher = CreateFrame("Frame")
for _, bagEvent in ipairs({ "BAG_UPDATE", "BAG_UPDATE_DELAYED", "ITEM_LOCK_CHANGED" }) do
    pcall(bagWatcher.RegisterEvent, bagWatcher, bagEvent)
end
bagWatcher:SetScript("OnEvent", function() bagsDirty = true end)

-- How many of the named item are in your bags.
GetItemCount = function(itemName)
    if not itemName then return 0 end
    return ScanBags().byName[string.lower(itemName)] or 0
end

-- A bar's item ID: saved on the bar once known (from a link, a recipe, your
-- bags or the item cache), so counts don't depend on the name.
function ItemIDFor(item)
    if item.itemID then return item.itemID end
    local id = ResolveItemID(item.name)
    if id then item.itemID = id end
    return id
end

-- How many of a fill-up item (the crate itself) are in your bags.
function CountContainer(container)
    local scan = ScanBags()
    if container.id then return scan.byID[container.id] or 0 end
    return scan.byName[string.lower(container.name)] or 0
end

-- How many of a bar's item are in your bags: by item ID when known.
function CountItem(item)
    -- A recipe bar counts crafts your materials cover.
    if item.recBar then return (RecipeBarCounts(item)) end
    local id = ItemIDFor(item)
    local scan = ScanBags()
    if id then return scan.byID[id] or 0 end
    return scan.byName[string.lower(item.name)] or 0
end

-- Bank and alt counts ---------------------------------------------------------
--
-- Tooltips show where else you have a bar's item. Your bank count comes
-- straight from the game. Other characters can't be seen from here, so
-- each character saves a snapshot of its own counts (bags, plus bank counts
-- of items BarTab knows about) as you play; an alt shows up once you've
-- logged into it. Bags alone still drive the bars.

-- "Name-Realm", which keys each character's bars. Once BarTab has bound this
-- session's list it keeps that key (the game can be slow to report the realm
-- right at login; see BindCharacterList).
function CharacterKey()
    if boundCharacterKey then return boundCharacterKey end
    return (UnitName("player") or "?") .. "-" .. (PlayerRealm() or "?")
end

-- The realm's name. Some clients report it empty (all session, not just at
-- login), so the last name the game did report is remembered, and failing
-- that, the realm of this character's existing saved list.
function PlayerRealm()
    local realm = GetRealmName and GetRealmName()
    if realm and realm ~= "" then
        if settings then settings.realmName = realm end
        return realm
    end
    if settings and settings.realmName and settings.realmName ~= "" then return settings.realmName end
    local name = UnitName and UnitName("player")
    local db = _G.BarTabDB
    if name and db and db.characters then
        local found
        for key in pairs(db.characters) do
            local keyName, keyRealm = key:match("^(.-)%-(.+)$")
            if keyName == name and keyRealm and keyRealm ~= "?" then
                if found and found ~= keyRealm then return nil end -- more than one: can't tell
                found = keyRealm
            end
        end
        if found then
            if settings then settings.realmName = found end
            return found
        end
    end
    return nil
end

-- Whether BarTab knows both the character's name and realm.
function CharacterKnown()
    local name = UnitName and UnitName("player")
    return name and name ~= "" and name ~= (_G.UNKNOWNOBJECT or "Unknown")
        and PlayerRealm() ~= nil and true or false
end

-- Where a character's full name might come from. WoW Forever characters have a
-- surname (the player frame shows "[Player] [Surname]") but UnitName only gives
-- the first name, so try the name the player frame shows, then other lookups.
function CharacterNameSources()
    local sources = {}
    local function add(label, getter)
        local ok, value = pcall(getter)
        if ok and type(value) == "string" and value ~= "" then
            value = value:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
            sources[#sources + 1] = { label = label, value = value }
        end
    end
    add("player frame (modern)", function()
        return PlayerFrame.PlayerFrameContent.PlayerFrameContentMain.Name:GetText()
    end)
    add("player frame (name)", function() return PlayerFrame.name:GetText() end)
    add("PlayerName", function() return PlayerName:GetText() end)
    add("GetUnitName", function() return GetUnitName("player", false) end)
    add("UnitFullName", function() return (UnitFullName("player")) end)
    add("UnitName", function() return (UnitName("player")) end)
    return sources
end

-- "[Alt] [Surname]" if a source has it, else just "[Alt]".
local function FullCharacterName()
    local first = UnitName("player")
    if not first then return nil end
    local pattern = "^" .. first:gsub("(%W)", "%%%1") .. " %S"
    for _, source in ipairs(CharacterNameSources()) do
        if source.value:find(pattern) then
            return source.value
        end
    end
    return first
end

-- C_Item.GetItemCount(item, includeBank, includeUses, includeReagentBank, includeAccountBank)
function CountWhere(itemID, bank, account)
    if not (C_Item and C_Item.GetItemCount) then return 0 end
    local ok, count = pcall(C_Item.GetItemCount, itemID, bank, false, bank, account)
    return (ok and count) or 0
end

local function ScanBagsForSnapshot()
    local counts, names = {}, {}
    local lastBag = NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS
    for bag = 0, lastBag do
        for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
            local link = C_Container.GetContainerItemLink(bag, slot)
            local itemID = link and tonumber(link:match("item:(%d+)"))
            if itemID then
                local info = C_Container.GetContainerItemInfo(bag, slot)
                counts[itemID] = (counts[itemID] or 0) + ((info and info.stackCount) or 1)
                local name = link:match("%[(.-)%]")
                if name then names[string.lower(name)] = itemID end
            end
        end
    end
    return counts, names
end

function RecordInventory()
    if not settings then return end
    settings.inventory = settings.inventory or {}
    local store = settings.inventory
    local counts, names = ScanBagsForSnapshot()

    -- An empty scan usually means the bags aren't readable yet (loading) or
    -- any more (logging out); never let it wipe a good snapshot.
    local key = CharacterKey()
    local old = store[key]
    if not next(counts) and old and old.bags and next(old.bags) then
        return
    end

    -- Bank counts for every item any character's snapshot or BarTab knows.
    local ids = {}
    for _, snapshot in pairs(store) do
        for id in pairs(snapshot.bags or {}) do ids[id] = true end
        for id in pairs(snapshot.bank or {}) do ids[id] = true end
    end
    for id in pairs(counts) do ids[id] = true end
    for _, id in pairs(knownItemIDs) do ids[id] = true end
    local bank = {}
    for id in pairs(ids) do
        local inBank = CountWhere(id, true, false) - (counts[id] or 0)
        if inBank > 0 then bank[id] = inBank end
    end

    -- Keep names this character has seen before, adding new ones.
    if old and old.names then
        for name, id in pairs(old.names) do
            if not names[name] then names[name] = id end
        end
    end
    local _, class = UnitClass("player")
    local faction = UnitFactionGroup and UnitFactionGroup("player")
    store[key] = { bags = counts, bank = bank, names = names, class = class, faction = faction,
        fullName = FullCharacterName(), updated = time and time() }
end

function ResolveItemID(name)
    if not name then return nil end
    local lower = string.lower(name)
    if knownItemIDs[lower] then return knownItemIDs[lower] end
    for _, snapshot in pairs(settings.inventory or {}) do
        if snapshot.names and snapshot.names[lower] then return snapshot.names[lower] end
    end
    if C_Item and C_Item.GetItemInfoInstant then
        local ok, itemID = pcall(C_Item.GetItemInfoInstant, name)
        if ok and itemID then return itemID end
    end
end

-- Adds "Bags 12 · Bank 30" and "Alts: ..." lines to a tooltip.
function AddStorageLines(name)
    if settings.storageCounts == false or not name then return end
    local itemID = ResolveItemID(name)
    if not itemID then return end

    local bags = CountWhere(itemID, false, false)
    local withBank = CountWhere(itemID, true, false)
    local parts = { "Bags " .. bags }
    if withBank - bags > 0 then parts[#parts + 1] = "Bank " .. (withBank - bags) end

    local me, myRealm = CharacterKey(), PlayerRealm()
    local alts = {}
    for key, snapshot in pairs(settings.inventory or {}) do
        if key ~= me then
            local count = ((snapshot.bags or {})[itemID] or 0) + ((snapshot.bank or {})[itemID] or 0)
            if count > 0 then
                local charName, realm = key:match("^(.-)%-(.*)$")
                charName = snapshot.fullName or charName
                local label = (realm == myRealm) and charName or (charName .. "-" .. (realm or "?"))
                local color = RAID_CLASS_COLORS and snapshot.class and RAID_CLASS_COLORS[snapshot.class]
                if color and color.colorStr then
                    label = "|c" .. color.colorStr .. label .. "|r"
                end
                alts[#alts + 1] = { text = label .. " " .. count, count = count }
            end
        end
    end

    if #parts > 1 or #alts > 0 then
        GameTooltip:AddLine(table.concat(parts, "  ·  "), 0.8, 0.8, 0.8)
    end
    if #alts > 0 then
        table.sort(alts, function(a, b) return a.count > b.count end)
        local texts = {}
        for _, alt in ipairs(alts) do texts[#texts + 1] = alt.text end
        GameTooltip:AddLine("Alts: " .. table.concat(texts, ", "), 0.8, 0.8, 0.8, true)
    end
end

-- Keep this character's snapshot current (at most every 2 seconds).
do
    local recorder = CreateFrame("Frame")
    local pending = false
    local function Queue(delay)
        if pending then return end
        pending = true
        C_Timer.After(delay, function()
            pending = false
            RecordInventory()
        end)
    end
    -- (Not at logout: by then the game has already emptied the bag data.)
    recorder:RegisterEvent("PLAYER_ENTERING_WORLD")
    for _, event in ipairs({ "BAG_UPDATE_DELAYED", "BANKFRAME_CLOSED", "PLAYERBANKSLOTS_CHANGED" }) do
        pcall(recorder.RegisterEvent, recorder, event)
    end
    recorder:SetScript("OnEvent", function(_, event)
        Queue(event == "PLAYER_ENTERING_WORLD" and 3 or 2)
    end)
end

-- BarTab lines on item tooltips ----------------------------------------------
-- Hovering an item you track, anywhere (bags, bank, auction house, loot,
-- vendors, chat links, profession reagents), adds a line per bar that counts
-- it: "BarTab: 4/5 for Hillman's Cloak". settings.itemTooltips (on by default).

-- withName: name the item on each line ("BarTab: Malachite 0/2 for ..."),
-- for tooltips that cover several items (a gathering node).
-- suffix (optional): function(item, short) returning more to add to a
-- line, in gray (a node's drop chance).
function AddItemTooltipLines(tooltip, itemName, itemID, withName, suffix)
    if settings.itemTooltips == false or not (itemName or itemID) then return end
    local wanted = itemName and string.lower(itemName)
    local list = {}
    for _, item in pairs(trackedItems) do
        local id = ItemIDFor(item)
        if (itemID and id and id == itemID)
            or ((not itemID or not id) and wanted and string.lower(item.name) == wanted) then
            list[#list + 1] = item
        end
    end
    -- "Alt-Shift-click" hints, except where that click does something else.
    local hint
    if not IsAuctionHouseTooltip(tooltip) then
        hint = CrateHint(tooltip, itemID) or RecipeItemHint(itemName or (itemID and GetItemNameByID(itemID)))
    end
    if #list == 0 and not hint then return end
    table.sort(list, function(a, b) return (a.order or 0) < (b.order or 0) end)

    for _, item in ipairs(list) do
        local count = GetBarCount(item)
        local target
        if item.container then
            target = " for " .. item.container.name
        elseif item.label then
            -- With the item named already, "Coarse Stone for Sheela" is
            -- just "Sheela".
            local label = item.label
            local prefix = item.name .. " for "
            if withName and label:sub(1, #prefix) == prefix then label = label:sub(#prefix + 1) end
            target = " for " .. label
        else
            target = ""
        end
        local text = ("BarTab: %s%d/%d%s"):format(withName and (item.name .. " ") or "",
            math.min(count, item.goal), item.goal, target)
        -- The extra (a node's drop chance) goes on a line of its own
        -- beneath, so the tooltip stays narrow.
        local extra
        if suffix and not item.inactive then
            local okMore, more = pcall(suffix, item, item.goal - count)
            if okMore and more then extra = "    " .. ((more:gsub("^%((.*)%)$", "%1"))) end
        end
        if item.inactive then
            tooltip:AddLine(text .. " (inactive)", 0.6, 0.6, 0.6)
        elseif count >= item.goal then
            tooltip:AddLine(text, 0.4, 1, 0.4)
        else
            tooltip:AddLine(text, 0.4, 0.8, 1)
        end
        if extra then tooltip:AddLine(extra, 0.6, 0.6, 0.6) end
    end
    if hint then tooltip:AddLine(hint, 0.4, 0.8, 1) end
    tooltip:Show() -- resize to fit the new lines
end

-- Whether the tooltip belongs to something in the auction house window, where
-- Alt-Shift-click opens the item's listings instead of reaching BarTab.
function IsAuctionHouseTooltip(tooltip)
    local ah = _G.AuctionHouseFrame or _G.AuctionFrame
    if not (ah and ah.IsShown and ah:IsShown() and tooltip.GetOwner) then return false end
    local frame = tooltip:GetOwner()
    for _ = 1, 20 do
        if not frame then return false end
        if frame == ah then return true end
        frame = frame.GetParent and frame:GetParent()
    end
    return false
end

-- Whether the tooltip shows a fill-up item (a Waylaid Crate): known from an
-- earlier look, or read off the tooltip's own lines.
function IsFillUpTooltip(tooltip, itemID)
    if itemID and fillOptionsCache[itemID] ~= nil then return fillOptionsCache[itemID] and true or false end
    local name = tooltip.GetName and tooltip:GetName()
    if not name then return false end
    local lines = {}
    for i = 1, (tooltip.NumLines and tooltip:NumLines()) or 0 do
        local text = _G[name .. "TextLeft" .. i]
        text = text and text:GetText()
        if text and text ~= "" then lines[#lines + 1] = text end
    end
    local fillText = FindFillText(lines)
    return fillText ~= nil and #ParseFillOptions(fillText) > 0
end

-- On a crate's tooltip: how to track it, or that it's tracked. Crates are
-- tracked (and filled) from your bags, so one that's only in your bank says
-- to move it first; one you don't have (a chat link) says nothing.
function CrateHint(tooltip, itemID)
    if not itemID then return nil end
    local inBags = CountWhere(itemID, false, false)
    local inBank = CountWhere(itemID, true, false) - inBags
    if inBags == 0 and inBank <= 0 then return nil end
    if not IsFillUpTooltip(tooltip, itemID) then return nil end
    if inBags == 0 then return "BarTab: move this crate to your bags, then Alt-Shift-click it if it doesn't track automatically" end
    if IsContainerTracked(itemID) then return "BarTab: tracking this crate" end
    return "BarTab: Alt-Shift-click to track this crate"
end

-- Only the main tooltip and chat-link tooltips (not comparison tooltips).
function IsItemTooltipWanted(tooltip)
    return tooltip == GameTooltip or tooltip == ItemRefTooltip
end

if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall
    and Enum and Enum.TooltipDataType and Enum.TooltipDataType.Item then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
        if not IsItemTooltipWanted(tooltip) or type(data) ~= "table" then return end
        local started = PerfStart()
        pcall(function()
            local name = data.id and GetItemNameByID(data.id)
            if not name and tooltip.GetItem then name = tooltip:GetItem() end
            AddItemTooltipLines(tooltip, name, tonumber(data.id))
        end)
        PerfStop("item tooltip lines", started)
    end)
end

-- BarTab lines on gathering nodes -----------------------------------------------
-- Hovering an ore vein or herb in the world: what your bars need of what it
-- drops ("BarTab: 4/20 for Copper Bar"), or that none of them need it. The
-- node's name is all the game gives, so veins come from a list of what each
-- drops; an herb's node has the herb's name. Follows settings.itemTooltips.
-- Chance per gather (percent) and average stack, from Wowhead's WoW Forever
-- gathering counts (via timesaver.gg's mining guide), in order of chance.
NODE_RATES = {
    ["Copper Vein"] = { { "Copper Ore", 99 }, { "Rough Stone", 44, 1.5 }, { "Shadowgem", 1.0 },
        { "Tigerseye", 1.0 }, { "Malachite", 1.0 }, { "Pyrite", 0.4 } },
    ["Tin Vein"] = { { "Tin Ore", 100 }, { "Coarse Stone", 40, 1.5 }, { "Moss Agate", 1.2 }, { "Shadowgem", 1.2 },
        { "Lesser Moonstone", 0.9 }, { "Jade", 0.3 } },
    ["Silver Vein"] = { { "Silver Ore", 100 }, { "Moss Agate", 1.5 }, { "Shadowgem", 1.0 }, { "Lesser Moonstone", 0.9 } },
    ["Iron Deposit"] = { { "Iron Ore", 100 }, { "Heavy Stone", 40, 2 }, { "Jade", 1.2 }, { "Lesser Moonstone", 0.9 },
        { "Citrine", 0.7 }, { "Aquamarine", 0.2 } },
    ["Gold Vein"] = { { "Gold Ore", 100 }, { "Jade", 1.1 }, { "Citrine", 1.0 }, { "Lesser Moonstone", 0.9 } },
    ["Mithril Deposit"] = { { "Mithril Ore", 100 }, { "Solid Stone", 40, 2.5 }, { "Citrine", 1.0 },
        { "Black Vitriol", 1.0 }, { "Aquamarine", 0.8 }, { "Star Ruby", 0.8 } },
    ["Truesilver Deposit"] = { { "Truesilver Ore", 100 }, { "Aquamarine", 1.5 }, { "Citrine", 0.9 }, { "Star Ruby", 0.9 } },
    ["Dark Iron Deposit"] = { { "Dark Iron Ore", 100 }, { "Black Vitriol", 0.9 }, { "Blood of the Mountain", 0.5 },
        { "Black Diamond", 0.3 } },
    ["Small Thorium Vein"] = { { "Thorium Ore", 100 }, { "Dense Stone", 40, 2 }, { "Black Vitriol", 1.0 },
        { "Star Ruby", 0.8 }, { "Huge Emerald", 0.8 }, { "Blue Sapphire", 0.7 }, { "Large Opal", 0.7 },
        { "Azerothian Diamond", 0.7 } },
    ["Rich Thorium Vein"] = { { "Thorium Ore", 100 }, { "Dense Stone", 40, 2 }, { "Arcane Crystal", 2.9 },
        { "Huge Emerald", 0.8 }, { "Large Opal", 0.8 }, { "Azerothian Diamond", 0.8 }, { "Star Ruby", 0.7 },
        { "Blue Sapphire", 0.7 } },
    ["Incendicite Mineral Vein"] = { { "Incendicite Ore", 100 } },
    ["Lesser Bloodstone Deposit"] = { { "Lesser Bloodstone Ore", 100 } },
    ["Indurium Mineral Vein"] = { { "Indurium Ore", 100 } },
}
-- What each vein drops, from the table above.
NODE_DROPS = {}
for node, rates in pairs(NODE_RATES) do
    NODE_DROPS[node] = {}
    for _, rate in ipairs(rates) do NODE_DROPS[node][#NODE_DROPS[node] + 1] = rate[1] end
end
HERB_NODES = {
    "Peacebloom", "Silverleaf", "Earthroot", "Mageroyal", "Briarthorn", "Stranglekelp", "Bruiseweed",
    "Wild Steelbloom", "Grave Moss", "Kingsblood", "Liferoot", "Fadeleaf", "Goldthorn", "Khadgar's Whisker",
    "Wintersbite", "Firebloom", "Purple Lotus", "Arthas' Tears", "Sungrass", "Blindweed", "Ghost Mushroom",
    "Gromsblood", "Golden Sansam", "Dreamfoil", "Mountain Silversage", "Plaguebloom", "Icecap", "Black Lotus",
}
-- Herbs that also give another (Swiftthistle from Mageroyal and Briarthorn).
HERB_EXTRA = { ["Mageroyal"] = { "Swiftthistle" }, ["Briarthorn"] = { "Swiftthistle" } }

-- A name off a tooltip, plain: no icons, colors or arrows. (The minimap's
-- node dots show their names in this tooltip too, but as text the game
-- keeps secret from addons, so only nodes in the world get BarTab lines.)
function PlainNodeName(text)
    text = text:gsub("|T.-|t", ""):gsub("|A.-|a", ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    text = text:gsub("^[^%a]+", ""):gsub("[^%a']+$", "")
    return text
end

-- What a node drops, by the name on its tooltip (nil: not a known node).
function NodeDrops(name)
    if type(name) ~= "string" or name == "" then return nil end
    local base = PlainNodeName(name):gsub("^Ooze Covered ", "")
    if NODE_DROPS[base] then return NODE_DROPS[base] end
    for _, herb in ipairs(HERB_NODES) do
        if herb == base then
            local list = { herb }
            for _, extra in ipairs(HERB_EXTRA[herb] or {}) do list[#list + 1] = extra end
            return list
        end
    end
    return nil
end

-- Vein, herb, pool and creature tooltip lines (settings.nodeTooltips, on the
-- Features tab). Unset: as the item tooltip setting is.
function NodeTooltipsOn()
    if settings.nodeTooltips ~= nil then return settings.nodeTooltips end
    return settings.itemTooltips ~= false
end

function AddNodeTooltipLines(tooltip, how)
    if not tooltip then return end
    if tooltip.bartabNodeDone then return end
    -- Not a unit or an item: a world object.
    -- (A pool still notes itself for fishing counts with the lines off.)
    if tooltip.GetUnit and tooltip:GetUnit() then return end
    if tooltip.GetItem and tooltip:GetItem() then return end
    local first = tooltip.GetName and tooltip:GetName() and _G[tooltip:GetName() .. "TextLeft1"]
    local title = first and first.GetText and first:GetText()
    if issecretvalue and issecretvalue(title) then return end
    if type(title) ~= "string" then return end
    local pool = IsFishPool(title)
    if pool then
        tooltip.bartabNodeDone = true
        AddPoolTooltipLines(tooltip, pool)
        return
    end
    -- The minimap's tooltip lists every node under the cursor, a line each.
    local drops, seen, nodeName = nil, {}, nil
    for line in title:gmatch("[^\n]+") do
        if NodeDrops(line) and not nodeName then nodeName = PlainNodeName(line):gsub("^Ooze Covered ", "") end
        for _, drop in ipairs(NodeDrops(line) or {}) do
            if not seen[drop] then
                seen[drop] = true
                drops = drops or {}
                drops[#drops + 1] = drop
            end
        end
    end
    if not drops then return end
    tooltip.bartabNodeDone = true
    NoteNodeSeen(nodeName)
    if not NodeTooltipsOn() then return end
    local before = tooltip.NumLines and tooltip:NumLines() or 0
    for _, drop in ipairs(drops) do
        AddItemTooltipLines(tooltip, drop, nil, true, function(item, short)
            return DropChanceText(nodeName, drop, short)
        end)
    end
    local after = tooltip.NumLines and tooltip:NumLines() or 0
    if after == before then
        tooltip:AddLine("BarTab: none of your bars need this", 0.6, 0.6, 0.6)
        tooltip:Show()
    end
end

-- Counting drops: the account-wide total (settings.nodeStats / mobStats /
-- fishStats, which tooltips use) and, from 1.60.1.23 on, each character's
-- share (settings.dropsByChar[character].nodeStats ...), for the drop counts
-- window's character choice. count: "gathers", "loots", "skins" or "catches";
-- list: "items" or "skinItems".
DROP_KINDS = {
    nodeStats = function() return { gathers = 0, items = {} } end,
    mobStats = function() return { loots = 0, skins = 0, items = {}, skinItems = {} } end,
    fishStats = function() return { catches = 0, items = {} } end,
}
function CharacterDrops(character)
    settings.dropsByChar = settings.dropsByChar or {}
    character = character or CharacterKey()
    settings.dropsByChar[character] = settings.dropsByChar[character] or {}
    return settings.dropsByChar[character]
end

function AddDropCount(kind, key, count, list, items)
    local total
    for index, root in ipairs({ settings, CharacterDrops() }) do
        root[kind] = root[kind] or {}
        local stats = root[kind][key] or DROP_KINDS[kind]()
        root[kind][key] = stats
        stats[count] = (stats[count] or 0) + 1
        stats[list] = stats[list] or {}
        for item, quantity in pairs(items) do
            local got = stats[list][item] or { hits = 0, qty = 0 }
            got.hits, got.qty = got.hits + 1, got.qty + quantity
            stats[list][item] = got
        end
        if index == 1 then total = stats end
    end
    return total
end

-- Forgetting counts. character nil: everywhere (the total and every
-- character's share). A character: just their share, taken off the total.
-- item nil: the whole source.
local function TakeOff(total, part)
    if not (total and part) then return end
    for field, value in pairs(part) do
        if type(value) == "number" and type(total[field]) == "number" then
            total[field] = math.max(0, total[field] - value)
        end
    end
    for _, list in ipairs({ "items", "skinItems" }) do
        for item, got in pairs(part[list] or {}) do
            local mine = total[list] and total[list][item]
            if mine then
                mine.hits, mine.qty = mine.hits - got.hits, mine.qty - got.qty
                if mine.hits <= 0 or mine.qty <= 0 then total[list][item] = nil end
            end
        end
    end
end

function ForgetDrops(kind, key, list, item, character)
    local totals = settings[kind] or {}
    if not character then
        local roots = { settings }
        for _, root in pairs(settings.dropsByChar or {}) do roots[#roots + 1] = root end
        for _, root in ipairs(roots) do
            local stats = root[kind] and root[kind][key]
            if stats then
                if item then
                    if stats[list] then stats[list][item] = nil end
                else
                    root[kind][key] = nil
                end
            end
        end
        return
    end
    local mine = CharacterDrops(character)[kind]
    local stats = mine and mine[key]
    if not stats then return end
    if item then
        local got = stats[list] and stats[list][item]
        if got then
            TakeOff(totals[key], { [list] = { [item] = got } })
            stats[list][item] = nil
        end
    else
        TakeOff(totals[key], stats)
        if totals[key] and next(totals[key].items or {}) == nil and next(totals[key].skinItems or {}) == nil
            and (totals[key].gathers or totals[key].loots or totals[key].catches or 0) <= 0 then
            totals[key] = nil
        end
        mine[key] = nil
    end
end

function ForgetAllDrops(character)
    if not character then
        settings.nodeStats, settings.mobStats, settings.fishStats, settings.dropsByChar = nil, nil, nil, nil
        return
    end
    for kind in pairs(DROP_KINDS) do
        for key in pairs(CharacterDrops(character)[kind] or {}) do ForgetDrops(kind, key, nil, nil, character) end
    end
end

-- Drop chances: your own, once you've gathered enough of that kind of node
-- (settings.nodeStats[node] = { gathers, items = { [name] = { hits, qty } } },
-- across your characters), else the published rate. "(about 1%, about 200
-- more veins)" / "(2.7% of your 112 veins, about 75 more)"; nothing for what a node
-- (nearly) always gives.
NODE_STATS_ENOUGH = 20
NODE_HITS_ENOUGH = 5
function DropChanceText(node, drop, short)
    if not node then return nil end
    local published
    for _, rate in ipairs(NODE_RATES[node] or {}) do
        if rate[1] == drop then published = rate end
    end
    local stats = settings.nodeStats and settings.nodeStats[node]
    local word = NODE_RATES[node] and "veins" or "herbs"
    local chance, perNode, own
    local got = stats and stats.items[drop] or { hits = 0, qty = 0 }
    -- Your own rate once it means something: enough nodes, and (for what
    -- the published table has) at least NODE_HITS_ENOUGH of the drop.
    if stats and stats.gathers >= NODE_STATS_ENOUGH and (got.hits >= NODE_HITS_ENOUGH or not published) then
        chance, perNode, own = got.hits / stats.gathers * 100, got.qty / stats.gathers, true
    elseif published then
        chance, perNode = published[2], published[2] / 100 * (published[3] or 1)
    elseif stats and stats.gathers > 0 then
        return ("(%d in your %d %s so far)"):format(got.qty, stats.gathers, word)
    else
        return nil
    end
    if chance >= 95 then return nil end
    local function Percent(value)
        if value >= 10 then return ("%d%%"):format(math.floor(value + 0.5)) end
        return (("%.1f%%"):format(value):gsub("%.0%%", "%%"))
    end
    local text = own and (Percent(chance) .. " of your " .. stats.gathers .. " " .. word) or ("about " .. Percent(chance))
    if short and short > 0 then
        if perNode > 0 then
            text = text .. (", about %d more%s"):format(math.ceil(short / perNode), own and "" or (" " .. word))
        else
            text = text .. ", none yet"
        end
    end
    -- The published rate, with what you've found so far.
    if not own and stats and stats.gathers > 0 then
        text = text .. ("; %d in your %d"):format(got.qty, stats.gathers)
    end
    return "(" .. text .. ")"
end

-- Which node you're gathering: the one you last hovered, or your gathering
-- cast's target; what it gave is counted when its loot window opens.
lastNode, lastNodeTime = nil, 0
function NoteNodeSeen(name)
    if not name then return end
    lastNode, lastNodeTime = name, GetTime and GetTime() or 0
end

function RecordNodeLoot()
    if not lastNode or not GetNumLootItems or settings.dropCounting == false then return end
    if IsFishingLoot and IsFishingLoot() then return end
    local now = GetTime and GetTime() or 0
    if now - lastNodeTime > 30 then return end
    -- Only a node's loot, not a mob's. (Each hover or gathering cast counts
    -- once: lastNode is cleared below, so a vein mined twice counts twice.)
    local guid = GetLootSourceInfo and GetLootSourceInfo(1)
    if issecretvalue and issecretvalue(guid) then guid = nil end
    if type(guid) == "string" and not guid:find("^GameObject") then return end
    local items = {}
    for slot = 1, GetNumLootItems() do
        local _, name, quantity = GetLootSlotInfo(slot)
        if issecretvalue and (issecretvalue(name) or issecretvalue(quantity)) then return end
        if type(name) == "string" and name ~= "" then
            items[name] = (items[name] or 0) + (tonumber(quantity) or 1)
        end
    end
    if not next(items) then return end
    -- The loot must include something this node gives (its ore, or the herb
    -- itself), or it came from another node: a vein mined right after
    -- hovering an herb isn't counted as the herb.
    local fits = false
    for _, drop in ipairs(NodeDrops(lastNode) or {}) do
        if items[drop] then fits = true break end
    end
    if not fits then
        if CraftLog then CraftLog("node loot doesn't fit " .. lastNode .. "; not counted") end
        lastNode = nil
        return
    end
    local stats = AddDropCount("nodeStats", lastNode, "gathers", "items", items)
    if CraftLog then CraftLog("node loot: " .. lastNode .. " #" .. stats.gathers) end
    -- One gather per hover or cast (a vein mined again counts again).
    lastNode = nil
end

-- Creatures ----------------------------------------------------------------------
-- What creatures drop, from your own loot (there's no published table):
-- settings.mobStats[name] = { loots, kills, skins, items = { [item] = { hits,
-- qty } }, skinItems = { ... } }, across your characters. Chances are of the
-- corpses you looted (a corpse with nothing on it never opens a loot window,
-- so they run a little high; kills would need the combat log, which this
-- client keeps from addons).
-- Skinning is counted apart from the corpse.
MOB_STATS_ENOUGH = 20
mobNames = {}       -- creature GUID -> name, from mouseover, target and nameplates
mobNameCount = 0
lootedCorpses = {}  -- GUID -> true: each corpse (and each skinning) counted once
skinnedCorpses = {}
lastSkinCast = 0

local function Readable(value)
    if issecretvalue and issecretvalue(value) then return nil end
    return value
end

function NoteCreatureUnit(unit)
    if not (UnitGUID and UnitName) then return end
    local guid, name = Readable(UnitGUID(unit)), Readable(UnitName(unit))
    if type(guid) ~= "string" or type(name) ~= "string" or not guid:find("^Creature") then return end
    if not mobNames[guid] then
        mobNameCount = mobNameCount + 1
        if mobNameCount > 500 then mobNames, mobNameCount = {}, 1 end
    end
    mobNames[guid] = name
end

function CreatureNameFor(guid)
    if mobNames[guid] then return mobNames[guid] end
    for _, unit in ipairs({ "target", "mouseover", "focus" }) do
        if UnitGUID and Readable(UnitGUID(unit)) == guid then return Readable(UnitName(unit)) end
    end
    return nil
end

function RecordCreatureLoot()
    if settings.dropCounting == false then return end
    if not (GetNumLootItems and GetLootSourceInfo) then return end
    local skinning = GetTime and (GetTime() - lastSkinCast) < 6
    local byCorpse = {}
    for slot = 1, GetNumLootItems() do
        local guid = Readable(GetLootSourceInfo(slot))
        local isItem = not GetLootSlotType or GetLootSlotType(slot) == 1
        if type(guid) == "string" and guid:find("^Creature") and isItem then
            local _, name, quantity = GetLootSlotInfo(slot)
            name, quantity = Readable(name), Readable(quantity)
            if type(name) == "string" and name ~= "" then
                byCorpse[guid] = byCorpse[guid] or {}
                byCorpse[guid][name] = (byCorpse[guid][name] or 0) + (tonumber(quantity) or 1)
            end
        elseif type(guid) == "string" and guid:find("^Creature") then
            byCorpse[guid] = byCorpse[guid] or {} -- money only: still a loot
        end
    end
    for guid, items in pairs(byCorpse) do
        local seen = skinning and skinnedCorpses or lootedCorpses
        local name = CreatureNameFor(guid)
        if name and not seen[guid] then
            seen[guid] = true
            if skinning then
                AddDropCount("mobStats", name, "skins", "skinItems", items)
            else
                AddDropCount("mobStats", name, "loots", "items", items)
            end
        end
    end
end

-- "(4 from 9 kills)", "(41% of your 23 kills, about 3 more)",
-- "(skinned: 80% of your 15, about 2 more)".
function CreatureChanceText(stats, item, short, skinned)
    local got = (skinned and stats.skinItems or stats.items)[item]
    if not got then return nil end
    local count, word
    if skinned then
        count, word = stats.skins or 0, nil
    elseif stats.kills and stats.kills >= stats.loots then
        count, word = stats.kills, "kills"
    else
        count, word = stats.loots, "looted"
    end
    if count <= 0 then return nil end
    local prefix = skinned and "skinned: " or ""
    local of = word and (" " .. word) or ""
    if count < MOB_STATS_ENOUGH then
        return ("(%d from %d %s)"):format(got.qty, count, skinned and "skinned" or word)
    end
    local chance = got.hits / count * 100
    if chance >= 95 then return nil end
    local text = ("%s%s of your %d%s"):format(prefix,
        chance >= 10 and ("%d%%"):format(math.floor(chance + 0.5)) or (("%.1f%%"):format(chance):gsub("%.0%%", "%%")),
        count, of)
    local perCorpse = got.qty / count
    if short and short > 0 and perCorpse > 0 then
        text = text .. (", about %d more"):format(math.ceil(short / perCorpse))
    end
    return "(" .. text .. ")"
end

function AddCreatureTooltipLines(tooltip)
    if not NodeTooltipsOn() or not tooltip or tooltip.bartabMobDone then return end
    if not (tooltip.GetUnit and settings.mobStats) then return end
    local _, unit = tooltip:GetUnit()
    unit = Readable(unit)
    if not unit or (UnitIsPlayer and UnitIsPlayer(unit)) then return end
    local name = Readable(UnitName(unit))
    local stats = type(name) == "string" and settings.mobStats[name]
    if not stats then return end
    tooltip.bartabMobDone = true
    NoteCreatureUnit(unit)
    for item in pairs(stats.items) do
        AddItemTooltipLines(tooltip, item, nil, true, function(_, short) return CreatureChanceText(stats, item, short) end)
    end
    for item in pairs(stats.skinItems or {}) do
        if not stats.items[item] then
            AddItemTooltipLines(tooltip, item, nil, true, function(_, short) return CreatureChanceText(stats, item, short, true) end)
        end
    end
end

-- Where to get an item: the veins, herbs and creatures it comes from, best
-- first, from the published vein rates and your own counts.
-- { { name, text, score } }; text is the chance ("about 1%; 0 in your 4"),
-- nil for what a node always gives.
function DropSources(item)
    local list, seen = {}, {}
    local function Add(name, text, score)
        if seen[name] then return end
        seen[name] = true
        list[#list + 1] = { name = name, text = text, score = score or 0 }
    end
    local function NodeScore(node)
        local stats = settings.nodeStats and settings.nodeStats[node]
        local got = stats and stats.items[item]
        if stats and stats.gathers >= NODE_STATS_ENOUGH and got and got.hits >= NODE_HITS_ENOUGH then
            return got.qty / stats.gathers
        end
        for _, rate in ipairs(NODE_RATES[node] or {}) do
            if rate[1] == item then return rate[2] / 100 * (rate[3] or 1) end
        end
        if stats and got then return got.qty / math.max(1, stats.gathers) end
        return 1 -- an herb from its own node
    end
    for node, drops in pairs(NODE_DROPS) do
        for _, drop in ipairs(drops) do
            if drop == item then Add(node, DropChanceText(node, item), NodeScore(node)) end
        end
    end
    for _, herb in ipairs(HERB_NODES) do
        for _, drop in ipairs(NodeDrops(herb) or {}) do
            if drop == item then
                Add(herb .. (herb == item and " (herb)" or ""), DropChanceText(herb, item), NodeScore(herb))
            end
        end
    end
    for node, stats in pairs(settings.nodeStats or {}) do
        if stats.items[item] and not seen[node .. " (herb)"] then Add(node, DropChanceText(node, item), NodeScore(node)) end
    end
    for name, stats in pairs(settings.mobStats or {}) do
        for _, skinned in ipairs({ false, true }) do
            local got = (skinned and stats.skinItems or stats.items or {})[item]
            if got then
                local count = skinned and (stats.skins or 0) or stats.loots
                Add(name .. (skinned and "\0skin" or ""),
                    (CreatureChanceText(stats, item, nil, skinned) or ""):gsub("^%(", ""):gsub("%)$", ""),
                    got.qty / math.max(1, count))
            end
        end
    end
    for key, stats in pairs(settings.fishStats or {}) do
        local got = stats.items[item]
        local kind, name = key:match("^(%a+):(.*)$")
        -- A subzone once it has enough catches to say something; until then
        -- its zone covers it.
        if got and (kind ~= "sub" or stats.catches >= MOB_STATS_ENOUGH) then
            local water = kind ~= "pool" and FISH_WATER[item] or nil
            local text = (FishChanceText(stats, item) or ""):gsub("^%(", ""):gsub("%)$", "")
            if water then text = water .. (text ~= "" and ("; " .. text) or "") end
            Add(kind == "zone" and ("Fishing in " .. name) or kind == "sub" and ("Fishing at " .. name) or name,
                text,
                got.qty / math.max(1, stats.catches))
        end
    end
    table.sort(list, function(a, b)
        if a.score ~= b.score then return a.score > b.score end
        return a.name < b.name
    end)
    -- (A creature's skinning is kept apart above; its text says "skinned".)
    for _, source in ipairs(list) do source.name = source.name:gsub("%z.*$", "") end
    return list
end

-- Bar tooltips: "Drops from:" and the best few sources.
function AddSourceLines(item, most)
    if settings.dropSources == false then return end
    local list = DropSources(item)
    if #list == 0 then return end
    most = most or 3
    GameTooltip:AddLine("Drops from:", 1, 0.82, 0)
    for i, source in ipairs(list) do
        if i > most then
            GameTooltip:AddLine(("  and %d more"):format(#list - most), 0.6, 0.6, 0.6)
            break
        end
        local text = source.text and source.text ~= "" and (" (" .. source.text:gsub("^%(", ""):gsub("%)$", "") .. ")") or ""
        GameTooltip:AddLine("  " .. source.name .. text, 0.8, 0.8, 0.8)
    end
end

-- A recipe bar: one line per material still short, its best two sources.
function AddShortSourceLines(rows)
    if settings.dropSources == false then return end
    for _, row in ipairs(rows) do
        if not row.vendor and row.count < row.goal then
            local list = DropSources(row.name)
            if #list > 0 then
                local names = {}
                for i = 1, math.min(2, #list) do
                    local source = list[i]
                    local text = source.text and source.text ~= "" and
                        (" (" .. source.text:gsub("^%(", ""):gsub("%)$", "") .. ")") or ""
                    names[#names + 1] = source.name .. text
                end
                GameTooltip:AddLine(row.name .. " from: " .. table.concat(names, ", "), 0.7, 0.7, 0.7, true)
            end
        end
    end
end

-- Fishing ----------------------------------------------------------------------
-- What you catch, by zone and (when you hovered one just before casting) by
-- kind of pool: settings.fishStats["zone:Durotar"] / ["pool:Oily Blackmouth
-- School"] = { catches, items = { [item] = { hits, qty } } }, across your
-- characters. The game doesn't say whether the bobber landed in the pool, so
-- pool counts are a best guess.
FISH_POOLS = {
    ["Floating Wreckage"] = true, ["Floating Debris"] = true, ["Oily Blackmouth School"] = true,
    ["Firefin Snapper School"] = true, ["Sagefish School"] = true, ["Greater Sagefish School"] = true,
    ["Stonescale Eel Swarm"] = true, ["School of Deviate Fish"] = true, ["Patch of Elemental Water"] = true,
    ["Schooner Wreckage"] = true, ["Waterlogged Wreckage"] = true, ["Bloodsail Wreckage"] = true,
    ["Muddy Churning Waters"] = true, ["Lesser Floating Debris"] = true, ["Lesser Oily Blackmouth School"] = true,
    ["Lesser Firefin Snapper School"] = true, ["Lesser Sagefish School"] = true,
}
lastPool, lastPoolTime, lastFishCast, fishCastPool = nil, 0, 0, nil

-- Which water each fish comes from, per a WoW Forever fishing guide
-- (javiercorisco.com: "lake or river" or "sea"): shown on fishing sources,
-- since the game doesn't say what water the bobber landed in.
FISH_WATER = {}
for _, fish in ipairs({ "Raw Brilliant Smallfish", "Raw Longjaw Mud Snapper", "Raw Loch Frenzy", "Sickly Looking Fish",
    "Raw Bristle Whisker Catfish", "Raw Mithril Head Trout", "Raw Redgill", "Raw Nightfin Snapper",
    "Raw Sunscale Salmon", "Lightning Eel", "Raw Whitescale Salmon", "Raw Plated Armorfish", "Raw Sagefish",
    "Raw Greater Sagefish", "Deviate Fish" }) do
    FISH_WATER[fish] = "freshwater"
end
for _, fish in ipairs({ "Raw Slitherskin Mackerel", "Raw Rainbow Fin Albacore", "Oily Blackmouth", "Darkshore Grouper",
    "Firefin Snapper", "Steelscale Crushfish", "Raw Rockscale Cod", "Raw Spotted Yellowtail", "Stonescale Eel",
    "Raw Glossy Mightfish", "Raw Winter Squid", "Raw Summer Bass", "Big-mouth Clam", "Darkclaw Lobster",
    "Large Raw Mightfish" }) do
    FISH_WATER[fish] = "saltwater"
end

function IsFishPool(name)
    return type(name) == "string" and FISH_POOLS[PlainNodeName(name)] and PlainNodeName(name) or nil
end

function RecordFishingLoot()
    if settings.dropCounting == false then return end
    if not (IsFishingLoot and IsFishingLoot()) or not GetNumLootItems then return end
    local items = {}
    for slot = 1, GetNumLootItems() do
        local isItem = not GetLootSlotType or GetLootSlotType(slot) == 1
        local _, name, quantity = GetLootSlotInfo(slot)
        if issecretvalue and (issecretvalue(name) or issecretvalue(quantity)) then return end
        if isItem and type(name) == "string" and name ~= "" then
            items[name] = (items[name] or 0) + (tonumber(quantity) or 1)
        end
    end
    if not next(items) then return end
    local zone = GetZoneText and GetZoneText()
    if issecretvalue and issecretvalue(zone) then zone = nil end
    local subzone = GetSubZoneText and GetSubZoneText()
    if issecretvalue and issecretvalue(subzone) then subzone = nil end
    local keys = {}
    if type(zone) == "string" and zone ~= "" then
        keys[#keys + 1] = "zone:" .. zone
        if type(subzone) == "string" and subzone ~= "" and subzone ~= zone then
            keys[#keys + 1] = "sub:" .. subzone .. ", " .. zone
        end
    end
    local now = GetTime and GetTime() or 0
    if fishCastPool and now - lastFishCast < 40 then keys[#keys + 1] = "pool:" .. fishCastPool end
    for _, key in ipairs(keys) do AddDropCount("fishStats", key, "catches", "items", items) end
end

-- "(4 from 11 catches)", "(60% of your 25 catches, about 3 more)".
function FishChanceText(stats, item, short)
    local got = stats and stats.items[item]
    if not got or stats.catches <= 0 then return nil end
    if stats.catches < MOB_STATS_ENOUGH then
        return ("(%d from %d %s)"):format(got.qty, stats.catches, stats.catches == 1 and "catch" or "catches")
    end
    local chance = got.hits / stats.catches * 100
    local text = (chance >= 10 and ("%d%%"):format(math.floor(chance + 0.5))
        or (("%.1f%%"):format(chance):gsub("%.0%%", "%%"))) .. " of your " .. stats.catches .. " catches"
    local per = got.qty / stats.catches
    if short and short > 0 and per > 0 then text = text .. (", about %d more"):format(math.ceil(short / per)) end
    return "(" .. text .. ")"
end

-- Hovering a pool: what it has given you that your bars need.
function AddPoolTooltipLines(tooltip, pool)
    lastPool, lastPoolTime = pool, GetTime and GetTime() or 0
    if not NodeTooltipsOn() then return end
    local stats = settings.fishStats and settings.fishStats["pool:" .. pool]
    if not stats then return end
    for item in pairs(stats.items) do
        AddItemTooltipLines(tooltip, item, nil, true, function(_, short) return FishChanceText(stats, item, short) end)
    end
end

-- The drop counts window (/bartab drops) --------------------------------------
-- Everything BarTab has counted, grouped: veins and herbs, creatures, fishing.
-- Each source has a Reset (forget it), each item under it too (forget that
-- item there), and Reset all at the bottom asks first.
DROPS_ROWS, DROPS_WIDTH = 22, 470
DROPS_HEIGHT = 106 + DROPS_ROWS * 19 + 46

local function DropsPercent(hits, count)
    if count <= 0 then return "" end
    local value = hits / count * 100
    return value >= 10 and ("%d%%"):format(math.floor(value + 0.5)) or (("%.1f%%"):format(value):gsub("%.0%%", "%%"))
end

local function SortedNames(list, size)
    local names = {}
    for name in pairs(list or {}) do names[#names + 1] = name end
    table.sort(names, function(a, b)
        local sa, sb = size(list[a]), size(list[b])
        if sa ~= sb then return sa > sb end
        return a < b
    end)
    return names
end

-- The window's lines: { group / header / item, text, reset = function }.
-- category: nil (all), "nodeStats", "mobStats" or "fishStats". filter: text
-- a source or item name must contain. character: nil for all characters.
DROP_CATEGORIES = {
    { key = nil, name = "All" },
    { key = "nodeStats", name = "Veins and herbs" },
    { key = "mobStats", name = "Creatures" },
    { key = "fishStats", name = "Fishing" },
}
-- collapsed: the window's folded headers ({ [key] = true }, or ALL = true
-- with [key] = false for one opened again). Lines carry a level (0 group,
-- 1 source, 2 subzone or item, 3 a subzone's item) and, on a header, the
-- key a click folds.
function DropCountLines(category, filter, character, collapsed)
    local root = character and CharacterDrops(character) or settings
    filter = filter and filter ~= "" and string.lower(filter) or nil
    collapsed = collapsed or {}
    local lines = {}
    local function Matches(text) return not filter or string.lower(text):find(filter, 1, true) ~= nil end
    local function Folded(key)
        if collapsed[key] ~= nil then return collapsed[key] end
        return collapsed.ALL and true or false
    end
    local function Header(level, key, text, reset)
        local folded = Folded(key)
        lines[#lines + 1] = { header = true, level = level, foldKey = key,
            text = (folded and "+ " or "- ") .. text, reset = reset }
        return folded
    end
    local function Items(level, kind, key, stats, list, count, word, sourceMatches)
        local items = stats[list] or {}
        for _, item in ipairs(SortedNames(items, function(got) return got.qty end)) do
            if sourceMatches or Matches(item) then
                local got = items[item]
                lines[#lines + 1] = { level = level, text = ("%s: %d, in %d of %d %s (%s)"):format(item, got.qty, got.hits,
                    count, word, DropsPercent(got.hits, count)),
                    reset = function() ForgetDrops(kind, key, list, item, character) end }
            end
        end
    end
    -- Whether a source has anything to show for the filter.
    local function Any(stats, label)
        if Matches(label) then return true end
        for _, list in ipairs({ "items", "skinItems" }) do
            for item in pairs(stats[list] or {}) do if Matches(item) then return true end end
        end
        return false
    end
    local function Group(title)
        lines[#lines + 1] = { group = true, level = 0, text = title }
    end
    local function Section(kind, title, size, label, body)
        if category and category ~= kind then return end
        local list = root[kind] or {}
        local started = false
        for _, key in ipairs(SortedNames(list, size)) do
            local stats = list[key]
            if Any(stats, label(key)) then
                if not started then Group(title) started = true end
                body(key, stats, Matches(label(key)))
            end
        end
    end
    Section("nodeStats", "Veins and herbs", function(stats) return stats.gathers end, function(key) return key end,
        function(key, stats, all)
            if not Header(1, "node:" .. key, ("%s: %d gathered"):format(key, stats.gathers),
                function() ForgetDrops("nodeStats", key, nil, nil, character) end) then
                Items(2, "nodeStats", key, stats, "items", stats.gathers, "gathers", all)
            end
        end)
    Section("mobStats", "Creatures", function(stats) return stats.loots + (stats.skins or 0) end, function(key) return key end,
        function(key, stats, all)
            if not Header(1, "mob:" .. key, ("%s: %d looted%s"):format(key, stats.loots,
                (stats.skins or 0) > 0 and (", " .. stats.skins .. " skinned") or ""),
                function() ForgetDrops("mobStats", key, nil, nil, character) end) then
                Items(2, "mobStats", key, stats, "items", stats.loots, "looted", all)
                Items(2, "mobStats", key, stats, "skinItems", stats.skins or 0, "skinned", all)
            end
        end)
    -- Fishing: each zone, its own catches, then its subzones (each
    -- foldable), then the pools.
    if not category or category == "fishStats" then
        local fish = root.fishStats or {}
        local zones, subs, pools = {}, {}, {}
        for key, stats in pairs(fish) do
            local kind, name = key:match("^(%a+):(.*)$")
            if kind == "zone" then
                zones[name] = stats
            elseif kind == "sub" then
                local subzone, zone = name:match("^(.*), ([^,]+)$")
                zone = zone or name
                subs[zone] = subs[zone] or {}
                subs[zone][subzone or name] = { key = key, stats = stats }
            elseif kind == "pool" then
                pools[name] = { key = key, stats = stats }
            end
        end
        local zoneNames = {}
        for name in pairs(zones) do zoneNames[#zoneNames + 1] = name end
        for name in pairs(subs) do if not zones[name] then zoneNames[#zoneNames + 1] = name end end
        table.sort(zoneNames, function(x, y)
            local cx, cy = zones[x] and zones[x].catches or 0, zones[y] and zones[y].catches or 0
            if cx ~= cy then return cx > cy end
            return x < y
        end)
        local started = false
        local function Start() if not started then Group("Fishing") started = true end end
        for _, zone in ipairs(zoneNames) do
            local stats = zones[zone] or { catches = 0, items = {} }
            local zoneMatches = Matches("Fishing in " .. zone)
            local any = Any(stats, "Fishing in " .. zone)
            for subzone, sub in pairs(subs[zone] or {}) do
                if Any(sub.stats, subzone) or zoneMatches then any = true end
            end
            if any then
                Start()
                local zoneKey = "zone:" .. zone
                if not Header(1, "fish:" .. zoneKey, ("Fishing in %s: %d %s"):format(zone, stats.catches,
                    stats.catches == 1 and "catch" or "catches"),
                    function() ForgetDrops("fishStats", zoneKey, nil, nil, character) end) then
                    Items(2, "fishStats", zoneKey, stats, "items", stats.catches, "catches", zoneMatches)
                    local subNames = {}
                    for subzone in pairs(subs[zone] or {}) do subNames[#subNames + 1] = subzone end
                    table.sort(subNames, function(x, y)
                        local cx, cy = subs[zone][x].stats.catches, subs[zone][y].stats.catches
                        if cx ~= cy then return cx > cy end
                        return x < y
                    end)
                    for _, subzone in ipairs(subNames) do
                        local sub = subs[zone][subzone]
                        local subMatches = zoneMatches or Matches(subzone)
                        if subMatches or Any(sub.stats, subzone) then
                            if not Header(2, "fish:" .. sub.key, ("%s: %d %s"):format(subzone, sub.stats.catches,
                                sub.stats.catches == 1 and "catch" or "catches"),
                                function() ForgetDrops("fishStats", sub.key, nil, nil, character) end) then
                                Items(3, "fishStats", sub.key, sub.stats, "items", sub.stats.catches, "catches", subMatches)
                            end
                        end
                    end
                end
            end
        end
        local poolNames = {}
        for name, pool in pairs(pools) do
            if Any(pool.stats, name) then poolNames[#poolNames + 1] = name end
        end
        table.sort(poolNames)
        if #poolNames > 0 then
            Start()
            if not Header(1, "fish:pools", "Pools", nil) then
                for _, name in ipairs(poolNames) do
                    local pool = pools[name]
                    if not Header(2, "fish:" .. pool.key, ("%s: %d %s"):format(name, pool.stats.catches,
                        pool.stats.catches == 1 and "catch" or "catches"),
                        function() ForgetDrops("fishStats", pool.key, nil, nil, character) end) then
                        Items(3, "fishStats", pool.key, pool.stats, "items", pool.stats.catches, "catches", Matches(name))
                    end
                end
            end
        end
    end
    return lines
end

-- Characters with counts of their own, for the window's character choice.
function DropCharacters()
    local list = {}
    for key, root in pairs(settings.dropsByChar or {}) do
        for kind in pairs(DROP_KINDS) do
            if root[kind] and next(root[kind]) then list[#list + 1] = key break end
        end
    end
    table.sort(list)
    return list
end

local function DropsRow(frame, index)
    local row = frame.rows[index]
    if row then return row end
    row = CreateFrame("Frame", nil, frame)
    row:SetSize(DROPS_WIDTH - 40, 18)
    row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.text:SetPoint("LEFT", 0, 0)
    row.text:SetJustifyH("LEFT")
    if row.text.SetWordWrap then row.text:SetWordWrap(false) end
    row.button = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
    row.button:SetSize(56, 18)
    row.button:SetPoint("RIGHT", 0, 0)
    row.button:SetText("Reset")
    row.text:SetPoint("RIGHT", row.button, "LEFT", -6, 0)
    -- A click on a header folds or opens it.
    row:EnableMouse(true)
    row:SetScript("OnMouseUp", function(self)
        if not self.foldKey then return end
        frame.collapsed = frame.collapsed or {}
        frame.collapsed[self.foldKey] = not self.folded
        Safe("drops", DrawDropsWindow)()
    end)
    frame.rows[index] = row
    return row
end

function ShowDropsWindow()
    local frame = dropsFrame
    if not frame then
        local ok
        ok, frame = pcall(CreateBarTabWindow, "BarTabDropsFrame")
        if not ok then
            frame = CreateFrame("Frame", "BarTabDropsFrame", UIParent, "BackdropTemplate")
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
        tinsert(UISpecialFrames, "BarTabDropsFrame")
        frame.title = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        frame.title:SetPoint("TOP", 0, -6)
        frame.title:SetText("BarTab: drop counts")
        frame.intro = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        frame.intro:SetPoint("TOPLEFT", 18, -32)
        frame.intro:SetWidth(DROPS_WIDTH - 36)
        frame.intro:SetJustifyH("LEFT")
        frame.rows = {}
        -- Category tabs, a search box and the character choice.
        frame.tabs = {}
        local x = 16
        for index, choice in ipairs(DROP_CATEGORIES) do
            local tab = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
            local width = choice.key and 108 or 50
            tab:SetSize(width, 22)
            tab:SetPoint("TOPLEFT", x, -50)
            tab:SetText(choice.name)
            tab:SetScript("OnClick", function()
                frame.category, frame.offset = choice.key, 0
                Safe("drops", DrawDropsWindow)()
            end)
            frame.tabs[index] = tab
            x = x + width + 4
        end
        frame.searchLabel = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        frame.searchLabel:SetPoint("TOPLEFT", 18, -82)
        frame.searchLabel:SetText("Search:")
        frame.search = CreateFrame("EditBox", nil, frame, "InputBoxTemplate")
        frame.search:SetSize(120, 20)
        frame.search:SetPoint("LEFT", frame.searchLabel, "RIGHT", 10, 0)
        frame.search:SetAutoFocus(false)
        frame.search:SetScript("OnTextChanged", function()
            frame.offset = 0
            Safe("drops", DrawDropsWindow)()
        end)
        frame.search:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
        frame.collapseAll = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate")
        frame.collapseAll:SetSize(24, 24)
        frame.collapseAll:SetPoint("LEFT", frame.search, "RIGHT", 8, 0)
        frame.collapseAll.label = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        frame.collapseAll.label:SetPoint("LEFT", frame.collapseAll, "RIGHT", 0, 0)
        frame.collapseAll.label:SetText("Collapse all")
        frame.collapseAll:SetScript("OnClick", function(self)
            frame.collapsed, frame.offset = { ALL = self:GetChecked() and true or false }, 0
            Safe("drops", DrawDropsWindow)()
        end)
        frame.who = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
        frame.who:SetSize(140, 22)
        frame.who:SetPoint("TOPRIGHT", -20, -80)
        frame.who:SetScript("OnClick", function(self)
            local entries = { { "All characters", function()
                frame.character, frame.offset = nil, 0
                Safe("drops", DrawDropsWindow)()
            end } }
            for _, key in ipairs(DropCharacters()) do
                entries[#entries + 1] = { CharacterName(key), function()
                    frame.character, frame.offset = key, 0
                    Safe("drops", DrawDropsWindow)()
                end }
            end
            ShowMenu(self, "Counts for", entries)
        end)
        frame.more = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        frame.resetAll = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
        frame.resetAll:SetSize(90, 20)
        frame.resetAll:SetText("Reset all")
        frame.resetAll:SetScript("OnClick", function()
            if StaticPopupDialogs and StaticPopup_Show then
                StaticPopupDialogs.BARTAB_DROPS_RESET = StaticPopupDialogs.BARTAB_DROPS_RESET or {
                    text = "Forget %s?",
                    button1 = "Forget them",
                    button2 = CANCEL or "Cancel",
                    OnAccept = function(_, character)
                        ForgetAllDrops(character)
                        Print(character and ("Forgot " .. CharacterName(character) .. "'s drop counts.") or "Forgot all drop counts.")
                        if dropsFrame and dropsFrame:IsShown() then Safe("drops", DrawDropsWindow)() end
                    end,
                    timeout = 0, whileDead = true, hideOnEscape = true,
                }
                local character = frame.character
                StaticPopup_Show("BARTAB_DROPS_RESET", character and (CharacterName(character) .. "'s drop counts")
                    or "every drop count, on all your characters", nil, character)
            end
        end)
        frame:EnableMouseWheel(true)
        frame:SetScript("OnMouseWheel", function(self, delta)
            self.offset = (self.offset or 0) - delta * 3
            Safe("drops", DrawDropsWindow)()
        end)
        frame:SetPoint("CENTER")
        dropsFrame = frame
    end
    frame.offset = 0
    if frame.search.SetText then frame.search:SetText("") end
    DrawDropsWindow()
    frame:Show()
end

function DrawDropsWindow()
    local frame = dropsFrame
    if not frame then return end
    local filter = frame.search and frame.search:GetText() or ""
    frame.collapsed = frame.collapsed or {}
    local lines = DropCountLines(frame.category, filter, frame.character, frame.collapsed)
    if frame.collapseAll and frame.collapseAll.SetChecked then frame.collapseAll:SetChecked(frame.collapsed.ALL and true or false) end
    for index, choice in ipairs(DROP_CATEGORIES) do
        local tab = frame.tabs[index]
        if tab and tab.SetEnabled then tab:SetEnabled(choice.key ~= frame.category) end
    end
    frame.who:SetText(frame.character and CharacterName(frame.character) or "All characters")
    local whose = frame.character and (CharacterName(frame.character) .. "'s") or "your characters'"
    local empty = filter ~= "" and "Nothing matches." or frame.character
        and (CharacterName(frame.character) .. " hasn't counted anything here yet (counts from before 1.60.1.23 are under All characters).")
        or "Nothing counted yet: gather, loot or fish, and it shows up here."
    frame.intro:SetText(#lines > 0 and ("What " .. whose .. " gathering, looting and fishing have given:") or empty)
    local most = math.max(0, #lines - DROPS_ROWS)
    frame.offset = math.max(0, math.min(frame.offset or 0, most))
    local shown = math.min(#lines, DROPS_ROWS)
    for index = 1, shown do
        local line, row = lines[index + frame.offset], DropsRow(frame, index)
        row:ClearAllPoints()
        local indent = 16 + ({ 0, 8, 20, 32 })[(line.level or (line.group and 0 or line.header and 1 or 2)) + 1]
        row.foldKey = line.foldKey
        row.folded = line.foldKey and line.text:sub(1, 1) == "+" or false
        row:SetPoint("TOPLEFT", indent, -106 - (index - 1) * 19)
        row:SetWidth(DROPS_WIDTH - indent - 20)
        if line.group then
            row.text:SetText("|cffffd200" .. line.text .. "|r")
        elseif line.header then
            row.text:SetText("|cffffffff" .. line.text .. "|r")
        else
            row.text:SetText("|cffbbbbbb" .. line.text .. "|r")
        end
        if line.reset then
            row.button:SetScript("OnClick", function()
                line.reset()
                Safe("drops", DrawDropsWindow)()
            end)
            row.button:Show()
        else
            row.button:Hide()
        end
        row:Show()
    end
    for index = shown + 1, #frame.rows do frame.rows[index]:Hide() end
    -- One size, whatever the list: room for DROPS_ROWS lines, the scroll hint
    -- and Reset all at the bottom.
    local below, above = #lines - frame.offset - shown, frame.offset
    frame.more:ClearAllPoints()
    frame.more:SetPoint("BOTTOMLEFT", 22, 18)
    frame.more:SetText((below > 0 or above > 0) and ((below > 0 and ("Scroll for " .. below .. " more") or "Scroll up for the rest")
        .. (above > 0 and below > 0 and (" (" .. above .. " above)") or "")) or "")
    frame.resetAll:ClearAllPoints()
    frame.resetAll:SetPoint("BOTTOMRIGHT", -20, 14)
    frame.resetAll:SetShown(#lines > 0)
    frame:SetSize(DROPS_WIDTH, DROPS_HEIGHT)
    frame.resetAll:SetText(frame.character and ("Reset " .. CharacterName(frame.character)) or "Reset all")
end

nodeWatcher = CreateFrame("Frame")
nodeWatcher:RegisterEvent("LOOT_OPENED")
-- (Not the combat log: this client blocks addons from it, with a warning.)
for _, event in ipairs({ "UNIT_SPELLCAST_SENT", "UPDATE_MOUSEOVER_UNIT", "PLAYER_TARGET_CHANGED",
    "NAME_PLATE_UNIT_ADDED" }) do
    pcall(nodeWatcher.RegisterEvent, nodeWatcher, event)
end
nodeWatcher:SetScript("OnEvent", function(_, event, unit, target, _, spellID)
    if event == "LOOT_OPENED" then
        Safe("node loot", RecordNodeLoot)()
        Safe("creature loot", RecordCreatureLoot)()
        Safe("fishing loot", RecordFishingLoot)()
    elseif event == "UPDATE_MOUSEOVER_UNIT" then
        pcall(NoteCreatureUnit, "mouseover")
    elseif event == "PLAYER_TARGET_CHANGED" then
        pcall(NoteCreatureUnit, "target")
    elseif event == "NAME_PLATE_UNIT_ADDED" then
        pcall(NoteCreatureUnit, unit)
    elseif event == "UNIT_SPELLCAST_SENT" and unit == "player" then
        spellID = Readable(spellID)
        local spellName = spellID and ((C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(spellID))
            or (GetSpellInfo and GetSpellInfo(spellID)))
        if Readable(spellName) == "Skinning" then lastSkinCast = GetTime() end
        if Readable(spellName) == "Fishing" then
            lastFishCast = GetTime()
            fishCastPool = (lastPool and GetTime() - lastPoolTime < 30) and lastPool or nil
        end
        if issecretvalue and issecretvalue(target) then return end
        if type(target) == "string" and NodeDrops(target) then
            NoteNodeSeen((PlainNodeName(target):gsub("^Ooze Covered ", "")))
        end
    end
end)

if GameTooltip and GameTooltip.HookScript then
    pcall(GameTooltip.HookScript, GameTooltip, "OnTooltipCleared", function(self)
        self.bartabNodeDone, self.bartabMobDone = nil, nil
    end)
    pcall(GameTooltip.HookScript, GameTooltip, "OnShow", function(self)
        pcall(AddNodeTooltipLines, self, "show")
        pcall(AddCreatureTooltipLines, self)
    end)
end
if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall
    and Enum and Enum.TooltipDataType and Enum.TooltipDataType.Unit then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, function(tooltip)
        if tooltip == GameTooltip then pcall(AddCreatureTooltipLines, tooltip) end
    end)
end
-- The minimap can change the text of a tooltip that's already showing.
if hooksecurefunc and GameTooltip then
    pcall(hooksecurefunc, GameTooltip, "SetText", function(self)
        self.bartabNodeDone = nil
        pcall(AddNodeTooltipLines, self, "settext")
    end)
end
if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall
    and Enum and Enum.TooltipDataType and Enum.TooltipDataType.Object then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Object, function(tooltip)
        pcall(AddNodeTooltipLines, tooltip, "object")
    end)
end

-- Settings a character can have its own value for (a main that doesn't
-- shop or mail for alts, gatherers that do): its own value if it has set
-- one, else the account-wide one. settings.byCharacter[character][name].
function CharSetting(name)
    local mine = settings.byCharacter and settings.byCharacter[CharacterKey()]
    if mine and mine[name] ~= nil then return mine[name] end
    return settings[name]
end

function SetCharSetting(name, value)
    settings.byCharacter = settings.byCharacter or {}
    local key = CharacterKey()
    settings.byCharacter[key] = settings.byCharacter[key] or {}
    settings.byCharacter[key][name] = value
end
