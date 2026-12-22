-- A batch the game ends after one craft without a word is asked for again;
-- one interrupted (you moved) or out of materials is left alone.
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
