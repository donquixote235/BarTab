-- The last point of "Make until I reach 240" with a yellow recipe: once
-- (and only once) "Almost there", then one craft at a time, each after the
-- skill has had a chance to update, until 240 or the materials run out.
W.Leatherworking(NS)
NS.TrackRecipeQuick(LW.R_THICK)
for _, item in pairs(NS.trackedItems) do
    if item.recipeID == LW.R_THICK then item.untilSkill, item.skillGoal = 240, 240 end
end
W.Bags(NS, { [LW.HEAVY] = 60 })
W.skill = 239
NS.GetProfessionSkill = function() return W.skill, "Leatherworking", 300 end
local repeating = true
NS.IsRepeatingCraft = function() return repeating end
NS.EndBatch = function() repeating = false end
NS.CastingNow = function() return false end
local crafts = 0
C_TradeSkillUI.CraftRecipe = function(id, n) crafts = crafts + 1; print("CraftRecipe", id, n) end
NS.crafting = { id = LW.R_THICK, amount = 20, done = 5, last = 0 }

local function Craft(gives)
    NS.OnCraftStarted(LW.R_THICK)
    if NS.crafting then NS.crafting.cast = true end
    RunTimers(1.5)
    NS.OnCraftSucceeded(LW.R_THICK)
    if gives then W.skill = W.skill + 1; FireEvent("CHAT_MSG_SKILL") end
    RunTimers(4)
end
print("-- craft at 239, no point")
Craft(false)
print("-- the resumed craft, no point either")
Craft(false)
print("-- this one gives the point")
Craft(true)
print("crafts asked for after the batch:", crafts, "skill", W.skill)

-- Out of materials at 239 (tracked again: reaching 240 untracked it).
NS.TrackRecipeQuick(LW.R_THICK)
for _, item in pairs(NS.trackedItems) do
    if item.recipeID == LW.R_THICK then item.untilSkill, item.skillGoal = 240, 240 end
end
W.skill = 239
repeating = true
NS.crafting = { id = LW.R_THICK, amount = 20, done = 5, last = 0 }
NS.skillResume = nil
NS.skillStopSaid = {}
W.Bags(NS, { [LW.HEAVY] = 0 })
W.now = W.now + 60 -- a new batch, a while later
print("-- out of materials")
Craft(false)
