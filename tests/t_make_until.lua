-- "Make until I have..." bars: planning in list order from one shared supply,
-- the stretches, and the next craft's progress.
W.Leatherworking(NS)
NS.MakeUntil(LW.R_BREASTPLATE, 2)
NS.MakeUntil(LW.R_GLOVES, 2)
local function Bar(recipeID)
    for _, item in pairs(NS.trackedItems) do
        if item.recipeID == recipeID and NS.IsOutputBar(item) then return item end
    end
end
local function Show(label)
    NS.makeableCache = nil
    local plans = NS.OutputPlans()
    for _, r in ipairs({ LW.R_BREASTPLATE, LW.R_GLOVES }) do
        local bar = Bar(r)
        local c = NS.OutputCraftCounts(bar)
        local have, need, make = NS.OutputNextCraft(bar, c.vendor)
        print(label, NS.GetRecipeName(r), "now", c.now, "chain", c.chain, "vendor", c.vendor,
            "held", NS.OutputHeldCrafts(bar), "next", have .. "/" .. need, "make", make)
    end
end
print("== 10 Thick Leather, 24 Turtle Scale, no thread, no Heavy Leather")
W.Bags(NS, { [LW.THICK] = 10, [LW.SCALE] = 24 })
Show("a")
print("== plus 5 Heavy Leather (one more Thick Leather)")
W.Bags(NS, { [LW.THICK] = 10, [LW.SCALE] = 24, [LW.HEAVY] = 5 })
Show("b")
print("== plus 10 Heavy Leather and thread")
W.Bags(NS, { [LW.THICK] = 10, [LW.SCALE] = 24, [LW.HEAVY] = 10, [LW.THREAD] = 4 })
Show("c")
print("== enough for all four")
W.Bags(NS, { [LW.THICK] = 24, [LW.SCALE] = 40, [LW.THREAD] = 4 })
Show("d")
