-- "Make until I reach 240" with a yellow recipe: the batch stops during the
-- craft that may bring the skill to 240, even when the point from the craft
-- before only shows up after this one has started.
W.Leatherworking(NS)
NS.TrackRecipeQuick(LW.R_THICK)
for _, item in pairs(NS.trackedItems) do
    if item.recipeID == LW.R_THICK then item.untilSkill, item.skillGoal = 240, 240 end
end
W.skill = 238
NS.GetProfessionSkill = function() return W.skill, "Leatherworking", 300 end
local repeating = true
NS.IsRepeatingCraft = function() return repeating end
NS.EndBatch = function() repeating = false; print("batch ended") end
NS.crafting = { id = LW.R_THICK, amount = 20, done = 5, last = 0 }

-- A craft starts at 238; the point from the last one arrives half a second in.
NS.OnCraftStarted(LW.R_THICK)
print("at the start, skill", W.skill, "repeating", repeating)
RunTimers(0.5)
W.skill = 239
RunTimers(1)
print("a moment in, repeating", repeating, "crafts asked", NS.crafting.amount)

-- Stopped by the rule at 240: if the game carries on, the next craft stops it again.
repeating = true
NS.StopCraftingRecipe(LW.R_THICK, "Thick Leather", "First Aid reached 240")
repeating = true
W.now = W.now + 3
NS.OnCraftStarted(LW.R_THICK)
print("carried on anyway, repeating", repeating)
