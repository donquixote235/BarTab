-- "Make until I reach...": Shift-click crafts all the materials allow, since
-- the batch stops at the skill level (a yellow or green craft doesn't always
-- give a point, so the bar's count can run out first).
W.Leatherworking(NS)
NS.TrackRecipeQuick(LW.R_THICK)
local bar
for _, item in pairs(NS.trackedItems) do if item.recipeID == LW.R_THICK then bar = item end end
bar.goal = 6 * 3          -- sized for 3 skill points still to go
W.Bags(NS, { [LW.HEAVY] = 60 })
print("no skill goal, fit:", NS.ResolveCraftAmount(bar, "fit"))
bar.skillGoal = 240
print("skill goal, fit:", NS.ResolveCraftAmount(bar, "fit"))
print("skill goal, one:", NS.ResolveCraftAmount(bar, "one"))
W.Bags(NS, { [LW.HEAVY] = 12 })
print("fewer materials than the bar:", NS.ResolveCraftAmount(bar, "fit"))

-- A stop rule at a skill level ("stop tracking at 80") on a one-craft bar:
-- Shift-click goes on until then, the same.
bar.skillGoal = nil
bar.untilSkill = 80
W.Bags(NS, { [LW.HEAVY] = 60 })
print("stop rule at 80, fit:", NS.ResolveCraftAmount(bar, "fit"))
