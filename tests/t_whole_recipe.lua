-- Tracking a recipe in one click: a bar per ingredient (vendor items left
-- out), how far your bags go toward it, and setting one bar inactive.
W.Leatherworking(NS)
NS.TrackRecipeQuick(LW.R_GLOVES)
W.Bags(NS, { [LW.THICK] = 4, [LW.SCALE] = 8 })
local keys = {}
for key, item in pairs(NS.trackedItems) do if item.recipeID == LW.R_GLOVES then keys[#keys + 1] = key end end
table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
for _, key in ipairs(keys) do
    local item = NS.trackedItems[key]
    print("bar", item.name, "goal", item.goal, "have", NS.CountItem(item), item.inactive and "inactive" or "active")
end
NS.SetItemActive(keys[1], false)
for _, key in ipairs(keys) do
    local item = NS.trackedItems[key]
    print("after", item.name, item.inactive and "inactive" or "active")
end
