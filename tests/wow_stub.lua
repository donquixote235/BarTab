-- BarTab tests: stand-ins for the game, enough to load BarTab and run its
-- logic. Not part of the addon (left out of releases).
--
-- W is a fake world each test sets up: items, bags, bank, recipes, vendor
-- prices. Frames record their scripts and events; FireEvent sends an event
-- to every frame that registered it; RunTimers runs C_Timer callbacks.

W = {
    now = 1000,
    clock = 1700000000,
    player = "Tester", realm = "Testrealm", faction = "Horde",
    items = {},    -- [id] = { name = , class = 7 (trade goods) }
    bags = {},     -- [id] = count
    bank = {},     -- [id] = count
    recipes = {},  -- [recipeID] = { name, output, qty, profession, learned, reagents = { {id, n}, ... } }
    printed = {},
}

function W.Item(id, name, class) W.items[id] = { name = name, class = class or 7 } end
function W.Recipe(id, spec) W.recipes[id] = spec end

-- Anything not set up: a quiet object. Methods (capitalized keys) do
-- nothing and return nothing, with a few that need a sensible answer.
local function Obj(extra)
    local o = extra or {}
    o._scripts = o._scripts or {}
    return setmetatable(o, { __index = function(t, k)
        if type(k) ~= "string" or not k:match("^%u") then return nil end
        if k == "GetWidth" then return function() return 200 end end
        if k == "GetHeight" then return function() return 18 end end
        if k == "GetEffectiveScale" or k == "GetScale" then return function() return 1 end end
        if k == "GetFrameLevel" then return function() return 1 end end
        if k == "GetAlpha" or k == "GetEffectiveAlpha" then return function() return 1 end end
        if k == "GetLeft" or k == "GetBottom" then return function() return 0 end end
        if k == "GetTop" then return function() return 18 end end
        if k == "GetRight" then return function() return 200 end end
        if k == "GetCenter" then return function() return 100, 9 end end
        if k == "GetMinMaxValues" then return function() return 0, 1 end end
        if k == "GetValue" then return function() return 0 end end
        if k == "NumLines" then return function(self) return self.lines and #self.lines or 0 end end
        if k == "IsShown" or k == "IsVisible" then return function(self) return self._shown ~= false end end
        if k == "Show" then return function(self) self._shown = true end end
        if k == "Hide" then return function(self) self._shown = false end end
        if k == "SetShown" then return function(self, v) self._shown = v and true or false end end
        if k == "SetText" then return function(self, v) self._text = v end end
        if k == "GetText" then return function(self) return self._text end end
        if k == "SetChecked" then return function(self, v) self._checked = v end end
        if k == "GetChecked" then return function(self) return self._checked end end
        if k == "GetStatusBarColor" then return function() return 1, 0.8, 0 end end
        if k == "GetStringHeight" or k == "GetStringWidth" then return function() return 12 end end
        if k == "GetNumPoints" then return function() return 0 end end
        if k == "GetChildren" or k == "GetRegions" or k == "GetPoint" then return function() end end
        if k == "CreateTexture" or k == "CreateFontString" or k == "CreateAnimationGroup"
            or k == "CreateAnimation" then
            return function() return Obj() end
        end
        if k == "SetScript" then return function(self, name, fn) self._scripts[name] = fn end end
        if k == "HookScript" then return function(self, name, fn) self._scripts[name] = fn end end
        if k == "GetScript" then return function(self, name) return self._scripts[name] end end
        return function() end
    end })
end
W.Obj = Obj

local frames = {}
function CreateFrame(kind, name, parent, template)
    local f = Obj({ _kind = kind, _events = {} })
    f.RegisterEvent = function(self, event) self._events[event] = true end
    f.UnregisterEvent = function(self, event) self._events[event] = nil end
    f.RegisterUnitEvent = f.RegisterEvent
    f.UnregisterAllEvents = function(self) self._events = {} end
    f.IsEventRegistered = function(self, event) return self._events[event] end
    frames[#frames + 1] = f
    if name then _G[name] = f end
    return f
end

function FireEvent(event, ...)
    for _, f in ipairs(frames) do
        local handler = f._events[event] and f._scripts.OnEvent
        if handler then
            local ok, err = pcall(handler, f, event, ...)
            if not ok then print("EVENT ERROR " .. event .. ": " .. tostring(err)) end
        end
    end
end

-- Timers ----------------------------------------------------------------------
local timers = {}
C_Timer = {
    After = function(delay, fn) timers[#timers + 1] = { at = W.now + (delay or 0), fn = fn } end,
    NewTicker = function() return Obj() end,
    NewTimer = function(delay, fn) timers[#timers + 1] = { at = W.now + (delay or 0), fn = fn }; return Obj() end,
}
-- Runs timers due within the next `seconds` (default 30), in time order,
-- including ones they add.
function RunTimers(seconds)
    local stop = W.now + (seconds or 30)
    for _ = 1, 2000 do
        local best
        for i, t in ipairs(timers) do
            if t.at <= stop and (not best or t.at < timers[best].at) then best = i end
        end
        if not best then break end
        local t = table.remove(timers, best)
        if t.at > W.now then W.now = t.at end
        local ok, err = pcall(t.fn)
        if not ok then print("TIMER ERROR: " .. tostring(err)) end
    end
    W.now = stop
end

function GetTime() return W.now end
time = function() return W.clock end
date = os.date
function debugprofilestop() return W.now * 1000 end

-- Character, chat, sound -----------------------------------------------------------
function UnitName(unit) if unit == "player" then return W.player end end
function UnitGUID() return nil end
function UnitFactionGroup() return W.faction end
function UnitLevel() return 45 end
function UnitClass() return "Mage", "MAGE" end
function GetRealmName() return W.realm end
function GetMoney() return 1000000 end
function InCombatLockdown() return false end
function IsShiftKeyDown() return false end
function IsAltKeyDown() return false end
function IsControlKeyDown() return false end
function PlaySound(sound) print("SOUND " .. tostring(sound)) end
function PlaySoundFile() end
function GetLocale() return "enUS" end
function GetZoneText() return "Tanaris" end
function GetSubZoneText() return "" end
function GetBuildInfo() return "1.15.0", "1", "", 11500 end
function issecretvalue() return false end
function hooksecurefunc() end
function GetCoinTextureString(c) return tostring(c) .. "c" end
function StaticPopup_Show(name, a, b, data)
    local dialog = StaticPopupDialogs[name]
    print("POPUP " .. name .. ": " .. tostring(dialog and dialog.text):format(a, b))
    W.lastPopup = { name = name, data = data }
end
function StaticPopup_Hide() end
function StaticPopup_Visible() return false end
StaticPopupDialogs = {}
UISpecialFrames = {}
SlashCmdList = {}
NUM_BAG_SLOTS = 4
NUM_TOTAL_EQUIPPED_BAG_SLOTS = 0
CANCEL, OKAY, NO, YES = "Cancel", "OK", "No", "Yes"
DEFAULT_CHAT_FRAME = { AddMessage = function(_, msg)
    msg = tostring(msg):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    W.printed[#W.printed + 1] = msg
    print("CHAT " .. msg)
end }
UIParent = Obj()
GameTooltip = Obj({ lines = {} })
GameTooltip.SetText = function(self, t) self.lines = { t } end
GameTooltip.AddLine = function(self, t) self.lines[#self.lines + 1] = t end
GameTooltip.AddDoubleLine = function(self, a, b) self.lines[#self.lines + 1] = tostring(a) .. " | " .. tostring(b) end
GameTooltip.SetOwner = function(self) self.lines = {} end
GameFontHighlight = Obj({ GetFont = function() return "font", 12, "" end })
GameFontNormal = GameFontHighlight
GameFontNormalSmall = GameFontHighlight
GameFontHighlightSmall = GameFontHighlight
ObjectiveTrackerFrame = Obj()
Enum = { ItemClass = { Weapon = 2, Armor = 4, Tradegoods = 7, Consumable = 0, Recipe = 9 },
    PlayerInteractionType = { Banker = 8, MailInfo = 17 } }
C_AddOns = { GetAddOnMetadata = function(_, field) if field == "Version" then return "test" end end }

-- Items and bags ------------------------------------------------------------------
-- Bags are laid out one stack per item in bag 0, sorted by ID.
local function BagSlots()
    local ids = {}
    for id, n in pairs(W.bags) do if n > 0 then ids[#ids + 1] = id end end
    table.sort(ids)
    return ids
end
C_Container = {
    GetContainerNumSlots = function(bag) return bag == 0 and #BagSlots() or 0 end,
    GetContainerItemLink = function(bag, slot)
        local id = bag == 0 and BagSlots()[slot]
        if id then return "|Hitem:" .. id .. "|h[" .. W.items[id].name .. "]|h" end
    end,
    GetContainerItemInfo = function(bag, slot)
        local id = bag == 0 and BagSlots()[slot]
        if id then return { itemID = id, stackCount = W.bags[id], isBound = false } end
    end,
    GetContainerNumFreeSlots = function() return 10, 0 end,
    GetItemCooldown = function() return 0, 0, 1 end,
}
C_Item = {
    GetItemCount = function(id, includeBank)
        local n = W.bags[id] or 0
        if includeBank then n = n + (W.bank[id] or 0) end
        return n
    end,
    GetItemNameByID = function(id) return W.items[id] and W.items[id].name end,
    GetItemInfo = function(id) return W.items[id] and W.items[id].name end,
    GetItemInfoInstant = function(id)
        local item = W.items[id]
        if item then return id, nil, nil, nil, nil, item.class end
    end,
    IsItemDataCachedByID = function() return true end,
    RequestLoadItemDataByID = function() end,
}
function GetItemCount(nameOrID, includeBank)
    if type(nameOrID) == "number" then return C_Item.GetItemCount(nameOrID, includeBank) end
    for id, item in pairs(W.items) do
        if item.name == nameOrID then return C_Item.GetItemCount(id, includeBank) end
    end
    return 0
end

-- Professions -----------------------------------------------------------------------
C_TradeSkillUI = {
    GetRecipeSchematic = function(recipeID)
        local r = W.recipes[recipeID]
        if not r then return nil end
        local slots = {}
        for _, reagent in ipairs(r.reagents) do
            slots[#slots + 1] = { quantityRequired = reagent[2], required = true, reagents = { { itemID = reagent[1] } } }
        end
        return { reagentSlotSchematics = slots, outputItemID = r.output, quantityMin = r.qty or 1, recipeID = recipeID }
    end,
    GetRecipeInfo = function(recipeID)
        local r = W.recipes[recipeID]
        -- Its color (relativeDifficulty 0-3) only while the profession is loaded.
        if r then return { recipeID = recipeID, name = r.name, learned = r.learned ~= false,
            relativeDifficulty = W.profession and r.difficulty or nil } end
    end,
    -- Loads W.loadable (the profession a click would load), as the game does.
    OpenTradeSkill = function()
        if not W.loadable then return false end
        W.profession = W.loadable
        FireEvent("TRADE_SKILL_SHOW")
        return true
    end,
    CloseTradeSkill = function() W.profession = nil; FireEvent("TRADE_SKILL_CLOSE") end,
    GetAllRecipeIDs = function()
        local ids = {}
        for id in pairs(W.recipes) do ids[#ids + 1] = id end
        table.sort(ids)
        return ids
    end,
    GetCraftableCount = function() return nil end,
    IsTradeSkillReady = function() return false end,
    GetBaseProfessionInfo = function() return { professionName = W.profession } end,
    GetRecipeRequirements = function() return {} end,
    IsRecipeTracked = function() return false end,
}

-- A Leatherworking setup like the one BarTab was tested with in game -------------
-- Heavy Leather -> Thick Leather; Turtle Scale Breastplate and Gloves (Thick
-- Leather, Turtle Scale and vendor-bought Heavy Silken Thread); a recipe not
-- learned yet (Turtle Scale Helm). Call after the addon has loaded.
LW = { HEAVY = 4234, THICK = 4304, SCALE = 8167, THREAD = 8343, BREASTPLATE = 8189, GLOVES = 8187, HELM = 8191,
    R_THICK = 20650, R_BREASTPLATE = 10511, R_GLOVES = 10509, R_HELM = 10552 }
function W.Leatherworking(ns)
    W.Item(LW.HEAVY, "Heavy Leather"); W.Item(LW.THICK, "Thick Leather"); W.Item(LW.SCALE, "Turtle Scale")
    W.Item(LW.THREAD, "Heavy Silken Thread"); W.Item(LW.BREASTPLATE, "Turtle Scale Breastplate", 4)
    W.Item(LW.GLOVES, "Turtle Scale Gloves", 4); W.Item(LW.HELM, "Turtle Scale Helm", 4)
    W.Recipe(LW.R_THICK, { name = "Thick Leather", output = LW.THICK, reagents = { { LW.HEAVY, 6 } } })
    W.Recipe(LW.R_BREASTPLATE, { name = "Turtle Scale Breastplate", output = LW.BREASTPLATE,
        reagents = { { LW.THICK, 6 }, { LW.SCALE, 12 }, { LW.THREAD, 1 } } })
    W.Recipe(LW.R_GLOVES, { name = "Turtle Scale Gloves", output = LW.GLOVES,
        reagents = { { LW.THICK, 6 }, { LW.SCALE, 8 }, { LW.THREAD, 1 } } })
    W.Recipe(LW.R_HELM, { name = "Turtle Scale Helm", output = LW.HELM, learned = false,
        reagents = { { LW.THICK, 14 }, { LW.SCALE, 24 }, { LW.THREAD, 1 } } })
    ns.settings.vendorPrices = ns.settings.vendorPrices or {}
    ns.settings.vendorPrices[LW.THREAD] = 1600
    -- What the game reports when the profession window opens.
    W.profession = "Leatherworking"
    ns.ScanProducers()
end

-- Sets the bags (and marks them changed, as a bag update would).
function W.Bags(ns, contents)
    W.bags = {}
    for id, n in pairs(contents) do W.bags[id] = n end
    ns.bagsDirty = true
    ns.makeableCache = nil
    W.now = W.now + 1
end
function wipe(t) for k in pairs(t) do t[k] = nil end return t end
