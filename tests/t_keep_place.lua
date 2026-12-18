-- Changing a one-craft recipe to "until I have 2" keeps its place in the list.
W.Leatherworking(NS)
NS.TrackRecipeQuick(LW.R_BREASTPLATE)
NS.TrackRecipeQuick(LW.R_GLOVES)
local function Order(label)
    local list = {}
    for _, item in pairs(NS.trackedItems) do
        list[#list + 1] = { order = item.order or 0, text = (item.label or item.name) .. " (" .. item.name .. ")" }
    end
    table.sort(list, function(a, b) if a.order ~= b.order then return a.order < b.order end return a.text < b.text end)
    local names = {}
    for _, entry in ipairs(list) do names[#names + 1] = entry.text end
    print(label, table.concat(names, ", "))
end
Order("one craft each:")
NS.MakeUntil(LW.R_BREASTPLATE, 2)
Order("breastplate until 2:")
NS.MakeUntil(LW.R_BREASTPLATE, 3)
Order("then until 3:")
NS.MakeUntil(LW.R_HELM, 1)
Order("a new recipe goes last:")
