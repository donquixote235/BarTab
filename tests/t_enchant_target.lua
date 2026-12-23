-- Enchant targets: the items an enchant can go on (equipped marked), a
-- chosen one used for each click, falling back to None when it's gone, and
-- the game's questions answered only when "Don't ask" is ticked.
W.Item(5000, "Willow Bracers of the Sorcerer"); W.Item(5001, "Rough Bracers"); W.Item(5002, "Linen Cloak")
local equipLoc = { [5000] = "INVTYPE_WRIST", [5001] = "INVTYPE_WRIST", [5002] = "INVTYPE_CLOAK" }
C_Item.GetItemInfoInstant = function(id) return id, "Armor", "Cloth", equipLoc[id] end
local equipped = { [9] = 5000 }
GetInventoryItemID = function(_, slot) return equipped[slot] end
C_Container.GetContainerItemID = function(bag, slot)
    if bag == 0 and slot == 1 then return W.bags[5001] and 5001 or nil end
    if bag == 0 and slot == 2 then return 5002 end
end
C_Container.GetContainerNumSlots = function(bag) return bag == 0 and 16 or 0 end
ItemLocation = {
    CreateFromEquipmentSlot = function(_, slot) return { slot = slot } end,
    CreateFromBagAndSlot = function(_, bag, slot) return { bag = bag, bagSlot = slot } end,
}
C_Item.GetItemGUID = function(loc) return loc.slot and ("eq" .. loc.slot) or ("b" .. loc.bag .. "." .. loc.bagSlot) end
C_TradeSkillUI.CraftEnchant = function(id, n, _, loc)
    print("CraftEnchant", id, n, loc.slot and ("slot " .. loc.slot) or ("bag " .. loc.bag .. " slot " .. loc.bagSlot))
end
C_TradeSkillUI.CraftRecipe = function(id, n) print("CraftRecipe", id, n) end
W.Recipe(13501, { name = "Enchant Bracer - Lesser Stamina", output = nil, reagents = {} })
W.bags[5001] = 1

local entry = NS.EnchantTargetMenuEntry(13501)
for _, choice in ipairs(entry.choices) do print("menu", choice[1], choice.check and "(checkbox)" or "") end
print("not an enchant:", NS.EnchantTargetMenuEntry(20650))

entry.choices[2][2]() -- the equipped bracers
NS.CraftCall(13501, 3)
-- Unequipped into the bags: still found there.
equipped[9] = nil
W.bags[5000] = 1
local bagItem = C_Container.GetContainerItemID
C_Container.GetContainerItemID = function(bag, slot)
    if bag == 0 and slot == 3 and W.bags[5000] then return 5000 end
    return bagItem(bag, slot)
end
NS.CraftCall(13501, 1)
-- Sold: back to None, a plain craft.
W.bags[5000] = nil
NS.CraftCall(13501, 1)
print("target now:", NS.EnchantTargets()[13501])

-- "Replace the enchant?" answered only with the box ticked.
local answered = 0
local castStarts = true
NS.CastingNow = function() return castStarts end
StaticPopup1 = { button1 = { Click = function() answered = answered + 1 end } }
StaticPopup_Visible = function() return "StaticPopup1" end
entry = NS.EnchantTargetMenuEntry(13501)
entry.choices[2][2]() -- the bracers in the bag
NS.CraftCall(13501, 1)
NS.lastCraftClick = W.now -- part of your click
NS.AnswerEnchantQuestion("REPLACE_ENCHANT"); RunTimers(1)
print("box not ticked, answered:", answered)
entry.choices[#entry.choices][2]()
NS.lastCraftClick = W.now
NS.AnswerEnchantQuestion("REPLACE_ENCHANT"); RunTimers(1)
print("box ticked, answered:", answered)

-- Enchanting from the profession asks with its own dialog.
NS.lastTargetedEnchant = { recipeID = 13501, time = W.now }
NS.lastCraftClick = W.now
NS.AnswerEnchantQuestion("REPLACE_TRADESKILL_ENCHANT"); RunTimers(1)
print("profession's own question, answered:", answered)
-- Not part of a click (a batch BarTab carries on by itself): left to you.
W.now = W.now + 5
NS.lastTargetedEnchant = { recipeID = 13501, time = W.now }
NS.AnswerEnchantQuestion("REPLACE_TRADESKILL_ENCHANT"); RunTimers(1)
print("not part of a click, answered:", answered)
-- The game ignores the answer (nothing casts): said once, then left to you.
castStarts = false
NS.lastTargetedEnchant = { recipeID = 13501, time = W.now }
NS.lastCraftClick = W.now
NS.AnswerEnchantQuestion("REPLACE_TRADESKILL_ENCHANT"); RunTimers(1)
NS.lastTargetedEnchant = { recipeID = 13501, time = W.now }
NS.lastCraftClick = W.now
NS.AnswerEnchantQuestion("REPLACE_TRADESKILL_ENCHANT"); RunTimers(1)
print("after the game ignored it, answered:", answered)

-- The bar's tooltip says one cast for every click, not a batch.
equipped[9] = 5000
NS.EnchantTargets()[13501] = { itemID = 5000, name = "Willow Bracers of the Sorcerer", slot = 9 }
local lines = {}
local add = GameTooltip.AddLine
GameTooltip.AddLine = function(self, text, ...) lines[#lines + 1] = text; if add then return add(self, text, ...) end end
local key
for k, item in pairs(NS.trackedItems) do key = k end
NS.trackedItems.ench = { name = "Enchant Bracer - Lesser Stamina", recipeID = 13501, goal = 1, start = 0,
    profession = "Enchanting" }
NS.ShowBarTooltip({ itemKey = "ench", isBar = true })
for _, text in ipairs(lines) do
    if type(text) == "string" and (text:find("[Cc]lick") or text:find("action") or text:find("Enchants")) then print("tooltip", text) end
end

-- No item chosen: still one at a time, and the tooltip says to click the item.
-- A wand (not an enchant) batches as usual.
NS.EnchantTargets()[13501] = nil
lines = {}
NS.ShowBarTooltip({ itemKey = "ench", isBar = true })
for _, text in ipairs(lines) do
    if type(text) == "string" and text:find("^Shift") then print("no target:", text) end
end
NS.CraftCall(13501, 5)
W.Recipe(14293, { name = "Lesser Magic Wand", output = 11287, reagents = {} })
print("wand an enchant?", NS.IsItemEnchant(14293))
NS.CraftCall(14293, 5)
