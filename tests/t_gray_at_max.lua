-- "Untrack when it turns gray" at the top skill (300): nothing gives a point
-- there, so it counts as gray even when the game isn't reporting colors.
W.Leatherworking(NS)
NS.TrackRecipeQuick(LW.R_THICK)
NS.SetStopRule(LW.R_THICK, nil, "gray", true)
W.profession = nil -- not loaded: no colors from the game
local skill = 299
NS.GetProfessionSkill = function() return skill, "Leatherworking", 300 end
for _, item in pairs(NS.trackedItems) do item.profession = "Leatherworking" end
NS.CheckSkillLimits()
local n = 0
for _ in pairs(NS.trackedItems) do n = n + 1 end
print("at 299, bars:", n)
skill = 300
NS.CheckSkillLimits()
n = 0
for _ in pairs(NS.trackedItems) do n = n + 1 end
print("at 300, bars:", n)
