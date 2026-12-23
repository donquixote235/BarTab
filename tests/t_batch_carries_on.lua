-- A batch the game ends after one craft without a word: asking again by
-- itself doesn't work, so BarTab says so and the next click makes the rest.
-- One interrupted (you moved) or out of materials is left alone.
W.Leatherworking(NS)
NS.TrackRecipeQuick(LW.R_THICK)
W.Bags(NS, { [LW.HEAVY] = 60 })
NS.CastingNow = function() return false end
NS.IsRepeatingCraft = function() return false end
C_TradeSkillUI.CraftRecipe = function(id, n) print("CraftRecipe", id, n) end
print("-- stops after 1 of 5")
NS.crafting = { id = LW.R_THICK, amount = 5, done = 0, last = 0 }
NS.OnCraftSucceeded(LW.R_THICK)
RunTimers(3)
print("crafting after:", NS.crafting)
print("-- the same in a chain: the step keeps what's left")
NS.chainJob = { steps = { { recipeID = LW.R_THICK, crafts = 5 }, { recipeID = LW.R_GLOVES, crafts = 1 } }, index = 1 }
NS.crafting = { id = LW.R_THICK, amount = 5, done = 0, last = 0 }
NS.OnCraftSucceeded(LW.R_THICK)
RunTimers(3)
print("chain paused:", NS.chainJob.paused, "back to step", NS.chainJob.index + 1, "crafts left", NS.chainJob.steps[1].crafts)
NS.chainJob = nil
print("-- interrupted after 1 of 5 (crafting cleared by the interrupt)")
NS.crafting = { id = LW.R_THICK, amount = 5, done = 0, last = 0 }
NS.OnCraftSucceeded(LW.R_THICK)
NS.crafting = nil
RunTimers(3)
print("-- out of materials after 1 of 5")
W.Bags(NS, { [LW.HEAVY] = 2 })
NS.crafting = { id = LW.R_THICK, amount = 5, done = 0, last = 0 }
NS.OnCraftSucceeded(LW.R_THICK)
RunTimers(3)
print("crafting after:", NS.crafting)
