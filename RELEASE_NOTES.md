# BarTab 1.60.1.23: drop counts window and fishing

A /reload is enough after installing; no new files this time.

## New

- **Drop counts window:** `/bartab drops` (or "Drop counts" on the minimap menu) lists everything BarTab has counted from gathering, looting and fishing: "Copper Vein: 22 gathered", "Malachite: 1, in 1 of 22 gathers (4.5%)". Tabs show one category, a search box narrows it ("boar", "malachite"), and a character choice shows one character's counts or all of them. Every source and item has a Reset button.
- **Fishing:** BarTab counts what you catch by zone and subzone, and by pool when you hovered one before casting. Bar tooltips list it under "Drops from:", marked freshwater or saltwater ("Fishing in Durotar (saltwater; 16% of your 32 catches)"), and hovering a pool shows what it has given you.

## Improved

- The restock window scrolls when the list is long.
- In Crafting settings, the border and station sound have their own "Crafting stations" heading.
- Counts are kept per character from this version on (earlier counts show under All characters).

## Fixed

- A vein mined right after hovering an herb is no longer counted as that herb.

## Removed

- `/bartab restock chat` (the window now scrolls instead).
- The "Count all" choices for shared materials, which worked against craft priority. Shared materials are always shared out by priority.
- Code for older game clients that Forever never runs.
