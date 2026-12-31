-- Soulbound stacks can't be mailed: they don't count toward what's offered.
W.Item(12662, "Demonic Rune"); W.Item(8170, "Rugged Leather")
W.Bags(NS, { [12662] = 1, [8170] = 3 })
local getInfo = C_Container.GetContainerItemInfo
C_Container.GetContainerItemInfo = function(bag, slot)
    local info = getInfo(bag, slot)
    if info and info.itemID == 12662 then info.isBound = true end
    return info
end
print("Demonic Rune mailable:", NS.MailableCount(12662))
print("Rugged Leather mailable:", NS.MailableCount(8170))
