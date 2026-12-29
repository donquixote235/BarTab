-- "Crafting bars only" turns everything optional off and remembers how you
-- had it; "Turn everything back on" puts it back exactly.
NS.settings.goalAlerts = nil        -- on (the default)
NS.settings.makeMoreSound = true    -- turned on by you
NS.settings.vendorBuy = "auto"      -- your choice
NS.SetCraftingBarsOnly(true)
print("after bars only:", NS.settings.goalAlerts, NS.settings.makeMoreSound, NS.settings.vendorBuy, NS.settings.dropCounting)
NS.SetCraftingBarsOnly(true) -- twice: still remembers the first
NS.SetCraftingBarsOnly(false)
print("back on:", NS.settings.goalAlerts, NS.settings.makeMoreSound, NS.settings.vendorBuy, NS.settings.dropCounting, NS.settings.leanSaved)
