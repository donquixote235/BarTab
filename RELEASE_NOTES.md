# BarTab 1.60.1.28: Make until I have..., and crafts for quests

A /reload is enough after installing; no new files this time.

## New

- **Crafts for quests:** a quest that wants items you can make ("Bring 2 Turtle Scale Breastplates...") offers to track them, sized to what it asks, including recipes of your professions you haven't learned yet (they wait in Inactive until you do). They're untracked once you have them all, or when you turn the quest in. Quests picked up together are asked about one after another, and the BarTab icon beside a quest's tracking checkbox in the quest log tracks anything it missed. "Offer recipes for quest items" on the Features tab turns it off.
- **"Make until I have..." bars show where you stand:** a line between crafts made and ticks for the ones ahead; light blue for crafts you can make now (making materials first, like Heavy Leather into Thick Leather, included); orange for crafts short only of a vendor item; a dim stretch for the next craft's materials, with blue for what you could make toward it; and stripes for materials recipes above it hold.
- **They share materials by priority** like other recipes, and plan in list order, so a bar lower down doesn't count what one above would use.
- **Their tooltip lists ingredients for every craft still to go**, after what recipes above take: "Turtle Scale: 14 / 48 (34 short; 24 held by recipes above)".
- "Can't craft ... yet" also says what the rest of the bar is short of.

## Fixed

- "After crafting: Untrack" on a "Make until I have..." bar acted after the first craft; it now waits until you have them all.
- Vendors didn't offer the thread for "Make until I have..." bars.
- Clicking such a bar stopped at a missing vendor item instead of making materials (Thick Leather) for the rest of the bar.
