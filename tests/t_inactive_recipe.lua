-- A recipe moved to Inactive shows as one bar for the recipe ("materials"),
-- like the profession shows it, not a bar per ingredient.
W.Leatherworking(NS)
NS.TrackRecipeQuick(LW.R_GLOVES)
NS.TrackRecipeQuick(LW.R_BREASTPLATE)
local function Shown(label)
    NS.SyncMaterialBars()
    local list = {}
    for key, item in pairs(NS.trackedItems) do
        if NS.IsShown(item) then
            list[#list + 1] = (item.inactive and "inactive " or "active   ") .. (item.label or item.name) .. ": " .. item.name
        end
    end
    table.sort(list)
    print("--", label)
    for _, line in ipairs(list) do print(line) end
end
Shown("both active")
for key, item in pairs(NS.trackedItems) do
    if item.recipeID == LW.R_GLOVES and not item.virtual then NS.SetItemActive(key, false) break end
end
Shown("gloves moved to Inactive")
NS.settings.materialMode = { leatherworking = "ingredient" }
Shown("profession shown per ingredient")
