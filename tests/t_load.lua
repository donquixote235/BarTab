-- Every file loads, a login runs, and the main pieces exist.
print("version", NS.ADDON_NAME)
print("trackedItems", type(NS.trackedItems), "settings", type(NS.settings))
print("character", NS.CharacterKey())
for _, name in ipairs({ "TrackRecipeQuick", "MakeUntil", "OutputPlans", "GetShortages", "FindMailSends",
    "OfferBankWithdrawals", "QuestItemObjectives", "UpdateBars", "ShowDropsWindow" }) do
    print(name, type(NS[name]))
end
