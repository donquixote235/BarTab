# BarTab 1.60.1.24: fewer clicks

A /reload is enough after installing; no new files this time.

## Improved

- The sell, mail and put-away windows no longer open by themselves when everything on them is something you've unticked before (or, when selling, a tool kept by default). They open again as soon as there's something new; `/bartab sell`, `/bartab mail` and `/bartab bank put` always open them.

## Fixed

- The craft key (or a click) sometimes took several presses when the profession wasn't loaded. BarTab now keeps a profession it loaded for a minute after crafting in it, so the next press crafts. The game takes no craft in the same press that loads a profession, so a chain from smelting to Blacksmithing needs one press for that; BarTab says so within a second.
- Untrack on a recipe bar (one bar per recipe) removes the whole recipe, not just its first ingredient.
