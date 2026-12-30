-- Someone else's profession (linked from chat): BarTab reads nothing from
-- it, so its recipes aren't offered, counted as yours, or colored.
W.Leatherworking(NS)
local linked = true
C_TradeSkillUI.IsTradeSkillLinked = function() return linked end
W.Recipe(99001, { name = "Someone Else's Boots", output = 99002, reagents = { { LW.THICK, 4 } } })
W.Item(99002, "Someone Else's Boots", 4)
NS.settings.producers = nil
print("loaded profession while linked:", NS.LoadedProfession())
NS.ScanProducers()
print("producer noted while linked:", NS.settings.producers and NS.settings.producers[NS.CharacterKey()] and NS.settings.producers[NS.CharacterKey()][99002] ~= nil)
linked = false
print("loaded profession, your own:", NS.LoadedProfession())
NS.ScanProducers()
print("producer noted, your own:", NS.settings.producers[NS.CharacterKey()][99002] ~= nil)
