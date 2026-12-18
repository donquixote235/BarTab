-- Quests that ask for things you can make: reading objectives, the offer,
-- tracking (unlearned recipes wait in Inactive), and turning the quest in.
W.Leatherworking(NS)
local quests = {
    { title = "Wild Leather Armor", questID = 101, objectives = {
        { type = "item", text = "Turtle Scale Breastplate: 0/2" },
        { type = "item", text = "0/1 Turtle Scale Helm" },
        { type = "monster", text = "Kill things: 0/10" } } },
}
C_QuestLog = {
    GetNumQuestLogEntries = function() return #quests end,
    GetInfo = function(i) return quests[i] end,
    GetQuestObjectives = function(id)
        for _, q in ipairs(quests) do if q.questID == id then return q.objectives end end
    end,
}
for _, o in ipairs(NS.QuestItemObjectives({ questID = 101, index = 1 })) do
    print("objective", o.name, o.have .. "/" .. o.need)
end
for _, c in ipairs(NS.QuestCrafts({ questID = 101, index = 1 })) do
    print("craft", c.name, c.need, c.recipeID, c.notLearned and "not learned" or "learned")
end
NS.CheckQuestCrafts()
NS.CheckQuestCrafts() -- offered once
NS.TrackQuestCrafts({ questID = 101, crafts = NS.QuestCrafts({ questID = 101, index = 1 }) })
local keys = {}
for key in pairs(NS.trackedItems) do keys[#keys + 1] = key end
table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
for _, key in ipairs(keys) do
    local item = NS.trackedItems[key]
    print("bar", item.label or item.name, "goal", item.goal, "quest", item.forQuest,
        "after", item.afterCraft, item.inactive and "inactive" or "active")
end
NS.QuestTurnedIn(101)
local left = 0
for _ in pairs(NS.trackedItems) do left = left + 1 end
print("bars after turn-in:", left)
