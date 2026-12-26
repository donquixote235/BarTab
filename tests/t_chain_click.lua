-- A chain of materials: after a step, the next waits for your click (the
-- game refuses a craft BarTab asks for between steps); the click goes on.
W.Leatherworking(NS)
NS.TrackRecipeQuick(LW.R_GLOVES)
W.Bags(NS, { [LW.HEAVY] = 12, [LW.SCALE] = 8, [LW.THREAD] = 1 })
C_TradeSkillUI.CraftRecipe = function(id, n) print("CraftRecipe", id, n) end
NS.chainJob = { steps = { { recipeID = LW.R_THICK, crafts = 2, profession = "Leatherworking", name = "Thick Leather" },
    { recipeID = LW.R_GLOVES, crafts = 1, profession = "Leatherworking", name = "Turtle Scale Gloves" } }, index = 1 }
W.Bags(NS, { [LW.THICK] = 6, [LW.SCALE] = 8, [LW.THREAD] = 1 })
NS.RunChainStep(true)
print("paused:", NS.chainJob and NS.chainJob.paused)
