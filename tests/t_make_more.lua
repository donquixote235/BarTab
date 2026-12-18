-- "Sound when I can make another": gathering enough Heavy Leather for one
-- more Thick Leather toward a Turtle Scale Breastplate bar.
W.Leatherworking(NS)
NS.MakeUntil(LW.R_BREASTPLATE, 2)
NS.settings.makeMoreSound = true
local function Gather(contents, label)
    W.Bags(NS, contents)
    NS.UpdateBars()
    RunTimers(1)
    print("--", label)
end
Gather({ [LW.THICK] = 6, [LW.SCALE] = 24, [LW.HEAVY] = 3 }, "first look: nothing")
Gather({ [LW.THICK] = 6, [LW.SCALE] = 24, [LW.HEAVY] = 5 }, "5 Heavy Leather: one Thick Leather")
Gather({ [LW.THICK] = 6, [LW.SCALE] = 24, [LW.HEAVY] = 8 }, "8: still one")
Gather({ [LW.THICK] = 7, [LW.SCALE] = 24, [LW.HEAVY] = 3 }, "crafted it: nothing")
Gather({ [LW.THICK] = 7, [LW.SCALE] = 24, [LW.HEAVY] = 10 }, "10 more Heavy Leather: two")
NS.settings.makeMoreSound = nil
Gather({ [LW.THICK] = 7, [LW.SCALE] = 24, [LW.HEAVY] = 20 }, "setting off: nothing")
