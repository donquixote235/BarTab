-- BarTab's tooltips are solid while shown (same color, full alpha), and the
-- tooltip gets its own background back when it hides.
local color = { 0.09, 0.09, 0.19, 0.8 }
local onHide
local tip = {
    NineSlice = { Center = {
        GetVertexColor = function() return color[1], color[2], color[3], color[4] end,
        SetVertexColor = function(_, r, g, b, a) color = { r, g, b, a } end } },
    Show = function() end,
    HookScript = function(_, event, f) if event == "OnHide" then onHide = f end end,
}
local function Show(label) print(label, color[1], color[2], color[3], color[4]) end
Show("before")
NS.ShowSolidTip(tip)
Show("shown")
NS.ShowSolidTip(tip) -- refreshed while shown: still remembers the original
Show("again")
onHide(tip)
Show("hidden")
-- A backdrop tooltip (no NineSlice), and one with neither: no error.
local bd = { 0, 0, 0, 0.5 }
local tip2 = { Show = function() end, HookScript = function(_, _, f) onHide = f end,
    GetBackdropColor = function() return bd[1], bd[2], bd[3], bd[4] end,
    SetBackdropColor = function(_, r, g, b, a) bd = { r, g, b, a } end }
NS.ShowSolidTip(tip2)
print("backdrop shown", bd[4])
onHide(tip2)
print("backdrop hidden", bd[4])
NS.ShowSolidTip({ Show = function() end, HookScript = function() end })
print("plain ok")
