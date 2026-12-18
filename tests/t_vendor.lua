-- What a vendor offers for "Make until I have..." bars: the thread a
-- breastplate is short of, counted for every craft still to make.
W.Leatherworking(NS)
NS.MakeUntil(LW.R_BREASTPLATE, 2)
local sold = { ids = { [LW.THREAD] = true }, names = { ["heavy silken thread"] = true } }
local function Show(label)
    NS.makeableCache = nil
    local short = NS.GetShortages(false, sold)
    local keys = {}
    for k in pairs(short) do keys[#keys + 1] = k end
    table.sort(keys)
    local parts = {}
    for _, k in ipairs(keys) do parts[#parts + 1] = k .. "=" .. short[k] end
    print(label, #parts == 0 and "(nothing)" or table.concat(parts, " "))
end
W.Bags(NS, { [LW.THICK] = 12, [LW.SCALE] = 24 })
Show("all materials but thread:")
NS.settings.vendorWhenReady = true
Show("only when ready, both crafts ready:")
W.Bags(NS, { [LW.THICK] = 6, [LW.SCALE] = 12 })
Show("only when ready, one craft ready:")
W.Bags(NS, { [LW.THICK] = 6, [LW.SCALE] = 12, [LW.THREAD] = 1 })
Show("only when ready, thread for it already:")
