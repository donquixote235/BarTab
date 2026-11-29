# BarTab 1.60.1.20: craft requests and crafting stations

A /reload is enough after installing; no new files this time.

## New

- **Craft requests:** `/bartab request` (or "Craft requests" on the minimap button's or Crafting heading's right-click menu) lists what your other characters can craft. Your characters run down the left, a tab per profession across the top, with a search box, "Usable by me", collapsible categories sorted by difficulty, and item tooltips. Ask one to make something: they get a note at login and a bar for it at the top of "For your other characters", and what they make is offered in their mail window. Items that bind when picked up aren't listed.
- **Who's waiting on whom:** each character in that window shows what waits on them ("2 craft requests, 1 ask"); hover a name for the details. At login, chat says which of your other characters have crafts or asks waiting.
- **Stations and tools:** a bar gets a glowing gold border when a click would craft it where you stand, including making its materials first (at a forge with ore for a belt, the click smelts). A bar needing a station or tool you're not by names it in red on its right end ("Anvil"), and the tooltip lists each requirement, red if you're not by it, blue if you are. A chain makes its materials at the forge, then waits until you're at the anvil. Turn the border off in Settings > Crafting.
- **Minimap menu:** right-click the minimap button for the guide, the restock list, asks, craft requests, craft priority, the profit calculator, what to craft next and the session summary, plus mail, bank or selling options where you are.

## Improved

- Recipe bars show what you could make by making materials first: the lighter stretch, and "Crafts: 0 (+1)".

## Fixed

- A paused chain no longer carries on when you click a different recipe; that click now crafts what you clicked.
