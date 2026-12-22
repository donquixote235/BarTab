-- An appearance recipe comes with "untrack after crafting"; with a stop rule
-- ("stop tracking at 240") set too, the stop rule decides: kept after each
-- craft until 240, then removed.
W.Leatherworking(NS)
NS.TrackRecipeQuick(LW.R_THICK)
local skill = 236
NS.GetProfessionSkill = function() return skill, "Leatherworking", 300 end
for _, item in pairs(NS.trackedItems) do
    if item.recipeID == LW.R_THICK then item.afterCraft, item.untilSkill = "untrack", 240 end
end
local function Bars()
    local n = 0
    for _, item in pairs(NS.trackedItems) do if item.recipeID == LW.R_THICK and not item.virtual then n = n + 1 end end
    return n
end
NS.AfterCraftDone(LW.R_THICK)
RunTimers(2)
print("crafted at 236, bars:", Bars())
skill = 240
NS.CheckSkillLimits()
print("reached 240, bars:", Bars())
-- No stop rule: untracked after the craft, as before.
NS.TrackRecipeQuick(LW.R_THICK)
for _, item in pairs(NS.trackedItems) do
    if item.recipeID == LW.R_THICK then item.afterCraft = "untrack" end
end
NS.AfterCraftDone(LW.R_THICK)
RunTimers(2)
print("no stop rule, after a craft, bars:", Bars())
