-- The first time BarTab loads: everything, or just the crafting bars?
-- Asked once; "Just the bars" turns everything optional off, and "Turn
-- everything back on" restores the defaults.
NS.settings.firstRunAsked = nil
NS.AskFirstRunSetup()
NS.AskFirstRunSetup() -- asked once
StaticPopupDialogs.BARTAB_FIRST_RUN.OnCancel(nil, nil, "clicked")
print("just the bars:", NS.settings.goalAlerts, NS.settings.dropCounting)
NS.SetCraftingBarsOnly(false)
print("back on:", NS.settings.goalAlerts, NS.settings.dropCounting)
