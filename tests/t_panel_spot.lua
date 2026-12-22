-- The BarTab window's starting spot: under the default tracker when that's
-- somewhere real on screen, else top right (not the 0, 0 corner a hidden
-- tracker can report).
local function Tracker(left, top)
    ObjectiveTrackerFrame = { GetLeft = function() return left end, GetTop = function() return top end,
        GetEffectiveScale = function() return 1 end }
end
UIParent.GetHeight = function() return 768 end
UIParent.GetWidth = function() return 1366 end
UIParent.GetEffectiveScale = function() return 1 end
Tracker(1100, 600)
print("tracker on screen:", NS.TrackerSpot())
Tracker(0, 0)
print("hidden tracker at 0, 0:", NS.TrackerSpot())
Tracker(nil, nil)
print("tracker with no position:", NS.TrackerSpot())
