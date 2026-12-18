-- A "Make until I have 2" bar for a quest goes away once you have 2, even
-- when the crafted item reaches your bags a moment after the materials leave.
W.Leatherworking(NS)
NS.MakeUntil(LW.R_BREASTPLATE, 2)
for _, item in pairs(NS.trackedItems) do
    if item.recipeID == LW.R_BREASTPLATE then item.afterCraft = "untrack" end
end
local function Bars()
    local n = 0
    for _, item in pairs(NS.trackedItems) do if item.recipeID == LW.R_BREASTPLATE then n = n + 1 end end
    return n
end
W.Bags(NS, { [LW.BREASTPLATE] = 1 })
NS.AfterCraftDone(LW.R_BREASTPLATE)
RunTimers(10)
print("after the first, bars:", Bars())
-- The second craft: materials gone, the breastplate not in the bags yet.
NS.AfterCraftDone(LW.R_BREASTPLATE)
RunTimers(1.5)
print("a second later, bars:", Bars())
W.Bags(NS, { [LW.BREASTPLATE] = 2 })
RunTimers(5)
print("once it arrives, bars:", Bars())
