# BarTab 1.60.1.19: craft priority

A /reload is enough after installing; no new files this time.

## New

- **Craft priority:** when recipes share a material, the one higher in priority gets it first, across professions. Recipe tooltips show where each stands ("Priority: 3rd of 5 tracked crafts"). Right-click a bar for More > Change priority (Top, Up one, Down one, Bottom), or open the full list with Up and Down buttons (`/bartab priority`, or "Craft priority..." on the Crafting heading's right-click menu).
- **See what's held:** on a recipe bar, the part you have but a higher-priority recipe is holding shows in a darker shade with stripes, and the tooltip says which recipe holds it.
- **Craft anyway:** right-click a recipe that's blocked only by such a hold for "Craft N anyway".
- **"Crafts you can make now go first"** (Crafting settings, off by default): crafts you can make right now get shared materials before recipes still waiting on another ingredient.

## Improved

- `/bartab debug perf` times all of BarTab's work, with the slowest single call and BarTab's memory use.
