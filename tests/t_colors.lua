-- Skill-up marks: arrows by color, a gray dash for gray recipes and a blank
-- space for unknown ones (so names line up), and colors read at login.
print("orange", NS.MarkWithColor("Helm", "orange"))
print("gray", NS.MarkWithColor("Helm", "gray"))
print("unknown", NS.MarkWithColor("Helm", nil))
NS.settings.difficultyMark = "color"
print("color mode, unknown", NS.MarkWithColor("Helm", nil))
NS.settings.difficultyMark = nil

W.Leatherworking(NS)
W.recipes[LW.R_BREASTPLATE].difficulty = 2  -- green
W.recipes[LW.R_GLOVES].difficulty = 3       -- gray
NS.TrackRecipeQuick(LW.R_BREASTPLATE)
NS.MakeUntil(LW.R_GLOVES, 2)
-- A new computer: nothing known, and Leatherworking not loaded.
NS.settings.recipeColors = nil
W.profession = nil
for _, item in pairs(NS.trackedItems) do item.profession, item.skillLineID = "Leatherworking", 165 end
print("before:", NS.RecipeColorForDisplay(LW.R_BREASTPLATE), NS.RecipeColorForDisplay(LW.R_GLOVES))
W.loadable = "Leatherworking"
NS.CheckColorsAtLogin()
RunTimers(5)
W.profession = nil
print("after login:", NS.RecipeColorForDisplay(LW.R_BREASTPLATE), NS.RecipeColorForDisplay(LW.R_GLOVES))
-- Turned off: nothing loads.
NS.settings.recipeColors = nil
NS.settings.loginColors = false
NS.CheckColorsAtLogin()
RunTimers(5)
print("setting off:", NS.RecipeColorForDisplay(LW.R_BREASTPLATE))
