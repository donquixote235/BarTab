-- No quests tracked: the tracker hides itself. BarTab tries the tracker
-- first (its sections show it again); only if it stays hidden do the bars
-- move to BarTab's own window.
local shown = false
ObjectiveTrackerFrame = { IsShown = function() return shown end, GetAlpha = function() return 1 end }
NS.trackerAvailable = true
NS.trackerProbe = nil
print("hidden, first look: window?", NS.UsePanel())
W.now = W.now + 1
print("a second later: window?", NS.UsePanel())
W.now = W.now + 2
print("still hidden after 2 s: window?", NS.UsePanel())
shown = true
print("shown again: window?", NS.UsePanel(), "probe cleared:", NS.trackerProbe == nil)
